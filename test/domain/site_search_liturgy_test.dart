import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('ScheduleTab query mapping', () {
    test('maps ISO weekdays 1..7 and rejects missing or out-of-range values', _testWeekdayMapping);
    test('serializes every ScheduleTab to a lowercase slug and round-trips', _testSlugRoundTrip);
    test('parses valid day and season values and falls back safely on invalid input', _testQueryParsingFallbacks);
  });

  group('searchSite liturgy sorting and deep links', () {
    test('sorts weekly liturgies by weekday, startMinutes, and order within title and body groups',
        _testWeeklyChronologicalSorting);
    test('sorts dated liturgies by Cairo calendar date, startMinutes, and order', _testDatedChronologicalSorting);
    test('emits day, season, and fallback routes for weekly, seasonal, and dated liturgies',
        _testLiturgyDeepLinkRoutes);
  });

  group('searchSite Holy Week and SeasonPreset pause filtering', () {
    test('suppresses regular weekly liturgies during Cairo Holy Week while keeping seasonal and dated one-off masses',
        _testHolyWeekLiturgySuppression);
    test('suppresses regular weekly liturgies during active replaceRegular presets and restores outside window',
        _testReplaceRegularPresetSuppression);
    test('suppresses weekly meetings during Cairo Holy Week and active hideMeetings presets',
        _testPausedMeetingsSuppression);
  });
}

void _testWeekdayMapping() {
  final mapped = [for (var d = 1; d <= 7; d++) scheduleTabForWeekday(d)];
  expect(mapped, const [
    ScheduleTab.other,
    ScheduleTab.other,
    ScheduleTab.wednesday,
    ScheduleTab.other,
    ScheduleTab.friday,
    ScheduleTab.saturday,
    ScheduleTab.sunday,
  ]);
  expect([scheduleTabForWeekday(null), scheduleTabForWeekday(0), scheduleTabForWeekday(8)], const [null, null, null]);
}

void _testSlugRoundTrip() {
  final slugs = {for (final tab in ScheduleTab.values) tab: scheduleTabQuerySlug(tab)};
  expect(slugs, const {
    ScheduleTab.all: 'all',
    ScheduleTab.friday: 'friday',
    ScheduleTab.sunday: 'sunday',
    ScheduleTab.wednesday: 'wednesday',
    ScheduleTab.saturday: 'saturday',
    ScheduleTab.other: 'other',
  });
  final roundTripped = [for (final slug in slugs.values) parseScheduleTabQuery(slug)];
  expect(roundTripped, ScheduleTab.values);
}

void _testQueryParsingFallbacks() {
  expect(
    [
      parseScheduleTabQuery(' FRIDAY '),
      parseScheduleTabQuery('Other'),
      parseScheduleTabQuery('unknown'),
      parseScheduleTabQuery(null),
    ],
    const [ScheduleTab.friday, ScheduleTab.other, ScheduleTab.all, ScheduleTab.all],
  );
  expect([tryParseScheduleTabQuery('sunday'), tryParseScheduleTabQuery('bogus'), tryParseScheduleTabQuery(null)],
      const [ScheduleTab.sunday, null, null]);
  expect(
    [
      parseScheduleSeasonQuery('1'),
      parseScheduleSeasonQuery('true'),
      parseScheduleSeasonQuery('0'),
      parseScheduleSeasonQuery('nope'),
    ],
    const [true, true, false, null],
  );
}

Liturgy _weeklyLiturgy(String id, int weekday, String start, {String nameEn = 'Divine Liturgy'}) => Liturgy(
      id: id,
      type: 'mass',
      nameAr: 'قداس',
      nameEn: nameEn,
      weekday: weekday,
      start: start,
      end: '10:00',
      placeEn: 'Main church',
    );

