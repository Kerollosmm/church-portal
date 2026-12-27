import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {
  DEFAULT_FIREBASE_PROJECT_ID,
  GROUNDING_KV_KEY,
  GROUNDING_TTL_SEC,
  buildWorkerGrounding,
  classifySeasonMode,
  fetchAllGroundingSources,
  formatCairoTimestampLine,
  isAdminDocActive,
  refreshAssistantGrounding,
} from './assistant_grounding.js';
import { clampGroundingTtlSec, effectiveFeaturesAt } from './season_preset_eval.js';
import { formatGroundingSummary } from './assistant_worker.js';
import { _resetL1TokenCacheForTesting, toFirestoreFields } from './firestore_rest.js';

const SEED = JSON.parse(fs.readFileSync(new URL('../assets/seed/seed.json', import.meta.url), 'utf8'));
const SCHEDULE_PARITY = JSON.parse(
  fs.readFileSync(new URL('../test/fixtures/assistant_schedule_parity.json', import.meta.url), 'utf8'),
);
const NOTICES_CONTRACT = JSON.parse(
  fs.readFileSync(new URL('../test/fixtures/assistant_notices_contract.json', import.meta.url), 'utf8'),
);

function docsFromMap(map) {
  return Object.entries(map || {}).map(([id, data]) => ({ id, data }));
}

function makeSeedInput(overrides = {}) {
  return {
    church: SEED.settings?.church || {},
    features: SEED.settings?.features || {},
    assistant: {},
    contact: SEED.settings?.contact || {},
    liturgies: docsFromMap(SEED.liturgies),
    seasons: docsFromMap(SEED.seasons),
    meetings: docsFromMap(SEED.meetings),
    activities: docsFromMap(SEED.activities),
    facilities: docsFromMap(SEED.facilities),
    alerts: docsFromMap(SEED.alerts),
    priests: docsFromMap(SEED.priests),
    saints: docsFromMap(SEED.saints),
    milestones: docsFromMap(SEED.milestones),
    categories: [],
    entries: [],
    pages: [],
    ...overrides,
  };
}

function assertIncludesAll(haystack, needles, label) {
  for (const needle of needles) {
    assert.ok(haystack.includes(needle), `${label}: expected output to include ${JSON.stringify(needle)}`);
  }
}

function assertExcludesAll(haystack, needles, label) {
  for (const needle of needles) {
    assert.equal(haystack.includes(needle), false, `${label}: expected output NOT to include ${JSON.stringify(needle)}`);
  }
}

test('preserves nameAr and nameEn on all 47 seed liturgies in both formatGroundingSummary and buildWorkerGrounding', async () => {
  const seedLiturgies = docsFromMap(SEED.liturgies);
  assert.equal(seedLiturgies.length, 47);

  const summary = formatGroundingSummary(SEED.settings.church, seedLiturgies, [], []);
  const { text } = await buildWorkerGrounding(
    makeSeedInput({ seasons: docsFromMap(SEED.seasons).map((s) => ({ ...s, data: { ...s.data, active: true } })) }),
    new Date('2026-11-13T10:00:00Z'),
  );

  for (const { id, data } of seedLiturgies) {
    if (data.visible === false || data.deletedAt) continue;
    assert.ok(summary.includes(data.nameAr), `formatGroundingSummary missing nameAr for ${id}`);
    assert.ok(summary.includes(data.nameEn), `formatGroundingSummary missing nameEn for ${id}`);
    assert.ok(text.includes(data.nameAr), `buildWorkerGrounding missing nameAr for ${id}`);
  }
});

test('computes Cairo date and Coptic liturgical rollover before and after 18:00 Cairo', async () => {
  const beforeRollover = new Date('2026-11-13T15:30:00Z'); // 17:30 Cairo
  const afterRollover = new Date('2026-11-13T16:30:00Z'); // 18:30 Cairo

  const resBefore = await buildWorkerGrounding(makeSeedInput(), beforeRollover);
  const resAfter = await buildWorkerGrounding(makeSeedInput(), afterRollover);

  assert.equal(resBefore.liturgicalDate, '2026-11-13');
  assert.equal(resAfter.liturgicalDate, '2026-11-14');
  assert.equal(formatCairoTimestampLine(beforeRollover), '[Current Cairo time: 2026-11-13 17:30 (Friday)]');
  assertIncludesAll(resBefore.text, ['Today in Cairo: 2026-11-13 (Friday)', '4 Hatour 1743'], 'before rollover');
  assertIncludesAll(resAfter.text, ['5 Hatour 1743', 'liturgical date 2026-11-14'], 'after rollover');
});

