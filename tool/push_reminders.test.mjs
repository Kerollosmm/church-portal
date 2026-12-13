// Comprehensive unit tests for push_reminders.js and 60-day calendar parity (Node 22+).
// Runs via: node --test tool/push_reminders.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

import { toFirestoreFields } from './firestore_rest.js';
import {
  cairoToUtc,
  computeDayEventHashId,
  decodeDayEvents,
  effectiveMeetingsAt,
  getCairoParts,
  isSeasonAnnounced,
  isSupersededByRegularReplacesDay,
  isWithinValidity,
  planOccurrencesForCairoDay,
  reminderSourceOf,
  runPushReminderPlanner,
  stepCairoDate,
  topicKey,
} from './push_reminders.js';

describe('push_reminders helpers', () => {
  test('topicKey normalizes, validates prefix and caps at 40 chars', () => {
    assert.equal(topicKey('lit-sun1'), 'lit-sun1');
    assert.equal(topicKey('LIT-FRI1'), 'lit-fri1');
    assert.equal(topicKey('meeting-Youth_Group'), 'meeting-youth-group');
    assert.equal(topicKey('day-1234567890'), 'day-1234567890');
    assert.equal(topicKey('season-pascha'), 'season-pascha');

    // ID capped at 40 characters
    const longId = 'x'.repeat(60);
    assert.equal(topicKey(`lit-${longId}`), `lit-${'x'.repeat(40)}`);

    // Invalid prefix or format returns ''
    assert.equal(topicKey('invalid-prefix'), '');
    assert.equal(topicKey('app_rem_lit'), '');
    assert.equal(topicKey(''), '');
    assert.equal(topicKey(null), '');
  });

  test('reminderSourceOf maps canonical keys correctly', () => {
    assert.equal(reminderSourceOf('lit-fri1'), 'lit');
    assert.equal(reminderSourceOf('season-pascha'), 'lit');
    assert.equal(reminderSourceOf('meeting-youth'), 'mtg');
    assert.equal(reminderSourceOf('day-1234567890'), 'day');
    assert.equal(reminderSourceOf('unknown'), '');
  });

  test('cairoToUtc accurately converts Cairo wall time to UTC across DST transitions', () => {
    // Cairo winter (UTC+2): 06:30 Cairo is 04:30 UTC
    const winter = cairoToUtc(2026, 11, 6, 6, 30);
    assert.equal(winter.toISOString(), '2026-11-06T04:30:00.000Z');

    // Cairo summer DST (UTC+3): 06:30 Cairo is 03:30 UTC
    const summer = cairoToUtc(2027, 7, 3, 6, 30);
    assert.equal(summer.toISOString(), '2027-07-03T03:30:00.000Z');

    // Late-evening and post-midnight Cairo times (#135)
    assert.equal(cairoToUtc(2026, 7, 15, 23, 0).toISOString(), '2026-07-15T20:00:00.000Z');
    assert.equal(cairoToUtc(2026, 7, 15, 23, 30).toISOString(), '2026-07-15T20:30:00.000Z');
    assert.equal(cairoToUtc(2026, 7, 15, 22, 0).toISOString(), '2026-07-15T19:00:00.000Z');
    assert.equal(cairoToUtc(2026, 1, 15, 23, 0).toISOString(), '2026-01-15T21:00:00.000Z');
    assert.equal(cairoToUtc(2026, 7, 15, 0, 30).toISOString(), '2026-07-14T21:30:00.000Z');
    assert.equal(cairoToUtc(2026, 1, 15, 0, 30).toISOString(), '2026-01-14T22:30:00.000Z');

    // Seconds parameter
    assert.equal(cairoToUtc(2026, 7, 15, 23, 59, 59).toISOString(), '2026-07-15T20:59:59.000Z');
    assert.equal(cairoToUtc(2026, 1, 15, 23, 59, 59).toISOString(), '2026-01-15T21:59:59.000Z');

    // Spring-forward day 2026-04-24 (last Friday of April: 00:00 -> 01:00 EEST)
    assert.equal(cairoToUtc(2026, 4, 23, 23, 30).toISOString(), '2026-04-23T21:30:00.000Z');
    assert.equal(cairoToUtc(2026, 4, 24, 0, 0).toISOString(), cairoToUtc(2026, 4, 24, 1, 0).toISOString());
    assert.equal(cairoToUtc(2026, 4, 24, 0, 30).toISOString(), cairoToUtc(2026, 4, 24, 1, 30).toISOString());
    assert.equal(cairoToUtc(2026, 4, 24, 0, 30).toISOString(), '2026-04-23T22:30:00.000Z');

    // Fall-back day 2026-10-29 (last Thursday of October: 24:00 -> 23:00 EET)
    // Ambiguous 23:xx must resolve to FIRST occurrence (EEST, UTC+3)
    assert.equal(cairoToUtc(2026, 10, 29, 23, 0).toISOString(), '2026-10-29T20:00:00.000Z');
    assert.equal(cairoToUtc(2026, 10, 29, 23, 30).toISOString(), '2026-10-29T20:30:00.000Z');
    assert.equal(cairoToUtc(2026, 10, 29, 23, 59, 59).toISOString(), '2026-10-29T20:59:59.000Z');
    assert.equal(cairoToUtc(2026, 10, 30, 0, 0).toISOString(), '2026-10-29T22:00:00.000Z');
  });

  test('cairoToUtc round-trips every 30 minutes across all of 2026 (skipping spring-forward gap)', () => {
    for (let t = Date.UTC(2026, 0, 1, 0, 0); t < Date.UTC(2027, 0, 1, 0, 0); t += 30 * 60000) {
      const d = new Date(t);
      const y = d.getUTCFullYear();
      const m = d.getUTCMonth() + 1;
      const day = d.getUTCDate();
      const h = d.getUTCHours();
      const mi = d.getUTCMinutes();
      if (y === 2026 && m === 4 && day === 24 && h === 0) continue; // non-existent spring-forward gap hour
      const utc = cairoToUtc(y, m, day, h, mi);
      const cp = getCairoParts(utc);
      assert.deepEqual(
        { year: cp.year, month: cp.month, day: cp.day, hour: cp.hour, minute: cp.minute, second: cp.second },
        { year: y, month: m, day, hour: h, minute: mi, second: 0 },
        `Round-trip failed for ${y}-${m}-${day} ${h}:${mi}`,
      );
    }
  });

  test('computeDayEventHashId returns 10-hex SHA-1 prefix', async () => {
    const hash = await computeDayEventHashId('2026-11-15', '18:00', 'اجتماع الشباب');
    assert.equal(hash.length, 10);
    assert.equal(/^[0-9a-f]{10}$/.test(hash), true);
    assert.equal(hash, '270f4890e6');
  });

  test('decodeDayEvents handles 17-field strings and fallback hash', async () => {
    // 17-field string with explicit ID
    const sWithId = [
      '2026-11-20', '2026-11-20', '18:00', '20:00',
      'عنوان عربي', 'English Title', 'المتكلم', '',
      'الموضوع', '', 'ملاحظات', '', '/details',
      'https://attachment.url', 'تحميل', 'Download',
      'custom-event-id',
    ].join('\u001f');

    // 13-field string without 17th ID
    const sWithoutId = [
      '2026-11-25', '2026-11-25', '19:00', '21:00',
      'عنوان ثاني', '', '', '',
      '', '', '', '', '',
    ].join('\u001f');

    const decoded = await decodeDayEvents([sWithId, sWithoutId]);
    assert.equal(decoded.length, 2);
    assert.equal(decoded[0].id, 'custom-event-id');
    assert.equal(decoded[1].id.length, 10);
  });
});

