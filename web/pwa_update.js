// External JS update detector and bottom-docked DOM toast for open web SPA
// tabs and installed PWAs. Loaded with `defer` from web/index.html so it adds
// 0 B to main.dart.js and complies with strict CSP (no inline scripts/handlers).
(function () {
  var VERSION_URL = '/version.json';
  var STORAGE_DISMISSED_KEY = 'church_portal_dismissed_update';
  var STORAGE_LANG_KEY = 'church_portal_lang';
  var FCM_SCOPE_SEGMENT = '/firebase-cloud-messaging-push-scope';
  var TOAST_ID = 'pwa-update-toast';
  var TOAST_VISIBLE_ATTR = 'data-pwa-toast-visible';
  var VISIBILITY_THROTTLE_MS = 60 * 1000;
  var POLL_INTERVAL_MS = 15 * 60 * 1000;
  var FETCH_TIMEOUT_MS = 8000;
  var FIRST_FRAME_SAFETY_MS = 9000;
  var RELOAD_FALLBACK_MS = 1200;
  var CROSS_SOURCE_DISMISS_WINDOW_MS = 2 * 60 * 1000;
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
  var lastFetchedCommit = null;
  var lastCheckAt = 0;
  var lastCheckFailed = false;
  var inFlight = false;
  var swRegistration = null;
  var waitingWorker = null;
  var pendingCommitId = null;
  var pendingSw = false;
  var memoryDismissedCommit = null;
  var dismissedWorker = null;
  var dismissPendingCommitUntil = 0;
  var dismissPendingSwUntil = 0;
  var dismissPendingSwCommit = null;
  var userRequestedReload = false;
  var reloading = false;
  var reloadFallbackTimer = null;
  var firstFrameSafetyTimer = null;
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

  function isOnline() {
    return typeof navigator === 'undefined' || navigator.onLine !== false;
  }

  function isDismissedCommit(commitId) {
    if (!commitId) return false;
    var stored = readSession(STORAGE_DISMISSED_KEY);
    return stored === commitId || memoryDismissedCommit === commitId;
  }

  function markDismissedCommit(commitId) {
    if (!commitId) return;
    memoryDismissedCommit = commitId;
    writeSession(STORAGE_DISMISSED_KEY, commitId);
  }

  function setToastVisibleFlag(visible) {
    var el = document.documentElement;
    if (!el) return;
    invokeSafely(function () {
      if (visible) {
        if (typeof el.setAttribute === 'function') el.setAttribute(TOAST_VISIBLE_ATTR, '1');
      } else if (typeof el.removeAttribute === 'function') {
        el.removeAttribute(TOAST_VISIBLE_ATTR);
      }
    });
  }

  function reloadOnce() {
    if (reloading) return;
    if (reloadFallbackTimer !== null) {
      clearTimeout(reloadFallbackTimer);
      reloadFallbackTimer = null;
    }
    if (!isOnline()) {
      userRequestedReload = false;
      if (actionBtnEl) actionBtnEl.disabled = false;
      return;
    }
    reloading = true;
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
    setToastVisibleFlag(false);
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
    if (reloading || !isOnline()) return;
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
    var ts = now();
    if (pendingCommitId) markDismissedCommit(pendingCommitId);
    if (pendingSw) dismissedWorker = getWaitingWorker();
    if (pendingCommitId && !pendingSw) {
      dismissPendingSwCommit = pendingCommitId;
      dismissPendingSwUntil = ts + CROSS_SOURCE_DISMISS_WINDOW_MS;
    }
    if (pendingSw && !pendingCommitId) {
      dismissPendingCommitUntil = ts + CROSS_SOURCE_DISMISS_WINDOW_MS;
    }
    pendingCommitId = null;
    pendingSw = false;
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

  function showToast() {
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
    setToastVisibleFlag(true);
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
    if (typeof fetch !== 'function' || !isOnline()) return Promise.resolve(null);
    var controller = typeof AbortController === 'function' ? new AbortController() : null;
    var timeoutId = null;
    var init = { cache: 'no-store' };
    if (controller) {
      init.signal = controller.signal;
      if (typeof setTimeout === 'function') {
        timeoutId = setTimeout(function () {
          invokeSafely(function () {
            controller.abort();
          });
        }, FETCH_TIMEOUT_MS);
      }
    }
    function clearFetchTimer() {
      if (timeoutId !== null && typeof clearTimeout === 'function') {
        clearTimeout(timeoutId);
        timeoutId = null;
      }
    }
    return fetch(VERSION_URL, init)
      .then(parseVersionResponse)
      .then(extractCommitSha)
      .catch(returnNull)
      .then(function (commit) {
        clearFetchTimer();
        return commit;
      });
  }

  function clearPendingSwDismissal() {
    dismissPendingSwUntil = 0;
    dismissPendingSwCommit = null;
  }

  function consumeCrossSourceCommitDismissal(commit) {
    if (dismissPendingCommitUntil <= 0) return false;
    var withinWindow = now() <= dismissPendingCommitUntil;
    var sameWaiting = dismissedWorker !== null && getWaitingWorker() === dismissedWorker;
    dismissPendingCommitUntil = 0;
    if (!withinWindow || !sameWaiting) return false;
    markDismissedCommit(commit);
    return true;
  }

  function handleFetchedCommit(commit, isBaseline) {
    if (!commit) return;
    lastFetchedCommit = commit;
    if (baselineCommit === null) {
      baselineCommit = commit;
      return;
    }
    if (isBaseline) return;
    if (commit === baselineCommit || isDismissedCommit(commit)) {
      dismissPendingCommitUntil = 0;
      return;
    }
    if (consumeCrossSourceCommitDismissal(commit)) return;
    clearPendingSwDismissal();
    pendingCommitId = commit;
    showToast();
  }

  function checkVersion(isBaseline) {
    if (inFlight || !isOnline()) return Promise.resolve();
    inFlight = true;
    lastCheckAt = now();
    return fetchVersionCommit()
      .then(function (commit) {
        lastCheckFailed = !commit;
        handleFetchedCommit(commit, isBaseline);
      })
      .catch(function () {
        lastCheckFailed = true;
      })
      .then(function () {
        inFlight = false;
      });
  }

  function hasActiveController() {
    return typeof navigator !== 'undefined' &&
      Boolean(navigator.serviceWorker && navigator.serviceWorker.controller);
  }

  function consumeCrossSourceSwDismissal(worker) {
    if (dismissPendingSwUntil <= 0) return false;
    var withinWindow = now() <= dismissPendingSwUntil;
    var matchesRelease = !pendingCommitId &&
      dismissPendingSwCommit !== null &&
      lastFetchedCommit === dismissPendingSwCommit;
    clearPendingSwDismissal();
    if (!withinWindow || !matchesRelease) return false;
    dismissedWorker = worker;
    return true;
  }

  function announceWaitingWorker(worker) {
    if (!worker || !hasActiveController()) return;
    waitingWorker = worker;
    if (dismissedWorker !== null && worker === dismissedWorker) return;
    if (consumeCrossSourceSwDismissal(worker)) return;
    dismissPendingCommitUntil = 0;
    dismissedWorker = null;
    pendingSw = true;
    showToast();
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
    var isNewReg = swRegistration !== reg;
    swRegistration = reg;

    if (reg.waiting) {
      announceWaitingWorker(reg.waiting);
    }
    if (isNewReg && typeof reg.addEventListener === 'function') {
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
    if (!isOnline() || !swRegistration || typeof swRegistration.update !== 'function') return;
    var result = invokeSafely(function () {
      return swRegistration.update();
    });
    Promise.resolve(result).catch(noop);
  }

  function refreshRegistration() {
    if (!isOnline() || typeof navigator === 'undefined' || !navigator.serviceWorker) return;
    if (!swRegistration) {
      queryRegistration(navigator.serviceWorker);
      return;
    }
    if (swRegistration.waiting) {
      announceWaitingWorker(swRegistration.waiting);
    }
    triggerSwUpdate();
  }

  function isDocumentVisible() {
    return typeof document.visibilityState === 'undefined' || document.visibilityState === 'visible';
  }

  function onVisibilityChange() {
    if (!isDocumentVisible() || !isOnline()) return;
    if (now() - lastCheckAt < VISIBILITY_THROTTLE_MS) return;
    void checkVersion(baselineCommit === null);
    refreshRegistration();
  }

  function onPollTick() {
    if (!isDocumentVisible() || !isOnline()) return;
    void checkVersion(baselineCommit === null);
    refreshRegistration();
  }

  function shouldRecheckOnOnline() {
    if (!isDocumentVisible()) return false;
    return lastCheckFailed || now() - lastCheckAt >= VISIBILITY_THROTTLE_MS;
  }

  function onOnline() {
    if (!isOnline()) return;
    if (!reloading && reloadFallbackTimer === null && actionBtnEl && actionBtnEl.disabled) {
      userRequestedReload = false;
      actionBtnEl.disabled = false;
    }
    if (baselineCommit === null) {
      void checkVersion(true);
    } else if (shouldRecheckOnOnline()) {
      void checkVersion(false);
    }
    refreshRegistration();
  }

  function clearFirstFrameSafetyTimer() {
    if (firstFrameSafetyTimer !== null && typeof clearTimeout === 'function') {
      clearTimeout(firstFrameSafetyTimer);
      firstFrameSafetyTimer = null;
    }
  }

  function readRunningBuildCommit() {
    if (typeof window === 'undefined' || typeof window.__appCommit !== 'string') return null;
    var commit = window.__appCommit.trim();
    return commit.length > 0 ? commit : null;
  }

  function start() {
    if (started) return;
    started = true;
    clearFirstFrameSafetyTimer();

    var runningCommit = readRunningBuildCommit();
    if (runningCommit !== null) {
      baselineCommit = runningCommit;
    }

    void checkVersion(baselineCommit === null);
    attachServiceWorker();

    if (typeof document.addEventListener === 'function') {
      document.addEventListener('visibilitychange', onVisibilityChange);
    }
    if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
      window.addEventListener('online', onOnline);
    }
    if (typeof setInterval === 'function') {
      setInterval(onPollTick, POLL_INTERVAL_MS);
    }
  }

  function scheduleFirstFrameSafetyStart() {
    if (started || firstFrameSafetyTimer !== null) return;
    if (typeof setTimeout !== 'function') {
      start();
      return;
    }
    firstFrameSafetyTimer = setTimeout(function () {
      firstFrameSafetyTimer = null;
      start();
    }, FIRST_FRAME_SAFETY_MS);
  }

  if (typeof window !== 'undefined' && window.__appContentReady) {
    start();
  } else if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
    window.addEventListener('app-content-ready', start, { once: true });
    window.addEventListener('flutter-first-frame', scheduleFirstFrameSafetyStart, { once: true });
  }
})();