void _testWeeklyChronologicalSorting() {
  final liturgies = [
    // Body-only matches (title does not contain "main", placeEn does)
    _weeklyLiturgy('body-sun', 7, '07:00', nameEn: 'Sunday Service'),
    _weeklyLiturgy('body-wed-late', 3, '09:00', nameEn: 'Wednesday Service'),
    _weeklyLiturgy('body-wed-early', 3, '07:00', nameEn: 'Wednesday Early'),
    // Title matches (title contains "main") in scrambled weekday / time / order sequence
    _weeklyLiturgy('title-sun', 7, '06:30', nameEn: 'Main Sunday Mass'),
    const Liturgy(
      id: 'title-fri-ord2',
      type: 'mass',
      nameAr: 'قداس',
      nameEn: 'Main Friday Second',
      weekday: 5,
      start: '08:00',
      end: '10:00',
      order: 2,
      placeEn: 'Main church',
    ),
    const Liturgy(
      id: 'title-fri-ord1',
      type: 'mass',
      nameAr: 'قداس',
      nameEn: 'Main Friday First',
      weekday: 5,
      start: '08:00',
      end: '10:00',
      order: 1,
      placeEn: 'Main church',
    ),
    _weeklyLiturgy('title-mon', 1, '07:30', nameEn: 'Main Monday Mass'),
    _weeklyLiturgy('title-fri-early', 5, '06:00', nameEn: 'Main Friday Early'),
  ];

  final group = searchSite('main', SiteSearchInput(liturgies: liturgies)).single;
  expect(group.kind, SearchResultKind.liturgy);
  expect(group.items.map((r) => r.id).toList(), const [
    'title-mon',
    'title-fri-early',
    'title-fri-ord1',
    'title-fri-ord2',
    'title-sun',
    'body-wed-early',
    'body-wed-late',
    'body-sun',
  ]);
}

Liturgy _datedLiturgy(String id, DateTime date, String start, {int order = 0}) => Liturgy(
      id: id,
      type: 'mass',
      nameAr: 'قداس العيد',
      nameEn: 'Feast Mass',
      date: date,
      start: start,
      end: '10:00',
      order: order,
    );

void _testDatedChronologicalSorting() {
  // 2027-01-06 23:00 UTC is 2027-01-07 01:00 in Africa/Cairo (UTC+2).
  final cairoJan7LateUtc = DateTime.utc(2027, 1, 6, 23, 0);
  final cairoJan6NoonUtc = DateTime.utc(2027, 1, 6, 12, 0);
  final cairoJan7NoonUtc = DateTime.utc(2027, 1, 7, 12, 0);
  final liturgies = [
    _datedLiturgy('jan7-ord2', cairoJan7NoonUtc, '08:00', order: 2),
    _datedLiturgy('jan7-early', cairoJan7LateUtc, '07:00', order: 5),
    _datedLiturgy('jan7-ord1', cairoJan7NoonUtc, '08:00', order: 1),
    _datedLiturgy('jan6-eve', cairoJan6NoonUtc, '19:00', order: 0),
  ];

  final group = searchSite('feast', SiteSearchInput(now: DateTime.utc(2027, 1, 5, 10), liturgies: liturgies)).single;
  expect(group.items.map((r) => r.id).toList(), const [
    'jan6-eve',
    'jan7-early',
    'jan7-ord1',
    'jan7-ord2',
  ]);
}