describe('60-day calendar parity fixture verification (Node ↔ Dart)', () => {
  const fixturePath = join(process.cwd(), 'test', 'fixtures', 'occurrences_parity_60d.json');
  const fixture = JSON.parse(readFileSync(fixturePath, 'utf8'));

  test('fixture has 21 occurrences', () => {
    assert.equal(fixture.length, 21);
  });

  test('every fixture item matches JS topicKey, reminderSourceOf and cairoToUtc', () => {
    for (const item of fixture) {
      const rawKey = item.rawEventKey;
      const expectedTopicKey = item.topicKey;
      const expectedSource = item.source;
      const cairoDate = item.cairoDate;
      const start = item.start;
      const expectedUtc = item.startsAtUtc;

      // 1. Topic key parity
      assert.equal(topicKey(rawKey), expectedTopicKey, `topicKey mismatch for ${rawKey}`);

      // 2. Source mapping parity
      assert.equal(reminderSourceOf(rawKey), expectedSource, `source mismatch for ${rawKey}`);

      // 3. Cairo wall time -> UTC instant parity (including DST transition night)
      const [y, m, d] = cairoDate.split('-').map((x) => parseInt(x, 10));
      const [sh, sm] = start.split(':').map((x) => parseInt(x, 10));
      const utcDate = cairoToUtc(y, m, d, sh, sm);
      assert.equal(utcDate.toISOString(), expectedUtc, `UTC instant mismatch on ${cairoDate} ${start}`);
    }
  });
});

