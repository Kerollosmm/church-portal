import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const INDEX_HTML_PATH = path.resolve(__dirname, 'index.html');
const PWA_UPDATE_JS_PATH = path.resolve(__dirname, 'pwa_update.js');

function readIndexHtml() {
  return fs.readFileSync(INDEX_HTML_PATH, 'utf8');
}

function readPwaUpdateJs() {
  return fs.readFileSync(PWA_UPDATE_JS_PATH, 'utf8');
}

function createFakeElement(tagName) {
  const attrs = new Map();
  const listeners = new Map();
  const el = {
    tagName: tagName.toUpperCase(),
    id: '',
    className: '',
    type: '',
    textContent: '',
    disabled: false,
    children: [],
    parentNode: null,
    setAttribute(name, value) {
      attrs.set(name, String(value));
      if (name === 'id') el.id = String(value);
      if (name === 'class') el.className = String(value);
    },
    getAttribute(name) {
      return attrs.has(name) ? attrs.get(name) : null;
    },
    hasAttribute(name) {
      return attrs.has(name);
    },
    removeAttribute(name) {
      attrs.delete(name);
    },
    appendChild(child) {
      child.parentNode = el;
      el.children.push(child);
      return child;
    },
    removeChild(child) {
      const idx = el.children.indexOf(child);
      if (idx !== -1) el.children.splice(idx, 1);
      child.parentNode = null;
      return child;
    },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    click() {
      for (const fn of listeners.get('click') ?? []) fn({ preventDefault() {} });
    },
    querySelectorByClass(cls) {
      if (el.className === cls) return el;
      for (const child of el.children) {
        const found = child.querySelectorByClass(cls);
        if (found) return found;
      }
      return null;
    },
  };
  return el;
}

function createMemoryStorage(initial = {}) {
  const store = new Map(Object.entries(initial));
  return {
    getItem(k) {
      return store.has(k) ? store.get(k) : null;
    },
    setItem(k, v) {
      store.set(k, String(v));
    },
    removeItem(k) {
      store.delete(k);
    },
    _store: store,
  };
}

function flushMicrotasks() {
  return new Promise((resolve) => setImmediate(resolve));
}

