// Engine-aware boot preloader (strict-CSP safe, external script in <head>).
// Reads <meta name="app-boot-assets" content='{"js":"...","wasm":"...","mjs":"..."}'>
// emitted by tool/fingerprint_web_bundle.py and preloads ONLY the assets the
// active Flutter web engine (Skwasm vs CanvasKit fallback) will actually fetch.
(function () {
  if (typeof document === 'undefined' || !document || !document.head) return;
  if (typeof document.querySelector !== 'function' || typeof document.createElement !== 'function') return;

  var meta = document.querySelector('meta[name="app-boot-assets"]');
  if (!meta) return;
  var raw = typeof meta.getAttribute === 'function' ? meta.getAttribute('content') : meta.content;
  if (!raw) return;

  var assets;
  try {
    assets = JSON.parse(raw);
  } catch (e) {
    return;
  }
  if (!assets || typeof assets !== 'object') return;

  var nav = typeof navigator !== 'undefined' && navigator ? navigator : {};
  var vendor = nav.vendor || '';
  var ua = nav.userAgent || '';
  var isBlink = vendor === 'Google Inc.' || ua.indexOf('Edg/') !== -1;

  var supportsWasmGC = false;
  try {
    supportsWasmGC =
      typeof WebAssembly === 'object' &&
      WebAssembly !== null &&
      typeof WebAssembly.validate === 'function' &&
      WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 95, 1, 120, 0]));
  } catch (e) {
    supportsWasmGC = false;
  }

  var hasWebGL = false;
  try {
    var canvas = document.createElement('canvas');
    if (canvas && typeof canvas.getContext === 'function') {
      hasWebGL = canvas.getContext('webgl2') != null || canvas.getContext('webgl') != null;
    }
  } catch (e) {
    hasWebGL = false;
  }

  var hasImageCodecs = typeof ImageDecoder !== 'undefined' && isBlink;
  var hasChromiumBreakIterators =
    typeof Intl !== 'undefined' &&
    Intl !== null &&
    typeof Intl.v8BreakIterator !== 'undefined' &&
    typeof Intl.Segmenter !== 'undefined';

  var useSkwasm = Boolean(assets.wasm && assets.mjs && isBlink && supportsWasmGC && hasWebGL);

  function appendLink(attrs) {
    var link = document.createElement('link');
    var keys = Object.keys(attrs);
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i];
      if (typeof link.setAttribute === 'function') {
        link.setAttribute(k, attrs[k]);
      } else {
        link[k] = attrs[k];
      }
    }
    document.head.appendChild(link);
  }

  if (useSkwasm) {
    var skwasmBase = !hasImageCodecs || !hasChromiumBreakIterators ? 'canvaskit/skwasm_heavy' : 'canvaskit/skwasm';
    appendLink({
      rel: 'preload',
      href: assets.wasm,
      as: 'fetch',
      crossorigin: 'anonymous',
      fetchpriority: 'high',
    });
    appendLink({
      rel: 'preload',
      href: skwasmBase + '.wasm',
      as: 'fetch',
      crossorigin: 'anonymous',
      fetchpriority: 'high',
    });
    appendLink({
      rel: 'modulepreload',
      href: assets.mjs,
      crossorigin: 'anonymous',
      fetchpriority: 'high',
    });
    appendLink({
      rel: 'modulepreload',
      href: skwasmBase + '.js',
      crossorigin: 'anonymous',
      fetchpriority: 'high',
    });
    return;
  }

  if (assets.js) {
    appendLink({
      rel: 'preload',
      href: assets.js,
      as: 'script',
      fetchpriority: 'high',
    });
  }
  var canvasKitWasm =
    hasImageCodecs && hasChromiumBreakIterators
      ? 'canvaskit/chromium/canvaskit.wasm'
      : 'canvaskit/canvaskit.wasm';
  appendLink({
    rel: 'preload',
    href: canvasKitWasm,
    as: 'fetch',
    crossorigin: 'anonymous',
  });
})();
