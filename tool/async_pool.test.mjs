import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import { DEFAULT_CONCURRENCY, runWithConcurrency } from './async_pool.js';

describe('tool/async_pool.js: runWithConcurrency', () => {
  test('returns empty array for empty or nullish input without invoking fn', async () => {
    let calls = 0;
    const fn = async () => {
      calls++;
    };
    assert.deepEqual(await runWithConcurrency([], 4, fn), []);
    assert.deepEqual(await runWithConcurrency(null, 4, fn), []);
    assert.equal(calls, 0);
  });

  test('enforces concurrency cap and preserves exact input-order result mapping', async () => {
    const delays = [60, 10, 50, 5, 40, 15, 30, 20, 10, 5];
    let inFlight = 0;
    let maxInFlight = 0;

    const results = await runWithConcurrency(delays, 4, async (ms, idx) => {
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await new Promise((resolve) => setTimeout(resolve, ms));
      inFlight--;
      return `item-${idx}:${ms}`;
    });

    assert.equal(maxInFlight, 4);
    assert.deepEqual(
      results,
      delays.map((ms, idx) => `item-${idx}:${ms}`),
    );
  });

  test('falls back to default concurrency when limit is invalid and clamps <= 0 to 1', async () => {
    assert.equal(DEFAULT_CONCURRENCY, 4);
    let maxInFlight = 0;
    let inFlight = 0;

    await runWithConcurrency([1, 2, 3, 4, 5, 6], undefined, async () => {
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await new Promise((resolve) => setTimeout(resolve, 10));
      inFlight--;
    });
    assert.equal(maxInFlight, DEFAULT_CONCURRENCY);

    maxInFlight = 0;
    await runWithConcurrency([1, 2, 3], 0, async () => {
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await new Promise((resolve) => setTimeout(resolve, 5));
      inFlight--;
    });
    assert.equal(maxInFlight, 1);
  });

  test('slow task in one slot does not stall remaining slots from completing other items', async () => {
    const items = [120, 10, 10, 10, 10, 10, 10, 10];
    const completedOrder = [];

    const results = await runWithConcurrency(items, 4, async (ms, idx) => {
      await new Promise((resolve) => setTimeout(resolve, ms));
      completedOrder.push(idx);
      return idx;
    });

    assert.deepEqual(results, [0, 1, 2, 3, 4, 5, 6, 7]);
    // Item 0 (120ms) must finish last while items 1..7 complete across the other 3 slots.
    assert.equal(completedOrder[completedOrder.length - 1], 0);
  });

  test('settles all launched tasks on rejection without unhandled rejections and stops launching new work', async () => {
    const started = [];
    const settled = [];
    const unhandled = [];
    const onUnhandled = (reason) => unhandled.push(reason);
    process.on('unhandledRejection', onUnhandled);

    try {
      await assert.rejects(
        () => runWithConcurrency([0, 1, 2, 3, 4, 5, 6, 7], 3, async (item) => {
          started.push(item);
          if (item === 0) {
            await new Promise((resolve) => setTimeout(resolve, 10));
            settled.push(item);
            throw new Error('boom-0');
          }
          if (item === 1) {
            await new Promise((resolve) => setTimeout(resolve, 25));
            settled.push(item);
            throw new Error('boom-1');
          }
          await new Promise((resolve) => setTimeout(resolve, 35));
          settled.push(item);
          return item;
        }),
        /boom-0/,
      );
    } finally {
      process.off('unhandledRejection', onUnhandled);
    }

    assert.deepEqual(started.sort((a, b) => a - b), [0, 1, 2]);
    assert.deepEqual(settled.sort((a, b) => a - b), [0, 1, 2]);
    assert.equal(unhandled.length, 0);
  });
});
