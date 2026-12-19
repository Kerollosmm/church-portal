import test from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync } from 'node:crypto';
import {
  calculateLiturgicalRolloverDate,
  formatDdMmYyyy,
  copticDateOfIso,
  parseKatamerosDay,
  countReadingsAndSynaxarium,
  syncDailyReadingsAndSynaxarium,
} from './readings_syncer.js';
import { _resetL1TokenCacheForTesting } from './firestore_rest.js';

test('calculateLiturgicalRolloverDate: rolls over at 18:00 Cairo time (16:00 UTC in standard time)', () => {
  // Before rollover (15:59:59 UTC -> 17:59:59 Cairo)
  const dBefore = new Date('2026-11-11T15:59:59Z');
  assert.equal(calculateLiturgicalRolloverDate(dBefore), '2026-11-11');

  // Exact rollover (16:00:00 UTC -> 18:00:00 Cairo)
  const dAt = new Date('2026-11-11T16:00:00Z');
  assert.equal(calculateLiturgicalRolloverDate(dAt), '2026-11-12');

  // After rollover (16:30:00 UTC -> 18:30:00 Cairo)
  const dAfter = new Date('2026-11-11T16:30:00Z');
  assert.equal(calculateLiturgicalRolloverDate(dAfter), '2026-11-12');

  // Cairo midnight (22:15:00 UTC -> 00:15:00 Cairo next day) must not treat hour 24 as >= 18
  const dMidnight = new Date('2026-12-19T22:15:00Z');
  assert.equal(calculateLiturgicalRolloverDate(dMidnight), '2026-12-20');
});

test('formatDdMmYyyy formats ISO date to Katameros API format', () => {
  assert.equal(formatDdMmYyyy('2026-11-12'), '12-11-2026');
  assert.equal(formatDdMmYyyy('2027-01-07'), '07-01-2027');
});

test('copticDateOfIso computes accurate Coptic calendar date', () => {
  // 8 Nov 2026 is 29 Paopi 1743 (29/2/1743)
  assert.equal(copticDateOfIso('2026-11-08'), '29/2/1743');
});