describe('runPushReminderPlanner workflow', () => {
  const mockSa = {
    client_email: 'test@serviceaccount.com',
    project_id: 'test-project',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  test('generates reminderPlan sorted by serviceStartMs ASC and writes meta/push_plan', async () => {
    const now = new Date('2027-04-20T10:00:00Z');
    let savedPlan = null;

    const fakeFetch = async (url, options) => {
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/settings/features',
                fields: {
                  dayEvents: {
                    arrayValue: {
                      values: [
                        {
                          stringValue: [
                            '2027-04-20', '2027-04-20', '18:00', '20:00',
                            'نهضة الشباب', 'Youth Revival', '', '',
                            '', '', '', '', '/revival',
                            '', '', '', 'youth-revival-id',
                          ].join('\u001f'),
                        },
                      ],
                    },
                  },
                },
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/fri1',
                fields: {
                  weekday: { integerValue: '5' },
                  start: { stringValue: '06:30' },
                  end: { stringValue: '08:30' },
                  nameAr: { stringValue: 'القداس الأول' },
                  nameEn: { stringValue: 'First Liturgy' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/meetings/youth',
                fields: {
                  weekday: { integerValue: '5' },
                  start: { stringValue: '19:00' },
                  nameAr: { stringValue: 'اجتماع الشباب' },
                  nameEn: { stringValue: 'Youth Meeting' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/seasons')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    assert.ok(res.plannedCount >= 1);
    assert.ok(res.activeEventKeysCount >= 3);
    assert.ok(savedPlan?.fields?.reminderPlan?.arrayValue?.values?.length >= 1);
    assert.ok(savedPlan?.fields?.activeEventKeys?.arrayValue?.values?.length >= 3);
  });

  test('emits valid /mass-schedule and /church-education/<id> deep links for upcoming liturgies and meetings', async () => {
    // Friday 2027-04-23 (ISO weekday 5) early morning Cairo
    const now = new Date('2027-04-23T02:00:00Z');
    let savedPlan = null;

    const fakeFetch = async (url, options) => {
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/fri1',
                fields: {
                  weekday: { integerValue: '5' },
                  start: { stringValue: '06:30' },
                  end: { stringValue: '08:30' },
                  nameAr: { stringValue: 'القداس الأول' },
                  nameEn: { stringValue: 'First Liturgy' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/meetings/youth',
                fields: {
                  weekday: { integerValue: '5' },
                  start: { stringValue: '19:00' },
                  nameAr: { stringValue: 'اجتماع الشباب' },
                  nameEn: { stringValue: 'Youth Meeting' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/seasons')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    const plannedItems = savedPlan.fields.reminderPlan.arrayValue.values.map((v) => v.mapValue.fields);
    const friItem = plannedItems.find((f) => f.tKey.stringValue === 'lit-fri1');
    const mtgItem = plannedItems.find((f) => f.tKey.stringValue === 'meeting-youth');
    assert.equal(friItem?.link?.stringValue, '/mass-schedule');
    assert.equal(mtgItem?.link?.stringValue, '/church-education/youth');
  });

  test('filters seasonal liturgies by active season and suppresses replaced regular liturgies', async () => {
    // Tuesday 2027-04-20 (ISO weekday 2) in Holy Week overriding season
    const now = new Date('2027-04-20T03:00:00Z');
    let savedPlan = null;

    const fakeFetch = async (url, options) => {
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/settings/features',
                fields: {},
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/tue-reg',
                fields: {
                  weekday: { integerValue: '2' },
                  start: { stringValue: '07:00' },
                  end: { stringValue: '09:00' },
                  nameAr: { stringValue: 'قداس الثلاثاء' },
                  nameEn: { stringValue: 'Tuesday Liturgy' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/pascha-tue',
                fields: {
                  seasonKey: { stringValue: 'pascha' },
                  date: { stringValue: '2027-04-20' },
                  start: { stringValue: '10:00' },
                  end: { stringValue: '12:00' },
                  nameAr: { stringValue: 'بصخة الثلاثاء' },
                  nameEn: { stringValue: 'Pascha Tuesday' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/stale-season',
                fields: {
                  seasonKey: { stringValue: 'ended-season' },
                  date: { stringValue: '2027-04-20' },
                  start: { stringValue: '12:00' },
                  nameAr: { stringValue: 'موسم منتهي' },
                  nameEn: { stringValue: 'Ended Season' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('/seasons')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/seasons/pascha',
                fields: {
                  key: { stringValue: 'pascha' },
                  active: { booleanValue: true },
                  replacesRegular: { booleanValue: true },
                  startsAt: { stringValue: '2027-04-19T00:00:00Z' },
                  endsAt: { stringValue: '2027-04-21T23:59:59Z' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/seasons/ended-season',
                fields: {
                  key: { stringValue: 'ended-season' },
                  active: { booleanValue: false },
                  startsAt: { stringValue: '2027-04-01T00:00:00Z' },
                  endsAt: { stringValue: '2027-04-10T23:59:59Z' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    const plannedKeys = savedPlan.fields.reminderPlan.arrayValue.values.map(
      (v) => `${v.mapValue.fields.tKey.stringValue}:${v.mapValue.fields.yyyymmdd.stringValue}`,
    );
    assert.ok(plannedKeys.includes('lit-pascha-tue:20270420'), 'Active seasonal service should be planned under lit-<id>');
    assert.ok(!plannedKeys.includes('lit-tue-reg:20270420'), 'Regular mass on replaced day should be suppressed');
    assert.ok(!plannedKeys.includes('lit-stale-season:20270420'), 'Inactive season service should be skipped');
    const paschaItem = savedPlan.fields.reminderPlan.arrayValue.values.find(
      (v) => v.mapValue.fields.tKey.stringValue === 'lit-pascha-tue',
    );
    assert.equal(paschaItem.mapValue.fields.link.stringValue, '/mass-schedule');
    const activeKeys = savedPlan.fields.activeEventKeys.arrayValue.values.map((v) => v.stringValue);
    assert.ok(activeKeys.includes('lit-pascha-tue'), 'activeEventKeys must register seasonal liturgy under lit-<id>');
    assert.ok(!activeKeys.includes('season-pascha-tue'), 'activeEventKeys must not use season-<id> for liturgies');
  });

  test('converts timestampValue UTC dates in Cairo and suppresses overridden undated seasonal services', async () => {
    // Tuesday 2027-01-05T12:00Z (planning Tue 2027-01-05 .. Thu 2027-01-07)
    // Epiphany/Nativity liturgy timestamp '2027-01-05T22:00:00Z' is 2027-01-06 00:00 Cairo.
    const now = new Date('2027-01-05T12:00:00Z');
    let savedPlan = null;

    const fakeFetch = async (url, options) => {
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/settings/features',
                fields: {},
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/wed-reg',
                fields: {
                  weekday: { integerValue: '3' }, // Wednesday 2027-01-06
                  start: { stringValue: '09:00' },
                  end: { stringValue: '10:00' },
                  nameAr: { stringValue: 'قداس الأربعاء' },
                  nameEn: { stringValue: 'Wednesday Liturgy' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/rev-undated',
                fields: {
                  seasonKey: { stringValue: 'revival' },
                  weekday: { integerValue: '3' },
                  start: { stringValue: '07:00' },
                  end: { stringValue: '10:00' },
                  nameAr: { stringValue: 'نهضة أسبوعية' },
                  nameEn: { stringValue: 'Weekly Revival' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/rev-dated',
                fields: {
                  seasonKey: { stringValue: 'revival' },
                  date: { timestampValue: '2027-01-05T22:00:00Z' }, // Cairo 2027-01-06
                  start: { stringValue: '08:00' },
                  end: { stringValue: '09:00' },
                  nameAr: { stringValue: 'خدمة مخصصة' },
                  nameEn: { stringValue: 'Special Dated Service' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('/seasons')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/seasons/revival',
                fields: {
                  key: { stringValue: 'revival' },
                  active: { booleanValue: true },
                  replacesRegular: { booleanValue: false },
                  startsAt: { stringValue: '2027-01-01T00:00:00Z' },
                  endsAt: { stringValue: '2027-01-10T23:59:59Z' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    const plannedKeys = savedPlan.fields.reminderPlan.arrayValue.values.map(
      (v) => `${v.mapValue.fields.tKey.stringValue}:${v.mapValue.fields.yyyymmdd.stringValue}`,
    );
    assert.ok(plannedKeys.includes('lit-rev-dated:20270106'), 'Timestamp date must map to Cairo 2027-01-06 under lit-<id>');
    assert.ok(!plannedKeys.includes('lit-rev-undated:20270106'), 'Overlapping undated seasonal service must be suppressed');
    assert.ok(plannedKeys.includes('lit-wed-reg:20270106'), 'Non-overlapping regular liturgy 09:00-10:00 must remain');
  });

  test('rethrows write failure when writing meta/push_plan returns HTTP 500', async () => {
    const now = new Date('2027-01-05T12:00:00Z');
    const fakeFetch = async (url) => {
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-project/databases/(default)/documents/settings/features',
                fields: {},
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('/liturgies') || url.includes('/meetings') || url.includes('/seasons')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('meta/push_plan')) {
        return new Response('Internal Error', { status: 500 });
      }
      return new Response('{}', { status: 200 });
    };

    await assert.rejects(
      () =>
        runPushReminderPlanner(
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

  test('seasonal liturgy plans tKey and activeEventKeys under lit-<id> matching Dart UI (#136)', async () => {
    const now = new Date('2027-04-20T03:00:00Z');
    let savedPlan = null;

    const fakeFetch = async (url, options) => {
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/pascha-eve',
                fields: {
                  seasonKey: { stringValue: 'pascha' },
                  date: { stringValue: '2027-04-20' },
                  start: { stringValue: '18:00' },
                  end: { stringValue: '20:00' },
                  nameAr: { stringValue: 'بصخة المساء' },
                  nameEn: { stringValue: 'Evening Pascha' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('/seasons')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/seasons/pascha',
                fields: {
                  key: { stringValue: 'pascha' },
                  active: { booleanValue: true },
                  startsAt: { stringValue: '2027-04-19T00:00:00Z' },
                  endsAt: { stringValue: '2027-04-25T23:59:59Z' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    const dartUiKey = 'lit-pascha-eve'; // EventKey.liturgy('pascha-eve')
    const plannedKeys = savedPlan.fields.reminderPlan.arrayValue.values.map(
      (v) => v.mapValue.fields.tKey.stringValue,
    );
    const activeKeys = savedPlan.fields.activeEventKeys.arrayValue.values.map((v) => v.stringValue);
    assert.deepEqual(plannedKeys, [dartUiKey]);
    assert.ok(activeKeys.includes(dartUiKey));
    assert.ok(!activeKeys.includes('season-pascha-eve'));
  });

  test('skips soft-deleted liturgies, meetings, and seasons while keeping deletedAt null/missing (#138)', async () => {
    // Tuesday 2027-04-20 (ISO weekday 2)
    const now = new Date('2027-04-20T03:00:00Z');
    let savedPlan = null;

    const fakeFetch = async (url, options) => {
      if (url.includes(':batchGet')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/tue-deleted',
                fields: {
                  weekday: { integerValue: '2' },
                  start: { stringValue: '07:00' },
                  end: { stringValue: '09:00' },
                  nameAr: { stringValue: 'قداس محذوف' },
                  nameEn: { stringValue: 'Deleted Liturgy' },
                  deletedAt: { timestampValue: '2027-04-20T02:59:55Z' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/tue-restored',
                fields: {
                  weekday: { integerValue: '2' },
                  start: { stringValue: '08:00' },
                  end: { stringValue: '10:00' },
                  nameAr: { stringValue: 'قداس مستعاد' },
                  nameEn: { stringValue: 'Restored Liturgy' },
                  deletedAt: { nullValue: null },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/tue-active',
                fields: {
                  weekday: { integerValue: '2' },
                  start: { stringValue: '10:30' },
                  end: { stringValue: '12:00' },
                  nameAr: { stringValue: 'قداس قائم' },
                  nameEn: { stringValue: 'Active Liturgy' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/liturgies/pascha-deleted-season-lit',
                fields: {
                  seasonKey: { stringValue: 'pascha' },
                  date: { stringValue: '2027-04-20' },
                  start: { stringValue: '18:00' },
                  end: { stringValue: '20:00' },
                  nameAr: { stringValue: 'بصخة لموسم محذوف' },
                  nameEn: { stringValue: 'Deleted Season Service' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/meetings/mtg-deleted',
                fields: {
                  weekday: { integerValue: '2' },
                  start: { stringValue: '19:00' },
                  nameAr: { stringValue: 'اجتماع محذوف' },
                  nameEn: { stringValue: 'Deleted Meeting' },
                  deletedAt: { timestampValue: '2027-04-20T02:59:55Z' },
                },
              },
              {
                name: 'projects/test-project/databases/(default)/documents/meetings/mtg-restored',
                fields: {
                  weekday: { integerValue: '2' },
                  start: { stringValue: '20:00' },
                  nameAr: { stringValue: 'اجتماع مستعاد' },
                  nameEn: { stringValue: 'Restored Meeting' },
                  deletedAt: { nullValue: null },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/seasons')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-project/databases/(default)/documents/seasons/pascha',
                fields: {
                  key: { stringValue: 'pascha' },
                  active: { booleanValue: true },
                  replacesRegular: { booleanValue: true },
                  startsAt: { stringValue: '2027-04-19T00:00:00Z' },
                  endsAt: { stringValue: '2027-04-25T23:59:59Z' },
                  deletedAt: { timestampValue: '2027-04-20T02:59:55Z' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const res = await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    assert.equal(res.status, 'ok');
    const plannedKeys = savedPlan.fields.reminderPlan.arrayValue.values.map(
      (v) => v.mapValue.fields.tKey.stringValue,
    );
    const activeKeys = savedPlan.fields.activeEventKeys.arrayValue.values.map((v) => v.stringValue);

    assert.ok(!plannedKeys.includes('lit-tue-deleted'));
    assert.ok(!plannedKeys.includes('meeting-mtg-deleted'));
    assert.ok(!plannedKeys.includes('lit-pascha-deleted-season-lit'));
    assert.ok(plannedKeys.includes('lit-tue-restored'));
    assert.ok(plannedKeys.includes('lit-tue-active'));
    assert.ok(plannedKeys.includes('meeting-mtg-restored'));

    assert.ok(!activeKeys.includes('lit-tue-deleted'));
    assert.ok(!activeKeys.includes('meeting-mtg-deleted'));
    assert.ok(activeKeys.includes('lit-tue-restored'));
    assert.ok(activeKeys.includes('lit-tue-active'));
    assert.ok(activeKeys.includes('meeting-mtg-restored'));
  });

  test('isWithinValidity enforces inclusive Cairo calendar bounds (#163)', () => {
    const doc = {
      // 2026-11-15 Cairo midnight (EET UTC+2) -> 2026-11-14T22:00:00Z
      validFrom: '2026-11-14T22:00:00.000Z',
      // 2026-11-20 Cairo midnight (EET UTC+2) -> 2026-11-19T22:00:00Z
      validUntil: '2026-11-19T22:00:00.000Z',
    };
    assert.equal(isWithinValidity(doc, '2026-11-14'), false);
    assert.equal(isWithinValidity(doc, '2026-11-15'), true);
    assert.equal(isWithinValidity(doc, '2026-11-20'), true);
    assert.equal(isWithinValidity(doc, '2026-11-21'), false);
    assert.equal(isWithinValidity({}, '2026-11-14'), true);
    assert.equal(isWithinValidity({ validFrom: doc.validFrom }, '2026-11-14'), false);
    assert.equal(isWithinValidity({ validFrom: doc.validFrom }, '2026-11-15'), true);
    assert.equal(isWithinValidity({ validUntil: doc.validUntil }, '2026-11-20'), true);
    assert.equal(isWithinValidity({ validUntil: doc.validUntil }, '2026-11-21'), false);
  });

  test('honors validFrom/validUntil on regular liturgies and weekly meetings and prunes expired activeEventKeys (#163)', async () => {
    // 2026-11-19 06:00 Cairo (Thursday) -> planner covers Thu Nov 19, Fri Nov 20, Sat Nov 21
    const now = new Date('2026-11-19T04:00:00.000Z');
    const mockSa = {
      project_id: 'test-project',
      client_email: 'test@test-project.iam.gserviceaccount.com',
      private_key: 'fake-key',
    };

    let savedPlan = null;
    const fakeFetch = async (url, options) => {
      if (url.includes('settings/features')) {
        return new Response(JSON.stringify({ found: [] }), { status: 200 });
      }
      if (url.includes('/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                // Friday Nov 20: validFrom = Nov 20 (inclusive!) -> planned on Nov 20, kept in activeEventKeys
                name: 'projects/test-project/databases/(default)/documents/liturgies/lit-starts-fri',
                fields: {
                  type: { stringValue: 'mass' },
                  weekday: { integerValue: '5' },
                  start: { stringValue: '07:00' },
                  nameAr: { stringValue: 'قداس يبدأ الجمعة' },
                  nameEn: { stringValue: 'Friday Start Mass' },
                  validFrom: { timestampValue: '2026-11-19T22:00:00Z' }, // Nov 20 Cairo
                },
              },
              {
                // Thursday Nov 19: validUntil = Nov 19 (inclusive!) -> planned on Nov 19, kept in activeEventKeys today
                name: 'projects/test-project/databases/(default)/documents/liturgies/lit-ends-thu',
                fields: {
                  type: { stringValue: 'mass' },
                  weekday: { integerValue: '4' },
                  start: { stringValue: '08:00' },
                  nameAr: { stringValue: 'قداس ينتهي الخميس' },
                  nameEn: { stringValue: 'Thursday End Mass' },
                  validUntil: { timestampValue: '2026-11-18T22:00:00Z' }, // Nov 19 Cairo
                },
              },
              {
                // Friday Nov 20: validUntil = Nov 18 (expired!) -> NOT planned, excluded from activeEventKeys
                name: 'projects/test-project/databases/(default)/documents/liturgies/lit-expired',
                fields: {
                  type: { stringValue: 'mass' },
                  weekday: { integerValue: '5' },
                  start: { stringValue: '09:00' },
                  nameAr: { stringValue: 'قداس منتهي' },
                  nameEn: { stringValue: 'Expired Mass' },
                  validUntil: { timestampValue: '2026-11-17T22:00:00Z' }, // Nov 18 Cairo
                },
              },
              {
                // Dated one-off on Friday Nov 20 with past validUntil -> validity ignored on dated!
                name: 'projects/test-project/databases/(default)/documents/liturgies/lit-dated-ignores',
                fields: {
                  type: { stringValue: 'mass' },
                  date: { timestampValue: '2026-11-19T22:00:00Z' }, // Nov 20 Cairo
                  start: { stringValue: '10:00' },
                  nameAr: { stringValue: 'قداس بتاريخ' },
                  nameEn: { stringValue: 'Dated Mass' },
                  validUntil: { timestampValue: '2026-11-17T22:00:00Z' },
                },
              },
              {
                // Future regular liturgy starting Nov 21 (Saturday), weekday 6 -> planned on Sat Nov 21, kept in activeEventKeys
                name: 'projects/test-project/databases/(default)/documents/liturgies/lit-not-yet',
                fields: {
                  type: { stringValue: 'mass' },
                  weekday: { integerValue: '5' }, // Friday Nov 20 is BEFORE validFrom Nov 21!
                  start: { stringValue: '11:00' },
                  nameAr: { stringValue: 'قداس مستقبلي' },
                  nameEn: { stringValue: 'Future Mass' },
                  validFrom: { timestampValue: '2026-11-20T22:00:00Z' }, // Nov 21 Cairo
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/meetings')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                // Friday Nov 20: inside [Nov 19, Nov 20] -> planned & active
                name: 'projects/test-project/databases/(default)/documents/meetings/mtg-active',
                fields: {
                  weekday: { integerValue: '5' },
                  start: { stringValue: '19:00' },
                  nameAr: { stringValue: 'اجتماع نشط' },
                  nameEn: { stringValue: 'Active Meeting' },
                  validFrom: { timestampValue: '2026-11-18T22:00:00Z' },
                  validUntil: { timestampValue: '2026-11-19T22:00:00Z' },
                },
              },
              {
                // Friday Nov 20: expired Nov 18 -> NOT planned & excluded from activeEventKeys
                name: 'projects/test-project/databases/(default)/documents/meetings/mtg-expired',
                fields: {
                  weekday: { integerValue: '5' },
                  start: { stringValue: '20:00' },
                  nameAr: { stringValue: 'اجتماع منتهي' },
                  nameEn: { stringValue: 'Expired Meeting' },
                  validUntil: { timestampValue: '2026-11-17T22:00:00Z' },
                },
              },
              {
                // Saturday Nov 21: validFrom = Nov 25 -> NOT planned on Nov 21, still in activeEventKeys
                name: 'projects/test-project/databases/(default)/documents/meetings/mtg-future',
                fields: {
                  weekday: { integerValue: '6' },
                  start: { stringValue: '18:00' },
                  nameAr: { stringValue: 'اجتماع قادم' },
                  nameEn: { stringValue: 'Future Meeting' },
                  validFrom: { timestampValue: '2026-11-24T22:00:00Z' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/seasons')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('meta/push_plan')) {
        savedPlan = JSON.parse(options.body);
        return new Response(JSON.stringify({ updateTime: now.toISOString() }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    await runPushReminderPlanner(
      {},
      {
        serviceAccount: mockSa,
        now,
        mintToken: async () => 'test-token',
        fetchImpl: fakeFetch,
      },
    );

    const plannedKeys = savedPlan.fields.reminderPlan.arrayValue.values.map(
      (v) => v.mapValue.fields.tKey.stringValue,
    );
    const activeKeys = savedPlan.fields.activeEventKeys.arrayValue.values.map((v) => v.stringValue);

    assert.ok(plannedKeys.includes('lit-lit-starts-fri'));
    assert.ok(plannedKeys.includes('lit-lit-ends-thu'));
    assert.ok(plannedKeys.includes('lit-lit-dated-ignores'));
    assert.ok(!plannedKeys.includes('lit-lit-expired'));
    assert.ok(!plannedKeys.includes('lit-lit-not-yet'));
    assert.ok(plannedKeys.includes('meeting-mtg-active'));
    assert.ok(!plannedKeys.includes('meeting-mtg-expired'));
    assert.ok(!plannedKeys.includes('meeting-mtg-future'));

    assert.ok(activeKeys.includes('lit-lit-starts-fri'));
    assert.ok(activeKeys.includes('lit-lit-ends-thu'));
    assert.ok(activeKeys.includes('lit-lit-dated-ignores'));
    assert.ok(activeKeys.includes('lit-lit-not-yet'));
    assert.ok(!activeKeys.includes('lit-lit-expired'));
    assert.ok(activeKeys.includes('meeting-mtg-active'));
    assert.ok(activeKeys.includes('meeting-mtg-future'));
    assert.ok(!activeKeys.includes('meeting-mtg-expired'));
  });

  test('Phase 10 PR-1a: shared parity fixture (half-open, DST, overnight vigil, cross-season sample)', async () => {
    const parity = JSON.parse(
      readFileSync(join(process.cwd(), 'test', 'fixtures', 'seasons_time_parity.json'), 'utf8'),
    );
    const {
      stepCairoDate,
      computeServiceWindowUtc,
      isSeasonActiveAtMs,
      isSeasonActiveOnCairoDay,
      planOccurrencesForCairoDay,
    } = await import('./push_reminders.js');

    // 1. Half-open transition (Holy Week -> Pascha at 18:00)
    const hw = parity.halfOpenTransition.holyWeek;
    const pascha = parity.halfOpenTransition.pascha;
    const boundaryMs = Date.parse(parity.halfOpenTransition.boundaryInstant);
    assert.equal(isSeasonActiveAtMs(hw, boundaryMs), false);
    assert.equal(isSeasonActiveAtMs(pascha, boundaryMs), true);

    const hwDocs = [
      { id: hw.id, data: hw },
      { id: pascha.id, data: pascha },
    ];
    const hwLits = parity.halfOpenTransition.liturgies.map((l) => ({ id: l.id, data: l }));
    const [bY, bM, bD] = parity.halfOpenTransition.boundaryDate.split('-').map(Number);
    const boundaryOccs = planOccurrencesForCairoDay({
      liturgies: hwLits,
      seasons: hwDocs,
      year: bY,
      month: bM,
      day: bD,
      nowMs: cairoToUtc(bY, bM, bD, 0, 0).getTime(),
    });
    assert.deepEqual(
      boundaryOccs.map((o) => o.id),
      parity.halfOpenTransition.expectedIds,
    );

    // 2. Midnight boundary
    const [mY, mM, mD] = parity.midnightBoundary.day.split('-').map(Number);
    assert.equal(
      isSeasonActiveOnCairoDay(parity.midnightBoundary.season, mY, mM, mD),
      parity.midnightBoundary.expectedActiveOnDay,
    );

    // 3. Cairo DST spring-forward and fall-back
    for (const c of parity.cairoDstCases) {
      const start = new Date(c.startInstant);
      const cp = stepCairoDate(start, c.offsetDays);
      const iso = `${cp.year}-${String(cp.month).padStart(2, '0')}-${String(cp.day).padStart(2, '0')}`;
      assert.equal(iso, c.expectedCairoDate, c.name);

      const startCp = getCairoParts(start);
      const win = computeServiceWindowUtc(
        { start: c.vigilStart, end: c.vigilEnd },
        startCp.year,
        startCp.month,
        startCp.day,
      );
      assert.equal(new Date(win.serviceEndMs).toISOString(), c.expectedVigilEndUtc, c.name);
      if (c.openEndedStart) {
        const openWin = computeServiceWindowUtc(
          { start: c.openEndedStart },
          startCp.year,
          startCp.month,
          startCp.day,
        );
        assert.equal(new Date(openWin.serviceEndMs).toISOString(), c.expectedOpenEndedEndUtc, `${c.name} open-ended`);
      }
    }

    // 4. Overnight vigil from day - 1 suppresses overlapping 04:00 regular service on day
    const ov = parity.overnightVigilSuppression;
    const [oY, oM, oD] = ov.day.split('-').map(Number);
    const ovOccs = planOccurrencesForCairoDay({
      liturgies: ov.liturgies.map((l) => ({ id: l.id, data: l })),
      seasons: [{ id: ov.season.id, data: ov.season }],
      year: oY,
      month: oM,
      day: oD,
      nowMs: cairoToUtc(oY, oM, oD, 0, 0).getTime(),
    });
    assert.deepEqual(
      ovOccs.map((o) => o.id),
      ov.expectedIdsOnDay,
    );

    // 5. Cross-season sample:true suppression
    const cs = parity.crossSeasonSampleSuppression;
    const [cY, cM, cD] = cs.day.split('-').map(Number);
    const csOccs = planOccurrencesForCairoDay({
      liturgies: cs.liturgies.map((l) => ({ id: l.id, data: l })),
      seasons: cs.seasons.map((s) => ({ id: s.id, data: s })),
      year: cY,
      month: cM,
      day: cD,
      nowMs: cairoToUtc(cY, cM, cD, 0, 0).getTime(),
    });
    assert.deepEqual(
      csOccs.map((o) => o.id),
      cs.expectedIdsOnDay,
    );
  });

  test('ADR-141: staged hideMeetings preset suppresses meetings only inside [startsAt, endsAt)', () => {
    const startMs = Date.parse('2027-04-25T04:00:00Z');
    const endMs = Date.parse('2027-05-01T22:00:00Z');
    const staged = {
      sections: { meetings: true },
      seasonPreset: {
        seasonId: 'hw',
        startsAt: '2027-04-25T04:00:00.000Z',
        endsAt: '2027-05-01T22:00:00.000Z',
        options: ['hideMeetings'],
        staged: {},
      },
    };
    const legacy = {
      sections: { meetings: false },
      seasonPreset: {
        appliedAt: '2027-04-20T04:00:00.000Z',
        endsAt: '2027-05-01T22:00:00.000Z',
        options: ['hideMeetings'],
        previous: { meetings: true },
      },
    };
    const cases = [
      ['before startsAt', staged, startMs - 1, true],
      ['at startsAt', staged, startMs, false],
      ['before endsAt', staged, endMs - 1, false],
      ['at endsAt (half-open)', staged, endMs, true],
      ['baseline off wins', { sections: { meetings: false } }, startMs - 1, false],
      ['preset without hideMeetings', { seasonPreset: { ...staged.seasonPreset, options: ['live'] } }, startMs, true],
      ['legacy before appliedAt', legacy, Date.parse('2027-04-19T04:00:00Z'), false],
      ['legacy at appliedAt', legacy, Date.parse('2027-04-20T04:00:00Z'), false],
      ['legacy at endsAt restores previous', legacy, endMs, true],
    ];
    for (const [label, feat, ms, expected] of cases) {
      assert.equal(effectiveMeetingsAt(feat, ms), expected, label);
    }
  });

  test('ADR-141: planner skips meetings inside the staged window but keeps meeting-{id} in activeEventKeys', async () => {
    const now = new Date('2027-04-30T02:00:00Z');
    const base = 'projects/test-project/databases/(default)/documents';
    let savedPlan = null;
    const routes = [
      [':batchGet', () => [{ found: { name: `${base}/settings/features`, fields: {
        sections: { mapValue: { fields: { meetings: { booleanValue: true } } } },
        seasonPreset: { mapValue: { fields: {
          seasonId: { stringValue: 'hw' },
          startsAt: { timestampValue: '2027-04-25T04:00:00Z' },
          endsAt: { timestampValue: '2027-05-02T00:00:00Z' },
          options: { arrayValue: { values: [{ stringValue: 'hideMeetings' }] } },
          staged: { mapValue: { fields: {} } },
        } } },
      } } }]],
      ['/liturgies', () => ({ documents: [{ name: `${base}/liturgies/fri1`, fields: {
        weekday: { integerValue: '5' }, start: { stringValue: '06:30' }, end: { stringValue: '08:30' },
        nameAr: { stringValue: 'قداس الجمعة' }, nameEn: { stringValue: 'Friday Liturgy' },
      } }] })],
      ['/meetings', () => ({ documents: [{ name: `${base}/meetings/youth`, fields: {
        weekday: { integerValue: '5' }, start: { stringValue: '19:00' },
        nameAr: { stringValue: 'اجتماع الشباب' }, nameEn: { stringValue: 'Youth Meeting' },
      } }] })],
      ['/seasons', () => ({ documents: [] })],
      ['meta/push_plan', (opts) => { savedPlan = JSON.parse(opts.body); return { updateTime: now.toISOString() }; }],
    ];
    const fetchImpl = async (url, opts) => {
      const hit = routes.find(([key]) => url.includes(key));
      return new Response(JSON.stringify(hit ? hit[1](opts) : {}), { status: 200 });
    };
    await runPushReminderPlanner({}, { serviceAccount: mockSa, now, mintToken: async () => 'test-token', fetchImpl });
    const plannedKeys = savedPlan.fields.reminderPlan.arrayValue.values.map((v) => v.mapValue.fields.tKey.stringValue);
    const activeKeys = savedPlan.fields.activeEventKeys.arrayValue.values.map((v) => v.stringValue);
    assert.ok(plannedKeys.includes('lit-fri1'));
    assert.ok(!plannedKeys.includes('meeting-youth'));
    assert.ok(activeKeys.includes('meeting-youth'));
  });

  test('Phase 10 PR-1b: weekday-shifted fast, Annunciation replace date & Jonah isolation', async () => {
    const parity = JSON.parse(
      readFileSync(join(process.cwd(), 'test', 'fixtures', 'seasons_time_parity.json'), 'utf8'),
    );
    const { planOccurrencesForCairoDay } = await import('./push_reminders.js');

    const planned = (fixture, season, liturgies) => {
      const [year, month, day] = fixture.day.split('-').map(Number);
      return planOccurrencesForCairoDay({
        liturgies: liturgies.map((l) => ({ id: l.id, data: l })),
        seasons: [{ id: season.id, data: season }],
        year,
        month,
        day,
        nowMs: cairoToUtc(year, month, day, 0, 0).getTime(),
      }).map((o) => o.id);
    };

    // 1. Great Lent: shift replacement to Mon–Fri; Sunday keeps the regular masses.
    const w = parity.shiftedFastWeekdays;
    const wLits = w.liturgies;
    assert.deepEqual(
      planned(w.weekday, w.season, wLits),
      w.weekday.expectedIds,
      'Wednesday is replaced',
    );
    assert.deepEqual(
      planned(w.sunday, w.season, wLits),
      w.sunday.expectedIds,
      'Sunday stays regular',
    );

    // 2. Annunciation: one replace date overrides the regular Wednesday mass.
    const a = w.annunciation;
    assert.deepEqual(
      planned(a, a.season, a.liturgies),
      a.expectedIds,
      'replaceDates override one feast date',
    );

    // 3. Jonah's Fast: generic `fast` liturgies are not part of its day.
    const j = parity.jonahFastIsolation;
    assert.deepEqual(
      planned(j, j.season, j.liturgies),
      j.expectedIds,
      "Jonah's Fast is isolated from the generic fast key",
    );
  });

  test('PR-11.3: isSeasonAnnounced parity with Dart and planOccurrencesForCairoDay hides unannounced future seasons', async () => {
    const { planOccurrencesForCairoDay } = await import('./push_reminders.js');
    const startsAt = cairoToUtc(2027, 1, 6, 18, 0).toISOString();
    const endsAt = cairoToUtc(2027, 1, 7, 23, 59).toISOString();
    const announceFrom = cairoToUtc(2027, 1, 1, 9, 0).toISOString();

    assert.equal(isSeasonAnnounced({ active: false, announceUpcoming: true, startsAt, endsAt }, cairoToUtc(2027, 1, 2, 10, 0).getTime()), false);
    assert.equal(isSeasonAnnounced({ active: false, announceUpcoming: true, startsAt, endsAt }, cairoToUtc(2027, 1, 6, 20, 0).getTime()), false);

    const hiddenFuture = { active: true, announceUpcoming: false, startsAt, endsAt };
    assert.equal(isSeasonAnnounced(hiddenFuture, cairoToUtc(2026, 12, 15, 0, 0).getTime()), false);
    assert.equal(isSeasonAnnounced(hiddenFuture, cairoToUtc(2027, 1, 6, 17, 59).getTime()), false);
    assert.equal(isSeasonAnnounced(hiddenFuture, cairoToUtc(2027, 1, 6, 18, 0).getTime()), true);
    assert.equal(isSeasonAnnounced(hiddenFuture, cairoToUtc(2027, 1, 7, 12, 0).getTime()), true);
    assert.equal(isSeasonAnnounced(hiddenFuture, cairoToUtc(2027, 1, 8, 0, 1).getTime()), false);

    const gated = { active: true, announceUpcoming: true, announceFrom, startsAt, endsAt };
    assert.equal(isSeasonAnnounced(gated, cairoToUtc(2026, 12, 31, 12, 0).getTime()), false);
    assert.equal(isSeasonAnnounced(gated, cairoToUtc(2027, 1, 1, 9, 0).getTime()), true);

    const occs = planOccurrencesForCairoDay({
      liturgies: [
        { id: 'reg-1', data: { type: 'mass', weekday: 4, start: '07:00', end: '09:00', active: true } },
        { id: 'seas-1', data: { type: 'mass', seasonKey: 'nativity', weekday: 4, start: '19:00', end: '22:00', active: true } },
      ],
      seasons: [{ id: 's1', data: { key: 'nativity', active: true, announceUpcoming: false, replacesRegular: true, startsAt, endsAt } }],
      year: 2027,
      month: 1,
      day: 7,
      nowMs: cairoToUtc(2027, 1, 2, 10, 0).getTime(),
    });
    assert.deepEqual(occs.map((o) => o.id), ['reg-1']);
  });

  test('PR-P1: getCairoParts reuses hoisted Intl.DateTimeFormat without per-call instantiation', () => {
    const OrigDateTimeFormat = Intl.DateTimeFormat;
    let constructions = 0;
    Intl.DateTimeFormat = function SpyDateTimeFormat(...args) {
      constructions++;
      return new OrigDateTimeFormat(...args);
    };
    try {
      const winter = getCairoParts(new Date('2026-11-06T04:30:15Z'));
      const summer = getCairoParts(new Date('2027-07-03T03:30:45Z'));
      const midnight = getCairoParts(new Date('2026-11-06T22:00:00Z'));

      assert.equal(constructions, 0, 'getCairoParts must reuse module-level Intl.DateTimeFormat');
      assert.deepEqual(winter, { year: 2026, month: 11, day: 6, hour: 6, minute: 30, second: 15 });
      assert.deepEqual(summer, { year: 2027, month: 7, day: 3, hour: 6, minute: 30, second: 45 });
      assert.deepEqual(midnight, { year: 2026, month: 11, day: 7, hour: 0, minute: 0, second: 0 });
    } finally {
      Intl.DateTimeFormat = OrigDateTimeFormat;
    }
  });
});

describe('Intl.DateTimeFormat singleton reuse and seed-dataset planner parity', () => {
  const mockSa = {
    project_id: 'seed-parity-project',
    client_email: 'parity@test.iam.gserviceaccount.com',
    private_key: 'fake-key',
  };
  const base = 'projects/seed-parity-project/databases/(default)/documents';
  const seed = JSON.parse(readFileSync(join(process.cwd(), 'assets', 'seed', 'seed.json'), 'utf8'));

  const toCollectionDocs = (col, map) =>
    Object.entries(map || {}).map(([id, data]) => ({
      name: `${base}/${col}/${id}`,
      fields: toFirestoreFields(data),
    }));

  const seedResponses = {
    batchGet: JSON.stringify([
      { found: { name: `${base}/settings/features`, fields: toFirestoreFields(seed.settings?.features || {}) } },
    ]),
    liturgies: JSON.stringify({ documents: toCollectionDocs('liturgies', seed.liturgies) }),
    meetings: JSON.stringify({ documents: toCollectionDocs('meetings', seed.meetings) }),
    seasons: JSON.stringify({ documents: toCollectionDocs('seasons', seed.seasons) }),
  };

  function makeSeedFetch(nowIso, onSave) {
    return async (url, opts) => {
      if (url.includes(':batchGet')) return new Response(seedResponses.batchGet, { status: 200 });
      if (url.includes('/liturgies')) return new Response(seedResponses.liturgies, { status: 200 });
      if (url.includes('/meetings')) return new Response(seedResponses.meetings, { status: 200 });
      if (url.includes('/seasons')) return new Response(seedResponses.seasons, { status: 200 });
      if (url.includes('meta/push_plan')) {
        onSave(JSON.parse(opts.body));
        return new Response(JSON.stringify({ updateTime: nowIso }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };
  }

  function extractPlanLiturgyEntries(savedPlan) {
    const items = savedPlan.fields.reminderPlan.arrayValue.values || [];
    return items
      .map((v) => v.mapValue.fields)
      .filter((f) => f.tKey.stringValue.startsWith('lit-'))
      .map((f) => ({
        tKey: f.tKey.stringValue,
        startsAtUtc: f.startsAtUtc.stringValue,
        yyyymmdd: f.yyyymmdd.stringValue,
        isRecurring: f.isRecurring.booleanValue,
      }));
  }

  function buildStandaloneLiturgyEntries(now) {
    const liturgies = Object.entries(seed.liturgies || {}).map(([id, data]) => ({ id, data }));
    const seasons = Object.entries(seed.seasons || {}).map(([id, data]) => ({ id, data }));
    const nowMs = now.getTime();
    const expected = [];
    for (let offset = 0; offset <= 2; offset++) {
      const { year, month, day } = stepCairoDate(now, offset);
      const yyyymmdd = `${year}${String(month).padStart(2, '0')}${String(day).padStart(2, '0')}`;
      const occs = planOccurrencesForCairoDay({ liturgies, seasons, year, month, day, nowMs });
      for (const occ of occs) {
        const tKey = topicKey(`lit-${occ.id}`);
        if (!tKey) continue;
        expected.push({
          tKey,
          startsAtUtc: occ.serviceStart.toISOString(),
          yyyymmdd,
          isRecurring: occ.isRecurring,
          serviceStartMs: occ.serviceStartMs,
        });
      }
    }
    expected.sort((a, b) => a.serviceStartMs - b.serviceStartMs);
    return expected.map(({ tKey, startsAtUtc, yyyymmdd, isRecurring }) => ({
      tKey,
      startsAtUtc,
      yyyymmdd,
      isRecurring,
    }));
  }

  async function runSeedPlannerWithSpy(nowIso) {
    let savedPlan = null;
    let dtfCalls = 0;
    const OrigDTF = globalThis.Intl.DateTimeFormat;
    globalThis.Intl.DateTimeFormat = function (...args) {
      dtfCalls++;
      return new OrigDTF(...args);
    };
    try {
      const res = await runPushReminderPlanner(
        {},
        {
          serviceAccount: mockSa,
          now: new Date(nowIso),
          mintToken: async () => 'test-token',
          fetchImpl: makeSeedFetch(nowIso, (plan) => {
            savedPlan = plan;
          }),
        },
      );
      return { res, savedPlan, dtfCalls };
    } finally {
      globalThis.Intl.DateTimeFormat = OrigDTF;
    }
  }

  test('reuses hoisted Intl.DateTimeFormat (0 warm allocations) and preserves exact seed parity across seasons and DST', async () => {
    const scenarios = [
      { label: 'non-season', iso: '2026-12-12T08:03:00Z', expectedKey: 'lit-sat-vespers' },
      { label: 'Nativity', iso: '2027-01-06T08:03:00Z', expectedKey: 'lit-nat-eve' },
      { label: 'Holy Week', iso: '2027-04-28T08:03:00Z', expectedKey: 'lit-hw-thursday' },
      { label: 'Revival Moses', iso: '2027-06-25T08:03:00Z', expectedKey: 'lit-rev-moses-5' },
      { label: 'spring-forward DST', iso: '2026-04-24T08:03:00Z', expectedKey: 'lit-sat-1' },
      { label: 'fall-back DST', iso: '2026-10-29T08:03:00Z', expectedKey: 'lit-thu-vespers' },
    ];

    let baselineActiveKeys = null;
    for (const { label, iso, expectedKey } of scenarios) {
      const { res, savedPlan, dtfCalls } = await runSeedPlannerWithSpy(iso);
      assert.equal(dtfCalls, 0, `${label}: expected 0 Intl.DateTimeFormat allocations after module load`);
      assert.equal(res.status, 'ok', `${label}: planner status`);

      const actualLits = extractPlanLiturgyEntries(savedPlan);
      const expectedLits = buildStandaloneLiturgyEntries(new Date(iso));
      assert.deepEqual(actualLits, expectedLits, `${label}: reminderPlan liturgy parity mismatch`);

      const activeKeys = savedPlan.fields.activeEventKeys.arrayValue.values.map((v) => v.stringValue);
      if (baselineActiveKeys === null) {
        baselineActiveKeys = activeKeys;
      }
      assert.deepEqual(activeKeys, baselineActiveKeys, `${label}: activeEventKeys must remain stable`);
      assert.ok(actualLits.some((e) => e.tKey === expectedKey), `${label}: expected ${expectedKey} in reminderPlan`);
    }
  });
});

describe('ADR-162: reminderSources filtering, custom templates, and ADR-049 12-hour times', () => {
  const ADR162_SA = {
    project_id: 'adr162-rem-proj',
    client_email: 'test@sa.test',
    private_key: '-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC3\n-----END PRIVATE KEY-----',
  };

  function makePlannerFetch(featuresFields, captured) {
    return async (url, init = {}) => {
      if (url.includes(':batchGet')) {
        return new Response(
          JSON.stringify([
            { found: { name: 'projects/adr162-rem-proj/databases/(default)/documents/settings/features', fields: featuresFields } },
          ]),
          { status: 200 },
        );
      }
      if (url.includes('/documents/liturgies')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/adr162-rem-proj/databases/(default)/documents/liturgies/sun-mass',
                fields: {
                  weekday: { integerValue: '7' },
                  start: { stringValue: '06:30' },
                  end: { stringValue: '08:30' },
                  nameAr: { stringValue: 'قداس الأحد' },
                  nameEn: { stringValue: 'Sunday Mass' },
                  placeAr: { stringValue: 'الكنيسة الكبرى' },
                  placeEn: { stringValue: 'Main Church' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/documents/meetings')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/adr162-rem-proj/databases/(default)/documents/meetings/youth',
                fields: {
                  weekday: { integerValue: '7' },
                  start: { stringValue: '19:30' },
                  nameAr: { stringValue: 'اجتماع الشباب' },
                  nameEn: { stringValue: 'Youth Meeting' },
                  hallAr: { stringValue: 'قاعة الأنبا موسى' },
                  hallEn: { stringValue: 'St. Moses Hall' },
                },
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.includes('/documents/seasons')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.includes('meta/push_plan') && init.method === 'PATCH') {
        captured.plan = JSON.parse(init.body);
        return new Response(JSON.stringify({}), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
  }

  test('skips disabled reminderSources without purging activeEventKeys and renders custom ADR-049 templates', async () => {
    // Sunday 2026-11-08 02:00 UTC = 04:00 Cairo
    const now = new Date('2026-11-08T02:00:00Z');
    const captured = {};
    const fetchImpl = makePlannerFetch(
      {
        reminderSources: { stringValue: 'lit' },
        notifyTypes: {
          arrayValue: {
            values: [
              {
                stringValue:
                  'reminders\x1f\x1f\x1fموعد {event}\x1fEvent: {event}\x1fالساعة {time} — {place} ({date})\x1fAt {time} — {place} ({date})',
              },
            ],
          },
        },
      },
      captured,
    );

    const res = await runPushReminderPlanner(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(ADR162_SA) },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );

    assert.equal(res.status, 'ok');
    const planItems = (captured.plan.fields.reminderPlan.arrayValue.values || []).map((v) => v.mapValue.fields);
    const activeKeys = (captured.plan.fields.activeEventKeys.arrayValue.values || []).map((v) => v.stringValue);

    assert.equal(planItems.length, 1);
    assert.equal(planItems[0].tKey.stringValue, 'lit-sun-mass');
    assert.equal(planItems[0].titleAr.stringValue, 'موعد قداس الأحد');
    assert.equal(planItems[0].bodyAr.stringValue, 'الساعة 06:30 ص — الكنيسة الكبرى (2026-11-08)');
    assert.equal(planItems[0].bodyEn.stringValue, 'At 06:30 AM — Main Church (2026-11-08)');
    assert.ok(activeKeys.includes('lit-sun-mass'));
    assert.ok(activeKeys.includes('meeting-youth'), 'must keep meeting topic active to avoid purging subscriptions');
  });
});

describe('ADR-174: deterministic real-season precedence and regular replacesDay parity', () => {
  test('replacing season suppresses overlapping additive real season only during its active window', () => {
    const seasons = [
      {
        id: 'lent',
        data: {
          key: 'great_lent',
          active: true,
          replacesRegular: false,
          startsAt: '2027-03-01T00:00:00+02:00',
          endsAt: '2027-05-02T00:00:00+03:00',
        },
      },
      {
        id: 'hw',
        data: {
          key: 'holy_week',
          active: true,
          replacesRegular: true,
          startsAt: '2027-04-25T00:00:00+02:00',
          endsAt: '2027-04-30T12:00:00+03:00',
        },
      },
    ];
    const liturgies = [
      { id: 'hw-m', data: { type: 'mass', nameAr: 'بصخة', weekday: 5, start: '08:00', end: '10:00', seasonKey: 'holy_week' } },
      { id: 'lent-m', data: { type: 'mass', nameAr: 'صوم صباحي', weekday: 5, start: '08:00', end: '10:00', seasonKey: 'great_lent' } },
      { id: 'lent-e', data: { type: 'mass', nameAr: 'صوم مسائي', weekday: 5, start: '18:00', end: '20:00', seasonKey: 'great_lent' } },
    ];
    const occ = planOccurrencesForCairoDay({ liturgies, seasons, year: 2027, month: 4, day: 30 });
    assert.deepEqual(occ.map((o) => o.id), ['hw-m', 'lent-e']);
  });

  test('overlapping replacing seasons pick bounded before unbounded, shorter duration, latest startsAt, then key/id', () => {
    const liturgies = [
      { id: 'u', data: { type: 'mass', nameAr: 'u', weekday: 5, start: '08:00', end: '10:00', seasonKey: 'fast' } },
      { id: 'l', data: { type: 'mass', nameAr: 'l', weekday: 5, start: '08:00', end: '10:00', seasonKey: 'great_lent' } },
      { id: 's', data: { type: 'mass', nameAr: 's', weekday: 5, start: '08:00', end: '10:00', seasonKey: 'holy_week' } },
      { id: 'e', data: { type: 'mass', nameAr: 'e', weekday: 5, start: '08:00', end: '10:00', seasonKey: 'epiphany' } },
    ];
    const unbounded = { id: 'u', data: { key: 'fast', active: true, replacesRegular: true } };
    const longS = { id: 'l', data: { key: 'great_lent', active: true, replacesRegular: true, startsAt: '2027-03-01T00:00:00+02:00', endsAt: '2027-05-02T00:00:00+03:00' } };
    const shortEarly = { id: 's1', data: { key: 'holy_week', active: true, replacesRegular: true, startsAt: '2027-04-28T00:00:00+02:00', endsAt: '2027-05-02T00:00:00+03:00' } };
    const shortLate = { id: 's2', data: { key: 'epiphany', active: true, replacesRegular: true, startsAt: '2027-04-29T00:00:00+02:00', endsAt: '2027-05-03T00:00:00+03:00' } };

    const r1 = planOccurrencesForCairoDay({ liturgies, seasons: [unbounded, longS], year: 2027, month: 4, day: 30 });
    const r2 = planOccurrencesForCairoDay({ liturgies, seasons: [longS, shortEarly], year: 2027, month: 4, day: 30 });
    const r3 = planOccurrencesForCairoDay({ liturgies, seasons: [shortEarly, shortLate], year: 2027, month: 4, day: 30 });
    assert.deepEqual([r1.map((o) => o.id), r2.map((o) => o.id), r3.map((o) => o.id)], [['l'], ['s'], ['e']]);
  });

  test('regular replacesDay mass suppresses non-replacing regular masses on the same Cairo day with real-over-sample guard', () => {
    const liturgies = [
      { id: 'reg-1', data: { type: 'mass', nameAr: 'قداس معتاد', weekday: 5, start: '07:00', end: '09:00' } },
      { id: 'reg-sample', data: { type: 'mass', nameAr: 'قداس عينة', weekday: 5, start: '09:00', end: '11:00', sample: true } },
      { id: 'reg-vespers', data: { type: 'vespers', nameAr: 'عشية', weekday: 5, start: '18:00', end: '19:00' } },
      { id: 'feast-dated', data: { type: 'mass', nameAr: 'قداس عيد', date: '2027-04-30', start: '08:00', end: '10:30', replacesDay: true } },
    ];
    const occ = planOccurrencesForCairoDay({ liturgies, seasons: [], year: 2027, month: 4, day: 30 });
    assert.deepEqual(occ.map((o) => o.id), ['feast-dated', 'reg-vespers']);

    // Sample replacesDay mass suppresses sample regular mass, but NOT real regular mass.
    const sampleOnly = [
      { id: 'real-m', data: { type: 'mass', nameAr: 'حقيقي', weekday: 5, start: '07:00', end: '09:00' } },
      { id: 'samp-m', data: { type: 'mass', nameAr: 'عينة', weekday: 5, start: '09:00', end: '11:00', sample: true } },
      { id: 'samp-rep', data: { type: 'mass', nameAr: 'عينة بديلة', weekday: 5, start: '08:00', end: '10:00', sample: true, replacesDay: true } },
    ];
    const occ2 = planOccurrencesForCairoDay({ liturgies: sampleOnly, seasons: [], year: 2027, month: 4, day: 30 });
    assert.deepEqual(occ2.map((o) => o.id), ['real-m', 'samp-rep']);

    // Respects validity window on weekly replacesDay mass.
    const dayCtx = { year: 2027, month: 4, day: 30, isoDateStr: '2027-04-30', weekday: 5 };
    const expiredRep = [
      { id: 'exp', data: { type: 'mass', weekday: 5, start: '08:00', replacesDay: true, validUntil: '2027-04-29' } },
    ];
    assert.equal(isSupersededByRegularReplacesDay({ type: 'mass' }, expiredRep, dayCtx), false);
  });
});
