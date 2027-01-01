import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/responsive_grid.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeMediaRepo implements MediaRepository {
  @override
  Future<Uint8List?> load(String id) async => _tinyPng;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _church = ChurchSettings(
  nameAr: 'كنيسة مكسيموس ودوماديوس',
  nameEn: 'St. Maximus & St. Domadius Church',
  addressAr: 'العصافرة',
  addressEn: 'El-Asafra',
);

const _choirActivities = [
  Activity(
    id: 'choir-1',
    category: 'choir',
    titleAr: 'كورال أفا موسى',
    titleEn: 'Avamose Choir',
    descAr: 'كورال الكنيسة باسم القوي الأنبا موسى الأسود.',
    link: 'https://www.facebook.com/avamose',
  ),
  Activity(
    id: 'choir-2',
    category: 'choir',
    titleAr: 'خورس الشمامسة',
    titleEn: 'Deacons Choir',
    descAr: 'خورس الشمامسة يشارك في صلوات الكنيسة وأعيادها.',
  ),
  Activity(
    id: 'youth-1',
    category: 'youth',
    titleAr: 'خدمة الشباب الجامعي بالكنيسة',
    titleEn: 'University Youth Ministry',
    descAr: 'اجتماعات وخدمات متنوعة للشباب الجامعي أسبوعيًا.',
    scheduleAr: 'الجمعة 7:00 م',
    image: MediaImage.inline('img-youth-1'),
  ),
];

const _sampleMeetings = [
  Meeting(
    id: 'm-1',
    stage: 'primary',
    nameAr: 'مدارس الأحد ابتدائي',
    nameEn: 'Primary Sunday School',
    weekday: 5,
    start: '10:00',
    hallAr: 'قاعة مارجرجس',
    facebookUrl: 'https://www.facebook.com/primary',
  ),
  Meeting(
    id: 'm-2',
    stage: 'primary',
    nameAr: 'مدارس الأحد إعدادي',
    nameEn: 'Prep Sunday School',
    weekday: 5,
    start: '11:30',
  ),
  Meeting(
    id: 'm-3',
    stage: 'youth',
    nameAr: 'اجتماع الشباب',
    nameEn: 'Youth Meeting',
    weekday: 4,
    start: '19:00',
  ),
];

class _PumpOptions {
  const _PumpOptions({
    this.overrides = const [],
    this.size = const Size(1280, 900),
    this.textScale = 1.0,
    this.themeKey = ThemePresets.goldenHour,
  });

  final List<Override> overrides;
  final Size size;
  final double textScale;
  final String themeKey;
}

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, [
  _PumpOptions options = const _PumpOptions(),
]) async {
  tester.view.physicalSize = options.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  const locale = Locale('ar');
  final palette = ThemePresets.palettes[options.themeKey]!.normalized();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        mediaRepositoryProvider.overrideWithValue(_FakeMediaRepo()),
        settingsProvider.overrideWithValue(const AsyncData(_church)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
        ...options.overrides,
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale, palette: palette, key: options.themeKey),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(options.textScale)),
          child: Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _testActivitiesFilterBarAndGrid(WidgetTester tester) async {
  await _pumpPage(
    tester,
    const ActivitiesPage(),
    _PumpOptions(overrides: [activitiesProvider.overrideWithValue(const AsyncData(_choirActivities))]),
  );

  final pills = find.byType(PosterFilterPill);
  final grids = tester.widgetList<SliverResponsiveGrid>(find.byType(SliverResponsiveGrid)).toList();
  final minHeight = [
    for (final k in const [Key('activityCat-all'), Key('activityCat-choir'), Key('activityCat-youth')])
      tester.getSize(find.byKey(k)).height,
  ].reduce((a, b) => a < b ? a : b);

  expect(
    (
      pills.evaluate().length,
      find.byType(ChoiceChip).evaluate().length,
      minHeight >= 48,
      grids.isNotEmpty && grids.every((g) => g.equalRowHeights),
    ),
    (3, 0, true, true),
  );
}