test('parseKatamerosDay transforms raw API structure into DayReadings JSON preserving tashkeel', () => {
  const fixture = {
    title: 'تذكار الأعياد السيدية',
    copticDate: null,
    sections: [
      {
        id: 1,
        title: 'العشية',
        subSections: [
          {
            id: 1,
            title: 'المزمور والإنجيل',
            readings: [
              {
                id: 101,
                title: null,
                introduction: 'مزمور لداود',
                conclusion: 'هللويا',
                passages: [
                  {
                    bookId: 19,
                    bookTranslation: 'مزامير',
                    chapter: 144,
                    ref: '144:5,7',
                    verses: [
                      { number: 5, text: 'يَارَبُّ، طَأْطِئْ سَمَاوَاتِكَ' },
                      { number: 7, text: 'أَرْسِلْ يَدَكَ مِنَ ٱلْعَلَاءِ' },
                    ],
                  },
                ],
              },
              {
                id: 102,
                title: null,
                introduction: 'من إنجيل لوقا',
                conclusion: 'والمجد لله دائماً',
                passages: [
                  {
                    bookId: 42,
                    bookTranslation: 'لوقا',
                    chapter: 12,
                    ref: '12:32-44',
                    verses: [
                      { number: 32, text: 'لَا تَخَفْ، أَيُّهَا ٱلْقَطِيعُ ٱلصَّغِيرُ' },
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
      {
        id: 3,
        title: 'القداس',
        subSections: [
          {
            id: 10,
            title: 'السنكسار',
            readings: [
              {
                id: 301,
                title: 'تذكار رئيس الملائكة ميخائيل',
                introduction: '',
                conclusion: '',
                passages: [],
                html: '<p>في مثل هذا اليوم تُعيّد الكنيسة بتذكار الملاك ميخائيل.</p>',
              },
            ],
          },
        ],
      },
    ],
  };

  const parsed = parseKatamerosDay(fixture, '2026-11-12');
  assert.equal(parsed.date, '2026-11-12');
  assert.equal(parsed.coptic, '3/3/1743'); // Fallback computed date
  assert.equal(parsed.titleAr, 'تذكار الأعياد السيدية');
  assert.equal(parsed.sections.length, 2);

  // Vespers section
  const vespers = parsed.sections[0];
  assert.equal(vespers.key, 'vespers');
  assert.equal(vespers.readings.length, 2);
  assert.equal(vespers.readings[0].kind, 'psalm');
  assert.equal(vespers.readings[0].refEn, 'Psalms 144:5,7');
  assert.equal(vespers.readings[0].textAr, 'يَارَبُّ، طَأْطِئْ سَمَاوَاتِكَ أَرْسِلْ يَدَكَ مِنَ ٱلْعَلَاءِ');
  assert.equal(vespers.readings[1].kind, 'gospel');
  assert.equal(vespers.readings[1].refEn, 'Luke 12:32-44');

  // Liturgy Synaxarium
  const liturgy = parsed.sections[1];
  assert.equal(liturgy.key, 'liturgy');
  assert.equal(liturgy.readings[0].kind, 'synaxarium');
  assert.equal(liturgy.readings[0].titleAr, 'تذكار رئيس الملائكة ميخائيل');
  assert.equal(liturgy.readings[0].textAr, 'في مثل هذا اليوم تُعيّد الكنيسة بتذكار الملاك ميخائيل.');

  const counts = countReadingsAndSynaxarium(parsed);
  assert.equal(counts.readingsCount, 3);
  assert.equal(counts.synaxariumCount, 1);
});

test('syncDailyReadingsAndSynaxarium: skips duplicate write when KV already has fresh data', async () => {
  const cachedData = {
    date: '2026-11-12',
    sections: [{ key: 'liturgy', readings: [{ kind: 'gospel' }, { kind: 'synaxarium' }] }],
  };

  const mockKv = {
    get: async (key) => (key === 'reading:2026-11-12' ? cachedData : null),
    put: async () => assert.fail('Should not write to KV when already cached'),
  };

  const res = await syncDailyReadingsAndSynaxarium(
    { PUSH_KV: mockKv },
    { targetDate: '2026-11-12' }
  );

  assert.equal(res.status, 'skipped');
  assert.equal(res.date, '2026-11-12');
  assert.equal(res.readingsCount, 2);
  assert.equal(res.synaxariumCount, 1);
});

test('syncDailyReadingsAndSynaxarium: throws on unreachable Katameros API so caller reports to Sentry', async () => {
  const mockFetch = async () => new Response('Internal Server Error', { status: 500 });
  const mockKv = {
    get: async () => null,
    put: async () => assert.fail('Should not write to KV when Katameros fetch fails'),
  };

  await assert.rejects(
    () => syncDailyReadingsAndSynaxarium(
      { PUSH_KV: mockKv },
      { targetDate: '2026-11-12', fetchImpl: mockFetch, baseDelayMs: 1 },
    ),
    /Katameros API failed \(500\)/,
  );
});

test('syncDailyReadingsAndSynaxarium: executes full bilingual sync to Firestore and KV on fresh date', async () => {
  _resetL1TokenCacheForTesting();

  const { privateKey } = generateKeyPairSync('rsa', {
    modulusLength: 2048,
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
  });

  const validSa = {
    project_id: 'test-project',
    client_email: 'test@serviceaccount.com',
    private_key: privateKey,
  };

  const rawArFixture = {
    title: 'تذكار سنوي',
    copticDate: '3/3/1743',
    sections: [
      {
        id: 3,
        title: 'القداس',
        subSections: [
          {
            id: 1,
            title: 'المزمور والإنجيل',
            readings: [
              {
                id: 1,
                title: 'المزمور',
                passages: [{ bookId: 19, ref: '23:1', verses: [{ text: 'الرب راعي' }] }],
              },
            ],
          },
          {
            id: 10,
            title: 'السنكسار',
            readings: [{ id: 2, title: 'تذكار رئيس الملائكة ميخائيل', html: '<p>نص</p>' }],
          },
        ],
      },
    ],
  };

  const rawEnFixture = {
    title: 'Annual Commemoration',
    copticDate: '3/3/1743',
    sections: [
      {
        id: 3,
        title: 'Liturgy',
        subSections: [
          {
            id: 10,
            title: 'Synaxarium',
            readings: [{ id: 2, title: 'Commemoration of Archangel Michael' }],
          },
        ],
      },
    ],
  };

  let writtenDocUrl = null;
  let writtenDocBody = null;
  let kvPutKey = null;
  let kvPutVal = null;
  let kvTtl = null;

  const mockFetch = async (url, options) => {
    if (url.includes('languageId=3')) {
      return new Response(JSON.stringify(rawArFixture), { status: 200 });
    }
    if (url.includes('languageId=2')) {
      return new Response(JSON.stringify(rawEnFixture), { status: 200 });
    }
    if (url.includes('oauth2.googleapis.com')) {
      return new Response(JSON.stringify({ access_token: 'fake_access_token' }), { status: 200 });
    }
    if (url.includes('firestore.googleapis.com')) {
      writtenDocUrl = url;
      writtenDocBody = JSON.parse(options.body);
      return new Response(JSON.stringify({ fields: writtenDocBody.fields }), { status: 200 });
    }
    return new Response('Not found', { status: 404 });
  };

  const mockKv = {
    get: async () => null,
    put: async (k, v, opts) => {
      kvPutKey = k;
      kvPutVal = JSON.parse(v);
      kvTtl = opts?.expirationTtl;
    },
  };

  const res = await syncDailyReadingsAndSynaxarium(
    {
      PUSH_KV: mockKv,
      FIREBASE_PROJECT_ID: 'test-project',
      FIREBASE_SERVICE_ACCOUNT: JSON.stringify(validSa),
    },
    {
      targetDate: '2026-11-12',
      fetchImpl: mockFetch,
    }
  );

  assert.equal(res.status, 'ok');
  assert.equal(res.date, '2026-11-12');
  assert.equal(res.readingsCount, 2);
  assert.equal(res.synaxariumCount, 1);

  // Check Firestore write includes bilingual commemoration fields
  assert.ok(writtenDocUrl.includes('/projects/test-project/databases/(default)/documents/readings/2026-11-12'));
  assert.equal(writtenDocBody.fields.feastAr.stringValue, 'تذكار سنوي');
  assert.equal(writtenDocBody.fields.feastEn.stringValue, 'Annual Commemoration');
  assert.equal(writtenDocBody.fields.synaxariumAr.arrayValue.values[0].stringValue, 'تذكار رئيس الملائكة ميخائيل');
  assert.equal(writtenDocBody.fields.synaxariumEn.arrayValue.values[0].stringValue, 'Commemoration of Archangel Michael');

  // Check KV write
  assert.equal(kvPutKey, 'reading:2026-11-12');
  assert.equal(kvPutVal.titleEn, 'Annual Commemoration');
  assert.deepEqual(kvPutVal.synaxariumEn, ['Commemoration of Archangel Michael']);
  assert.equal(kvTtl, 7 * 86400);
});

test('syncDailyReadingsAndSynaxarium: throws on Firestore write error and does not mark KV cached', async () => {
  _resetL1TokenCacheForTesting();
  const sa = { project_id: 'test-project', client_email: 'fs@sa.test', private_key: 'unused' };
  const kvMap = new Map([
    [`oauth_token_${sa.client_email}`, JSON.stringify({ token: 'cached-token', expiresAt: Date.now() + 3600_000 })],
  ]);
  const mockKv = {
    get: async (k, opts) => {
      const v = kvMap.get(k) ?? null;
      return opts?.type === 'json' && typeof v === 'string' ? JSON.parse(v) : v;
    },
    put: async (k) => {
      if (k.startsWith('reading:')) assert.fail('Must not cache reading in KV when Firestore write fails');
    },
  };
  const mockFetch = async (url) => {
    if (String(url).includes('api.katameros.app')) {
      return new Response(JSON.stringify({ title: 'تذكار', sections: [] }), { status: 200 });
    }
    return new Response('Permission Denied', { status: 403 });
  };

  await assert.rejects(
    () => syncDailyReadingsAndSynaxarium(
      { PUSH_KV: mockKv, FIREBASE_PROJECT_ID: 'test-project', FIREBASE_SERVICE_ACCOUNT: sa },
      { targetDate: '2026-11-12', fetchImpl: mockFetch, baseDelayMs: 1 },
    ),
    /Firestore setDoc failed on readings\/2026-11-12 \(403\)/,
  );
});

test('syncDailyReadingsAndSynaxarium: attaches AbortSignal and retries once on Katameros HTTP 503', async () => {
  let arAttempts = 0;
  let enAttempts = 0;
  const signals = [];
  const rawPayload = {
    title: 'تذكار عابر',
    copticDate: '3/3/1743',
    sections: [
      {
        id: 3,
        title: 'القداس',
        subSections: [
          {
            id: 1,
            title: 'المزمور والإنجيل',
            readings: [
              { id: 1, title: 'المزمور', passages: [{ bookId: 19, ref: '23:1', verses: [{ text: 'الرب راعي' }] }] },
            ],
          },
        ],
      },
    ],
  };

  const mockFetch = async (url, init) => {
    signals.push(init?.signal);
    if (String(url).includes('languageId=3')) {
      arAttempts += 1;
      if (arAttempts === 1) return new Response('Service Unavailable', { status: 503 });
      return new Response(JSON.stringify(rawPayload), { status: 200 });
    }
    enAttempts += 1;
    return new Response(JSON.stringify({ title: 'Transient Feast', sections: [] }), { status: 200 });
  };
  const mockKv = { get: async () => null, put: async () => {} };

  const res = await syncDailyReadingsAndSynaxarium(
    { PUSH_KV: mockKv },
    { targetDate: '2026-11-12', fetchImpl: mockFetch, baseDelayMs: 1 },
  );

  assert.equal(res.status, 'ok');
  assert.equal(arAttempts, 2);
  assert.equal(enAttempts, 1);
  assert.ok(signals.every((s) => s instanceof AbortSignal));
});

test('syncDailyReadingsAndSynaxarium: aborts on timeout and throws after 1 retry', async () => {
  let attempts = 0;
  let abortedCount = 0;

  const mockFetch = (_url, init) => new Promise((_resolve, reject) => {
    attempts += 1;
    init.signal.addEventListener('abort', () => {
      abortedCount += 1;
      reject(new DOMException('The operation was aborted.', 'AbortError'));
    }, { once: true });
  });
  const mockKv = { get: async () => null, put: async () => {} };

  await assert.rejects(
    () => syncDailyReadingsAndSynaxarium(
      { PUSH_KV: mockKv },
      { targetDate: '2026-11-12', fetchImpl: mockFetch, timeoutMs: 15, baseDelayMs: 1 },
    ),
    { name: 'AbortError' },
  );
  assert.equal(attempts, 2);
  assert.equal(abortedCount, 2);
});

test('DST rollover: 15:00 UTC and 16:00 UTC cover 18:00 Cairo in both EEST (summer) and EET (winter) with 1 write/day', async () => {
  for (const scenario of [
    // Summer EEST (UTC+3): 15:00 UTC = 18:00 Cairo -> rolls to 2026-07-02; 16:00 UTC = 19:00 Cairo -> skips 2026-07-02
    { name: 'summer', t15: '2026-07-01T15:00:00Z', t16: '2026-07-01T16:00:00Z', expectedDate: '2026-07-02', seedKey: null },
    // Winter EET (UTC+2): 15:00 UTC = 17:00 Cairo -> skips cached 2026-11-11; 16:00 UTC = 18:00 Cairo -> syncs 2026-11-12
    { name: 'winter', t15: '2026-11-11T15:00:00Z', t16: '2026-11-11T16:00:00Z', expectedDate: '2026-11-12', seedKey: 'reading:2026-11-11' },
  ]) {
    const kv = new Map();
    if (scenario.seedKey) {
      kv.set(scenario.seedKey, JSON.stringify({ date: '2026-11-11', sections: [{ key: 'liturgy', readings: [{ kind: 'gospel' }] }] }));
    }
    let kvReads = 0;
    let kvWrites = 0;
    let katamerosCalls = 0;
    const mockKv = {
      get: async (k, opts) => {
        kvReads += 1;
        const v = kv.get(k) ?? null;
        return opts?.type === 'json' && typeof v === 'string' ? JSON.parse(v) : v;
      },
      put: async (k, v) => {
        kvWrites += 1;
        kv.set(k, v);
      },
    };
    const mockFetch = async () => {
      katamerosCalls += 1;
      return new Response(JSON.stringify({
        title: 'Feast',
        sections: [{ id: 3, title: 'القداس', subSections: [{ id: 1, title: 'المزمور والإنجيل', readings: [{ id: 1, passages: [] }] }] }],
      }), { status: 200 });
    };

    const r1 = await syncDailyReadingsAndSynaxarium({ PUSH_KV: mockKv }, { nowMs: Date.parse(scenario.t15), fetchImpl: mockFetch });
    const r2 = await syncDailyReadingsAndSynaxarium({ PUSH_KV: mockKv }, { nowMs: Date.parse(scenario.t16), fetchImpl: mockFetch });

    assert.equal(kvReads, 2, `${scenario.name}: at most 2 KV reads/day`);
    assert.equal(kvWrites, 1, `${scenario.name}: exactly 1 KV write/day`);
    assert.equal(katamerosCalls, 2, `${scenario.name}: 1 AR + 1 EN fetch/day`);
    assert.ok(kv.has(`reading:${scenario.expectedDate}`), `${scenario.name}: synced ${scenario.expectedDate}`);
    assert.notEqual(r1.status, r2.status, `${scenario.name}: one ok, one skipped`);
  }
});

