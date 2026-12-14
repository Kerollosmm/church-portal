// Comprehensive unit test suite for push_sender.js, push_daily.js, and firestore_rest.js (Node 22+).
// Runs via: node --test tool/push_sender.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import {
  base64UrlEncode,
  base64UrlFromBytes,
  fetchWithRetry,
  fetchWithTimeout,
  fromFirestoreFields,
  fromFirestoreValue,
  isSoftDeleted,
  patchDoc,
  pemToDer,
  toFirestoreFields,
  toFirestoreValue,
} from './firestore_rest.js';
import {
  getCairoNow,
  getSeasonsSpec,
  renderTemplate,
  runDailySeasons,
} from './push_daily.js';
import {
  EXPIRE_WINDOW_MS,
  FCM_CONCURRENCY,
  MAX_FCM_SENDS_PER_RUN,
  MAX_SENT_LOG_SIZE,
  MAX_SUBREQUESTS_PER_RUN,
  parseScheduleRow,
  runPushSender,
  sanitizeNotificationLink,
  sendFcmMessage,
  sentryCheckIn,
} from './push_sender.js';

describe('firestore_rest', () => {
  test('base64Url encoding roundtrip', () => {
    const input = 'Hello, world! 123';
    const b64 = base64UrlEncode(input);
    assert.ok(!b64.includes('+'));
    assert.ok(!b64.includes('/'));
    assert.ok(!b64.includes('='));
  });

  test('Firestore Value converter handles primitives and maps', () => {
    const jsObj = {
      str: 'test',
      int: 42,
      num: 3.14,
      bool: true,
      nil: null,
      arr: ['a', 'b'],
      nested: { k: 'v' },
    };

    const fsFields = toFirestoreFields(jsObj);
    assert.equal(fsFields.str.stringValue, 'test');
    assert.equal(fsFields.int.integerValue, '42');
    assert.equal(fsFields.num.doubleValue, 3.14);
    assert.equal(fsFields.bool.booleanValue, true);
    assert.equal(fsFields.nil.nullValue, null);
    assert.equal(fsFields.arr.arrayValue.values.length, 2);
    assert.equal(fsFields.nested.mapValue.fields.k.stringValue, 'v');

    const back = fromFirestoreFields(fsFields);
    assert.deepEqual(back, jsObj);
  });

  test('isSoftDeleted mirrors Dart rule for decoded and raw REST deletedAt values', () => {
    assert.equal(isSoftDeleted(null), false);
    assert.equal(isSoftDeleted({}), false);
    assert.equal(isSoftDeleted(fromFirestoreFields({})), false);
    assert.equal(isSoftDeleted(fromFirestoreFields({ deletedAt: { nullValue: null } })), false);
    assert.equal(isSoftDeleted({ deletedAt: { nullValue: null } }), false);
    assert.equal(isSoftDeleted(fromFirestoreFields({ deletedAt: { timestampValue: '2026-11-14T10:00:00Z' } })), true);
    assert.equal(isSoftDeleted({ deletedAt: { timestampValue: '2026-11-14T10:00:00Z' } }), true);
  });
});

describe('push_daily', () => {
  test('Cairo time calculation returns valid ISO date and HH:mm', () => {
    const { dateIso, hhmm } = getCairoNow(new Date());
    assert.match(dateIso, /^\d{4}-\d{2}-\d{2}$/);
    assert.match(hhmm, /^[0-2]\d:[0-5]\d$/);
  });

  test('template rendering replaces all placeholders', () => {
    const tpl = 'Starts in {days} days on {date} for {season}!';
    const rendered = renderTemplate(tpl, { days: '3', date: '2026-11-25', season: 'Nativity' });
    assert.equal(rendered, 'Starts in 3 days on 2026-11-25 for Nativity!');
  });

  test('runDailySeasons skips when push is disabled or already run today', async () => {
    const resOff = await runDailySeasons('proj', 'tok', { push: false }, {}, []);
    assert.equal(resOff.skippedReason, 'push_disabled');

    const now = new Date('2026-11-08T10:00:00Z');
    const cairo = getCairoNow(now);
    const resDone = await runDailySeasons(
      'proj',
      'tok',
      { push: true, pushTypes: ['seasons'] },
      { lastSeasonDate: cairo.dateIso },
      [],
      fetch,
      now,
    );
    assert.equal(resDone.skippedReason, 'already_run_today');
  });

  test('runDailySeasons queries seasons and finds due season alerts', async () => {
    const now = new Date('2026-11-08T10:00:00Z');
    const cairo = getCairoNow(now);

    const mockFetch = async (url) => {
      if (url.includes('/seasons')) {
        return {
          ok: true,
          json: async () => ({
            documents: [
              {
                name: 'projects/p/databases/(default)/documents/seasons/nativity-fast',
                fields: {
                  nameAr: { stringValue: 'صوم الميلاد' },
                  nameEn: { stringValue: 'Nativity Fast' },
                  startsAt: { stringValue: `${cairo.dateIso}T00:00:00Z` },
                  active: { booleanValue: true },
                },
              },
            ],
          }),
        };
      }
      throw new Error(`Unexpected url: ${url}`);
    };

    const res = await runDailySeasons(
      'proj',
      'tok',
      { push: true, pushTypes: ['seasons'] },
      { lastSeasonDate: '2026-11-07' },
      [],
      mockFetch,
      now,
    );

    assert.equal(res.lastSeasonDate, cairo.dateIso);
    assert.equal(res.alerts.length, 1);
    assert.equal(res.alerts[0].seasonId, 'nativity-fast');
    assert.equal(res.alerts[0].daysRemaining, 0);
  });

  test('runDailySeasons resolves Cairo date for UTC timestamp startsAt without firing early (#137)', async () => {
    // Cairo midnight 2026-04-12 (EET, UTC+2) is stored as 2026-04-11T22:00:00Z.
    const features = {
      push: true,
      pushTypes: ['seasons'],
      notifyTypes: [['seasons', '09:00', '1', '', '', '', ''].join('\x1f')],
    };
    const makeFetch = (startsAtField) => async (url) => {
      if (url.includes('/seasons')) {
        return {
          ok: true,
          json: async () => ({
            documents: [
              {
                name: 'projects/p/databases/(default)/documents/seasons/easter',
                fields: {
                  nameAr: { stringValue: 'عيد القيامة' },
                  nameEn: { stringValue: 'Easter' },
                  startsAt: startsAtField,
                  active: { booleanValue: true },
                },
              },
            ],
          }),
        };
      }
      throw new Error(`Unexpected url: ${url}`);
    };

    // Cairo 2026-04-10 (2 days before): must NOT fire when daysBefore=1
    const resEarly = await runDailySeasons(
      'proj',
      'tok',
      features,
      {},
      [],
      makeFetch({ stringValue: '2026-04-11T22:00:00Z' }),
      new Date('2026-04-10T08:00:00Z'), // 10:00 Cairo Apr 10
    );
    assert.equal(resEarly.alerts.length, 0);

    // Cairo 2026-04-11 (1 day before): fires with daysRemaining = 1
    const resDueString = await runDailySeasons(
      'proj',
      'tok',
      features,
      {},
      [],
      makeFetch({ stringValue: '2026-04-11T22:00:00Z' }),
      new Date('2026-04-11T08:00:00Z'), // 10:00 Cairo Apr 11
    );
    assert.equal(resDueString.alerts.length, 1);
    assert.equal(resDueString.alerts[0].daysRemaining, 1);
    assert.equal(resDueString.alerts[0].logKey, 'season:easter:2026-04-12:1');

    // Same check with Firestore timestampValue form
    const resDueTs = await runDailySeasons(
      'proj',
      'tok',
      features,
      {},
      [],
      makeFetch({ timestampValue: '2026-04-11T22:00:00Z' }),
      new Date('2026-04-11T08:00:00Z'),
    );
    assert.equal(resDueTs.alerts.length, 1);
    assert.equal(resDueTs.alerts[0].daysRemaining, 1);
    assert.equal(resDueTs.alerts[0].logKey, 'season:easter:2026-04-12:1');

    // Plain YYYY-MM-DD string form passes through unchanged
    const resPlain = await runDailySeasons(
      'proj',
      'tok',
      features,
      {},
      [],
      makeFetch({ stringValue: '2026-04-12' }),
      new Date('2026-04-11T08:00:00Z'),
    );
    assert.equal(resPlain.alerts.length, 1);
    assert.equal(resPlain.alerts[0].daysRemaining, 1);
    assert.equal(resPlain.alerts[0].logKey, 'season:easter:2026-04-12:1');

    // Summer EEST (UTC+3): Cairo midnight 2026-08-01 is stored as 2026-07-31T21:00:00Z
    const resSummer = await runDailySeasons(
      'proj',
      'tok',
      features,
      {},
      [],
      makeFetch({ stringValue: '2026-07-31T21:00:00Z' }),
      new Date('2026-08-01T07:00:00Z'), // 10:00 Cairo Aug 1
    );
    assert.equal(resSummer.alerts.length, 1);
    assert.equal(resSummer.alerts[0].daysRemaining, 0);
    assert.equal(resSummer.alerts[0].logKey, 'season:easter:2026-08-01:0');
  });

  test('runDailySeasons skips soft-deleted seasons while keeping deletedAt null/missing (#138)', async () => {
    const now = new Date('2026-11-08T10:00:00Z');
    const cairo = getCairoNow(now);

    const mockFetch = async (url) => {
      if (url.includes('/seasons')) {
        return {
          ok: true,
          json: async () => ({
            documents: [
              {
                name: 'projects/p/databases/(default)/documents/seasons/deleted-season',
                fields: {
                  nameAr: { stringValue: 'موسم محذوف' },
                  nameEn: { stringValue: 'Deleted Season' },
                  startsAt: { timestampValue: `${cairo.dateIso}T00:00:00Z` },
                  active: { booleanValue: true },
                  deletedAt: { timestampValue: '2026-11-08T09:59:55Z' },
                },
              },
              {
                name: 'projects/p/databases/(default)/documents/seasons/restored-season',
                fields: {
                  nameAr: { stringValue: 'موسم مستعاد' },
                  nameEn: { stringValue: 'Restored Season' },
                  startsAt: { timestampValue: `${cairo.dateIso}T00:00:00Z` },
                  active: { booleanValue: true },
                  deletedAt: { nullValue: null },
                },
              },
              {
                name: 'projects/p/databases/(default)/documents/seasons/active-season',
                fields: {
                  nameAr: { stringValue: 'موسم قائم' },
                  nameEn: { stringValue: 'Active Season' },
                  startsAt: { timestampValue: `${cairo.dateIso}T00:00:00Z` },
                  active: { booleanValue: true },
                },
              },
            ],
          }),
        };
      }
      throw new Error(`Unexpected url: ${url}`);
    };

    const res = await runDailySeasons(
      'proj',
      'tok',
      { push: true, pushTypes: ['seasons'] },
      { lastSeasonDate: '2026-11-07' },
      [],
      mockFetch,
      now,
    );

    assert.deepEqual(
      res.alerts.map((a) => a.seasonId),
      ['restored-season', 'active-season'],
    );
  });
});

