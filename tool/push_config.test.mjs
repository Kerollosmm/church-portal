import assert from 'node:assert/strict';
import fs from 'node:fs';
import { describe, test } from 'node:test';

import {
  formatTimeArabic,
  formatTimeLatin,
  getRemindersSpec,
  isPushTypeEnabled,
  isReminderSourceEnabled,
  isWorkerQuietHours,
  leadLabel,
  parseReminderSources,
  reminderSourceOf,
  renderReminderTemplate,
} from './push_config.js';

const FIXTURE = JSON.parse(
  fs.readFileSync(new URL('../test/fixtures/notification_config_parity.json', import.meta.url), 'utf8'),
);

function buildReminderVars(entry, isEn) {
  return {
    event: isEn ? entry.eventEn : entry.eventAr,
    time: isEn ? formatTimeLatin(entry.startHm) : formatTimeArabic(entry.startHm),
    place: isEn ? entry.placeEn : entry.placeAr,
    lead: leadLabel(entry.lead, isEn ? 'en' : 'ar'),
    date: entry.date,
  };
}

describe('notification_config_parity.json (Node.js / ADR-162)', () => {
  test('reminderSources parsing matches Dart PushSettings.fromMap', () => {
    for (const c of FIXTURE.reminderSources) {
      const parsed = c.absent ? parseReminderSources(undefined) : parseReminderSources(c.raw);
      assert.deepEqual(Array.from(parsed).sort(), c.expected, `case: ${c.name}`);
    }
  });

  test('reminderSourceOf and isReminderSourceEnabled map event keys identically to Dart', () => {
    for (const c of FIXTURE.sourceOf) {
      assert.equal(reminderSourceOf(c.eventKey), c.expected, `key: ${c.eventKey}`);
    }
    assert.equal(isReminderSourceEnabled({ reminderSources: 'lit,day' }, 'lit-1'), true);
    assert.equal(isReminderSourceEnabled({ reminderSources: 'lit,day' }, 'season-1'), true);
    assert.equal(isReminderSourceEnabled({ reminderSources: 'lit,day' }, 'meeting-1'), false);
    assert.equal(isReminderSourceEnabled({ reminderSources: '' }, 'lit-1'), false);
  });

  test('pushTypes defaults and explicit lists match Dart PushSettings.fromMap', () => {
    for (const c of FIXTURE.pushTypes) {
      const features = c.absent ? {} : { pushTypes: c.raw };
      for (const [type, expected] of Object.entries(c.expected)) {
        assert.equal(isPushTypeEnabled(features, type), expected, `case: ${c.name}, type: ${type}`);
      }
    }
  });

  test('ADR-049 12-hour Arabic and English time formatting matches Dart', () => {
    for (const c of FIXTURE.timeFormat) {
      assert.equal(formatTimeArabic(c.hm), c.ar, `ar: ${c.hm}`);
      assert.equal(formatTimeLatin(c.hm), c.en, `en: ${c.hm}`);
    }
  });

  test('worker quiet hours window (22:00-05:59) matches Dart', () => {
    for (const c of FIXTURE.workerQuietHours) {
      assert.equal(isWorkerQuietHours(c.hm), c.quiet, `hm: ${c.hm}`);
    }
  });

  test('reminders template rendering matches Dart across leads and empty places', () => {
    for (const c of FIXTURE.reminderTemplates) {
      const spec = getRemindersSpec({ notifyTypes: c.notifyTypes });
      const actual = {
        titleAr: renderReminderTemplate(spec.titleAr, buildReminderVars(c, false)),
        titleEn: renderReminderTemplate(spec.titleEn, buildReminderVars(c, true)),
        bodyAr: renderReminderTemplate(spec.bodyAr, buildReminderVars(c, false)),
        bodyEn: renderReminderTemplate(spec.bodyEn, buildReminderVars(c, true)),
      };
      assert.deepEqual(actual, c.expected, `template case: ${c.name}`);
    }
  });
});
