// ADR-175: derive collection freshness from existing updatedAt timestamps
// on Season, Liturgy, Meeting, and Activity and render a quiet localized
// header line on /mass-schedule, /church-education, and /church-activities.
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة',
  nameEn: 'Church',
  addressAr: 'العصافرة',
  addressEn: 'El-Asafra',
);

final _now = DateTime.utc(2026, 12, 11, 8, 0);
// 2026-12-10 16:30 UTC -> 18:30 Cairo (EET, UTC+2) -> ١٠ ديسمبر ٢٠٢٦ · 06:30 م
final _dec10 = DateTime.utc(2026, 12, 10, 16, 30);
// 2026-12-08 09:00 UTC -> 11:00 Cairo (EET, UTC+2)
final _dec08 = DateTime.utc(2026, 12, 8, 9, 0);
// 2026-05-14 15:30 UTC -> 18:30 Cairo (EEST, UTC+3) -> ١٤ مايو ٢٠٢٦ · 06:30 م
final _may14 = DateTime.utc(2026, 5, 14, 15, 30);

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Model updatedAt parsing', () {
    test('Season and Liturgy parse DateTime, ISO string, epoch ms, and null', _testSeasonAndLiturgyUpdatedAt);
    test('Meeting and Activity parse updatedAt and default to null when absent', _testMeetingAndActivityUpdatedAt);
  });

  group('latestUpdatedAt', () {
    test('returns null for empty or all-null iterables', _testLatestNullCases);
    test('returns max UTC instant across mixed null, local, and UTC instants', _testLatestMixedInstants);
  });

  group('Schedule page header freshness line', () {
    testWidgets('MassSchedulePage renders Arabic freshness line from max of liturgies and seasons', _testMassScheduleAr);
    testWidgets('MassSchedulePage renders English freshness line and leaves Footer unchanged', _testMassScheduleEn);
    testWidgets('MassSchedulePage hides freshness line on bundled seed data (updatedAt == null)', _testMassScheduleSeedHidden);
    testWidgets('EducationPage shows localized freshness line and hides it when absent', _testEducationFreshness);
    testWidgets('ActivitiesPage shows localized freshness line and hides it when absent', _testActivitiesFreshness);
    testWidgets('MassSchedulePage header fits 320px phone width without overflow', _testNarrowPhoneNoOverflow);
  });
}

void _testSeasonAndLiturgyUpdatedAt() {
  final seasonDt = Season.fromMap('s1', {'key': 'lent', 'updatedAt': _dec10});
  final seasonIso = Season.fromMap('s2', {'key': 'kiahk', 'updatedAt': '2026-12-08T09:00:00Z'});
  final litMs = Liturgy.fromMap('l1', {'start': '07:00', 'end': '09:00', 'updatedAt': _may14.millisecondsSinceEpoch});
  final litNull = Liturgy.fromMap('l2', {'start': '07:00', 'end': '09:00'});

  expect(seasonDt.updatedAt, _dec10);
  expect(seasonIso.updatedAt, _dec08);
  expect(litMs.updatedAt, _may14);
  expect(litNull.updatedAt, isNull);
}

void _testMeetingAndActivityUpdatedAt() {
  final meeting = Meeting.fromMap('m1', {'stage': 'youth', 'updatedAt': _dec10});
  final meetingNull = Meeting.fromMap('m2', {'stage': 'youth'});
  final activity = Activity.fromMap('a1', {'category': 'choir', 'updatedAt': '2026-05-14T15:30:00Z'});
  final activityNull = Activity.fromMap('a2', {'category': 'choir', 'updatedAt': 'invalid-date'});

  expect(meeting.updatedAt, _dec10);
  expect(meetingNull.updatedAt, isNull);
  expect(activity.updatedAt, _may14);
  expect(activityNull.updatedAt, isNull);
}

void _testLatestNullCases() {
  expect(latestUpdatedAt(const <DateTime?>[]), isNull);
  expect(latestUpdatedAt(const [null, null]), isNull);
}

void _testLatestMixedInstants() {
  final localLatest = _dec10.toLocal();
  final result = latestUpdatedAt([null, _may14, _dec08, localLatest, null]);
  expect(result, _dec10);
  expect(result!.isUtc, isTrue);
}

List<Override> _baseOverrides(List<Override> extra) => [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      nowProvider.overrideWithValue(AsyncData(_now)),
      settingsProvider.overrideWithValue(const AsyncData(_church)),
      featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
      customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ...extra,
    ];