describe('push_sender', () => {
  const fakeSa = {
    project_id: 'test-project',
    client_email: 'test-sa@test-project.iam.gserviceaccount.com',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC7\n-----END PRIVATE KEY-----',
  };

  test('parseScheduleRow validates and extracts 9 fields', () => {
    const valid = 'row1\x1f2026-11-08T18:00:00Z\x1fall\x1fعنوان\x1fTitle\x1fنص\x1fBody\x1f/mass-schedule\x1flit-123';
    const parsed = parseScheduleRow(valid);
    assert.ok(parsed);
    assert.equal(parsed.id, 'row1');
    assert.equal(parsed.targets, 'all');
    assert.equal(parsed.titleAr, 'عنوان');
    assert.equal(parsed.link, '/mass-schedule');
    assert.equal(parsed.eventKey, 'lit-123');

    assert.equal(parseScheduleRow('bad-row'), null);
  });

  test('parseScheduleRow and sanitizeNotificationLink reject // and backslashes', () => {
    assert.equal(sanitizeNotificationLink('/'), '/');
    assert.equal(sanitizeNotificationLink('/church-education/id?ref=1&q=%20%2F%5C#hash'), '/church-education/id?ref=1&q=%20%2F%5C#hash');
    assert.equal(sanitizeNotificationLink('/\\example.org/canary'), '/');
    assert.equal(sanitizeNotificationLink('//example.org'), '/');
    assert.equal(sanitizeNotificationLink('/foo\\bar'), '/');
    assert.equal(sanitizeNotificationLink('https://evil.com'), '/');

    for (const badLink of ['/\\example.org/canary', '//example.org', '/foo\\bar']) {
      const row = `row1\x1f2026-11-08T18:00:00Z\x1fall\x1fعنوان\x1fTitle\x1fنص\x1fBody\x1f${badLink}\x1flit-123`;
      const parsed = parseScheduleRow(row);
      assert.ok(parsed);
      assert.equal(parsed.link, '/');
    }
  });

  test('sentryCheckIn fails open on network errors', async () => {
    const failingFetch = async () => {
      throw new Error('Sentry network error');
    };
    await sentryCheckIn('https://sentry.io/crons/123', 'in_progress', failingFetch);
  });

  test('runPushSender stops cleanly when master push toggle is off', async () => {
    const mockFetch = async (url) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: { push: { booleanValue: false } },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: { health: { mapValue: { fields: {} } } },
                },
              },
            ]),
        };
      }
      return { ok: true, json: async () => ({}) };
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(fakeSa) },
      { fetchImpl: mockFetch, mintToken: async () => 'mock-tok' },
    );

    assert.equal(res.status, 'skipped');
    assert.equal(res.reason, 'push_disabled');
  });

  test('runPushSender processes due event pushes and enforces 16-send cap', async () => {
    const now = new Date('2026-11-08T18:00:00Z');
    const fcmCalls = [];
    const patches = [];

    // Create 6 due rows (each needs 4 topics = 24 topics total, should cap at 16 topics = 4 rows)
    const schedule = [];
    for (let i = 1; i <= 6; i++) {
      schedule.push(`r${i}\x1f2026-11-08T17:00:00Z\x1fall\x1fTitle ${i}\x1f\x1fBody ${i}\x1f\x1f/\x1f`);
    }

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: {
                    push: { booleanValue: true },
                    pushTypes: { arrayValue: { values: [{ stringValue: 'announcements' }] } },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: schedule.map((s) => ({ stringValue: s })) } },
                    status: { mapValue: { fields: {} } },
                    sentLog: { arrayValue: { values: [] } },
                  },
                  updateTime: '2026-11-08T17:59:00Z',
                },
              },
            ]),
        };
      }
      if (url.includes('messages:send')) {
        fcmCalls.push(JSON.parse(opts.body));
        return { ok: true, json: async () => ({ name: 'projects/p/messages/msg-123' }) };
      }
      if (opts?.method === 'PATCH') {
        patches.push(JSON.parse(opts.body));
        return { ok: true, json: async () => ({ fields: {}, updateTime: '2026-11-08T18:00:01Z' }) };
      }
      return { ok: true, json: async () => ({}) };
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(fakeSa) },
      {
        fetchImpl: mockFetch,
        now,
        mintToken: async () => 'mock-tok',
      },
    );

    assert.equal(res.status, 'success');
    assert.equal(fcmCalls.length, 16); // exactly capped at 16 topic sends
    assert.equal(res.summary.sentRows, 4); // 4 rows fully sent (4 * 4 = 16)
  });

  test('runPushSender skips rows older than 24 hours (expired)', async () => {
    const now = new Date('2026-11-08T18:00:00Z');
    const fcmCalls = [];

    // Row scheduled 25 hours ago
    const schedule = ['old1\x1f2026-11-07T16:00:00Z\x1fall\x1fExpired\x1f\x1fBody\x1f\x1f/\x1f'];

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: { push: { booleanValue: true }, pushTypes: { arrayValue: { values: [] } } },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: schedule.map((s) => ({ stringValue: s })) } },
                    status: { mapValue: { fields: {} } },
                  },
                },
              },
            ]),
        };
      }
      if (url.includes('messages:send')) {
        fcmCalls.push(url);
        return { ok: true, json: async () => ({ name: 'msg-1' }) };
      }
      if (opts?.method === 'PATCH') {
        return { ok: true, json: async () => ({ fields: {} }) };
      }
      return { ok: true, json: async () => ({}) };
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(fakeSa) },
      { fetchImpl: mockFetch, now, mintToken: async () => 'mock-tok' },
    );

    assert.equal(fcmCalls.length, 0); // Expired row never sent
    assert.equal(res.summary.sentRows, 0);
  });

  test('runPushSender handles 409/412 claim conflict cleanly', async () => {
    const now = new Date('2026-11-08T18:00:00Z');
    const schedule = ['conflict1\x1f2026-11-08T17:00:00Z\x1fall\x1fTitle\x1f\x1fBody\x1f\x1f/\x1f'];

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: {
                    push: { booleanValue: true },
                    pushTypes: { arrayValue: { values: [{ stringValue: 'announcements' }] } },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: [{ stringValue: schedule[0] }] } },
                    status: { mapValue: { fields: {} } },
                  },
                  updateTime: '2026-11-08T17:59:00Z',
                },
              },
            ]),
        };
      }
      if (opts?.method === 'PATCH') {
        // Return 412 precondition failed
        return { status: 412, text: async () => 'Precondition Failed' };
      }
      return { ok: true, json: async () => ({}) };
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(fakeSa) },
      { fetchImpl: mockFetch, now, mintToken: async () => 'mock-tok' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.claimConflict, true);
    assert.equal(res.summary.fcmSends, 0);
  });

  test('runPushSender prunes orphaned status keys not in schedule', async () => {
    const now = new Date('2026-11-08T18:00:00Z');
    let patchedStatus = null;

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: { push: { booleanValue: true }, pushTypes: { arrayValue: { values: [] } } },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: [] } }, // empty schedule
                    status: {
                      mapValue: {
                        fields: {
                          deletedRow: { mapValue: { fields: { state: { stringValue: 'ok' } } } },
                        },
                      },
                    },
                  },
                },
              },
            ]),
        };
      }
      if (opts?.method === 'PATCH') {
        const body = JSON.parse(opts.body);
        patchedStatus = body.fields.status?.mapValue?.fields;
        return { ok: true, json: async () => ({ fields: {} }) };
      }
      return { ok: true, json: async () => ({}) };
    };

    await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(fakeSa) },
      { fetchImpl: mockFetch, now, mintToken: async () => 'mock-tok' },
    );

    assert.ok(patchedStatus);
    assert.equal(Object.keys(patchedStatus).length, 0); // 'deletedRow' pruned!
  });
});

// PR #55: the admin screen (lib/ui/admin/notifications_admin.dart) writes
// exactly these formats; the sender must read them.
describe('admin ↔ sender formats (PR #55)', () => {
  test('a row as the admin saves it (whole-second UTC, Arabic body) is parsed', () => {
    const row = ['ab12cd34', '2026-11-10T07:00:00Z', 'app', 'نهضة العذراء', '', 'تبدأ ٧ مساءً', '', '/church-education/youth', 'meeting-youth'].join('\x1f');
    const r = parseScheduleRow(row);
    assert.ok(r);
    assert.equal(r.atUtc.toISOString(), '2026-11-10T07:00:00.000Z');
    assert.equal(r.targets, 'app');
    assert.equal(r.eventKey, 'meeting-youth');
  });

  test('a seasons row saved by the admin (time + days before) drives the daily alert spec', () => {
    const spec = getSeasonsSpec({ notifyTypes: [['seasons', '08:30', '2', 'موسم {season}', '', '', ''].join('\x1f')] });
    assert.equal(spec.time, '08:30');
    assert.equal(spec.daysBefore, 2);
    assert.equal(spec.titleAr, 'موسم {season}');
    assert.ok(spec.bodyAr.includes('{days}'), 'empty body falls back to the default');
  });

  test('season alerts open an existing route (no /seasons page exists)', () => {
    assert.equal(getSeasonsSpec({}).defaultLink, '/mass-schedule');
  });
});

