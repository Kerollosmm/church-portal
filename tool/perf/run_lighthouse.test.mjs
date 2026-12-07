import assert from 'node:assert/strict';
import test from 'node:test';

import {
  extractRunMetrics,
  formatIterationNotes,
  formatMarkdownTable,
  median,
  summarizeRuns,
} from './run_lighthouse.mjs';

test('median handles odd, even, and empty numeric arrays', () => {
  assert.equal(median([]), null);
  assert.equal(median([42]), 42);
  assert.equal(median([30, 10, 20]), 20);
  assert.equal(median([10, 20, 30, 40]), 25);
});

test('extractRunMetrics parses Lighthouse LHR fields, user timings, main.js bytes, and bfcache', () => {
  const sampleLhr = {
    categories: {
      performance: { score: 0.56 },
      accessibility: { score: 1 },
      'best-practices': { score: 0.96 },
      seo: { score: 1 },
    },
    audits: {
      'first-contentful-paint': { numericValue: 1850 },
      'largest-contentful-paint': { numericValue: 4120 },
      'total-blocking-time': { numericValue: 920 },
      'total-byte-weight': { numericValue: 4194304 },
      'bf-cache': { score: 0 },
      'user-timings': {
        details: {
          items: [
            { name: 'flutter-first-frame', timingType: 'Mark', startTime: 6200 },
            { name: 'app-content-ready', timingType: 'Mark', startTime: 8450 },
          ],
        },
      },
      'network-requests': {
        details: {
          items: [
            {
              url: 'https://maximos-domadios-church.web.app/main.93ccb021cde4.dart.js',
              transferSize: 1098240,
            },
            {
              url: 'https://maximos-domadios-church.web.app/main.dart.js_1.part.js',
              transferSize: 45000,
            },
          ],
        },
      },
    },
  };

  const m = extractRunMetrics(sampleLhr);
  assert.equal(m.perfScore, 56);
  assert.equal(m.a11yScore, 100);
  assert.equal(m.bpScore, 96);
  assert.equal(m.seoScore, 100);
  assert.equal(m.fcpMs, 1850);
  assert.equal(m.lcpMs, 4120);
  assert.equal(m.tbtMs, 920);
  assert.equal(m.firstFrameMs, 6200);
  assert.equal(m.contentReadyMs, 8450);
  assert.equal(m.totalBytes, 4194304);
  assert.equal(m.mainJsBytes, 1098240);
  assert.equal(m.bfcachePassed, false);
});

test('summarizeRuns computes medians per route and preset and formats a markdown table', () => {
  const runs = [
    {
      route: '/',
      preset: 'mobile',
      perfScore: 52,
      a11yScore: 100,
      bpScore: 100,
      seoScore: 100,
      fcpMs: 1800,
      lcpMs: 4000,
      tbtMs: 900,
      firstFrameMs: 6000,
      contentReadyMs: 8000,
      totalBytes: 4000000,
      mainJsBytes: 1050000,
      bfcachePassed: false,
    },
    {
      route: '/',
      preset: 'mobile',
      perfScore: 60,
      a11yScore: 100,
      bpScore: 100,
      seoScore: 100,
      fcpMs: 2200,
      lcpMs: 4400,
      tbtMs: 1100,
      firstFrameMs: 6400,
      contentReadyMs: 9000,
      totalBytes: 4200000,
      mainJsBytes: 1050000,
      bfcachePassed: false,
    },
    {
      route: '/',
      preset: 'mobile',
      perfScore: 56,
      a11yScore: 100,
      bpScore: 100,
      seoScore: 100,
      fcpMs: 2000,
      lcpMs: 4200,
      tbtMs: 1000,
      firstFrameMs: 6200,
      contentReadyMs: 8500,
      totalBytes: 4100000,
      mainJsBytes: 1050000,
      bfcachePassed: true,
    },
  ];

  const rows = summarizeRuns(runs);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].perfScore, 56);
  assert.equal(rows[0].fcpMs, 2000);
  assert.equal(rows[0].lcpMs, 4200);
  assert.equal(rows[0].tbtMs, 1000);
  assert.equal(rows[0].contentReadyMs, 8500);
  assert.equal(rows[0].totalBytes, 4100000);
  assert.equal(rows[0].mainJsBytes, 1050000);
  assert.equal(rows[0].bfcache, 'fail');

  const md = formatMarkdownTable(rows);
  assert.match(md, /\| Route \| Preset \|/);
  assert.match(md, /\| \/ \| mobile \| 56 \|/);
});

