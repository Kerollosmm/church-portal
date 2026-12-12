// Zero-dependency Web-API bounded-concurrency worker pool.
// Maintains up to `limit` in-flight tasks, preserves input-order result mapping,
// and settles all launched tasks without leaving unhandled promise rejections.

export const DEFAULT_CONCURRENCY = 4;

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
  const list = Array.isArray(items) ? items : Array.from(items || []);
  if (list.length === 0) return [];

  const parsedLimit = Number.isFinite(limit) ? Math.floor(limit) : DEFAULT_CONCURRENCY;
  const concurrency = Math.max(1, Math.min(list.length, parsedLimit));
  const results = new Array(list.length);
  let nextIndex = 0;
  let hasError = false;
  let firstError;

  const worker = async () => {
    while (!hasError && nextIndex < list.length) {
      const idx = nextIndex++;
      try {
        results[idx] = await fn(list[idx], idx);
      } catch (err) {
        if (!hasError) {
          hasError = true;
          firstError = err;
        }
        return;
      }
    }
  };

  await Promise.all(Array.from({ length: concurrency }, worker));
  if (hasError) throw firstError;
  return results;
}
