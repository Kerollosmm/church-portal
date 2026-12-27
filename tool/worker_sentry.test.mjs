// Unit tests for shared Cloudflare Worker Sentry helper and PII scrubbing (ADR-034).
// Runs via: node --test tool/worker_sentry.test.mjs

import { beforeEach, describe, test } from 'node:test';
import assert from 'node:assert/strict';

import worker from './cf_push_worker.js';
import { runPushSender } from './push_sender.js';
import {
  _resetWorkerSentryCooldownsForTesting,
  buildSentryStoreRequest,
  reportWorkerSentryEvent,
  scrubSentryText,
} from './worker_sentry.js';

const TEST_DSN = 'https://pubKey123@o456.ingest.sentry.io/789';

describe('worker_sentry scrubSentryText (ADR-034)', () => {
  test('redacts private keys, Bearer headers, JWTs, URL userinfo, and emails', () => {
    const raw = [
      '-----BEGIN PRIVATE KEY-----abc123def456-----END PRIVATE KEY-----',
      'Authorization: Bearer my.secret.bearer',
      'jwt=eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMjMifQ.sig_abc-123',
      'https://admin:hunter2@db.example.com/path',
      'mail=parishioner.name+1@example.org',
    ].join(' ');
    const scrubbed = scrubSentryText(raw);
    assert.ok(!scrubbed.includes('abc123def456'));
    assert.ok(!scrubbed.includes('my.secret.bearer'));
    assert.ok(!scrubbed.includes('eyJhbGciOiJSUzI1NiJ9'));
    assert.ok(!scrubbed.includes('hunter2'));
    assert.ok(!scrubbed.includes('parishioner.name+1@example.org'));
    assert.ok(scrubbed.includes('[REDACTED_PRIVATE_KEY]'));
    assert.ok(scrubbed.includes('[REDACTED_JWT]'));
    assert.ok(scrubbed.includes('[REDACTED_EMAIL]'));
  });

  test('strips URL ?query and #fragment while preserving scheme, host, and path', () => {
    const raw = [
      'Fetch failed at https://api.example.com/v1/items?key=secretVal&email=a@b.co#fragSecret',
      'http://host.test/p#onlyFrag',
      'https://host.test/path?token=shortSecret&uid=privateUser',
      'https://host.test/path?token=shortSecret&amp;uid=privateHtmlUser',
    ].join(' ');
    const scrubbed = scrubSentryText(raw);
    assert.ok(scrubbed.includes('https://api.example.com/v1/items'));
    assert.ok(scrubbed.includes('http://host.test/p'));
    assert.ok(scrubbed.includes('https://host.test/path'));
    assert.ok(!scrubbed.includes('secretVal'));
    assert.ok(!scrubbed.includes('a@b.co'));
    assert.ok(!scrubbed.includes('fragSecret'));
    assert.ok(!scrubbed.includes('onlyFrag'));
    assert.ok(!scrubbed.includes('shortSecret'));
    assert.ok(!scrubbed.includes('privateUser'));
    assert.ok(!scrubbed.includes('privateHtmlUser'));
    assert.ok(!scrubbed.includes('?'));
    assert.ok(!scrubbed.includes('#'));
  });

  test('redacts Google AIza API keys, FCM tokens, and long opaque tokens', () => {
    const apiKey = 'AIza' + 'SyD1234567890_abcdefghijklmnopqrstu';
    assert.equal(apiKey.length, 39);
    const shortFcm = 'APA91b' + 'X'.repeat(30);
    const longToken = 'fcm_' + 'a1B2_'.repeat(22);
    const midToken = 'tkn_' + 'b2C3'.repeat(16);

    const scrubbed = scrubSentryText(`k=${apiKey} fcm=${shortFcm} long=${longToken} mid=${midToken}`);
    assert.ok(!scrubbed.includes(apiKey));
    assert.ok(!scrubbed.includes(shortFcm));
    assert.ok(!scrubbed.includes(longToken));
    assert.ok(!scrubbed.includes(midToken));
    assert.ok(scrubbed.includes('[REDACTED_API_KEY]'));
    assert.ok(scrubbed.includes('[REDACTED_TOKEN]'));
  });

  test('redacts labeled secrets (api_key=, token=, password=, authorization:)', () => {
    const raw = [
      'api_key=super_secret_key_1',
      'token=tok_val_2',
      'password=myPassword3',
      'authorization: Basic dXNlcjpwYXNz',
      'authorization: RawSchemeSecret4',
      'secret="quotedSecret5"',
    ].join(' ');
    const scrubbed = scrubSentryText(raw);
    assert.ok(!scrubbed.includes('super_secret_key_1'));
    assert.ok(!scrubbed.includes('tok_val_2'));
    assert.ok(!scrubbed.includes('myPassword3'));
    assert.ok(!scrubbed.includes('dXNlcjpwYXNz'));
    assert.ok(!scrubbed.includes('RawSchemeSecret4'));
    assert.ok(!scrubbed.includes('quotedSecret5'));
  });

  test('redacts Arabic-Indic, Persian, and Latin 7+ digit phone numbers while keeping short numbers and ISO dates', () => {
    const raw =
      'date=2026-12-27 code=503 short=123456 lat=+20 122 345 6789 intl=+ 20 122 345 6789 dash=03-548-1234 plain=1234567 ar=٠١٢٢٣٤٥٦٧٨٩ fa=۰۹۱۲۳۴۵۶۷۸۹';
    const scrubbed = scrubSentryText(raw);
    assert.ok(scrubbed.includes('2026-12-27'));
    assert.ok(scrubbed.includes('code=503'));
    assert.ok(scrubbed.includes('short=123456'));
    assert.ok(!scrubbed.includes('122 345 6789'));
    assert.ok(!scrubbed.includes('03-548-1234'));
    assert.ok(!scrubbed.includes('1234567'));
    assert.ok(!scrubbed.includes('٠١٢٢٣٤٥٦٧٨٩'));
    assert.ok(!scrubbed.includes('۰۹۱۲۳۴۵۶۷۸۹'));
    assert.ok(scrubbed.includes('[REDACTED_PHONE]'));

    // Guard against quadratic whitespace backtracking (SonarCloud / CodeRabbit).
    const start = performance.now();
    scrubSentryText(' '.repeat(16000) + 'end');
    assert.ok(performance.now() - start < 50, 'scrubSentryText must stay linear on long whitespace');
  });

  test('redacts IPv4 and IPv6 addresses while keeping HH:MM:SS timestamps intact', () => {
    const raw = [
      'time=12:34:56',
      'note:12:34:56',
      'v4=192.0.2.15',
      'full=2001:0db8:85a3:0000:0000:8a2e:0370:7334',
      'peer:2001:0db8:85a3:0000:0000:8a2e:0370:7334',
      'comp=2001:db8::1',
      'peer:2001:db8::2',
      'peer: 2001:db8::3',
      'peer=2001:db8::4',
      'peer:::1',
      'loop=::1',
      'zone=fe80::1%eth0',
      'mapped=::ffff:192.0.2.1',
    ].join(' ');
    const scrubbed = scrubSentryText(raw);
    assert.ok(scrubbed.includes('time=12:34:56'));
    assert.ok(scrubbed.includes('note:12:34:56'));
    assert.ok(!scrubbed.includes('192.0.2.15'));
    assert.ok(!scrubbed.includes('2001:0db8:85a3:0000:0000:8a2e:0370:7334'));
    assert.ok(!scrubbed.includes('2001:db8::1'));
    assert.ok(!scrubbed.includes('2001:db8::2'));
    assert.ok(!scrubbed.includes('2001:db8::3'));
    assert.ok(!scrubbed.includes('2001:db8::4'));
    assert.ok(!scrubbed.includes('::1'));
    assert.ok(!scrubbed.includes('fe80::1%eth0'));
    assert.ok(!scrubbed.includes('::ffff:192.0.2.1'));
    assert.ok(scrubbed.includes('[REDACTED_IP]'));
  });

  test('buildSentryStoreRequest scrubs error messages and caps length at 1000 chars', () => {
    const req = buildSentryStoreRequest(TEST_DSN, new Error('fail 2001:db8::1 ' + 'word '.repeat(260)), 'sec');
    assert.ok(req);
    const body = JSON.parse(req.body);
    assert.ok(!body.message.includes('2001:db8::1'));
    assert.equal(body.message.length, 1000);
  });
});