Future<void> _pumpPage(WidgetTester tester, Widget page, ({Locale locale, Size size, List<Override> overrides}) cfg) async {
  tester.view.physicalSize = cfg.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: _baseOverrides(cfg.overrides),
      child: MaterialApp(
        locale: cfg.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(cfg.locale),
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _testMassScheduleAr(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const MassSchedulePage(),
    (
      locale: const Locale('ar'),
      size: const Size(1280, 900),
      overrides: [
        liturgiesProvider.overrideWithValue(AsyncData([
          Liturgy(id: 'l1', type: 'mass', nameAr: 'قداس الجمعة', nameEn: 'Friday Mass', weekday: 5, start: '07:30', end: '10:00', updatedAt: _dec08),
        ])),
        seasonsProvider.overrideWithValue(AsyncData([
          Season(id: 's1', key: 'kiahk', nameAr: 'كيهك', nameEn: 'Kiahk', active: false, updatedAt: _dec10),
        ])),
      ],
    ),
  );
  final stamp = find.byKey(const Key('pageHeaderLastUpdated'));
  expect(stamp, findsOneWidget);
  expect(tester.widget<Text>(stamp).data, 'آخر تحديث: ١٠ ديسمبر ٢٠٢٦ · 06:30 م');
}

Future<void> _testMassScheduleEn(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const MassSchedulePage(),
    (
      locale: const Locale('en'),
      size: const Size(1280, 900),
      overrides: [
        liturgiesProvider.overrideWithValue(AsyncData([
          Liturgy(id: 'l1', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: 5, start: '07:30', end: '10:00', updatedAt: _may14),
        ])),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
      ],
    ),
  );
  final stamp = find.byKey(const Key('pageHeaderLastUpdated'));
  expect(stamp, findsOneWidget);
  expect(tester.widget<Text>(stamp).data, 'Last updated: 14 May 2026 · 06:30 PM');
  expect(find.descendant(of: find.byType(Footer), matching: find.textContaining('Last updated')), findsNothing);
}

Future<void> _testMassScheduleSeedHidden(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const MassSchedulePage(),
    (
      locale: const Locale('ar'),
      size: const Size(1280, 900),
      overrides: [
        liturgiesProvider.overrideWithValue(const AsyncData([
          Liturgy(id: 'l1', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: 5, start: '07:30', end: '10:00'),
        ])),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
      ],
    ),
  );
  expect(find.byKey(const Key('pageHeaderLastUpdated')), findsNothing);
  expect(find.textContaining('آخر تحديث'), findsNothing);
}

Future<void> _testEducationFreshness(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const EducationPage(),
    (
      locale: const Locale('ar'),
      size: const Size(1280, 900),
      overrides: [
        meetingsProvider.overrideWithValue(AsyncData([
          Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth', weekday: 5, start: '19:00', updatedAt: _dec08),
          Meeting(id: 'm2', stage: 'primary', nameAr: 'ابتدائي', nameEn: 'Primary', weekday: 5, start: '10:00', updatedAt: _dec10),
        ])),
      ],
    ),
  );
  expect(find.text('آخر تحديث: ١٠ ديسمبر ٢٠٢٦ · 06:30 م'), findsOneWidget);

  await _pumpPage(
    tester,
    const EducationPage(),
    (
      locale: const Locale('en'),
      size: const Size(1280, 900),
      overrides: [
        meetingsProvider.overrideWithValue(const AsyncData([
          Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع', nameEn: 'Youth', weekday: 5, start: '19:00'),
        ])),
      ],
    ),
  );
  expect(find.byKey(const Key('pageHeaderLastUpdated')), findsNothing);
}

Future<void> _testActivitiesFreshness(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const ActivitiesPage(),
    (
      locale: const Locale('en'),
      size: const Size(1280, 900),
      overrides: [
        activitiesProvider.overrideWithValue(AsyncData([
          Activity(id: 'a1', category: 'choir', titleAr: 'كورال', titleEn: 'Choir', updatedAt: _may14),
        ])),
      ],
    ),
  );
  expect(find.text('Last updated: 14 May 2026 · 06:30 PM'), findsOneWidget);

  await _pumpPage(
    tester,
    const ActivitiesPage(),
    (
      locale: const Locale('ar'),
      size: const Size(1280, 900),
      overrides: [
        activitiesProvider.overrideWithValue(const AsyncData([
          Activity(id: 'a1', category: 'choir', titleAr: 'كورال', titleEn: 'Choir'),
        ])),
      ],
    ),
  );
  expect(find.byKey(const Key('pageHeaderLastUpdated')), findsNothing);
}

Future<void> _testNarrowPhoneNoOverflow(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const MassSchedulePage(),
    (
      locale: const Locale('ar'),
      size: const Size(320, 800),
      overrides: [
        liturgiesProvider.overrideWithValue(AsyncData([
          Liturgy(id: 'l1', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: 5, start: '07:30', end: '10:00', updatedAt: _dec10),
        ])),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
      ],
    ),
  );
  expect(find.byKey(const Key('pageHeaderLastUpdated')), findsOneWidget);
  expect(tester.takeException(), isNull);
}
