import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const INDEX_HTML_PATH = path.resolve(__dirname, 'index.html');
const TEST_TOKEN = '0123456789abcdef0123456789abcdef';

function readIndexHtml() {
  return fs.readFileSync(INDEX_HTML_PATH, 'utf8');
}

function extractInlineScript(html, id) {
  const escapedId = id.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const match = html.match(new RegExp(`<script\\s+id="${escapedId}"[^>]*>([\\s\\S]*?)<\\/script>`));
  assert.ok(match, `Missing <script id="${id}"> in web/index.html`);
  return match[1];
}

function createFakeElement(tagName) {
  const attrs = new Map();
  return {
    tagName: tagName.toUpperCase(),
    defer: false,
    src: '',
    setAttribute(name, value) {
      attrs.set(name, String(value));
    },
    getAttribute(name) {
      return attrs.has(name) ? attrs.get(name) : null;
    },
    hasAttribute(name) {
      return attrs.has(name);
    },
  };
}

function createDomSandbox({ hostname, pathname = '/', hash = '', readyState = 'complete', token = TEST_TOKEN }) {
  const appended = [];
  const listeners = new Map();
  const body = {
    appendChild(el) {
      appended.push(el);
      return el;
    },
  };
  const document = {
    readyState,
    cookie: '',
    body,
    head: body,
    documentElement: body,
    createElement(tag) {
      return createFakeElement(tag);
    },
    getElementById(id) {
      return appended.find((el) => el.id === id) ?? null;
    },
  };
  const window = {
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
  };
  const context = {
    window,
    document,
    location: { hostname, pathname, hash },
    JSON,
  };
  const rawScript = extractInlineScript(readIndexHtml(), 'cf-web-analytics');
  const scriptSource = rawScript.split('__CF_WEB_ANALYTICS_TOKEN__').join(token);
  vm.runInNewContext(scriptSource, context);

  return {
    appended,
    document,
    fireLoad() {
      for (const fn of listeners.get('load') ?? []) fn();
    },
  };
}

function runSplashErrorListener(target) {
  const html = readIndexHtml();
  const match = html.match(/window\.addEventListener\(\s*'error'\s*,\s*(function\s*\([^)]*\)\s*\{[\s\S]*?\})\s*,\s*true\s*\);/);
  assert.ok(match, 'Missing capture-phase script error listener in web/index.html');
  let failedCalls = 0;
  const context = {
    splashFailed() {
      failedCalls += 1;
    },
  };
  const listener = vm.runInNewContext(`(${match[1]})`, context);
  listener({ target });
  return failedCalls;
}

describe('web/index.html Cloudflare Web Analytics guard', () => {
  test('commits placeholder token without fake token and marks optional script error guard', () => {
    const html = readIndexHtml();
    assert.ok(html.includes('id="cf-web-analytics"'));
    assert.ok(html.includes('__CF_WEB_ANALYTICS_TOKEN__'));
    assert.ok(html.includes('data-optional'));
  });

  test('defers beacon until window load on production host and sets zero cookies', () => {
    const sim = createDomSandbox({
      hostname: 'maximos-domadios-church.web.app',
      pathname: '/',
      readyState: 'interactive',
    });
    assert.equal(sim.appended.length, 0, 'must not inject synchronously before window load');

    sim.fireLoad();
    assert.equal(sim.appended.length, 1);
    const beacon = sim.appended[0];
    assert.equal(beacon.defer, true);
    assert.equal(beacon.getAttribute('fetchpriority'), 'low');
    assert.equal(beacon.src, 'https://static.cloudflareinsights.com/beacon.min.js');
    assert.equal(beacon.getAttribute('data-cf-beacon'), JSON.stringify({ token: TEST_TOKEN }));
    assert.equal(beacon.getAttribute('data-optional'), '1');
    assert.equal(sim.document.cookie, '');
  });

  test('injects on canonical web.app host for subpath when document is already complete', () => {
    const sim = createDomSandbox({
      hostname: 'maximos-domadios-church.web.app',
      pathname: '/mass-schedule',
      readyState: 'complete',
    });
    assert.equal(sim.appended.length, 1);
    assert.equal(sim.document.cookie, '');
  });

  for (const host of [
    'localhost',
    '127.0.0.1',
    'maximos-domadios-church--pr-257-abc123.web.app',
    'maximos-domadios-church.firebaseapp.com',
    'asafra-church-portal.web.app',
    'example.com',
  ]) {
    test(`skips non-production host: ${host}`, () => {
      const sim = createDomSandbox({ hostname: host, pathname: '/', readyState: 'complete' });
      sim.fireLoad();
      assert.equal(sim.appended.length, 0);
    });
  }

  for (const route of [
    { pathname: '/admin', hash: '' },
    { pathname: '/admin/', hash: '' },
    { pathname: '/admin/notifications', hash: '' },
    { pathname: '/ADMIN', hash: '' },
    { pathname: '/', hash: '#/admin' },
    { pathname: '/', hash: '#/admin/settings' },
    { pathname: '/', hash: '#/admin?tab=settings' },
  ]) {
    test(`skips initial admin route: ${route.pathname}${route.hash}`, () => {
      const sim = createDomSandbox({
        hostname: 'maximos-domadios-church.web.app',
        pathname: route.pathname,
        hash: route.hash,
        readyState: 'complete',
      });
      sim.fireLoad();
      assert.equal(sim.appended.length, 0);
    });
  }

  for (const badToken of ['__CF_WEB_ANALYTICS_TOKEN__', '', '   ', 'not-a-hex-token']) {
    test(`skips when token is unconfigured or invalid: ${JSON.stringify(badToken)}`, () => {
      const sim = createDomSandbox({
        hostname: 'maximos-domadios-church.web.app',
        pathname: '/',
        readyState: 'complete',
        token: badToken,
      });
      sim.fireLoad();
      assert.equal(sim.appended.length, 0);
    });
  }

  test('splashFailed ignores optional analytics script errors while keeping regular script failure detection', () => {
    const optionalEl = createFakeElement('script');
    optionalEl.setAttribute('data-optional', '1');
    assert.equal(runSplashErrorListener(optionalEl), 0);

    const criticalEl = createFakeElement('script');
    assert.equal(runSplashErrorListener(criticalEl), 1);
  });
});
