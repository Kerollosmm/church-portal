// Bundled fonts (no Google Fonts fetch): initiate parallel single-fetch
// handoffs for Lalezar-Regular.ttf (splash <h1> via FontFace API + Flutter)
// and IBMPlexSansArabic-Regular.ttf (primary Arabic/Latin body font) so
// CanvasKit / Skwasm consumes the buffered ArrayBuffer with zero duplicate downloads.
(function () {
  if (typeof fetch !== 'function') return;
  var rawFetch = window.fetch;
  var origFetch = rawFetch.bind(window);
  var pending = new Map();

  var FONT_SPECS = [
    { path: 'assets/assets/fonts/Lalezar-Regular.ttf', family: 'Lalezar' },
    { path: 'assets/assets/fonts/IBMPlexSansArabic-Regular.ttf', family: null },
  ];

  function registerFontFace(family, buf) {
    if (!family || !buf) return;
    try {
      var face = new FontFace(family, buf.slice(0));
      document.fonts.add(face);
      face.load().catch(function () {});
    } catch (e) {}
  }

  function restoreIfEmpty() {
    if (pending.size === 0 && window.fetch !== rawFetch) {
      window.fetch = rawFetch;
    }
  }

  function startFontFetch(spec) {
    var href = new URL(spec.path, document.baseURI).href;
    var promise = origFetch(href)
      .then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.arrayBuffer();
      })
      .catch(function () {
        pending.delete(href);
        restoreIfEmpty();
        return null;
      });
    pending.set(href, promise);
    if (spec.family && typeof FontFace === 'function' && document.fonts) {
      promise.then(function (buf) {
        registerFontFace(spec.family, buf);
      });
    }
  }

  for (var i = 0; i < FONT_SPECS.length; i++) {
    startFontFetch(FONT_SPECS[i]);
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

  function respondWithBuffer(buf, input, init) {
    if (buf) {
      return new Response(buf.slice(0), { status: 200, headers: { 'Content-Type': 'font/ttf' } });
    }
    return origFetch(input, init);
  }

  window.fetch = function (input, init) {
    if (pending.size === 0 || extractMethod(input, init) !== 'GET') {
      return origFetch(input, init);
    }
    var url = resolveUrl(extractRequestUrl(input));
    if (!pending.has(url)) {
      return origFetch(input, init);
    }
    var p = pending.get(url);
    pending.delete(url);
    restoreIfEmpty();
    return p.then(function (buf) {
      return respondWithBuffer(buf, input, init);
    });
  };

  setTimeout(function () {
    pending.clear();
    restoreIfEmpty();
  }, 30000);
})();