test('honors seasonal overrides: replacesRegular, replaceDates, replaceWeekdays, and replacesDay', async () => {
  const baseLits = [
    { id: 'reg-fri', data: { nameAr: 'قداس الجمعة العادي', nameEn: 'Regular Friday Liturgy', weekday: 5, start: '07:00', end: '09:00', visible: true } },
    { id: 'reg-sat', data: { nameAr: 'قداس السبت العادي', nameEn: 'Regular Saturday Liturgy', weekday: 6, start: '07:00', end: '09:00', visible: true } },
    { id: 'lent-fri', data: { nameAr: 'قداس الصوم الكبير', nameEn: 'Great Lent Liturgy', seasonKey: 'great_lent', weekday: 5, start: '12:00', end: '15:00', visible: true } },
    { id: 'feast-sat', data: { nameAr: 'قداس العيد الخاص', nameEn: 'Special Feast Liturgy', seasonKey: 'revival', date: '2027-03-13', start: '08:00', end: '10:30', replacesDay: true, visible: true } },
  ];
  const seasons = [
    {
      id: 'lent',
      data: {
        key: 'great_lent', nameAr: 'الصوم الكبير', nameEn: 'Great Lent',
        startsAt: '2027-03-08T00:00:00+02:00', endsAt: '2027-04-23T23:59:00+02:00',
        active: true, replacesRegular: false, replaceWeekdays: [1, 2, 3, 4, 5],
      },
    },
    {
      id: 'rev',
      data: {
        key: 'revival', nameAr: 'النهضة', nameEn: 'Revival',
        startsAt: '2027-03-10T00:00:00+02:00', endsAt: '2027-03-15T23:59:00+02:00',
        active: true, replacesRegular: false, replaceDates: ['2027-03-13'],
      },
    },
  ];
  // Friday 2027-03-12 06:00 Cairo -> Great Lent replaces Friday regular mass; Saturday 2027-03-13 replaced by replacesDay/replaceDates
  const { text } = await buildWorkerGrounding(
    { church: { nameEn: 'St. Maximus' }, liturgies: baseLits, seasons },
    new Date('2027-03-12T04:00:00Z'),
  );
  assertIncludesAll(text, [
    'Current church season: Great Lent (الصوم الكبير)',
    'Today 2027-03-12 (Friday): Great Lent Liturgy (قداس الصوم الكبير)',
    'Today 2027-03-12 (Friday), NOT held (the season replaces them): Regular Friday Liturgy',
    'Tomorrow 2027-03-13 (Saturday): Special Feast Liturgy (قداس العيد الخاص)',
    'Tomorrow 2027-03-13 (Saturday), NOT held (the season replaces them): Regular Saturday Liturgy',
    'On Monday, Tuesday, Wednesday, Thursday, Friday this season REPLACES regular services',
    'On 2027-03-13 this season REPLACES regular services',
  ], 'seasonal overrides');
});

test('excludes disabled settings/features sections from both grounding data and allowed topics', async () => {
  const features = {
    sections: {
      meetings: false,
      activities: false,
      services: false,
      alerts: false,
      priests: false,
      departedPriests: false,
      saints: false,
      milestones: false,
      contactForm: false,
      customSections: false,
      customPages: false,
    },
  };
  const { text } = await buildWorkerGrounding(
    makeSeedInput({
      features,
      alerts: [{ id: 'a1', data: { titleEn: 'Hidden Alert', active: true, visible: true } }],
      categories: [{ id: 'c1', data: { nameEn: 'Disabled Cat', slug: 'cat', visible: true } }],
      pages: [{ id: 'p1', data: { titleEn: 'Disabled Page', slug: 'pg', visible: true, blocks: [] } }],
    }),
    new Date('2026-11-13T10:00:00Z'),
  );

  assertIncludesAll(text, ['Switched off on this website right now:', 'Sunday school & meetings'], 'off sections');
  assertExcludesAll(text, [
    '- Sunday school and meetings',
    '## Sunday school & meetings',
    '## Activities',
    '## Public services',
    '## Current announcements',
    'Hidden Alert',
    '## Priests serving the church',
    '## Patron saints',
    '## Our story (milestones)',
    'Disabled Cat',
    'Disabled Page',
  ], 'disabled sections excluded');
});

