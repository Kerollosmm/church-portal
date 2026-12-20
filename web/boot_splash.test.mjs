import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const BOOT_SPLASH_PATH = path.resolve(__dirname, 'boot_splash.js');

function runBootSplash({
  search = '',
  savedLang = null,
  htmlLang = 'ar',
  initialAppContentReady = false,
} = {}) {
  const splashAttrs = new Map([
    ['dir', 'rtl'],
    ['lang', 'ar'],
  ]);
  const classes = new Set();
  const windowListeners = new Map();
  const scheduledTimers = [];
  let nextTimerId = 1;
  let removed = false;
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
    classList: {
      contains: (c) => classes.has(c),
      add: (c) => classes.add(c),
    },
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
    remove() {
      removed = true;
    },
  };

  const elements = {
    splash: splashEl,
    'splash-title': titleEl,
    'splash-text': textEl,
  };

  const sandbox = {
    URLSearchParams,
    Intl: {},
    setTimeout(fn, ms) {
      const id = nextTimerId++;
      scheduledTimers.push({ id, fn, ms, cleared: false });
      return id;
    },
    clearTimeout(id) {
      const t = scheduledTimers.find((entry) => entry.id === id);
      if (t) t.cleared = true;
    },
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
      __appContentReady: initialAppContentReady,
      addEventListener(type, fn) {
        if (!windowListeners.has(type)) windowListeners.set(type, []);
        windowListeners.get(type).push(fn);
      },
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
    classes,
    scheduledTimers,
    get removed() {
      return removed;
    },
    fireWindowEvent(type) {
      for (const fn of windowListeners.get(type) ?? []) fn();
    },
    runTimers(msFilter) {
      for (const t of [...scheduledTimers]) {
        if (!t.cleared && (msFilter === undefined || t.ms === msFilter)) {
          t.cleared = true;
          t.fn();
        }
      }
    },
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

  test('ignores messaging, auth, and app_check FlutterFire bootstrap scripts', () => {
    const res = runBootSplash();
    assert.deepEqual(Array.from(res.ignoredScripts), ['messaging', 'auth', 'app_check']);
  });

  test('hides FlutterFire App Check storage keys while firebase_app_check is deferred and restores reads once loaded', () => {
    function FakeStorage(initial = {}) {
      this._data = new Map(Object.entries(initial));
    }
    FakeStorage.prototype.getItem = function (k) {
      return this._data.has(k) ? this._data.get(k) : null;
    };
    FakeStorage.prototype.setItem = function (k, v) {
      this._data.set(k, String(v));
    };

    const local = new FakeStorage({ church_portal_lang: 'en' });
    const session = new FakeStorage({ other_key: 'ok' });
    const sandbox = {
      URLSearchParams,
      Intl: {},
      Storage: FakeStorage,
      setTimeout: () => 0,
      location: { search: '', reload() {} },
      localStorage: local,
      sessionStorage: session,
      document: {
        documentElement: { lang: 'ar' },
        getElementById: () => null,
      },
      window: {
        addEventListener() {},
      },
    };
    sandbox.globalThis = sandbox;
    vm.runInNewContext(fs.readFileSync(BOOT_SPLASH_PATH, 'utf8'), sandbox, {
      filename: BOOT_SPLASH_PATH,
    });

    // Simulate a concurrent /ask tab writing provider keys after boot cleanup.
    local.setItem('FlutterFire-[DEFAULT]-recaptchaType', 'enterprise');
    local.setItem('FlutterFire-[DEFAULT]-recaptchaSiteKey', 'site-key-123');
    session.setItem('FlutterFire-[DEFAULT]-recaptchaType', 'enterprise');

    assert.equal(local.getItem('FlutterFire-[DEFAULT]-recaptchaType'), null);
    assert.equal(local.getItem('FlutterFire-[DEFAULT]-recaptchaSiteKey'), null);
    assert.equal(session.getItem('FlutterFire-[DEFAULT]-recaptchaType'), null);
    assert.equal(local.getItem('church_portal_lang'), 'en');
    assert.equal(session.getItem('other_key'), 'ok');

    // Once /ask loads the App Check SDK into window.firebase_app_check, reads pass through.
    sandbox.window.firebase_app_check = { initializeAppCheck() {} };
    assert.equal(local.getItem('FlutterFire-[DEFAULT]-recaptchaType'), 'enterprise');
    assert.equal(local.getItem('FlutterFire-[DEFAULT]-recaptchaSiteKey'), 'site-key-123');
  });

  test('app-content-ready before flutter-first-frame keeps #splash visible until first frame fires', () => {
    const res = runBootSplash();
    res.fireWindowEvent('app-content-ready');
    assert.equal(res.classes.has('gone'), false);
    assert.equal(res.removed, false);

    res.fireWindowEvent('flutter-first-frame');
    assert.equal(res.classes.has('passthrough'), true);
    assert.equal(res.classes.has('gone'), true);
    res.runTimers(220);
    assert.equal(res.removed, true);
  });

  test('flutter-first-frame followed by app-content-ready clears the 9s cap and hides #splash', () => {
    const res = runBootSplash();
    res.fireWindowEvent('flutter-first-frame');
    assert.equal(res.classes.has('passthrough'), true);
    assert.equal(res.classes.has('gone'), false);
    const capTimer = res.scheduledTimers.find((t) => t.ms === 9000);
    assert.ok(capTimer && !capTimer.cleared);

    res.fireWindowEvent('app-content-ready');
    assert.equal(capTimer.cleared, true);
    assert.equal(res.classes.has('gone'), true);
    res.runTimers(220);
    assert.equal(res.removed, true);
  });

  test('web/index.html uses a 0.2s splash fade without hardcoded maroon bar or skeleton cards', () => {
    const html = fs.readFileSync(path.resolve(__dirname, 'index.html'), 'utf8');
    assert.match(html, /#splash\s*\{[^}]*transition:\s*opacity\s+0\.2s\s+/s);
    assert.doesNotMatch(html, /shell-bar/);
    assert.doesNotMatch(html, /shell-cards/);
  });
});