describe('ADR-060: Web push delivery, condition format, and token caching', () => {
  test('secondsUntilCairoEndOfDay calculates seconds with 300s floor', async () => {
    const { secondsUntilCairoEndOfDay } = await import('./push_sender.js');
    const midDay = new Date('2026-11-15T12:00:00Z').getTime();
    const secs = secondsUntilCairoEndOfDay(midDay);
    assert.ok(secs > 300, 'should be more than 300 seconds from noon');

    // Right before midnight
    const late = new Date('2026-11-15T21:59:58Z').getTime(); // 23:59:58 Cairo
    assert.equal(secondsUntilCairoEndOfDay(late), 300, 'should enforce 300s floor');
  });

  test('secondsUntilCairoEndOfDay is exact across DST (#135)', async () => {
    const { secondsUntilCairoEndOfDay } = await import('./push_sender.js');
    // Winter 14:00 Cairo (EET) -> 23:59:59 Cairo = 21:59:59Z
    assert.equal(secondsUntilCairoEndOfDay(Date.parse('2026-11-15T12:00:00Z')), 35999);
    // Summer 23:00 Cairo (EEST) -> 23:59:59 Cairo = 20:59:59Z same day (was next day before #135)
    assert.equal(secondsUntilCairoEndOfDay(Date.parse('2026-07-15T20:00:00Z')), 3599);
    // Fall-back day 2026-10-29: first 23:15 (EEST) must still count the repeated hour,
    // the Cairo day ends at 23:59:59 EET = 21:59:59Z
    assert.equal(secondsUntilCairoEndOfDay(Date.parse('2026-10-29T20:15:00Z')), 6299);
    // Spring-forward eve 2026-04-23 23:00 EET: next day starts at 01:00 EEST = 22:00Z
    assert.equal(secondsUntilCairoEndOfDay(Date.parse('2026-04-23T21:00:00Z')), 3599);
    // Month/year rollover
    assert.equal(secondsUntilCairoEndOfDay(Date.parse('2026-12-31T20:00:00Z')), 7199);
  });

  test('sendFcmMessage injects webpush headers and supports condition', async () => {
    let capturedBody = null;
    const mockFetch = async (url, opts) => {
      capturedBody = JSON.parse(opts.body);
      return { ok: true, json: async () => ({ name: 'projects/p/messages/123' }) };
    };

    const target = { condition: "'web_rem_lit-sun1_60_ar' in topics || 'web_rem_lit-sun1_20261115_60_ar' in topics" };
    const res = await sendFcmMessage(
      'test-project',
      'mock-token',
      target,
      {
        nid: 'rem_123',
        type: 'reminders',
        lang: 'ar',
        title: 'تذكير بالقداس',
        body: 'القداس يبدأ قريبا',
        link: '/liturgy/sun1',
        eventKey: 'lit-sun1',
        sentAt: '2026-11-15T06:00:00Z',
        ttlSeconds: '1800',
      },
      mockFetch,
    );

    assert.equal(res.status, 'ok');
    assert.equal(capturedBody.message.condition, target.condition);
    assert.equal(capturedBody.message.topic, undefined);
    assert.equal(capturedBody.message.webpush.headers.Urgency, 'high');
    assert.equal(capturedBody.message.webpush.headers.TTL, '1800');
    assert.equal(capturedBody.message.android.priority, 'high');
    assert.equal(capturedBody.message.apns.headers['apns-push-type'], 'alert');
    assert.equal(capturedBody.message.apns.headers['apns-priority'], '10');
    assert.equal(capturedBody.message.apns.payload.aps.alert.title, 'تذكير بالقداس');
    assert.equal(capturedBody.message.apns.payload.aps.alert.body, 'القداس يبدأ قريبا');
    assert.equal(capturedBody.message.apns.payload.aps.sound, 'default');
  });

  test('getCachedAccessToken utilizes L1 module cache and L2 PUSH_KV', async () => {
    const { getCachedAccessToken, _resetL1TokenCacheForTesting } = await import('./firestore_rest.js');
    const { generateKeyPairSync } = await import('node:crypto');
    _resetL1TokenCacheForTesting();

    const { privateKey } = generateKeyPairSync('rsa', {
      modulusLength: 2048,
      privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
    });

    const mockSa = {
      client_email: 'kv-test@example.com',
      private_key: privateKey,
    };

    let kvStore = new Map();
    const env = {
      PUSH_KV: {
        get: async (k) => kvStore.get(k) || null,
        put: async (k, v) => kvStore.set(k, JSON.parse(v)),
      },
    };

    let fetchCount = 0;
    const fakeFetch = async () => {
      fetchCount++;
      return new Response(JSON.stringify({ access_token: `token-${fetchCount}` }), { status: 200 });
    };

    const now = Date.now();
    // 1. Initial call mints and populates L1 + L2
    const tok1 = await getCachedAccessToken(mockSa, env, fakeFetch, now);
    assert.equal(tok1, 'token-1');
    assert.equal(fetchCount, 1);

    // 2. Immediate call hits L1 cache (no fetch, no KV)
    const tok2 = await getCachedAccessToken(mockSa, env, fakeFetch, now + 1000);
    assert.equal(tok2, 'token-1');
    assert.equal(fetchCount, 1);

    // 3. Reset L1 to simulate new cold-start isolate: hits L2 PUSH_KV
    _resetL1TokenCacheForTesting();
    const tok3 = await getCachedAccessToken(mockSa, env, fakeFetch, now + 2000);
    assert.equal(tok3, 'token-1');
    assert.equal(fetchCount, 1); // Served from KV, zero network fetch!
  });

  test('runPushSender dispatches due web reminders with condition and stamps remindersSent', async () => {
    const now = new Date('2026-11-15T07:00:00Z');
    let capturedSends = [];
    let patchedData = null;

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: { push: { booleanValue: true } },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: [] } },
                    remindersSent: { mapValue: { fields: {} } },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/meta/push_plan',
                  fields: {
                    reminderPlan: {
                      arrayValue: {
                        values: [
                          {
                            mapValue: {
                              fields: {
                                tKey: { stringValue: 'lit-sun1' },
                                serviceStartMs: { integerValue: String(now.getTime() + 60 * 60 * 1000) }, // 1 hour ahead
                                leads: { arrayValue: { values: [{ integerValue: '60' }] } },
                                languages: { arrayValue: { values: [{ stringValue: 'ar' }] } },
                                titleAr: { stringValue: 'قداس الأحد' },
                                titleEn: { stringValue: 'Sunday Liturgy' },
                                bodyAr: { stringValue: 'يبدأ القداس بعد ساعة' },
                                bodyEn: { stringValue: 'Liturgy starts in an hour' },
                                yyyymmdd: { stringValue: '20261115' },
                                link: { stringValue: '/liturgy/sun1' },
                              },
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/meta/push_topics',
                  fields: {
                    topics: {
                      mapValue: {
                        fields: {
                          'web_rem_lit-sun1_60_ar': { booleanValue: true },
                          'web_rem_lit-sun1_20261115_60_ar': { booleanValue: true },
                        },
                      },
                    },
                  },
                },
              },
            ]),
        };
      }
      if (url.includes('fcm.googleapis.com')) {
        const body = JSON.parse(opts.body);
        capturedSends.push(body);
        return { ok: true, json: async () => ({ name: 'msg/123' }) };
      }
      if (opts?.method === 'PATCH') {
        patchedData = JSON.parse(opts.body);
        return { ok: true, json: async () => ({ fields: {} }) };
      }
      return { ok: true, json: async () => ({}) };
    };

    const fakeSa = {
      client_email: 'test@sa.test',
      private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(fakeSa) },
      { fetchImpl: mockFetch, now, mintToken: async () => 'mock-tok' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.remindersSent, 1);
    assert.equal(capturedSends.length, 1);
    assert.ok(capturedSends[0].message.condition.includes("'web_rem_lit-sun1_60_ar' in topics"));
    assert.ok(capturedSends[0].message.condition.includes("'web_rem_lit-sun1_20261115_60_ar' in topics"));
    assert.ok(patchedData.fields.remindersSent.mapValue.fields['lit-sun1:20261115:60:ar']);
  });

  test('runPushSender skips web reminders when features.pushTypes excludes reminders', async () => {
    const now = new Date('2026-11-15T07:00:00Z');
    const capturedSends = [];

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: {
                    push: { booleanValue: true },
                    pushTypes: {
                      arrayValue: {
                        values: [{ stringValue: 'announcements' }, { stringValue: 'seasons' }],
                      },
                    },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: [] } },
                    remindersSent: { mapValue: { fields: {} } },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/meta/push_plan',
                  fields: {
                    reminderPlan: {
                      arrayValue: {
                        values: [
                          {
                            mapValue: {
                              fields: {
                                tKey: { stringValue: 'lit-sun1' },
                                serviceStartMs: { integerValue: String(now.getTime() + 60 * 60 * 1000) },
                                leads: { arrayValue: { values: [{ integerValue: '60' }] } },
                                languages: { arrayValue: { values: [{ stringValue: 'ar' }] } },
                                titleAr: { stringValue: 'قداس الأحد' },
                                titleEn: { stringValue: 'Sunday Liturgy' },
                                bodyAr: { stringValue: 'يبدأ القداس بعد ساعة' },
                                bodyEn: { stringValue: 'Liturgy starts in an hour' },
                                yyyymmdd: { stringValue: '20261115' },
                                link: { stringValue: '/mass-schedule' },
                              },
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/meta/push_topics',
                  fields: { topics: { mapValue: { fields: {} } } },
                },
              },
            ]),
        };
      }
      if (url.includes('fcm.googleapis.com')) {
        capturedSends.push(JSON.parse(opts.body));
        return { ok: true, json: async () => ({ name: 'msg/123' }) };
      }
      if (opts?.method === 'PATCH') {
        return { ok: true, json: async () => ({ fields: {} }) };
      }
      return { ok: true, json: async () => ({}) };
    };

    const localFakeSa = {
      client_email: 'test@sa.test',
      private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(localFakeSa) },
      { fetchImpl: mockFetch, now, mintToken: async () => 'mock-tok' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.remindersSent, 0);
    assert.equal(capturedSends.length, 0);
  });

  test('runPushSender skips web reminders when features.pushTypes is explicitly empty []', async () => {
    const now = new Date('2026-11-15T07:00:00Z');
    const capturedSends = [];

    const mockFetch = async (url, opts) => {
      if (url.includes(':batchGet')) {
        return {
          ok: true,
          text: async () =>
            JSON.stringify([
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/features',
                  fields: {
                    push: { booleanValue: true },
                    pushTypes: { arrayValue: {} },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/settings/notifications',
                  fields: {
                    schedule: { arrayValue: { values: [] } },
                    remindersSent: { mapValue: { fields: {} } },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/meta/push_plan',
                  fields: {
                    reminderPlan: {
                      arrayValue: {
                        values: [
                          {
                            mapValue: {
                              fields: {
                                tKey: { stringValue: 'lit-sun1' },
                                serviceStartMs: { integerValue: String(now.getTime() + 60 * 60 * 1000) },
                                leads: { arrayValue: { values: [{ integerValue: '60' }] } },
                                languages: { arrayValue: { values: [{ stringValue: 'ar' }] } },
                                titleAr: { stringValue: 'قداس الأحد' },
                                titleEn: { stringValue: 'Sunday Liturgy' },
                                bodyAr: { stringValue: 'يبدأ القداس بعد ساعة' },
                                bodyEn: { stringValue: 'Liturgy starts in an hour' },
                                yyyymmdd: { stringValue: '20261115' },
                                link: { stringValue: '/mass-schedule' },
                              },
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              },
              {
                found: {
                  name: 'projects/p/databases/(default)/documents/meta/push_topics',
                  fields: { topics: { mapValue: { fields: {} } } },
                },
              },
            ]),
        };
      }
      if (url.includes('fcm.googleapis.com')) {
        capturedSends.push(JSON.parse(opts.body));
        return { ok: true, json: async () => ({ name: 'msg/123' }) };
      }
      if (opts?.method === 'PATCH') {
        return { ok: true, json: async () => ({ fields: {} }) };
      }
      return { ok: true, json: async () => ({}) };
    };

    const localFakeSa = {
      client_email: 'test@sa.test',
      private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(localFakeSa) },
      { fetchImpl: mockFetch, now, mintToken: async () => 'mock-tok' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.remindersSent, 0);
    assert.equal(capturedSends.length, 0);
  });
});

function createCapTestFetch({ schedule, getStatus, setStatus, failFcm, onFcmCall }) {
  return async (url, opts) => {
    if (url.includes(':batchGet')) {
      return {
        ok: true,
        text: async () =>
          JSON.stringify([
            {
              found: {
                name: 'projects/p/databases/(default)/documents/settings/features',
                fields: toFirestoreFields({ push: true, pushTypes: ['announcements'] }),
              },
            },
            {
              found: {
                name: 'projects/p/databases/(default)/documents/settings/notifications',
                fields: toFirestoreFields({ schedule, status: getStatus() }),
              },
            },
            { missing: 'projects/p/databases/(default)/documents/meta/push_plan' },
            { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
          ]),
      };
    }
    if (url.includes('fcm.googleapis.com')) {
      onFcmCall?.();
      return failFcm
        ? { ok: false, status: 500, text: async () => 'transient' }
        : { ok: true, json: async () => ({ name: 'msg/ok' }) };
    }
    if (opts?.method === 'PATCH') {
      const body = JSON.parse(opts.body);
      if (body.fields?.status) setStatus(fromFirestoreFields({ status: body.fields.status }).status);
      return { ok: true, json: async () => ({ updateTime: '2026-11-15T07:00:01Z' }) };
    }
    return { ok: true, json: async () => ({}) };
  };
}

describe('PR 8.F1: retry:subrequest_cap handling', () => {
  test('does not increment attempts or fcmSends on retry:subrequest_cap and delivers on next run', async () => {
    const now = new Date('2026-11-15T07:00:00Z');
    const dueAt = new Date(now.getTime() - 60_000).toISOString();
    const schedule = [1, 2, 3].map((i) =>
      [`n${i}`, dueAt, 'all', `عنوان ${i}`, `Title ${i}`, `نص ${i}`, `Body ${i}`, '/news', `ev${i}`].join('\x1f'),
    );

    let savedStatus = {};
    let fcmHttpCallsRun1 = 0;
    const localFakeSa = {
      client_email: 'test@sa.test',
      private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
    };

    const res1 = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(localFakeSa) },
      {
        fetchImpl: createCapTestFetch({
          schedule,
          getStatus: () => savedStatus,
          setStatus: (s) => { savedStatus = s; },
          failFcm: true,
          onFcmCall: () => { fcmHttpCallsRun1++; },
        }),
        now,
        mintToken: async () => 'mock-tok',
      },
    );

    assert.equal(res1.status, 'success');
    assert.equal(savedStatus.n3.topics.web_announcements_en, 'retry:subrequest_cap');
    assert.equal(savedStatus.n3.attempts.web_announcements_en, undefined);
    assert.ok(res1.summary.fcmSends < 12, `expected fcmSends < 12, got ${res1.summary.fcmSends}`);
    assert.ok(fcmHttpCallsRun1 > 0);

    savedStatus.n3.attempts.web_announcements_en = 2;

    const res2 = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(localFakeSa) },
      {
        fetchImpl: createCapTestFetch({
          schedule,
          getStatus: () => savedStatus,
          setStatus: (s) => { savedStatus = s; },
          failFcm: false,
        }),
        now,
        mintToken: async () => 'mock-tok',
      },
    );

    assert.equal(res2.status, 'success');
    assert.equal(savedStatus.n3.topics.web_announcements_en, 'ok');
    assert.equal(savedStatus.n3.attempts.web_announcements_en, 3);
  });

  test('season alert partial failure retries only missing topics and delays lastSeasonDate', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const state = { savedSentLog: [], savedHealth: {}, failTopic: 'web_seasons_en', sentTopics: [] };
    const fetchImpl = createSeasonTestFetch(state);

    const res1 = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl, now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(res1.status, 'success');
    assert.deepEqual(state.sentTopics, [
      'app_seasons_ar',
      'app_seasons_en',
      'web_seasons_ar',
      'web_seasons_en',
      'web_seasons_en',
      'web_seasons_en',
    ]);
    assert.equal(state.savedHealth.lastSeasonDate, undefined);
    assert.equal(state.savedSentLog[0].split('\x1f')[2], 'partial');
    assert.equal(state.savedSentLog[0].split('\x1f')[5], 'app_seasons_ar,app_seasons_en,web_seasons_ar');

    state.sentTopics = [];
    state.failTopic = null;
    const res2 = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl, now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(res2.status, 'success');
    assert.deepEqual(state.sentTopics, ['web_seasons_en']);
    assert.equal(state.savedHealth.lastSeasonDate, '2027-01-06');
    assert.equal(state.savedSentLog.length, 1);
    assert.equal(state.savedSentLog[0].split('\x1f')[2], 'complete');
    assert.equal(state.savedSentLog[0].split('\x1f')[6], '2');
  });

  test('seasonAttempts=2 with cap-only tick keeps attempts=2 and non-terminal; real failure marks failed', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const initialPartial =
      'season:nativity:2027-01-06:0\x1f2027-01-06T07:45:00.000Z\x1fpartial\x1fالميلاد\x1fcron\x1fapp_seasons_ar,app_seasons_en\x1f2';

    const capState = {
      savedSentLog: [initialPartial],
      savedHealth: {},
      schedule: makeSixteenSendSchedule(now),
      failTopic: null,
      sentTopics: [],
    };
    await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl: createSeasonTestFetch(capState), now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(capState.savedHealth.lastSeasonDate, undefined);
    const capSeasonEntry = capState.savedSentLog.find((e) => e.startsWith('season:'));
    assert.equal(capSeasonEntry.split('\x1f')[2], 'partial');
    assert.equal(capSeasonEntry.split('\x1f')[6], '2');

    const failState = {
      savedSentLog: [initialPartial],
      savedHealth: {},
      failTopic: 'web_seasons_en',
      sentTopics: [],
    };
    await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl: createSeasonTestFetch(failState), now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(failState.savedHealth.lastSeasonDate, '2027-01-06');
    assert.equal(failState.savedSentLog.length, 1);
    assert.equal(failState.savedSentLog[0].split('\x1f')[2], 'failed');
    assert.equal(failState.savedSentLog[0].split('\x1f')[6], '3');
  });

  test('seasonAttempts=2 with all real sends failing marks failed and stamps lastSeasonDate', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const state = {
      savedSentLog: [
        'season:nativity:2027-01-06:0\x1f2027-01-06T07:45:00.000Z\x1ferror\x1fالميلاد\x1fcron\x1f\x1f2',
      ],
      savedHealth: {},
      failAll: true,
      sentTopics: [],
    };
    await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl: createSeasonTestFetch(state), now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(state.savedHealth.lastSeasonDate, '2027-01-06');
    const parts = state.savedSentLog[0].split('\x1f');
    assert.equal(parts[2], 'failed');
    assert.equal(parts[5], '');
    assert.equal(parts[6], '3');
  });

  test('seasonAttempts=0 with all real sends failing persists error entry with attempts=1 and stays non-terminal', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const state = { savedSentLog: [], savedHealth: {}, failAll: true, sentTopics: [] };
    await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl: createSeasonTestFetch(state), now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(state.savedHealth.lastSeasonDate, undefined);
    assert.equal(state.savedSentLog.length, 1);
    const parts = state.savedSentLog[0].split('\x1f');
    assert.equal(parts[2], 'error');
    assert.equal(parts[5], '');
    assert.equal(parts[6], '1');
  });

  test('seasonAttempts=2 with one real failure and another topic capped in same tick marks failed', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const atIso = new Date(now.getTime() - 60000).toISOString();
    // Consume 15 FCM sends (s0..s2 = 12, s3.web_announcements_ar = 1 -> 13? Wait: s3 has 2 web topics; pre-mark 1 topic ok -> 12+1=13? Add s4 app=2 -> 15!), leaving 1 slot for season before MAX_FCM_SENDS_PER_RUN (16)
    const schedule = [
      `s0\x1f${atIso}\x1fall\x1fT\x1fTE\x1fB\x1fBE\x1f/news\x1fe0`,
      `s1\x1f${atIso}\x1fall\x1fT\x1fTE\x1fB\x1fBE\x1f/news\x1fe1`,
      `s2\x1f${atIso}\x1fall\x1fT\x1fTE\x1fB\x1fBE\x1f/news\x1fe2`,
      `s3\x1f${atIso}\x1fall\x1fT\x1fTE\x1fB\x1fBE\x1f/news\x1fe3`,
    ];
    // Pre-mark 1 topic of s3 ok so s0..s3 sends 4+4+4+3 = 15 sends -> season gets 1 send (web_seasons_ar fails) and 2nd pending hits MAX_FCM_SENDS_PER_RUN (16)
    const state = {
      savedSentLog: [
        'season:nativity:2027-01-06:0\x1f2027-01-06T07:45:00.000Z\x1fpartial\x1fالميلاد\x1fcron\x1fapp_seasons_ar,app_seasons_en\x1f2',
      ],
      savedHealth: {},
      schedule,
      statusMap: { s3: { state: 'partial', topics: { app_announcements_ar: 'ok' } } },
      failTopic: 'web_seasons_ar',
      sentTopics: [],
    };
    await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) },
      { fetchImpl: createSeasonTestFetch(state), now, mintToken: async () => 'mock-tok' },
    );
    assert.equal(state.savedHealth.lastSeasonDate, '2027-01-06');
    const seasonEntry = state.savedSentLog.find((e) => e.startsWith('season:'));
    assert.equal(seasonEntry.split('\x1f')[2], 'failed');
    assert.equal(seasonEntry.split('\x1f')[6], '3');
  });

  test('season A completed today survives trim when season B is partial and A is not re-sent next tick', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const filler = Array.from({ length: 30 }, (_, i) => `ann:${i}\x1f2027-01-06T09:00:00Z\x1fok\x1fإعلان ${i}\x1fcron`);
    const state = {
      savedSentLog: filler,
      savedHealth: {},
      seasonDocs: [makeSeasonDoc('nativity', 'الميلاد', 'Nativity'), makeSeasonDoc('jonah', 'يونان', 'Jonah')],
      failSeasonKey: 'season-jonah',
      sentTopics: [],
      sentEvents: [],
    };
    const fetchImpl = createSeasonTestFetch(state);
    await runPushSender({ FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) }, { fetchImpl, now, mintToken: async () => 'mock-tok' });
    assert.equal(state.savedHealth.lastSeasonDate, undefined);
    assert.equal(state.savedSentLog.length, 30);
    assert.ok(state.savedSentLog.some((e) => e.startsWith('season:nativity:') && e.split('\x1f')[2] === 'complete'));

    state.sentTopics = [];
    state.sentEvents = [];
    state.failSeasonKey = null;
    await runPushSender({ FIREBASE_SERVICE_ACCOUNT: JSON.stringify(SEASON_TEST_SA) }, { fetchImpl, now, mintToken: async () => 'mock-tok' });
    assert.equal(state.savedHealth.lastSeasonDate, '2027-01-06');
    assert.equal(state.sentEvents.includes('season-nativity'), false);
    assert.equal(state.sentEvents.includes('season-jonah'), true);
    assert.equal(state.sentTopics.length, 4);
  });
});