function makeFullGroundingFixture() {
  const dayEventStr = [
    '2026-11-13', '', '19:00', '21:00', 'نهضة القديسين', 'Saints Revival',
    'الأنبا بولس', 'HG Bishop Paul', 'المحبة', 'Love', 'ملاحظة', 'Note',
    'https://example.org/ev', 'https://example.org/prog.pdf', 'البرنامج', 'Programme PDF', 'ev123456',
  ].join('\u001f');

  return {
    church: { nameAr: 'كنيسة القديسين', nameEn: 'St. Maximus', phones: [{ labelEn: 'Office', number: '03-555' }] },
    features: {
      liveEnabled: true,
      liveUrl: 'https://youtube.com/live/abc',
      liveLabelEn: 'Vespers Live',
      liveEndsAt: '2026-11-13T20:00:00Z',
      topEvent: true,
      weddingBookingOff: true,
      dayEvents: [dayEventStr],
    },
    assistant: {
      instructions: 'Be extra welcoming.',
      topics: 'Liturgy times\nMeetings',
      sourceDomains: 'st-takla.org, copticchurch.net',
      mentionUnconfirmed: true,
    },
    contact: {
      categories: [
        {
          labelEn: 'Hall Booking', kind: 'booking', visible: true,
          subtypes: [{ key: 'wedding', labelEn: 'Wedding' }, { key: 'condolence', labelEn: 'Condolence' }],
        },
      ],
    },
    alerts: [
      { id: 'a-now', data: { titleEn: 'Active Notice', startsAt: '2026-11-13T08:00:00Z', endsAt: '2026-11-13T18:00:00Z', active: true, visible: true } },
      { id: 'a-future', data: { titleEn: 'Future Notice', startsAt: '2026-11-14T08:00:00Z', active: true, visible: true } },
      { id: 'a-past', data: { titleEn: 'Expired Notice', endsAt: '2026-11-12T18:00:00Z', active: true, visible: true } },
    ],
    liturgies: [{ id: 'l1', data: { nameAr: 'قداس', nameEn: 'Liturgy', weekday: 5, start: '07:00', end: '09:00', sample: true, visible: true } }],
    categories: [{ id: 'cat1', data: { nameEn: 'Library', slug: 'library', visible: true } }],
    entries: [{ id: 'ent1', data: { categoryId: 'cat1', titleEn: 'Patrology', descEn: 'Books', visible: true } }],
    pages: [{
      id: 'pg1',
      data: {
        titleEn: 'Donations', slug: 'donate', visible: true,
        blocks: [{ type: 'donation', account: '1234', instapay: 'church@ipa', textEn: 'Support' }],
      },
    }],
  };
}

function createMockKv() {
  const kvWrites = [];
  const kvMap = new Map([
    ['oauth_token_cron@sa.test', JSON.stringify({ token: 'tok-1', expiresAt: Date.now() + 3600_000 })],
  ]);
  const kv = {
    async get(k, opts) {
      const v = kvMap.get(k) ?? null;
      return opts?.type === 'json' && typeof v === 'string' ? JSON.parse(v) : v;
    },
    async put(k, v, opts) {
      kvMap.set(k, v);
      kvWrites.push({ key: k, value: v, opts });
    },
  };
  return { kv, kvWrites };
}

function createMockGroundingEnv() {
  const { kv, kvWrites } = createMockKv();
  const env = {
    FIREBASE_PROJECT_ID: DEFAULT_FIREBASE_PROJECT_ID,
    FIREBASE_SERVICE_ACCOUNT: { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'cron@sa.test', private_key: 'unused' },
    PUSH_KV: kv,
  };
  return { env, kvWrites };
}

