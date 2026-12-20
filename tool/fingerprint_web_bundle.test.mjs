import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { execFileSync } from 'node:child_process';
import {
  checkWebBundle,
  DEFAULT_DEFERRED_MODULES,
  DEFAULT_REQUIRED_FONT_FAMILIES,
  DEFAULT_REQUIRED_FONTS,
} from './check_web_bundle.mjs';

const SCRIPT = path.resolve('tool', 'fingerprint_web_bundle.py');
const PYTHON = (() => {
  const candidates = process.platform === 'win32' ? ['py', 'python3', 'python'] : ['python3', 'python'];
  for (const bin of candidates) {
    try {
      execFileSync(bin, ['--version'], { stdio: 'ignore' });
      return bin;
    } catch {
      // try next python binary
    }
  }
  return 'python3';
})();

function createFixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fp-web-bundle-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));

  fs.writeFileSync(
    path.join(dir, 'main.dart.js'),
    'console.log("synthetic main");\n//# sourceMappingURL=main.dart.js.map\n',
  );
  fs.writeFileSync(
    path.join(dir, 'main.dart.js.map'),
    JSON.stringify({
      version: 3,
      sources: ['../../../lib/main.dart', '../../../lib/ui/pages/home_page.dart'],
      mappings: 'AAAA',
    }),
  );

  for (let i = 1; i <= DEFAULT_DEFERRED_MODULES.length; i++) {
    const part = `main.dart.js_${i}.part.js`;
    fs.writeFileSync(
      path.join(dir, part),
      `console.log("chunk ${i}");\n//# sourceMappingURL=${part}.map\n`,
    );
    fs.writeFileSync(
      path.join(dir, `${part}.map`),
      JSON.stringify({
        version: 3,
        sources: [`../../../lib/${DEFAULT_DEFERRED_MODULES[i - 1]}`],
        mappings: 'BBBB',
      }),
    );
  }

  fs.writeFileSync(
    path.join(dir, 'flutter_bootstrap.js'),
    '_flutter.buildConfig = {"engineRevision":"abc","builds":[{"compileTarget":"dart2js","renderer":"canvaskit","mainJsPath":"main.dart.js"}]};\n_flutter.loader.load({});\n',
  );
  fs.writeFileSync(
    path.join(dir, 'index.html'),
    '<!DOCTYPE html><html><head><title>App</title></head><body><script src="flutter_bootstrap.js" async></script></body></html>\n',
  );
  fs.mkdirSync(path.join(dir, 'about', 'priests'), { recursive: true });
  fs.writeFileSync(
    path.join(dir, 'about', 'priests', 'p1.html'),
    '<!DOCTYPE html><html><head><base href="/"><link rel="preload" href="main.deadbeef0000.dart.js" as="script" fetchpriority="high"></head><body><script src="flutter_bootstrap.js" async></script></body></html>\n',
  );

  const fontDir = path.join(dir, 'assets', 'assets', 'fonts');
  fs.mkdirSync(fontDir, { recursive: true });
  const fontBuf = Buffer.alloc(25 * 1024, 0x5a);
  for (const f of DEFAULT_REQUIRED_FONTS) {
    fs.writeFileSync(path.join(fontDir, f), fontBuf);
  }
  fs.writeFileSync(
    path.join(dir, 'assets', 'FontManifest.json'),
    JSON.stringify(
      DEFAULT_REQUIRED_FONT_FAMILIES.map((family) => ({
        family,
        fonts: [{ asset: 'assets/fonts/IBMPlexSansArabic-Regular.ttf' }],
      })),
    ),
  );
  return dir;
}

