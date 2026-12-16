// Unit tests for push_queue.js (Node 22+).
// Runs via: node --test tool/push_queue.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import {
  fromFirestoreFields,
  toFirestoreFields,
} from './firestore_rest.js';
import {
  FIXED_TOPICS,
  IID_CONCURRENCY,
  MAX_DROP_TOPICS_PER_TOKEN,
  MAX_IID_CALLS_PER_RUN,
  MAX_PUSH_TOPICS,
  MAX_RETRY_COUNT,
  MAX_SUBREQUESTS_PER_RUN,
  POISON_AGE_MS,
  QUEUE_QUERY_LIMIT,
  callIidTopic,
  getCairoDayStr,
  getUtcDayInt,
  isPermanentIidError,
  parseReminderTopic,
  prunePushTopics,
  runPushQueueDrain,
} from './push_queue.js';

describe('push_queue constants and helpers', () => {
  test('constants match ADR-060 architecture lock', () => {
    assert.equal(QUEUE_QUERY_LIMIT, 60);
    assert.equal(MAX_IID_CALLS_PER_RUN, 20);
    assert.equal(MAX_DROP_TOPICS_PER_TOKEN, 30);
    assert.equal(MAX_RETRY_COUNT, 30);
    assert.equal(POISON_AGE_MS, 7 * 86400 * 1000);
    assert.equal(FIXED_TOPICS.length, 4);
  });

  test('getUtcDayInt returns integer YYYYMMDD', () => {
    const d = new Date('2026-11-15T10:00:00Z');
    assert.equal(getUtcDayInt(d), 20261115);
  });

  test('isPermanentIidError distinguishes permanent vs transient errors', () => {
    assert.ok(isPermanentIidError('INVALID_ARGUMENT'));
    assert.ok(isPermanentIidError('INVALID_REGISTRATION_TOKEN'));
    assert.ok(isPermanentIidError('NOT_REGISTERED'));
    assert.ok(isPermanentIidError('BAD_REQUEST'));
    assert.equal(isPermanentIidError('INTERNAL_ERROR'), false);
    assert.equal(isPermanentIidError('SERVER_UNAVAILABLE'), false);
    assert.equal(isPermanentIidError(null), false);
  });
});

