// Zero-dependency Web-API bounded-concurrency worker pool.
// Maintains up to `limit` in-flight tasks, preserves input-order result mapping,
// and settles all launched tasks without leaving unhandled promise rejections.

export const DEFAULT_CONCURRENCY = 4;

function normalizeItems(items) {
  if (Array.isArray(items)) return items;
  return items ? Array.from(items) : [];
}

function resolveConcurrency(limit, itemCount) {
  const parsed = Number.isFinite(limit) ? Math.floor(limit) : DEFAULT_CONCURRENCY;
  return Math.max(1, Math.min(itemCount, parsed));
}

async function runPoolWorker(state, fn) {
  while (!state.hasError && state.nextIndex < state.list.length) {
    const idx = state.nextIndex++;
    try {
      state.results[idx] = await fn(state.list[idx], idx);
    } catch (err) {
      if (!state.hasError) {
        state.hasError = true;
        state.firstError = err;
      }
      return;
    }
  }
}

/**
 * Runs an async callback over `items` with at most `limit` concurrent invocations.
 *
 * @template T, R
 * @param {Iterable<T>} items Input items to process.
 * @param {number} [limit=4] Maximum number of concurrent in-flight tasks.
 * @param {(item: T, index: number) => Promise<R> | R} fn Async task function.
 * @returns {Promise<R[]>} Results mapped in the exact input order.
 */
export async function runWithConcurrency(items, limit, fn) {
  const list = normalizeItems(items);
  if (list.length === 0) return [];

  const concurrency = resolveConcurrency(limit, list.length);
  const state = {
    list,
    results: new Array(list.length),
    nextIndex: 0,
    hasError: false,
    firstError: undefined,
  };

  await Promise.all(
    Array.from({ length: concurrency }, () => runPoolWorker(state, fn)),
  );
  if (state.hasError) throw state.firstError;
  return state.results;
}
