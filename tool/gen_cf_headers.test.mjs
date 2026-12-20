import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';

import {
  MAX_HEADER_LINE_LENGTH,
  MAX_HEADER_RULES,
  evaluateCloudflareHeaders,
  evaluateFirebaseHeaders,
  generateCloudflareHeaders,
  parseCloudflareHeaders,
  prepareCloudflarePagesAssets,
  readAppHosting,
  resolveCliBuildDir,
} from './gen_cf_headers.mjs';
import { checkCloudflareAssetBudget } from './check_cf_asset_budget.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');
const FIREBASE_JSON_PATH = path.join(REPO_ROOT, 'firebase.json');

const REPRESENTATIVE_PATHS = [
  '/',
  '/index.html',
  '/about',
  '/about/priests',
  '/about/priests/fr-example',
  '/mass-schedule',
  '/church-education',
  '/church-activities',
  '/public-services',
  '/contact',
  '/readings',
  '/readings/2026-12-19',
  '/section',
  '/section/example',
  '/page',
  '/page/example',
  '/notifications',
  '/ask',
  '/search',
  '/admin',
  '/donations',
  '/news',
  '/main.dart.js',
  '/main.abc123def456.dart.js',
  '/main.abc123def456.dart.wasm',
  '/main.abc123def456.dart.mjs',
  '/main.dart.mjs',
  '/main.dart.wasm',
  '/main.dart.js_1.part.js',
  '/main.dart.js_57.part.js',
  '/flutter_bootstrap.js',
  '/flutter_service_worker.js',
  '/version.json',
  '/firebase-messaging-sw.js',
  '/push_client.js',
  '/boot_font.js',
  '/boot_preload.js',
  '/boot_prefs.js',
  '/boot_splash.js',
  '/cf_analytics.js',
  '/pwa_update.js',
  '/flutter.js',
  '/canvaskit/canvaskit.js',
  '/canvaskit/canvaskit.wasm',
  '/canvaskit/skwasm.js',
  '/canvaskit/skwasm.wasm',
  '/canvaskit/chromium/canvaskit.js',
  '/canvaskit/chromium/canvaskit.wasm',
  '/assets/fonts/MaterialIcons-Regular.abc123def456.otf',
  '/assets/assets/verses/daily_verses.json',
  '/assets/assets/seed/seed.json',
  '/assets/AssetManifest.bin',
  '/assets/AssetManifest.bin.json',
  '/assets/FontManifest.json',
  '/assets/assets/video/hero_clouds.mp4',
  '/favicon.png',
  '/icons/Icon-192.png',
  '/manifest.json',
  '/robots.txt',
  '/sitemap.xml',
  '/data/today.json',
  '/data/readings/2026-12-19.json',
  '/.well-known/assetlinks.json',
  '/app/android/version.json',
  '/app/android/church-portal-arm64.apk',
];

function loadFirebase() {
  return JSON.parse(fs.readFileSync(FIREBASE_JSON_PATH, 'utf8'));
}

function headerMap(headers) {
  const out = {};
  for (const [key, value] of Object.entries(headers)) {
    out[key.toLowerCase()] = value;
  }
  return out;
}

describe('CLI build directory', () => {
  test('resolveCliBuildDir keeps the path inside build/', () => {
    assert.equal(
      resolveCliBuildDir(REPO_ROOT, 'build/web'),
      path.join(REPO_ROOT, 'build', 'web'),
    );
    assert.throws(() => resolveCliBuildDir(REPO_ROOT, '../etc'), /inside build/);
    assert.throws(() => resolveCliBuildDir(REPO_ROOT, '/tmp/outside'), /inside build/);
  });
});

describe('Cloudflare Pages project files', () => {
  test('does not add a Pages wrangler config that would collide with wrangler.toml', () => {
    assert.equal(fs.existsSync(path.join(REPO_ROOT, 'wrangler.web.jsonc')), false);
    assert.equal(fs.existsSync(path.join(REPO_ROOT, 'web', '.assetsignore')), false);
    const pushSender = fs.readFileSync(path.join(REPO_ROOT, 'wrangler.toml'), 'utf8');
    assert.match(pushSender, /name = "church-portal-push-sender"/);
  });
});

