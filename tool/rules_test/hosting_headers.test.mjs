import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const FIREBASE_JSON_PATH = path.resolve(__dirname, '../../firebase.json');

const HOSTING_HOST = process.env.FIREBASE_HOSTING_EMULATOR_HOST || '127.0.0.1:5000';

function fetchPath(urlPath) {
  return new Promise((resolve, reject) => {
    const [host, portStr] = HOSTING_HOST.split(':');
    const req = http.request(
      {
        hostname: host,
        port: Number(portStr || 5000),
        path: urlPath,
        method: 'GET',
      },
      (res) => {
        let body = '';
        res.setEncoding('utf8');
        res.on('data', (chunk) => {
          body += chunk;
        });
        res.on('end', () => {
          resolve({
            statusCode: res.statusCode,
            headers: res.headers,
            body,
          });
        });
      },
    );
    req.on('error', reject);
    req.end();
  });
}

async function assertCacheControlCases(cases) {
  for (const [assetPath, expectedCacheControl] of cases) {
    const res = await fetchPath(assetPath);
    assert.equal(res.statusCode, 200, `Expected HTTP 200 for ${assetPath}, got ${res.statusCode}`);
    assert.equal(
      res.headers['cache-control'],
      expectedCacheControl,
      `Unexpected Cache-Control for ${assetPath}`,
    );
  }
}

function collectRootBundleCases(buildDir) {
  const rootEntries = fs.readdirSync(buildDir);
  const patterns = [
    /^main\.[0-9a-f]{12}\.dart\.js$/,
    /^main\.[0-9a-f]{12}\.dart\.mjs$/,
    /^main\.[0-9a-f]{12}\.dart\.wasm$/,
  ];
  const cases = patterns
    .map((re) => rootEntries.find((f) => re.test(f)))
    .filter(Boolean)
    .map((match) => [`/${match}`, 'public, max-age=31536000, immutable']);
  const partMatch = rootEntries.find((f) => /^main\.dart\.js_\d+\.part\.js$/.test(f));
  if (partMatch) cases.push([`/${partMatch}`, 'no-cache']);
  return cases;
}

function collectIconFontCases(buildDir) {
  const fontsDir = path.join(buildDir, 'assets', 'fonts');
  if (!fs.existsSync(fontsDir)) return [];
  const iconFont = fs.readdirSync(fontsDir).find((f) => /^MaterialIcons-Regular\.[0-9a-f]{12}\.otf$/.test(f));
  return iconFont ? [[`/assets/fonts/${iconFont}`, 'public, max-age=31536000, immutable']] : [];
}

function collectCanvaskitCases(buildDir) {
  const canvaskitDir = path.join(buildDir, 'canvaskit');
  if (!fs.existsSync(canvaskitDir)) return [];
  return ['canvaskit.js', 'canvaskit.wasm', 'skwasm.js', 'skwasm.wasm']
    .filter((name) => fs.existsSync(path.join(canvaskitDir, name)))
    .map((name) => [`/canvaskit/${name}`, 'no-cache']);
}