describe('reportWorkerSentryEvent ordering and status handling', () => {
  beforeEach(() => {
    _resetWorkerSentryCooldownsForTesting();
  });

  test('checks !dsn before isCoolingDown so missing/invalid DSN does not poison cooldown', async () => {
    let calls = 0;
    const fetchImpl = async () => {
      calls += 1;
      return new Response('{}', { status: 200 });
    };
    const nowMs = 1_766_000_000_000;

    assert.equal(await reportWorkerSentryEvent({}, new Error('first'), 'assistant', { nowMs, fetchImpl }), false);
    assert.equal(
      await reportWorkerSentryEvent({ SENTRY_DSN: 'not-a-dsn' }, new Error('second'), 'assistant', { nowMs, fetchImpl }),
      false,
    );
    assert.equal(calls, 0);

    // Valid call immediately afterwards at the same timestamp must NOT be cooled down.
    const sent = await reportWorkerSentryEvent({ SENTRY_DSN: TEST_DSN }, new Error('third'), 'assistant', {
      nowMs,
      fetchImpl,
    });
    assert.equal(sent, true);
    assert.equal(calls, 1);

    // Immediate duplicate with valid DSN IS cooled down.
    assert.equal(
      await reportWorkerSentryEvent({ SENTRY_DSN: TEST_DSN }, new Error('fourth'), 'assistant', { nowMs, fetchImpl }),
      false,
    );
    assert.equal(calls, 1);
  });

  test('returns false when Sentry responds with !res.ok or throws, and true when res.ok', async () => {
    const nowMs = 1_766_000_010_000;
    assert.equal(
      await reportWorkerSentryEvent({ SENTRY_DSN: TEST_DSN }, new Error('boom'), 's1', {
        cooldownMs: 0,
        nowMs,
        fetchImpl: async () => new Response('rate limited', { status: 429 }),
      }),
      false,
    );
    assert.equal(
      await reportWorkerSentryEvent({ SENTRY_DSN: TEST_DSN }, new Error('boom'), 's1', {
        cooldownMs: 0,
        nowMs,
        fetchImpl: async () => new Response('server error', { status: 500 }),
      }),
      false,
    );
    assert.equal(
      await reportWorkerSentryEvent({ SENTRY_DSN: TEST_DSN }, new Error('boom'), 's1', {
        cooldownMs: 0,
        nowMs,
        fetchImpl: async () => {
          throw new Error('network down');
        },
      }),
      false,
    );
    assert.equal(
      await reportWorkerSentryEvent({ SENTRY_DSN: TEST_DSN }, new Error('boom'), 's1', {
        cooldownMs: 0,
        nowMs,
        fetchImpl: async () => new Response('{}', { status: 200 }),
      }),
      true,
    );
  });

  test('cf_push_worker.js scrubs console.error output before logging unhandled fetch errors', async () => {
    const origError = console.error;
    const logs = [];
    console.error = (...args) => logs.push(args.map(String).join(' '));
    const secretKey = 'AIza' + 'AbCdEfGhIjKlMnOpQrStUvWxYz012345678';
    try {
      const req = {
        url: 'https://worker.example/assistant',
        method: 'POST',
        headers: {
          get() {
            throw new Error(`boom api_key=${secretKey} phone=+201223456789`);
          },
        },
      };
      const res = await worker.fetch(req, {}, { waitUntil() {} });
      assert.equal(res.status, 500);
      assert.ok(logs.length >= 1);
      const combined = logs.join('\n');
      assert.ok(!combined.includes(secretKey), 'console.error must not contain raw API key');
      assert.ok(!combined.includes('01223456789'), 'console.error must not contain raw phone');
    } finally {
      console.error = origError;
    }
  });

  test('push_sender.js scrubs contact alert console.error and reports to Sentry', async () => {
    const origError = console.error;
    const logs = [];
    const sentryEvents = [];
    console.error = (...args) => logs.push(args.map(String).join(' '));
    const secretPhone = '+201001234567';
    const secretUrl = 'https://firestore.googleapis.com/v1/doc?key=secretQueryVal#frag';

    const fetchImpl = async (url, init) => {
      const u = String(url);
      if (u.includes('sentry.io')) {
        sentryEvents.push(JSON.parse(init.body));
        return new Response('{}', { status: 200 });
      }
      if (u.includes(':batchGet')) {
        const body = JSON.parse(init.body);
        if (body.documents.some((d) => d.endsWith('contact_messages/msg-1'))) {
          throw new Error(`Contact lookup failed at ${secretUrl} phone=${secretPhone}`);
        }
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/asafra-church-portal/databases/(default)/documents/settings/features',
                fields: { push: { booleanValue: true } },
              },
            },
            {
              found: {
                name: 'projects/asafra-church-portal/databases/(default)/documents/settings/notifications',
                fields: {
                  rows: { arrayValue: { values: [] } },
                  health: { mapValue: { fields: {} } },
                },
                updateTime: '2026-12-27T10:00:00Z',
              },
            },
            {
              found: {
                name: 'projects/asafra-church-portal/databases/(default)/documents/meta/contact_rate',
                fields: { lastMsgId: { stringValue: 'msg-1' } },
              },
            },
          ]),
          { status: 200 },
        );
      }
      return new Response('{}', { status: 200 });
    };

    try {
      const res = await runPushSender(
        {
          FIREBASE_PROJECT_ID: 'asafra-church-portal',
          FIREBASE_SERVICE_ACCOUNT: { project_id: 'asafra-church-portal', client_email: 't@sa.test', private_key: 'unused' },
          SENTRY_DSN: TEST_DSN,
        },
        {
          mintToken: async () => 'mock-oauth-token',
          dryRun: true,
          now: new Date('2026-12-27T12:00:00Z'),
          fetchImpl,
        },
      );
      assert.equal(res.status, 'success');
      assert.ok(logs.length >= 1);
      const combined = logs.join('\n');
      assert.ok(!combined.includes('secretQueryVal'));
      assert.ok(!combined.includes('01001234567'));
      assert.equal(sentryEvents.length, 1);
      assert.equal(sentryEvents[0].tags.section, 'contact_admin_alert');
      assert.ok(!sentryEvents[0].message.includes('secretQueryVal'));
      assert.ok(!sentryEvents[0].message.includes('01001234567'));
    } finally {
      console.error = origError;
    }
  });

  test('push_sender.js skips contact_admin_alert Sentry report when it would exceed MAX_SUBREQUESTS_PER_RUN', async () => {
    const origError = console.error;
    const logs = [];
    console.error = (...args) => logs.push(args.map(String).join(' '));
    let totalFetches = 0;
    let sentryFetches = 0;
    let persistFetches = 0;
    let retriesUsed = 0;

    // 1 OAuth + 1 batchGet + 1 claim + 16 FCM sends (8 rows x 2 langs) + 12 single retries = 31 before contact lookup.
    // Contact lookup retries 3x and fails -> count = 34; reservedTrailing = 1 (persist) -> Sentry must be skipped!
    const failedBodies = new Set();
    const dueIso = '2026-12-27T11:55:00.000Z';
    const schedule = Array.from({ length: 8 }, (_, idx) => ({
      stringValue: `row${idx}\x1f${dueIso}\x1fall\x1fعنوان${idx}\x1fT${idx}\x1fنص${idx}\x1fB${idx}\x1f/news\x1fev${idx}`,
    }));

    const fetchImpl = async (url, init) => {
      totalFetches += 1;
      const u = String(url);
      if (u.includes('oauth2.googleapis.com')) {
        return new Response('{"access_token":"mock-oauth-token"}', { status: 200 });
      }
      if (u.includes('sentry.io')) {
        sentryFetches += 1;
        return new Response('{}', { status: 200 });
      }
      if (u.includes('fcm.googleapis.com')) {
        if (!failedBodies.has(init.body) && retriesUsed < 12) {
          failedBodies.add(init.body);
          retriesUsed += 1;
          return new Response('transient', { status: 503 });
        }
        return new Response('{"name":"msg"}', { status: 200 });
      }
      if (u.includes(':batchGet')) {
        const body = JSON.parse(init.body);
        if (body.documents.some((d) => d.endsWith('contact_messages/msg-cap'))) {
          return new Response('unavailable', { status: 503 });
        }
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/asafra-church-portal/databases/(default)/documents/settings/features',
                fields: {
                  push: { booleanValue: true },
                  pushTypes: { arrayValue: { values: [{ stringValue: 'announcements' }] } },
                },
              },
            },
            {
              found: {
                name: 'projects/asafra-church-portal/databases/(default)/documents/settings/notifications',
                fields: {
                  schedule: { arrayValue: { values: schedule } },
                  health: { mapValue: { fields: {} } },
                },
                updateTime: '2026-12-27T10:00:00Z',
              },
            },
            {
              found: {
                name: 'projects/asafra-church-portal/databases/(default)/documents/meta/contact_rate',
                fields: { lastMsgId: { stringValue: 'msg-cap' } },
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (u.includes('settings/notifications') && init?.method === 'PATCH') {
        persistFetches += 1;
        return new Response(JSON.stringify({ updateTime: '2026-12-27T12:00:00Z', fields: {} }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    try {
      const res = await runPushSender(
        {
          FIREBASE_PROJECT_ID: 'asafra-church-portal',
          FIREBASE_SERVICE_ACCOUNT: { project_id: 'asafra-church-portal', client_email: 't@sa.test', private_key: 'unused' },
          SENTRY_DSN: TEST_DSN,
        },
        {
          mintToken: async (_, f) => {
            await f('https://oauth2.googleapis.com/token', { method: 'POST' });
            return 'mock-oauth-token';
          },
          dryRun: false,
          now: new Date('2026-12-27T12:00:00Z'),
          fetchImpl,
        },
      );
      assert.equal(res.status, 'success');
      assert.equal(res.summary.fcmSends, 16);
      assert.ok(logs.some((l) => l.includes('Contact admin alert failed')), 'contact lookup must have reached catch block');
      assert.equal(totalFetches, 35, `expected exact 35 subrequests, got ${totalFetches}`);
      assert.equal(sentryFetches, 0, 'must skip Sentry report when no subrequest headroom remains');
      assert.equal(persistFetches, 2, 'claim PATCH + final persist PATCH must both complete');
    } finally {
      console.error = origError;
    }
  });
});
