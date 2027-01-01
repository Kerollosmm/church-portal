import 'package:church_portal/domain/admin_visibility.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart' show BuiltInSections, PagePlacements;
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
  // 2026-04-24 is EET (+02:00); 2026-04-24 23:30 Cairo is 21:30 UTC (still April 24 in Cairo).
  final beforeMidnightCairo = CairoTime.at(2026, 4, 24, 23 * 60 + 30);
  // 2026-04-25 00:00 Cairo (DST spring-forward day, EEST +03:00).
  final onStartDayCairo = CairoTime.at(2026, 4, 25, 0);

  test('isScheduledAdminDoc detects future validFrom for regular liturgies in Cairo time', () {
    final liturgy = {'weekday': 6, 'validFrom': '2026-04-25', 'visible': true};
    final seasonalLiturgy = {'weekday': 6, 'seasonKey': 'holy_week', 'validFrom': '2026-04-25'};

    expect(isScheduledAdminDoc('liturgies', liturgy, beforeMidnightCairo), isTrue);
    expect(isScheduledAdminDoc('liturgies', liturgy, onStartDayCairo), isFalse);
    expect(isScheduledAdminDoc('liturgies', seasonalLiturgy, beforeMidnightCairo), isFalse);
  });

  test('isScheduledAdminDoc detects future validFrom for weekly meetings in Cairo time', () {
    final meeting = {'weekday': 5, 'validFrom': '2026-04-25', 'visible': true};

    expect(isScheduledAdminDoc('meetings', meeting, beforeMidnightCairo), isTrue);
    expect(isScheduledAdminDoc('meetings', meeting, onStartDayCairo), isFalse);
  });
}

void _testSeasonPresetVisibility() {
  final start = CairoTime.at(2026, 4, 5, 0).toUtc();
  final end = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();

  test('evaluateAdminVisibility reports hiddenBySeasonPreset while staged preset hides meetings', () {
    final features = _stagedHideMeetings(start: start, end: end);
    final during = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'meetings',
        data: const {'weekday': 5, 'visible': true},
        features: features,
        now: start.add(const Duration(hours: 1)),
      ),
    );

    expect(during.state, AdminEffectiveVisibility.hiddenBySeasonPreset);
    expect(during.parentBlocker, AdminEffectiveVisibility.hiddenBySeasonPreset);
  });

  test('evaluateAdminVisibility reports live before and after staged hideMeetings preset window', () {
    final features = _stagedHideMeetings(start: start, end: end);
    const doc = {'weekday': 5, 'visible': true};
    final before = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'meetings', data: doc, features: features, now: start.subtract(const Duration(hours: 1))),
    );
    final after = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'meetings', data: doc, features: features, now: end.add(const Duration(minutes: 1))),
    );

    expect(before.state, AdminEffectiveVisibility.live);
    expect(after.state, AdminEffectiveVisibility.live);
  });
}

void _testManualSectionAndCategoryVisibility() {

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
  final now = CairoTime.at(2026, 5, 10, 12 * 60);

  test('hidden item preserves parentBlocker metadata when section is off', () {
    final hiddenItem = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'alerts',
        data: const {'active': true, 'visible': false},
        features: const FeatureSettings(sections: {Sections.alerts: false}),
        now: now,
      ),
    );

    expect(hiddenItem.state, AdminEffectiveVisibility.hiddenByItem);
    expect(hiddenItem.parentBlocker, AdminEffectiveVisibility.hiddenBySection);
  });

  test('inactiveAlert, expired, and scheduled alert states take precedence over live', () {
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

    expect(inactive.state, AdminEffectiveVisibility.inactiveAlert);
    expect(expired.state, AdminEffectiveVisibility.expired);
    expect(scheduled.state, AdminEffectiveVisibility.scheduled);
  });
}

void _testInactiveSeasonVisibility() {
  final now = CairoTime.at(2026, 5, 10, 12 * 60);
  const doc = {'nameAr': 'موسم متوقف', 'active': false, 'visible': true};

  test('inactive season resolves to inactiveSeason instead of live', () {
    final inactive = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'seasons', data: doc, features: FeatureSettings.defaults, now: now),
    );

    expect(inactive.state, AdminEffectiveVisibility.inactiveSeason);
    expect(inactive.isLive, isFalse);
    expect(inactive.parentBlocker, isNull);
  });

  test('inactive season preserves hiddenBySection parentBlocker when schedule section is off', () {
    final inactiveWithSectionOff = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'seasons',
        data: doc,
        features: const FeatureSettings(sections: {Sections.schedule: false}),
        now: now,
      ),
    );

    expect(inactiveWithSectionOff.state, AdminEffectiveVisibility.inactiveSeason);
    expect(inactiveWithSectionOff.parentBlocker, AdminEffectiveVisibility.hiddenBySection);
  });
}

