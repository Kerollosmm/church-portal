// Real Chromium integration tests for lib/data/auth_loader.dart + auth_loader_web.dart.
// Verifies WHATWG ES module map edge cases against the real dart2js-compiled loader:
// 1. Stalled pending import still "fetching" in the browser's module map recovers via ?retry=1.
// 2. Immediately failed import clears cached future and recovers via ?retry=1.
// 3. Slow initial import settling after timeout avoids an unnecessary second fetch.

import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { execFileSync, execSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import test, { after, before, describe } from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');

function findFlutterRoot() {
  const raw = execSync('flutter --version --machine', {
    cwd: REPO_ROOT,
    encoding: 'utf8',
    timeout: 30000,
  });
  const parsed = JSON.parse(raw);
  if (!parsed?.flutterRoot) {
    throw new Error('Could not determine flutterRoot from `flutter --version --machine`');
  }
  return parsed.flutterRoot;
}

function ensureWebSdkAndCompile(tmpDir) {
  const flutterRoot = findFlutterRoot();
  const librariesJson = path.join(flutterRoot, 'bin', 'cache', 'flutter_web_sdk', 'libraries.json');
  if (!fs.existsSync(librariesJson)) {
    execSync('flutter precache --web', {
      cwd: REPO_ROOT,
      stdio: 'inherit',
      timeout: 120000,
    });
  }

  const dartExe = path.join(
    flutterRoot,
    'bin',
    'cache',
    'dart-sdk',
    'bin',
    process.platform === 'win32' ? 'dart.exe' : 'dart',
  );

  const harnessDart = path.join(tmpDir, 'harness.dart');
  const harnessJs = path.join(tmpDir, 'harness.js');
  fs.writeFileSync(
    harnessDart,
    [
      "import 'dart:js_interop';",
      "import 'dart:js_interop_unsafe';",
      "import 'package:church_portal/data/auth_loader.dart';",
      '',
      "@JS('__testRunAuthLoad')",
      'external set _testRunAuthLoad(JSFunction fn);',
      '',
      'void main() {',
      '  _testRunAuthLoad = ((int timeoutMs) {',
      '    Future<JSAny?> run() async {',
      '      try {',
      '        await ensureFirebaseAuthLoaded(',
      '          timeout: Duration(milliseconds: timeoutMs),',
      '        );',
      "        final auth = globalContext['firebase_auth'];",
      '        final loadedUrl =',
      "            auth is JSObject ? (auth['loadedUrl'] as JSString?)?.toDart : null;",
      "        return <String, Object?>{'ok': true, 'loadedUrl': loadedUrl}.jsify();",
      '      } catch (e) {',
      "        return <String, Object?>{'ok': false, 'error': e.toString()}.jsify();",
      '      }',
      '    }',
      '    return run().toJS;',
      '  }).toJS;',
      '}',
      '',
    ].join('\n'),
    'utf8',
  );

  execFileSync(
    dartExe,
    [
      'compile',
      'js',
      `--libraries-spec=${librariesJson}`,
      `--packages=${path.join(REPO_ROOT, '.dart_tool', 'package_config.json')}`,
      '-O1',
      '-o',
      harnessJs,
      harnessDart,
    ],
    { cwd: REPO_ROOT, encoding: 'utf8', timeout: 60000 },
  );

  return fs.readFileSync(harnessJs, 'utf8');
}

function findBrowserExecutable() {
  const envCandidates = [process.env.CHROME_EXECUTABLE, process.env.CHROME_BIN].filter(Boolean);
  const platformCandidates =
    process.platform === 'win32'
      ? [
          'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
          'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
          'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
          'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
        ]
      : [
          '/usr/bin/google-chrome',
          '/usr/bin/google-chrome-stable',
          '/usr/bin/chromium',
          '/usr/bin/chromium-browser',
          '/usr/bin/microsoft-edge',
        ];
  for (const p of [...envCandidates, ...platformCandidates]) {
    if (p && fs.existsSync(p)) return p;
  }
  return null;
}

function encodeWsFrame(opcode, payloadBuf) {
  const mask = crypto.randomBytes(4);
  const len = payloadBuf.length;
  let header;
  if (len < 126) {
    header = Buffer.from([0x80 | opcode, 0x80 | len]);
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | opcode;
    header[1] = 0x80 | 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | opcode;
    header[1] = 0x80 | 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  const masked = Buffer.allocUnsafe(len);
  for (let i = 0; i < len; i++) {
    masked[i] = payloadBuf[i] ^ mask[i & 3];
  }
  return Buffer.concat([header, mask, masked]);
}

function readWsLength(buffer, lenByte) {
  if (lenByte === 126) {
    return buffer.length >= 4 ? { len: buffer.readUInt16BE(2), offset: 4 } : null;
  }
  if (lenByte === 127) {
    return buffer.length >= 10 ? { len: Number(buffer.readBigUInt64BE(2)), offset: 10 } : null;
  }
  return { len: lenByte, offset: 2 };
}

function decodeNextWsFrame(buffer) {
  if (buffer.length < 2) return null;
  const b0 = buffer[0];
  const b1 = buffer[1];
  const sized = readWsLength(buffer, b1 & 0x7f);
  if (!sized) return null;
  const maskLen = (b1 & 0x80) !== 0 ? 4 : 0;
  const end = sized.offset + maskLen + sized.len;
  if (buffer.length < end) return null;
  return {
    fin: (b0 & 0x80) !== 0,
    opcode: b0 & 0x0f,
    payload: buffer.subarray(sized.offset + maskLen, end),
    rest: buffer.subarray(end),
  };
}

function dispatchCdpMessage(rawText, pending, listeners) {
  const msg = JSON.parse(rawText);
  if (msg.id && pending.has(msg.id)) {
    const { res, rej } = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) {
      rej(new Error(`CDP ${msg.error.message} (${msg.error.code})`));
    } else {
      res(msg.result ?? {});
    }
    return;
  }
  if (!msg.method) return;
  for (const fn of listeners.get(msg.method) ?? []) {
    fn(msg.params ?? {}, msg.sessionId);
  }
}

function attachCdpSocket(socket, head) {
  let buffer = head?.length ? Buffer.from(head) : Buffer.alloc(0);
  let nextId = 1;
  const pending = new Map();
  const listeners = new Map();
  let fragments = [];

  function handleFrame(frame) {
    if (frame.opcode === 0x9) {
      socket.write(encodeWsFrame(0xa, frame.payload));
      return true;
    }
    if (frame.opcode === 0x8) {
      socket.end();
      return false;
    }
    if (frame.opcode !== 0x1 && frame.opcode !== 0x0) return true;
    fragments.push(frame.payload);
    if (frame.fin) {
      const full = Buffer.concat(fragments).toString('utf8');
      fragments = [];
      dispatchCdpMessage(full, pending, listeners);
    }
    return true;
  }

  socket.on('data', (chunk) => {
    buffer = Buffer.concat([buffer, chunk]);
    for (let frame = decodeNextWsFrame(buffer); frame; frame = decodeNextWsFrame(buffer)) {
      buffer = frame.rest;
      if (!handleFrame(frame)) return;
    }
  });
  socket.on('close', () => {
    for (const { rej } of pending.values()) rej(new Error('CDP WebSocket closed'));
    pending.clear();
  });

  return {
    send(method, params = {}, sessionId, timeoutMs = 10000) {
      const id = nextId++;
      const payload = sessionId ? { id, method, params, sessionId } : { id, method, params };
      return new Promise((res, rej) => {
        const t = setTimeout(() => {
          pending.delete(id);
          rej(new Error(`CDP timeout waiting for ${method}`));
        }, timeoutMs);
        pending.set(id, {
          res: (v) => {
            clearTimeout(t);
            res(v);
          },
          rej: (e) => {
            clearTimeout(t);
            rej(e);
          },
        });
        socket.write(encodeWsFrame(0x1, Buffer.from(JSON.stringify(payload), 'utf8')));
      });
    },
    on(method, fn) {
      if (!listeners.has(method)) listeners.set(method, []);
      listeners.get(method).push(fn);
      return () => {
        const list = listeners.get(method);
        const idx = list ? list.indexOf(fn) : -1;
        if (idx >= 0) list.splice(idx, 1);
      };
    },
    close() {
      socket.destroy();
    },
  };
}

// Minimal RFC 6455 WebSocket client using stdlib node:http + node:crypto so
// tests work uniformly on Node 18, 20, 22, and 24 without external packages.
function openCdpWebSocket(wsUrl) {
  return new Promise((resolve, reject) => {
    const parsed = new URL(wsUrl);
    const req = http.request({
      hostname: parsed.hostname,
      port: Number(parsed.port),
      path: `${parsed.pathname}${parsed.search}`,
      headers: {
        Connection: 'Upgrade',
        Upgrade: 'websocket',
        'Sec-WebSocket-Key': crypto.randomBytes(16).toString('base64'),
        'Sec-WebSocket-Version': '13',
      },
    });
    req.on('error', reject);
    req.on('upgrade', (_res, socket, head) => resolve(attachCdpSocket(socket, head)));
    req.end();
  });
}

// Runners sometimes start Chrome without ever printing the DevTools websocket
// (only dbus noise) inside 15s. Wait 60s, and relaunch once on a fresh profile.
const chromeCdpTimeoutMs = 60000;

function killChrome(proc) {
  if (!proc || proc.exitCode != null) return;
  try {
    process.kill(-proc.pid, 'SIGKILL');
  } catch {
    try {
      proc.kill('SIGKILL');
    } catch {
      // already exited
    }
  }
}

function discardChromeProfile(dir) {
  if (!dir) return;
  try {
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 });
  } catch {
    // A SIGKILLed Chrome can still hold the profile for a moment.
  }
}