test('fingerprint_web_bundle.py hashes only main.dart.js + map, rewrites bootstrap, keeps .part.js untouched, is idempotent, and passes checkWebBundle', (t) => {
  const dir = createFixture(t);

  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });

  const entries = fs.readdirSync(dir);
  const mainFiles = entries.filter((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));
  assert.equal(mainFiles.length, 1, `expected one hashed main.<12hex>.dart.js, got ${entries}`);
  const hashedMain = mainFiles[0];
  const hashedMap = `${hashedMain}.map`;

  assert.equal(fs.existsSync(path.join(dir, 'main.dart.js')), false, 'unhashed main.dart.js removed');
  assert.equal(fs.existsSync(path.join(dir, 'main.dart.js.map')), false, 'unhashed main.dart.js.map removed');
  assert.equal(fs.existsSync(path.join(dir, hashedMap)), true, 'hashed map exists');

  const mainContent = fs.readFileSync(path.join(dir, hashedMain), 'utf8');
  assert.ok(mainContent.includes(`//# sourceMappingURL=${hashedMap}`), 'sourceMappingURL updated');
  assert.equal(mainContent.includes('//# sourceMappingURL=main.dart.js.map'), false);

  const bootstrap = fs.readFileSync(path.join(dir, 'flutter_bootstrap.js'), 'utf8');
  assert.ok(bootstrap.includes(`"mainJsPath":"${hashedMain}"`), 'flutter_bootstrap.js updated');

  const expectedMeta = `<meta name="app-boot-assets" content='{"js":"${hashedMain}"}'>`;
  const indexHtml = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  assert.ok(indexHtml.includes(`${expectedMeta}</head>`), 'index.html records fingerprinted main.dart.js in app-boot-assets meta');
  assert.equal(indexHtml.includes('rel="preload" href="main.'), false, 'legacy main preload tag omitted');
  const routeHtml = fs.readFileSync(path.join(dir, 'about', 'priests', 'p1.html'), 'utf8');
  assert.ok(routeHtml.includes(expectedMeta), 'nested route HTML shell writes app-boot-assets meta');
  assert.equal(routeHtml.includes('main.deadbeef0000.dart.js'), false);

  // Every .part.js and .part.js.map stays at its original filename.
  for (let i = 1; i <= DEFAULT_DEFERRED_MODULES.length; i++) {
    assert.equal(fs.existsSync(path.join(dir, `main.dart.js_${i}.part.js`)), true);
    assert.equal(fs.existsSync(path.join(dir, `main.dart.js_${i}.part.js.map`)), true);
  }

  // Idempotent on second run.
  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });
  const entriesAfterSecond = fs.readdirSync(dir);
  assert.deepEqual(entriesAfterSecond.sort(), entries.sort());

  // check_web_bundle accepts the fingerprinted bundle.
  const bundleCheck = checkWebBundle(dir, {
    maxGzipBytes: 50000,
    minPartCount: 6,
    minFontBytes: 20480,
  });
  assert.equal(bundleCheck.success, true, bundleCheck.errors.join('; '));
});

