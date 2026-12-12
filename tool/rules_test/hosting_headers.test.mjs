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

    for (const [assetPath, expectedCacheControl] of cases) {
      const res = await fetchPath(assetPath);
      assert.equal(res.statusCode, 200, `Expected HTTP 200 for ${assetPath}, got ${res.statusCode}`);
      assert.equal(
        res.headers['cache-control'],
        expectedCacheControl,
        `Unexpected Cache-Control for ${assetPath}`,
      );
    }
  });

  test('firebase.json hosting[0].ignore excludes **/*.map so source maps are never published', () => {
    const config = JSON.parse(fs.readFileSync(FIREBASE_JSON_PATH, 'utf8'));
    const appHosting = config.hosting?.[0];
    assert.equal(appHosting?.target, 'app');
    assert.ok(
      Array.isArray(appHosting?.ignore) && appHosting.ignore.includes('**/*.map'),
      'hosting[0].ignore must include "**/*.map"',
    );
  });
});
