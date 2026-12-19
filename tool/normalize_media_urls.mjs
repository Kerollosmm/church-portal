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
  /^\/media\/(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*(?:[?#][^\s\x1f]*)?$/;

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value) && !(value instanceof Date);
}

/**
 * Converts a legacy first-party `/media/...` URL string to a relative
 * `/media/...` path. Returns the input unchanged for all other strings.
 */
export function normalizeMediaUrlString(value) {
  if (typeof value !== 'string') return value;
  const trimmed = value.trim();
  for (const prefix of LEGACY_MEDIA_PREFIXES) {
    if (!trimmed.startsWith(prefix)) continue;
    const relative = `/media/${trimmed.slice(prefix.length)}`;
    if (relative.length <= 500 && SAFE_MEDIA_PATH_RE.test(relative)) {
      return relative;
    }
    return value;
  }
  return value;
}

/**
 * Normalizes segment 3 (the image URL) inside an encoded `pages.blocks` string
 * starting with `image\u001f`, leaving all other block types untouched.
 */
export function normalizePageBlockString(value) {
  if (typeof value !== 'string' || !value.startsWith(IMAGE_BLOCK_PREFIX)) return value;
  const parts = value.split(BLOCK_SEP);
  if (parts.length < 4) return value;
  const nextUrl = normalizeMediaUrlString(parts[3]);
  if (nextUrl === parts[3]) return value;
  parts[3] = nextUrl;
  return parts.join(BLOCK_SEP);
}

function normalizeArray(arr, { isBlocks = false, fieldPath, diffs }) {
  let changed = false;
  const next = arr.map((item, idx) => {
    const itemPath = `${fieldPath}[${idx}]`;
    if (isBlocks && typeof item === 'string') {
      const updated = normalizePageBlockString(item);
      if (updated !== item) {
        changed = true;
        diffs.push({ path: itemPath, before: item, after: updated });
      }
      return updated;
    }
    const res = normalizeValueInternal(item, itemPath, diffs);
    if (res.changed) changed = true;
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
    if (res.changed) changed = true;
    next[k] = res.value;
  }
  return { changed, value: changed ? next : obj };
}

function normalizeValueInternal(value, fieldPath, diffs) {
  if (typeof value === 'string') {
    const updated = normalizeMediaUrlString(value);
    if (updated !== value) {
      diffs.push({ path: fieldPath, before: value, after: updated });
      return { changed: true, value: updated };
    }
    return { changed: false, value };
  }
  if (Array.isArray(value)) {
    return normalizeArray(value, { fieldPath, diffs });
  }
  if (isPlainObject(value)) {
    return normalizeObject(value, fieldPath, diffs);
  }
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
    const res = collection === 'pages' && key === 'blocks' && Array.isArray(val)
      ? normalizeArray(val, { isBlocks: true, fieldPath: key, diffs })
      : normalizeValueInternal(val, key, diffs);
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

async function applyDocUpdate({ projectId, token, docPath, result, updateTime, fetchImpl }) {
  const maskFields = Object.keys(result.updates);
  await patchDoc(projectId, token, docPath, result.updates, maskFields, updateTime || null, fetchImpl);
}

function logDiffs(docPath, diffs, apply) {
  const verb = apply ? 'UPDATE' : 'WOULD UPDATE';
  console.log(`[${verb}] ${docPath} (${diffs.length} change${diffs.length === 1 ? '' : 's'})`);
  for (const d of diffs) {
    console.log(`  - ${d.path}: ${d.before} -> ${d.after}`);
  }
}

async function processDoc({ projectId, token, docPath, collection, data, updateTime, apply, fetchImpl, stats }) {
  stats.scanned += 1;
  const result = normalizeDocFields(data, { collection });
  if (!result.changed) return;
  stats.affected += 1;
  stats.fieldsChanged += result.diffs.length;
  logDiffs(docPath, result.diffs, apply);
  if (apply) {
    await applyDocUpdate({ projectId, token, docPath, result, updateTime, fetchImpl });
    stats.updated += 1;
  }
}

export async function runMigration({ apply = false, fetchImpl = fetch } = {}) {
  const sa = loadServiceAccount();
  const projectId = process.env.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';
  const token = await getCachedAccessToken(sa, null, fetchImpl);
  const stats = { scanned: 0, affected: 0, fieldsChanged: 0, updated: 0 };

  for (const collection of TARGET_COLLECTIONS) {
    const docs = await listAllDocs(projectId, token, collection, fetchImpl);
    for (const doc of docs) {
      await processDoc({
        projectId,
        token,
        docPath: `${collection}/${doc.id}`,
        collection,
        data: doc.data,
        updateTime: doc.updateTime,
        apply,
        fetchImpl,
        stats,
      });
    }
  }

  const settingsMap = await batchGetDocs(projectId, token, TARGET_SETTINGS_DOCS, fetchImpl);
  for (const [docPath, info] of settingsMap.entries()) {
    if (!info.data) continue;
    await processDoc({
      projectId,
      token,
      docPath,
      collection: 'settings',
      data: info.data,
      updateTime: info.updateTime,
      apply,
      fetchImpl,
      stats,
    });
  }

  const modeLabel = apply ? 'APPLY' : 'DRY-RUN';
  console.log(
    `[${modeLabel}] scanned=${stats.scanned} affected=${stats.affected} fields=${stats.fieldsChanged} updated=${stats.updated}`,
  );
  return stats;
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
