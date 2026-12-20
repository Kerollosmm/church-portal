#!/usr/bin/env node
/**
 * Generate Cloudflare Pages `_headers` from firebase.json.
 *
 * Pages `_headers` rules:
 * - at most 100 rules, 2,000 characters per line
 * - a single `*` splat per pattern; no `@(a|b)` brace globs
 * - matching rules concatenate duplicate headers
 * - `! Header-Name` detaches a previously applied header
 * - `/` sorts before `/*`, so `/*` must not set Cache-Control
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const MAX_HEADER_RULES = 100;
export const MAX_HEADER_LINE_LENGTH = 2000;

const DEFAULT_CACHE_CONTROL = 'no-cache';
const LEFTOVER_CACHE_PATTERNS = [
  '/*.json',
  '/*.txt',
  '/*.xml',
  '/*.css',
  '/*.bin',
  '/*.webmanifest',
];

// Extensionless SPA routes that firebase.json covers only through `**`.
// `/*` cannot carry Cache-Control: `/` sorts before `/*`, so a global
// Cache-Control would concatenate on the homepage.
const SPA_FALLBACK_CACHE_PATHS = [
  '/donations',
  '/news',
  '/news/*',
  '/activities',
  '/priests',
  '/notices',
  '/page/donations',
];

export function readAppHosting(firebaseJson) {
  const hosting = Array.isArray(firebaseJson.hosting)
    ? firebaseJson.hosting.find((entry) => entry.target === 'app')
    : firebaseJson.hosting;
  if (!hosting) {
    throw new Error('firebase.json is missing hosting target "app"');
  }
  return hosting;
}

export function expandFirebaseSource(source) {
  const match = source.match(/@\(([^)]+)\)/);
  if (!match) return [source];
  return match[1].split('|').flatMap((alt) =>
    expandFirebaseSource(source.replace(match[0], alt)),
  );
}

export function firebaseSourceToCloudflarePattern(source) {
  let pattern = source.startsWith('/') ? source : `/${source}`;
  if (pattern === '/**' || pattern === '/*') return '/*';
  // Cloudflare `*` already crosses `/`, so Firebase `**/*.png` becomes `/*.png`.
  pattern = pattern.replaceAll('**/', '');
  pattern = pattern.replaceAll('**', '*');
  const splats = [...pattern].filter((ch) => ch === '*').length;
  if (splats > 1) {
    throw new Error(`Cloudflare _headers allows one splat, got ${splats} in ${pattern} from ${source}`);
  }
  if (/@\(|\{|\}|\(|\)|\|/.test(pattern)) {
    throw new Error(`Cloudflare _headers cannot use brace/glob alternation: ${pattern}`);
  }
  return pattern;
}

function globCharToRegExp(pattern, index) {
  const ch = pattern[index];
  if (ch === '*' && pattern[index + 1] === '*') {
    const skipSlash = pattern[index + 2] === '/' ? 1 : 0;
    return { text: '.*', advance: 1 + skipSlash };
  }
  if (ch === '*') return { text: '[^/]*', advance: 0 };
  if (ch === '?') return { text: '[^/]', advance: 0 };
  if ('+.^${}()|[]\\'.includes(ch)) return { text: `\\${ch}`, advance: 0 };
  return { text: ch, advance: 0 };
}

function firebaseGlobToRegExp(source) {
  const pattern = source.startsWith('/') ? source : `/${source}`;
  let regex = '^';
  for (let i = 0; i < pattern.length; i += 1) {
    const piece = globCharToRegExp(pattern, i);
    regex += piece.text;
    i += piece.advance;
  }
  return new RegExp(`${regex}$`);
}

export function firebaseSourceMatches(source, urlPath) {
  return expandFirebaseSource(source).some((expanded) => firebaseGlobToRegExp(expanded).test(urlPath));
}

