import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const BOOT_PRELOAD_PATH = path.resolve(__dirname, 'boot_preload.js');
const BOOT_FONT_PATH = path.resolve(__dirname, 'boot_font.js');

function runBootPreload({
  metaContent = null,
  vendor = 'Google Inc.',
  userAgent = 'Mozilla/5.0 Chrome/135.0.0.0',
  hasWasmGC = true,
  hasWebGL = true,
  hasImageDecoder = true,
  hasChromiumBreakIterators = true,
} = {}) {
  const appended = [];
  const head = {
    appendChild(el) {
      appended.push(el);
    },
  };
  const sandbox = {
    Uint8Array,
    WebAssembly: hasWasmGC
      ? { validate: () => true }
      : { validate: () => false },
    navigator: { vendor, userAgent },
    document: {
      head,
      querySelector(sel) {
        if (sel === 'meta[name="app-boot-assets"]' && metaContent !== null) {
          return { getAttribute: (name) => (name === 'content' ? metaContent : null) };
        }
        return null;
      },
      createElement(tag) {
        const attrs = {};
        return {
          tagName: tag.toUpperCase(),
          setAttribute(k, v) {
            attrs[k] = String(v);
          },
          getAttribute(k) {
            return attrs[k];
          },
          attrs,
        };
      },
    },
    ...(hasImageDecoder ? { ImageDecoder: function ImageDecoder() {} } : {}),
    Intl: hasChromiumBreakIterators
      ? { v8BreakIterator: function v8BreakIterator() {}, Segmenter: function Segmenter() {} }
      : {},
  };
  sandbox.document.createElement = ((orig) => (tag) => {
    if (tag === 'canvas') {
      return {
        getContext(type) {
          return hasWebGL && (type === 'webgl2' || type === 'webgl') ? {} : null;
        },
      };
    }
    return orig(tag);
  })(sandbox.document.createElement);

  vm.runInNewContext(fs.readFileSync(BOOT_PRELOAD_PATH, 'utf8'), sandbox, {
    filename: BOOT_PRELOAD_PATH,
  });
  return appended.map((el) => el.attrs);
}

describe('web/boot_preload.js engine-aware preloads', () => {
  const fullAssets = JSON.stringify({
    js: 'main.aaa111222333.dart.js',
    wasm: 'main.bbb444555666.dart.wasm',
    mjs: 'main.ccc777888999.dart.mjs',
  });

  test('Blink + WasmGC + WebGL preloads .wasm/.mjs/skwasm and skips main.*.dart.js', () => {
    const links = runBootPreload({ metaContent: fullAssets });
    const hrefs = links.map((l) => l.href);
    assert.deepEqual(hrefs, [
      'main.bbb444555666.dart.wasm',
      'canvaskit/skwasm.wasm',
      'main.ccc777888999.dart.mjs',
      'canvaskit/skwasm.js',
    ]);
    assert.equal(links[0].rel, 'preload');
    assert.equal(links[0].as, 'fetch');
    assert.equal(links[0].fetchpriority, 'high');
    assert.equal(links[2].rel, 'modulepreload');
    assert.equal(hrefs.includes('main.aaa111222333.dart.js'), false);
  });

  test('Blink + WasmGC without ImageDecoder/break iterators selects skwasm_heavy', () => {
    const links = runBootPreload({
      metaContent: fullAssets,
      hasImageCodecs: false,
      hasImageDecoder: false,
      hasChromiumBreakIterators: false,
    });
    const hrefs = links.map((l) => l.href);
    assert.deepEqual(hrefs, [
      'main.bbb444555666.dart.wasm',
      'canvaskit/skwasm_heavy.wasm',
      'main.ccc777888999.dart.mjs',
      'canvaskit/skwasm_heavy.js',
    ]);
  });

  test('WebKit/Safari fallback preloads main.*.dart.js and canvaskit.wasm without .wasm app bundle', () => {
    const links = runBootPreload({
      metaContent: fullAssets,
      vendor: 'Apple Computer, Inc.',
      userAgent: 'Mozilla/5.0 Version/18.0 Safari/605.1.15',
      hasImageDecoder: false,
      hasChromiumBreakIterators: false,
    });
    const hrefs = links.map((l) => l.href);
    assert.deepEqual(hrefs, [
      'main.aaa111222333.dart.js',
      'canvaskit/canvaskit.wasm',
    ]);
    assert.equal(links[0].rel, 'preload');
    assert.equal(links[0].as, 'script');
    assert.equal(links[0].fetchpriority, 'high');
    assert.equal(hrefs.includes('main.bbb444555666.dart.wasm'), false);
  });

  test('Gecko/Firefox fallback preloads main.*.dart.js and canvaskit.wasm without .wasm app bundle', () => {
    const links = runBootPreload({
      metaContent: fullAssets,
      vendor: '',
      userAgent: 'Mozilla/5.0 Firefox/136.0',
      hasImageDecoder: false,
      hasChromiumBreakIterators: false,
    });
    const hrefs = links.map((l) => l.href);
    assert.deepEqual(hrefs, [
      'main.aaa111222333.dart.js',
      'canvaskit/canvaskit.wasm',
    ]);
  });

  test('JS-only build metadata never preloads missing .wasm files even on Blink', () => {
    const links = runBootPreload({
      metaContent: JSON.stringify({ js: 'main.aaa111222333.dart.js' }),
    });
    const hrefs = links.map((l) => l.href);
    assert.deepEqual(hrefs, [
      'main.aaa111222333.dart.js',
      'canvaskit/chromium/canvaskit.wasm',
    ]);
  });

  test('missing or invalid meta tag is a harmless no-op', () => {
    assert.deepEqual(runBootPreload({ metaContent: null }), []);
    assert.deepEqual(runBootPreload({ metaContent: '{bad-json' }), []);
  });
});

