import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const BOOT_SPLASH_JS_PATH = path.resolve(__dirname, 'boot_splash.js');
const DAILY_VERSES_PATH = path.resolve(__dirname, '..', 'assets', 'verses', 'daily_verses.json');

function readBootSplashJs() {
  return fs.readFileSync(BOOT_SPLASH_JS_PATH, 'utf8');
}

function loadShimSandbox({ hasV8BreakIterator = true, hasSegmenter = false } = {}) {
  const fakeIntl = {};
  if (hasV8BreakIterator) {
    fakeIntl.v8BreakIterator = function originalV8() {};
  }
  if (hasSegmenter) {
    fakeIntl.Segmenter = Intl.Segmenter;
  }
  const original = fakeIntl.v8BreakIterator;
  const context = {
    Intl: fakeIntl,
    window: { addEventListener() {} },
    document: { getElementById() { return null; } },
    setTimeout() {},
    location: { reload() {} },
  };
  vm.runInNewContext(readBootSplashJs(), context);
  return { Intl: context.Intl, original };
}

function collectBreaks(BreakIter, text) {
  const it = new BreakIter();
  it.adoptText(text);
  const out = [it.first()];
  let pos;
  while ((pos = it.next()) !== -1) out.push(pos);
  return out;
}

// Reference implementation matching the original Intl.Segmenter shim.
const REF_GRAPHEMES = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
const REF_NL = /[\n\v\f\r\u0085\u2028\u2029]/;
const REF_SP = /[ \t\u1680\u2000-\u2006\u2008-\u200A\u205F\u3000]/;
const REF_NBB = /(?:\u200D|[\s)\]}!?,.:;/\u060C\u061B\u061F\u06D4\u3001\u3002\uFF0C\uFF0E\u00BB\u203A\u2019\u201D%\u066A\u00A0\u202F\u2060\uFEFF])/;
const REF_BA = /[\u2010\u2012\u2013\u2014\u200B/|\u00AD]/;
const REF_CJK = /[\u2E80-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF\u3040-\u30FF]/;
const REF_LETTER = /[\p{L}\p{N}]/u;
const REF_UNICODE_LETTER = /[\p{L}]/u;
const REF_DIGIT = /\d/;
const REF_OPEN = /[([{]/;
const REF_CLOSE = /[)\]}]/;

function refIsNumericSlash(p, n, prev2) {
  if (p !== '/' || !prev2) return false;
  return REF_DIGIT.test(n) && REF_DIGIT.test(prev2);
}

function refIsBreakAfterChar(p, n) {
  if (!REF_BA.test(p)) return false;
  return p === '/' || REF_LETTER.test(n);
}

function refIsWordHyphen(p, n, prev2) {
  if (p !== '-' || !prev2) return false;
  if (!REF_UNICODE_LETTER.test(n)) return false;
  return !/\s/.test(prev2);
}

function refIsPunctuationBreak(p, n) {
  if (p === '\u2026' || p === '}') return true;
  if (REF_CLOSE.test(p) && REF_OPEN.test(n)) return true;
  return (p === '?' || p === '!') && REF_LETTER.test(n);
}

function refIsBreakAfterToken(p, n, prev2) {
  if (refIsBreakAfterChar(p, n)) return true;
  if (refIsPunctuationBreak(p, n)) return true;
  return refIsWordHyphen(p, n, prev2);
}

function refCanSoftBreak(p, n, prev2) {
  if (REF_SP.test(p)) return true;
  if (refIsNumericSlash(p, n, prev2)) return false;
  if (refIsBreakAfterToken(p, n, prev2)) return true;
  if (REF_OPEN.test(p)) return false;
  return REF_CJK.test(p) || REF_CJK.test(n);
}

function refShouldBreak(p, n, prev2) {
  if (p === '\r' && n === '\n') return false;
  if (REF_NL.test(p)) return true;
  if (REF_NL.test(n) || REF_NBB.test(n)) return false;
  return refCanSoftBreak(p, n, prev2);
}

function refBreaks(text) {
  const str = String(text);
  const starts = Array.from(REF_GRAPHEMES.segment(str));
  const b = [0];
  for (let k = 1; k < starts.length; k++) {
    const prev = starts[k - 1].segment;
    const next = starts[k].segment;
    const prev2 = k > 1 ? starts[k - 2].segment : '';
    if (refShouldBreak(prev.charAt(prev.length - 1), next.charAt(0), prev2)) {
      b.push(starts[k].index);
    }
  }
  if (str.length > 0) b.push(str.length);
  return b;
}

function loadVerseCorpus() {
  const data = JSON.parse(fs.readFileSync(DAILY_VERSES_PATH, 'utf8'));
  const strings = [];
  for (const v of data.verses) {
    strings.push(v.textAr, v.textEn, v.refAr, v.refEn);
  }
  return { verses: data.verses, strings };
}