export function evaluateFirebaseHeaders(hosting, urlPath) {
  const headers = {};
  for (const rule of hosting.headers ?? []) {
    if (!firebaseSourceMatches(rule.source, urlPath)) continue;
    for (const header of rule.headers ?? []) {
      headers[header.key] = header.value;
    }
  }
  return headers;
}

function cloudflarePatternMatches(pattern, urlPath) {
  const splat = pattern.indexOf('*');
  if (splat === -1) return pattern === urlPath;
  const prefix = pattern.slice(0, splat);
  const suffix = pattern.slice(splat + 1);
  return (
    urlPath.startsWith(prefix) &&
    urlPath.endsWith(suffix) &&
    urlPath.length >= prefix.length + suffix.length
  );
}

function compareUtf8(a, b) {
  return Buffer.compare(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8'));
}

function isSkippableHeaderLine(rawLine) {
  const trimmed = rawLine.trim();
  return !trimmed || trimmed.startsWith('#');
}

function parseHeaderOp(rawLine) {
  const line = rawLine.trim();
  if (line.startsWith('! ')) {
    return { type: 'detach', name: line.slice(2).trim() };
  }
  const colon = line.indexOf(':');
  if (colon === -1) {
    throw new Error(`Expected a colon-separated header pair: ${rawLine}`);
  }
  return {
    type: 'set',
    name: line.slice(0, colon).trim(),
    value: line.slice(colon + 1).trim(),
  };
}

export function parseCloudflareHeaders(text) {
  const rules = [];
  let current = null;
  for (const rawLine of text.split(/\r?\n/)) {
    if (isSkippableHeaderLine(rawLine)) continue;
    if (!/^\s/.test(rawLine)) {
      current = { pattern: rawLine.trim(), ops: [] };
      rules.push(current);
      continue;
    }
    if (!current) {
      throw new Error(`Header line without a path pattern: ${rawLine}`);
    }
    current.ops.push(parseHeaderOp(rawLine));
  }
  return rules;
}

export function evaluateCloudflareHeaders(rules, urlPath) {
  const matching = rules
    .filter((rule) => cloudflarePatternMatches(rule.pattern, urlPath))
    .sort((a, b) => compareUtf8(a.pattern, b.pattern));
  const headers = {};
  for (const rule of matching) {
    for (const op of rule.ops) {
      const key = canonicalHeaderName(op.name);
      if (op.type === 'detach') {
        delete headers[key];
      } else if (headers[key] !== undefined) {
        headers[key] = `${headers[key]}, ${op.value}`;
      } else {
        headers[key] = op.value;
      }
    }
  }
  return headers;
}

function canonicalHeaderName(name) {
  return name
    .split('-')
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1).toLowerCase())
    .join('-');
}

function headerLookup(headers, name) {
  const wanted = name.toLowerCase();
  for (const [key, value] of Object.entries(headers)) {
    if (key.toLowerCase() === wanted) return value;
  }
  return undefined;
}

function formatRule(pattern, ops) {
  const lines = [pattern];
  for (const op of ops) {
    if (op.type === 'detach') {
      lines.push(`  ! ${op.name}`);
    } else {
      lines.push(`  ${op.name}: ${op.value}`);
    }
  }
  return lines.join('\n');
}

function cacheOps(value) {
  return [
    { type: 'detach', name: 'Cache-Control' },
    { type: 'set', name: 'Cache-Control', value },
  ];
}

function mergeRule(ruleMap, pattern, ops) {
  const existing = ruleMap.get(pattern);
  if (!existing) {
    ruleMap.set(pattern, { pattern, ops: [...ops] });
    return;
  }
  for (const op of ops) {
    existing.ops = existing.ops.filter(
      (prev) => !(prev.type === op.type && prev.name.toLowerCase() === op.name.toLowerCase()),
    );
    existing.ops.push(op);
  }
}

