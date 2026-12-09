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
  if (typeof FontFace === 'function' && document.fonts) {
    pending.then(function (buf) {
      if (!buf) return;
      try {
        var face = new FontFace('Lalezar', buf.slice(0));
        document.fonts.add(face);
        face.load().catch(function () {});
      } catch (e) {}
    });
  }
  window.fetch = function (input, init) {
    var reqUrl = typeof input === 'string' ? input : (input instanceof URL ? input.href : (input && input.url ? input.url : ''));
    var resolved = '';
    try { resolved = reqUrl ? new URL(reqUrl, document.baseURI).href : ''; } catch (e) {}
    var method = (init && init.method) || (typeof Request === 'function' && input instanceof Request ? input.method : 'GET');
    if (pending && resolved === target && String(method).toUpperCase() === 'GET') {
      var p = pending;
      pending = null;
      window.fetch = origFetch;
      return p.then(function (buf) {
        if (buf) return new Response(buf.slice(0), { status: 200, headers: { 'Content-Type': 'font/ttf' } });
        return origFetch(input, init);
      });
    }
    return origFetch(input, init);
  };
  setTimeout(function () {
    if (window.fetch !== origFetch) window.fetch = origFetch;
    pending = null;
  }, 30000);
})();
