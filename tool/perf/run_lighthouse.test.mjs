import assert from 'node:assert/strict';
import test from 'node:test';

import {
  extractRunMetrics,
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
});
