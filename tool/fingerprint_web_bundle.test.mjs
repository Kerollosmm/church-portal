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

  execFileSync('python3', [SCRIPT, dir], { stdio: 'pipe' });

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

  const expectedPreload = `<link rel="preload" href="${hashedMain}" as="script" fetchpriority="high">`;
  const indexHtml = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  assert.ok(indexHtml.includes(`${expectedPreload}</head>`), 'index.html preloads fingerprinted main.dart.js');
  const routeHtml = fs.readFileSync(path.join(dir, 'about', 'priests', 'p1.html'), 'utf8');
  assert.ok(routeHtml.includes(expectedPreload), 'nested route HTML shell replaces stale main preload');
  assert.equal(routeHtml.includes('main.deadbeef0000.dart.js'), false);

  // Every .part.js and .part.js.map stays at its original filename.
  for (let i = 1; i <= DEFAULT_DEFERRED_MODULES.length; i++) {
    assert.equal(fs.existsSync(path.join(dir, `main.dart.js_${i}.part.js`)), true);
    assert.equal(fs.existsSync(path.join(dir, `main.dart.js_${i}.part.js.map`)), true);
  }

  // Idempotent on second run.
  execFileSync('python3', [SCRIPT, dir], { stdio: 'pipe' });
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

test('fingerprint_web_bundle.py cleans stale hashed files on an uncleaned rebuild directory', (t) => {
  const dir = createFixture(t);
  fs.writeFileSync(path.join(dir, 'main.deadbeef0000.dart.js'), 'stale');
  fs.writeFileSync(path.join(dir, 'main.deadbeef0000.dart.js.map'), '{}');

  execFileSync('python3', [SCRIPT, dir], { stdio: 'pipe' });

  assert.equal(fs.existsSync(path.join(dir, 'main.deadbeef0000.dart.js')), false);
  assert.equal(fs.existsSync(path.join(dir, 'main.deadbeef0000.dart.js.map')), false);
  const hashed = fs.readdirSync(dir).filter((f) => /^main\.[0-9a-f]{12}\.dart\.js$/.test(f));
  assert.equal(hashed.length, 1);
});

test('fingerprint_web_bundle.py exits non-zero and leaves main.dart.js intact on error conditions', (t) => {
  // 1. Missing directory.
  const missingDir = path.join(os.tmpdir(), `nonexistent-fp-${Date.now()}`);
  assert.throws(() => execFileSync('python3', [SCRIPT, missingDir], { stdio: 'pipe' }));

  // 2. Missing main.dart.js.
  const noMain = createFixture(t);
  fs.unlinkSync(path.join(noMain, 'main.dart.js'));
  assert.throws(() => execFileSync('python3', [SCRIPT, noMain], { stdio: 'pipe' }));

  // 3. Multiple ambiguous hashed main bundles.
  const multiMain = createFixture(t);
  fs.unlinkSync(path.join(multiMain, 'main.dart.js'));
  fs.writeFileSync(path.join(multiMain, 'main.0123456789ab.dart.js'), 'a');
  fs.writeFileSync(path.join(multiMain, 'main.fedcba987654.dart.js'), 'b');
  assert.throws(() => execFileSync('python3', [SCRIPT, multiMain], { stdio: 'pipe' }));

  // 4. Missing flutter_bootstrap.js leaves main.dart.js and .map untouched (atomic failure).
  const noBootstrap = createFixture(t);
  fs.unlinkSync(path.join(noBootstrap, 'flutter_bootstrap.js'));
  assert.throws(() => execFileSync('python3', [SCRIPT, noBootstrap], { stdio: 'pipe' }));
  assert.equal(fs.existsSync(path.join(noBootstrap, 'main.dart.js')), true);
  assert.equal(fs.existsSync(path.join(noBootstrap, 'main.dart.js.map')), true);

  // 5. Malformed flutter_bootstrap.js leaves main.dart.js untouched.
  const badBootstrap = createFixture(t);
  fs.writeFileSync(path.join(badBootstrap, 'flutter_bootstrap.js'), 'console.log("no buildConfig");');
  assert.throws(() => execFileSync('python3', [SCRIPT, badBootstrap], { stdio: 'pipe' }));
  assert.equal(fs.existsSync(path.join(badBootstrap, 'main.dart.js')), true);
});

test('fingerprint_web_bundle.py hashes post-Sentry-injection bytes and preserves debugId comments and map metadata', (t) => {
  const uninjectedDir = createFixture(t);
  execFileSync('python3', [SCRIPT, uninjectedDir], { stdio: 'pipe' });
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

  execFileSync('python3', [SCRIPT, injectedDir], { stdio: 'pipe' });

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