const SEASON_TEST_SA = {
  client_email: 'test@sa.test',
  private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
};

function makeSeasonDoc(id, nameAr, nameEn) {
  return {
    name: `projects/p/databases/(default)/documents/seasons/${id}`,
    fields: {
      key: { stringValue: id },
      nameAr: { stringValue: nameAr },
      nameEn: { stringValue: nameEn },
      active: { booleanValue: true },
      startsAt: { timestampValue: '2027-01-06T00:00:00.000Z' },
    },
  };
}

function makeSixteenSendSchedule(now) {
  const atIso = new Date(now.getTime() - 60000).toISOString();
  return Array.from({ length: 4 }, (_, i) =>
    `s${i}\x1f${atIso}\x1fall\x1fTitle\x1fTitleEn\x1fBody\x1fBodyEn\x1f/news\x1fevt-${i}`,
  );
}

function buildStatusFields(statusMap) {
  const fields = {};
  for (const [k, v] of Object.entries(statusMap)) {
    const topicFields = {};
    for (const [tk, tv] of Object.entries(v.topics)) topicFields[tk] = { stringValue: tv };
    fields[k] = { mapValue: { fields: { state: { stringValue: v.state }, topics: { mapValue: { fields: topicFields } } } } };
  }
  return fields;
}

function buildSeasonBatchResponse(state) {
  const notifFields = {
    sentLog: { arrayValue: { values: state.savedSentLog.map((s) => ({ stringValue: s })) } },
    health: { mapValue: { fields: {} } },
  };
  if (state.savedHealth.lastSeasonDate) {
    notifFields.health.mapValue.fields.lastSeasonDate = { stringValue: state.savedHealth.lastSeasonDate };
  }
  if (state.schedule) {
    notifFields.schedule = { arrayValue: { values: state.schedule.map((s) => ({ stringValue: s })) } };
  }
  if (state.statusMap) {
    notifFields.status = { mapValue: { fields: buildStatusFields(state.statusMap) } };
  }
  const body = JSON.stringify([
    {
      found: {
        name: 'projects/p/databases/(default)/documents/settings/features',
        fields: {
          push: { booleanValue: true },
          pushTypes: {
            arrayValue: {
              values: state.schedule
                ? [{ stringValue: 'seasons' }, { stringValue: 'announcements' }]
                : [{ stringValue: 'seasons' }],
            },
          },
        },
      },
    },
    {
      found: {
        name: 'projects/p/databases/(default)/documents/settings/notifications',
        fields: notifFields,
        updateTime: '2027-01-06T08:00:00Z',
      },
    },
    { missing: 'projects/p/databases/(default)/documents/meta/push_plan' },
    { missing: 'projects/p/databases/(default)/documents/meta/push_topics' },
  ]);
  return { ok: true, text: async () => body, json: async () => JSON.parse(body) };
}