function concretePathFromFirebaseSource(source) {
  const concrete = source
    .replace(/^\*\*\//, '/')
    .replaceAll('/**', '/example')
    .replaceAll('**', 'example')
    .replaceAll('*', 'example');
  return concrete.startsWith('/') ? concrete : `/${concrete}`;
}

function samplePathsForFirebase(hosting) {
  const samples = new Set([
    '/',
    '/index.html',
    '/about',
    '/about/priests/example',
    '/main.dart.js',
    '/main.abc123def456.dart.js',
    '/main.abc123def456.dart.wasm',
    '/main.abc123def456.dart.mjs',
    '/main.dart.js_1.part.js',
    '/flutter_bootstrap.js',
    '/flutter.js',
    '/canvaskit/canvaskit.js',
    '/canvaskit/canvaskit.wasm',
    '/canvaskit/skwasm.js',
    '/canvaskit/skwasm.wasm',
    '/canvaskit/chromium/canvaskit.js',
    '/canvaskit/chromium/canvaskit.wasm',
    '/assets/fonts/MaterialIcons-Regular.abc123def456.otf',
    '/assets/FontManifest.json',
    '/assets/foo.png',
    '/manifest.json',
    '/data/readings/2026-12-19.json',
    '/.well-known/assetlinks.json',
    '/app/android/version.json',
    '/app/android/church-portal-arm64.apk',
  ]);
  for (const rule of hosting.headers ?? []) {
    if (rule.source === '**') continue;
    for (const expanded of expandFirebaseSource(rule.source)) {
      samples.add(concretePathFromFirebaseSource(expanded));
    }
  }
  return [...samples];
}

function repairCacheHeader(ruleMap, urlPath, expected, actual) {
  const expectedCache = headerLookup(expected, 'Cache-Control');
  const actualCache = headerLookup(actual, 'Cache-Control');
  if (!expectedCache || expectedCache === actualCache) return false;
  mergeRule(ruleMap, urlPath, cacheOps(expectedCache));
  return true;
}

function repairOtherHeaders(ruleMap, urlPath, expected, actual) {
  let repaired = false;
  for (const [name, value] of Object.entries(expected)) {
    if (name.toLowerCase() === 'cache-control') continue;
    if (headerLookup(actual, name) === value) continue;
    mergeRule(ruleMap, urlPath, [{ type: 'set', name, value }]);
    repaired = true;
  }
  return repaired;
}

function repairOnePath(ruleMap, hosting, rules, urlPath) {
  const expected = evaluateFirebaseHeaders(hosting, urlPath);
  const actual = evaluateCloudflareHeaders(rules, urlPath);
  const cacheRepaired = repairCacheHeader(ruleMap, urlPath, expected, actual);
  const otherRepaired = repairOtherHeaders(ruleMap, urlPath, expected, actual);
  return cacheRepaired || otherRepaired;
}

function repairParityPass(ruleMap, hosting, samples) {
  const rules = [...ruleMap.values()];
  let repaired = false;
  for (const urlPath of samples) {
    if (repairOnePath(ruleMap, hosting, rules, urlPath)) repaired = true;
  }
  return repaired;
}

function repairParity(ruleMap, hosting) {
  const samples = samplePathsForFirebase(hosting);
  for (let pass = 0; pass < 8; pass += 1) {
    if (!repairParityPass(ruleMap, hosting, samples)) return;
  }
  throw new Error('Unable to repair Cloudflare _headers parity with firebase.json');
}

function splitCatchAllHeaders(catchAll) {
  const securityOps = [];
  let defaultCache = DEFAULT_CACHE_CONTROL;
  for (const header of catchAll.headers ?? []) {
    if (header.key.toLowerCase() === 'cache-control') {
      defaultCache = header.value;
    } else {
      securityOps.push({ type: 'set', name: header.key, value: header.value });
    }
  }
  return { securityOps, defaultCache };
}

function addDefaultCacheRules(ruleMap, defaultCache) {
  for (const pattern of [...LEFTOVER_CACHE_PATTERNS, ...SPA_FALLBACK_CACHE_PATHS]) {
    mergeRule(ruleMap, pattern, cacheOps(defaultCache));
  }
}

function opsForFirebaseRule(rule) {
  const cacheHeader = (rule.headers ?? []).find((header) => header.key.toLowerCase() === 'cache-control');
  const otherHeaders = (rule.headers ?? []).filter((header) => header.key.toLowerCase() !== 'cache-control');
  const ops = [];
  if (cacheHeader) ops.push(...cacheOps(cacheHeader.value));
  for (const header of otherHeaders) {
    ops.push({ type: 'set', name: header.key, value: header.value });
  }
  return ops;
}

function addExpandedFirebaseRule(ruleMap, expanded, ops) {
  const pattern = firebaseSourceToCloudflarePattern(expanded);
  if (pattern === '/*') return;
  mergeRule(ruleMap, pattern, ops);
}

function addFirebaseHeaderRules(ruleMap, hosting) {
  const rules = (hosting.headers ?? []).filter((rule) => rule.source !== '**');
  for (const rule of rules) {
    const ops = opsForFirebaseRule(rule);
    for (const expanded of expandFirebaseSource(rule.source)) {
      addExpandedFirebaseRule(ruleMap, expanded, ops);
    }
  }
}

function restoreCanvaskitScriptCache(ruleMap, hosting) {
  // `/canvaskit/*` sorts after `/*.js` / `/*.mjs` / `/*.wasm`, so mirror
  // whichever of `canvaskit/**` or `**/*.@(js|mjs|wasm)` appears last in
  // firebase.json (currently `canvaskit/**` with `no-cache`).
  const headers = hosting.headers ?? [];
  const canvaskitIdx = headers.findIndex((rule) => rule.source === 'canvaskit/**');
  const scriptIdx = headers.findIndex((rule) => rule.source === '**/*.@(js|mjs|wasm)');
  const winningRule = canvaskitIdx > scriptIdx ? headers[canvaskitIdx] : headers[scriptIdx];
  const winningCache = winningRule?.headers?.find(
    (header) => header.key.toLowerCase() === 'cache-control',
  )?.value;
  if (!winningCache) return;
  for (const pattern of ['/canvaskit/*', '/canvaskit/*.js', '/canvaskit/*.mjs', '/canvaskit/*.wasm']) {
    mergeRule(ruleMap, pattern, cacheOps(winningCache));
  }
}

function renderHeadersFile(ruleMap) {
  const rules = [...ruleMap.values()].sort((a, b) => compareUtf8(a.pattern, b.pattern));
  if (rules.length > MAX_HEADER_RULES) {
    throw new Error(`Generated ${rules.length} _headers rules; Cloudflare allows ${MAX_HEADER_RULES}`);
  }
  const text = `${rules.map((rule) => formatRule(rule.pattern, rule.ops)).join('\n\n')}\n`;
  for (const line of text.split(/\r?\n/)) {
    if (line.length > MAX_HEADER_LINE_LENGTH) {
      throw new Error(`Generated _headers line exceeds ${MAX_HEADER_LINE_LENGTH} characters`);
    }
  }
  return text;
}

export function generateCloudflareHeaders(firebaseJson) {
  const hosting = readAppHosting(firebaseJson);
  const catchAll = (hosting.headers ?? []).find((rule) => rule.source === '**');
  if (!catchAll) {
    throw new Error('firebase.json hosting headers must include a ** catch-all');
  }

  const ruleMap = new Map();
  const { securityOps, defaultCache } = splitCatchAllHeaders(catchAll);
  mergeRule(ruleMap, '/*', securityOps);
  addDefaultCacheRules(ruleMap, defaultCache);
  addFirebaseHeaderRules(ruleMap, hosting);
  restoreCanvaskitScriptCache(ruleMap, hosting);
  repairParity(ruleMap, hosting);
  return renderHeadersFile(ruleMap);
}

export function resolveCliBuildDir(repoRoot, requested) {
  const buildDir = path.resolve(repoRoot, requested || path.join('build', 'web'));
  const allowedRoot = path.resolve(repoRoot, 'build');
  const relative = path.relative(allowedRoot, buildDir);
  if (relative.startsWith('..') || path.isAbsolute(relative)) {
    throw new Error('CLI build directory must stay inside build/');
  }
  return buildDir;
}

function walkFiles(dir, files = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const abs = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      walkFiles(abs, files);
    } else if (entry.isFile()) {
      files.push(abs);
    }
  }
  return files;
}

