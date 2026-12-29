#!/usr/bin/env node
/**
 * Adds the always-present keys (#143, ADR-094) to existing content documents
 * so the public filtered queries
 *   where('visible', '==', true).where('deletedAt', '==', null)   (content + pages)
 *   where('active',  '==', true).where('deletedAt', '==', null)   (seasons)
 * can see them. Firestore equality filters never match a document that lacks
 * the field, so a legacy document without `visible` / `deletedAt` would vanish.
 *
 * Only ABSENT keys are written; an existing value (visible: false, a soft
 * delete's deletedAt timestamp, active: false) is never changed. updatedAt /
 * updatedBy are not touched. Safe to re-run (idempotent).
 *
 * Auth (either):
 *   - Service account:  GOOGLE_APPLICATION_CREDENTIALS=/path/key.json node tool/backfill_visibility.js
 *   - ADC:              gcloud auth application-default login && node tool/backfill_visibility.js
 *
 * Options:
 *   --dry-run        (default) print per-collection counts, write nothing
 *   --apply          write the missing keys (WriteBatch, 400 per batch).
 *                    Each update is preconditioned on the snapshot's
 *                    lastUpdateTime so a concurrent admin edit is never
 *                    overwritten. A conflict re-reads and recomputes the
 *                    patch; a stale patch is never retried.
 *   --project <id>   Firebase project id (default: asafra-church-portal or $GCLOUD_PROJECT)
 *
 * Production runs need the owner's explicit OK.
 */

/** The 10 collections the public reads with the visible filter. */
const VISIBLE_COLLECTIONS = [
  'alerts', 'liturgies', 'meetings', 'activities', 'facilities',
  'priests', 'milestones', 'saints', 'categories', 'entries',
];
/** Every collection the backfill visits: content + seasons + pages + donations (deletedAt-only). */
const DONATIONS_COLLECTION = 'donations';
const COLLECTIONS = [...VISIBLE_COLLECTIONS, 'seasons', 'pages', DONATIONS_COLLECTION];
const CONTACT_MESSAGES_COLLECTION = 'contact_messages';
const BATCH_SIZE = 400;

/**
 * The fields [data] (a document of [col]) lacks, or null when it has them all.
 * Never returns a key the document already has, whatever its value.
 */
function missingPatch(col, data) {
  const d = data || {};
  const patch = {};
  if (!Object.prototype.hasOwnProperty.call(d, 'deletedAt')) patch.deletedAt = null;
  if (col === CONTACT_MESSAGES_COLLECTION || col === DONATIONS_COLLECTION) {
    return Object.keys(patch).length ? patch : null;
  }
  if (col === 'seasons') {
    if (!Object.prototype.hasOwnProperty.call(d, 'active')) patch.active = true;
  } else if (!Object.prototype.hasOwnProperty.call(d, 'visible')) {
    patch.visible = true;
  }
  return Object.keys(patch).length ? patch : null;
}

/**
 * Plans the writes for [docsByCol] (collection -> [{id, data, updateTime?}]).
 * Returns { counts: {col: {total, missing}}, writes: [{col, id, patch, updateTime}] }.
 */
function planBackfill(docsByCol, collections = COLLECTIONS) {
  const counts = {};
  const writes = [];
  for (const col of collections) {
    const docs = docsByCol[col] || [];
    let missing = 0;
    for (const { id, data, updateTime } of docs) {
      const patch = missingPatch(col, data);
      if (patch) {
        missing++;
        writes.push({ col, id, patch, updateTime: updateTime || null });
      }
    }
    counts[col] = { total: docs.length, missing };
  }
  return { counts, writes };
}

/** Splits [writes] into chunks of at most [size]. */
function chunk(writes, size = BATCH_SIZE) {
  const out = [];
  for (let i = 0; i < writes.length; i += size) out.push(writes.slice(i, i + size));
  return out;
}