function applySeasonPatch(state, opts) {
  const fields = JSON.parse(opts.body).fields;
  if (fields.sentLog) state.savedSentLog = fields.sentLog.arrayValue.values.map((v) => v.stringValue);
  if (fields.health) {
    const healthFields = fields.health.mapValue.fields;
    if (healthFields.lastSeasonDate) state.savedHealth.lastSeasonDate = healthFields.lastSeasonDate.stringValue;
  }
  return { ok: true, json: async () => ({ fields: {} }) };
}

function shouldFailSeasonFcm(state, msg, eventKey) {
  if (state.failAll) return true;
  if (msg.topic === state.failTopic) return true;
  return Boolean(eventKey && eventKey === state.failSeasonKey);
}

function handleSeasonFcm(state, opts) {
  const msg = JSON.parse(opts.body).message;
  const eventKey = msg.data ? msg.data.eventKey : null;
  state.sentTopics.push(msg.topic);
  if (shouldFailSeasonFcm(state, msg, eventKey)) {
    return { ok: false, status: 500, json: async () => ({ error: 'boom' }) };
  }
  if (state.sentEvents && eventKey) state.sentEvents.push(eventKey);
  return { ok: true, json: async () => ({ name: 'msg/ok' }) };
}

function createSeasonTestFetch(state) {
  return async (url, opts) => {
    if (url.includes(':batchGet')) return buildSeasonBatchResponse(state);
    if (url.includes('/documents/seasons')) {
      return { ok: true, json: async () => ({ documents: state.seasonDocs || [makeSeasonDoc('nativity', 'الميلاد', 'Nativity')] }) };
    }
    if (url.includes('fcm.googleapis.com')) return handleSeasonFcm(state, opts);
    if (opts && opts.method === 'PATCH') return applySeasonPatch(state, opts);
    return { ok: true, json: async () => ({}) };
  };
}

describe('PR 8.2d: fakeFetch request-sequence and subrequest parity', () => {
  const PARITY_SA = {
    project_id: 'parity-proj',
    client_email: 'test@sa.test',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  function makeRecorderFetch(handler) {
    const requests = [];
    const fetchImpl = async (url, opts = {}) => {
      const method = (opts.method || 'GET').toUpperCase();
      requests.push(`${method} ${url}`);
      return handler(url, opts, method);
    };
    return { fetchImpl, requests };
  }

  test('scheduled rows emit exact batchGet -> claim PATCH -> FCM sends -> final PATCH sequence', async () => {
    const now = new Date('2026-11-08T10:00:00Z');
    const dueIso = new Date(now.getTime() - 60_000).toISOString();
    let patchCount = 0;

    const { fetchImpl, requests } = makeRecorderFetch(async (url) => {
      if (url.includes(':batchGet')) {
        const body = JSON.stringify([
          {
            found: {
              name: 'projects/parity-proj/databases/(default)/documents/settings/features',
              fields: { push: { booleanValue: true }, pushTypes: { arrayValue: { values: [{ stringValue: 'announcements' }] } } },
            },
          },
          {
            found: {
              name: 'projects/parity-proj/databases/(default)/documents/settings/notifications',
              fields: {
                schedule: {
                  arrayValue: {
                    values: [
                      { stringValue: `row1\x1f${dueIso}\x1fall\x1fعنوان\x1fTitle\x1fنص\x1fBody\x1f/news\x1fevt1` },
                    ],
                  },
                },
              },
              updateTime: '2026-11-08T09:59:00Z',
            },
          },
          { missing: 'projects/parity-proj/databases/(default)/documents/meta/push_plan' },
          { missing: 'projects/parity-proj/databases/(default)/documents/meta/push_topics' },
        ]);
        return { ok: true, text: async () => body, json: async () => JSON.parse(body) };
      }
      if (url.includes('settings/notifications')) {
        patchCount++;
        return { ok: true, json: async () => ({ updateTime: `2026-11-08T10:00:0${patchCount}Z` }) };
      }
      if (url.includes('fcm.googleapis.com')) {
        return { ok: true, json: async () => ({ name: 'msg/ok' }) };
      }
      throw new Error(`Unexpected URL: ${url}`);
    });

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PARITY_SA) },
      { fetchImpl, now, mintToken: async () => 'tok-sched' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.sentRows, 1);
    assert.equal(res.summary.fcmSends, 4);
    assert.equal(requests.length, 7);
    assert.ok(requests[0].startsWith('POST https://firestore.googleapis.com/v1/projects/parity-proj/databases/(default)/documents:batchGet'));
    assert.ok(requests[1].startsWith('PATCH https://firestore.googleapis.com/v1/projects/parity-proj/databases/(default)/documents/settings/notifications?updateMask.fieldPaths=status'));
    for (let i = 2; i <= 5; i++) {
      assert.equal(requests[i], 'POST https://fcm.googleapis.com/v1/projects/parity-proj/messages:send');
    }
    assert.ok(requests[6].startsWith('PATCH https://firestore.googleapis.com/v1/projects/parity-proj/databases/(default)/documents/settings/notifications?updateMask.fieldPaths=status&updateMask.fieldPaths=sentLog&updateMask.fieldPaths=health&updateMask.fieldPaths=remindersSent'));
  });

  test('daily seasons emit exact batchGet -> seasons GET -> 4 FCM sends -> final PATCH sequence', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const state = {
      savedSentLog: [],
      savedHealth: {},
      seasonDocs: [makeSeasonDoc('nativity', 'الميلاد', 'Nativity')],
      sentTopics: [],
    };
    const baseFetch = createSeasonTestFetch(state);
    const { fetchImpl, requests } = makeRecorderFetch(baseFetch);

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PARITY_SA) },
      { fetchImpl, now, mintToken: async () => 'tok-season' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.dailySeasonsSent, 1);
    assert.equal(res.summary.fcmSends, 4);
    assert.equal(requests.length, 7);
    assert.ok(requests[0].includes(':batchGet'));
    assert.ok(requests[1].startsWith('GET ') && requests[1].includes('/documents/seasons'));
    for (let i = 2; i <= 5; i++) {
      assert.equal(requests[i], 'POST https://fcm.googleapis.com/v1/projects/parity-proj/messages:send');
    }
    assert.ok(requests[6].startsWith('PATCH ') && requests[6].includes('settings/notifications'));
  });

  test('due web reminders emit exact batchGet -> 2 FCM sends -> final PATCH sequence', async () => {
    const now = new Date('2026-11-08T08:00:00Z');
    const serviceStartMs = now.getTime() + 60 * 60 * 1000;

    const { fetchImpl, requests } = makeRecorderFetch(async (url) => {
      if (url.includes(':batchGet')) {
        const body = JSON.stringify([
          {
            found: {
              name: 'projects/parity-proj/databases/(default)/documents/settings/features',
              fields: { push: { booleanValue: true }, pushTypes: { arrayValue: { values: [{ stringValue: 'reminders' }] } } },
            },
          },
          {
            found: {
              name: 'projects/parity-proj/databases/(default)/documents/settings/notifications',
              fields: {},
              updateTime: '2026-11-08T07:55:00Z',
            },
          },
          {
            found: {
              name: 'projects/parity-proj/databases/(default)/documents/meta/push_plan',
              fields: {
                reminderPlan: {
                  arrayValue: {
                    values: [
                      {
                        mapValue: {
                          fields: {
                            tKey: { stringValue: 'mass_sun' },
                            yyyymmdd: { stringValue: '20261108' },
                            serviceStartMs: { integerValue: String(serviceStartMs) },
                            leads: { arrayValue: { values: [{ integerValue: '60' }] } },
                            languages: { arrayValue: { values: [{ stringValue: 'ar' }, { stringValue: 'en' }] } },
                            titleAr: { stringValue: 'قداس الأحد' },
                            titleEn: { stringValue: 'Sunday Mass' },
                            bodyAr: { stringValue: 'يبدأ خلال ساعة' },
                            bodyEn: { stringValue: 'Starts in 1 hour' },
                            link: { stringValue: '/mass-schedule' },
                          },
                        },
                      },
                    ],
                  },
                },
              },
            },
          },
          { missing: 'projects/parity-proj/databases/(default)/documents/meta/push_topics' },
        ]);
        return { ok: true, text: async () => body, json: async () => JSON.parse(body) };
      }
      if (url.includes('fcm.googleapis.com')) {
        return { ok: true, json: async () => ({ name: 'msg/rem' }) };
      }
      if (url.includes('settings/notifications')) {
        return { ok: true, json: async () => ({ updateTime: '2026-11-08T08:00:01Z' }) };
      }
      throw new Error(`Unexpected URL: ${url}`);
    });

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PARITY_SA) },
      { fetchImpl, now, mintToken: async () => 'tok-rem' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.remindersSent, 2);
    assert.equal(res.summary.fcmSends, 2);
    assert.equal(requests.length, 4);
    assert.ok(requests[0].includes(':batchGet'));
    assert.equal(requests[1], 'POST https://fcm.googleapis.com/v1/projects/parity-proj/messages:send');
    assert.equal(requests[2], 'POST https://fcm.googleapis.com/v1/projects/parity-proj/messages:send');
    assert.ok(requests[3].startsWith('PATCH ') && requests[3].includes('settings/notifications'));
  });
});