test('fingerprint_web_bundle.py fingerprints optional main.dart.wasm and main.dart.mjs alongside main.dart.js', (t) => {
  const dir = createFixture(t);
  const wasmBytes = Buffer.from([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]);
  fs.writeFileSync(path.join(dir, 'main.dart.wasm'), wasmBytes);
  fs.writeFileSync(path.join(dir, 'main.dart.wasm.map'), '{"version":3}');
  fs.writeFileSync(
    path.join(dir, 'main.dart.mjs'),
    'export function instantiate() {}\n//# sourceMappingURL=main.dart.mjs.map\n',
  );
  fs.writeFileSync(path.join(dir, 'main.dart.mjs.map'), '{"version":3}');
  fs.writeFileSync(path.join(dir, 'main.deadbeef0000.dart.wasm'), 'stale');
  fs.writeFileSync(path.join(dir, 'main.deadbeef0000.dart.mjs'), 'stale');
  fs.writeFileSync(
    path.join(dir, 'flutter_bootstrap.js'),
    '_flutter.buildConfig = {"engineRevision":"abc","builds":[{"compileTarget":"dart2wasm","renderer":"skwasm","mainWasmPath":"main.dart.wasm","jsSupportRuntimePath":"main.dart.mjs"},{"compileTarget":"dart2js","renderer":"canvaskit","mainJsPath":"main.dart.js"}]};\n',
  );

  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });

  const entries = fs.readdirSync(dir);
  const hashedJs = entries.find((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));
  const hashedWasm = entries.find((f) => /^main\.[0-9a-f]{12}\.dart\.wasm$/.test(f));
  const hashedMjs = entries.find((f) => /^main\.[0-9a-f]{12}\.dart\.mjs$/.test(f));
  assert.ok(hashedJs && hashedWasm && hashedMjs, `missing hashed outputs: ${entries}`);
  assert.equal(fs.existsSync(path.join(dir, 'main.dart.wasm')), false);
  assert.equal(fs.existsSync(path.join(dir, 'main.dart.mjs')), false);
  assert.equal(fs.existsSync(path.join(dir, 'main.deadbeef0000.dart.wasm')), false);
  assert.equal(fs.existsSync(path.join(dir, 'main.deadbeef0000.dart.mjs')), false);
  assert.deepEqual(fs.readFileSync(path.join(dir, hashedWasm)), wasmBytes, 'wasm bytes must not be modified');
  assert.equal(fs.existsSync(path.join(dir, `${hashedWasm}.map`)), true);
  assert.ok(
    fs.readFileSync(path.join(dir, hashedMjs), 'utf8').includes(`//# sourceMappingURL=${hashedMjs}.map`),
  );

  const bootstrap = fs.readFileSync(path.join(dir, 'flutter_bootstrap.js'), 'utf8');
  assert.ok(bootstrap.includes(`"mainWasmPath":"${hashedWasm}"`));
  assert.ok(bootstrap.includes(`"jsSupportRuntimePath":"${hashedMjs}"`));
  assert.ok(bootstrap.includes(`"mainJsPath":"${hashedJs}"`));

  const expectedMeta = `<meta name="app-boot-assets" content='{"js":"${hashedJs}","wasm":"${hashedWasm}","mjs":"${hashedMjs}"}'>`;
  const indexHtml = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  assert.ok(indexHtml.includes(`${expectedMeta}</head>`), 'index.html lists js, wasm, and mjs in app-boot-assets meta');

  // Idempotent on second run.
  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });
  assert.deepEqual(fs.readdirSync(dir).sort(), entries.sort());
  assert.equal(fs.readFileSync(path.join(dir, 'index.html'), 'utf8'), indexHtml);
});

test('fingerprint_web_bundle.py cleans stale hashed files on an uncleaned rebuild directory', (t) => {
  const dir = createFixture(t);
  fs.writeFileSync(path.join(dir, 'main.deadbeef0000.dart.js'), 'stale');
  fs.writeFileSync(path.join(dir, 'main.deadbeef0000.dart.js.map'), '{}');

  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });

  assert.equal(fs.existsSync(path.join(dir, 'main.deadbeef0000.dart.js')), false);
  assert.equal(fs.existsSync(path.join(dir, 'main.deadbeef0000.dart.js.map')), false);
  const hashed = fs.readdirSync(dir).filter((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));
  assert.equal(hashed.length, 1);
});