describe('web/boot_font.js parallel single-fetch handoff', () => {
  test('fetches Lalezar and IBMPlexSansArabic once each and restores window.fetch after both hand off', async () => {
    const netCalls = [];
    const loadedFaces = [];
    const baseURI = 'https://maximos-domadios-church.web.app/';
    const origFetch = async (input) => {
      const url = String(input);
      netCalls.push(url);
      return {
        ok: true,
        status: 200,
        async arrayBuffer() {
          return new Uint8Array([1, 2, 3, 4]).buffer;
        },
      };
    };

    const windowObj = { fetch: origFetch };
    class FakeResponse {
      constructor(body, init) {
        this.body = body;
        this.init = init;
        this.ok = true;
        this.status = init?.status ?? 200;
      }
      async arrayBuffer() {
        return this.body;
      }
    }
    class FakeFontFace {
      constructor(family, source) {
        this.family = family;
        this.source = source;
      }
      async load() {
        loadedFaces.push(this.family);
      }
    }

    const sandbox = {
      URL,
      Map,
      Response: FakeResponse,
      FontFace: FakeFontFace,
      window: windowObj,
      fetch: origFetch,
      document: {
        baseURI,
        fonts: { add() {} },
      },
      setTimeout: () => 0,
    };
    vm.runInNewContext(fs.readFileSync(BOOT_FONT_PATH, 'utf8'), sandbox, {
      filename: BOOT_FONT_PATH,
    });

    assert.equal(netCalls.length, 2);
    assert.ok(netCalls.includes(`${baseURI}assets/assets/fonts/Lalezar-Regular.ttf`));
    assert.ok(netCalls.includes(`${baseURI}assets/assets/fonts/IBMPlexSansArabic-Regular.ttf`));
    assert.notEqual(windowObj.fetch, origFetch);

    // Flutter requests Lalezar -> served from handoff buffer (no extra network call)
    const r1 = await windowObj.fetch('assets/assets/fonts/Lalezar-Regular.ttf');
    assert.equal((await r1.arrayBuffer()).byteLength, 4);
    assert.equal(netCalls.length, 2);
    assert.notEqual(windowObj.fetch, origFetch, 'window.fetch stays hooked until second font is consumed');

    // Flutter requests IBMPlexSansArabic -> served from handoff buffer and restores origFetch
    const r2 = await windowObj.fetch('assets/assets/fonts/IBMPlexSansArabic-Regular.ttf');
    assert.equal((await r2.arrayBuffer()).byteLength, 4);
    assert.equal(netCalls.length, 2);
    assert.equal(windowObj.fetch, origFetch, 'window.fetch must restore once both buffers are consumed');
    assert.deepEqual(loadedFaces, ['Lalezar']);
  });
});
