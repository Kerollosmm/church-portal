import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');
const FIREBASE_JSON_PATH = path.join(REPO_ROOT, 'firebase.json');
const INDEX_HTML_PATH = path.join(__dirname, 'index.html');

function sha256CspHash(text) {
  return `'sha256-${crypto.createHash('sha256').update(text, 'utf8').digest('base64')}'`;
}

function expectedFlutterFireHashes(version) {
  const services = [
    ['firebase_core', `https://www.gstatic.com/firebasejs/${version}/firebase-app.js`],
    ['firebase_firestore', `https://www.gstatic.com/firebasejs/${version}/firebase-firestore-pipelines.js`],
    ['firebase_app_check', `https://www.gstatic.com/firebasejs/${version}/firebase-app-check.js`],
  ];
  const hashes = [];
  for (const [windowVar, url] of services) {
    const tt = `            window.ff_trigger_${windowVar} = async (callback) => {\n              console.debug("Initializing Firebase ${windowVar}");\n              callback(await import("${url}"));\n            };\n          `;
    const noTt = `      window.ff_trigger_${windowVar} = async (callback) => {\n        console.debug("Initializing Firebase ${windowVar}");\n        callback(await import("${url}"));\n      };\n    `;
    hashes.push(sha256CspHash(tt), sha256CspHash(noTt));
  }
  return hashes;
}

function parseCsp(headerValue) {
  const directives = new Map();
  for (const part of headerValue.split(';')) {
    const trimmed = part.trim();
    if (!trimmed) continue;
    const [name, ...values] = trimmed.split(/\s+/);
    directives.set(name.toLowerCase(), values);
  }
  return directives;
}