test('extractRunMetrics and summarizeRuns handle empty LHR, unhashed main.dart.js, and runtimeError runs', () => {
  const empty = extractRunMetrics({});
  assert.equal(empty.perfScore, null);
  assert.equal(empty.bfcachePassed, null);
  assert.equal(empty.mainJsBytes, null);

  const unhashed = extractRunMetrics({
    audits: {
      'bf-cache': { score: 1 },
      'network-requests': {
        details: { items: [{ url: 'https://example.com/main.dart.js?v=1', transferSize: 512000 }] },
      },
    },
  });
  assert.equal(unhashed.bfcachePassed, true);
  assert.equal(unhashed.mainJsBytes, 512000);

  const partial = summarizeRuns([
    { route: '/', preset: 'desktop', perfScore: null, runtimeError: 'NO_NAVSTART', bfcachePassed: null },
    { route: '/', preset: 'desktop', perfScore: 80, runtimeError: null, bfcachePassed: true },
  ]);
  assert.equal(partial[0].samples, 1);
  assert.equal(partial[0].perfScore, 80);
  assert.equal(partial[0].bfcache, 'pass');

  const allFailed = summarizeRuns([
    { route: '/about', preset: 'mobile', perfScore: null, runtimeError: 'NO_NAVSTART', bfcachePassed: null },
  ]);
  assert.equal(allFailed[0].samples, 0);
  assert.equal(allFailed[0].perfScore, null);
  assert.equal(allFailed[0].bfcache, 'n/a');
  assert.equal(allFailed[0].lcpElement, null);
  assert.equal(allFailed[0].duplicateTransferCount, null);
  assert.equal(allFailed[0].duplicateWastedBytes, null);
  assert.equal(allFailed[0].scriptEvalMs, null);
  assert.equal(allFailed[0].consoleErrors, null);

  assert.equal(empty.lcpElement, null);
  assert.deepEqual(empty.duplicateTransfers, { count: 0, wastedBytes: 0, urls: [] });
  assert.equal(empty.scriptEvalMs, null);
  assert.equal(empty.consoleErrors, null);

  const emptyTable = formatMarkdownTable(allFailed);
  assert.match(emptyTable, /\| LCP Element \| Dupes \| Script Eval \| Console Err \|/);
  assert.match(emptyTable, /\| n\/a \| n\/a \| n\/a \| n\/a \| n\/a \|$/);
});

const LCP_ELEMENT_CASES = [
  {
    name: 'LH13 node selector with src attribute in snippet',
    audits: {
      'lcp-breakdown-insight': {
        details: {
          items: [
            { type: 'table', items: [] },
            {
              type: 'node',
              selector: 'img.hero-banner',
              nodeLabel: 'Hero',
              snippet: '<img class="hero-banner" src="https://example.com/hero.webp">',
            },
          ],
        },
      },
    },
    expected: 'img.hero-banner (https://example.com/hero.webp)',
  },
  {
    name: 'LH13 nodeLabel fallback with CSS url() and HTML-encoded quotes',
    audits: {
      'lcp-breakdown-insight': {
        details: {
          items: [
            {
              type: 'node',
              selector: '  ',
              nodeLabel: 'Welcome\n  Banner',
              snippet: '<div style="background-image: url(&quot;https://example.com/bg.jpg?v=2&quot;)">',
            },
          ],
        },
      },
    },
    expected: 'Welcome Banner (https://example.com/bg.jpg?v=2)',
  },
  {
    name: 'does not duplicate URL already in selector and ignores data-src',
    audits: {
      'lcp-breakdown-insight': {
        details: {
          items: [
            {
              type: 'node',
              selector: 'img[src="https://example.com/a.png"]',
              snippet: '<img data-src="https://example.com/lazy.png" src="https://example.com/a.png">',
            },
          ],
        },
      },
    },
    expected: 'img[src="https://example.com/a.png"]',
  },
  {
    name: 'legacy largest-contentful-paint-element fallback when insight lacks node',
    audits: {
      'lcp-breakdown-insight': { details: { items: [{ type: 'table', items: [] }] } },
      'largest-contentful-paint-element': {
        details: {
          items: [
            {
              node: {
                selector: 'main > flt-semantics',
                nodeLabel: 'Church Mass Schedule',
                snippet: '<flt-semantics data-src="/ignored.png">',
              },
            },
          ],
        },
      },
    },
    expected: 'main > flt-semantics',
  },
  {
    name: 'legacy LH12 largest-contentful-paint-element nested table fallback when insight is absent',
    audits: {
      'largest-contentful-paint-element': {
        details: {
          items: [
            {
              type: 'table',
              items: [
                {
                  node: {
                    selector: 'div#splash > h1',
                    nodeLabel: 'Church Portal Title',
                    snippet: '<h1>كنيسة القديسين</h1>',
                  },
                },
              ],
            },
          ],
        },
      },
    },
    expected: 'div#splash > h1',
  },
  {
    name: 'truncates very long media URLs cleanly',
    audits: {
      'lcp-breakdown-insight': {
        details: {
          items: [
            {
              type: 'node',
              selector: 'img.inline',
              snippet: `<img src="data:image/png;base64,${'A'.repeat(200)}">`,
            },
          ],
        },
      },
    },
    expected: `img.inline (data:image/png;base64,${'A'.repeat(95)}...)`,
  },
  {
    name: 'returns null when node has neither selector nor nodeLabel',
    audits: {
      'lcp-breakdown-insight': {
        details: { items: [{ type: 'node', snippet: '<img src="/hero.png">' }] },
      },
    },
    expected: null,
  },
];