test('fingerprint_web_bundle.py exits non-zero and leaves main.dart.js intact on error conditions', (t) => {
  // 1. Missing directory.
  const missingDir = path.join(os.tmpdir(), `nonexistent-fp-${Date.now()}`);
  assert.throws(() => execFileSync(PYTHON, [SCRIPT, missingDir], { stdio: 'pipe' }));

  // 2. Missing main.dart.js.
  const noMain = createFixture(t);
  fs.unlinkSync(path.join(noMain, 'main.dart.js'));
  assert.throws(() => execFileSync(PYTHON, [SCRIPT, noMain], { stdio: 'pipe' }));

  // 3. Multiple ambiguous hashed main bundles.
  const multiMain = createFixture(t);
  fs.unlinkSync(path.join(multiMain, 'main.dart.js'));
  fs.writeFileSync(path.join(multiMain, 'main.0123456789ab.dart.js'), 'a');
  fs.writeFileSync(path.join(multiMain, 'main.fedcba987654.dart.js'), 'b');
  assert.throws(() => execFileSync(PYTHON, [SCRIPT, multiMain], { stdio: 'pipe' }));

  // 4. Missing flutter_bootstrap.js leaves main.dart.js and .map untouched (atomic failure).
  const noBootstrap = createFixture(t);
  fs.unlinkSync(path.join(noBootstrap, 'flutter_bootstrap.js'));
  assert.throws(() => execFileSync(PYTHON, [SCRIPT, noBootstrap], { stdio: 'pipe' }));
  assert.equal(fs.existsSync(path.join(noBootstrap, 'main.dart.js')), true);
  assert.equal(fs.existsSync(path.join(noBootstrap, 'main.dart.js.map')), true);

  // 5. Malformed flutter_bootstrap.js leaves main.dart.js untouched.
  const badBootstrap = createFixture(t);
  fs.writeFileSync(path.join(badBootstrap, 'flutter_bootstrap.js'), 'console.log("no buildConfig");');
  assert.throws(() => execFileSync(PYTHON, [SCRIPT, badBootstrap], { stdio: 'pipe' }));
  assert.equal(fs.existsSync(path.join(badBootstrap, 'main.dart.js')), true);
});

test('fingerprint_web_bundle.py hashes post-Sentry-injection bytes and preserves debugId comments and map metadata', (t) => {
  const uninjectedDir = createFixture(t);
  execFileSync(PYTHON, [SCRIPT, uninjectedDir], { stdio: 'pipe' });
  const uninjectedMain = fs
    .readdirSync(uninjectedDir)
    .find((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));

  const debugId = '12345678-9abc-4def-8123-456789abcdef';
  const sentrySnippet = `!function(){try{var e="undefined"!=typeof window?window:globalThis,n=(new e.Error).stack;n&&(e._sentryDebugIds=e._sentryDebugIds||{},e._sentryDebugIds[n]="${debugId}",e._sentryDebugIdIdentifier="sentry-dbid-${debugId}")}catch(e){}}();`;
  const debugIdComment = `//# debugId=${debugId}`;

  const injectedDir = createFixture(t);
  fs.writeFileSync(
    path.join(injectedDir, 'main.dart.js'),
    `${sentrySnippet}\nconsole.log("synthetic main");\n//# sourceMappingURL=main.dart.js.map\n${debugIdComment}\n`,
  );
  const mapPath = path.join(injectedDir, 'main.dart.js.map');
  const mapJson = JSON.parse(fs.readFileSync(mapPath, 'utf8'));
  mapJson.debugId = debugId;
  fs.writeFileSync(mapPath, JSON.stringify(mapJson));

  execFileSync(PYTHON, [SCRIPT, injectedDir], { stdio: 'pipe' });

  const injectedMain = fs
    .readdirSync(injectedDir)
    .find((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));
  assert.ok(injectedMain, 'expected fingerprinted main.<12hex>.dart.js');
  assert.notEqual(
    injectedMain,
    uninjectedMain,
    'post-injection bundle must produce a different content hash than un-injected bytes',
  );

  const injectedMap = `${injectedMain}.map`;
  const mainContent = fs.readFileSync(path.join(injectedDir, injectedMain), 'utf8');
  assert.ok(mainContent.includes(`//# sourceMappingURL=${injectedMap}`), 'sourceMappingURL updated to hashed map');
  assert.equal(mainContent.includes('//# sourceMappingURL=main.dart.js.map'), false);
  assert.ok(mainContent.includes(sentrySnippet), 'Sentry debug ID snippet preserved verbatim');
  assert.ok(mainContent.includes(debugIdComment), 'trailing //# debugId= comment preserved verbatim');

  const parsedMap = JSON.parse(fs.readFileSync(path.join(injectedDir, injectedMap), 'utf8'));
  assert.equal(parsedMap.debugId, debugId, 'debugId preserved in hashed sourcemap');

  const bootstrap = fs.readFileSync(path.join(injectedDir, 'flutter_bootstrap.js'), 'utf8');
  assert.ok(bootstrap.includes(`"mainJsPath":"${injectedMain}"`), 'flutter_bootstrap.js references post-injection hash');
});