function createSandbox(options = {}) {
  let currentTime = options.initialTime ?? 1_000_000;
  let visibilityState = options.visibilityState ?? 'visible';
  const windowListeners = new Map();
  const docListeners = new Map();
  const swListeners = new Map();
  const regListeners = new Map();
  const fetchCalls = [];
  let reloadCalls = 0;
  const scheduledTimeouts = [];
  const scheduledIntervals = [];
  let nextTimerId = 1;

  const body = createFakeElement('body');
  const htmlEl = createFakeElement('html');
  htmlEl.lang = options.htmlLang ?? 'ar';
  if (options.htmlLang !== undefined) {
    htmlEl.setAttribute('lang', options.htmlLang);
  } else {
    htmlEl.setAttribute('lang', 'ar');
  }

  const document = {
    body,
    documentElement: htmlEl,
    get visibilityState() {
      return visibilityState;
    },
    createElement(tag) {
      return createFakeElement(tag);
    },
    createElementNS(_ns, tag) {
      return createFakeElement(tag);
    },
    getElementById(id) {
      return body.children.find((el) => el.id === id) ?? null;
    },
    addEventListener(type, fn) {
      if (!docListeners.has(type)) docListeners.set(type, []);
      docListeners.get(type).push(fn);
    },
  };

  const window = {
    __appContentReady: options.appContentReady ?? false,
    ...(options.appCommit !== undefined ? { __appCommit: options.appCommit } : {}),
    addEventListener(type, fn) {
      if (!windowListeners.has(type)) windowListeners.set(type, []);
      windowListeners.get(type).push(fn);
    },
  };

  let swUpdateCalls = 0;
  let getRegistrationCalls = 0;
  let currentRegistration = options.registration === null
    ? null
    : {
        scope: options.swScope ?? 'https://maximos-domadios-church.web.app/',
        waiting: options.initialWaiting ?? null,
        installing: null,
        update() {
          swUpdateCalls += 1;
          return Promise.resolve();
        },
        addEventListener(type, fn) {
          if (!regListeners.has(type)) regListeners.set(type, []);
          regListeners.get(type).push(fn);
        },
        ...(options.registration ?? {}),
      };

  const serviceWorker = options.noServiceWorker
    ? undefined
    : {
        controller: options.hasController === false ? null : { state: 'activated' },
        getRegistration() {
          getRegistrationCalls += 1;
          return Promise.resolve(currentRegistration);
        },
        addEventListener(type, fn) {
          if (!swListeners.has(type)) swListeners.set(type, []);
          swListeners.get(type).push(fn);
        },
      };

  const fetchImpl = options.fetch ?? (async (url, init) => {
    fetchCalls.push({ url, init });
    return {
      ok: true,
      async json() {
        return { version: '1.0.5', build_number: '6', commit: 'aaa1111' };
      },
    };
  });

  const wrappedFetch = async (url, init) => {
    fetchCalls.push({ url, init });
    return fetchImpl(url, init);
  };

  const sessionStorage = createMemoryStorage(options.sessionStorage);
  const localStorage = createMemoryStorage(options.localStorage);
  const consoleErrors = [];

  let online = options.onLine ?? true;
  const navigatorObj = {
    ...(serviceWorker ? { serviceWorker } : {}),
    get onLine() {
      return online;
    },
  };

  const context = {
    window,
    document,
    navigator: navigatorObj,
    AbortController: options.AbortController ?? globalThis.AbortController,
    location: {
      reload() {
        reloadCalls += 1;
      },
    },
    fetch: wrappedFetch,
    sessionStorage,
    localStorage,
    Date: {
      now: () => currentTime,
    },
    console: {
      error(...args) {
        consoleErrors.push(args);
      },
      warn() {},
      log() {},
    },
    setTimeout(fn, ms) {
      const id = nextTimerId++;
      scheduledTimeouts.push({ id, fn, ms, cleared: false });
      return id;
    },
    clearTimeout(id) {
      const entry = scheduledTimeouts.find((t) => t.id === id);
      if (entry) entry.cleared = true;
    },
    setInterval(fn, ms) {
      const id = nextTimerId++;
      scheduledIntervals.push({ id, fn, ms, cleared: false });
      return id;
    },
    clearInterval(id) {
      const entry = scheduledIntervals.find((t) => t.id === id);
      if (entry) entry.cleared = true;
    },
    Promise,
  };

  vm.runInNewContext(readPwaUpdateJs(), context);

  return {
    body,
    document,
    htmlEl,
    window,
    get registration() {
      return currentRegistration;
    },
    setRegistration(reg) {
      currentRegistration = reg;
    },
    serviceWorker,
    sessionStorage,
    localStorage,
    fetchCalls,
    consoleErrors,
    scheduledTimeouts,
    scheduledIntervals,
    get reloadCalls() {
      return reloadCalls;
    },
    get swUpdateCalls() {
      return swUpdateCalls;
    },
    get getRegistrationCalls() {
      return getRegistrationCalls;
    },
    setOnline(value) {
      online = value;
      if (value) {
        for (const fn of windowListeners.get('online') ?? []) fn();
      }
    },
    advanceTime(ms) {
      currentTime += ms;
    },
    setVisibility(state) {
      visibilityState = state;
      for (const fn of docListeners.get('visibilitychange') ?? []) fn();
    },
    fireWindowEvent(type) {
      for (const fn of windowListeners.get(type) ?? []) fn();
    },
    fireUpdateFound(installingWorker) {
      currentRegistration.installing = installingWorker;
      for (const fn of regListeners.get('updatefound') ?? []) fn();
    },
    fireControllerChange() {
      for (const fn of swListeners.get('controllerchange') ?? []) fn();
    },
    getToast() {
      return document.getElementById('pwa-update-toast');
    },
    runPendingTimeouts() {
      for (const t of [...scheduledTimeouts]) {
        if (!t.cleared) {
          t.cleared = true;
          t.fn();
        }
      }
    },
    runIntervals() {
      for (const t of [...scheduledIntervals]) {
        if (!t.cleared) t.fn();
      }
    },
  };
}