function createMockGroundingFetch() {
  const state = { fetchedCollections: [], batchGetPaths: [] };
  const docBase = `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents`;
  const fetchImpl = async (url, init) => {
    const s = String(url);
    if (s.includes(':batchGet')) {
      state.batchGetPaths = JSON.parse(init.body).documents.map((d) => d.split('/documents/')[1]);
      return new Response(JSON.stringify([
        { found: { name: `${docBase}/settings/church`, fields: toFirestoreFields({ nameEn: 'St. Maximus' }) } },
        { found: { name: `${docBase}/settings/features`, fields: toFirestoreFields({ sections: { milestones: false, customSections: false, customPages: false } }) } },
        { missing: `${docBase}/settings/assistant` },
        { missing: `${docBase}/settings/contact` },
      ]), { status: 200 });
    }
    const col = new URL(s).pathname.split('/').pop();
    state.fetchedCollections.push(col);
    const docs = col === 'liturgies'
      ? [{ name: `${docBase}/liturgies/fri-1`, fields: toFirestoreFields({ nameAr: 'قداس الجمعة', nameEn: 'Friday Liturgy', weekday: 5, start: '06:30', end: '08:30', visible: true }) }]
      : [];
    return new Response(JSON.stringify({ documents: docs }), { status: 200 });
  };
  return { fetchImpl, state };
}

test('filters alerts by startsAt/endsAt windows and renders live stream, dayEvents, assistant settings, contact, and custom content', async () => {
  const { text } = await buildWorkerGrounding(makeFullGroundingFixture(), new Date('2026-11-13T10:00:00Z'));

  assertIncludesAll(text, [
    'Be extra welcoming.',
    'st-takla.org, copticchurch.net',
    '[UNCONFIRMED] Friday: Liturgy (قداس)',
    'Active Notice',
    '## Live stream now',
    'Vespers Live: https://youtube.com/live/abc',
    '## Church events (today and the next 7 days)',
    'Saints Revival (نهضة القديسين)',
    'speaker: HG Bishop Paul (الأنبا بولس)',
    'Wedding (فرح) hall bookings are NOT accepted',
    'Condolence',
    '## Library (page /section/library)',
    '## Donations (page /page/donate)',
    'account 1234; InstaPay church@ipa;',
  ], 'full grounding features');
  assertExcludesAll(text, ['Future Notice', 'Expired Notice', 'occasions: Wedding'], 'filtered out');
});

test('fetchAllGroundingSources skips disabled collections and refreshAssistantGrounding persists KV snapshot with 24h TTL', async () => {
  _resetL1TokenCacheForTesting();
  const { env, kvWrites } = createMockGroundingEnv();
  const { fetchImpl, state } = createMockGroundingFetch();
  const now = new Date('2026-11-13T10:00:00Z');

  const sources = await fetchAllGroundingSources(env, { now, fetchImpl });
  assert.deepEqual(state.batchGetPaths, ['settings/church', 'settings/features', 'settings/assistant', 'settings/contact']);
  assert.deepEqual(
    ['milestones', 'categories', 'pages'].map((k) => state.fetchedCollections.includes(k)),
    [false, false, false],
  );
  assert.equal(sources.liturgies.length, 1);

  const refreshed = await refreshAssistantGrounding(env, { now, fetchImpl });
  const stored = JSON.parse(kvWrites[0].value);
  assert.deepEqual(
    {
      liturgicalDate: refreshed.liturgicalDate,
      writeCount: kvWrites.length,
      key: kvWrites[0].key,
      ttl: kvWrites[0].opts.expirationTtl,
      builtAtMs: stored.builtAtMs,
    },
    {
      liturgicalDate: '2026-11-13',
      writeCount: 1,
      key: GROUNDING_KV_KEY,
      ttl: GROUNDING_TTL_SEC,
      builtAtMs: now.getTime(),
    },
  );
  assert.ok(stored.text.includes('Friday Liturgy (قداس الجمعة)'));
});

test('isAdminDocActive enforces active flag and expiresAt timestamp', () => {
  const nowMs = Date.parse('2026-11-13T10:00:00Z');
  const cases = [
    [null, false],
    [{ role: 'owner' }, true],
    [{ role: 'editor', active: true }, true],
    [{ role: 'editor', active: false }, false],
    [{ role: 'editor', expiresAt: '2026-11-14T00:00:00Z' }, true],
    [{ role: 'editor', expiresAt: '2026-11-13T09:59:59Z' }, false],
  ];
  for (const [doc, expected] of cases) {
    assert.equal(isAdminDocActive(doc, nowMs), expected);
  }
});

