import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/widgets/cards.dart' show AddToCalendarButton;
import 'package:church_portal/ui/widgets/poster_system.dart' show PosterFilterPill;
import 'package:church_portal/ui/widgets/remind_me.dart';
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

// Friday 2026-12-11 10:00 UTC -> 12:00 Cairo (ISO weekday 5).
final _fridayCairo = DateTime.utc(2026, 12, 11, 10, 0);
// Monday 2026-12-14 10:00 UTC -> 12:00 Cairo (ISO weekday 1).
final _mondayCairo = DateTime.utc(2026, 12, 14, 10, 0);

const _sampleMeetings = [
  Meeting(id: 'm_ss', stage: 'primary', nameAr: 'ابتدائي', nameEn: 'Primary class', weekday: 5, start: '10:00'),
  Meeting(id: 'm_yg', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth meeting', weekday: 4, start: '19:00'),
  Meeting(id: 'm_sp', stage: 'family', nameAr: 'اجتماع الأسرة', nameEn: 'Family meeting', weekday: 5, start: '20:00'),
  Meeting(id: 'm_ot', stage: 'custom_stage', nameAr: 'اجتماع خاص إضافي', nameEn: 'Extra stage meeting', weekday: 5, start: '17:00'),
];

List<Override> _baseOverrides({
  required DateTime nowUtc,
  required Override meetingsOverride,
  FeatureSettings features = FeatureSettings.defaults,
}) =>
    [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      settingsProvider.overrideWithValue(const AsyncData(_church)),
      featuresStreamProvider.overrideWithValue(AsyncData(features)),
      customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      nowProvider.overrideWithValue(AsyncData(nowUtc)),
      meetingsOverride,
    ];

Future<void> _pumpEducation(
  WidgetTester tester, {
  required List<Override> overrides,
  Locale locale = const Locale('en'),
  Size size = const Size(1280, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: overrides,
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(
        locale,
        palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(),
        key: ThemePresets.goldenHour,
      ),
      home: const Scaffold(body: EducationPage()),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  group('EducationPage stage-group & today filter chips', _registerChipTests);
  group('EducationPage responsive & locale layout', _registerLayoutTests);
  group('EducationPage meeting pauses & reminders', _registerPauseTests);
}

void _registerChipTests() {
  testWidgets('filters by stage group, today, and back to all on chip taps', _testChipTapFiltering);
  testWidgets('omits today chip when no meeting matches todayWeekday', _testOmitTodayChip);
  testWidgets('hides filter bar when fewer than two filter options exist', _testHideFilterBar);
  testWidgets(
    'falls back to all when live update removes meetings for active filter',
    _testLiveStreamFallback,
  );
}

Future<void> _testChipTapFiltering(WidgetTester tester) async {
  await _pumpEducation(
    tester,
    overrides: _baseOverrides(
      nowUtc: _fridayCairo,
      meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData(_sampleMeetings)),
    ),
  );

  expect(find.byKey(const Key('educationFilter-all')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-sundaySchool')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-youthGraduates')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-specialMeetings')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-today')), findsOneWidget);
  final scrollable = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(find.text('Extra stage meeting'), 300, scrollable: scrollable);
  expect(find.text('Extra stage meeting'), findsOneWidget);
  await tester.scrollUntilVisible(
    find.byKey(const Key('educationFilter-youthGraduates')),
    -300,
    scrollable: scrollable,
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('educationFilter-youthGraduates')));
  await tester.pumpAndSettle();
  expect(find.text('Youth meeting'), findsOneWidget);
  expect(find.text('Primary class'), findsNothing);
  expect(find.text('Family meeting'), findsNothing);
  expect(find.text('Extra stage meeting'), findsNothing);
  expect(find.byKey(const Key('educationHeader-youthGraduates')), findsOneWidget);
  expect(find.byKey(const Key('educationHeader-sundaySchool')), findsNothing);

  await tester.tap(find.byKey(const Key('educationFilter-today')));
  await tester.pumpAndSettle();
  expect(find.text('Primary class'), findsOneWidget);
  expect(find.text('Family meeting'), findsOneWidget);
  expect(find.text('Extra stage meeting'), findsOneWidget);
  expect(find.text('Youth meeting'), findsNothing);
  expect(find.byKey(const Key('educationHeader-otherStages')), findsOneWidget);

  await tester.tap(find.byKey(const Key('educationFilter-all')));
  await tester.pumpAndSettle();
  expect(find.text('Youth meeting'), findsOneWidget);
  expect(find.text('Primary class'), findsOneWidget);
}