void _testLiturgyDeepLinkRoutes() {
  final season = Season(
    id: 'lent',
    key: 'lent',
    nameAr: 'الصوم الكبير',
    nameEn: 'Great Lent',
    startsAt: DateTime.utc(2027, 3, 1),
    endsAt: DateTime.utc(2027, 4, 20),
    replacesRegular: false,
  );
  final liturgies = [
    _weeklyLiturgy('mon', 1, '07:00'),
    _weeklyLiturgy('wed', 3, '07:00'),
    _weeklyLiturgy('fri', 5, '07:00'),
    _weeklyLiturgy('sat', 6, '07:00'),
    _weeklyLiturgy('sun', 7, '07:00'),
    const Liturgy(id: 'no-day', type: 'mass', nameAr: 'قداس', nameEn: 'Divine Liturgy', start: '07:00', end: '09:00'),
    _datedLiturgy('dated-feast', DateTime.utc(2027, 3, 15, 10), '08:00'),
    Liturgy(
      id: 'seasonal-fri',
      type: 'mass',
      nameAr: 'قداس الصوم',
      nameEn: 'Divine Liturgy Lent',
      weekday: 5,
      start: '12:00',
      end: '14:00',
      seasonKey: 'lent',
    ),
  ];

  final hits = searchSite(
    'قداس',
    SiteSearchInput(now: DateTime.utc(2027, 3, 10, 10), liturgies: liturgies, seasons: [season]),
  ).single.items;
  final routes = {for (final r in hits) r.id: r.route};
  expect(routes, const {
    'mon': '/mass-schedule?day=other&highlight=mon',
    'wed': '/mass-schedule?day=wednesday&highlight=wed',
    'fri': '/mass-schedule?day=friday&highlight=fri',
    'sat': '/mass-schedule?day=saturday&highlight=sat',
    'sun': '/mass-schedule?day=sunday&highlight=sun',
    'no-day': '/mass-schedule?season=0&highlight=no-day',
    'dated-feast': '/mass-schedule?season=0&highlight=dated-feast',
    'seasonal-fri': '/mass-schedule?season=1&highlight=seasonal-fri',
  });
}