function toDoc(item) {
  const { id, ...data } = item;
  return { id, data };
}

test('Worker grounding matches shared schedule parity fixtures (ADR-197)', async () => {
  const v = SCHEDULE_PARITY.midnightOvernightVigil;
  const vigilOut = await buildWorkerGrounding(
    makeSeedInput({
      seasons: [toDoc(v.season)],
      liturgies: [toDoc(v.vigilLiturgy), toDoc(v.earlyRegularLiturgy)],
    }),
    new Date(v.nowUtc),
  );
  assert.ok(vigilOut.text.includes(v.expectedOngoingSubstring), 'expected ONGOING vigil line');
  assert.ok(vigilOut.text.includes(v.expectedNotHeldSubstring), 'expected NOT held early regular mass');

  const f = SCHEDULE_PARITY.futureAnnouncedAndUnannounced;
  const futureOut = await buildWorkerGrounding(
    makeSeedInput({
      seasons: [toDoc(f.unannouncedSeason), toDoc(f.announcedVigilSeason)],
      liturgies: [toDoc(f.unannouncedLiturgy), toDoc(f.announcedVigilLiturgy)],
    }),
    new Date(f.nowUtc),
  );
  assert.ok(!futureOut.text.includes('Hidden Revival'), 'unannounced season must be hidden');
  assert.ok(!futureOut.text.includes('Hidden Prayer'), 'unannounced liturgy must be hidden');
  assert.ok(futureOut.text.includes(f.expectedContinuesSubstring), 'expected CONTINUES overnight line');

  const seven = SCHEDULE_PARITY.sevenWeekdayFullPause;
  assert.equal(classifySeasonMode(seven.season), seven.expectedMode);
  const sevenOut = await buildWorkerGrounding(
    makeSeedInput({ seasons: [toDoc(seven.season)], liturgies: [] }),
    new Date(seven.nowUtc),
  );
  assert.ok(sevenOut.text.includes(seven.expectedHeaderSubstring));

  const emptyShift = SCHEDULE_PARITY.emptyBoundedWeekdayShift;
  assert.equal(classifySeasonMode(emptyShift.season), emptyShift.expectedMode);
  const shiftOut = await buildWorkerGrounding(
    makeSeedInput({ seasons: [toDoc(emptyShift.season)], liturgies: [] }),
    new Date(emptyShift.nowUtc),
  );
  assert.ok(!shiftOut.text.includes(emptyShift.forbiddenSubstring));
  assert.ok(shiftOut.text.includes('No season services are listed yet (see the weekday replacement rules below).'));

  const prog = SCHEDULE_PARITY.seasonProgramMetadata;
  const progOut = await buildWorkerGrounding(
    makeSeedInput({ seasons: [toDoc(prog.season)], liturgies: [toDoc(prog.liturgy)] }),
    new Date(prog.nowUtc),
  );
  assertIncludesAll(progOut.text, prog.expectedSubstrings, 'seasonProgramMetadata');
});

function assertPresetNotice(text, tc) {
  if (tc.expectNoticeEmpty) {
    assert.ok(!text.includes('Upcoming seasonal schedule change'), `${tc.name}: no upcoming notice`);
    assert.ok(!text.includes('currently paused for Holy Week'), `${tc.name}: no running notice`);
    return;
  }
  assertIncludesAll(text, tc.expectNoticeContains, tc.name);
}

function assertBannerCase(text, bc) {
  if (!bc.expectVisible) {
    assert.ok(!text.includes('## Home announcement banner'), `${bc.name}: hidden banner omitted`);
    return;
  }
  assert.ok(text.includes('## Home announcement banner'), `${bc.name}: banner header`);
  if (bc.expectLink) {
    assert.ok(text.includes(bc.expectLink), `${bc.name}: expected link`);
    return;
  }
  if (bc.features.bannerLink) {
    assert.ok(!text.includes(bc.features.bannerLink), `${bc.name}: disabled link suppressed`);
  }
}

