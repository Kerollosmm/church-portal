import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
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