Future<void> _testOmitTodayChip(WidgetTester tester) async {
  await _pumpEducation(
    tester,
    overrides: _baseOverrides(
      nowUtc: _mondayCairo,
      meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData(_sampleMeetings)),
    ),
  );

  expect(find.byKey(const Key('educationFilter-all')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-sundaySchool')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-today')), findsNothing);
}

Future<void> _testHideFilterBar(WidgetTester tester) async {
  const singleGroup = [
    Meeting(id: 'm1', stage: 'primary', nameAr: 'ابتدائي', nameEn: 'Primary class', weekday: 5, start: '10:00'),
  ];
  await _pumpEducation(
    tester,
    overrides: _baseOverrides(
      nowUtc: _mondayCairo,
      meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData(singleGroup)),
    ),
  );

  expect(find.byKey(const Key('educationFilter-all')), findsNothing);
  expect(find.byType(PosterFilterPill), findsNothing);
  expect(find.byType(ChoiceChip), findsNothing);
  expect(find.text('Primary class'), findsOneWidget);
}

Future<void> _testLiveStreamFallback(WidgetTester tester) async {
  final controller = StreamController<List<Meeting>>();
  addTearDown(controller.close);
  controller.add(_sampleMeetings);

  await _pumpEducation(
    tester,
    overrides: _baseOverrides(
      nowUtc: _fridayCairo,
      meetingsOverride: meetingsProvider.overrideWith((ref) => controller.stream),
    ),
  );

  await tester.tap(find.byKey(const Key('educationFilter-youthGraduates')));
  await tester.pumpAndSettle();
  expect(find.text('Youth meeting'), findsOneWidget);
  expect(find.text('Primary class'), findsNothing);

  controller.add(const [
    Meeting(id: 'm_ss', stage: 'primary', nameAr: 'ابتدائي', nameEn: 'Primary class', weekday: 5, start: '10:00'),
    Meeting(id: 'm_sp', stage: 'family', nameAr: 'اجتماع الأسرة', nameEn: 'Family meeting', weekday: 5, start: '20:00'),
  ]);
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('educationFilter-youthGraduates')), findsNothing);
  expect(find.text('Primary class'), findsOneWidget);
  expect(find.text('Family meeting'), findsOneWidget);
}

void _registerLayoutTests() {
  for (final locale in const [Locale('ar'), Locale('en')]) {
    for (final width in const [320.0, 400.0, 1400.0]) {
      testWidgets(
        'renders chips cleanly in ${locale.languageCode} at ${width.toInt()}px',
        (tester) => _testResponsiveLocale(tester, locale, width),
      );
    }
  }
}

Future<void> _testResponsiveLocale(
  WidgetTester tester,
  Locale locale,
  double width,
) async {
  await _pumpEducation(
    tester,
    locale: locale,
    size: Size(width, 900),
    overrides: _baseOverrides(
      nowUtc: _fridayCairo,
      meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData(_sampleMeetings)),
    ),
  );

  expect(tester.takeException(), isNull);
  expect(find.byKey(const Key('educationFilter-all')), findsOneWidget);
  expect(find.byKey(const Key('educationFilter-today')), findsOneWidget);
  final dir = Directionality.of(tester.element(find.byKey(const Key('educationFilter-all'))));
  expect(dir, locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr);
}

void _registerPauseTests() {
  testWidgets('shows calm Arabic notice during Holy Week, hides Today chip/badge, and skips paused date for RemindMeButton', _testHolyWeekPause);
  testWidgets('routes /church-education through FeatureGate for active hideMeetings vs explicitly disabled', _testRoutedHideMeetingsGate);
  testWidgets('ItemDetailPage shows detailPausedPill and advances actions past Holy Week', _testMeetingDetailHolyWeekPause);
  testWidgets('ItemDetailPage hides actions when validUntil expires during Holy Week', _testMeetingDetailExpiredDuringHolyWeek);
  testWidgets('ItemDetailPage omits detailPausedPill before staged hideMeetings while advancing actions', _testMeetingDetailStagedHideMeetings);
  testWidgets('ItemDetailPage leaves non-meeting activities unaffected during Holy Week', _testActivityDetailHolyWeekUnaffected);
}