describe('PR-11.3: patchDoc 400 conflict, fetch retries/timeouts, distinct season nid, and contact alerts', () => {
  const PR113_SA = {
    project_id: 'pr113-proj',
    client_email: 'test@sa.test',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  test('patchDoc treats HTTP 400 FAILED_PRECONDITION with updateTime as isConflict without retrying', async () => {
    let calls = 0;
    const fetchImpl = async () => {
      calls++;
      return new Response(JSON.stringify({ error: { status: 'FAILED_PRECONDITION', message: 'update_time mismatch' } }), { status: 400 });
    };
    await assert.rejects(
      () => patchDoc('p', 't', 'settings/notifications', { health: {} }, ['health'], '2026-11-08T00:00:00Z', fetchImpl),
      (err) => err.isConflict === true && err.status === 400,
    );
    assert.equal(calls, 1);
  });

  test('fetchWithRetry retries transient 503 and recovers, and fetchWithTimeout passes AbortSignal', async () => {
    let calls = 0;
    let sawSignal = false;
    const res = await fetchWithRetry(
      async (_url, init) => {
        calls++;
        if (init?.signal) sawSignal = true;
        if (calls < 3) return new Response('busy', { status: 503 });
        return new Response('ok', { status: 200 });
      },
      'https://example.invalid/test',
      {},
      { maxRetries: 2, baseDelayMs: 5 },
    );
    assert.equal(res.status, 200);
    assert.equal(calls, 3);
    assert.equal(sawSignal, true);

    await assert.rejects(
      () => fetchWithTimeout(
        (_url, init) => new Promise((_res, rej) => init.signal.addEventListener('abort', () => rej(new Error('aborted')))),
        'https://example.invalid/hang',
        {},
        15,
      ),
      /aborted/,
    );
  });

  test('post-send patch failure leaves 10-min claim active so next cron does not re-send FCM', async () => {
    const t0 = new Date('2026-11-08T10:00:00Z');
    const dueIso = new Date(t0.getTime() - 60_000).toISOString();
    let storedStatus = {};
    let fcmCount = 0;
    let patchCount = 0;
    let failPostPatch = true;

    const fetchImpl = async (url, init = {}) => {
      if (url.includes(':batchGet')) {
        const body = JSON.stringify([
          {
            found: {
              name: 'projects/pr113-proj/databases/(default)/documents/settings/features',
              fields: toFirestoreFields({ push: true, pushTypes: ['announcements'] }),
            },
          },
          {
            found: {
              name: 'projects/pr113-proj/databases/(default)/documents/settings/notifications',
              fields: toFirestoreFields({
                schedule: [`row1\x1f${dueIso}\x1fweb\x1fعنوان\x1fTitle\x1fنص\x1fBody\x1f/news\x1fevt1`],
                status: storedStatus,
              }),
              updateTime: '2026-11-08T09:59:00Z',
            },
          },
          { missing: 'projects/pr113-proj/databases/(default)/documents/meta/push_plan' },
          { missing: 'projects/pr113-proj/databases/(default)/documents/meta/push_topics' },
          { missing: 'projects/pr113-proj/databases/(default)/documents/meta/contact_rate' },
        ]);
        return new Response(body, { status: 200 });
      }
      if (url.includes('settings/notifications')) {
        patchCount++;
        if (patchCount === 1) {
          const parsed = fromFirestoreFields(JSON.parse(init.body).fields);
          storedStatus = parsed.status || {};
          return new Response(JSON.stringify({ updateTime: '2026-11-08T10:00:01Z' }), { status: 200 });
        }
        if (failPostPatch) {
          return new Response('unavailable', { status: 503 });
        }
        return new Response(JSON.stringify({ updateTime: '2026-11-08T10:05:01Z' }), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        fcmCount++;
        return new Response(JSON.stringify({ name: 'msg/1' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    await assert.rejects(
      () => runPushSender({ FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PR113_SA) }, { fetchImpl, now: t0, mintToken: async () => 'tok' }),
      /503/,
    );
    assert.equal(fcmCount, 2);

    // 5 minutes later (< 10 min claim): must NOT re-send FCM
    failPostPatch = false;
    const t5 = new Date(t0.getTime() + 5 * 60_000);
    await runPushSender({ FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PR113_SA) }, { fetchImpl, now: t5, mintToken: async () => 'tok' });
    assert.equal(fcmCount, 2);
  });

  test('runDailySeasons produces distinct nid for upcoming vs start-day', async () => {
    const nativityStart = '2027-01-06T16:00:00Z';
    const seasonDoc = {
      id: 'nativity',
      data: {
        nameAr: 'عيد الميلاد',
        nameEn: 'Nativity',
        startsAt: nativityStart,
        active: true,
        announceUpcoming: true,
      },
    };
    const mockFetch = async () => new Response(JSON.stringify({
      documents: [{ name: 'projects/p/databases/(default)/documents/seasons/nativity', fields: toFirestoreFields(seasonDoc.data) }],
    }), { status: 200 });

    const upcomingRes = await runDailySeasons(
      'p', 't',
      { push: true, pushTypes: ['seasons'], notifySeasons: { enabled: true, daysBefore: 3, time: '09:00', titleAr: '{season}', titleEn: '{season}', bodyAr: '{days}', bodyEn: '{days}' } },
      {}, [], mockFetch, new Date('2027-01-03T08:00:00Z'),
    );
    const startRes = await runDailySeasons(
      'p', 't',
      { push: true, pushTypes: ['seasons'], notifySeasons: { enabled: true, daysBefore: 3, time: '09:00', titleAr: '{season}', titleEn: '{season}', bodyAr: '{days}', bodyEn: '{days}' } },
      {}, [], mockFetch, new Date('2027-01-06T08:00:00Z'),
    );
    assert.equal(upcomingRes.alerts.length, 1);
    assert.equal(startRes.alerts.length, 1);
    assert.notEqual(upcomingRes.alerts[0].nid, startRes.alerts[0].nid);
    assert.ok(upcomingRes.alerts[0].nid.endsWith(':upcoming'));
    assert.ok(startRes.alerts[0].nid.endsWith(':start'));
  });

  test('contact alert sends zero-PII FCM notice on new meta/contact_rate.lastMsgId with 0 KV writes and <= 36 subrequests', async () => {
    const fcmPayloads = [];
    let subrequests = 0;
    let kvWrites = 0;
    const kv = {
      get: async () => null,
      put: async () => { kvWrites++; },
    };

    const fetchImpl = async (url, init = {}) => {
      subrequests++;
      if (url.includes(':batchGet')) {
        const reqBody = JSON.parse(init.body);
        if (reqBody.documents.some((d) => d.endsWith('contact_messages/msg-99'))) {
          return new Response(JSON.stringify([{
            found: {
              name: 'projects/pr113-proj/databases/(default)/documents/contact_messages/msg-99',
              fields: toFirestoreFields({
                status: 'new',
                kind: 'booking',
                name: 'SECRET_NAME',
                phone: '01234567890',
                message: 'SECRET_BODY_TEXT',
              }),
            },
          }]), { status: 200 });
        }
        return new Response(JSON.stringify([
          {
            found: {
              name: 'projects/pr113-proj/databases/(default)/documents/settings/features',
              fields: toFirestoreFields({ push: true, pushTypes: [] }),
            },
          },
          { found: { name: 'projects/pr113-proj/databases/(default)/documents/settings/notifications', fields: toFirestoreFields({ health: {} }), updateTime: '2026-11-08T09:59:00Z' } },
          { missing: 'projects/pr113-proj/databases/(default)/documents/meta/push_plan' },
          { missing: 'projects/pr113-proj/databases/(default)/documents/meta/push_topics' },
          { found: { name: 'projects/pr113-proj/databases/(default)/documents/meta/contact_rate', fields: toFirestoreFields({ lastMsgId: 'msg-99' }) } },
        ]), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        fcmPayloads.push(JSON.parse(init.body).message);
        return new Response(JSON.stringify({ name: 'msg/ok' }), { status: 200 });
      }
      if (url.includes('settings/notifications')) {
        return new Response(JSON.stringify({ updateTime: '2026-11-08T10:00:01Z' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PR113_SA), PUSH_KV: kv },
      { fetchImpl, now: new Date('2026-11-08T10:00:00Z'), mintToken: async () => 'tok' },
    );

    assert.equal(res.summary.contactAlertsSent, 1);
    assert.equal(fcmPayloads.length, 2);
    assert.equal(kvWrites, 0);
    assert.ok(subrequests <= MAX_SUBREQUESTS_PER_RUN);
    for (const msg of fcmPayloads) {
      const serialized = JSON.stringify(msg);
      assert.ok(!serialized.includes('SECRET_NAME'));
      assert.ok(!serialized.includes('01234567890'));
      assert.ok(!serialized.includes('SECRET_BODY_TEXT'));
      assert.equal(msg.data.link, '/admin');
    }
  });

  function _pr113ContactDocs(msgId, notifFields) {
    return [
      {
        found: {
          name: 'projects/pr113-proj/databases/(default)/documents/settings/features',
          fields: toFirestoreFields({ push: true, pushTypes: ['announcements'] }),
        },
      },
      {
        found: {
          name: 'projects/pr113-proj/databases/(default)/documents/settings/notifications',
          fields: toFirestoreFields(notifFields),
          updateTime: '2026-11-08T09:59:00Z',
        },
      },
      { missing: 'projects/pr113-proj/databases/(default)/documents/meta/push_plan' },
      { missing: 'projects/pr113-proj/databases/(default)/documents/meta/push_topics' },
      { found: { name: 'projects/pr113-proj/databases/(default)/documents/meta/contact_rate', fields: toFirestoreFields({ lastMsgId: msgId }) } },
    ];
  }

  function _pr113MsgDoc(msgId) {
    return [{
      found: {
        name: `projects/pr113-proj/databases/(default)/documents/contact_messages/${msgId}`,
        fields: toFirestoreFields({ status: 'new', kind: 'contact' }),
      },
    }];
  }

  function _pr113BatchGet(url, init, msgId, notifFields, onMsgFetch) {
    if (!url.includes(':batchGet')) return null;
    const reqBody = JSON.parse(init.body);
    if (reqBody.documents.some((d) => d.endsWith(`contact_messages/${msgId}`))) {
      return onMsgFetch();
    }
    return new Response(JSON.stringify(_pr113ContactDocs(msgId, notifFields)), { status: 200 });
  }

  function _makeContactAlertFetch({ msgId, notifFields, onMsgFetch, onFcm, onPersist }) {
    return async (url, init = {}) => {
      const batch = _pr113BatchGet(url, init, msgId, notifFields, onMsgFetch);
      if (batch) return batch;
      if (url.includes('fcm.googleapis.com')) return onFcm(init);
      if (url.includes('settings/notifications')) return onPersist(init);
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  async function _runContactAlertCase(fetchImpl) {
    return runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(PR113_SA) },
      { fetchImpl, now: new Date('2026-11-08T10:00:00Z'), mintToken: async () => 'tok' },
    );
  }

  test('PR-11.3b: contact alert throw does not skip notification state persistence', async () => {
    let persistedHealth = null;
    let persistCalls = 0;
    const fetchImpl = _makeContactAlertFetch({
      msgId: 'msg-boom',
      notifFields: {
        health: {},
        remindersSent: { 'lit-x:20261108:60:ar': '2026-11-08T09:00:00.000Z' },
        sentLog: ['row1'],
      },
      onMsgFetch: () => { throw new Error('batchGet 503 after retries'); },
      onFcm: () => new Response(JSON.stringify({ name: 'msg/ok' }), { status: 200 }),
      onPersist: (init) => {
        persistCalls++;
        persistedHealth = fromFirestoreFields(JSON.parse(init.body).fields).health || {};
        return new Response(JSON.stringify({ updateTime: '2026-11-08T10:00:01Z' }), { status: 200 });
      },
    });

    const res = await _runContactAlertCase(fetchImpl);
    assert.equal(res.status, 'success');
    assert.equal(persistCalls, 1, 'must persist even when contact alert throws');
    assert.equal(persistedHealth.lastContactMsgId, undefined, 'must not advance lastContactMsgId on throw');
    assert.ok(persistedHealth.lastRunAt, 'health.lastRunAt must be written');
  });

  test('PR-11.3b: lastContactMsgId does not advance when FCM send fails', async () => {
    let persistedHealth = null;
    const fetchImpl = _makeContactAlertFetch({
      msgId: 'msg-fail',
      notifFields: { health: {} },
      onMsgFetch: () => new Response(JSON.stringify(_pr113MsgDoc('msg-fail')), { status: 200 }),
      onFcm: () => new Response(JSON.stringify({ error: { status: 'UNAVAILABLE' } }), { status: 503 }),
      onPersist: (init) => {
        persistedHealth = fromFirestoreFields(JSON.parse(init.body).fields).health || {};
        return new Response(JSON.stringify({ updateTime: '2026-11-08T10:00:01Z' }), { status: 200 });
      },
    });

    const res = await _runContactAlertCase(fetchImpl);
    assert.equal(res.status, 'success');
    assert.equal(res.summary.contactAlertsSent || 0, 0);
    assert.equal(persistedHealth.lastContactMsgId, undefined);
  });

  test('PR-11.3b: lastContactMsgId does not advance when dispatch budget is exhausted', async () => {
    let persistedHealth = null;
    let fcmCalls = 0;
    const dueIso = new Date('2026-11-08T09:50:00Z').toISOString();
    // Fill FCM budget so contact alert cannot complete both language sends.
    const schedule = Array.from({ length: MAX_FCM_SENDS_PER_RUN }, (_, i) =>
      `row${i}\x1f${dueIso}\x1fweb\x1fع${i}\x1fT${i}\x1fن${i}\x1fB${i}\x1f/news\x1fevt${i}`);
    const fetchImpl = _makeContactAlertFetch({
      msgId: 'msg-budget',
      notifFields: { schedule, health: {} },
      onMsgFetch: () => new Response(JSON.stringify(_pr113MsgDoc('msg-budget')), { status: 200 }),
      onFcm: () => {
        fcmCalls++;
        return new Response(JSON.stringify({ name: `msg/${fcmCalls}` }), { status: 200 });
      },
      onPersist: (init) => {
        persistedHealth = fromFirestoreFields(JSON.parse(init.body).fields).health || {};
        return new Response(JSON.stringify({ updateTime: '2026-11-08T10:00:01Z' }), { status: 200 });
      },
    });

    const res = await _runContactAlertCase(fetchImpl);
    assert.equal(res.status, 'success');
    assert.equal(res.summary.contactAlertsSent || 0, 0);
    assert.equal(persistedHealth?.lastContactMsgId, undefined, 'budget skip must not swallow the alert');
  });
});

describe('PR-P1: bounded FCM concurrency and strict <= 35 Worker subrequest budget', () => {
  const P1_SA = {
    project_id: 'p1-proj',
    client_email: 'test@sa.test',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  function _delay(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  function _makeParallelFcmTracker(delayMs = 15, status = 200) {
    let inFlight = 0;
    let maxInFlight = 0;
    let calls = 0;
    const handle = async () => {
      calls++;
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await _delay(delayMs);
      inFlight--;
      if (status >= 500) {
        return new Response(JSON.stringify({ error: { status: 'UNAVAILABLE' } }), { status });
      }
      return new Response(JSON.stringify({ name: `msg/${calls}` }), { status: 200 });
    };
    return {
      handle,
      stats: () => ({ calls, maxInFlight }),
    };
  }

  function _makeP1InitialBatchDocs(dueIso, serviceStartMs) {
    return [
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/features',
          fields: toFirestoreFields({ push: true, pushTypes: ['announcements', 'seasons', 'reminders'] }),
        },
      },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/notifications',
          fields: toFirestoreFields({
            schedule: [
              `rowA\x1f${dueIso}\x1fall\x1fأ\x1fA\x1fنص\x1fBody\x1f/news\x1fevA`,
              `rowB\x1f${dueIso}\x1fweb\x1fب\x1fB\x1fنص\x1fBody\x1f/news\x1fevB`,
            ],
            health: {},
          }),
          updateTime: '2027-01-06T07:55:00Z',
        },
      },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/meta/push_plan',
          fields: toFirestoreFields({
            reminderPlan: [
              {
                tKey: 'lit-sun1',
                yyyymmdd: '20270106',
                serviceStartMs,
                leads: [60],
                languages: ['ar', 'en'],
                titleAr: 'قداس',
                titleEn: 'Liturgy',
                bodyAr: 'يبدأ',
                bodyEn: 'Starts',
                link: '/mass-schedule',
              },
              {
                tKey: 'meeting-youth',
                yyyymmdd: '20270106',
                serviceStartMs: serviceStartMs - 60_000,
                leads: [60],
                languages: ['ar', 'en'],
                titleAr: 'اجتماع',
                titleEn: 'Meeting',
                bodyAr: 'يبدأ',
                bodyEn: 'Starts',
                link: '/church-education/youth',
              },
            ],
          }),
        },
      },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_topics' },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/meta/contact_rate',
          fields: toFirestoreFields({ lastMsgId: 'msg-p1' }),
        },
      },
    ];
  }

  function _handleP1BatchGet(init, dueIso, serviceStartMs) {
    const reqBody = JSON.parse(init.body);
    if (reqBody.documents.some((d) => d.endsWith('contact_messages/msg-p1'))) {
      return new Response(JSON.stringify([{
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/contact_messages/msg-p1',
          fields: toFirestoreFields({ status: 'new', kind: 'message' }),
        },
      }]), { status: 200 });
    }
    return new Response(JSON.stringify(_makeP1InitialBatchDocs(dueIso, serviceStartMs)), { status: 200 });
  }

  function _captureP1NotificationPatch(init, saved) {
    const parsed = fromFirestoreFields(JSON.parse(init.body).fields);
    saved.sentLog = parsed.sentLog ?? saved.sentLog;
    saved.remindersSent = parsed.remindersSent ?? saved.remindersSent;
    saved.health = parsed.health ?? saved.health;
    return new Response(JSON.stringify({ updateTime: '2027-01-06T08:00:01Z' }), { status: 200 });
  }

  function _makeP1ParallelFetch(dueIso, serviceStartMs, tracker, saved) {
    return async (url, init = {}) => {
      if (url.includes(':batchGet')) {
        return _handleP1BatchGet(init, dueIso, serviceStartMs);
      }
      if (url.includes('/documents/seasons')) {
        return new Response(JSON.stringify({
          documents: [makeSeasonDoc('nativity', 'الميلاد', 'Nativity')],
        }), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        return tracker.handle();
      }
      if (url.includes('settings/notifications')) {
        return _captureP1NotificationPatch(init, saved);
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('parallelizes scheduled rows, season alerts, due reminders, and contact admin alerts within FCM_CONCURRENCY', async () => {
    assert.ok(MAX_SUBREQUESTS_PER_RUN <= 35, `MAX_SUBREQUESTS_PER_RUN must be <= 35, got ${MAX_SUBREQUESTS_PER_RUN}`);
    const now = new Date('2027-01-06T08:00:00.000Z');
    const dueIso = new Date(now.getTime() - 60_000).toISOString();
    const serviceStartMs = now.getTime() + 60 * 60 * 1000;
    const tracker = _makeParallelFcmTracker(15, 200);
    const saved = { sentLog: [], remindersSent: {}, health: {} };
    const fetchImpl = _makeP1ParallelFetch(dueIso, serviceStartMs, tracker, saved);

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(P1_SA) },
      { fetchImpl, now, mintToken: async () => 'tok-p1' },
    );

    const { calls, maxInFlight } = tracker.stats();
    assert.equal(res.status, 'success');
    assert.equal(res.summary.sentRows, 2);
    assert.equal(res.summary.dailySeasonsSent, 1);
    assert.equal(res.summary.remindersSent, 4);
    assert.equal(res.summary.contactAlertsSent, 1);
    assert.equal(res.summary.fcmSends, 16);
    assert.equal(calls, 16);
    assert.ok(maxInFlight > 1, `expected parallel FCM sends (maxInFlight=${maxInFlight})`);
    assert.ok(maxInFlight <= FCM_CONCURRENCY, `maxInFlight ${maxInFlight} must not exceed FCM_CONCURRENCY (${FCM_CONCURRENCY})`);
    assert.equal(Object.keys(saved.remindersSent).length, 4);
    assert.equal(saved.health.lastContactMsgId, 'msg-p1');
    assert.equal(saved.health.lastSeasonDate, '2027-01-06');
    // Deterministic sentLog order: rowA unshifted then rowB unshifted, season upserted at front.
    assert.ok(saved.sentLog.some((e) => e.startsWith('rowA\x1f')));
    assert.ok(saved.sentLog.some((e) => e.startsWith('rowB\x1f')));
  });

  function _makeP1WorstCaseBatchDocs(schedule) {
    return [
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/features',
          fields: toFirestoreFields({ push: true, pushTypes: ['announcements', 'seasons', 'reminders'] }),
        },
      },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/notifications',
          fields: toFirestoreFields({ schedule, health: {} }),
          updateTime: '2027-01-06T07:55:00Z',
        },
      },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_plan' },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_topics' },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/meta/contact_rate',
          fields: toFirestoreFields({ lastMsgId: 'msg-overflow' }),
        },
      },
    ];
  }

  function _makeP1WorstCaseFetch(schedule, onSubrequest) {
    return async (url) => {
      onSubrequest();
      if (url.includes('sentry.example')) {
        return new Response('{}', { status: 200 });
      }
      if (url.includes('oauth2.googleapis.com')) {
        return new Response(JSON.stringify({ access_token: 'minted-tok', expires_in: 3600 }), { status: 200 });
      }
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify(_makeP1WorstCaseBatchDocs(schedule)), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        return new Response(JSON.stringify({ error: { status: 'UNAVAILABLE' } }), { status: 503 });
      }
      if (url.includes('settings/notifications')) {
        return new Response(JSON.stringify({ updateTime: '2027-01-06T08:00:01Z' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('worst-case Worker subrequests stay strictly <= 35 with Sentry check-ins, OAuth mint, retries, seasons, reminders, and contact alert', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const dueIso = new Date(now.getTime() - 60_000).toISOString();
    let totalSubrequests = 0;

    const schedule = [1, 2, 3, 4].map((i) =>
      `row${i}\x1f${dueIso}\x1fall\x1fعنوان${i}\x1fT${i}\x1fنص${i}\x1fB${i}\x1f/news\x1fev${i}`,
    );
    const fetchImpl = _makeP1WorstCaseFetch(schedule, () => { totalSubrequests++; });

    const res = await runPushSender(
      {
        FIREBASE_SERVICE_ACCOUNT: JSON.stringify(P1_SA),
        SENTRY_CRONS_URL: 'https://sentry.example/api/cron/check-in',
      },
      {
        fetchImpl,
        now,
        mintToken: async (_sa, f) => {
          await f('https://oauth2.googleapis.com/token', { method: 'POST' });
          return 'minted-tok';
        },
      },
    );

    assert.equal(res.status, 'success');
    assert.ok(
      totalSubrequests <= 35,
      `worst-case Worker subrequests must stay strictly <= 35, got ${totalSubrequests}`,
    );
  });

  function _makeSentryOverlapDocs(pushEnabled) {
    return [
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/features',
          fields: toFirestoreFields({ push: pushEnabled, pushTypes: [] }),
        },
      },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/notifications',
          fields: toFirestoreFields({ schedule: [], health: {} }),
          updateTime: '2027-01-06T07:55:00Z',
        },
      },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_plan' },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_topics' },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/contact_rate' },
    ];
  }

  function _makeSentryOverlapFetch(pushEnabled, events) {
    return async (url) => {
      if (url.includes('status=in_progress')) {
        events.push('sentry_in_progress_start');
        await new Promise((r) => setTimeout(r, 80));
        events.push('sentry_in_progress_end');
        return new Response('{}', { status: 200 });
      }
      if (url.includes('status=ok')) {
        events.push('sentry_ok');
        return new Response('{}', { status: 200 });
      }
      if (url.includes(':batchGet')) {
        events.push('batchGet');
        return new Response(JSON.stringify(_makeSentryOverlapDocs(pushEnabled)), { status: 200 });
      }
      if (url.includes('settings/notifications')) {
        return new Response(JSON.stringify({ updateTime: '2027-01-06T08:00:01Z' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('startup sentryCheckIn(in_progress) overlaps auth and batchGet and settles before sentryCheckIn(ok)', async () => {
    for (const pushEnabled of [true, false]) {
      const events = [];
      const fetchImpl = _makeSentryOverlapFetch(pushEnabled, events);
      const res = await runPushSender(
        {
          FIREBASE_SERVICE_ACCOUNT: JSON.stringify(P1_SA),
          SENTRY_CRONS_URL: 'https://sentry.example/api/cron/check-in',
        },
        {
          fetchImpl,
          now: new Date('2027-01-06T08:00:00.000Z'),
          mintToken: async () => {
            events.push('auth');
            return 'tok-overlap';
          },
        },
      );

      assert.equal(res.status, pushEnabled ? 'success' : 'skipped');
      const startIdx = events.indexOf('sentry_in_progress_start');
      const authIdx = events.indexOf('auth');
      const batchIdx = events.indexOf('batchGet');
      const endIdx = events.indexOf('sentry_in_progress_end');
      const okIdx = events.indexOf('sentry_ok');

      assert.ok(startIdx >= 0 && authIdx > startIdx && batchIdx > authIdx);
      assert.ok(batchIdx < endIdx, `batchGet must run before slow sentry_in_progress resolves: ${events.join(',')}`);
      assert.ok(endIdx < okIdx, `sentry_in_progress must settle before sentry_ok: ${events.join(',')}`);
    }
  });

  test('PR-15.1: emits Sentry Crons error check-in after in_progress settles when runPushSender throws', async () => {
    const events = [];
    const fetchImpl = async (url) => {
      if (url.includes('status=in_progress')) {
        events.push('in_progress_start');
        await new Promise((r) => setTimeout(r, 30));
        events.push('in_progress_end');
        return new Response('{}', { status: 200 });
      }
      if (url.includes('status=error')) {
        events.push('error_checkin');
        return new Response('{}', { status: 200 });
      }
      throw new Error('Firestore batchGet exploded');
    };
    await assert.rejects(
      () =>
        runPushSender(
          {
            FIREBASE_SERVICE_ACCOUNT: JSON.stringify(P1_SA),
            SENTRY_CRONS_URL: 'https://sentry.example/api/cron/check-in',
          },
          { fetchImpl, now: new Date('2027-01-06T08:00:00.000Z'), mintToken: async () => 'tok-err' },
        ),
      /Firestore batchGet exploded/,
    );
    assert.deepEqual(events, ['in_progress_start', 'in_progress_end', 'error_checkin']);
  });

  function _makeBurstBatchDocs(schedule) {
    return [
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/features',
          fields: toFirestoreFields({ push: true, pushTypes: ['announcements'] }),
        },
      },
      {
        found: {
          name: 'projects/p1-proj/databases/(default)/documents/settings/notifications',
          fields: toFirestoreFields({ schedule, health: {} }),
          updateTime: '2027-01-06T07:55:00Z',
        },
      },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_plan' },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/push_topics' },
      { missing: 'projects/p1-proj/databases/(default)/documents/meta/contact_rate' },
    ];
  }

  test('slow/retrying FCM topic does not stall remaining worker slots from completing other topics', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const dueIso = new Date(now.getTime() - 60_000).toISOString();
    const schedule = [1, 2, 3].map((i) =>
      `slow${i}\x1f${dueIso}\x1fall\x1fعنوان${i}\x1fT${i}\x1fنص${i}\x1fB${i}\x1f/news\x1fev${i}`,
    );

    let firstSlowAttempts = 0;
    const completedOrder = [];
    const fetchImpl = async (url, init = {}) => {
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify(_makeBurstBatchDocs(schedule)), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        const msg = JSON.parse(init.body).message;
        const key = `${msg.data.nid}:${msg.topic}`;
        if (key === 'slow1:app_announcements_ar' && firstSlowAttempts === 0) {
          firstSlowAttempts++;
          return new Response(JSON.stringify({ error: { status: 'UNAVAILABLE' } }), { status: 503 });
        }
        await new Promise((r) => setTimeout(r, 15));
        completedOrder.push(key);
        return new Response(JSON.stringify({ name: 'projects/p1-proj/messages/ok' }), { status: 200 });
      }
      if (url.includes('settings/notifications')) {
        return new Response(JSON.stringify({ updateTime: '2027-01-06T08:00:01Z' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(P1_SA) },
      { fetchImpl, now, mintToken: async () => 'tok-slow' },
    );

    assert.equal(res.status, 'success');
    assert.equal(res.summary.fcmSends, 12);
    assert.equal(completedOrder.length, 12);
    // The retrying topic (300ms backoff) must finish last while the other 11 complete across remaining slots.
    assert.equal(completedOrder[completedOrder.length - 1], 'slow1:app_announcements_ar');
  });

  test('16-send FCM burst achieves >2.5x wall-clock speedup over serial baseline within FCM_CONCURRENCY', async () => {
    const now = new Date('2027-01-06T08:00:00.000Z');
    const dueIso = new Date(now.getTime() - 60_000).toISOString();
    const schedule = [1, 2, 3, 4].map((i) =>
      `burst${i}\x1f${dueIso}\x1fall\x1fعنوان${i}\x1fT${i}\x1fنص${i}\x1fB${i}\x1f/news\x1fev${i}`,
    );

    const perCallMs = 50;
    const tracker = _makeParallelFcmTracker(perCallMs, 200);
    const fetchImpl = async (url) => {
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify(_makeBurstBatchDocs(schedule)), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        return tracker.handle();
      }
      if (url.includes('settings/notifications')) {
        return new Response(JSON.stringify({ updateTime: '2027-01-06T08:00:01Z' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const startMs = Date.now();
    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(P1_SA) },
      { fetchImpl, now, mintToken: async () => 'tok-burst' },
    );
    const elapsedMs = Date.now() - startMs;
    const serialBaselineMs = 16 * perCallMs;
    const { calls, maxInFlight } = tracker.stats();

    assert.equal(res.status, 'success');
    assert.equal(calls, 16);
    assert.equal(maxInFlight, FCM_CONCURRENCY);
    assert.ok(
      elapsedMs < serialBaselineMs / 2.5,
      `expected >2.5x speedup over ${serialBaselineMs}ms serial baseline, got ${elapsedMs}ms`,
    );
  });
});

describe('ADR-162: cross-runtime notification config parity in push_sender', () => {
  const ADR162_SA = {
    project_id: 'adr162-proj',
    client_email: 'test@sa.test',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  function makeAdr162Fetch({ features, notifications, pushPlan, onFcm, onPatch }) {
    return async (url, init = {}) => {
      if (url.includes(':batchGet')) {
        const docs = [
          { found: { name: 'projects/adr162-proj/databases/(default)/documents/settings/features', fields: toFirestoreFields(features) } },
          {
            found: {
              name: 'projects/adr162-proj/databases/(default)/documents/settings/notifications',
              fields: toFirestoreFields(notifications || {}),
              updateTime: '2026-11-08T07:55:00Z',
            },
          },
          pushPlan
            ? { found: { name: 'projects/adr162-proj/databases/(default)/documents/meta/push_plan', fields: toFirestoreFields(pushPlan) } }
            : { missing: 'projects/adr162-proj/databases/(default)/documents/meta/push_plan' },
          { missing: 'projects/adr162-proj/databases/(default)/documents/meta/push_topics' },
          { missing: 'projects/adr162-proj/databases/(default)/documents/meta/contact_rate' },
        ];
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (url.includes('fcm.googleapis.com')) {
        onFcm(JSON.parse(init.body).message);
        return new Response(JSON.stringify({ name: 'msg/ok' }), { status: 200 });
      }
      if (init.method === 'PATCH') {
        onPatch(url, fromFirestoreFields(JSON.parse(init.body).fields));
        return new Response(JSON.stringify({ updateTime: '2026-11-08T08:00:01Z' }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('skips claiming and sending scheduled announcements when announcements is absent from explicit pushTypes', async () => {
    const now = new Date('2026-11-08T08:00:00Z');
    const dueIso = new Date(now.getTime() - 60_000).toISOString();
    const sent = [];
    const patches = [];

    const fetchImpl = makeAdr162Fetch({
      features: { push: true, pushTypes: ['reminders'] },
      notifications: { schedule: [`row1\x1f${dueIso}\x1fall\x1fعنوان\x1fTitle\x1fنص\x1fBody\x1f/\x1f`] },
      onFcm: (m) => sent.push(m),
      onPatch: (_u, fields) => patches.push(fields),
    });

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(ADR162_SA) },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );

    assert.equal(res.status, 'success');
    assert.equal(sent.length, 0);
    assert.equal(res.summary.sentRows, 0);
    assert.equal(patches.length, 1, 'must not issue a claim PATCH before final state persist');
    assert.deepEqual(patches[0].status, {});
  });

  test('filters reminderPlan by reminderSources immediately and resolves per-lead templates + legacy fallback', async () => {
    const now = new Date('2026-11-08T08:00:00Z');
    const serviceStartMs = now.getTime() + 60 * 60 * 1000;
    const sent = [];

    const fetchImpl = makeAdr162Fetch({
      features: {
        push: true,
        pushTypes: ['reminders'],
        reminderSources: 'lit,day',
        notifyTypes: [
          'reminders\x1f\x1f\x1fتنبيه ({lead}): {event}\x1fAlert ({lead}): {event}\x1f{time} {place} ({date})\x1f{time} {place} ({date})',
        ],
      },
      pushPlan: {
        reminderPlan: [
          {
            tKey: 'lit-sun-1',
            yyyymmdd: '20261108',
            serviceStartMs,
            leads: [60],
            languages: ['ar', 'en'],
            titleAr: 'old',
            titleEn: 'old',
            bodyAr: 'old',
            bodyEn: 'old',
            tplVars: {
              eventAr: 'قداس الأحد',
              eventEn: 'Sunday Liturgy',
              timeAr: '11:00 ص',
              timeEn: '11:00 AM',
              placeAr: 'الكنيسة الكبرى',
              placeEn: 'Main Church',
              date: '2026-11-08',
            },
            link: '/mass-schedule',
          },
          {
            tKey: 'meeting-youth',
            yyyymmdd: '20261108',
            serviceStartMs,
            leads: [60],
            languages: ['ar', 'en'],
            titleAr: 'اجتماع الشباب',
            titleEn: 'Youth Meeting',
            bodyAr: 'disabled',
            bodyEn: 'disabled',
            link: '/church-education/youth',
          },
          {
            tKey: 'day-legacy',
            yyyymmdd: '20261108',
            serviceStartMs,
            leads: [60],
            languages: ['ar'],
            titleAr: 'تذكير قديم',
            titleEn: 'Legacy Reminder',
            bodyAr: 'يبدأ {lead}',
            bodyEn: 'Starts {lead}',
            link: '/',
          },
        ],
      },
      onFcm: (m) => sent.push(m),
      onPatch: () => {},
    });

    const res = await runPushSender(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(ADR162_SA) },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );

    assert.equal(res.status, 'success');
    assert.equal(sent.length, 3, '2 langs for lit-sun-1 + 1 lang for day-legacy; meeting-youth skipped');
    const litAr = sent.find((m) => m.data.eventKey === 'lit-sun-1' && m.data.lang === 'ar');
    const litEn = sent.find((m) => m.data.eventKey === 'lit-sun-1' && m.data.lang === 'en');
    const dayAr = sent.find((m) => m.data.eventKey === 'day-legacy');
    assert.equal(litAr.data.title, 'تنبيه (قبل ساعة): قداس الأحد');
    assert.equal(litAr.data.body, '11:00 ص الكنيسة الكبرى (2026-11-08)');
    assert.equal(litEn.data.title, 'Alert (1 hour before): Sunday Liturgy');
    assert.equal(litEn.data.body, '11:00 AM Main Church (2026-11-08)');
    assert.equal(dayAr.data.body, 'يبدأ قبل ساعة');
  });
});