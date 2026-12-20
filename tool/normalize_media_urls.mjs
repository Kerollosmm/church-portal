#!/usr/bin/env node
/**
 * One-time, idempotent migration script to convert legacy site-hosted `/media/`
 * URLs in Firestore documents to domain-independent relative `/media/...` paths.
 *
 * Usage:
 *   node tool/normalize_media_urls.mjs             # --dry-run (default, read-only)
 *   node tool/normalize_media_urls.mjs --dry-run   # explicit read-only report
 *   node tool/normalize_media_urls.mjs --apply     # writes updates with updateTime precondition
 *
 * Auth (read from env, never committed):
 *   FIREBASE_SERVICE_ACCOUNT (JSON string) OR GOOGLE_APPLICATION_CREDENTIALS (path to JSON file)
 *
 * Collections scanned (discovered from lib/domain/media.dart & firestore.rules;
 * note: `news` is derived from `alerts`, not a standalone collection):
 *   alerts, seasons, liturgies, meetings, activities, facilities, priests,
 *   milestones, saints, categories, entries, pages, donations
 *   plus settings/church (heroImageUrl).
 */
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import {
  batchGetDocs,
  getCachedAccessToken,
  listCollectionPage,
  patchDoc,
} from './firestore_rest.js';

export const LEGACY_MEDIA_PREFIXES = [
  'https://maximos-domadios-church.web.app/media/',
  'https://maximos-domadios-church.firebaseapp.com/media/',
  'https://asafra-church-portal.web.app/media/',
];

export const TARGET_COLLECTIONS = [
  'alerts',
  'seasons',
  'liturgies',
  'meetings',
  'activities',
  'facilities',
  'priests',
  'milestones',
  'saints',
  'categories',
  'entries',
  'pages',
  'donations',
];

export const TARGET_SETTINGS_DOCS = ['settings/church'];