Future<void> _pumpRoutedEducation(WidgetTester tester, DateTime nowUtc, FeatureSettings features, List<Meeting> meetings) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: _baseOverrides(nowUtc: nowUtc, meetingsOverride: meetingsProvider.overrideWithValue(AsyncData(meetings)), features: features));
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar'), Locale('en')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar'), palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(), key: ThemePresets.goldenHour), routerConfig: router,
    ),
  ));
  router.go('/church-education');
  await tester.pumpAndSettle();
}

const _friMeeting = Meeting(id: 'm_fri', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth', weekday: 5, start: '19:00');
const _sunMeeting = Meeting(id: 'm_sun', stage: 'primary', nameAr: 'ابتدائي', nameEn: 'Primary', weekday: 7, start: '10:00');
const _undatedMeeting = Meeting(id: 'm_und', stage: 'family', nameAr: 'الأسرة', nameEn: 'Family', start: '18:00');
const _sampleActivity = Activity(id: 'act_1', category: 'scout', titleAr: 'الكشافة', titleEn: 'Scouts', scheduleAr: 'الجمعة', scheduleEn: 'Friday');
final _reminderFeatures = FeatureSettings.fromMap({'push': true, 'pushTypes': ['reminders']});

Future<void> _pumpDetailPage(WidgetTester tester, {required DetailKind kind, required String id, required List<Override> overrides}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: overrides,
    child: MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar'), Locale('en')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar'), palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(), key: ThemePresets.goldenHour),
      home: Scaffold(body: ItemDetailPage(kind: kind, id: id)),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _testHolyWeekPause(WidgetTester tester) async {
  final holyFri = CairoTime.at(2026, 4, 10, 10 * 60).toUtc();
  await _pumpEducation(
    tester,
    locale: const Locale('ar'),
    overrides: _baseOverrides(
      nowUtc: holyFri,
      meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData([_friMeeting, _sunMeeting, _undatedMeeting])),
      features: _reminderFeatures,
    ),
  );
  final reminds = tester.widgetList<RemindMeButton>(find.byType(RemindMeButton)).toList();
  expect(
    (
      find.byKey(const Key('educationMeetingsPausedNotice')).evaluate().length,
      find.byKey(const Key('educationFilter-today')).evaluate().length,
      find.text('اليوم').evaluate().length,
      CairoTime.calendarDate(reminds.firstWhere((b) => b.title['ar'] == 'اجتماع الشباب').startsAt),
    ),
    (1, 0, 0, DateTime(2026, 4, 17)),
  );
}

Future<void> _testMeetingDetailHolyWeekPause(WidgetTester tester) async {
  final holyFri = CairoTime.at(2026, 4, 10, 10 * 60).toUtc();
  await _pumpDetailPage(
    tester,
    kind: DetailKind.meeting,
    id: _friMeeting.id,
    overrides: _baseOverrides(nowUtc: holyFri, meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData([_friMeeting])), features: _reminderFeatures),
  );
  expect(
    (
      find.byKey(const Key('detailPausedPill')).evaluate().length,
      CairoTime.calendarDate(tester.widget<AddToCalendarButton>(find.byKey(const Key('detailAddToCalendar'))).startsAt),
      CairoTime.calendarDate(tester.widget<RemindMeButton>(find.byType(RemindMeButton)).startsAt),
    ),
    (1, DateTime(2026, 4, 17), DateTime(2026, 4, 17)),
  );
}