describe('Firebase Hosting emulator Content-Security-Policy headers', () => {
  test('/ and /admin return non-empty Content-Security-Policy with object-src none and frame-ancestors self', async () => {
    const missingRoutes = [];

    for (const p of ['/', '/admin']) {
      const res = await fetchPath(p);
      assert.equal(res.statusCode, 200, `Expected HTTP 200 for ${p}, got ${res.statusCode}`);

      const csp = res.headers['content-security-policy'];
      const hasHeaderCsp = Boolean(csp && String(csp).trim().length > 0);
      const hasMetaCsp = /<meta[^>]+http-equiv\s*=\s*["']?content-security-policy["']?/i.test(res.body);
      if (!hasHeaderCsp && !hasMetaCsp) {
        missingRoutes.push(p);
      }

      assert.ok(hasHeaderCsp, `${p} must return a non-empty Content-Security-Policy HTTP header`);
      assert.match(csp, /\bobject-src\s+'none'/, `${p} CSP must contain object-src 'none'`);
      assert.match(csp, /\bframe-ancestors\s+'self'/, `${p} CSP must contain frame-ancestors 'self'`);
      assert.match(csp, /\bdefault-src\s+'self'/, `${p} CSP must contain default-src 'self'`);
      assert.match(csp, /\bbase-uri\s+'self'/, `${p} CSP must contain base-uri 'self'`);
      assert.match(csp, /\bscript-src\b[^;]*'wasm-unsafe-eval'/, `${p} CSP script-src must allow wasm-unsafe-eval`);
      assert.match(csp, /\bconnect-src\b[^;]*https:\/\/\*\.workers\.dev/, `${p} CSP connect-src must allow https://*.workers.dev`);
      assert.doesNotMatch(csp, /\bscript-src\b[^;]*'unsafe-inline'/, `${p} CSP script-src must not allow unsafe-inline`);
      assert.doesNotMatch(csp, /\bscript-src\b[^;]*'unsafe-eval'/, `${p} CSP script-src must not allow unsafe-eval`);
      assert.equal(res.headers['cross-origin-opener-policy'], 'same-origin', `${p} COOP must be same-origin`);
      assert.equal(res.headers['cross-origin-embedder-policy'], 'credentialless', `${p} COEP must be credentialless`);
    }

    assert.deepEqual(missingRoutes, [], `Routes missing CSP: ${missingRoutes.join(', ')}`);
  });

  test('static MP4 and bundled Flutter JSON/manifest assets return expected Cache-Control headers', async () => {
    const cases = [
      ['/assets/assets/video/hero_clouds.mp4', 'public, max-age=604800'],
      ['/assets/assets/verses/daily_verses.json', 'public, max-age=86400, stale-while-revalidate=604800'],
      ['/assets/assets/seed/seed.json', 'public, max-age=86400, stale-while-revalidate=604800'],
      ['/assets/AssetManifest.bin', 'public, max-age=86400, stale-while-revalidate=604800'],
      ['/assets/AssetManifest.bin.json', 'public, max-age=86400, stale-while-revalidate=604800'],
      ['/assets/FontManifest.json', 'no-cache'],
      ['/version.json', 'no-cache, max-age=0, must-revalidate'],
    ];

    const buildDir = path.resolve(__dirname, '../../build/web');
    const rootBundleCases = collectRootBundleCases(buildDir);
    const iconFontCases = collectIconFontCases(buildDir);
    const canvaskitCases = collectCanvaskitCases(buildDir);
    if (process.env.HOSTING_TEST_REQUIRE_DYNAMIC_ASSETS === '1') {
      assert.equal(
        rootBundleCases.length,
        4,
        `Expected root bundle cases for js, mjs, wasm, and part.js, got: ${JSON.stringify(rootBundleCases)}`,
      );
      assert.ok(
        iconFontCases.length >= 1,
        `Expected at least 1 fingerprinted icon font case, got: ${JSON.stringify(iconFontCases)}`,
      );
      assert.ok(
        canvaskitCases.length >= 4,
        `Expected at least 4 canvaskit/skwasm cases, got: ${JSON.stringify(canvaskitCases)}`,
      );
    }
    await assertCacheControlCases([...cases, ...rootBundleCases, ...iconFontCases, ...canvaskitCases]);
  });

  test('firebase.json hosting[0].ignore excludes **/*.map so source maps are never published', () => {
    const config = JSON.parse(fs.readFileSync(FIREBASE_JSON_PATH, 'utf8'));
    const appHosting = config.hosting?.[0];
    assert.equal(appHosting?.target, 'app');
    assert.ok(
      Array.isArray(appHosting?.ignore) && appHosting.ignore.includes('**/*.map'),
      'hosting[0].ignore must include "**/*.map"',
    );
    assert.ok(
      !appHosting.ignore.includes('**/.*'),
      'hosting[0].ignore must not blindly exclude **/.* so .well-known/assetlinks.json deploys',
    );
  });

  test('/.well-known/assetlinks.json returns HTTP 200 application/json with Android App Links statement', async () => {
    const res = await fetchPath('/.well-known/assetlinks.json');
    assert.equal(res.statusCode, 200, `Expected HTTP 200, got ${res.statusCode}`);
    assert.match(
      String(res.headers['content-type'] || ''),
      /application\/json/i,
      'Expected Content-Type: application/json',
    );
    assert.doesNotMatch(res.body, /<html/i, 'assetlinks.json must not be rewritten to index.html');
    const parsed = JSON.parse(res.body);
    assert.ok(Array.isArray(parsed) && parsed.length > 0, 'Expected non-empty JSON array');
    assert.equal(parsed[0]?.target?.package_name, 'com.asafrachurch.church_portal');
    assert.ok(
      Array.isArray(parsed[0]?.relation) &&
        parsed[0].relation.includes('delegate_permission/common.handle_all_urls'),
      'Expected delegate_permission/common.handle_all_urls relation',
    );
    assert.ok(
      Array.isArray(parsed[0]?.target?.sha256_cert_fingerprints) &&
        parsed[0].target.sha256_cert_fingerprints.includes(
          '8E:51:05:11:68:24:6D:44:A6:6D:11:46:2D:32:68:24:30:2A:90:15:76:16:13:D9:93:EE:7D:D2:D0:B9:75:54',
        ),
      'Expected release signing certificate SHA-256 fingerprint',
    );
  });
});