test('extractRunMetrics extracts lcpElement from LH13 insight and legacy fallback', () => {
  for (const tc of LCP_ELEMENT_CASES) {
    assert.equal(extractRunMetrics({ audits: tc.audits }).lcpElement, tc.expected, tc.name);
  }
});

test('extractRunMetrics ignores 0-byte cache repeats and counts duplicate wire transfers', () => {
  const noDupes = extractRunMetrics({
    audits: {
      'network-requests': {
        details: {
          items: [
            { url: 'https://example.com/app.js', transferSize: 50000 },
            { url: 'https://example.com/app.js', transferSize: 0 },
            { url: 'https://example.com/font.woff2', transferSize: Number.NaN },
          ],
        },
      },
    },
  });
  assert.deepEqual(noDupes.duplicateTransfers, { count: 0, wastedBytes: 0, urls: [] });

  const withDupes = extractRunMetrics({
    audits: {
      'network-requests': {
        details: {
          items: [
            { url: 'https://example.com/a.json', transferSize: 4000 },
            { url: 'https://example.com/a.json', transferSize: 0 },
            { url: 'https://example.com/a.json', transferSize: 4200 },
            { url: 'https://example.com/a.json', transferSize: 3800 },
            { url: 'https://example.com/b.png', transferSize: 12000 },
            { url: 'https://example.com/b.png', transferSize: 12000 },
            { url: 'https://example.com/once.css', transferSize: 1500 },
          ],
        },
      },
    },
  });
  assert.deepEqual(withDupes.duplicateTransfers, {
    count: 3,
    wastedBytes: 20000,
    urls: [
      { url: 'https://example.com/a.json', count: 3, wastedBytes: 8000 },
      { url: 'https://example.com/b.png', count: 2, wastedBytes: 12000 },
    ],
  });
});

const SCRIPT_AND_CONSOLE_CASES = [
  {
    name: 'scriptEvaluation group and zero console errors',
    audits: {
      'mainthread-work-breakdown': {
        details: {
          items: [
            { group: 'styleLayout', groupLabel: 'Style & Layout', duration: 95 },
            { group: 'scriptEvaluation', groupLabel: 'Script Evaluation', duration: 642.4 },
          ],
        },
      },
      'errors-in-console': { details: { items: [] } },
    },
    scriptEvalMs: 642.4,
    consoleErrors: 0,
  },
  {
    name: 'Script Evaluation groupLabel fallback, 0 duration, and non-zero console errors',
    audits: {
      'mainthread-work-breakdown': {
        details: { items: [{ groupLabel: 'Script Evaluation', duration: 0 }] },
      },
      'errors-in-console': {
        details: { items: [{ description: 'Uncaught A' }, { description: 'Uncaught B' }] },
      },
    },
    scriptEvalMs: 0,
    consoleErrors: 2,
  },
  {
    name: 'non-finite scriptEvalMs and missing console items return null',
    audits: {
      'mainthread-work-breakdown': {
        details: { items: [{ group: 'scriptEvaluation', duration: Number.POSITIVE_INFINITY }] },
      },
      'errors-in-console': {},
    },
    scriptEvalMs: null,
    consoleErrors: null,
  },
];

test('extractRunMetrics extracts scriptEvalMs and consoleErrors across boundary states', () => {
  for (const tc of SCRIPT_AND_CONSOLE_CASES) {
    const metrics = extractRunMetrics({ audits: tc.audits });
    assert.equal(metrics.scriptEvalMs, tc.scriptEvalMs, `${tc.name} (scriptEvalMs)`);
    assert.equal(metrics.consoleErrors, tc.consoleErrors, `${tc.name} (consoleErrors)`);
  }
});