const BLOCK_SEP = '\u001f';
const IMAGE_BLOCK_PREFIX = `image${BLOCK_SEP}`;
const SAFE_MEDIA_PATH_RE =
  /^\/media\/(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*(?:[?#]\S*)?$/;

function isPlainObject(value) {
  if (!value || typeof value !== 'object') return false;
  if (Array.isArray(value)) return false;
  return !(value instanceof Date);
}

function stripLegacyPrefix(trimmed) {
  const prefix = LEGACY_MEDIA_PREFIXES.find((p) => trimmed.startsWith(p));
  return prefix ? `/media/${trimmed.slice(prefix.length)}` : null;
}

function isSafeRelativeMediaPath(relative) {
  if (relative.length > 500) return false;
  if (relative.includes(BLOCK_SEP)) return false;
  return SAFE_MEDIA_PATH_RE.test(relative);
}

/**
 * Converts a legacy first-party `/media/...` URL string to a relative
 * `/media/...` path. Returns the input unchanged for all other strings.
 */
export function normalizeMediaUrlString(value) {
  if (typeof value !== 'string') return value;
  const relative = stripLegacyPrefix(value.trim());
  if (!relative) return value;
  return isSafeRelativeMediaPath(relative) ? relative : value;
}

/**
 * Normalizes segment 3 (the image URL) inside an encoded `pages.blocks` string
 * starting with `image\u001f`, leaving all other block types untouched.
 */
export function normalizePageBlockString(value) {
  if (typeof value !== 'string') return value;
  if (!value.startsWith(IMAGE_BLOCK_PREFIX)) return value;
  const parts = value.split(BLOCK_SEP);
  if (parts.length < 4) return value;
  const nextUrl = normalizeMediaUrlString(parts[3]);
  if (nextUrl === parts[3]) return value;
  parts[3] = nextUrl;
  return parts.join(BLOCK_SEP);
}

function normalizeArrayItem(item, itemPath, isBlocks, diffs) {
  if (isBlocks && typeof item === 'string') {
    const updated = normalizePageBlockString(item);
    if (updated === item) return { changed: false, value: item };
    diffs.push({ path: itemPath, before: item, after: updated });
    return { changed: true, value: updated };
  }
  return normalizeValueInternal(item, itemPath, diffs);
}

function normalizeArray(arr, { isBlocks = false, fieldPath, diffs }) {
  let changed = false;
  const next = arr.map((item, idx) => {
    const res = normalizeArrayItem(item, `${fieldPath}[${idx}]`, isBlocks, diffs);
    changed = changed || res.changed;
    return res.value;
  });
  return { changed, value: changed ? next : arr };
}

function normalizeObject(obj, fieldPath, diffs) {
  let changed = false;
  const next = {};
  for (const [k, v] of Object.entries(obj)) {
    const childPath = fieldPath ? `${fieldPath}.${k}` : k;
    const res = normalizeValueInternal(v, childPath, diffs);
    changed = changed || res.changed;
    next[k] = res.value;
  }
  return { changed, value: changed ? next : obj };
}

function normalizeStringValue(value, fieldPath, diffs) {
  const updated = normalizeMediaUrlString(value);
  if (updated === value) return { changed: false, value };
  diffs.push({ path: fieldPath, before: value, after: updated });
  return { changed: true, value: updated };
}

function normalizeValueInternal(value, fieldPath, diffs) {
  if (typeof value === 'string') return normalizeStringValue(value, fieldPath, diffs);
  if (Array.isArray(value)) return normalizeArray(value, { fieldPath, diffs });
  if (isPlainObject(value)) return normalizeObject(value, fieldPath, diffs);
  return { changed: false, value };
}

/**
 * Pure recursive normalizer for any Firestore field value (strings, arrays, maps).
 * Does not mutate its input.
 */
export function normalizeValue(value) {
  const diffs = [];
  const res = normalizeValueInternal(value, '', diffs);
  return { changed: res.changed, value: res.value, diffs };
}

function isPagesBlocksField(collection, key, val) {
  return collection === 'pages' && key === 'blocks' && Array.isArray(val);
}

function normalizeTopLevelField(collection, key, val, diffs) {
  if (isPagesBlocksField(collection, key, val)) {
    return normalizeArray(val, { isBlocks: true, fieldPath: key, diffs });
  }
  return normalizeValueInternal(val, key, diffs);
}

/**
 * Computes top-level field updates and detailed diffs for one Firestore document.
 * Handles encoded `pages.blocks` image blocks as well as nested image/gallery maps
 * and legacy scalar URL fields (`photoUrl`, `heroImageUrl`, etc.).
 */
export function normalizeDocFields(data, { collection = '' } = {}) {
  if (!isPlainObject(data)) return { changed: false, updates: {}, diffs: [] };
  const updates = {};
  const diffs = [];
  for (const [key, val] of Object.entries(data)) {
    const res = normalizeTopLevelField(collection, key, val, diffs);
    if (res.changed) updates[key] = res.value;
  }
  return {
    changed: Object.keys(updates).length > 0,
    updates,
    diffs,
  };
}

export function parseCliArgs(argv) {
  const hasDryRun = argv.includes('--dry-run');
  const hasApply = argv.includes('--apply');
  if (hasDryRun && hasApply) {
    throw new Error('Pass either --dry-run or --apply, not both');
  }
  return { apply: hasApply };
}

function loadServiceAccount() {
  if (process.env.FIREBASE_SERVICE_ACCOUNT) {
    return JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
  }
  const credPath = process.env.GOOGLE_APPLICATION_CREDENTIALS;
  if (credPath) {
    return JSON.parse(fs.readFileSync(credPath, 'utf8'));
  }
  throw new Error('Missing credentials: set FIREBASE_SERVICE_ACCOUNT or GOOGLE_APPLICATION_CREDENTIALS');
}

async function listAllDocs(projectId, token, collectionId, fetchImpl) {
  const all = [];
  let pageToken = null;
  do {
    const page = await listCollectionPage(projectId, token, collectionId, 100, pageToken, fetchImpl);
    all.push(...page.docs);
    pageToken = page.nextPageToken;
  } while (pageToken);
  return all;
}

async function applyDocUpdate(ctx, docPath, result, updateTime) {
  const maskFields = Object.keys(result.updates);
  await patchDoc(
    ctx.projectId,
    ctx.token,
    docPath,
    result.updates,
    maskFields,
    updateTime || null,
    ctx.fetchImpl,
  );
}

function logDiffs(docPath, diffs, apply) {
  const verb = apply ? 'UPDATE' : 'WOULD UPDATE';
  console.log(`[${verb}] ${docPath} (${diffs.length} change${diffs.length === 1 ? '' : 's'})`);
  for (const d of diffs) {
    console.log(`  - ${d.path}: ${d.before} -> ${d.after}`);
  }
}

async function processDoc(ctx, { docPath, collection, data, updateTime }) {
  ctx.stats.scanned += 1;
  const result = normalizeDocFields(data, { collection });
  if (!result.changed) return;
  ctx.stats.affected += 1;
  ctx.stats.fieldsChanged += result.diffs.length;
  logDiffs(docPath, result.diffs, ctx.apply);
  if (!ctx.apply) return;
  await applyDocUpdate(ctx, docPath, result, updateTime);
  ctx.stats.updated += 1;
}

async function scanCollectionDocs(ctx, collection) {
  const docs = await listAllDocs(ctx.projectId, ctx.token, collection, ctx.fetchImpl);
  for (const doc of docs) {
    await processDoc(ctx, {
      docPath: `${collection}/${doc.id}`,
      collection,
      data: doc.data,
      updateTime: doc.updateTime,
    });
  }
}

async function scanSettingsDocs(ctx) {
  const settingsMap = await batchGetDocs(ctx.projectId, ctx.token, TARGET_SETTINGS_DOCS, ctx.fetchImpl);
  for (const [docPath, info] of settingsMap.entries()) {
    if (!info.data) continue;
    await processDoc(ctx, {
      docPath,
      collection: 'settings',
      data: info.data,
      updateTime: info.updateTime,
    });
  }
}

export async function runMigration({ apply = false, fetchImpl = fetch } = {}) {
  const sa = loadServiceAccount();
  const projectId = process.env.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';
  const token = await getCachedAccessToken(sa, null, fetchImpl);
  const ctx = {
    projectId,
    token,
    apply,
    fetchImpl,
    stats: { scanned: 0, affected: 0, fieldsChanged: 0, updated: 0 },
  };

  for (const collection of TARGET_COLLECTIONS) {
    await scanCollectionDocs(ctx, collection);
  }
  await scanSettingsDocs(ctx);

  const modeLabel = apply ? 'APPLY' : 'DRY-RUN';
  console.log(
    `[${modeLabel}] scanned=${ctx.stats.scanned} affected=${ctx.stats.affected} fields=${ctx.stats.fieldsChanged} updated=${ctx.stats.updated}`,
  );
  return ctx.stats;
}

const isDirectRun =
  Boolean(process.argv[1]) && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);

if (isDirectRun) {
  const { apply } = parseCliArgs(process.argv.slice(2));
  runMigration({ apply }).catch((err) => {
    console.error(err);
    process.exitCode = 1;
  });
}
