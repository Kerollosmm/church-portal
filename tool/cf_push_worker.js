// Cloudflare Worker entrypoint for push sender & daily maintenance (ADR-059, ADR-060, ADR-063, ADR-095)
// plus POST /assistant (Workers Free). Cron triggers:
// 1. Delivery Cron: */15 * * * * (runs push_sender.js)
// 2. Queue Drain Cron: 7,22,37,52 * * * * (runs push_queue.js)
// 3. Reminder Planner Cron: 3 2,8,14,20 * * * (runs push_reminders.js)
// 4. Daily Maintenance Cron: 0 15,16 * * * (runs readings_syncer.js + 30-day trash purge across EET/EEST)

import { runPushSender } from './push_sender.js';
import { runPushQueueDrain } from './push_queue.js';
import { runPushReminderPlanner } from './push_reminders.js';
import { purgeExpiredTrash } from './push_daily.js';
import { syncDailyReadingsAndSynaxarium } from './readings_syncer.js';
import { handleAssistantRefreshRequest, handleAssistantRequest } from './assistant_worker.js';
import { refreshAssistantGrounding } from './assistant_grounding.js';
import { handlePushQueueRequest, isAllowedOrigin } from './push_queue_http.js';
import { buildSentryStoreRequest, reportWorkerSentryEvent, scrubSentryText } from './worker_sentry.js';

export { buildSentryStoreRequest };

async function reportWorkerError(env, err, section) {
  console.error(`${section} execution error:`, scrubSentryText(err?.message || err));
  await reportWorkerSentryEvent(env, err, section, { cooldownMs: 0 });
}

function sectionForPath(path) {
  if (path === '/push-queue') return 'push_queue_http';
  if (path === '/assistant/refresh') return 'assistant_refresh';
  return 'assistant';
}

function internalErrorResponse(request, env, path) {
  const headers = { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' };
  if (path === '/push-queue' || path === '/assistant/refresh') {
    headers.vary = 'Origin';
    const origin = request.headers.get('origin') || '';
    if (isAllowedOrigin(origin, env)) headers['access-control-allow-origin'] = origin;
  }
  return new Response(JSON.stringify({ error: 'internal_error' }), { status: 500, headers });
}

const CRON4_SUBREQUEST_LEDGER_MAX = 45;
const MIN_GROUNDING_SUBREQUESTS = 13;

async function runGroundingRefreshSafe(env, opts = {}) {
  if (!env?.FIREBASE_SERVICE_ACCOUNT || !env?.PUSH_KV) return;
  try {
    await refreshAssistantGrounding(env, opts);
  } catch (err) {
    await reportWorkerError(env, err, 'assistant_grounding');
  }
}

async function runReminderPlannerWithGrounding(env) {
  await runPushReminderPlanner(env, {});
  await runGroundingRefreshSafe(env, {});
}

function _syncCron4Ledger(ledger) {
  if (ledger.tracker.count > ledger.count) {
    ledger.count = ledger.tracker.count;
  }
}

function _didTrashExecuteWrites(summary, ledger) {
  if (ledger?.hadWrites) return true;
  return Boolean(
    summary &&
      (summary.purgedCount > 0 ||
        summary.mediaDeletedCount > 0 ||
        summary.mediaRefsUpdatedCount > 0 ||
        summary.skippedConflicts > 0),
  );
}

async function runDailyMaintenance(env) {
  const tracker = { count: 0 };
  const ledger = { count: 0, max: CRON4_SUBREQUEST_LEDGER_MAX, tracker, hadWrites: false };
  const baseFetch = globalThis.fetch;
  const countedFetch = (url, init) => {
    if (tracker.count >= ledger.max) {
      return Promise.reject(new Error(`Cron 4 subrequest ledger exhausted (${ledger.max})`));
    }
    tracker.count++;
    return baseFetch(url, init);
  };

  try {
    await syncDailyReadingsAndSynaxarium(env, { fetchImpl: countedFetch });
  } catch (err) {
    await reportWorkerError(env, err, 'readings_syncer');
  }
  _syncCron4Ledger(ledger);

  // Runs sequentially after readings sync so the cached OAuth token is reused
  // and readings failures never block daily 30-day trash cleanup (#146).
  let trashSummary = null;
  try {
    trashSummary = await purgeExpiredTrash(env, {
      fetchImpl: countedFetch,
      subrequestBudget: ledger,
    });
  } catch (err) {
    await reportWorkerError(env, err, 'trash_purge');
  }
  _syncCron4Ledger(ledger);

  // Cron 3 refreshes grounding 4x/day; skip Cron 4 grounding if trash cleanup
  // executed writes or remaining ledger headroom is below the grounding cost.
  if (!_didTrashExecuteWrites(trashSummary, ledger) && ledger.max - ledger.count >= MIN_GROUNDING_SUBREQUESTS) {
    await runGroundingRefreshSafe(env, {
      fetchImpl: countedFetch,
      subrequestBudget: ledger,
    });
  }
}

export default {
  async fetch(request, env, ctx) {
    let path = '/';
    try {
      path = new URL(request.url).pathname.replace(/\/$/, '') || '/';
      if (path === '/push-queue') {
        return await handlePushQueueRequest(request, env, ctx);
      }
      if (path === '/assistant/refresh') {
        return await handleAssistantRefreshRequest(request, env, ctx);
      }
      return await handleAssistantRequest(request, env, ctx);
    } catch (err) {
      const report = reportWorkerError(env, err, sectionForPath(path));
      if (typeof ctx?.waitUntil === 'function') {
        ctx.waitUntil(report);
      } else {
        await report;
      }
      return internalErrorResponse(request, env, path);
    }
  },

  async scheduled(event, env, ctx) {
    const cron = event.cron;
    let runner;
    let section = 'push_worker';

    if (cron === '7,22,37,52 * * * *') {
      // Pass {} options; Workers ExecutionContext (ctx) is not the runner options bag.
      runner = runPushQueueDrain(env, {});
      section = 'push_queue_drain';
    } else if (cron === '3 2,8,14,20 * * *') {
      runner = runReminderPlannerWithGrounding(env);
      section = 'push_reminder_planner';
    } else if (cron === '0 15,16 * * *' || cron === '0 15 * * *' || cron === '0 16 * * *') {
      runner = runDailyMaintenance(env);
      section = 'trash_purge';
    } else {
      // Default to delivery sender: */15 * * * *
      runner = runPushSender(env, { trigger: 'cron' });
      section = 'push_sender';
    }

    ctx.waitUntil(
      runner.catch((err) => reportWorkerError(env, err, section)),
    );
  },
};