test('Worker season-preset notices and effectiveFeaturesAt match shared contract fixtures (ADR-197)', async () => {
  const seasons = NOTICES_CONTRACT.seasons.map(toDoc);
  for (const tc of NOTICES_CONTRACT.stagedPresetCases) {
    const now = new Date(tc.nowUtc);
    const eff = effectiveFeaturesAt(tc.features, now.getTime());
    assert.equal(eff.sections.meetings, tc.expectMeetingsEnabled, `${tc.name}: meetings`);
    assert.equal(Boolean(eff.weddingBookingOff), tc.expectWeddingBookingOff, `${tc.name}: weddingBookingOff`);
    assert.equal(eff.liveUrl, tc.expectLiveUrl, `${tc.name}: liveUrl`);

    const out = await buildWorkerGrounding(
      makeSeedInput({ features: tc.features, seasons, liturgies: [] }),
      now,
    );
    assertPresetNotice(out.text, tc);
  }
});

test('Worker home-banner notices match shared contract fixtures (ADR-197)', async () => {
  for (const bc of NOTICES_CONTRACT.bannerCases) {
    const out = await buildWorkerGrounding(
      makeSeedInput({ features: bc.features, seasons: [], liturgies: [] }),
      new Date('2027-04-20T10:00:00Z'),
    );
    assertBannerCase(out.text, bc);
  }
});

test('clampGroundingTtlSec clamps KV expiration to preset startsAt/endsAt with 60s floor', () => {
  const features = {
    seasonPreset: {
      startsAt: '2027-04-25T22:00:00Z',
      endsAt: '2027-05-02T22:00:00Z',
    },
  };
  // 400s before startsAt -> clamped to 400s (< default 1200s).
  assert.equal(clampGroundingTtlSec(features, Date.parse('2027-04-25T21:53:20Z'), 1200), 400);
  // 20s before endsAt -> floored to 60s (Cloudflare KV minimum).
  assert.equal(clampGroundingTtlSec(features, Date.parse('2027-05-02T21:59:40Z'), 1200), 60);
  // Far from boundaries -> default TTL unchanged.
  assert.equal(clampGroundingTtlSec(features, Date.parse('2027-04-20T10:00:00Z'), 1200), 1200);
});

test('PR-24.7b: decodes U+001F PageBlock strings and U+001E list/details/ADR-225 donation subfields', async () => {
  const S = '\u001f';
  const SUB = '\u001e';
  const pages = [
    {
      id: 'pg-packed',
      data: {
        titleAr: 'التبرعات والأسئلة',
        titleEn: 'Donations & FAQ',
        slug: 'donations-faq',
        visible: true,
        blocks: [
          ['heading', 'طرق التبرع', 'Ways to Give', '', '', '', ''].join(S),
          ['paragraph', 'مرحبا بكم', 'Welcome', '', '', '', ''].join(S),
          ['list', `نقدي${SUB}تحويل بنكي`, `Cash${SUB}Bank transfer`, '', 'bullet', '', ''].join(S),
          ['details', `المواعيد${SUB}يوميًا ٩-٥`, `Hours${SUB}Daily 9-5`, '', '', '', ''].join(S),
          [
            'donation',
            `للتبرع${SUB}حساب رسمي فقط`,
            `For giving${SUB}Official account only`,
            '',
            `123456${SUB}NBE${SUB}EG110002`,
            'church@ipa',
            '01001234567',
          ].join(S),
          ['button', 'استمارة', 'Form', '/contact', '', '', ''].join(S),
          ['image', '', '', 'https://img.example/a.jpg', '', '', ''].join(S),
        ],
      },
    },
  ];
  // 2026-10-08 (Thu, non-fasting)
  const { text } = await buildWorkerGrounding(
    makeSeedInput({ features: { sections: { customPages: true } }, pages, liturgies: [], seasons: [] }),
    new Date('2026-10-08T10:00:00Z'),
  );
  assertIncludesAll(
    text,
    [
      '## Donations & FAQ (التبرعات والأسئلة) (page /page/donations-faq)',
      '### Ways to Give (طرق التبرع)',
      'Welcome (مرحبا بكم)',
      '- Cash (نقدي); Bank transfer (تحويل بنكي)',
      '- Hours (المواعيد): Daily 9-5 (يوميًا ٩-٥)',
      '- Donations: bank NBE; account 123456; IBAN EG110002; InstaPay church@ipa; mobile wallet 01001234567; For giving (للتبرع) (Official account only (حساب رسمي فقط))',
      '- Form (استمارة): /contact',
    ],
    'packed PageBlock decoding',
  );
  assertExcludesAll(text, ['https://img.example/a.jpg'], 'image block excluded from text');
});