function launchHeadlessChrome(browserPath, userDataDir) {
  return new Promise((resolve, reject) => {
    const proc = spawn(
      browserPath,
      [
        '--headless=new',
        '--no-sandbox',
        '--disable-dev-shm-usage',
        '--disable-gpu',
        '--no-first-run',
        '--no-default-browser-check',
        `--user-data-dir=${userDataDir}`,
        '--remote-debugging-port=0',
        'about:blank',
      ],
      // detached so the browser is its own process group and killChrome can
      // reap zygote children left behind by a timed-out launch.
      { detached: true, stdio: ['ignore', 'ignore', 'pipe'] },
    );

    let stderr = '';
    let settled = false;
    const finish = (fn) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      fn();
    };
    const timer = setTimeout(() => {
      killChrome(proc);
      finish(() => {
        reject(new Error(`Timed out waiting for Chrome CDP endpoint. stderr: ${stderr}`));
      });
    }, chromeCdpTimeoutMs);

    proc.once('error', (err) => {
      finish(() => reject(err));
    });
    proc.once('exit', (code) => {
      finish(() => {
        reject(new Error(`Chrome exited prematurely (${code}). stderr: ${stderr}`));
      });
    });
    proc.stderr.on('data', (chunk) => {
      stderr += chunk.toString('utf8');
      const m = stderr.match(/DevTools listening on (ws:\/\/[^\s]+)/);
      if (m) {
        finish(() => {
          proc.removeAllListeners('exit');
          resolve({ proc, wsUrl: m[1] });
        });
      }
    });
  });
}

