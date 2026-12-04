import test from 'node:test';
import assert from 'node:assert/strict';
import {
  SEASON_TOPICS,
  parseSeasonLogEntry,
  formatSeasonLogEntry,
  extractSeasonSentState,
  getMissingSeasonTopics,
  summarizeSeasonDelivery,
} from './push_season_state.js';

test('formatSeasonLogEntry and parseSeasonLogEntry round-trip 6-field entry', () => {
  const raw = formatSeasonLogEntry({
    logKey: 'season:nativity:2027-01-06:0',
    nowIso: '2027-01-06T08:00:00.000Z',
    result: 'partial',
    titleAr: 'الميلاد',
    trigger: 'cron',
    topicsSent: ['app_seasons_ar', 'app_seasons_en'],
  });
  const parsed = parseSeasonLogEntry(raw);
  assert.deepEqual(parsed, {
    key: 'season:nativity:2027-01-06:0',
    result: 'partial',
    isLegacyPartial: false,
    topicsSent: ['app_seasons_ar', 'app_seasons_en'],
  });
});

test('extractSeasonSentState treats legacy 5-field partial and complete/ok as done, retries 6-field partial and error', () => {
  const sentLog = [
    'season:legacy:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fpartial\x1fقديم\x1fcron',
    'season:done1:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fcomplete\x1fمكتمل\x1fcron\x1fapp_seasons_ar,app_seasons_en,web_seasons_ar,web_seasons_en',
    'season:done2:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fok\x1fمكتمل2\x1fcron',
    'season:retry:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1fpartial\x1fجزئي\x1fcron\x1fapp_seasons_ar,web_seasons_ar',
    'season:err:2027-01-06:0\x1f2027-01-06T08:00:00Z\x1ferror\x1fخطأ\x1fcron\x1f',
  ];

  const { completedKeys, topicsSentByKey } = extractSeasonSentState(sentLog);
  assert.equal(completedKeys.has('season:legacy:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:done1:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:done2:2027-01-06:0'), true);
  assert.equal(completedKeys.has('season:retry:2027-01-06:0'), false);
  assert.equal(completedKeys.has('season:err:2027-01-06:0'), false);
  assert.deepEqual(topicsSentByKey.get('season:retry:2027-01-06:0'), ['app_seasons_ar', 'web_seasons_ar']);
  assert.equal(topicsSentByKey.has('season:err:2027-01-06:0'), false);
});

test('getMissingSeasonTopics returns only unsent topics', () => {
  assert.deepEqual(getMissingSeasonTopics([]), SEASON_TOPICS);
  assert.deepEqual(
    getMissingSeasonTopics(['app_seasons_ar', 'app_seasons_en', 'web_seasons_ar']),
    ['web_seasons_en'],
  );
  assert.deepEqual(getMissingSeasonTopics(SEASON_TOPICS), []);
});

test('summarizeSeasonDelivery returns complete, partial, or error', () => {
  assert.deepEqual(summarizeSeasonDelivery(SEASON_TOPICS, false), { complete: true, result: 'complete' });
  assert.deepEqual(summarizeSeasonDelivery(['app_seasons_ar'], true), { complete: false, result: 'partial' });
  assert.deepEqual(summarizeSeasonDelivery([], true), { complete: false, result: 'error' });
});
