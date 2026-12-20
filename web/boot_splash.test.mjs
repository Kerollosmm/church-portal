import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const BOOT_SPLASH_PATH = path.resolve(__dirname, 'boot_splash.js');

function runBootSplash({ search = '', savedLang = null, htmlLang = 'ar' } = {}) {
  const splashAttrs = new Map([
    ['dir', 'rtl'],
    ['lang', 'ar'],
  ]);
  const titleEl = {
    textContent: 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود',
  };
  const textEl = {
    textContent: 'جارٍ التحميل…',
    className: 'sr-only',
    innerHTML: '',
    querySelectorAll: () => [],
  };
  const splashEl = {
    classList: { contains: () => false, add() {} },
    setAttribute(k, v) {
      splashAttrs.set(k, String(v));
    },
    getAttribute(k) {
      return splashAttrs.get(k) ?? null;
    },
    querySelector(sel) {
      if (sel === 'h1') return titleEl;
      return null;
    },
    remove() {},
  };

  const elements = {
    splash: splashEl,
    'splash-title': titleEl,
    'splash-text': textEl,
  };

  const sandbox = {
    URLSearchParams,
    Intl: {},
    setTimeout: () => 0,
    location: { search, reload() {} },
    localStorage: {
      getItem(k) {
        return k === 'church_portal_lang' ? savedLang : null;
      },
    },
    document: {
      documentElement: { lang: htmlLang },
      getElementById(id) {
        return elements[id] ?? null;
      },
    },
    window: {
      addEventListener() {},
    },
  };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(fs.readFileSync(BOOT_SPLASH_PATH, 'utf8'), sandbox, {
    filename: BOOT_SPLASH_PATH,
  });

  return {
    dir: splashEl.getAttribute('dir'),
    lang: splashEl.getAttribute('lang'),
    heading: titleEl.textContent,
    loadingText: textEl.textContent,
    ignoredScripts: sandbox.window.flutterfire_ignore_scripts,
  };
}

describe('web/boot_splash.js locale handling (P17-4)', () => {
  test('switches #splash to English LTR when ?lang=en is present', () => {
    const res = runBootSplash({ search: '?lang=en' });
    assert.equal(res.dir, 'ltr');
    assert.equal(res.lang, 'en');
    assert.equal(res.heading, 'St. Maximus & Domadius and St. Moses the Black Church');
    assert.equal(res.loadingText, 'Loading…');
  });

  test('switches #splash to English LTR when saved preference is en', () => {
    const res = runBootSplash({ savedLang: 'en' });
    assert.equal(res.dir, 'ltr');
    assert.equal(res.lang, 'en');
    assert.equal(res.heading, 'St. Maximus & Domadius and St. Moses the Black Church');
    assert.equal(res.loadingText, 'Loading…');
  });

  test('keeps Arabic RTL when ?lang=ar overrides saved English preference', () => {
    const res = runBootSplash({ search: '?lang=ar', savedLang: 'en' });
    assert.equal(res.dir, 'rtl');
    assert.equal(res.lang, 'ar');
    assert.equal(res.heading, 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود');
    assert.equal(res.loadingText, 'جارٍ التحميل…');
  });

  test('defaults to Arabic RTL when no preference is set', () => {
    const res = runBootSplash();
    assert.equal(res.dir, 'rtl');
    assert.equal(res.lang, 'ar');
    assert.equal(res.loadingText, 'جارٍ التحميل…');
  });

  test('ignores messaging, auth, and app-check/app_check Firebase scripts at boot', () => {
    const res = runBootSplash();
    assert.ok(Array.isArray(res.ignoredScripts), 'flutterfire_ignore_scripts must be an array');
    for (const service of ['messaging', 'auth', 'app_check', 'app-check']) {
      assert.ok(res.ignoredScripts.includes(service), `missing ${service} in flutterfire_ignore_scripts`);
    }
  });
});