/** True when [err] is a Firestore precondition / concurrent-write conflict. */
function isConflict(err) {
  const code = String((err && (err.code || err.status)) ?? '').toLowerCase();
  const msg = String((err && err.message) || '').toLowerCase();
  return (
    code === 'failed-precondition' ||
    code === '9' ||
    msg.includes('failed-precondition') ||
    msg.includes('does not match the required precondition')
  );
}

/**
 * Re-reads [writes] and returns a fresh plan: only still-missing keys, with
 * the current updateTime. Deleted docs and docs that now have every key are
 * dropped. Never returns a stale patch.
 */
async function refreshWrites(db, writes) {
  const next = [];
  for (const w of writes) {
    const snap = await db.collection(w.col).doc(w.id).get();
    if (!snap.exists) continue;
    const patch = missingPatch(w.col, snap.data());
    if (patch) next.push({ col: w.col, id: w.id, patch, updateTime: snap.updateTime });
  }
  return next;
}

/**
 * Commits [part] with lastUpdateTime preconditions. On a conflict, re-reads
 * the affected docs, recomputes patches, and retries (up to [maxAttempts]).
 */
async function commitPart(db, part, maxAttempts = 5) {
  let pending = part;
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    const batch = db.batch();
    for (const { col, id, patch, updateTime } of pending) {
      const ref = db.collection(col).doc(id);
      if (updateTime) {
        batch.update(ref, patch, { lastUpdateTime: updateTime });
      } else {
        batch.update(ref, patch);
      }
    }
    try {
      await batch.commit();
      return pending.length;
    } catch (err) {
      if (!isConflict(err) || attempt === maxAttempts) throw err;
      pending = await refreshWrites(db, pending);
      if (!pending.length) return 0;
    }
  }
  return 0;
}

function parseCliOptions(args) {
  const opt = (n) => {
    const i = args.indexOf(n);
    return i >= 0 ? args[i + 1] : undefined;
  };
  const apply = args.includes('--apply');
  if (apply && args.includes('--dry-run')) {
    console.error('--apply and --dry-run cannot be combined.');
    process.exit(2);
  }
  const projectId = opt('--project') || process.env.GCLOUD_PROJECT || 'asafra-church-portal';
  const targetCols = args.includes('--contact-messages')
    ? [CONTACT_MESSAGES_COLLECTION]
    : args.includes('--donations')
      ? [DONATIONS_COLLECTION]
      : COLLECTIONS;
  return { apply, projectId, targetCols };
}

async function main() {
  const { apply, projectId, targetCols } = parseCliOptions(process.argv.slice(2));
  // Required lazily so the unit tests run without firebase-admin installed.
  const admin = require('firebase-admin');
  admin.initializeApp({ projectId });
  const db = admin.firestore();

  const docsByCol = {};
  for (const col of targetCols) {
    const snap = await db.collection(col).get();
    docsByCol[col] = snap.docs.map((d) => ({ id: d.id, data: d.data(), updateTime: d.updateTime }));
  }
  const { counts, writes } = planBackfill(docsByCol, targetCols);
  console.log(`project ${projectId} — ${apply ? 'APPLY' : 'dry run'}`);
  for (const col of targetCols) {
    console.log(`  ${col.padEnd(16)} ${String(counts[col].total).padStart(4)} docs, ${counts[col].missing} need backfill`);
  }
  if (!writes.length) {
    console.log('0 docs need backfill');
    return;
  }
  console.log(`${writes.length} docs need backfill`);
  if (!apply) {
    console.log('Dry run: nothing written. Re-run with --apply to write the missing keys.');
    return;
  }
  let written = 0;
  for (const part of chunk(writes)) {
    written += await commitPart(db, part);
  }
  console.log(`Backfilled ${written} docs. Run again with --dry-run: it must report 0 docs need backfill.`);
}

module.exports = {
  VISIBLE_COLLECTIONS,
  COLLECTIONS,
  CONTACT_MESSAGES_COLLECTION,
  DONATIONS_COLLECTION,
  BATCH_SIZE,
  missingPatch,
  planBackfill,
  chunk,
  isConflict,
  refreshWrites,
  commitPart,
};

if (require.main === module) {
  main().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}