void _testHolyWeekLiturgySuppression() {
  // Orthodox Easter 2026 is Sunday 2026-04-12; Cairo Holy Week is 2026-04-05..2026-04-11.
  final holyWeekMid = DateTime.utc(2026, 4, 8, 10, 0);
  // 2026-04-04 22:30 UTC is 2026-04-05 00:30 in Africa/Cairo (Palm Sunday).
  final palmSundayCairoBoundary = DateTime.utc(2026, 4, 4, 22, 30);
  final easterSunday = DateTime.utc(2026, 4, 12, 10, 0);

  final holyWeekSeason = Season(
    id: 'hw-2026',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: DateTime.utc(2026, 4, 5),
    endsAt: DateTime.utc(2026, 4, 12),
    active: true,
  );
  final liturgies = [
    _weeklyLiturgy('reg-fri', 5, '07:00', nameEn: 'Regular Friday Mass'),
    const Liturgy(id: 'reg-no-day', type: 'mass', nameAr: 'قداس', nameEn: 'Regular Undated Mass', start: '07:00', end: '09:00'),
    _datedLiturgy('dated-future', DateTime.utc(2026, 4, 20, 10), '08:00'),
    Liturgy(
      id: 'hw-pascha',
      type: 'mass',
      nameAr: 'قداس خميس العهد',
      nameEn: 'Covenant Thursday Mass',
      seasonKey: 'holy_week',
      date: DateTime.utc(2026, 4, 9, 10),
      start: '08:00',
      end: '12:00',
    ),
  ];

  // Without an active season that replaces regular liturgies, even during Cairo
  // Holy Week dates, regular weekly liturgies remain searchable (matching the schedule page).
  for (final instant in [holyWeekMid, palmSundayCairoBoundary]) {
    final noSeasonHits = searchSite('mass', SiteSearchInput(now: instant, liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toSet();
    expect(noSeasonHits, const {'reg-fri', 'reg-no-day', 'dated-future'});
  }

  // With an active Holy Week season (replacesRegular: true), regular weekly liturgies
  // are suppressed inside its window while seasonal and dated one-off masses stay searchable.
  final withSeasonHits = searchSite(
    'mass',
    SiteSearchInput(now: holyWeekMid, liturgies: liturgies, seasons: [holyWeekSeason]),
  ).expand((g) => g.items).map((r) => r.id).toSet();
  expect(withSeasonHits, const {'hw-pascha', 'dated-future'});

  // Additive season (replacesRegular: false) does NOT hide regular weekly liturgies.
  final additiveSeason = Season(
    id: 'hw-additive',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: DateTime.utc(2026, 4, 5),
    endsAt: DateTime.utc(2026, 4, 12),
    active: true,
    replacesRegular: false,
  );
  final additiveHits = searchSite(
    'mass',
    SiteSearchInput(now: holyWeekMid, liturgies: liturgies, seasons: [additiveSeason]),
  ).expand((g) => g.items).map((r) => r.id).toSet();
  expect(additiveHits, const {'reg-fri', 'reg-no-day', 'hw-pascha', 'dated-future'});

  // Outside the active season window (e.g. season ended on Holy Saturday 18:00 Cairo),
  // regular weekly liturgies become searchable again even though it is still Holy Saturday.
  final shortSeason = Season(
    id: 'hw-short',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: DateTime.utc(2026, 4, 5),
    endsAt: DateTime.utc(2026, 4, 11, 16, 0), // 18:00 Cairo (UTC+2)
    active: true,
  );
  final afterWindowHits = searchSite(
    'mass',
    SiteSearchInput(now: DateTime.utc(2026, 4, 11, 17, 0), liturgies: liturgies, seasons: [shortSeason]),
  ).expand((g) => g.items).map((r) => r.id).toSet();
  expect(afterWindowHits, const {'reg-fri', 'reg-no-day', 'dated-future'});

  // Outside Holy Week (Easter Sunday), regular weekly liturgies are searchable again.
  final outsideHits = searchSite('mass', SiteSearchInput(now: easterSunday, liturgies: liturgies, seasons: [holyWeekSeason]))
      .expand((g) => g.items)
      .map((r) => r.id)
      .toSet();
  expect(outsideHits, const {'reg-fri', 'reg-no-day', 'dated-future'});

  // Stateless callers (now == null) retain regular weekly liturgies.
  final statelessHits = searchSite('mass', SiteSearchInput(liturgies: liturgies))
      .expand((g) => g.items)
      .map((r) => r.id)
      .toSet();
  expect(statelessHits, const {'reg-fri', 'reg-no-day', 'dated-future'});
}

void _testReplaceRegularPresetSuppression() {
  final liturgies = [
    _weeklyLiturgy('reg-sun', 7, '07:00', nameEn: 'Regular Sunday Mass'),
    _datedLiturgy('dated-special', DateTime.utc(2027, 1, 15, 10), '08:00'),
  ];

  final stagedReplace = FeatureSettings(
    seasonPreset: SeasonPreset(
      seasonId: 'nativity-2027',
      seasonKey: 'nativity',
      startsAt: DateTime.utc(2027, 1, 1),
      endsAt: DateTime.utc(2027, 1, 8),
      options: const [PresetOption.replaceRegular],
      isStaged: true,
    ),
  );
  // Before staged window starts -> regular mass stays searchable.
  expect(
    searchSite('mass', SiteSearchInput(features: stagedReplace, now: DateTime.utc(2026, 12, 30, 10), liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toSet(),
    const {'reg-sun', 'dated-special'},
  );
  // Inside staged window -> regular mass suppressed; dated one-off stays searchable.
  expect(
    searchSite('mass', SiteSearchInput(features: stagedReplace, now: DateTime.utc(2027, 1, 5, 10), liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toList(),
    const ['dated-special'],
  );
  // At/after staged window ends -> regular mass restored.
  expect(
    searchSite('mass', SiteSearchInput(features: stagedReplace, now: DateTime.utc(2027, 1, 8, 10), liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toSet(),
    const {'reg-sun', 'dated-special'},
  );

  final legacyReplace = FeatureSettings(
    seasonPreset: SeasonPreset(
      seasonId: 'nativity-legacy',
      seasonKey: 'nativity',
      endsAt: DateTime.utc(2027, 1, 8),
      options: const [PresetOption.replaceRegular],
    ),
  );
  expect(
    searchSite('mass', SiteSearchInput(features: legacyReplace, now: DateTime.utc(2027, 1, 5, 10), liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toList(),
    const ['dated-special'],
  );
  expect(
    searchSite('mass', SiteSearchInput(features: legacyReplace, now: DateTime.utc(2027, 1, 8, 10), liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toSet(),
    const {'reg-sun', 'dated-special'},
  );

  // Non-replacing preset (e.g. Great Lent weddingOff only) keeps regular masses searchable.
  final fastPreset = FeatureSettings(
    seasonPreset: SeasonPreset(
      seasonId: 'lent-2027',
      seasonKey: 'lent',
      startsAt: DateTime.utc(2027, 3, 1),
      endsAt: DateTime.utc(2027, 4, 20),
      options: const [PresetOption.weddingOff],
      isStaged: true,
    ),
  );
  expect(
    searchSite('mass', SiteSearchInput(features: fastPreset, now: DateTime.utc(2027, 3, 10, 10), liturgies: liturgies))
        .expand((g) => g.items)
        .map((r) => r.id)
        .toSet(),
    const {'reg-sun'},
  );
}

void _testPausedMeetingsSuppression() {
  const meetings = [
    Meeting(id: 'm-youth', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth Meeting', weekday: 5),
  ];

  // Computed Cairo Holy Week (including Cairo midnight boundary) suppresses meetings without any preset/seasons.
  expect(searchSite('youth', SiteSearchInput(now: DateTime.utc(2026, 4, 8, 10, 0), meetings: meetings)), isEmpty);
  expect(searchSite('youth', SiteSearchInput(now: DateTime.utc(2026, 4, 4, 22, 30), meetings: meetings)), isEmpty);

  // Outside Holy Week -> meetings searchable.
  expect(
    searchSite('youth', SiteSearchInput(now: DateTime.utc(2026, 4, 12, 10, 0), meetings: meetings))
        .single
        .items
        .single
        .id,
    'm-youth',
  );

  // Active staged hideMeetings preset suppresses meetings via FeatureSettings.effectiveAt, and restores outside window.
  final stagedHide = FeatureSettings(
    seasonPreset: SeasonPreset(
      seasonId: 'hw-staged',
      seasonKey: 'holy_week',
      startsAt: DateTime.utc(2027, 1, 1),
      endsAt: DateTime.utc(2027, 1, 8),
      options: const [PresetOption.hideMeetings],
      isStaged: true,
    ),
  );
  expect(
    searchSite('youth', SiteSearchInput(features: stagedHide, now: DateTime.utc(2026, 12, 30, 10), meetings: meetings))
        .single
        .items
        .single
        .id,
    'm-youth',
  );
  expect(
    searchSite('youth', SiteSearchInput(features: stagedHide, now: DateTime.utc(2027, 1, 5, 10), meetings: meetings)),
    isEmpty,
  );
  expect(
    searchSite('youth', SiteSearchInput(features: stagedHide, now: DateTime.utc(2027, 1, 8, 10), meetings: meetings))
        .single
        .items
        .single
        .id,
    'm-youth',
  );

  // Legacy hideMeetings preset suppresses while unexpired and restores once expired.
  final legacyHide = FeatureSettings(
    sections: const {Sections.meetings: false},
    seasonPreset: SeasonPreset(
      seasonId: 'hw-legacy',
      seasonKey: 'holy_week',
      endsAt: DateTime.utc(2027, 1, 8),
      options: const [PresetOption.hideMeetings],
      previous: const {PresetPrev.meetings: true},
    ),
  );
  expect(
    searchSite('youth', SiteSearchInput(features: legacyHide, now: DateTime.utc(2027, 1, 5, 10), meetings: meetings)),
    isEmpty,
  );
  expect(
    searchSite('youth', SiteSearchInput(features: legacyHide, now: DateTime.utc(2027, 1, 8, 10), meetings: meetings))
        .single
        .items
        .single
        .id,
    'm-youth',
  );

  // Stateless callers (now == null) skip pause gates.
  expect(
    searchSite('youth', SiteSearchInput(features: stagedHide, meetings: meetings)).single.items.single.id,
    'm-youth',
  );
}
