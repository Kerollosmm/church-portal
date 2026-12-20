// ADR-046: runs right after <title>, before Flutter / Firebase load.
// 1. Language: the same rule as LocaleNotifier.initialLocale
//    (lib/state/providers.dart): ?lang=en|ar wins, else the saved
//    choice (localStorage church_portal_lang), else Arabic. English sets
//    <html lang="en"> and the English <title> at once, instead of 6-9 s
//    later when Flutter builds.
// 2. App Check stays lazy (ADR-037): the FlutterFire App Check web plugin
//    saves its reCAPTCHA provider in storage once /ask activates it and
//    re-activates it at Firebase.initializeApp on every later load
//    (reCAPTCHA Enterprise, ~700 KiB, on every page). Dropping those
//    keys here means only /ask loads reCAPTCHA again.
(function () {
  try {
    // The last ?lang= wins, as Dart's Uri.queryParameters reads it (CodeRabbit on PR #39).
    var q = new URLSearchParams(location.search).getAll('lang').pop();
    var saved = null;
    try { saved = localStorage.getItem('church_portal_lang'); } catch (e) {}
    var lang = q === 'en' || q === 'ar' ? q : (saved === 'en' ? 'en' : 'ar');
    if (lang === 'en') {
      document.documentElement.lang = 'en';
      document.title = 'St. Maximus & Domadius and St. Moses the Black Church';
    }
  } catch (e) {}
  [function () { return localStorage; }, function () { return sessionStorage; }].forEach(function (get) {
    try {
      var st = get(), drop = [];
      for (var i = 0; i < st.length; i++) {
        var k = st.key(i);
        if (k && k.indexOf('FlutterFire-') === 0 && k.indexOf('-recaptcha') > 0) drop.push(k);
      }
      drop.forEach(function (k) { st.removeItem(k); });
    } catch (e) {}
  });
  // ADR-057: early capture of PWA beforeinstallprompt and appinstalled events.
  try {
    window.addEventListener('beforeinstallprompt', function (e) {
      e.preventDefault();
      window.__installPrompt = e;
    });
    window.addEventListener('appinstalled', function () {
      try {
        sessionStorage.setItem('church_portal_installed', '1');
      } catch (e) {}
    });
    // Stale flag in the same tab (sessionStorage survives reloads): where
    // getInstalledRelatedApps() exists (Chrome Android), an empty result
    // means the PWA was uninstalled, so the banner may show again.
    // Elsewhere the flag lasts until the tab closes (documented in ADR-057).
    if (sessionStorage.getItem('church_portal_installed') === '1'
        && navigator.getInstalledRelatedApps) {
      navigator.getInstalledRelatedApps().then(function (apps) {
        if (!apps || apps.length === 0) sessionStorage.removeItem('church_portal_installed');
      }).catch(function () {});
    }
  } catch (e) {}
})();

// Bundled fonts (no Google Fonts fetch): fetch Lalezar-Regular.ttf once for
// both the splash <h1> (via FontFace API) and CanvasKit's FontManifest fetch
// so no duplicate Font vs Fetch transfer occurs.
(function () {
  if (typeof window === 'undefined' || typeof window.fetch !== 'function') return;
  if (typeof document === 'undefined' || !document.baseURI) return;
  var target = new URL('assets/assets/fonts/Lalezar-Regular.ttf', document.baseURI).href;
  var origFetch = window.fetch.bind(window);
  var pending = origFetch(target).then(function (res) {
    if (!res.ok) throw new Error('HTTP ' + res.status);
    return res.arrayBuffer();
  }).catch(function () {
    pending = null;
    return null;
  });

  function registerFontFace(buf) {
    if (!buf) return;
    try {
      var face = new FontFace('Lalezar', buf.slice(0));
      document.fonts.add(face);
      face.load().catch(function () {});
    } catch (e) {}
  }

  function extractRequestUrl(input) {
    if (typeof input === 'string') return input;
    if (input instanceof URL) return input.href;
    if (input && input.url) return input.url;
    return '';
  }

  function resolveUrl(reqUrl) {
    if (!reqUrl) return '';
    try {
      return new URL(reqUrl, document.baseURI).href;
    } catch (e) {
      return '';
    }
  }

  function extractMethod(input, init) {
    if (init && init.method) return String(init.method).toUpperCase();
    if (typeof Request === 'function' && input instanceof Request) {
      return String(input.method).toUpperCase();
    }
    return 'GET';
  }

  function isTargetGetRequest(input, init) {
    if (!pending) return false;
    if (resolveUrl(extractRequestUrl(input)) !== target) return false;
    return extractMethod(input, init) === 'GET';
  }

  function respondWithBuffer(buf, input, init) {
    if (buf) {
      return new Response(buf.slice(0), { status: 200, headers: { 'Content-Type': 'font/ttf' } });
    }
    return origFetch(input, init);
  }

  if (typeof FontFace === 'function' && document.fonts) {
    pending.then(registerFontFace);
  }

  window.fetch = function (input, init) {
    if (!isTargetGetRequest(input, init)) {
      return origFetch(input, init);
    }
    var p = pending;
    pending = null;
    window.fetch = origFetch;
    return p.then(function (buf) {
      return respondWithBuffer(buf, input, init);
    });
  };
  setTimeout(function () {
    if (window.fetch !== origFetch) window.fetch = origFetch;
    pending = null;
  }, 30000);
})();