describe('web/pwa_update.js external update detector and toast', () => {
  test('web/index.html loads pwa_update.js with defer and no inline scripts', () => {
    const html = readIndexHtml();
    assert.ok(
      /<script\b[^>]*\bsrc=["']pwa_update\.js["'][^>]*\bdefer\b[^>]*><\/script>/.test(html),
      'web/index.html must load pwa_update.js with defer',
    );
    assert.ok(html.includes('#pwa-update-toast'), 'web/index.html must include static styles for #pwa-update-toast');
    assert.ok(html.includes('env(safe-area-inset-bottom'), 'toast CSS must respect safe-area-inset-bottom');
  });

  test('captures baseline /version.json commit after app-content-ready and detects mismatch on visibility resume', async () => {
    let commit = 'commit-v1';
    const sim = createSandbox({
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });

    // Does not fetch before app-content-ready or flutter-first-frame
    assert.equal(sim.fetchCalls.length, 0);

    sim.fireWindowEvent('app-content-ready');
    await flushMicrotasks();

    assert.equal(sim.fetchCalls.length, 1);
    assert.equal(sim.fetchCalls[0].url, '/version.json');
    assert.equal(sim.fetchCalls[0].init.cache, 'no-store');
    assert.equal(sim.getToast(), null, 'baseline fetch must not show toast');

    // New deploy ships
    commit = 'commit-v2';
    sim.advanceTime(60_000);
    sim.setVisibility('visible');
    await flushMicrotasks();

    assert.equal(sim.fetchCalls.length, 2);
    const toast = sim.getToast();
    assert.ok(toast, 'toast must appear when commit changes');
    assert.equal(toast.getAttribute('role'), 'status');
    assert.equal(toast.getAttribute('aria-live'), 'polite');
    assert.equal(toast.getAttribute('dir'), 'rtl');
    assert.equal(toast.querySelectorByClass('pwa-update-toast__message').textContent, 'يتوفر تحديث جديد للموقع');
    assert.equal(toast.querySelectorByClass('pwa-update-toast__action').textContent, 'تحديث');
    assert.equal(sim.reloadCalls, 0, 'must never auto-reload without user tap');
  });

  test('defers /version.json until app-content-ready or 9s safety timer after flutter-first-frame, then throttles visibility resume to 60 seconds', async () => {
    let commit = 'commit-a';
    const sim = createSandbox({
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });

    // flutter-first-frame must NOT fetch /version.json immediately; it arms a 9s safety timer.
    sim.fireWindowEvent('flutter-first-frame');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 0, 'flutter-first-frame must not eagerly fetch /version.json');
    const safetyTimer = sim.scheduledTimeouts.find((t) => !t.cleared && t.ms === 9000);
    assert.ok(safetyTimer, 'must schedule a 9000ms safety timer after flutter-first-frame');

    // When app-content-ready never fires, the 9s safety timer starts update checks.
    sim.runPendingTimeouts();
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);

    // 30 seconds later: throttled
    commit = 'commit-b';
    sim.advanceTime(30_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1, 'visibility check within 60s must be throttled');
    assert.equal(sim.getToast(), null);

    // Hidden tab does not trigger check even after 60s
    sim.advanceTime(40_000);
    sim.setVisibility('hidden');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);

    // Visible tab after >= 60s triggers check
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 2);
    assert.ok(sim.getToast());
  });

  test('app-content-ready cancels the pending 9s flutter-first-frame safety timer and fetches once', async () => {
    const sim = createSandbox({
      fetch: async () => ({ ok: true, async json() { return { commit: 'commit-1' }; } }),
    });

    sim.fireWindowEvent('flutter-first-frame');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 0);
    assert.equal(sim.scheduledTimeouts.filter((t) => !t.cleared && t.ms === 9000).length, 1);

    sim.fireWindowEvent('app-content-ready');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);
    assert.equal(
      sim.scheduledTimeouts.filter((t) => !t.cleared && t.ms === 9000).length,
      0,
      'app-content-ready must clear the pending 9s safety timer',
    );

    // Running any remaining timeouts must not duplicate the baseline fetch.
    sim.runPendingTimeouts();
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);
  });

  test('detects a release deployed between first frame and delayed start using window.__appCommit baseline', async () => {
    const sim = createSandbox({
      appCommit: 'release-a',
      noServiceWorker: true,
      fetch: async () => ({ ok: true, async json() { return { commit: 'release-b' }; } }),
    });

    sim.fireWindowEvent('flutter-first-frame');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 0, 'network fetch remains deferred until content-ready or safety timer');

    // Release B ships before app-content-ready fires; delayed check compares against release-a.
    sim.fireWindowEvent('app-content-ready');
    await flushMicrotasks();

    assert.equal(sim.fetchCalls.length, 1);
    assert.ok(sim.getToast(), 'must show update toast when delayed check sees a newer commit than window.__appCommit');
  });

  test('stays silent on first delayed check when window.__appCommit matches /version.json, then detects later deploy', async () => {
    let commit = 'release-a';
    const sim = createSandbox({
      appCommit: 'release-a',
      noServiceWorker: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });

    sim.fireWindowEvent('app-content-ready');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);
    assert.equal(sim.getToast(), null, 'matching running commit must not show update toast');

    commit = 'release-b';
    sim.advanceTime(60_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 2);
    assert.ok(sim.getToast(), 'subsequent deploy must trigger update toast');
  });

  test('polls every 15 minutes only while document is visible', async () => {
    let commit = 'commit-1';
    const sim = createSandbox({
      appContentReady: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);
    assert.equal(sim.scheduledIntervals.length, 1);
    assert.equal(sim.scheduledIntervals[0].ms, 15 * 60 * 1000);

    commit = 'commit-2';
    sim.setVisibility('hidden');
    sim.runIntervals();
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1, 'interval must skip while hidden');

    sim.setVisibility('visible');
    // Reset visibility throttle without triggering immediate check
    sim.runIntervals();
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 2);
    assert.ok(sim.getToast());
  });

  test('stores per-commit dismissal in sessionStorage and re-prompts only on a newer commit', async () => {
    let commit = 'sha-100';
    const sim = createSandbox({
      appContentReady: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();

    // Release 200 appears
    commit = 'sha-200';
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();

    const toast = sim.getToast();
    assert.ok(toast);
    toast.querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim.getToast(), null);
    assert.equal(sim.sessionStorage.getItem('church_portal_dismissed_update'), 'sha-200');

    // Same commit on next check stays dismissed
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim.getToast(), null);

    // Newer commit 300 re-prompts
    commit = 'sha-300';
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.ok(sim.getToast(), 'newer release must show toast again');
  });

  test('fails silently when offline, on HTTP error, or on non-JSON /version.json', async () => {
    const scenarios = [
      async () => { throw new Error('Network offline'); },
      async () => ({ ok: false, status: 503, async json() { return { commit: 'x' }; } }),
      async () => ({ ok: true, async json() { throw new SyntaxError('Unexpected token <'); } }),
      async () => ({ ok: true, async json() { return { version: '1.0.5' }; } }),
    ];

    for (const fetchFn of scenarios) {
      const sim = createSandbox({ appContentReady: true, fetch: fetchFn });
      await flushMicrotasks();
      sim.advanceTime(65_000);
      sim.setVisibility('visible');
      await flushMicrotasks();
      assert.equal(sim.getToast(), null);
      assert.equal(sim.consoleErrors.length, 0);
      assert.equal(sim.reloadCalls, 0);
    }
  });

  test('mirrors RTL Arabic and LTR English copy from html[lang] and localStorage fallback', async () => {
    // Explicit English html[lang]
    let commit = 'c1';
    const enSim = createSandbox({
      appContentReady: true,
      htmlLang: 'en',
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();
    commit = 'c2';
    enSim.advanceTime(65_000);
    enSim.setVisibility('visible');
    await flushMicrotasks();

    const enToast = enSim.getToast();
    assert.ok(enToast);
    assert.equal(enToast.getAttribute('dir'), 'ltr');
    assert.equal(enToast.getAttribute('lang'), 'en');
    assert.equal(enToast.querySelectorByClass('pwa-update-toast__message').textContent, 'A new site update is available');
    assert.equal(enToast.querySelectorByClass('pwa-update-toast__action').textContent, 'Update');
    assert.equal(enToast.querySelectorByClass('pwa-update-toast__close').getAttribute('aria-label'), 'Dismiss update notice');

    // Fallback to localStorage church_portal_lang when html[lang] is empty
    let commit2 = 'd1';
    const lsSim = createSandbox({
      appContentReady: true,
      htmlLang: '',
      localStorage: { church_portal_lang: 'en' },
      fetch: async () => ({ ok: true, async json() { return { commit: commit2 }; } }),
    });
    await flushMicrotasks();
    commit2 = 'd2';
    lsSim.advanceTime(65_000);
    lsSim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(lsSim.getToast().getAttribute('dir'), 'ltr');
    assert.equal(lsSim.getToast().querySelectorByClass('pwa-update-toast__action').textContent, 'Update');
  });

  test('handles service worker updatefound -> installed, skips FCM scope, and guards single reload on controllerchange', async () => {
    // Ignore FCM push scope registration
    const fcmSim = createSandbox({
      appContentReady: true,
      swScope: 'https://maximos-domadios-church.web.app/firebase-cloud-messaging-push-scope',
      initialWaiting: { scriptURL: 'https://maximos-domadios-church.web.app/firebase-messaging-sw.js', postMessage() {} },
    });
    await flushMicrotasks();
    assert.equal(fcmSim.getToast(), null, 'must never prompt for FCM push scope worker');

    // Root Flutter SW updatefound -> installed
    const posted = [];
    const stateListeners = [];
    const installingWorker = {
      state: 'installing',
      scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js?v=2',
      addEventListener(type, fn) {
        if (type === 'statechange') stateListeners.push(fn);
      },
      postMessage(msg) {
        posted.push(msg);
      },
    };

    const sim = createSandbox({ appContentReady: true });
    await flushMicrotasks();

    // controllerchange without user tap must NOT reload
    sim.fireControllerChange();
    assert.equal(sim.reloadCalls, 0);

    // updatefound -> installed triggers toast
    sim.fireUpdateFound(installingWorker);
    assert.equal(sim.getToast(), null);
    installingWorker.state = 'installed';
    for (const fn of stateListeners) fn();

    const toast = sim.getToast();
    assert.ok(toast, 'toast must appear when waiting SW is installed');

    // User taps update -> posts skipWaiting
    toast.querySelectorByClass('pwa-update-toast__action').click();
    assert.deepEqual(posted, ['skipWaiting']);
    assert.equal(sim.reloadCalls, 0, 'waits for controllerchange or fallback timer');

    // controllerchange reloads once; repeated controllerchange or fallback timer never loops
    sim.fireControllerChange();
    sim.fireControllerChange();
    sim.runPendingTimeouts();
    assert.equal(sim.reloadCalls, 1, 'single-reload guard must prevent reload loops');
  });

  test('falls back to location.reload() when waiting SW never fires controllerchange (e.g. iOS Safari)', async () => {
    const posted = [];
    const waiting = {
      scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js?v=3',
      postMessage(msg) {
        posted.push(msg);
      },
    };
    const sim = createSandbox({
      appContentReady: true,
      initialWaiting: waiting,
    });
    await flushMicrotasks();

    const toast = sim.getToast();
    assert.ok(toast);
    toast.querySelectorByClass('pwa-update-toast__action').click();
    assert.deepEqual(posted, ['skipWaiting']);
    assert.equal(sim.reloadCalls, 0);

    sim.runPendingTimeouts();
    assert.equal(sim.reloadCalls, 1);
  });

  test('reloads directly when update came from /version.json with no waiting SW', async () => {
    let commit = 'v1';
    const sim = createSandbox({
      appContentReady: true,
      noServiceWorker: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();

    commit = 'v2';
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();

    const toast = sim.getToast();
    assert.ok(toast);
    toast.querySelectorByClass('pwa-update-toast__action').click();
    assert.equal(sim.reloadCalls, 1);
  });

  test('P18-3b: dismissing a commit toast suppresses a subsequent waiting SW for the same deploy, and vice versa', async () => {
    // 1. Commit toast dismissed first -> waiting SW does not re-pop toast
    let commit = 'sha-100';
    const sim1 = createSandbox({
      appContentReady: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();

    commit = 'sha-200';
    sim1.advanceTime(65_000);
    sim1.setVisibility('visible');
    await flushMicrotasks();
    assert.ok(sim1.getToast());
    assert.equal(sim1.htmlEl.getAttribute('data-pwa-toast-visible'), '1');

    sim1.getToast().querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim1.getToast(), null);
    assert.equal(sim1.htmlEl.getAttribute('data-pwa-toast-visible'), null);
    assert.equal(sim1.sessionStorage.getItem('church_portal_dismissed_update'), 'sha-200');

    const stateListeners = [];
    const installing = {
      state: 'installing',
      scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js?v=200',
      addEventListener(type, fn) {
        if (type === 'statechange') stateListeners.push(fn);
      },
      postMessage() {},
    };
    sim1.fireUpdateFound(installing);
    installing.state = 'installed';
    for (const fn of stateListeners) fn();
    assert.equal(sim1.getToast(), null, 'waiting SW for same dismissed deploy must not re-open toast');
    assert.equal(
      sim1.sessionStorage.getItem('church_portal_dismissed_sw'),
      null,
      'must not persist scriptURL as a worker version in sessionStorage',
    );

    // 2. SW toast dismissed first -> matching /version.json commit does not re-pop, newer commit does
    let commit2 = 'sha-100';
    const sim2 = createSandbox({
      appContentReady: true,
      initialWaiting: {
        scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js?v=200',
        postMessage() {},
      },
      fetch: async () => ({ ok: true, async json() { return { commit: commit2 }; } }),
    });
    await flushMicrotasks();
    assert.ok(sim2.getToast());
    sim2.getToast().querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim2.getToast(), null);

    commit2 = 'sha-200';
    sim2.advanceTime(65_000);
    sim2.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim2.getToast(), null, 'same deploy commit after SW dismissal must stay suppressed');

    commit2 = 'sha-300';
    sim2.advanceTime(65_000);
    sim2.setVisibility('visible');
    await flushMicrotasks();
    assert.ok(sim2.getToast(), 'newer deploy commit must re-prompt');
  });

  test('P18-3b: offline startup skips fetch/reload, captures baseline on online recovery, and detects later deploy', async () => {
    let commit = 'sha-offline-1';
    const sim = createSandbox({
      appContentReady: true,
      onLine: false,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 0, 'offline start must not poll /version.json');
    assert.equal(sim.getToast(), null);

    // Visibility and poll while offline do nothing
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    sim.runIntervals();
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 0);

    // Coming online captures baseline without showing a spurious toast
    sim.setOnline(true);
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);
    assert.equal(sim.getToast(), null);

    // Later deploy shows toast
    commit = 'sha-offline-2';
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    const toast = sim.getToast();
    assert.ok(toast);

    // Tapping update while offline must NOT reload
    sim.setOnline(false);
    toast.querySelectorByClass('pwa-update-toast__action').click();
    assert.equal(sim.reloadCalls, 0, 'must not reload while offline');

    // Back online -> tapping update reloads
    sim.setOnline(true);
    toast.querySelectorByClass('pwa-update-toast__action').click();
    assert.equal(sim.reloadCalls, 1);
  });

  test('P18-3b: AbortController times out hanging /version.json fetch so inFlight recovers', async () => {
    let callCount = 0;
    const sim = createSandbox({
      appContentReady: true,
      fetch: (_url, init) => {
        callCount += 1;
        if (callCount === 1) {
          return new Promise((_resolve, reject) => {
            init.signal.addEventListener('abort', () => reject(new Error('Aborted')));
          });
        }
        return Promise.resolve({ ok: true, async json() { return { commit: 'sha-after-timeout' }; } });
      },
    });

    assert.equal(sim.fetchCalls.length, 1);
    assert.ok(sim.fetchCalls[0].init.signal, 'fetch must pass AbortController signal');

    // Trigger timeout -> aborts first fetch and clears inFlight
    sim.runPendingTimeouts();
    await flushMicrotasks();

    // Next check succeeds because inFlight was reset
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 2);
  });

  test('P18-3b: refreshes getRegistration() periodically when initial registration was null', async () => {
    const sim = createSandbox({
      appContentReady: true,
      registration: null,
    });
    await flushMicrotasks();
    assert.equal(sim.getRegistrationCalls, 1);
    assert.equal(sim.getToast(), null);

    // Registration appears later with a waiting worker
    sim.setRegistration({
      scope: 'https://maximos-domadios-church.web.app/',
      waiting: {
        scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js?v=late',
        postMessage() {},
      },
      update() {
        return Promise.resolve();
      },
      addEventListener() {},
    });

    sim.runIntervals();
    await flushMicrotasks();
    assert.equal(sim.getRegistrationCalls, 2);
    assert.ok(sim.getToast(), 'periodic getRegistration refresh must discover late waiting SW');
  });

  test('P18-3b: web/index.html coordinates #pwa-update-toast bottom offset via --install-banner-height', () => {
    const html = readIndexHtml();
    assert.ok(
      html.includes('var(--install-banner-height, 0px)'),
      '#pwa-update-toast must offset bottom by --install-banner-height',
    );
  });

  test('P18-3b: recovers disabled update action button when connectivity drops mid-reload and returns', async () => {
    const waiting = {
      scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js?v=9',
      postMessage() {},
    };
    const sim = createSandbox({
      appContentReady: true,
      initialWaiting: waiting,
    });
    await flushMicrotasks();

    const btn = sim.getToast().querySelectorByClass('pwa-update-toast__action');
    btn.click();
    assert.equal(btn.disabled, true, 'button disables while waiting for reload');

    // Connection drops before controllerchange or fallback timer fires
    sim.setOnline(false);
    sim.runPendingTimeouts();
    assert.equal(sim.reloadCalls, 0, 'must not reload while offline');
    assert.equal(btn.disabled, false, 'button must re-enable after offline bailout');

    // Connectivity returns -> user can tap Update again and reload succeeds
    sim.setOnline(true);
    btn.click();
    sim.runPendingTimeouts();
    assert.equal(sim.reloadCalls, 1, 'update action must recover when connectivity returns');
  });

  test('P18-3b: does not dismiss unrelated later deployments across sources or new SW instances', async () => {
    // 1. Commit dismissed -> unrelated waiting SW arriving after correlation window still prompts
    let commit = 'sha-100';
    const sim1 = createSandbox({
      appContentReady: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();
    commit = 'sha-200';
    sim1.advanceTime(65_000);
    sim1.setVisibility('visible');
    await flushMicrotasks();
    sim1.getToast().querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim1.getToast(), null);

    // 5 minutes later (outside 2-min correlation window), a new deploy SW installs
    sim1.advanceTime(5 * 60 * 1000);
    const stateListeners = [];
    const laterWorker = {
      state: 'installing',
      scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js',
      addEventListener(type, fn) {
        if (type === 'statechange') stateListeners.push(fn);
      },
      postMessage() {},
    };
    sim1.fireUpdateFound(laterWorker);
    laterWorker.state = 'installed';
    for (const fn of stateListeners) fn();
    assert.ok(sim1.getToast(), 'later waiting SW outside correlation window must not be silently dismissed');

    // 2. Dismissing a waiting SW does NOT suppress a genuinely new SW instance with the same scriptURL
    sim1.getToast().querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim1.getToast(), null);

    const nextListeners = [];
    const newerWorker = {
      state: 'installing',
      scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js',
      addEventListener(type, fn) {
        if (type === 'statechange') nextListeners.push(fn);
      },
      postMessage() {},
    };
    sim1.fireUpdateFound(newerWorker);
    newerWorker.state = 'installed';
    for (const fn of nextListeners) fn();
    assert.ok(sim1.getToast(), 'new SW instance with same scriptURL must prompt');

    // 3. Dismissing a waiting SW does NOT suppress a commit arriving after the correlation window
    sim1.getToast().querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim1.getToast(), null);
    commit = 'sha-400';
    sim1.advanceTime(5 * 60 * 1000);
    sim1.setVisibility('visible');
    await flushMicrotasks();
    assert.ok(sim1.getToast(), 'later commit outside correlation window must prompt');
  });

  test('P18-3b: retries a failed version check immediately after reconnect', async () => {
    let shouldFail = false;
    let commit = 'sha-100';
    const sim = createSandbox({
      appContentReady: true,
      fetch: async () => {
        if (shouldFail) return { ok: false, status: 503, async json() { return {}; } };
        return { ok: true, async json() { return { commit }; } };
      },
    });
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 1);

    // Failed check while tab becomes visible
    shouldFail = true;
    sim.advanceTime(65_000);
    sim.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 2);
    assert.equal(sim.getToast(), null);

    // Reconnect within < 60s throttle window must still retry the failed check
    shouldFail = false;
    commit = 'sha-200';
    sim.advanceTime(10_000);
    sim.setOnline(true);
    await flushMicrotasks();
    assert.equal(sim.fetchCalls.length, 3);
    assert.ok(sim.getToast(), 'failed version check must retry on online recovery');
  });

  test('P18-3b: does not suppress waiting SW when release changed or dismiss new commit from earlier worker', async () => {
    // 1. Dismiss commit sha-200, then sha-300 is observed -> waiting SW must not be suppressed
    let commit = 'sha-100';
    const sim1 = createSandbox({
      appContentReady: true,
      fetch: async () => ({ ok: true, async json() { return { commit }; } }),
    });
    await flushMicrotasks();
    commit = 'sha-200';
    sim1.advanceTime(65_000);
    sim1.setVisibility('visible');
    await flushMicrotasks();
    sim1.getToast().querySelectorByClass('pwa-update-toast__close').click();

    commit = 'sha-300';
    sim1.advanceTime(65_000);
    sim1.setVisibility('visible');
    await flushMicrotasks();
    assert.ok(sim1.getToast());

    // 2. Dismiss earlier waiting worker -> baseline check confirms sha-100 -> new commit within window must NOT be dismissed
    let commit2 = 'sha-100';
    const sim2 = createSandbox({
      appContentReady: true,
      initialWaiting: {
        scriptURL: 'https://maximos-domadios-church.web.app/flutter_service_worker.js',
        postMessage() {},
      },
      fetch: async () => ({ ok: true, async json() { return { commit: commit2 }; } }),
    });
    await flushMicrotasks();
    sim2.getToast().querySelectorByClass('pwa-update-toast__close').click();
    assert.equal(sim2.getToast(), null);

    // Non-baseline poll still reports sha-100 -> clears earlier-worker cross-source dismissal
    sim2.advanceTime(65_000);
    sim2.setVisibility('visible');
    await flushMicrotasks();
    assert.equal(sim2.getToast(), null);

    // Brand new commit arrives within original 2-min window -> must prompt
    commit2 = 'sha-200';
    sim2.runIntervals();
    await flushMicrotasks();
    assert.ok(sim2.getToast(), 'new commit must not be dismissed based on earlier worker');
  });
});
