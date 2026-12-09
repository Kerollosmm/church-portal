// Bundled fonts (no Google Fonts fetch): fetch Lalezar-Regular.ttf once for
// both the splash <h1> (via FontFace API) and CanvasKit's FontManifest fetch
// so no duplicate Font vs Fetch transfer occurs.
(function () {
  if (typeof fetch !== 'function') return;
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