async function launchHeadlessChromeRetrying(browserPath, userDataDir) {
  try {
    const launched = await launchHeadlessChrome(browserPath, userDataDir);
    return { ...launched, userDataDir };
  } catch (firstError) {
    const retryDir = fs.mkdtempSync(path.join(os.tmpdir(), 'auth-loader-chrome-'));
    try {
      const launched = await launchHeadlessChrome(browserPath, retryDir);
      discardChromeProfile(userDataDir);
      return { ...launched, userDataDir: retryDir };
    } catch (retryError) {
      discardChromeProfile(retryDir);
      const first = firstError instanceof Error ? firstError.message : String(firstError);
      const message = retryError instanceof Error ? retryError.message : String(retryError);
      throw new Error(`${message}\nFirst Chrome launch also failed: ${first}`);
    }
  }
}

const TEST_HTML = `<!doctype html>
<html>
<head><meta charset="utf-8"><title>auth_loader browser test</title></head>
<body>
<script>
window.__pageErrors = [];
window.addEventListener('error', (e) => {
  window.__pageErrors.push(String(e.message || e.error || 'error'));
});
window.addEventListener('unhandledrejection', (e) => {
  window.__pageErrors.push(String(e.reason || 'unhandledrejection'));
});
</script>
<script src="/harness.js"></script>
<script>
window.runAuthLoad = (timeoutMs) => window.__testRunAuthLoad(timeoutMs);
</script>
</body>
</html>`;

function buildModuleResponse(loadedUrlExport = 'import.meta.url') {
  const js = [
    'export function getAuth() { return {}; }',
    'export function initializeAuth() { return {}; }',
    'export const debugErrorMap = {};',
    `export const loadedUrl = ${loadedUrlExport};`,
  ].join('\n');
  return Buffer.from(js, 'utf8').toString('base64');
}