const EDGE_CASES = [
  '',
  'a',
  ' ',
  '\n',
  '\r\n',
  'a\r\nb',
  'a\n\nb',
  'a\rb',
  'a\vb\fc\u0085d\u2028e\u2029f',
  '\n ',
  'أَلْقِ عَلَى ٱلرَّبِّ هَمَّكَ فَهُوَ يَعُولُكَ.',
  'e\u0301clair cafe\u0301',
  'a\u0301\u0323 b',
  'ب\u064E\u0651 ت\u064F',
  '12/05/2026',
  'path/to/file',
  '1/a a/2 /2',
  'well-known',
  '-leading',
  'trailing-',
  'a - b',
  'a-1',
  'مكسيموس-ودوماديوس',
  'a\u2010b a\u2012b a\u2013b a\u2014b a\u200Bb a\u00ADb a|b',
  'a\u00A0b a\u202Fb a\u2060b a\uFEFFb a\u200Db a\u2007b',
  '(a)(b) [x]{y} (漢) {a}b',
  'hello\u2026world why?now stop!go',
  'a، b؛ c؟ d٪ e۔ f» g› h’ i”',
  '中文テスト한글',
  'Hello世界Test',
  '中文(括弧)中文',
  'Hello 👋🏽 world',
  'Family 👨‍👩‍👧‍👦 here',
  'Flag 🇪🇬 Egypt',
  'café-au-lait α-β Ⲁ-ⲃ a?é a!Ω',
];

describe('web/boot_splash.js Intl.v8BreakIterator code-unit scanner shim', () => {
  test('installs only when Intl.v8BreakIterator exists and does not use Intl.Segmenter or _hard', () => {
    const src = readBootSplashJs();
    assert.ok(!src.includes('Intl.Segmenter'), 'shim must not reference Intl.Segmenter');
    assert.ok(!src.includes('_hard'), 'shim must not retain dead _hard state');

    const chrome = loadShimSandbox({ hasV8BreakIterator: true, hasSegmenter: false });
    assert.notEqual(chrome.Intl.v8BreakIterator, chrome.original);

    const firefox = loadShimSandbox({ hasV8BreakIterator: false, hasSegmenter: true });
    assert.equal('v8BreakIterator' in firefox.Intl, false);
  });

  test('preserves first/next/current/breakType semantics and non-string coercion', () => {
    const { Intl: shimmed } = loadShimSandbox();
    const it = new shimmed.v8BreakIterator();

    assert.equal(it.breakType(), 'none');
    assert.equal(it.first(), 0);
    assert.equal(it.current(), 0);
    assert.equal(it.next(), -1);

    it.adoptText('ab cd');
    assert.equal(it.first(), 0);
    assert.equal(it.next(), 3);
    assert.equal(it.current(), 3);
    assert.equal(it.next(), 5);

    assert.equal(it.next(), -1);
    assert.equal(it.current(), -1);
    assert.equal(it.breakType(), 'none');
    assert.equal('_hard' in it, false);

    assert.deepEqual(collectBreaks(shimmed.v8BreakIterator, 12345), [0, 5]);
    assert.deepEqual(collectBreaks(shimmed.v8BreakIterator, null), [0, 4]);
    assert.deepEqual(collectBreaks(shimmed.v8BreakIterator, undefined), [0, 9]);
  });

  test('matches reference Intl.Segmenter break offsets across all edge cases', () => {
    const { Intl: shimmed } = loadShimSandbox();
    for (const sample of EDGE_CASES) {
      assert.deepEqual(
        collectBreaks(shimmed.v8BreakIterator, sample),
        refBreaks(sample),
        `Mismatch on edge case: ${JSON.stringify(sample)}`,
      );
    }
  });

  test('matches reference Intl.Segmenter break offsets across entire daily_verses.json corpus', () => {
    const { Intl: shimmed } = loadShimSandbox();
    const { strings } = loadVerseCorpus();
    let mismatches = 0;
    for (const text of strings) {
      const actual = collectBreaks(shimmed.v8BreakIterator, text);
      const expected = refBreaks(text);
      if (actual.length !== expected.length || actual.some((v, idx) => v !== expected[idx])) {
        mismatches += 1;
      }
    }
    assert.ok(strings.length >= 1400, 'expected full 366-verse bilingual corpus');
    assert.equal(mismatches, 0, 'scanner must have zero break-offset mismatches');
  });

  test('scans Arabic verse corpus faster than the Intl.Segmenter baseline (median timing)', () => {
    const { Intl: shimmed } = loadShimSandbox();
    const { verses } = loadVerseCorpus();
    const paragraphs = [];
    for (let i = 0; i < 600; i++) {
      const v = verses[i % verses.length];
      paragraphs.push(`${v.textAr} ${v.textEn}`);
    }

    const it = new shimmed.v8BreakIterator();
    const scanOnce = () => {
      const t0 = performance.now();
      for (const p of paragraphs) it.adoptText(p);
      return performance.now() - t0;
    };
    const refOnce = () => {
      const t0 = performance.now();
      for (const p of paragraphs) refBreaks(p);
      return performance.now() - t0;
    };

    for (let w = 0; w < 3; w++) {
      scanOnce();
      refOnce();
    }

    const scannerSamples = [];
    const refSamples = [];
    for (let r = 0; r < 7; r++) {
      scannerSamples.push(scanOnce());
      refSamples.push(refOnce());
    }
    scannerSamples.sort((a, b) => a - b);
    refSamples.sort((a, b) => a - b);
    const scannerMs = scannerSamples[3];
    const refMs = refSamples[3];

    assert.ok(
      scannerMs <= refMs,
      `Code-unit scanner median (${scannerMs.toFixed(2)} ms) must not be slower than Intl.Segmenter median (${refMs.toFixed(2)} ms)`,
    );
    if (refMs >= 8) {
      assert.ok(
        scannerMs < refMs / 2,
        `Expected scanner (${scannerMs.toFixed(2)} ms) to be >2x faster than Intl.Segmenter (${refMs.toFixed(2)} ms) when baseline is measurable`,
      );
    }
  });
});