void _testBuiltInAboutSectionPage() {
  test('section-placed page in built-in /about follows routeSections any-enabled rule', () {
    final now = CairoTime.at(2026, 5, 10, 12 * 60);
    const aboutPage = {
      'slug': 'about-note',
      'placement': PagePlacements.section,
      'categoryId': BuiltInSections.about,
      'visible': true,
    };
    const allAboutOff = FeatureSettings(
      sections: {
        Sections.history: false,
        Sections.saints: false,
        Sections.priests: false,
        Sections.departedPriests: false,
        Sections.milestones: true,
      },
      aboutMilestones: false,
    );
    const oneAboutOn = FeatureSettings(
      sections: {
        Sections.history: false,
        Sections.saints: true,
        Sections.priests: false,
        Sections.departedPriests: false,
        Sections.milestones: false,
      },
    );

    final aboutBlocked = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'pages', data: aboutPage, features: allAboutOff, now: now),
    );
    final aboutLive = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'pages', data: aboutPage, features: oneAboutOn, now: now),
    );

    expect(aboutBlocked.state, AdminEffectiveVisibility.hiddenBySection);
    expect(aboutBlocked.parentBlocker, AdminEffectiveVisibility.hiddenBySection);
    expect(aboutLive.state, AdminEffectiveVisibility.live);
  });
}

void _testBuiltInContactSectionPage() {
  test('section-placed page in built-in /contact follows routeSections any-enabled rule', () {
    final now = CairoTime.at(2026, 5, 10, 12 * 60);
    const contactPage = {
      'slug': 'contact-note',
      'placement': PagePlacements.section,
      'categoryId': BuiltInSections.contact,
      'visible': true,
    };
    const allContactOff = FeatureSettings(
      sections: {Sections.contactInfo: false, Sections.socials: false, Sections.contactForm: false},
    );
    const oneContactOn = FeatureSettings(
      sections: {Sections.contactInfo: false, Sections.socials: false, Sections.contactForm: true},
    );

    final contactBlocked = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'pages', data: contactPage, features: allContactOff, now: now),
    );
    final contactLive = evaluateAdminVisibility(
      AdminVisibilityInput(collection: 'pages', data: contactPage, features: oneContactOn, now: now),
    );

    expect(contactBlocked.state, AdminEffectiveVisibility.hiddenBySection);
    expect(contactLive.state, AdminEffectiveVisibility.live);
  });
}

void _testBuiltInMeetingsPresetPage() {
  test('section-placed page in builtin_meetings respects hideMeetings preset and customPages toggle', () {
    final start = CairoTime.at(2026, 4, 5, 0).toUtc();
    final end = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();
    const page = {
      'slug': 'meetings-note',
      'placement': PagePlacements.section,
      'categoryId': BuiltInSections.meetings,
      'visible': true,
    };

    final pausedByPreset = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'pages',
        data: page,
        features: _stagedHideMeetings(start: start, end: end),
        now: start.add(const Duration(hours: 1)),
      ),
    );
    final customPagesOff = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'pages',
        data: page,
        features: const FeatureSettings(sections: {Sections.customPages: false}),
        now: start.subtract(const Duration(hours: 1)),
      ),
    );

    expect(pausedByPreset.state, AdminEffectiveVisibility.hiddenBySeasonPreset);
    expect(pausedByPreset.parentBlocker, AdminEffectiveVisibility.hiddenBySeasonPreset);
    expect(customPagesOff.state, AdminEffectiveVisibility.hiddenBySection);
  });

  test('section-placed page in custom category respects customSections toggle and parentCategoryVisible', () {
    final now = CairoTime.at(2026, 5, 10, 12 * 60);
    const catPage = {
      'slug': 'retreat-guide',
      'placement': PagePlacements.section,
      'categoryId': 'cat-retreat',
      'visible': true,
    };

    final customSectionsOff = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'pages',
        data: catPage,
        features: const FeatureSettings(sections: {Sections.customSections: false}),
        now: now,
        parentCategoryVisible: true,
      ),
    );
    final hiddenParent = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'pages',
        data: catPage,
        features: FeatureSettings.defaults,
        now: now,
        parentCategoryVisible: false,
      ),
    );
    final liveParent = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: 'pages',
        data: catPage,
        features: FeatureSettings.defaults,
        now: now,
        parentCategoryVisible: true,
      ),
    );

    expect(customSectionsOff.state, AdminEffectiveVisibility.hiddenBySection);
    expect(customSectionsOff.parentBlocker, AdminEffectiveVisibility.hiddenBySection);
    expect(hiddenParent.state, AdminEffectiveVisibility.hiddenByParentCategory);
    expect(hiddenParent.parentBlocker, AdminEffectiveVisibility.hiddenByParentCategory);
    expect(liveParent.state, AdminEffectiveVisibility.live);
    expect(liveParent.parentBlocker, isNull);
  });
}

void main() {
  group('Admin effective visibility domain logic', () {
    _testScheduledValidity();
    _testSeasonPresetVisibility();
    _testManualSectionAndCategoryVisibility();
    _testItemPrecedence();
    _testInactiveSeasonVisibility();
    _testBuiltInAboutSectionPage();
    _testBuiltInContactSectionPage();
    _testBuiltInMeetingsPresetPage();
  });
}