describe('auth_loader real Chromium ES module map recovery', () => {
  let tmpDir;
  let userDataDir;
  let server;
  let baseUrl;
  let chromeProc;
  let cdp;
  let skipReason = null;

  before(async () => {
    const browserPath = findBrowserExecutable();
    if (!browserPath) {
      if (process.env.CI) {
        throw new Error('Chromium/Chrome executable not found on CI runner');
      }
      skipReason = 'Chromium/Chrome executable not found locally';
      return;
    }

    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'auth-loader-js-'));
    userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'auth-loader-chrome-'));
    const harnessJs = ensureWebSdkAndCompile(tmpDir);

    server = http.createServer((req, res) => {
      if (req.url === '/harness.js') {
        res.writeHead(200, { 'Content-Type': 'application/javascript; charset=utf-8' });
        res.end(harnessJs);
        return;
      }
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(TEST_HTML);
    });
    await new Promise((res) => server.listen(0, '127.0.0.1', res));
    const addr = server.address();
    baseUrl = `http://127.0.0.1:${addr.port}`;

    const launched = await launchHeadlessChromeRetrying(browserPath, userDataDir);
    userDataDir = launched.userDataDir;
    chromeProc = launched.proc;
    cdp = await openCdpWebSocket(launched.wsUrl);
  });

  after(async () => {
    cdp?.close();
    killChrome(chromeProc);
    if (server) {
      server.closeAllConnections?.();
      await new Promise((res) => server.close(res));
    }
    for (const dir of [tmpDir, userDataDir]) {
      if (!dir) continue;
      fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 });
    }
  });

  async function withInterceptedPage(fn) {
    const { targetId } = await cdp.send('Target.createTarget', { url: 'about:blank' });
    const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true });
    const pausedRequests = [];
    const unhandledExceptions = [];
    let onRequest = async () => {};

    const offException = cdp.on('Runtime.exceptionThrown', (params, sid) => {
      if (sid === sessionId) {
        unhandledExceptions.push(params.exceptionDetails?.text ?? 'exception');
      }
    });
    const offFetch = cdp.on('Fetch.requestPaused', async (params, sid) => {
      if (sid !== sessionId) return;
      pausedRequests.push(params);
      await onRequest(params);
    });

    await cdp.send('Page.enable', {}, sessionId);
    await cdp.send('Runtime.enable', {}, sessionId);
    await cdp.send(
      'Fetch.enable',
      { patterns: [{ urlPattern: '*gstatic.com/firebasejs*', requestStage: 'Request' }] },
      sessionId,
    );

    try {
      let offLoad = () => {};
      const loadFired = new Promise((res, rej) => {
        const t = setTimeout(() => rej(new Error('Page.loadEventFired timed out')), 10000);
        offLoad = cdp.on('Page.loadEventFired', (_p, sid) => {
          if (sid === sessionId) {
            clearTimeout(t);
            res();
          }
        });
      });
      await cdp.send('Page.navigate', { url: `${baseUrl}/index.html` }, sessionId);
      await loadFired;
      offLoad();

      const evalJson = async (expression) => {
        const res = await cdp.send(
          'Runtime.evaluate',
          { expression, awaitPromise: true, returnByValue: true },
          sessionId,
        );
        assert.equal(res.exceptionDetails, undefined, `Unexpected eval error: ${JSON.stringify(res.exceptionDetails)}`);
        return res.result?.value;
      };

      await fn({
        sessionId,
        pausedRequests,
        unhandledExceptions,
        setRequestHandler(handler) {
          onRequest = handler;
        },
        evalJson,
        fulfillEsm(requestId) {
          return cdp.send(
            'Fetch.fulfillRequest',
            {
              requestId,
              responseCode: 200,
              responseHeaders: [
                { name: 'Content-Type', value: 'application/javascript; charset=utf-8' },
                { name: 'Access-Control-Allow-Origin', value: '*' },
                { name: 'Cache-Control', value: 'no-store' },
              ],
              body: buildModuleResponse(),
            },
            sessionId,
          );
        },
        failRequest(requestId, errorReason = 'Failed') {
          return cdp.send('Fetch.failRequest', { requestId, errorReason }, sessionId);
        },
      });
    } finally {
      offException();
      offFetch();
      await cdp.send('Target.closeTarget', { targetId }).catch(() => {});
    }
  }

  test('still-pending hung import times out and recovers via ?retry=1 in real Chrome', async (t) => {
    if (skipReason) {
      t.skip(skipReason);
      return;
    }

    await withInterceptedPage(async (ctx) => {
      let hungRequestId = null;
      ctx.setRequestHandler(async (params) => {
        if (ctx.pausedRequests.length === 1) {
          // Hold Request 0 open indefinitely to simulate a stalled network fetch.
          hungRequestId = params.requestId;
          return;
        }
        await ctx.fulfillEsm(params.requestId);
      });

      const first = await ctx.evalJson('window.runAuthLoad(150)');
      assert.equal(first.ok, false);
      assert.match(first.error, /TimeoutException/);
      assert.equal(ctx.pausedRequests.length, 1);
      const canonicalUrl = ctx.pausedRequests[0].request.url;
      assert.match(canonicalUrl, /\/firebase-auth\.js$/);
      assert.ok(hungRequestId);

      // Re-importing the identical URL joins the still-pending module-map entry
      // rather than issuing a new fetch — proving why ?retry=N is necessary.
      await ctx.evalJson(
        `(() => { window.__dupImport = import(${JSON.stringify(canonicalUrl)}).catch(() => {}); })()`,
      );
      await new Promise((r) => setTimeout(r, 80));
      assert.equal(ctx.pausedRequests.length, 1, 'identical URL must join pending module map entry');

      // Now retry through ensureFirebaseAuthLoaded WHILE Request 0 is STILL pending.
      const second = await ctx.evalJson('window.runAuthLoad(3000)');
      assert.equal(second.ok, true, `Expected retry success, got: ${JSON.stringify(second)}`);
      assert.equal(ctx.pausedRequests.length, 2);
      assert.equal(ctx.pausedRequests[1].request.url, `${canonicalUrl}?retry=1`);
      assert.equal(second.loadedUrl, `${canonicalUrl}?retry=1`);

      // Subsequent calls reuse cached completion without issuing a 3rd fetch.
      const third = await ctx.evalJson('window.runAuthLoad(3000)');
      assert.equal(third.ok, true);
      assert.equal(ctx.pausedRequests.length, 2);

      // If the stalled Request 0 finally rejects later, no uncaught error escapes
      // and globalThis.firebase_auth stays intact.
      await ctx.failRequest(hungRequestId, 'TimedOut');
      await new Promise((r) => setTimeout(r, 80));
      const errors = await ctx.evalJson('window.__pageErrors');
      assert.deepEqual(errors, []);
      assert.deepEqual(ctx.unhandledExceptions, []);
      const activeLoadedUrl = await ctx.evalJson('window.firebase_auth?.loadedUrl ?? null');
      assert.equal(activeLoadedUrl, `${canonicalUrl}?retry=1`);
    });
  });

  test('failed import clears cached future and retry with ?retry=1 succeeds in real Chrome', async (t) => {
    if (skipReason) {
      t.skip(skipReason);
      return;
    }

    await withInterceptedPage(async (ctx) => {
      ctx.setRequestHandler(async (params) => {
        if (ctx.pausedRequests.length === 1) {
          await ctx.failRequest(params.requestId, 'Failed');
          return;
        }
        await ctx.fulfillEsm(params.requestId);
      });

      const first = await ctx.evalJson('window.runAuthLoad(3000)');
      assert.equal(first.ok, false, `Expected failure on attempt 0, got: ${JSON.stringify(first)}`);
      assert.equal(ctx.pausedRequests.length, 1);
      const canonicalUrl = ctx.pausedRequests[0].request.url;
      assert.match(canonicalUrl, /\/firebase-auth\.js$/);

      const second = await ctx.evalJson('window.runAuthLoad(3000)');
      assert.equal(second.ok, true, `Expected retry success, got: ${JSON.stringify(second)}`);
      assert.equal(ctx.pausedRequests.length, 2);
      assert.equal(ctx.pausedRequests[1].request.url, `${canonicalUrl}?retry=1`);
      assert.equal(second.loadedUrl, `${canonicalUrl}?retry=1`);
    });
  });

  test('slow initial import settling after timeout populates firebase_auth so retry skips refetch', async (t) => {
    if (skipReason) {
      t.skip(skipReason);
      return;
    }

    await withInterceptedPage(async (ctx) => {
      let slowRequestId = null;
      ctx.setRequestHandler(async (params) => {
        slowRequestId = params.requestId;
      });

      const first = await ctx.evalJson('window.runAuthLoad(150)');
      assert.equal(first.ok, false);
      assert.match(first.error, /TimeoutException/);
      assert.equal(ctx.pausedRequests.length, 1);

      await ctx.fulfillEsm(slowRequestId);
      await new Promise((r) => setTimeout(r, 80));

      const retry = await ctx.evalJson('window.runAuthLoad(3000)');
      assert.equal(retry.ok, true);
      assert.equal(retry.loadedUrl, ctx.pausedRequests[0].request.url);
      assert.equal(ctx.pausedRequests.length, 1);
    });
  });
});
