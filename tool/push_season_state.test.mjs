import test from 'node:test';
import assert from 'node:assert/strict';
import {
  MAX_SEASON_RETRY_TICKS,
  SEASON_TOPICS,
  parseSeasonLogEntry,
  formatSeasonLogEntry,
  extractSeasonSentState,
  getMissingSeasonTopics,
  summarizeSeasonDelivery,
  upsertSeasonLogEntry,
  trimSentLog,
} from './push_season_state.js';

test('formatSeasonLogEntry and parseSeasonLogEntry round-trip 7-field entry', () => {
  const raw = formatSeasonLogEntry({
    logKey: 'season:nativity:2027-01-06:0',
    nowIso: '2027-01-06T08:00:00.000Z',
    result: 'partial',
    titleAr: 'الميلاد',
    trigger: 'cron',
    topicsSent: ['app_seasons_ar', 'app_seasons_en'],
    attempts: 2,
  });
  const parsed = parseSeasonLogEntry(raw);
  assert.deepEqual(parsed, {
    key: 'season:nativity:2027-01-06:0',
    sentAtIso: '2027-01-06T08:00:00.000Z',
    result: 'partial',
    isLegacyPartial: false,
    topicsSent: ['app_seasons_ar', 'app_seasons_en'],
    attempts: 2,
  });
});

test('extractSeasonSentState treats legacy 5-field partial, complete/ok, and failed as done; retries 6/7-field partial and error', () => {
  const sentLog = [
    'season:legacy:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fpartial\x1fقديم\x1fcron',
    'season:done1:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fcomplete\x1fمكتمل\x1fcron\x1fapp_seasons_ar,app_seasons_en,web_seasons_ar,web_seasons_en\x1f1',
    'season:done2:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fok\x1fمكتمل2\x1fcron',
    'season:failed:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1ffailed\x1fفشل\x1fcron\x1fapp_seasons_ar\x1f3',
    'season:retry:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fpartial\x1fجزئي\x1fcron\x1fapp_seasons_ar,web_seasons_ar\x1f2',
    'season:err:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1ferror\x1fخطأ\x1fcron\x1f\x1f1',
  ];

  const { completedKeys, retryStateByKey } = extractSeasonSentState(sentLog);
  assert.equal(completedKeys.has('season:legacy:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:done1:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:done2:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:failed:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:retry:2027-01-06:0'), false);
  assert.equal(completedKeys.has('season:err:2027-01-06:0'), false);
  assert.deepEqual(retryStateByKey.get('season:retry:2027-01-06:0'), {
    topicsSent: ['app_seasons_ar', 'web_seasons_ar'],
    attempts: 2,
  });
  assert.deepEqual(retryStateByKey.get('season:err:2027-01-06:0'), {
    topicsSent: [],
    attempts: 1,
  });
});

test('getMissingSeasonTopics returns only unsent topics', () => {
  assert.deepEqual(getMissingSeasonTopics([]), SEASON_TOPICS);
  assert.deepEqual(
    getMissingSeasonTopics(['app_seasons_ar', 'app_seasons_en', 'web_seasons_ar']),
    ['web_seasons_en'],
  );
  assert.deepEqual(getMissingSeasonTopics(SEASON_TOPICS), []);
});

test('summarizeSeasonDelivery returns complete, partial, error, or terminal failed at cap', () => {
  assert.deepEqual(summarizeSeasonDelivery(SEASON_TOPICS, false, 1), {
    complete: true,
    terminal: true,
    result: 'complete',
  });
  assert.deepEqual(summarizeSeasonDelivery(['app_seasons_ar'], true, 1), {
    complete: false,
    terminal: false,
    result: 'partial',
  });
  assert.deepEqual(summarizeSeasonDelivery([], true, 2), {
    complete: false,
    terminal: false,
    result: 'error',
  });
  assert.deepEqual(summarizeSeasonDelivery(['app_seasons_ar'], true, MAX_SEASON_RETRY_TICKS), {
    complete: false,
    terminal: true,
    result: 'failed',
  });
});

test('upsertSeasonLogEntry replaces existing log entry for same logKey without duplicates', () => {
  const log = [
    'other:1\x1f2027-01-06T08:00:00Z\x1fok\x1fأخرى\x1fcron',
    'season:nativity:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fpartial\x1fالميلاد\x1fcron\x1fapp_seasons_ar\x1f1',
  ];
  upsertSeasonLogEntry(
    log,
    'season:nativity:2027-01-06:0',
    'season:nativity:2027-01-06:0\x1f2027-01-06T08:15:00Z\x1fcomplete\x1fالميلاد\x1fcron\x1fapp_seasons_ar,app_seasons_en,web_seasons_ar,web_seasons_en\x1f2',
  );
  assert.equal(log.length, 2);
  assert.equal(log[0].startsWith('season:nativity:2027-01-06:0\x1f2027-01-06T08:15:00Z\x1fcomplete'), true);
});

test('trimSentLog keeps incomplete season entry dated today even when over maxSize', () => {
  const todayPartial =
    'season:nativity:2027-01-06:0\x1f2027-01-06T08:00:00.000Z\x1fpartial\x1fالميلاد\x1fcron\x1fapp_seasons_ar\x1f1';
  const filler = Array.from(
    { length: 30 },
    (_, i) => `ann:${i}\x1f2027-01-06T09:00:00.000Z\x1fok\x1fإعلان ${i}\x1fcron`,
  );
  const trimmed = trimSentLog([...filler, todayPartial], 30, '2027-01-06');
  assert.equal(trimmed.length, 30);
  assert.equal(trimmed.includes(todayPartial), true);
});
