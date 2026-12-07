#!/usr/bin/env node
/**
 * Runs 3x mobile + 3x desktop Lighthouse audits across /, /mass-schedule, /about
 * with an isolated temp Chromium/Edge profile per run, prints a median table,
 * and writes raw JSON to .work/perf/ (git-ignored).
 *
 * Usage:
 *   node tool/perf/run_lighthouse.mjs [--url=https://maximos-domadios-church.web.app] [--runs=3]
 */

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const DEFAULT_BASE_URL = 'https://maximos-domadios-church.web.app';
const DEFAULT_ROUTES = ['/', '/mass-schedule', '/about'];
const DEFAULT_PRESETS = ['mobile', 'desktop'];
const DEFAULT_RUNS = 3;
const DEFAULT_OUT_DIR = path.join('.work', 'perf');

export function median(values) {
  const nums = values.filter((v) => typeof v === 'number' && Number.isFinite(v)).sort((a, b) => a - b);
  if (nums.length === 0) return null;
  const mid = Math.floor(nums.length / 2);
  return nums.length % 2 === 1 ? nums[mid] : (nums[mid - 1] + nums[mid]) / 2;
}

const MAIN_JS_RE = /\/main(?:\.[0-9a-f]{12})?\.dart\.js(?:[?#]|$)/;

function auditItems(audits, id) {
  const items = audits?.[id]?.details?.items;
  return Array.isArray(items) ? items : [];
}

function findUserTimingMark(lhr, markName) {
  const hit = auditItems(lhr?.audits, 'user-timings').find((item) => item?.name === markName);
  return hit && Number.isFinite(hit.startTime) ? hit.startTime : null;
}

function findMainJsTransferBytes(lhr) {
  const hit = auditItems(lhr?.audits, 'network-requests').find(
    (item) => typeof item?.url === 'string' && MAIN_JS_RE.test(item.url)
  );
  return hit && Number.isFinite(hit.transferSize) ? hit.transferSize : null;
}

function scoreToPercent(category) {
  const s = category?.score;
  return typeof s === 'number' && Number.isFinite(s) ? Math.round(s * 100) : null;
}

function extractCategoryScores(lhr) {
  const cats = lhr?.categories ?? {};
  return {
    perfScore: scoreToPercent(cats.performance),
    a11yScore: scoreToPercent(cats.accessibility),
    bpScore: scoreToPercent(cats['best-practices']),
    seoScore: scoreToPercent(cats.seo),
  };
}

function extractBfcacheFlag(audits) {
  const bfScore = audits['bf-cache']?.score;
  return typeof bfScore === 'number' ? bfScore >= 1 : null;
}

function stripQuotes(text) {
  return text.trim().replace(/^(?:&quot;|["'])|(?:&quot;|["'])$/g, '');
}

function extractMediaUrlFromSnippet(snippet) {
  if (typeof snippet !== 'string' || !snippet) return null;
  const srcMatch = snippet.match(/(?:^|[\s<])src\s*=\s*["']([^"']+)["']/i);
  const urlMatch = snippet.match(/(?:^|[\s:,])url\(\s*([^)]+?)\s*\)/i);
  const raw = srcMatch ? srcMatch[1].trim() : urlMatch ? stripQuotes(urlMatch[1]) : '';
  if (!raw) return null;
  return raw.length > 120 ? `${raw.slice(0, 117)}...` : raw;
}

function findLcpNode(audits) {
  const insightNode = auditItems(audits, 'lcp-breakdown-insight').find((item) => item?.type === 'node');
  if (insightNode) return insightNode;
  const first = auditItems(audits, 'largest-contentful-paint-element')[0];
  if (!first) return null;
  return first.node ?? first.items?.[0]?.node ?? (first.type === 'node' ? first : null);
}

function readNodeLabel(node) {
  const candidate =
    typeof node.selector === 'string' && node.selector.trim() ? node.selector : node.nodeLabel;
  if (typeof candidate !== 'string') return '';
  return candidate.replace(/\s+/g, ' ').trim();
}

function extractLcpElement(audits) {
  const node = findLcpNode(audits);
  if (!node || typeof node !== 'object') return null;
  const label = readNodeLabel(node);
  if (!label) return null;
  const mediaUrl = extractMediaUrlFromSnippet(node.snippet);
  return mediaUrl && !label.includes(mediaUrl) ? `${label} (${mediaUrl})` : label;
}

function isPositiveTransfer(item) {
  if (typeof item?.url !== 'string' || !item.url) return false;
  return Number.isFinite(item.transferSize) && item.transferSize > 0;
}

function groupPositiveTransferSizes(items) {
  const byUrl = new Map();
  for (const item of items.filter(isPositiveTransfer)) {
    const sizes = byUrl.get(item.url) ?? [];
    sizes.push(item.transferSize);
    byUrl.set(item.url, sizes);
  }
  return byUrl;
}

function summarizeDuplicateUrl([url, sizes]) {
  const sum = sizes.reduce((acc, n) => acc + n, 0);
  return { url, count: sizes.length, wastedBytes: Math.max(0, sum - sizes[0]) };
}

function extractDuplicateTransfers(audits) {
  const byUrl = groupPositiveTransferSizes(auditItems(audits, 'network-requests'));
  const urls = [...byUrl.entries()]
    .filter(([, sizes]) => sizes.length > 1)
    .map(summarizeDuplicateUrl);
  const count = urls.reduce((acc, entry) => acc + entry.count - 1, 0);
  const wastedBytes = urls.reduce((acc, entry) => acc + entry.wastedBytes, 0);
  return { count, wastedBytes, urls };
}

function isScriptEvalItem(item) {
  return item?.group === 'scriptEvaluation' || item?.groupLabel === 'Script Evaluation';
}

function extractScriptEvalMs(audits) {
  const hit = auditItems(audits, 'mainthread-work-breakdown').find(isScriptEvalItem);
  return hit && Number.isFinite(hit.duration) ? hit.duration : null;
}

function extractConsoleErrors(audits) {
  const items = audits['errors-in-console']?.details?.items;
  return Array.isArray(items) ? items.length : null;
}

export function extractRunMetrics(lhr) {
  const audits = lhr?.audits ?? {};
  return {
    ...extractCategoryScores(lhr),
    fcpMs: audits['first-contentful-paint']?.numericValue ?? null,
    lcpMs: audits['largest-contentful-paint']?.numericValue ?? null,
    tbtMs: audits['total-blocking-time']?.numericValue ?? null,
    firstFrameMs: findUserTimingMark(lhr, 'flutter-first-frame'),
    contentReadyMs: findUserTimingMark(lhr, 'app-content-ready'),
    totalBytes: audits['total-byte-weight']?.numericValue ?? null,
    mainJsBytes: findMainJsTransferBytes(lhr),
    bfcachePassed: extractBfcacheFlag(audits),
    lcpElement: extractLcpElement(audits),
    duplicateTransfers: extractDuplicateTransfers(audits),
    scriptEvalMs: extractScriptEvalMs(audits),
    consoleErrors: extractConsoleErrors(audits),
    runtimeError: lhr?.runtimeError?.code ?? null,
  };
}

function summarizeBfcache(runs) {
  const flags = runs.map((r) => r.bfcachePassed).filter((v) => typeof v === 'boolean');
  if (flags.length === 0) return 'n/a';
  const passCount = flags.filter(Boolean).length;
  return passCount > flags.length / 2 ? 'pass' : 'fail';
}

function mostCommonString(values) {
  const counts = new Map();
  for (const v of values.filter((s) => typeof s === 'string' && s)) {
    counts.set(v, (counts.get(v) ?? 0) + 1);
  }
  let best = null;
  let bestCount = 0;
  for (const [value, count] of counts) {
    if (count > bestCount) [best, bestCount] = [value, count];
  }
  return best;
}

function maxFinite(values) {
  const nums = values.filter(Number.isFinite);
  return nums.length === 0 ? null : nums.reduce((a, b) => (b > a ? b : a));
}

export function summarizeRuns(runs) {
  const groups = new Map();
  for (const r of runs) {
    const key = `${r.route}::${r.preset}`;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(r);
  }
  const rows = [];
  for (const groupRuns of groups.values()) {
    const okRuns = groupRuns.filter((r) => !r.runtimeError && r.perfScore !== null);
    const source = okRuns.length > 0 ? okRuns : groupRuns;
    rows.push({
      route: groupRuns[0].route,
      preset: groupRuns[0].preset,
      samples: okRuns.length,
      totalRuns: groupRuns.length,
      perfScore: median(source.map((r) => r.perfScore)),
      a11yScore: median(source.map((r) => r.a11yScore)),
      bpScore: median(source.map((r) => r.bpScore)),
      seoScore: median(source.map((r) => r.seoScore)),
      fcpMs: median(source.map((r) => r.fcpMs)),
      lcpMs: median(source.map((r) => r.lcpMs)),
      tbtMs: median(source.map((r) => r.tbtMs)),
      firstFrameMs: median(source.map((r) => r.firstFrameMs)),
      contentReadyMs: median(source.map((r) => r.contentReadyMs)),
      totalBytes: median(source.map((r) => r.totalBytes)),
      mainJsBytes: median(source.map((r) => r.mainJsBytes)),
      bfcache: summarizeBfcache(source),
      lcpElement: mostCommonString(source.map((r) => r.lcpElement)),
      duplicateTransferCount: median(source.map((r) => r.duplicateTransfers?.count)),
      duplicateWastedBytes: median(source.map((r) => r.duplicateTransfers?.wastedBytes)),
      scriptEvalMs: median(source.map((r) => r.scriptEvalMs)),
      consoleErrors: maxFinite(source.map((r) => r.consoleErrors)),
    });
  }
  return rows;
}

function fmtSec(ms) {
  if (ms === null || !Number.isFinite(ms)) return 'n/a';
  return `${(ms / 1000).toFixed(2)}s`;
}

function fmtMs(ms) {
  if (ms === null || !Number.isFinite(ms)) return 'n/a';
  return `${Math.round(ms)}ms`;
}

function fmtSize(bytes) {
  if (bytes === null || !Number.isFinite(bytes)) return 'n/a';
  if (bytes >= 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  return `${Math.round(bytes / 1024)} KB`;
}

function fmtScore(v) {
  return Number.isFinite(v) ? String(Math.round(v)) : 'n/a';
}

function fmtLcpElement(value) {
  if (typeof value !== 'string' || !value) return 'n/a';
  const clean = value.replace(/\s+/g, ' ').trim();
  if (!clean) return 'n/a';
  const truncated = clean.length > 48 ? `${clean.slice(0, 47)}…` : clean;
  return truncated.replace(/\|/g, '\\|');
}

function fmtDupes(count, wastedBytes) {
  if (!Number.isFinite(count)) return 'n/a';
  const rounded = Math.round(count);
  if (rounded === 0 || !Number.isFinite(wastedBytes)) return String(rounded);
  return `${rounded} (${fmtSize(wastedBytes)})`;
}

export function formatIterationNotes(metrics) {
  const notes = [];
  if (metrics.duplicateTransfers?.count > 0) {
    notes.push(`dupes=${metrics.duplicateTransfers.count} (${fmtSize(metrics.duplicateTransfers.wastedBytes)})`);
  }
  if (metrics.consoleErrors > 0) {
    notes.push(`consoleErr=${metrics.consoleErrors}`);
  }
  return notes.length > 0 ? ` [${notes.join(', ')}]` : '';
}

export function formatMarkdownTable(rows) {
  const header =
    '| Route | Preset | Perf | A11y/BP/SEO | FCP | LCP | TBT | First Frame | Content Ready | Total | main.js | bfcache | LCP Element | Dupes | Script Eval | Console Err |';
  const sep = '|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|---|---:|---:|---:|';
  const lines = [header, sep];
  for (const r of rows) {
    const scores = `${fmtScore(r.a11yScore)}/${fmtScore(r.bpScore)}/${fmtScore(r.seoScore)}`;
    lines.push(
      `| ${r.route} | ${r.preset} | ${fmtScore(r.perfScore)} | ${scores} | ${fmtSec(r.fcpMs)} | ${fmtSec(r.lcpMs)} | ${fmtMs(r.tbtMs)} | ${fmtSec(r.firstFrameMs)} | ${fmtSec(r.contentReadyMs)} | ${fmtSize(r.totalBytes)} | ${fmtSize(r.mainJsBytes)} | ${r.bfcache} | ${fmtLcpElement(r.lcpElement)} | ${fmtDupes(r.duplicateTransferCount, r.duplicateWastedBytes)} | ${fmtMs(r.scriptEvalMs)} | ${fmtScore(r.consoleErrors)} |`
    );
  }
  return lines.join('\n');
}

const CLI_PARSERS = {
  url: (opts, val) => { opts.baseUrl = val.replace(/\/+$/, ''); },
  runs: (opts, val) => { opts.runs = Math.max(1, parseInt(val, 10) || DEFAULT_RUNS); },
  routes: (opts, val) => { opts.routes = val.split(',').filter(Boolean); },
  presets: (opts, val) => { opts.presets = val.split(',').filter(Boolean); },
  out: (opts, val) => { opts.outDir = val; },
  'chrome-path': (opts, val) => { opts.chromePath = val; },
};

function parseCliArgs(argv) {
  const opts = {
    baseUrl: DEFAULT_BASE_URL,
    runs: DEFAULT_RUNS,
    routes: DEFAULT_ROUTES,
    presets: DEFAULT_PRESETS,
    outDir: DEFAULT_OUT_DIR,
    chromePath: process.env.CHROME_PATH || '',
  };
  for (const arg of argv) {
    const eq = arg.indexOf('=');
    if (!arg.startsWith('--') || eq === -1) continue;
    const handler = CLI_PARSERS[arg.slice(2, eq)];
    if (handler) handler(opts, arg.slice(eq + 1));
  }
  return opts;
}

function resolveBrowserPath(explicitPath, chromeLauncher) {
  if (explicitPath && fs.existsSync(explicitPath)) return explicitPath;
  try {
    const detected = chromeLauncher.getChromePath?.() || '';
    if (detected && fs.existsSync(detected)) return detected;
  } catch {
    // chrome-launcher throws when Google Chrome is not installed; fall back to Edge/Chromium below.
  }
  const edgeCandidates = [
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
    'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    '/usr/bin/microsoft-edge',
  ];
  return edgeCandidates.find((p) => fs.existsSync(p)) || undefined;
}

function buildLighthouseConfig(preset) {
  const isDesktop = preset === 'desktop';
  return {
    extends: 'lighthouse:default',
    settings: {
      formFactor: isDesktop ? 'desktop' : 'mobile',
      screenEmulation: isDesktop
        ? { mobile: false, width: 1350, height: 940, deviceScaleFactor: 1, disabled: false }
        : { mobile: true, width: 412, height: 823, deviceScaleFactor: 1.75, disabled: false },
      throttling: isDesktop
        ? {
            rttMs: 40,
            throughputKbps: 10240,
            cpuSlowdownMultiplier: 1,
            requestLatencyMs: 0,
            downloadThroughputKbps: 0,
            uploadThroughputKbps: 0,
          }
        : undefined,
      onlyCategories: ['performance', 'accessibility', 'best-practices', 'seo'],
      maxWaitForLoad: 45000,
    },
  };
}

async function runSingleAudit({ lighthouse, chromeLauncher, browserPath, url, preset }) {
  const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'lh-church-'));
  let chrome;
  try {
    chrome = await chromeLauncher.launch({
      chromePath: browserPath,
      userDataDir,
      chromeFlags: [
        '--headless=new',
        '--no-sandbox',
        '--disable-dev-shm-usage',
        '--disable-gpu',
        // Keep cross-origin auth iframes / COOP navigations in the traced renderer
        // so Chrome/Edge 143+ does not drop navigationStart (NO_NAVSTART).
        '--disable-site-isolation-trials',
        '--disable-features=IsolateOrigins,site-per-process,RenderDocument',
      ],
    });
    const config = buildLighthouseConfig(preset);
    const result = await lighthouse(
      url,
      { port: chrome.port, output: 'json', logLevel: 'error' },
      config
    );
    return extractRunMetrics(result?.lhr ?? {});
  } finally {
    if (chrome) {
      await Promise.resolve(chrome.kill()).catch(() => {});
    }
    try {
      fs.rmSync(userDataDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    } catch {
      // Windows Edge child processes may briefly hold a lock on userDataDir.
    }
  }
}

async function main() {
  const opts = parseCliArgs(process.argv.slice(2));
  const [{ default: lighthouse }, chromeLauncher] = await Promise.all([
    import('lighthouse'),
    import('chrome-launcher'),
  ]);
  const browserPath = resolveBrowserPath(opts.chromePath, chromeLauncher);
  const runs = [];

  for (const route of opts.routes) {
    const fullUrl = `${opts.baseUrl}${route.startsWith('/') ? route : `/${route}`}`;
    for (const preset of opts.presets) {
      for (let i = 1; i <= opts.runs; i++) {
        process.stderr.write(`[${preset} ${i}/${opts.runs}] ${fullUrl} ... `);
        const metrics = await runSingleAudit({
          lighthouse,
          chromeLauncher,
          browserPath,
          url: fullUrl,
          preset,
        });
        runs.push({ route, preset, iteration: i, url: fullUrl, ...metrics });
        process.stderr.write(
          `perf=${metrics.perfScore ?? 'err'} contentReady=${fmtSec(metrics.contentReadyMs)} total=${fmtSize(metrics.totalBytes)}${formatIterationNotes(metrics)}\n`
        );
      }
    }
  }

  const summary = summarizeRuns(runs);
  const table = formatMarkdownTable(summary);
  console.log('\n' + table + '\n');

  fs.mkdirSync(opts.outDir, { recursive: true });
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const outPath = path.join(opts.outDir, `lighthouse-${stamp}.json`);
  fs.writeFileSync(
    outPath,
    JSON.stringify({ generatedAt: new Date().toISOString(), baseUrl: opts.baseUrl, summary, runs }, null, 2),
    'utf8'
  );
  console.log(`Saved raw results to ${outPath}`);
}

const isMain = process.argv[1] && pathToFileURL(path.resolve(process.argv[1])).href === import.meta.url;
if (isMain) {
  main().catch((err) => {
    console.error(err);
    process.exitCode = 1;
  });
}