test('PR-24.7b: buildContactFormLines handles staged presets, Coptic lockouts, fasting seasons, multi-day fasts, and fetches seasons when only contactForm is enabled', async () => {
  const S = '\u001f';
  const SUB = '\u001e';
  const contact = {
    categories: {
      c2: [
        'booking',
        '1',
        '0',
        '20',
        'حجز قاعة',
        'Hall Booking',
        `wedding|فرح|Wedding${SUB}condolence|عزاء|Condolence`,
      ].join(S),
    },
  };

  // 1) Staged seasonPreset NOT active yet on 2026-10-08 (Thu, non-fasting): weddings OPEN, rule STILL emitted
  const stagedFeatures = {
    sections: { contactForm: true },
    weddingBookingOff: false,
    seasonPreset: {
      key: 'fast',
      startsAt: '2026-11-01T00:00:00Z',
      endsAt: '2026-11-10T00:00:00Z',
      options: ['weddingOff'],
      staged: { weddingBookingOff: true },
    },
  };
  const beforeWindow = await buildWorkerGrounding(
    makeSeedInput({ features: stagedFeatures, contact, liturgies: [], seasons: [] }),
    new Date('2026-10-08T10:00:00Z'),
  );
  assertIncludesAll(
    beforeWindow.text,
    [
      '- Hall Booking (حجز قاعة): booking; occasions: Wedding (فرح), Condolence (عزاء)',
      'Coptic Orthodox hall-booking rule: Weddings (فرح / إكليل) are not held during any Coptic fasting season',
    ],
    'before staged window on non-fasting Thu',
  );
  assertExcludesAll(beforeWindow.text, ['Wedding (فرح) hall bookings are paused', 'Wedding (فرح) hall bookings are NOT accepted'], 'staged preset not active early');

  // 2) Inside staged window: effective weddingBookingOff = true hides Wedding and adds notice
  const insideWindow = await buildWorkerGrounding(
    makeSeedInput({ features: stagedFeatures, contact, liturgies: [], seasons: [] }),
    new Date('2026-11-05T10:00:00Z'),
  );
  assertIncludesAll(insideWindow.text, ['occasions: Condolence (عزاء)', 'Wedding (فرح) hall bookings are paused'], 'inside staged preset window');
  assertExcludesAll(insideWindow.text, ['occasions: Wedding'], 'wedding hidden inside preset window');

  // 2b) Expired legacy preset restores weddingBookingOff=false after endsAt
  const expiredPresetFeatures = {
    sections: { contactForm: true },
    weddingBookingOff: true,
    seasonPreset: {
      key: 'fast',
      startsAt: '2026-10-01T00:00:00Z',
      endsAt: '2026-10-06T00:00:00Z',
      options: ['weddingOff'],
      previous: { weddingBookingOff: false },
    },
  };
  const afterExpired = await buildWorkerGrounding(
    makeSeedInput({ features: expiredPresetFeatures, contact, liturgies: [], seasons: [] }),
    new Date('2026-10-08T10:00:00Z'),
  );
  assertIncludesAll(afterExpired.text, ['occasions: Wedding (فرح), Condolence (عزاء)'], 'expired preset restores weddings');
  assertExcludesAll(afterExpired.text, ['Wedding (فرح) hall bookings are NOT accepted'], 'expired preset lifts pause');

  // 3) Active admin fasting season locks weddings even when weddingBookingOff=false
  const activeFastSeason = {
    id: 's-fast',
    data: {
      key: 'marian',
      nameAr: 'صوم العذراء',
      nameEn: "St. Mary's Fast",
      startsAt: '2026-10-01T00:00:00Z',
      endsAt: '2026-10-12T00:00:00Z',
      active: true,
    },
  };
  const withFastSeason = await buildWorkerGrounding(
    makeSeedInput({ features: { sections: { contactForm: true }, weddingBookingOff: false }, contact, liturgies: [], seasons: [activeFastSeason] }),
    new Date('2026-10-08T10:00:00Z'),
  );
  assertIncludesAll(withFastSeason.text, ['Wedding (فرح) hall bookings are NOT accepted', 'occasions: Condolence (عزاء)'], 'active fasting season locks weddings');
  assertExcludesAll(withFastSeason.text, ['occasions: Wedding'], 'wedding hidden during active fasting season');

  // 4) Coptic multi-day fasts (Epiphany Paramoun, Nativity Paramoun, Jonah, Great Lent, Apostles, Nativity Fast, Virgin Mary) lock weddings; weekly Wed does NOT
  const multiDayFastDates = [
    '2027-01-18T10:00:00Z', // Epiphany Paramoun (Mon Jan 18, 2027)
    '2027-01-06T10:00:00Z', // Nativity Paramoun
    '2027-02-22T10:00:00Z', // Jonah's Fast
    '2027-03-15T10:00:00Z', // Great Lent
    '2027-04-30T10:00:00Z', // Holy Week (Good Friday)
    '2027-06-22T10:00:00Z', // Apostles' Fast
    '2026-11-26T10:00:00Z', // Nativity Fast
    '2026-08-10T10:00:00Z', // St. Mary's Fast
  ];
  for (const iso of multiDayFastDates) {
    const res = await buildWorkerGrounding(
      makeSeedInput({ features: { sections: { contactForm: true }, weddingBookingOff: false }, contact, liturgies: [], seasons: [] }),
      new Date(iso),
    );
    assertIncludesAll(res.text, ['Wedding (فرح) hall bookings are NOT accepted', 'occasions: Condolence (عزاء)'], `multi-day fast ${iso}`);
    assertExcludesAll(res.text, ['occasions: Wedding'], `multi-day fast hides Wedding on ${iso}`);
  }

  // Regular Wednesday (weekly fast excluded from copticMultiDayFastOn) leaves Wedding option visible
  const regularWed = await buildWorkerGrounding(
    makeSeedInput({ features: { sections: { contactForm: true }, weddingBookingOff: false }, contact, liturgies: [], seasons: [] }),
    new Date('2026-10-07T10:00:00Z'),
  );
  assertIncludesAll(regularWed.text, ['occasions: Wedding (فرح), Condolence (عزاء)'], 'regular Wednesday leaves category options open');

  // 5) fetchAllGroundingSources still fetches seasons when schedule is disabled and contactForm is enabled
  _resetL1TokenCacheForTesting();
  const { env } = createMockGroundingEnv();
  const baseFetch = createMockGroundingFetch().fetchImpl;
  const fetchedCols = [];
  const spyFetch = async (url, init) => {
    const s = String(url);
    if (s.includes(':batchGet')) {
      return new Response(
        JSON.stringify([
          { found: { name: 'projects/test-proj/databases/(default)/documents/settings/church', fields: toFirestoreFields({ nameEn: 'St. Maximus' }) } },
          { found: { name: 'projects/test-proj/databases/(default)/documents/settings/features', fields: toFirestoreFields({ sections: { schedule: false, contactForm: true } }) } },
          { missing: 'projects/test-proj/databases/(default)/documents/settings/assistant' },
          { missing: 'projects/test-proj/databases/(default)/documents/settings/contact' },
        ]),
        { status: 200 },
      );
    }
    const m = s.match(/\/documents\/([^?]+)/);
    if (m) fetchedCols.push(m[1]);
    return baseFetch(url, init);
  };
  await fetchAllGroundingSources(env, { now: new Date('2026-10-08T10:00:00Z'), fetchImpl: spyFetch });
  assert.ok(fetchedCols.includes('seasons'), 'seasons must be fetched when contactForm is enabled even if schedule is disabled');
});

test('refreshAssistantGrounding clamps KV TTL to the next Cairo Coptic multi-day fast boundary', async () => {
  _resetL1TokenCacheForTesting();
  const { env, kvWrites } = createMockGroundingEnv();
  const { fetchImpl } = createMockGroundingFetch();
  // 2026-08-06T21:00 Cairo (UTC+3) is 3h (10800s) before Aug 7 Cairo midnight (St. Mary's Fast start).
  const beforeFast = new Date('2026-08-06T18:00:00Z');
  const out = await refreshAssistantGrounding(env, { now: beforeFast, fetchImpl });
  assert.equal(kvWrites.at(-1).opts.expirationTtl, 10800);
  assert.equal(out.expiresAtMs, beforeFast.getTime() + 10800 * 1000);
});