test('summarizeRuns aggregates lcpElement, duplicateTransfers, scriptEvalMs, and max consoleErrors', () => {
  const longLcp = 'div.shell > main.hero-container > img.church-hero-photo (https://example.com/hero.webp)';
  const rows = summarizeRuns([
    {
      route: '/', preset: 'mobile', perfScore: null, runtimeError: 'NO_NAVSTART',
      lcpElement: 'body.error-shell', duplicateTransfers: { count: 9, wastedBytes: 99999, urls: [] },
      scriptEvalMs: 9999, consoleErrors: 9,
    },
    {
      route: '/', preset: 'mobile', perfScore: 60, lcpElement: longLcp,
      duplicateTransfers: { count: 1, wastedBytes: 10240, urls: [] }, scriptEvalMs: 500, consoleErrors: 0,
    },
    {
      route: '/', preset: 'mobile', perfScore: 64, lcpElement: 'p.subtitle',
      duplicateTransfers: { count: 3, wastedBytes: 30720, urls: [] }, scriptEvalMs: 700, consoleErrors: 2,
    },
    {
      route: '/', preset: 'mobile', perfScore: 62, lcpElement: longLcp,
      duplicateTransfers: { count: 2, wastedBytes: 24576, urls: [] }, scriptEvalMs: 600, consoleErrors: 0,
    },
  ]);

  assert.equal(rows[0].lcpElement, longLcp);
  assert.equal(rows[0].duplicateTransferCount, 2);
  assert.equal(rows[0].duplicateWastedBytes, 24576);
  assert.equal(rows[0].scriptEvalMs, 600);
  assert.equal(rows[0].consoleErrors, 2);
});

test('formatMarkdownTable includes new columns and truncates lcpElement cleanly at 48 chars', () => {
  const longLcp = 'div.shell > main.hero-container > img.church-hero-photo (https://example.com/hero.webp)';
  const exact48 = 'div.shell > main > section > h1.page-title-label';
  assert.equal(exact48.length, 48);

  const md = formatMarkdownTable([
    {
      route: '/', preset: 'mobile', perfScore: 62, a11yScore: 100, bpScore: 96, seoScore: 100,
      fcpMs: 1800, lcpMs: 4000, tbtMs: 900, firstFrameMs: 6000, contentReadyMs: 8000,
      totalBytes: 4000000, mainJsBytes: 1050000, bfcache: 'fail',
      lcpElement: longLcp, duplicateTransferCount: 2, duplicateWastedBytes: 24576,
      scriptEvalMs: 600, consoleErrors: 2,
    },
    {
      route: '/about', preset: 'desktop', perfScore: 95, a11yScore: 100, bpScore: 100, seoScore: 100,
      fcpMs: 900, lcpMs: 1500, tbtMs: 100, firstFrameMs: 1200, contentReadyMs: 1800,
      totalBytes: 2000000, mainJsBytes: 1050000, bfcache: 'pass',
      lcpElement: exact48, duplicateTransferCount: 0, duplicateWastedBytes: 0,
      scriptEvalMs: 120, consoleErrors: 0,
    },
  ]);

  const lines = md.split('\n');
  assert.equal(lines.length, 4);
  assert.ok(lines[0].endsWith('| LCP Element | Dupes | Script Eval | Console Err |'));
  assert.ok(lines[2].endsWith(`| ${longLcp.slice(0, 47)}… | 2 (24 KB) | 600ms | 2 |`));
  assert.ok(lines[3].endsWith(`| ${exact48} | 0 | 120ms | 0 |`));
});

test('formatIterationNotes reports duplicates or console errors concisely', () => {
  assert.equal(formatIterationNotes({ duplicateTransfers: { count: 0, wastedBytes: 0 }, consoleErrors: 0 }), '');
  assert.equal(formatIterationNotes({ duplicateTransfers: null, consoleErrors: null }), '');
  assert.equal(
    formatIterationNotes({ duplicateTransfers: { count: 2, wastedBytes: 24576 }, consoleErrors: 0 }),
    ' [dupes=2 (24 KB)]'
  );
  assert.equal(
    formatIterationNotes({ duplicateTransfers: { count: 1, wastedBytes: 2048 }, consoleErrors: 3 }),
    ' [dupes=1 (2 KB), consoleErr=3]'
  );
});