function isNonPublicPagesFile(buildDir, absPath) {
  const rel = path.relative(buildDir, absPath).split(path.sep).join('/');
  if (rel === '.well-known/assetlinks.json' || rel.startsWith('.well-known/')) {
    return false;
  }
  const base = path.basename(absPath);
  return (
    base.endsWith('.map') ||
    base.endsWith('.test.mjs') ||
    base === 'README.md' ||
    base === '.last_build_id'
  );
}

export function stripNonPublicPagesFiles(buildDir) {
  const removed = [];
  for (const file of walkFiles(buildDir)) {
    if (isNonPublicPagesFile(buildDir, file)) {
      fs.rmSync(file, { force: true });
      removed.push(path.relative(buildDir, file));
    }
  }
  return removed;
}

const SUBDIR_NOT_FOUND_DIRS = ['app', 'data'];
const SUBDIR_NOT_FOUND_HTML =
  '<!doctype html><html lang="en"><meta charset="utf-8"><title>404 Not Found</title><body><h1>404 Not Found</h1></body></html>\n';

function writeSubdirNotFoundPages(buildDir) {
  const written = [];
  for (const dir of SUBDIR_NOT_FOUND_DIRS) {
    const absDir = path.join(buildDir, dir);
    fs.mkdirSync(absDir, { recursive: true });
    const absFile = path.join(absDir, '404.html');
    fs.writeFileSync(absFile, SUBDIR_NOT_FOUND_HTML);
    written.push(path.relative(buildDir, absFile));
  }
  return written;
}

