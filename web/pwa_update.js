// External JS update detector and bottom-docked DOM toast for open web SPA
// tabs and installed PWAs. Loaded with `defer` from web/index.html so it adds
// 0 B to main.dart.js and complies with strict CSP (no inline scripts/handlers).
(function () {
  var VERSION_URL = '/version.json';
  var STORAGE_DISMISSED_KEY = 'church_portal_dismissed_update';
  var STORAGE_LANG_KEY = 'church_portal_lang';
  var FCM_SCOPE_SEGMENT = '/firebase-cloud-messaging-push-scope';
  var TOAST_ID = 'pwa-update-toast';
  var VISIBILITY_THROTTLE_MS = 60 * 1000;
  var POLL_INTERVAL_MS = 15 * 60 * 1000;
  var RELOAD_FALLBACK_MS = 1200;
  var SVG_NS = 'http://www.w3.org/2000/svg';

  var COPY = {
    ar: {
      dir: 'rtl',
      message: 'يتوفر تحديث جديد للموقع',
      action: 'تحديث',
      dismissLabel: 'إغلاق إشعار التحديث',
    },
    en: {
      dir: 'ltr',
      message: 'A new site update is available',
      action: 'Update',
      dismissLabel: 'Dismiss update notice',
    },
  };

  var started = false;
  var baselineCommit = null;
  var lastCheckAt = 0;
  var inFlight = false;
  var swRegistration = null;
  var waitingWorker = null;
  var currentReleaseId = null;
  var memoryDismissedId = null;
  var userRequestedReload = false;
  var reloading = false;
  var reloadFallbackTimer = null;
  var toastEl = null;
  var messageEl = null;
  var actionBtnEl = null;
  var dismissBtnEl = null;
  var langObserver = null;

  function now() {
    return Date.now();
  }

  function noop() {}

  function returnNull() {
    return null;
  }

  function invokeSafely(fn) {
    try {
      return fn();
    } catch {
      return null;
    }
  }

  function readSession(key) {
    return invokeSafely(function () {
      return typeof sessionStorage !== 'undefined' ? sessionStorage.getItem(key) : null;
    });
  }

  function writeSession(key, value) {
    invokeSafely(function () {
      if (typeof sessionStorage !== 'undefined') sessionStorage.setItem(key, value);
    });
  }

  function readLocal(key) {
    return invokeSafely(function () {
      return typeof localStorage !== 'undefined' ? localStorage.getItem(key) : null;
    });
  }

  function readHtmlLang() {
    var el = document.documentElement;
    if (!el) return '';
    var attr = invokeSafely(function () {
      return typeof el.getAttribute === 'function' ? el.getAttribute('lang') : '';
    });
    var raw = attr || el.lang || '';
    return String(raw).trim().toLowerCase();
  }

  function detectLang() {
    var htmlLang = readHtmlLang();
    if (htmlLang.indexOf('en') === 0) return 'en';
    if (htmlLang.indexOf('ar') === 0) return 'ar';
    return readLocal(STORAGE_LANG_KEY) === 'en' ? 'en' : 'ar';
  }

  function isDismissed(releaseId) {
    if (!releaseId) return false;
    var stored = readSession(STORAGE_DISMISSED_KEY);
    return stored === releaseId || memoryDismissedId === releaseId;
  }

  function markDismissed(releaseId) {
    if (!releaseId) return;
    memoryDismissedId = releaseId;
    writeSession(STORAGE_DISMISSED_KEY, releaseId);
  }

  function reloadOnce() {
    if (reloading) return;
    reloading = true;
    if (reloadFallbackTimer !== null) {
      clearTimeout(reloadFallbackTimer);
      reloadFallbackTimer = null;
    }
    invokeSafely(function () {
      location.reload();
    });
  }

  function applyToastCopy() {
    if (!toastEl) return;
    var lang = detectLang();
    var strings = COPY[lang] || COPY.ar;
    toastEl.setAttribute('dir', strings.dir);
    toastEl.setAttribute('lang', lang);
    if (messageEl) messageEl.textContent = strings.message;
    if (actionBtnEl) actionBtnEl.textContent = strings.action;
    if (dismissBtnEl) dismissBtnEl.setAttribute('aria-label', strings.dismissLabel);
  }

  function stopLangObserver() {
    if (!langObserver) return;
    var observer = langObserver;
    langObserver = null;
    invokeSafely(function () {
      observer.disconnect();
    });
  }

  function startLangObserver() {
    stopLangObserver();
    if (typeof MutationObserver !== 'function' || !document.documentElement) return;
    langObserver = invokeSafely(function () {
      var observer = new MutationObserver(applyToastCopy);
      observer.observe(document.documentElement, {
        attributes: true,
        attributeFilter: ['lang'],
      });
      return observer;
    });
  }

  function hideToast() {
    stopLangObserver();
    if (toastEl && toastEl.parentNode) {
      toastEl.parentNode.removeChild(toastEl);
    }
    toastEl = null;
    messageEl = null;
    actionBtnEl = null;
    dismissBtnEl = null;
  }

  function getWaitingWorker() {
    if (swRegistration && swRegistration.waiting) return swRegistration.waiting;
    return waitingWorker;
  }

  function scheduleFallbackReload() {
    if (reloadFallbackTimer !== null) clearTimeout(reloadFallbackTimer);
    reloadFallbackTimer = setTimeout(reloadOnce, RELOAD_FALLBACK_MS);
  }

  function handleUpdateTap() {
    if (reloading) return;
    userRequestedReload = true;
    if (actionBtnEl) actionBtnEl.disabled = true;

    var waiting = getWaitingWorker();
    if (!waiting || typeof waiting.postMessage !== 'function') {
      reloadOnce();
      return;
    }
    invokeSafely(function () {
      waiting.postMessage('skipWaiting');
    });
    scheduleFallbackReload();
  }

  function handleDismissTap() {
    markDismissed(currentReleaseId);
    hideToast();
  }

  function createCloseIcon() {
    if (typeof document.createElementNS !== 'function') {
      var fallback = document.createElement('span');
      fallback.setAttribute('aria-hidden', 'true');
      fallback.textContent = '\u00D7';
      return fallback;
    }
    var svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('width', '16');
    svg.setAttribute('height', '16');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '2.4');
    svg.setAttribute('aria-hidden', 'true');
    var path = document.createElementNS(SVG_NS, 'path');
    path.setAttribute('d', 'M6 18L18 6M6 6l12 12');
    path.setAttribute('stroke-linecap', 'round');
    path.setAttribute('stroke-linejoin', 'round');
    svg.appendChild(path);
    return svg;
  }

  function getMountRoot() {
    if (typeof document.createElement !== 'function') return null;
    return document.body || document.documentElement || null;
  }

  function removeExistingToast() {
    if (typeof document.getElementById !== 'function') return;
    var existing = document.getElementById(TOAST_ID);
    if (existing && existing.parentNode) existing.parentNode.removeChild(existing);
  }

  function buildToastElements() {
    var aside = document.createElement('aside');
    aside.id = TOAST_ID;
    aside.setAttribute('role', 'status');
    aside.setAttribute('aria-live', 'polite');

    var msg = document.createElement('span');
    msg.className = 'pwa-update-toast__message';

    var actions = document.createElement('div');
    actions.className = 'pwa-update-toast__actions';

    var updateBtn = document.createElement('button');
    updateBtn.type = 'button';
    updateBtn.className = 'pwa-update-toast__action';
    updateBtn.addEventListener('click', handleUpdateTap);

    var closeBtn = document.createElement('button');
    closeBtn.type = 'button';
    closeBtn.className = 'pwa-update-toast__close';
    closeBtn.appendChild(createCloseIcon());
    closeBtn.addEventListener('click', handleDismissTap);

    actions.appendChild(updateBtn);
    actions.appendChild(closeBtn);
    aside.appendChild(msg);
    aside.appendChild(actions);

    toastEl = aside;
    messageEl = msg;
    actionBtnEl = updateBtn;
    dismissBtnEl = closeBtn;
    return aside;
  }

  function showToast(releaseId) {
    if (!releaseId || isDismissed(releaseId)) return;
    currentReleaseId = releaseId;

    if (toastEl) {
      applyToastCopy();
      return;
    }

    var root = getMountRoot();
    if (!root) return;

    removeExistingToast();
    var aside = buildToastElements();
    applyToastCopy();
    root.appendChild(aside);
    startLangObserver();
  }

  function parseVersionResponse(res) {
    if (!res || !res.ok) return null;
    if (typeof res.json !== 'function') return null;
    return res.json();
  }

  function extractCommitSha(data) {
    if (!data || typeof data !== 'object') return null;
    if (typeof data.commit !== 'string') return null;
    var commit = data.commit.trim();
    return commit.length > 0 ? commit : null;
  }

  function fetchVersionCommit() {
    if (typeof fetch !== 'function') return Promise.resolve(null);
    return fetch(VERSION_URL, { cache: 'no-store' })
      .then(parseVersionResponse)
      .then(extractCommitSha)
      .catch(returnNull);
  }

  function handleFetchedCommit(commit, isBaseline) {
    if (!commit) return;
    if (baselineCommit === null) {
      baselineCommit = commit;
      return;
    }
    if (!isBaseline && commit !== baselineCommit) {
      showToast(commit);
    }
  }

  function checkVersion(isBaseline) {
    if (inFlight) return Promise.resolve();
    inFlight = true;
    lastCheckAt = now();
    return fetchVersionCommit()
      .then(function (commit) {
        handleFetchedCommit(commit, isBaseline);
      })
      .catch(noop)
      .then(function () {
        inFlight = false;
      });
  }

  function hasActiveController() {
    return typeof navigator !== 'undefined' &&
      Boolean(navigator.serviceWorker && navigator.serviceWorker.controller);
  }

  function announceWaitingWorker(worker) {
    if (!worker || !hasActiveController()) return;
    waitingWorker = worker;
    var scriptUrl = typeof worker.scriptURL === 'string' ? worker.scriptURL.trim() : '';
    showToast(scriptUrl || 'sw-waiting');
  }

  function isFcmRegistration(reg) {
    return typeof reg.scope === 'string' && reg.scope.indexOf(FCM_SCOPE_SEGMENT) !== -1;
  }

  function watchInstallingWorker(installing) {
    if (!installing || typeof installing.addEventListener !== 'function') return;
    installing.addEventListener('statechange', function () {
      if (installing.state === 'installed' && hasActiveController()) {
        announceWaitingWorker(installing);
      }
    });
  }

  function onRegistrationUpdateFound() {
    if (swRegistration) watchInstallingWorker(swRegistration.installing);
  }

  function watchRegistration(reg) {
    if (!reg || isFcmRegistration(reg)) return;
    swRegistration = reg;

    if (reg.waiting) {
      announceWaitingWorker(reg.waiting);
    }
    if (typeof reg.addEventListener === 'function') {
      reg.addEventListener('updatefound', onRegistrationUpdateFound);
    }
  }

  function onControllerChange() {
    if (userRequestedReload) reloadOnce();
  }

  function queryRegistration(sw) {
    if (typeof sw.getRegistration !== 'function') return;
    var result = invokeSafely(function () {
      return sw.getRegistration();
    });
    Promise.resolve(result).then(watchRegistration).catch(noop);
  }

  function attachServiceWorker() {
    if (typeof navigator === 'undefined' || !navigator.serviceWorker) return;
    var sw = navigator.serviceWorker;
    if (typeof sw.addEventListener === 'function') {
      sw.addEventListener('controllerchange', onControllerChange);
    }
    queryRegistration(sw);
  }

  function triggerSwUpdate() {
    if (!swRegistration || typeof swRegistration.update !== 'function') return;
    var result = invokeSafely(function () {
      return swRegistration.update();
    });
    Promise.resolve(result).catch(noop);
  }

  function isDocumentVisible() {
    return typeof document.visibilityState === 'undefined' || document.visibilityState === 'visible';
  }

  function onVisibilityChange() {
    if (!isDocumentVisible()) return;
    if (now() - lastCheckAt < VISIBILITY_THROTTLE_MS) return;
    void checkVersion(false);
    triggerSwUpdate();
  }

  function onPollTick() {
    if (!isDocumentVisible()) return;
    void checkVersion(false);
  }

  function start() {
    if (started) return;
    started = true;

    void checkVersion(true);
    attachServiceWorker();

    if (typeof document.addEventListener === 'function') {
      document.addEventListener('visibilitychange', onVisibilityChange);
    }
    if (typeof setInterval === 'function') {
      setInterval(onPollTick, POLL_INTERVAL_MS);
    }
  }

  if (typeof window !== 'undefined' && window.__appContentReady) {
    start();
  } else if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
    window.addEventListener('app-content-ready', start, { once: true });
    window.addEventListener('flutter-first-frame', start, { once: true });
  }
})();
