import 'package:church_portal/domain/admin_visibility.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:flutter_test/flutter_test.dart';

FeatureSettings _stagedHideMeetings({
  required DateTime start,
  required DateTime end,
  bool baselineMeetings = true,
}) =>
    FeatureSettings(
      sections: {Sections.meetings: baselineMeetings},
      seasonPreset: SeasonPreset(
        seasonId: 'hw-2026',
        seasonKey: 'holy_week',
        startsAt: start,
        endsAt: end,
        options: const [PresetOption.hideMeetings],
        isStaged: true,
      ),
    );

void _testScheduledValidity() {
  test('isScheduledAdminDoc detects future validFrom for regular liturgies and weekly meetings in Cairo time', () {
    // 2026-04-24 is EET (+02:00); 2026-04-24 23:30 Cairo is 21:30 UTC (still April 24 in Cairo).
    final beforeMidnightCairo = CairoTime.at(2026, 4, 24, 23 * 60 + 30);
    // 2026-04-25 00:00 Cairo (DST spring-forward day, EEST +03:00).
    final onStartDayCairo = CairoTime.at(2026, 4, 25, 0);

    final liturgy = {'weekday': 6, 'validFrom': '2026-04-25', 'visible': true};
    final meeting = {'weekday': 5, 'validFrom': '2026-04-25', 'visible': true};
    final seasonalLiturgy = {'weekday': 6, 'seasonKey': 'holy_week', 'validFrom': '2026-04-25'};

    expect(isScheduledAdminDoc('liturgies', liturgy, beforeMidnightCairo), isTrue);
    expect(isScheduledAdminDoc('liturgies', liturgy, onStartDayCairo), isFalse);
    expect(isScheduledAdminDoc('meetings', meeting, beforeMidnightCairo), isTrue);
    expect(isScheduledAdminDoc('meetings', meeting, onStartDayCairo), isFalse);
    expect(isScheduledAdminDoc('liturgies', seasonalLiturgy, beforeMidnightCairo), isFalse);
  });
}

void _testParentVisibilityStates() {
  test('evaluateAdminVisibility reports hiddenBySeasonPreset while staged preset hides meetings', () {
    final start = CairoTime.at(2026, 4, 5, 0).toUtc();
    final end = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();
    final features = _stagedHideMeetings(start: start, end: end);
    final doc = {'weekday': 5, 'visible': true};

    final before = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'meetings', data: doc, features: features, now: start.subtract(const Duration(hours: 1))),
    );
    final during = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'meetings', data: doc, features: features, now: start.add(const Duration(hours: 1))),
    );
    final after = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'meetings', data: doc, features: features, now: end.add(const Duration(minutes: 1))),
    );

    expect(before.state, AdminEffectiveVisibility.live);
    expect(during.state, AdminEffectiveVisibility.hiddenBySeasonPreset);
    expect(during.parentBlocker, AdminEffectiveVisibility.hiddenBySeasonPreset);
    expect(after.state, AdminEffectiveVisibility.live);
  });

  test('evaluateAdminVisibility reports hiddenBySection when section is manually disabled', () {
    final now = CairoTime.at(2026, 5, 1, 12 * 60);
    final features = const FeatureSettings(sections: {
      Sections.alerts: false,
      Sections.departedPriests: false,
      Sections.priests: true,
    });

    final alertRes = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'alerts', data: const {'active': true, 'visible': true}, features: features, now: now),
    );
    final departedRes = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'priests', data: const {'status': 'departed', 'visible': true}, features: features, now: now),
    );
    final servingRes = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'priests', data: const {'status': 'serving', 'visible': true}, features: features, now: now),
    );

    expect(alertRes.state, AdminEffectiveVisibility.hiddenBySection);
    expect(departedRes.state, AdminEffectiveVisibility.hiddenBySection);
    expect(servingRes.state, AdminEffectiveVisibility.live);
  });

  test('evaluateAdminVisibility reports hiddenByParentCategory for entries and pages under hidden category', () {
    final now = CairoTime.at(2026, 5, 1, 12 * 60);
    final res = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'entries',
        data: const {'visible': true},
        features: FeatureSettings.defaults,
        now: now,
        parentCategoryVisible: false,
      ),
    );
    expect(res.state, AdminEffectiveVisibility.hiddenByParentCategory);
    expect(res.isParentBlocked, isTrue);
    expect(res.isLive, isFalse);
  });
}

void _testItemPrecedence() {
  test('item-level hidden, inactiveAlert, expired, and scheduled states preserve parentBlocker metadata', () {
    final now = CairoTime.at(2026, 5, 10, 12 * 60);
    final offFeatures = const FeatureSettings(sections: {Sections.alerts: false});

    final hiddenItem = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'alerts',
        data: const {'active': true, 'visible': false},
        features: offFeatures,
        now: now,
      ),
    );
    final inactive = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'alerts',
        data: const {'active': false, 'visible': true},
        features: FeatureSettings.defaults,
        now: now,
      ),
    );
    final expired = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'alerts',
        data: const {'active': true, 'visible': true, 'endsAt': '2026-05-10 11:00'},
        features: FeatureSettings.defaults,
        now: now,
      ),
    );
    final scheduled = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'alerts',
        data: const {'active': true, 'visible': true, 'startsAt': '2026-05-10 13:00'},
        features: FeatureSettings.defaults,
        now: now,
      ),
    );

    expect(hiddenItem.state, AdminEffectiveVisibility.hiddenByItem);
    expect(hiddenItem.parentBlocker, AdminEffectiveVisibility.hiddenBySection);
    expect(inactive.state, AdminEffectiveVisibility.inactiveAlert);
    expect(expired.state, AdminEffectiveVisibility.expired);
    expect(scheduled.state, AdminEffectiveVisibility.scheduled);
  });
}

void main() {
  group('Admin effective visibility domain logic', () {
    _testScheduledValidity();
    _testParentVisibilityStates();
    _testItemPrecedence();
  });
}