describe('Cloudflare _headers generator', () => {
  test('emits at most 100 rules, 2,000-char lines, one splat, and no brace globs', () => {
    const generated = generateCloudflareHeaders(loadFirebase());
    const lines = generated.split(/\r?\n/);
    for (const line of lines) {
      assert.ok(
        line.length <= MAX_HEADER_LINE_LENGTH,
        `line exceeds ${MAX_HEADER_LINE_LENGTH} chars: ${line.slice(0, 80)}… (${line.length})`,
      );
    }
    const rules = parseCloudflareHeaders(generated);
    assert.ok(rules.length <= MAX_HEADER_RULES, `rule count ${rules.length} exceeds ${MAX_HEADER_RULES}`);
    assert.ok(rules.length > 0, 'expected generated header rules');
    for (const rule of rules) {
      const splats = [...rule.pattern].filter((ch) => ch === '*').length;
      assert.ok(splats <= 1, `${rule.pattern} has ${splats} splats`);
      assert.doesNotMatch(rule.pattern, /@\(|\{|\}|\(|\)|\|/);
    }
  });

  test('global /* sets security headers and CSP without Cache-Control', () => {
    const generated = generateCloudflareHeaders(loadFirebase());
    const rules = parseCloudflareHeaders(generated);
    const globalRule = rules.find((rule) => rule.pattern === '/*');
    assert.ok(globalRule, 'missing /* rule');
    const names = globalRule.ops
      .filter((op) => op.type === 'set')
      .map((op) => op.name.toLowerCase());
    assert.deepEqual(
      names,
      [
        'x-content-type-options',
        'cross-origin-opener-policy',
        'cross-origin-embedder-policy',
        'referrer-policy',
        'x-frame-options',
        'strict-transport-security',
        'permissions-policy',
        'content-security-policy',
      ],
    );
    assert.equal(
      globalRule.ops.some((op) => op.name.toLowerCase() === 'cache-control'),
      false,
      '/* must not set Cache-Control',
    );
    const hosting = readAppHosting(loadFirebase());
    const firebaseCsp = hosting.headers
      .find((entry) => entry.source === '**')
      .headers.find((header) => header.key === 'Content-Security-Policy').value;
    const generatedCsp = globalRule.ops.find(
      (op) => op.name.toLowerCase() === 'content-security-policy',
    ).value;
    assert.equal(generatedCsp, firebaseCsp);
  });

  test('representative paths keep firebase.json Cache-Control, CSP, and Content-Type', () => {
    const firebase = loadFirebase();
    const hosting = readAppHosting(firebase);
    const generated = generateCloudflareHeaders(firebase);
    const rules = parseCloudflareHeaders(generated);

    for (const urlPath of REPRESENTATIVE_PATHS) {
      const expected = headerMap(evaluateFirebaseHeaders(hosting, urlPath));
      const actual = headerMap(evaluateCloudflareHeaders(rules, urlPath));
      for (const key of [
        'cache-control',
        'content-security-policy',
        'x-content-type-options',
        'cross-origin-opener-policy',
        'cross-origin-embedder-policy',
        'referrer-policy',
        'x-frame-options',
        'strict-transport-security',
        'permissions-policy',
        'content-type',
      ]) {
        if (expected[key] === undefined && key === 'content-type') continue;
        assert.equal(
          actual[key],
          expected[key],
          `${urlPath} ${key}: Cloudflare ${actual[key]} !== Firebase ${expected[key]}`,
        );
      }
      if (actual['cache-control']) {
        assert.equal(
          actual['cache-control'].includes(', public,') ||
            actual['cache-control'].split('max-age=').length > 2,
          false,
          `${urlPath} Cache-Control looks concatenated: ${actual['cache-control']}`,
        );
      }
    }
  });

  test('fingerprinted main bundle and icon font are immutable, COOP/COEP credentialless are set, and canvaskit/boot files revalidate', () => {
    const firebase = loadFirebase();
    const rules = parseCloudflareHeaders(generateCloudflareHeaders(firebase));
    const rootHeaders = evaluateCloudflareHeaders(rules, '/');
    assert.equal(rootHeaders['Cross-Origin-Opener-Policy'], 'same-origin');
    assert.equal(rootHeaders['Cross-Origin-Embedder-Policy'], 'credentialless');
    for (const immutablePath of [
      '/main.abc123def456.dart.js',
      '/main.abc123def456.dart.mjs',
      '/main.abc123def456.dart.wasm',
      '/assets/fonts/MaterialIcons-Regular.abc123def456.otf',
    ]) {
      assert.equal(
        evaluateCloudflareHeaders(rules, immutablePath)['Cache-Control'],
        'public, max-age=31536000, immutable',
        immutablePath,
      );
    }
    for (const noCachePath of [
      '/canvaskit/canvaskit.js',
      '/canvaskit/canvaskit.wasm',
      '/canvaskit/skwasm.js',
      '/canvaskit/skwasm.wasm',
      '/canvaskit/chromium/canvaskit.js',
      '/canvaskit/chromium/canvaskit.wasm',
    ]) {
      assert.equal(
        evaluateCloudflareHeaders(rules, noCachePath)['Cache-Control'],
        'no-cache',
        noCachePath,
      );
    }
    for (const urlPath of [
      '/main.dart.js',
      '/main.dart.mjs',
      '/main.dart.wasm',
      '/main.dart.js_1.part.js',
      '/flutter_bootstrap.js',
      '/firebase-messaging-sw.js',
      '/flutter_service_worker.js',
      '/push_client.js',
      '/boot_font.js',
      '/boot_preload.js',
      '/boot_prefs.js',
      '/boot_splash.js',
      '/cf_analytics.js',
      '/pwa_update.js',
    ]) {
      assert.equal(
        evaluateCloudflareHeaders(rules, urlPath)['Cache-Control'],
        urlPath.startsWith('/main.dart.')
          ? 'no-cache'
          : 'no-cache, max-age=0, must-revalidate',
        urlPath,
      );
    }
    assert.equal(
      evaluateCloudflareHeaders(rules, '/version.json')['Cache-Control'],
      'no-cache, max-age=0, must-revalidate',
    );
    assert.equal(
      evaluateCloudflareHeaders(rules, '/app/android/version.json')['Cache-Control'],
      'no-cache, no-store, must-revalidate',
    );
    assert.equal(
      evaluateCloudflareHeaders(rules, '/data/readings/2026-12-19.json')['Cache-Control'],
      'public, max-age=3600',
    );
    assert.equal(
      evaluateCloudflareHeaders(rules, '/.well-known/assetlinks.json')['Content-Type'],
      'application/json',
    );
  });

  test('prepareCloudflarePagesAssets writes _headers, strips non-public files, and keeps assetlinks', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cf-pages-assets-'));
    try {
      fs.writeFileSync(path.join(tmp, 'index.html'), '<html></html>');
      fs.writeFileSync(path.join(tmp, 'main.dart.js.map'), '{}');
      fs.writeFileSync(path.join(tmp, 'app.test.mjs'), 'export default 1;');
      fs.mkdirSync(path.join(tmp, 'nested'));
      fs.writeFileSync(path.join(tmp, 'nested', 'README.md'), 'nope');
      fs.writeFileSync(path.join(tmp, '.last_build_id'), 'abc');
      fs.mkdirSync(path.join(tmp, '.well-known'));
      fs.writeFileSync(path.join(tmp, '.well-known', 'assetlinks.json'), '[]');
      const result = prepareCloudflarePagesAssets({
        buildDir: tmp,
        firebaseJsonPath: FIREBASE_JSON_PATH,
      });
      assert.equal(fs.existsSync(path.join(tmp, '_headers')), true);
      assert.equal(fs.existsSync(path.join(tmp, 'main.dart.js.map')), false);
      assert.equal(fs.existsSync(path.join(tmp, 'app.test.mjs')), false);
      assert.equal(fs.existsSync(path.join(tmp, 'nested', 'README.md')), false);
      assert.equal(fs.existsSync(path.join(tmp, '.last_build_id')), false);
      assert.equal(fs.existsSync(path.join(tmp, '.well-known', 'assetlinks.json')), true);
      assert.equal(fs.existsSync(path.join(tmp, '404.html')), false);
      assert.deepEqual(result.notFoundPages.sort(), ['app/404.html', 'data/404.html']);
      assert.equal(fs.existsSync(path.join(tmp, 'app', '404.html')), true);
      assert.equal(fs.existsSync(path.join(tmp, 'data', '404.html')), true);
      const rules = parseCloudflareHeaders(fs.readFileSync(path.join(tmp, '_headers'), 'utf8'));
      assert.ok(rules.length <= MAX_HEADER_RULES);
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  });

  test('prepareCloudflarePagesAssets fails when a top-level 404.html would disable SPA fallback', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cf-pages-404-'));
    try {
      fs.writeFileSync(path.join(tmp, 'index.html'), '<html></html>');
      fs.writeFileSync(path.join(tmp, '404.html'), 'missing');
      assert.throws(
        () => prepareCloudflarePagesAssets({
          buildDir: tmp,
          firebaseJsonPath: FIREBASE_JSON_PATH,
        }),
        /404\.html/,
      );
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  });
});

describe('Cloudflare asset budget', () => {
  test('counts files and reports the largest file against Pages limits', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cf-budget-'));
    try {
      fs.writeFileSync(path.join(tmp, 'index.html'), 'hello');
      fs.mkdirSync(path.join(tmp, 'assets'));
      fs.writeFileSync(path.join(tmp, 'assets', 'app.js'), 'abcdef');
      const result = checkCloudflareAssetBudget(tmp, { maxFiles: 20000, maxFileBytes: 25 * 1024 * 1024 });
      assert.equal(result.fileCount, 2);
      assert.equal(result.largestBytes, 6);
      assert.equal(result.largestPath.endsWith(`${path.sep}assets${path.sep}app.js`), true);
      assert.equal(result.ok, true);
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  });
});