describe('runPushQueueDrain workflow', () => {
  const mockSa = {
    client_email: 'test@serviceaccount.com',
    project_id: 'test-project',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  test('exits early with status idle when queue is empty (zero meta reads)', async () => {
    let queryCalled = false;
    let batchGetCalled = false;

    const fakeFetch = async (url, options) => {
      if (url.includes(':runQuery')) {
        queryCalled = true;
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        batchGetCalled = true;
        return new Response(JSON.stringify([]), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushQueueDrain(
      {},
      {
        serviceAccount: mockSa,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'idle');
    assert.ok(queryCalled, 'should have queried the queue');
    assert.equal(batchGetCalled, false, 'must not call batchGet on meta/* when queue is empty');
  });

  test('patches cronQueue.lastDrainAt and cronQueue.lastIdleAt via updateMask on idle with zero batchGet calls', async () => {
    const now = new Date('2026-11-15T12:15:00Z');
    let batchGetCalled = false;
    const patchCalls = [];

    const fakeFetch = async (url, options = {}) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        batchGetCalled = true;
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('meta/push_topics')) {
        patchCalls.push({
          url,
          method: options.method,
          body: JSON.parse(options.body),
        });
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushQueueDrain(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.deepEqual(res, { status: 'idle', processed: 0, failed: 0, deleted: 0 });
    assert.equal(batchGetCalled, false);
    assert.equal(patchCalls.length, 1);
    assert.equal(patchCalls[0].method, 'PATCH');
    const parsedUrl = new URL(patchCalls[0].url);
    assert.deepEqual(parsedUrl.searchParams.getAll('updateMask.fieldPaths'), [
      'cronQueue.lastDrainAt',
      'cronQueue.lastIdleAt',
    ]);
    const cronQueueFields = patchCalls[0].body.fields.cronQueue.mapValue.fields;
    assert.equal(cronQueueFields.lastDrainAt.stringValue, now.toISOString());
    assert.equal(cronQueueFields.lastIdleAt.stringValue, now.toISOString());
  });

  test('rethrows write failure when patching meta/push_topics on idle returns HTTP 500', async () => {
    const now = new Date('2026-11-15T12:15:00Z');
    const fakeFetch = async (url) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('meta/push_topics')) {
        return new Response('Internal Error', { status: 500 });
      }
      return new Response('{}', { status: 200 });
    };

    await assert.rejects(
      () =>
        runPushQueueDrain(
          {},
          {
            serviceAccount: mockSa,
            now,
            mintToken: async () => 'test-token',
            fetchImpl: fakeFetch,
          },
        ),
      /500/,
    );
  });

  test('deletes processed/evicted queue docs before rethrowing setDocRest HTTP 500 on meta/push_topics', async () => {
    const now = new Date('2026-11-15T12:00:00Z');
    const oldCreated = new Date('2026-11-01T12:00:00Z').toISOString();
    let committedWrites = [];

    const fakeFetch = async (url, options = {}) => {
      if (url.includes(':runQuery')) {
        return new Response(
          JSON.stringify([
            {
              document: {
                name: 'projects/test-project/databases/(default)/documents/push_queue/docOld',
                fields: {
                  token: { stringValue: 'tokenA'.repeat(20) },
                  createdAt: { stringValue: oldCreated },
                },
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('meta/push_topics')) {
        return new Response('Internal Error', { status: 500 });
      }
      if (url.includes(':commit')) {
        committedWrites = JSON.parse(options.body).writes;
        return new Response(JSON.stringify({ writeResults: [{}] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    await assert.rejects(
      () =>
        runPushQueueDrain(
          {},
          {
            serviceAccount: mockSa,
            now,
            mintToken: async () => 'test-token',
            fetchImpl: fakeFetch,
          },
        ),
      /500/,
    );
    assert.equal(committedWrites.length, 1);
    assert.ok(committedWrites[0].delete.endsWith('/docOld'));
  });

  test('evicts poison docs older than 7 days and retried >= 30 times', async () => {
    const now = new Date('2026-11-15T12:00:00Z');
    const oldCreated = new Date('2026-11-01T12:00:00Z').toISOString();
    let committedWrites = [];

    const queueDocsResponse = [
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docOld',
          fields: {
            token: { stringValue: 'tokenA'.repeat(20) },
            createdAt: { stringValue: oldCreated },
          },
        },
      },
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docRetried',
          fields: {
            token: { stringValue: 'tokenB'.repeat(20) },
            createdAt: { stringValue: now.toISOString() },
          },
        },
      },
    ];

    const fakeFetch = async (url, options) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify(queueDocsResponse), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/meta/push_topics',
                fields: {
                  retryCounts: {
                    mapValue: {
                      fields: {
                        docRetried: { integerValue: '30' },
                      },
                    },
                  },
                },
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes(':commit')) {
        const body = JSON.parse(options.body);
        committedWrites = body.writes;
        return new Response(JSON.stringify({ writeResults: [{}, {}] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushQueueDrain(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    assert.equal(res.failed, 2);
    assert.equal(committedWrites.length, 2);
    assert.ok(committedWrites.some((w) => w.delete.endsWith('/docOld')));
    assert.ok(committedWrites.some((w) => w.delete.endsWith('/docRetried')));
  });

  test('successfully drains valid queue doc via Google IID and batch-deletes', async () => {
    const now = new Date('2026-11-15T12:00:00Z');
    let iidCalls = [];
    let committedWrites = [];
    let savedTopics = null;

    const queueDocsResponse = [
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docValid1',
          fields: {
            token: { stringValue: 'testToken12345'.repeat(8) },
            want: { arrayValue: { values: [{ stringValue: 'web_announcements_ar' }] } },
            rem: { stringValue: 'web_rem_lit-sun1_60_ar' },
            drop: { stringValue: 'web_rem_meeting-youth_30_ar' },
            createdAt: { stringValue: now.toISOString() },
          },
        },
      },
    ];

    const fakeFetch = async (url, options) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify(queueDocsResponse), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/meta/push_topics',
                fields: { topics: { mapValue: { fields: {} } } },
              },
            },
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/meta/push_rate',
                fields: { day: { integerValue: '20261115' }, count: { integerValue: '10' } },
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('iid.googleapis.com')) {
        const op = url.split(':').pop();
        const body = JSON.parse(options.body);
        iidCalls.push({ op, ...body });
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      if (url.includes('meta/push_topics')) {
        const body = JSON.parse(options.body);
        savedTopics = body;
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      if (url.includes(':commit')) {
        const body = JSON.parse(options.body);
        committedWrites = body.writes;
        return new Response(JSON.stringify({ writeResults: [{}] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushQueueDrain(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    assert.equal(res.processed, 1);
    assert.equal(committedWrites.length, 1);
    assert.ok(committedWrites[0].delete.endsWith('/docValid1'));

    // Check IID calls: added to web_announcements_ar, added to web_rem_lit-sun1_60_ar,
    // removed from unselected fixed topics, removed from drop
    assert.ok(iidCalls.some((c) => c.op === 'batchAdd' && c.to === '/topics/web_announcements_ar'));
    assert.ok(iidCalls.some((c) => c.op === 'batchAdd' && c.to === '/topics/web_rem_lit-sun1_60_ar'));
    assert.ok(iidCalls.some((c) => c.op === 'batchRemove' && c.to === '/topics/web_rem_meeting-youth_30_ar'));

    // Check meta/push_topics was updated with active topic
    assert.ok(savedTopics?.fields?.topics?.mapValue?.fields?.['web_rem_lit-sun1_60_ar']);
  });

  test('ignores test_* and non-fixed strings in want while handling fixed topics and rem/drop normally', async () => {
    const now = new Date('2026-11-15T12:00:00Z');
    const older = new Date('2026-11-15T11:50:00Z').toISOString();
    const newer = new Date('2026-11-15T11:55:00Z').toISOString();
    const iidCalls = [];

    const tok1 = 'tok1_' + 'x'.repeat(115);
    const oldTok = 'old1_' + 'y'.repeat(115);
    const tok2 = 'tok2_' + 'z'.repeat(115);

    const queueDocsResponse = [
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docA1',
          fields: {
            token: { stringValue: tok1 },
            prevToken: { stringValue: oldTok },
            want: {
              arrayValue: {
                values: [
                  { stringValue: 'web_announcements_ar' },
                  { stringValue: 'test_old_topic' },
                ],
              },
            },
            rem: { stringValue: 'web_rem_lit-sun1_60_ar' },
            createdAt: { stringValue: older },
          },
        },
      },
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docA2',
          fields: {
            token: { stringValue: tok1 },
            want: {
              arrayValue: {
                values: [
                  { stringValue: 'web_announcements_ar' },
                  { stringValue: 'test_kerollos1' },
                  { stringValue: 'all' },
                  { stringValue: 'app_announcements_ar' },
                ],
              },
            },
            createdAt: { stringValue: newer },
          },
        },
      },
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docB1',
          fields: {
            token: { stringValue: tok2 },
            want: {
              arrayValue: {
                values: [{ stringValue: 'test_INVALID' }],
              },
            },
            rem: { stringValue: 'web_rem_meeting-youth_15_ar' },
            drop: { stringValue: 'web_rem_day-old_30_ar' },
            createdAt: { stringValue: newer },
          },
        },
      },
    ];

    const fakeFetch = async (url, options) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify(queueDocsResponse), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('iid.googleapis.com')) {
        const op = url.split(':').pop();
        const body = JSON.parse(options.body);
        iidCalls.push({ op, ...body });
        return new Response(
          JSON.stringify({ results: body.registration_tokens.map(() => ({})) }),
          { status: 200 },
        );
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushQueueDrain(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    assert.equal(res.processed, 3);

    const hasCall = (op, topic, token) =>
      iidCalls.some(
        (c) => c.op === op && c.to === `/topics/${topic}` && c.registration_tokens.includes(token),
      );

    // Non-fixed and test_* want strings never trigger IID calls
    for (const ignored of ['test_old_topic', 'test_kerollos1', 'all', 'app_announcements_ar', 'test_INVALID']) {
      assert.equal(
        iidCalls.some((c) => c.to === `/topics/${ignored}`),
        false,
        `must not call IID for ignored want topic ${ignored}`,
      );
    }

    // Fixed and reminder topics handled normally
    assert.ok(hasCall('batchAdd', 'web_announcements_ar', tok1));
    assert.ok(hasCall('batchRemove', 'web_announcements_ar', oldTok));
    assert.ok(hasCall('batchAdd', 'web_rem_meeting-youth_15_ar', tok2));
    assert.ok(hasCall('batchRemove', 'web_rem_day-old_30_ar', tok2));
  });

  test('rejects fabricated web_rem_* topics, drops expired 2020 and test_* topics from meta/push_topics, preserves valid reminders and drop unsubscribes', async () => {
    const now = new Date('2026-12-09T12:00:00Z');
    const iidCalls = [];
    let savedTopicsDoc = null;

    const fabricatedRem = Array.from({ length: 30 }, (_, i) =>
      `web_rem_lit-canary${String(i + 1).padStart(2, '0')}_20261209_60_ar`,
    ).join(',');

    const queueDocsResponse = [
      {
        document: {
          name: 'projects/test-project/databases/(default)/documents/push_queue/docCanary',
          fields: {
            token: { stringValue: 'attackerTok_' + 'a'.repeat(110) },
            want: {
              arrayValue: {
                values: [
                  { stringValue: 'test_canary1' },
                  { stringValue: 'test_canary2' },
                  { stringValue: 'test_canary3' },
                ],
              },
            },
            rem: {
              stringValue: `${fabricatedRem},web_rem_lit-sun1_20261209_60_ar,web_rem_lit-sun1_20261208_60_ar`,
            },
            drop: {
              stringValue: 'web_rem_lit-old_20200101_60_ar,web_rem_lit-inert001_20200101_60_ar',
            },
            createdAt: { stringValue: now.toISOString() },
          },
        },
      },
    ];

    const fakeFetch = async (url, options) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify(queueDocsResponse), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        const reqBody = JSON.parse(options.body);
        assert.ok(
          reqBody.documents.some((d) => d.endsWith('/meta/push_plan')),
          'batchGet must load meta/push_plan alongside meta/push_topics and meta/push_rate',
        );
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/meta/push_topics',
                fields: {
                  topics: {
                    mapValue: {
                      fields: {
                        web_announcements_ar: { booleanValue: true },
                        'web_rem_lit-expired_20200101_60_ar': { booleanValue: true },
                        'web_rem_lit-old_20200101_60_ar': { booleanValue: true },
                        'web_rem_lit-removed_60_ar': { booleanValue: true },
                        'web_rem_lit-sun1_60_ar': { booleanValue: true },
                        test_stale_topic: { booleanValue: true },
                      },
                    },
                  },
                },
              },
            },
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/meta/push_rate',
                fields: { day: { integerValue: '20261209' }, count: { integerValue: '1' } },
              },
            },
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/meta/push_plan',
                fields: {
                  activeEventKeys: {
                    arrayValue: {
                      values: [{ stringValue: 'lit-sun1' }],
                    },
                  },
                  reminderPlan: {
                    arrayValue: { values: [] },
                  },
                  lastPlanAt: { stringValue: now.toISOString() },
                },
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('iid.googleapis.com')) {
        const op = url.split(':').pop();
        const body = JSON.parse(options.body);
        iidCalls.push({ op, ...body });
        return new Response(
          JSON.stringify({ results: body.registration_tokens.map(() => ({})) }),
          { status: 200 },
        );
      }
      if (url.includes('meta/push_topics')) {
        savedTopicsDoc = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      if (url.includes(':commit')) {
        return new Response(JSON.stringify({ writeResults: [{}] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushQueueDrain(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');

    // Fabricated canary topics and past-dated reminder never reach IID batchAdd
    assert.equal(
      iidCalls.some((c) => c.op === 'batchAdd' && c.to.includes('lit-canary')),
      false,
      'fabricated canary topics must not call IID batchAdd',
    );
    assert.equal(
      iidCalls.some((c) => c.op === 'batchAdd' && c.to === '/topics/web_rem_lit-sun1_20261208_60_ar'),
      false,
      'past-dated reminder must not call IID batchAdd',
    );

    // Valid active reminder topic DOES reach IID batchAdd
    assert.ok(
      iidCalls.some((c) => c.op === 'batchAdd' && c.to === '/topics/web_rem_lit-sun1_20261209_60_ar'),
      'valid active reminder should call IID batchAdd',
    );

    // drop (batchRemove) still works for tracked expired topics so devices can cleanly unsubscribe
    assert.ok(
      iidCalls.some((c) => c.op === 'batchRemove' && c.to === '/topics/web_rem_lit-old_20200101_60_ar'),
      'drop should still trigger batchRemove for tracked expired topics',
    );
    // Untracked fabricated past-dated drop topics must be ignored
    assert.equal(
      iidCalls.some((c) => c.op === 'batchRemove' && c.to === '/topics/web_rem_lit-inert001_20200101_60_ar'),
      false,
      'untracked fabricated drop topics must not trigger IID batchRemove',
    );

    // Persisted meta/push_topics.topics only retains valid active + fixed topics
    const storedTopics = Object.keys(savedTopicsDoc?.fields?.topics?.mapValue?.fields || {});
    assert.deepEqual(storedTopics.sort(), [
      'web_announcements_ar',
      'web_rem_lit-sun1_20261209_60_ar',
      'web_rem_lit-sun1_60_ar',
    ]);
  });

  test('falls back safely when meta/push_plan is missing: preserves recurring reminders and prunes expired dates', () => {
    const todayCairoStr = getCairoDayStr(new Date('2026-12-09T12:00:00Z'));
    assert.equal(todayCairoStr, '20261209');

    const parsed = parseReminderTopic('web_rem_lit-sun1_20261209_60_ar');
    assert.deepEqual(parsed, {
      eventKey: 'lit-sun1',
      yyyymmdd: '20261209',
      lead: 60,
      lang: 'ar',
    });
    assert.equal(parseReminderTopic('web_rem_BAD_60_ar'), null);

    const pruned = prunePushTopics(
      {
        web_announcements_ar: true,
        'web_rem_lit-sun1_60_ar': true,
        'web_rem_lit-expired_20200101_60_ar': true,
        test_temp_topic: true,
        garbage_key: true,
      },
      { hasPlan: false, activeEventKeys: new Set(), todayCairoStr },
    );

    assert.deepEqual(Object.keys(pruned).sort(), [
      'web_announcements_ar',
      'web_rem_lit-sun1_60_ar',
    ]);
  });

  test('prunePushTopics enforces hard upper bound MAX_PUSH_TOPICS while preserving fixed topics', () => {
    assert.equal(MAX_PUSH_TOPICS, 500);
    const topics = {
      web_announcements_ar: true,
      web_announcements_en: true,
      web_seasons_ar: true,
      web_seasons_en: true,
    };
    const activeEventKeys = new Set();
    for (let i = 0; i < 600; i++) {
      const key = `lit-ev${String(i).padStart(3, '0')}`;
      activeEventKeys.add(key);
      topics[`web_rem_${key}_20261215_60_ar`] = true;
    }

    const pruned = prunePushTopics(topics, {
      hasPlan: true,
      activeEventKeys,
      todayCairoStr: '20261209',
    });

    assert.equal(Object.keys(pruned).length, MAX_PUSH_TOPICS);
    for (const fixed of FIXED_TOPICS) {
      assert.equal(pruned[fixed], true, `fixed topic ${fixed} must be preserved`);
    }
  });

function _mergeCheckpointFields(existing, patched) {
  const next = { ...existing, ...patched };
  // Firestore null clears; mirror that for prevToken rotation checkpoints.
  Object.keys(patched).filter((k) => patched[k] == null).forEach((k) => { delete next[k]; });
  return next;
}

function _applyOneCheckpointWrite(state, write) {
  if (write.delete) {
    state.queueDoc = null;
    return;
  }
  if (!write.update || !state.queueDoc) return;
  const patched = fromFirestoreFields(write.update.fields);
  state.queueDoc = {
    id: state.queueDoc.id,
    data: _mergeCheckpointFields(state.queueDoc.data, patched),
  };
}

function _applyCheckpointCommit(state, init) {
  const writes = JSON.parse(init.body).writes || [];
  writes.forEach((w) => _applyOneCheckpointWrite(state, w));
  return new Response(JSON.stringify({ writeResults: writes.map(() => ({})) }), { status: 200 });
}

function _handleCheckpointIid(state, url, init) {
  const op = url.includes(':batchRemove') ? 'batchRemove' : 'batchAdd';
  const body = JSON.parse(init.body);
  state.iidOps.push({ op, topic: body.to.replace('/topics/', '') });
  const dead = state.permanentPrevErrors || {};
  const results = body.registration_tokens.map((tok) => (
    dead[tok] ? { error: dead[tok] } : {}
  ));
  return new Response(JSON.stringify({ results }), { status: 200 });
}

function _makeCheckpointFetch(state) {
  return async (url, init = {}) => {
    if (url.includes(':batchGet')) {
      return new Response(JSON.stringify([
        { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
        { found: { name: 'projects/p/databases/(default)/documents/meta/push_plan', fields: toFirestoreFields({ activeEventKeys: state.activeEventKeys }) } },
      ]), { status: 200 });
    }
    if (url.includes(':runQuery')) {
      const docs = state.queueDoc
        ? [{ document: { name: `projects/p/databases/(default)/documents/push_queue/${state.queueDoc.id}`, fields: toFirestoreFields(state.queueDoc.data) } }]
        : [{ readTime: '2026-12-09T10:00:00Z' }];
      return new Response(JSON.stringify(docs), { status: 200 });
    }
    if (url.includes('iid.googleapis.com')) return _handleCheckpointIid(state, url, init);
    if (url.includes('meta/push_topics')) {
      state.savedRetryCounts = fromFirestoreFields(JSON.parse(init.body).fields).retryCounts || {};
      return new Response(JSON.stringify({ updateTime: '2026-12-09T10:00:01Z' }), { status: 200 });
    }
    if (url.includes(':commit')) return _applyCheckpointCommit(state, init);
    throw new Error(`Unexpected URL: ${url}`);
  };
}

  test('PR-11.3: runs batchRemove before batchAdd and checkpoints >20 ops across 2 runs without incrementing retryCounts', async () => {
    const remTopics = Array.from({ length: 22 }, (_, i) => `web_rem_lit-e${String(i).padStart(2, '0')}_20261215_60_ar`);
    const dropTopics = Array.from({ length: 3 }, (_, i) => `web_rem_lit-d${i}_20261215_60_ar`);
    const state = {
      activeEventKeys: [...Array.from({ length: 22 }, (_, i) => `lit-e${String(i).padStart(2, '0')}`), 'lit-d0', 'lit-d1', 'lit-d2'],
      queueDoc: { id: 'q-big', data: { token: 'tok-big', want: FIXED_TOPICS, rem: remTopics.join(','), drop: dropTopics.join(','), createdAt: '2026-12-09T09:00:00Z' } },
      iidOps: [],
      savedRetryCounts: {},
    };
    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };
    const r1 = await runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
      { fetchImpl: _makeCheckpointFetch(state), now: new Date('2026-12-09T10:00:00Z'), mintToken: async () => 'tok' },
    );
    assert.equal(r1.iidCalls, 20);
    assert.equal(state.iidOps[0].op, 'batchRemove');
    assert.equal(state.iidOps[1].op, 'batchRemove');
    assert.equal(state.iidOps[2].op, 'batchRemove');
    assert.ok(state.queueDoc !== null, 'checkpointed doc retained for run 2');
    assert.equal(state.savedRetryCounts['q-big'], undefined);

    const r2 = await runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
      { fetchImpl: _makeCheckpointFetch(state), now: new Date('2026-12-09T10:15:00Z'), mintToken: async () => 'tok' },
    );
    assert.equal(r2.processed, 1);
    assert.equal(state.queueDoc, null);
  });

  test('PR-11.3b: callIidTopic abort/network errors are transient (doc retained, not permanently evicted)', async () => {
    await assert.rejects(
      () => callIidTopic('batchAdd', 'web_announcements_ar', ['tok'], 'access', async () => {
        throw new Error('The operation was aborted');
      }),
      (err) => err.status == null && err.isTransient !== true,
    );

    const tok = 'tok-net-' + 'n'.repeat(100);
    let deleted = false;
    let savedRetry = {};
    const fakeFetch = async (url, init = {}) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify([{
          document: {
            name: 'projects/p/databases/(default)/documents/push_queue/q-net',
            fields: toFirestoreFields({
              token: tok,
              want: ['web_announcements_ar'],
              rem: '',
              createdAt: '2026-12-11T10:00:00Z',
            }),
          },
        }]), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([
          { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
          { missing: 'projects/p/databases/(default)/documents/meta/push_plan' },
        ]), { status: 200 });
      }
      if (url.includes('iid.googleapis.com')) {
        throw new Error('network down');
      }
      if (url.includes('meta/push_topics')) {
        savedRetry = fromFirestoreFields(JSON.parse(init.body).fields).retryCounts || {};
        return new Response(JSON.stringify({ updateTime: '2026-12-11T10:00:01Z' }), { status: 200 });
      }
      if (url.includes(':commit')) {
        const writes = JSON.parse(init.body).writes || [];
        deleted = writes.some((w) => w.delete);
        return new Response(JSON.stringify({ writeResults: writes.map(() => ({})) }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const res = await runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify({ project_id: 'p', client_email: 'x@sa.test', private_key: 'k' }) },
      { fetchImpl: fakeFetch, now: new Date('2026-12-11T10:00:00Z'), mintToken: async () => 'tok' },
    );
    assert.equal(res.failed, 0);
    assert.equal(deleted, false, 'network/abort must not permanently delete the queue doc');
    assert.equal(savedRetry['q-net'], 1, 'transient failure increments retryCounts once');
  });

  function _makePrevRotationState(remCount, extra = {}) {
    const remTopics = Array.from({ length: remCount }, (_, i) =>
      `web_rem_lit-e${String(i).padStart(2, '0')}_20261215_60_ar`);
    const newTok = 'tok-new-' + 'a'.repeat(100);
    const oldTok = 'tok-old-' + 'b'.repeat(100);
    return {
      activeEventKeys: Array.from({ length: remCount }, (_, i) => `lit-e${String(i).padStart(2, '0')}`),
      queueDoc: {
        id: `q-rot-${remCount}${extra.idSuffix || ''}`,
        data: {
          token: newTok,
          prevToken: oldTok,
          want: [...FIXED_TOPICS],
          rem: remTopics.join(','),
          drop: '',
          createdAt: '2026-12-11T09:00:00Z',
        },
      },
      iidOps: [],
      savedRetryCounts: {},
      newTok,
      oldTok,
      ...extra,
    };
  }

  async function _drainPrevRotation(state, maxRuns = 8) {
    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };
    const docId = state.queueDoc.id;
    const runs = [];
    for (let i = 0; i < maxRuns && state.queueDoc; i++) {
      state.iidOps = [];
      const res = await runPushQueueDrain(
        { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
        {
          fetchImpl: _makeCheckpointFetch(state),
          now: new Date(Date.parse('2026-12-11T10:00:00Z') + i * 15 * 60_000),
          mintToken: async () => 'tok',
        },
      );
      runs.push({ res, retry: state.savedRetryCounts[docId] });
    }
    return runs;
  }

  for (const remCount of [15, 17, 22]) {
    test(`PR-11.3b: prevToken rotation with ${remCount} reminder topics checkpoints without retryCounts livelock`, async () => {
      const state = _makePrevRotationState(remCount);
      const runs = await _drainPrevRotation(state);
      assert.equal(state.queueDoc, null, `rotation with ${remCount} rem topics must complete`);
      for (const r of runs) {
        assert.equal(r.retry, undefined, `must not increment retryCounts on forward progress (${remCount} rem)`);
      }
      assert.ok(runs[0].res.iidCalls > 0);
    });
  }

  for (const permanentErr of ['NOT_REGISTERED', 'INVALID_ARGUMENT']) {
    test(`PR-11.3b: prevToken ${permanentErr} finishes cleanup on run 0 (no fixedSynced livelock)`, async () => {
      const state = _makePrevRotationState(3, {
        idSuffix: `-${permanentErr.toLowerCase()}`,
        permanentPrevErrors: {},
      });
      state.permanentPrevErrors[state.oldTok] = permanentErr;
      const docId = state.queueDoc.id;
      const runs = await _drainPrevRotation(state, 2);
      assert.equal(runs.length, 1, 'queue doc must complete on run 0');
      assert.equal(state.queueDoc, null, 'dead prevToken must not stall deletion');
      assert.equal(runs[0].res.processed, 1);
      assert.equal(state.savedRetryCounts[docId], undefined);
    });
  }

  test('PR-P1: parallelizes IID calls within IID_CONCURRENCY, enforces strict batchRemove-before-batchAdd barrier, and stays <= 35 subrequests', async () => {
    assert.ok(MAX_SUBREQUESTS_PER_RUN <= 35);
    const remTopics = Array.from({ length: 8 }, (_, i) => `web_rem_lit-a${i}_20261215_60_ar`);
    const dropTopics = Array.from({ length: 8 }, (_, i) => `web_rem_lit-r${i}_20261215_60_ar`);
    const activeEventKeys = [
      ...Array.from({ length: 8 }, (_, i) => `lit-a${i}`),
      ...Array.from({ length: 8 }, (_, i) => `lit-r${i}`),
    ];

    let inFlight = 0;
    let maxInFlight = 0;
    let totalSubrequests = 0;
    let removeCompleted = 0;
    let addStartedBeforeAllRemovesDone = false;

    const fakeFetch = async (url, init = {}) => {
      totalSubrequests++;
      if (url.includes('oauth2.googleapis.com')) {
        return new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }), { status: 200 });
      }
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify([{
          document: {
            name: 'projects/p/databases/(default)/documents/push_queue/q-par',
            fields: toFirestoreFields({
              token: 'tok-par-' + 'x'.repeat(100),
              want: FIXED_TOPICS,
              rem: remTopics.join(','),
              drop: dropTopics.join(','),
              createdAt: '2026-12-09T09:00:00Z',
            }),
          },
        }]), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([
          { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
          { found: { name: 'projects/p/databases/(default)/documents/meta/push_rate', fields: toFirestoreFields({ day: 20261208, count: 5 }) } },
          { found: { name: 'projects/p/databases/(default)/documents/meta/push_plan', fields: toFirestoreFields({ activeEventKeys }) } },
        ]), { status: 200 });
      }
      if (url.includes('iid.googleapis.com')) {
        const op = url.includes(':batchRemove') ? 'batchRemove' : 'batchAdd';
        if (op === 'batchAdd' && removeCompleted < dropTopics.length) {
          addStartedBeforeAllRemovesDone = true;
        }
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await new Promise((r) => setTimeout(r, 15));
        inFlight--;
        if (op === 'batchRemove') removeCompleted++;
        const body = JSON.parse(init.body);
        return new Response(JSON.stringify({ results: body.registration_tokens.map(() => ({})) }), { status: 200 });
      }
      if (url.includes('meta/push_rate') || url.includes('meta/push_topics')) {
        return new Response(JSON.stringify({ updateTime: '2026-12-09T10:00:01Z' }), { status: 200 });
      }
      if (url.includes(':commit')) {
        const writes = JSON.parse(init.body).writes || [];
        return new Response(JSON.stringify({ writeResults: writes.map(() => ({})) }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };
    const res = await runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
      {
        fetchImpl: fakeFetch,
        now: new Date('2026-12-09T10:00:00Z'),
        mintToken: async (_s, f) => {
          await f('https://oauth2.googleapis.com/token', { method: 'POST' });
          return 'tok';
        },
      },
    );

    assert.equal(res.status, 'ok');
    assert.equal(res.iidCalls, 20);
    assert.equal(addStartedBeforeAllRemovesDone, false, 'all batchRemove ops must finish before any batchAdd starts');
    assert.ok(maxInFlight > 1, `expected concurrent IID calls (maxInFlight=${maxInFlight})`);
    assert.ok(maxInFlight <= IID_CONCURRENCY, `maxInFlight ${maxInFlight} must not exceed IID_CONCURRENCY (${IID_CONCURRENCY})`);
    assert.ok(totalSubrequests <= 35, `total subrequests must be <= 35, got ${totalSubrequests}`);
  });

  test('PR-P1: dead-token short-circuiting skips remaining waves for permanentFailed prevToken', async () => {
    const state = _makePrevRotationState(10, {
      idSuffix: '-dead-shortcircuit',
      permanentPrevErrors: {},
    });
    state.permanentPrevErrors[state.oldTok] = 'NOT_REGISTERED';
    const runs = await _drainPrevRotation(state, 2);
    assert.equal(runs.length, 1);
    assert.equal(state.queueDoc, null);
    assert.equal(runs[0].res.processed, 1);
    const removeCalls = state.iidOps.filter((o) => o.op === 'batchRemove').length;
    assert.ok(removeCalls <= IID_CONCURRENCY, `dead prevToken should short-circuit after first wave (removeCalls=${removeCalls})`);
  });

  function _makeDisjointWriteFetch({ failMeta, events, onWriteState }) {
    let writeInFlight = 0;
    let maxWriteInFlight = 0;
    return async (url, init = {}) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify([{
          document: {
            name: 'projects/p/databases/(default)/documents/push_queue/q-disjoint',
            fields: toFirestoreFields({
              token: 'tok-disjoint-' + 'x'.repeat(100),
              want: FIXED_TOPICS,
              createdAt: '2026-12-09T09:00:00Z',
            }),
          },
        }]), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([
          { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
          { missing: 'projects/p/databases/(default)/documents/meta/push_rate' },
          { missing: 'projects/p/databases/(default)/documents/meta/push_plan' },
        ]), { status: 200 });
      }
      if (url.includes('iid.googleapis.com')) {
        const body = JSON.parse(init.body);
        return new Response(JSON.stringify({ results: body.registration_tokens.map(() => ({})) }), { status: 200 });
      }
      if (url.includes('meta/push_topics') || url.includes(':commit')) {
        const label = url.includes(':commit') ? 'commit' : 'meta';
        events.push(`${label}_start`);
        writeInFlight++;
        if (writeInFlight > maxWriteInFlight) maxWriteInFlight = writeInFlight;
        onWriteState(maxWriteInFlight);
        await new Promise((r) => setTimeout(r, 40));
        writeInFlight--;
        events.push(`${label}_end`);
        if (label === 'meta' && failMeta) {
          return new Response('Internal Server Error', { status: 500 });
        }
        return new Response(JSON.stringify({ writeResults: [{}] }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('executes setDocRest(meta/push_topics) and commitWrites(push_queue/*) concurrently in parallel', async () => {
    const events = [];
    let maxWriteInFlight = 0;
    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };
    const fetchImpl = _makeDisjointWriteFetch({
      failMeta: false,
      events,
      onWriteState: (m) => { maxWriteInFlight = m; },
    });

    const res = await runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
      { fetchImpl, now: new Date('2026-12-09T10:00:00Z'), mintToken: async () => 'tok' },
    );

    assert.equal(res.status, 'ok');
    assert.equal(res.deleted, 1);
    assert.equal(maxWriteInFlight, 2, `expected meta/push_topics and commitWrites in-flight together, events=${events.join(',')}`);
  });

  test('meta/push_topics HTTP 500 still commits push_queue deletes before rethrowing', async () => {
    const events = [];
    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };
    const fetchImpl = _makeDisjointWriteFetch({
      failMeta: true,
      events,
      onWriteState: () => {},
    });

    await assert.rejects(
      () => runPushQueueDrain(
        { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
        { fetchImpl, now: new Date('2026-12-09T10:00:00Z'), mintToken: async () => 'tok' },
      ),
      /500/,
    );

    assert.ok(events.includes('commit_start'), 'commitWrites must start even when meta/push_topics fails');
    assert.ok(events.includes('commit_end'), 'commitWrites must finish before meta/push_topics error is rethrown');
  });

  function _makeBenchDrainFetch({ remTopics, dropTopics, activeEventKeys, perCallMs, stats }) {
    return async (url, init = {}) => {
      if (url.includes(':runQuery')) {
        return new Response(JSON.stringify([{
          document: {
            name: 'projects/p/databases/(default)/documents/push_queue/q-bench',
            fields: toFirestoreFields({
              token: 'tok-bench-' + 'x'.repeat(100),
              want: FIXED_TOPICS,
              rem: remTopics.join(','),
              drop: dropTopics.join(','),
              createdAt: '2026-12-09T09:00:00Z',
            }),
          },
        }]), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([
          { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
          { missing: 'projects/p/databases/(default)/documents/meta/push_rate' },
          { found: { name: 'projects/p/databases/(default)/documents/meta/push_plan', fields: toFirestoreFields({ activeEventKeys }) } },
        ]), { status: 200 });
      }
      if (url.includes('iid.googleapis.com')) {
        const isRemove = url.includes(':batchRemove');
        if (!isRemove && stats.removeCompleted < dropTopics.length) stats.addBeforeRemoveDone = true;
        stats.inFlight++;
        if (stats.inFlight > stats.maxInFlight) stats.maxInFlight = stats.inFlight;
        await new Promise((r) => setTimeout(r, perCallMs));
        stats.inFlight--;
        if (isRemove) stats.removeCompleted++;
        const body = JSON.parse(init.body);
        return new Response(JSON.stringify({ results: body.registration_tokens.map(() => ({})) }), { status: 200 });
      }
      if (url.includes('meta/push_topics') || url.includes(':commit')) {
        return new Response(JSON.stringify({ writeResults: [{}] }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('20-call IID drain achieves >2.5x wall-clock speedup over serial baseline within IID_CONCURRENCY', async () => {
    const remTopics = Array.from({ length: 8 }, (_, i) => `web_rem_lit-b${i}_20261215_60_ar`);
    const dropTopics = Array.from({ length: 8 }, (_, i) => `web_rem_lit-d${i}_20261215_60_ar`);
    const activeEventKeys = [
      ...Array.from({ length: 8 }, (_, i) => `lit-b${i}`),
      ...Array.from({ length: 8 }, (_, i) => `lit-d${i}`),
    ];

    const perCallMs = 50;
    const stats = { inFlight: 0, maxInFlight: 0, removeCompleted: 0, addBeforeRemoveDone: false };
    const fetchImpl = _makeBenchDrainFetch({ remTopics, dropTopics, activeEventKeys, perCallMs, stats });
    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };

    const startMs = Date.now();
    const res = await runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
      { fetchImpl, now: new Date('2026-12-09T10:00:00Z'), mintToken: async () => 'tok' },
    );
    const elapsedMs = Date.now() - startMs;
    const serialBaselineMs = 20 * perCallMs;

    assert.equal(res.status, 'ok');
    assert.equal(res.iidCalls, 20);
    assert.equal(stats.addBeforeRemoveDone, false);
    assert.equal(stats.maxInFlight, IID_CONCURRENCY);
    assert.ok(
      elapsedMs < serialBaselineMs / 2.5,
      `expected >2.5x speedup over ${serialBaselineMs}ms serial baseline, got ${elapsedMs}ms`,
    );
  });

  function _applyQueueCommitWrites(queueDocs, writes) {
    for (const w of writes) {
      if (w.delete) {
        queueDocs.delete(w.delete.split('/').pop());
        continue;
      }
      if (!w.update) continue;
      const id = w.update.name.split('/').pop();
      const existing = queueDocs.get(id);
      if (!existing) continue;
      queueDocs.set(id, {
        id,
        data: _mergeCheckpointFields(existing.data, fromFirestoreFields(w.update.fields)),
      });
    }
  }

  function _makeFairQueueFetch({ queueDocs, activeEventKeys = null, existingTopics = null, onIidOp }) {
    const topicsEntry = existingTopics
      ? { found: { name: 'projects/p/databases/(default)/documents/meta/push_topics', fields: toFirestoreFields({ topics: existingTopics }) } }
      : { missing: 'projects/p/databases/(default)/documents/meta/push_topics' };
    const planEntry = activeEventKeys
      ? { found: { name: 'projects/p/databases/(default)/documents/meta/push_plan', fields: toFirestoreFields({ activeEventKeys }) } }
      : { missing: 'projects/p/databases/(default)/documents/meta/push_plan' };
    return async (url, init = {}) => {
      if (url.includes(':runQuery')) {
        const docs = Array.from(queueDocs.values(), (d) => ({
          document: {
            name: `projects/p/databases/(default)/documents/push_queue/${d.id}`,
            fields: toFirestoreFields(d.data),
          },
        }));
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([
          topicsEntry,
          planEntry,
        ]), { status: 200 });
      }
      if (url.includes('iid.googleapis.com')) {
        const op = url.includes(':batchRemove') ? 'batchRemove' : 'batchAdd';
        const body = JSON.parse(init.body);
        const topic = body.to.replace('/topics/', '');
        const custom = onIidOp?.({ op, topic, tokens: body.registration_tokens });
        if (custom) return custom;
        return new Response(JSON.stringify({ results: body.registration_tokens.map(() => ({})) }), { status: 200 });
      }
      if (url.includes('meta/push_topics')) {
        return new Response(JSON.stringify({ updateTime: '2026-12-09T12:00:01Z' }), { status: 200 });
      }
      if (url.includes(':commit')) {
        const writes = JSON.parse(init.body).writes || [];
        _applyQueueCommitWrites(queueDocs, writes);
        return new Response(JSON.stringify({ writeResults: writes.map(() => ({})) }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  function _runDrainWithSa(fetchImpl, isoNow) {
    const sa = { project_id: 'p', client_email: 'x@sa.test', private_key: 'k' };
    return runPushQueueDrain(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa) },
      { fetchImpl, now: new Date(isoNow), mintToken: async () => 'tok' },
    );
  }

  test('untracked fabricated drop flood (50 drops across 2 docs) does not trigger IID batchRemove or starve legitimate web_announcements_ar subscriber', async () => {
    const attackerTok = 'attackerTok_' + 'a'.repeat(110);
    const legitTok = 'legitTok_' + 'b'.repeat(110);
    const makeFabricatedDrop = (start, count) =>
      Array.from({ length: count }, (_, i) =>
        `web_rem_lit-inert${String(start + i).padStart(3, '0')}_20200101_0_ar`,
      ).join(',');

    const queueDocs = new Map([
      ['atk1', { id: 'atk1', data: { token: attackerTok, want: [], rem: '', drop: makeFabricatedDrop(0, 25), createdAt: '2026-12-09T11:50:00Z' } }],
      ['atk2', { id: 'atk2', data: { token: attackerTok, want: [], rem: '', drop: makeFabricatedDrop(25, 25), createdAt: '2026-12-09T11:51:00Z' } }],
      ['legit1', { id: 'legit1', data: { token: legitTok, want: ['web_announcements_ar'], rem: '', drop: '', createdAt: '2026-12-09T11:52:00Z' } }],
    ]);

    const iidCalls = [];
    const fetchImpl = _makeFairQueueFetch({
      queueDocs,
      activeEventKeys: ['lit-sun1'],
      onIidOp: (entry) => { iidCalls.push(entry); },
    });

    const res = await _runDrainWithSa(fetchImpl, '2026-12-09T12:00:00Z');
    const fabricatedDropRemoves = iidCalls.filter(
      (c) => c.op === 'batchRemove' && c.topic.includes('lit-inert'),
    ).length;
    const legitBatchAdd = iidCalls.filter(
      (c) => c.op === 'batchAdd' && c.topic === 'web_announcements_ar' && c.tokens.includes(legitTok),
    ).length;

    assert.equal(res.status, 'ok');
    assert.equal(fabricatedDropRemoves, 0, 'untracked fabricated drops must not spend IID calls');
    assert.ok(legitBatchAdd > 0, 'legitimate subscriber must receive web_announcements_ar batchAdd on Run 1');
    assert.equal(queueDocs.has('legit1'), false, 'legitimate queue doc must complete and be deleted on Run 1');
  });

  test('caps per-token drop union at MAX_DROP_TOPICS_PER_TOKEN and schedules fair IID share so valid drop backlog does not starve another token', async () => {
    const heavyTok = 'heavyTok_' + 'h'.repeat(110);
    const legitTok = 'legitTok_' + 'l'.repeat(110);
    const activeEventKeys = [
      ...Array.from({ length: 40 }, (_, i) => `lit-drop${String(i).padStart(2, '0')}`),
      'lit-legit01',
    ];
    const makeDrops = (start, count) =>
      Array.from({ length: count }, (_, i) =>
        `web_rem_lit-drop${String(start + i).padStart(2, '0')}_20261215_60_ar`,
      ).join(',');

    const queueDocs = new Map([
      ['heavy1', { id: 'heavy1', data: { token: heavyTok, want: [], rem: '', drop: makeDrops(0, 20), createdAt: '2026-12-09T11:50:00Z' } }],
      ['heavy2', { id: 'heavy2', data: { token: heavyTok, want: [], rem: '', drop: makeDrops(20, 20), createdAt: '2026-12-09T11:51:00Z' } }],
      ['legit1', { id: 'legit1', data: { token: legitTok, want: ['web_announcements_ar'], rem: 'web_rem_lit-legit01_20261215_60_ar', drop: '', createdAt: '2026-12-09T11:52:00Z' } }],
    ]);

    const runOps = [];
    let currentOps = [];
    const fetchImpl = _makeFairQueueFetch({
      queueDocs,
      activeEventKeys,
      onIidOp: (entry) => { currentOps.push(entry); },
    });

    // Run 1
    currentOps = [];
    const r1 = await _runDrainWithSa(fetchImpl, '2026-12-09T12:00:00Z');
    runOps.push(currentOps);

    assert.equal(r1.iidCalls, MAX_IID_CALLS_PER_RUN);
    assert.ok(
      currentOps.some((c) => c.op === 'batchAdd' && c.topic === 'web_announcements_ar' && c.tokens.includes(legitTok)),
      'legitimate subscriber fixed batchAdd must run on Run 1 despite heavy drop backlog',
    );
    assert.ok(
      currentOps.some((c) => c.op === 'batchAdd' && c.topic === 'web_rem_lit-legit01_20261215_60_ar' && c.tokens.includes(legitTok)),
      'legitimate subscriber reminder batchAdd must run on Run 1 via fair scheduling',
    );
    assert.equal(queueDocs.has('legit1'), false, 'legitimate subscriber must complete on Run 1');
    assert.equal(queueDocs.has('heavy1'), false, 'stale heavy1 doc must be deleted on checkpoint');
    assert.equal(queueDocs.has('heavy2'), true, 'heavy2 checkpoint doc retained for remaining drops');

    // Run 2 should finish the remaining capped drops (total <= MAX_DROP_TOPICS_PER_TOKEN)
    currentOps = [];
    await _runDrainWithSa(fetchImpl, '2026-12-09T12:15:00Z');
    runOps.push(currentOps);

    assert.equal(queueDocs.size, 0, 'heavy token checkpoint must complete on Run 2');
    const totalHeavyDropRemoves = runOps
      .flat()
      .filter((c) => c.op === 'batchRemove' && c.topic.startsWith('web_rem_lit-drop'))
      .length;
    assert.equal(
      totalHeavyDropRemoves,
      MAX_DROP_TOPICS_PER_TOKEN,
      `per-token drop union must be capped at ${MAX_DROP_TOPICS_PER_TOKEN}`,
    );
    assert.equal(
      currentOps.some((c) => FIXED_TOPICS.includes(c.topic)),
      false,
      'Run 2 must not repeat already-synced fixed-topic ops',
    );
  });

  test('checkpoints partial fixed-topic completion so already-succeeded fixed batchRemove ops are not repeated when fixed batchAdd rolls over', async () => {
    const tok = 'tok-partial-fixed-' + 'p'.repeat(100);
    const queueDocs = new Map([
      ['q-fixed', { id: 'q-fixed', data: { token: tok, want: ['web_announcements_ar'], rem: '', drop: '', createdAt: '2026-12-09T11:50:00Z' } }],
    ]);

    let failAnnouncementsAdd = true;
    let currentOps = [];
    const fetchImpl = _makeFairQueueFetch({
      queueDocs,
      onIidOp: ({ op, topic }) => {
        currentOps.push({ op, topic });
        if (failAnnouncementsAdd && op === 'batchAdd' && topic === 'web_announcements_ar') {
          return new Response('Service Unavailable', { status: 503 });
        }
        return null;
      },
    });

    // Run 1: 3 fixed batchRemove succeed, 1 fixed batchAdd fails transiently -> checkpoints fixedDone
    currentOps = [];
    await _runDrainWithSa(fetchImpl, '2026-12-09T12:00:00Z');
    assert.equal(queueDocs.has('q-fixed'), true, 'doc should checkpoint after partial fixed progress');
    assert.equal(queueDocs.get('q-fixed').data.fixedSynced, false);
    const doneSet = new Set(queueDocs.get('q-fixed').data.fixedDone.split(',').filter(Boolean));
    assert.deepEqual(
      Array.from(doneSet).sort(),
      ['web_announcements_en', 'web_seasons_ar', 'web_seasons_en'],
    );

    // Run 2: IID recovers -> only web_announcements_ar batchAdd runs; the 3 fixed batchRemove calls are NOT repeated
    failAnnouncementsAdd = false;
    currentOps = [];
    await _runDrainWithSa(fetchImpl, '2026-12-09T12:15:00Z');
    assert.deepEqual(currentOps, [{ op: 'batchAdd', topic: 'web_announcements_ar' }]);
    assert.equal(queueDocs.size, 0, 'doc should complete and be deleted on Run 2');
  });

  test('prevToken cleanup includes dropped reminder topics (e.g. unsubscribeAll after rotation)', async () => {
    const newTok = 'tok-new-drop-clean-' + 'n'.repeat(100);
    const oldTok = 'tok-old-drop-clean-' + 'o'.repeat(100);
    const droppedTopic = 'web_rem_lit-sun_60_ar';
    const queueDocs = new Map([
      ['q-drop-prev', {
        id: 'q-drop-prev',
        data: {
          token: newTok,
          prevToken: oldTok,
          want: [],
          rem: '',
          drop: droppedTopic,
          createdAt: '2026-12-09T11:50:00Z',
        },
      }],
    ]);

    const removedByTopic = new Map();
    const fetchImpl = _makeFairQueueFetch({
      queueDocs,
      existingTopics: { [droppedTopic]: true },
      onIidOp: ({ op, topic, tokens }) => {
        if (op === 'batchRemove') {
          const set = removedByTopic.get(topic) || new Set();
          for (const t of tokens) set.add(t);
          removedByTopic.set(topic, set);
        }
        return null;
      },
    });

    await _runDrainWithSa(fetchImpl, '2026-12-09T12:00:00Z');
    assert.equal(queueDocs.size, 0, 'queue doc should complete cleanly');
    const removedTokens = removedByTopic.get(droppedTopic);
    assert.ok(removedTokens && removedTokens.has(newTok), 'current token must unsubscribe dropped topic');
    assert.ok(removedTokens && removedTokens.has(oldTok), 'prevToken must also unsubscribe dropped topic');
  });

  test('prevToken cleanup stays pending when replacement token is NOT_REGISTERED and prevToken hits transient error', async () => {
    const newTok = 'tok-new-dead-prev-live-' + 'n'.repeat(100);
    const oldTok = 'tok-old-still-subscribed-' + 'o'.repeat(100);
    const droppedTopic = 'web_rem_lit-sun_60_ar';
    const queueDocs = new Map([
      ['q-dead-new-live-old', {
        id: 'q-dead-new-live-old',
        data: {
          token: newTok,
          prevToken: oldTok,
          want: [],
          rem: '',
          drop: droppedTopic,
          createdAt: '2026-12-09T11:50:00Z',
        },
      }],
    ]);

    let run = 1;
    const run2Tokens = new Set();
    const fetchImpl = _makeFairQueueFetch({
      queueDocs,
      existingTopics: { [droppedTopic]: true },
      onIidOp: ({ op, topic, tokens }) => {
        if (run === 2) {
          for (const t of tokens) run2Tokens.add(t);
          return null;
        }
        return new Response(
          JSON.stringify({
            results: tokens.map((t) => {
              if (t === newTok) return { error: 'NOT_REGISTERED' };
              if (t === oldTok && op === 'batchRemove' && topic === droppedTopic) {
                return { error: 'INTERNAL' };
              }
              return {};
            }),
          }),
          { status: 200 },
        );
      },
    });

    await _runDrainWithSa(fetchImpl, '2026-12-09T12:00:00Z');
    assert.equal(queueDocs.size, 1, 'queue doc must remain checkpointed while prevToken cleanup is pending');
    const cp = queueDocs.get('q-dead-new-live-old').data;
    assert.equal(cp.fixedSynced, true, 'dead replacement token fixed ops should be marked synced');
    assert.equal(cp.drop, '', 'dead replacement token drop topics should be cleared');
    assert.equal(cp.prevToken, oldTok, 'prevToken must be preserved for retry');
    assert.equal(cp.prevCleanup, droppedTopic, 'only unfinished prevToken topic should remain');

    run = 2;
    await _runDrainWithSa(fetchImpl, '2026-12-09T12:15:00Z');
    assert.equal(queueDocs.size, 0, 'queue doc should be deleted once prevToken cleanup succeeds');
    assert.ok(run2Tokens.has(oldTok), 'Run 2 must retry prevToken cleanup');
    assert.ok(!run2Tokens.has(newTok), 'Run 2 must not re-send dead replacement token to IID');
  });
});