Future<void> _testActivitiesSingleItemWideScaling(WidgetTester tester) async {
  final singleYouth = [activitiesProvider.overrideWithValue(AsyncData([_choirActivities[2]]))];

  await _pumpPage(
    tester,
    const ActivitiesPage(),
    _PumpOptions(overrides: singleYouth, size: const Size(720, 900)),
  );
  final wideAt100 = find.byKey(const ValueKey('activityWideCard-youth-1')).evaluate().length;

  await _pumpPage(
    tester,
    const ActivitiesPage(),
    _PumpOptions(overrides: singleYouth, size: const Size(720, 1200), textScale: 2.0),
  );
  final wideAt200 = find.byKey(const ValueKey('activityWideCard-youth-1')).evaluate().length;

  expect(
    (wideAt100, wideAt200, find.text('خدمة الشباب الجامعي بالكنيسة').evaluate().length, tester.takeException()),
    (1, 0, 1, null),
  );
}

Future<void> _testEducationFilterBarAndGrid(WidgetTester tester) async {
  final normalFri = DateTime.utc(2026, 12, 11, 10, 0);
  await _pumpPage(
    tester,
    const EducationPage(),
    _PumpOptions(
      overrides: [
        nowProvider.overrideWithValue(AsyncData(normalFri)),
        meetingsProvider.overrideWithValue(const AsyncData(_sampleMeetings)),
      ],
    ),
  );

  final pills = find.byType(PosterFilterPill);
  final grids = tester.widgetList<SliverResponsiveGrid>(find.byType(SliverResponsiveGrid)).toList();
  final minHeight = [
    for (final k in const [
      Key('educationFilter-all'),
      Key('educationFilter-sundaySchool'),
      Key('educationFilter-youthGraduates'),
    ])
      tester.getSize(find.byKey(k)).height,
  ].reduce((a, b) => a < b ? a : b);

  expect(
    (
      pills.evaluate().length >= 3,
      find.byType(ChoiceChip).evaluate().length,
      minHeight >= 48,
      grids.isNotEmpty && grids.every((g) => g.equalRowHeights),
    ),
    (true, 0, true, true),
  );
}

Future<void> _testEducationHolyWeekPauseNotice(WidgetTester tester) async {
  final holyFri = CairoTime.at(2026, 4, 10, 10 * 60).toUtc();
  for (final themeKey in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
    await _pumpPage(
      tester,
      const EducationPage(),
      _PumpOptions(
        themeKey: themeKey,
        overrides: [
          nowProvider.overrideWithValue(AsyncData(holyFri)),
          meetingsProvider.overrideWithValue(const AsyncData(_sampleMeetings)),
        ],
      ),
    );

    final noticeFinder = find.byKey(const Key('educationMeetingsPausedNotice'));
    final card = tester.widget<PosterSurfaceCard>(noticeFinder);
    final oc = OccasionColors(ThemePresets.palettes[themeKey]!.normalized(), key: themeKey);
    final ratio = contrastRatio(
      oc.poster.parchmentInk.toARGB32(),
      oc.poster.parchmentSurface.toARGB32(),
    );
    expect(
      (card.variant, ratio >= kBodyContrast, tester.takeException()),
      (PosterSurfaceVariant.parchment, true, null),
      reason: themeKey,
    );
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('ActivitiesPage Poster parity', () {
    testWidgets(
      'uses >= 48x48dp PosterFilterPill bar and equalRowHeights SliverResponsiveGrid',
      _testActivitiesFilterBarAndGrid,
    );
    testWidgets(
      'single-item activity renders wide at 100% scale and stacks vertically at 200% scale on 640-800px',
      _testActivitiesSingleItemWideScaling,
    );
  });

  group('EducationPage Poster parity', () {
    testWidgets(
      'uses >= 48x48dp PosterFilterPill bar and equalRowHeights SliverResponsiveGrid on desktop',
      _testEducationFilterBarAndGrid,
    );
    testWidgets(
      'Holy Week pause notice renders inside PosterSurfaceCard in light and dark seasonal themes',
      _testEducationHolyWeekPauseNotice,
    );
  });
}