describe('Firebase Hosting Content-Security-Policy configuration', () => {
  test('firebase.json defines strict Content-Security-Policy under app catch-all ** rule', () => {
    const cfg = JSON.parse(fs.readFileSync(FIREBASE_JSON_PATH, 'utf8'));
    const appTarget = cfg.hosting.find((h) => h.target === 'app');
    assert.ok(appTarget, 'Missing hosting target "app"');

    const catchAll = appTarget.headers.find((h) => h.source === '**');
    assert.ok(catchAll, 'Missing catch-all ** header block');

    const cspHeader = catchAll.headers.find(
      (h) => h.key.toLowerCase() === 'content-security-policy',
    );
    assert.ok(cspHeader && cspHeader.value.trim().length > 0, 'Missing Content-Security-Policy header');

    const directives = parseCsp(cspHeader.value);
    assert.deepEqual(directives.get('default-src'), ["'self'"]);
    assert.deepEqual(directives.get('base-uri'), ["'self'"]);
    assert.deepEqual(directives.get('object-src'), ["'none'"]);
    assert.deepEqual(directives.get('frame-ancestors'), ["'self'"]);

    const scriptSrc = directives.get('script-src') ?? [];
    assert.ok(scriptSrc.includes("'self'"), 'script-src must include self');
    assert.ok(scriptSrc.includes("'wasm-unsafe-eval'"), 'script-src must include wasm-unsafe-eval for CanvasKit');
    assert.ok(!scriptSrc.includes("'unsafe-inline'"), 'script-src must not allow unsafe-inline');
    assert.ok(!scriptSrc.includes("'unsafe-eval'"), 'script-src must not allow unsafe-eval');
    for (const origin of [
      'https://www.gstatic.com',
      'https://www.google.com',
      'https://browser.sentry-cdn.com',
      'https://static.cloudflareinsights.com',
    ]) {
      assert.ok(scriptSrc.includes(origin), `script-src missing ${origin}`);
    }

    const html = fs.readFileSync(INDEX_HTML_PATH, 'utf8');
    const verMatch = html.match(/https:\/\/www\.gstatic\.com\/firebasejs\/([^/]+)\/firebase-app\.js/);
    assert.ok(verMatch, 'Expected pinned firebase-app.js version in web/index.html');
    for (const hash of expectedFlutterFireHashes(verMatch[1])) {
      assert.ok(
        scriptSrc.includes(hash),
        `script-src missing FlutterFire injectSrcScript hash ${hash} for SDK ${verMatch[1]}`,
      );
    }

    const connectSrc = directives.get('connect-src') ?? [];
    for (const origin of [
      'https://maximos-domadios-church.pages.dev',
      'https://maximos-domadios-church.web.app',
      'https://www.gstatic.com',
      'https://fonts.gstatic.com',
      'https://firestore.googleapis.com',
      'https://identitytoolkit.googleapis.com',
      'https://securetoken.googleapis.com',
      'https://firebaseinstallations.googleapis.com',
      'https://fcmregistrations.googleapis.com',
      'https://*.ingest.de.sentry.io',
      'https://cloudflareinsights.com',
      'https://api.katameros.app',
      'https://i.ytimg.com',
      'https://st-takla.org',
    ]) {
      assert.ok(connectSrc.includes(origin), `connect-src missing ${origin}`);
    }
    assert.ok(!connectSrc.includes('https:'), 'connect-src must not allow bare https:');
    assert.ok(!connectSrc.includes('*'), 'connect-src must not allow bare wildcard *');
    assert.ok(
      !connectSrc.some((entry) => entry === 'https://*'),
      'connect-src must not allow https://* wildcard',
    );

    const frameSrc = directives.get('frame-src') ?? [];
    for (const origin of ['https://www.google.com', 'https://maps.google.com']) {
      assert.ok(frameSrc.includes(origin), `frame-src missing ${origin}`);
    }
  });

  test('web/index.html has no inline executable scripts and no inline event handlers', () => {
    const html = fs.readFileSync(INDEX_HTML_PATH, 'utf8');
    const scriptTags = [...html.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/gi)];
    assert.ok(scriptTags.length > 0, 'Expected script tags in web/index.html');

    for (const [, attrs, body] of scriptTags) {
      const isJsonLd = /type\s*=\s*["']application\/ld\+json["']/i.test(attrs);
      if (isJsonLd) continue;
      const hasSrc = /\bsrc\s*=\s*["'][^"']+["']/i.test(attrs);
      assert.ok(hasSrc, `Executable <script${attrs}> must load an external src`);
      assert.equal(body.trim(), '', `External <script${attrs}> must not have inline body`);
    }

    // No inline DOM event handlers (onclick=, onerror=, onload=, etc.)
    const inlineEventHandler = html.match(/\son[a-z]+\s*=\s*["']/i);
    assert.equal(inlineEventHandler, null, `Found forbidden inline event handler: ${inlineEventHandler?.[0]}`);
  });

  test('web/index.html defers boot_splash.js before deferred flutter_bootstrap.js', () => {
    const html = fs.readFileSync(INDEX_HTML_PATH, 'utf8');
    const splashMatch = html.match(/<script\b[^>]*\bsrc=["']boot_splash\.js["'][^>]*><\/script>/i);
    const bootstrapMatch = html.match(/<script\b[^>]*\bsrc=["']flutter_bootstrap\.js["'][^>]*><\/script>/i);
    assert.ok(splashMatch, 'missing boot_splash.js script tag');
    assert.ok(bootstrapMatch, 'missing flutter_bootstrap.js script tag');
    assert.match(splashMatch[0], /\bdefer\b/i, 'boot_splash.js must use defer');
    assert.match(bootstrapMatch[0], /\bdefer\b/i, 'flutter_bootstrap.js must use defer');
    assert.doesNotMatch(bootstrapMatch[0], /\basync\b/i, 'flutter_bootstrap.js must not use async');
    assert.ok(
      html.indexOf(splashMatch[0]) < html.indexOf(bootstrapMatch[0]),
      'boot_splash.js must precede flutter_bootstrap.js',
    );
  });
});