test('fingerprint_web_bundle.py inserts app-boot-assets meta before boot_preload.js, repairs misplaced tags, and stays idempotent', (t) => {
  const dir = createFixture(t);
  const indexPath = path.join(dir, 'index.html');
  fs.writeFileSync(
    indexPath,
    '<!DOCTYPE html><html><head>\n  <script src="boot_preload.js"></script>\n  <title>App</title>\n<meta name="app-boot-assets" content=\'{"js":"main.deadbeef0000.dart.js"}\'></head><body><script src="flutter_bootstrap.js" async></script></body></html>\n',
  );

  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });

  const hashedMain = fs
    .readdirSync(dir)
    .find((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));
  assert.ok(hashedMain, 'expected hashed main bundle');
  const expectedMeta = `<meta name="app-boot-assets" content='{"js":"${hashedMain}"}'>`;

  const updated = fs.readFileSync(indexPath, 'utf8');
  const metaMatches = updated.match(/<meta\s+name="app-boot-assets"\s+content='[^']*'>/g) ?? [];
  assert.equal(metaMatches.length, 1, 'expected exactly one app-boot-assets meta tag');
  assert.equal(updated.includes('main.deadbeef0000.dart.js'), false, 'stale meta tag removed');
  assert.ok(updated.includes(expectedMeta), 'expected updated app-boot-assets meta tag');
  const metaIdx = updated.indexOf(expectedMeta);
  const preloadIdx = updated.indexOf('<script src="boot_preload.js"></script>');
  assert.ok(metaIdx >= 0 && preloadIdx > metaIdx, 'app-boot-assets meta must appear strictly before boot_preload.js');

  // Also repair when the current valid meta tag itself sits after boot_preload.js near </head>.
  fs.writeFileSync(
    indexPath,
    `<!DOCTYPE html><html><head>\n  <script src="boot_preload.js"></script>\n  <title>App</title>\n${expectedMeta}</head><body><script src="flutter_bootstrap.js" async></script></body></html>\n`,
  );
  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });
  const repaired = fs.readFileSync(indexPath, 'utf8');
  const repairedMatches = repaired.match(/<meta\s+name="app-boot-assets"\s+content='[^']*'>/g) ?? [];
  assert.equal(repairedMatches.length, 1, 'expected single repaired meta tag');
  assert.ok(
    repaired.indexOf(expectedMeta) < repaired.indexOf('<script src="boot_preload.js"></script>'),
    'repaired meta tag must precede boot_preload.js',
  );

  // Idempotent on second run.
  execFileSync(PYTHON, [SCRIPT, dir], { stdio: 'pipe' });
  assert.equal(fs.readFileSync(indexPath, 'utf8'), repaired);
});

test('fingerprint_web_bundle.py rejects CLI paths outside build/ and temp directory', () => {
  const resolveIfExists = (p) => (fs.existsSync(p) ? fs.realpathSync(p) : path.resolve(p));
  const normalizeForCompare = (p) => (process.platform === 'win32' ? p.toLowerCase() : p);
  const isInside = (target, root) => {
    const normTarget = normalizeForCompare(target);
    const normRoot = normalizeForCompare(root);
    return (
      normTarget === normRoot ||
      normTarget.startsWith(normRoot.endsWith(path.sep) ? normRoot : normRoot + path.sep)
    );
  };
  const buildRoot = resolveIfExists(path.resolve('build'));
  const tmpRoot = resolveIfExists(os.tmpdir());
  const outsidePath = path.resolve(path.parse(process.cwd()).root, 'church-portal-outside-build-test');
  assert.equal(isInside(outsidePath, buildRoot), false, 'test path must be outside build/');
  assert.equal(isInside(outsidePath, tmpRoot), false, 'test path must be outside tmpdir');
  assert.throws(
    () => execFileSync(PYTHON, [SCRIPT, outsidePath], { stdio: 'pipe' }),
    /inside build\/ or temp directory/,
  );
});