export function prepareCloudflarePagesAssets({
  buildDir,
  firebaseJsonPath,
}) {
  if (!fs.existsSync(buildDir)) {
    throw new Error(`Build directory does not exist: ${buildDir}`);
  }
  const notFoundPage = path.join(buildDir, '404.html');
  if (fs.existsSync(notFoundPage)) {
    throw new Error('build/web/404.html disables Cloudflare Pages SPA fallback; remove it');
  }
  const firebaseJson = JSON.parse(fs.readFileSync(firebaseJsonPath, 'utf8'));
  const headers = generateCloudflareHeaders(firebaseJson);
  fs.writeFileSync(path.join(buildDir, '_headers'), headers);
  const removed = stripNonPublicPagesFiles(buildDir);
  const notFoundPages = writeSubdirNotFoundPages(buildDir);
  const assetLinks = path.join(buildDir, '.well-known', 'assetlinks.json');
  return {
    headersPath: path.join(buildDir, '_headers'),
    removed,
    notFoundPages,
    hasAssetLinks: fs.existsSync(assetLinks),
  };
}

function isDirectRun() {
  const entry = process.argv[1] && path.resolve(process.argv[1]);
  return entry === fileURLToPath(import.meta.url);
}

if (isDirectRun()) {
  const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const buildDir = resolveCliBuildDir(repoRoot, process.argv[2]);
  const result = prepareCloudflarePagesAssets({
    buildDir,
    firebaseJsonPath: path.join(repoRoot, 'firebase.json'),
  });
  process.stdout.write(
    `Wrote ${result.headersPath}; stripped ${result.removed.length} non-public file(s)\n`,
  );
}