Future<void> _testMeetingDetailExpiredDuringHolyWeek(WidgetTester tester) async {
  final holyWed = CairoTime.at(2026, 4, 8, 10 * 60).toUtc();
  final expiring = Meeting(id: 'm_exp', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth', weekday: 5, start: '19:00', validUntil: DateTime.utc(2026, 4, 11));
  await _pumpDetailPage(
    tester,
    kind: DetailKind.meeting,
    id: expiring.id,
    overrides: _baseOverrides(nowUtc: holyWed, meetingsOverride: meetingsProvider.overrideWithValue(AsyncData([expiring])), features: _reminderFeatures),
  );
  expect(
    (
      find.byKey(const Key('detailPausedPill')).evaluate().length,
      find.byKey(const Key('detailAddToCalendar')).evaluate().length,
      find.byType(RemindMeButton).evaluate().length,
    ),
    (1, 0, 0),
  );
}

Future<void> _testMeetingDetailStagedHideMeetings(WidgetTester tester) async {
  final before = CairoTime.at(2026, 6, 3, 10 * 60).toUtc();
  final preset = {
    'seasonId': 'rev-1', 'seasonKey': 'revival_moses',
    'startsAt': CairoTime.at(2026, 6, 4, 0).toUtc().toIso8601String(), 'endsAt': CairoTime.at(2026, 6, 11, 0).toUtc().toIso8601String(),
    'options': [PresetOption.hideMeetings], 'previous': {PresetPrev.meetings: true}, 'staged': const <String, dynamic>{},
  };
  await _pumpDetailPage(
    tester,
    kind: DetailKind.meeting,
    id: _friMeeting.id,
    overrides: _baseOverrides(
      nowUtc: before,
      meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData([_friMeeting])),
      features: FeatureSettings.fromMap({'push': true, 'pushTypes': ['reminders'], 'seasonPreset': preset}),
    ),
  );
  expect(
    (
      find.byKey(const Key('detailPausedPill')).evaluate().length,
      CairoTime.calendarDate(tester.widget<AddToCalendarButton>(find.byKey(const Key('detailAddToCalendar'))).startsAt),
      CairoTime.calendarDate(tester.widget<RemindMeButton>(find.byType(RemindMeButton)).startsAt),
    ),
    (0, DateTime(2026, 6, 12), DateTime(2026, 6, 12)),
  );
}

Future<void> _testActivityDetailHolyWeekUnaffected(WidgetTester tester) async {
  final holyFri = CairoTime.at(2026, 4, 10, 10 * 60).toUtc();
  await _pumpDetailPage(
    tester,
    kind: DetailKind.activity,
    id: _sampleActivity.id,
    overrides: [
      ..._baseOverrides(nowUtc: holyFri, meetingsOverride: meetingsProvider.overrideWithValue(const AsyncData([])), features: _reminderFeatures),
      activitiesProvider.overrideWithValue(const AsyncData([_sampleActivity])),
    ],
  );
  expect((find.text('الكشافة').evaluate().length, find.byKey(const Key('detailPausedPill')).evaluate().length), (1, 0));
}

Future<void> _testRoutedHideMeetingsGate(WidgetTester tester) async {
  final during = CairoTime.at(2026, 6, 4, 10 * 60).toUtc();
  final before = CairoTime.at(2026, 6, 3, 10 * 60).toUtc();
  final preset = {
    'seasonId': 'rev-1', 'seasonKey': 'revival_moses',
    'startsAt': CairoTime.at(2026, 6, 4, 0).toUtc().toIso8601String(), 'endsAt': CairoTime.at(2026, 6, 11, 0).toUtc().toIso8601String(),
    'options': [PresetOption.hideMeetings], 'previous': {PresetPrev.meetings: true}, 'staged': const <String, dynamic>{},
  };
  await _pumpRoutedEducation(tester, during, FeatureSettings.fromMap({'push': true, 'pushTypes': ['reminders'], 'seasonPreset': preset}), const [_friMeeting]);
  expect(find.byKey(const Key('educationMeetingsPausedNotice')), findsOneWidget);
  expect(find.textContaining('الموسم الحالي'), findsOneWidget);
  expect(find.byKey(const Key('sectionUnavailable')), findsNothing);
  expect(find.text('اجتماع الشباب'), findsNothing);

  await _pumpRoutedEducation(tester, during, FeatureSettings.fromMap({'sections': {Sections.meetings: false}, 'seasonPreset': preset}), const [_friMeeting]);
  expect(find.byKey(const Key('sectionUnavailable')), findsOneWidget);
  expect(find.byKey(const Key('educationMeetingsPausedNotice')), findsNothing);
  expect(find.text('اجتماع الشباب'), findsNothing);

  await _pumpRoutedEducation(tester, before, FeatureSettings.fromMap({'push': true, 'pushTypes': ['reminders'], 'seasonPreset': preset}), const [_friMeeting]);
  expect(find.byKey(const Key('educationMeetingsPausedNotice')), findsNothing);
  expect(find.text('اجتماع الشباب'), findsOneWidget);
  expect(CairoTime.calendarDate(tester.widget<RemindMeButton>(find.byType(RemindMeButton)).startsAt), DateTime(2026, 6, 12));
}
