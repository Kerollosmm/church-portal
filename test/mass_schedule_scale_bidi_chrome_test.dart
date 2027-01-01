import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _arabicIndicRe = r'[\u0660-\u0669]';

class _ScheduleViewport {
  final Size size;
  final String? initialSeason;

  const _ScheduleViewport({
    required this.size,
    this.initialSeason,
  });
}

class _ScheduleScenario {
  final _ScheduleViewport viewport;
  final List<Liturgy> liturgies;
  final List<Season> seasons;
  final DateTime now;

  const _ScheduleScenario({
    required this.viewport,
    required this.liturgies,
    required this.seasons,
    required this.now,
  });
}

Future<void> _pumpArabicSchedule(WidgetTester tester, _ScheduleScenario scenario) async {
  tester.view.physicalSize = scenario.viewport.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        liturgiesProvider.overrideWithValue(AsyncData(scenario.liturgies)),
        seasonsProvider.overrideWithValue(AsyncData(scenario.seasons)),
        nowProvider.overrideWithValue(AsyncData(scenario.now)),
        settingsProvider.overrideWithValue(
          const AsyncData(
            ChurchSettings(
              nameAr: 'كنيسة مكسيموس ودوماديوس',
              nameEn: 'St. Maximus & St. Domadius Church',
              addressAr: 'نهاية شارع 45',
              addressEn: 'End of St. 45',
            ),
          ),
        ),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ],
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(
          const Locale('ar'),
          palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(),
          key: ThemePresets.goldenHour,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
          child: child!,
        ),
        home: Scaffold(body: MassSchedulePage(initialSeason: scenario.viewport.initialSeason)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    240,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

String _joinedText(WidgetTester tester, Finder container) {
  return tester
      .widgetList<Text>(find.descendant(of: container, matching: find.byType(Text)))
      .map((t) => t.data ?? '')
      .join(' ');
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  for (final size in const [Size(390, 844), Size(1366, 900)]) {
    testWidgets(
      '/mass-schedule at 200% AR RTL (${size.width.toInt()}x${size.height.toInt()}) wraps toggle & time badge and unifies seasonModeBanner',
      (tester) => _testActiveSeasonAt200Scale(tester, size),
    );
  }

  testWidgets(
    'compact noCurrentSeasons uses PosterSurfaceCard(parchment) and BiDi-isolates nextSeasonDetail',
    _testCompactNoCurrentSeasonsChromeAndBidi,
  );

  testWidgets(
    'seasonal notHeldOn and LiturgyCard validUntilPill emit Western digits inside LRI/PDI BiDi marks',
    _testSeasonalNotHeldOnAndValidUntilBidi,
  );
}

_ScheduleScenario _activeSeasonScenario(Size size) {
  final kiahk = Season(
    id: 'kiahk',
    key: 'kiahk',
    nameAr: 'موسم كيهك',
    nameEn: 'Kiahk Season',
    startsAt: CairoTime.at(2026, 12, 10),
    endsAt: CairoTime.at(2027, 1, 7),
    replacesRegular: false,
  );
  const kiahkMass = Liturgy(
    id: 'kiahk-mass',
    type: 'mass',
    nameAr: 'قداس كيهك الصباحي',
    nameEn: 'Kiahk Morning Mass',
    seasonKey: 'kiahk',
    weekday: 1,
    start: '05:00',
    end: '08:00',
  );
  const weeklyMass = Liturgy(
    id: 'weekly-mass',
    type: 'mass',
    nameAr: 'قداس أسبوعي',
    nameEn: 'Weekly Mass',
    weekday: 1,
    start: '07:00',
    end: '09:30',
  );
  return _ScheduleScenario(
    viewport: _ScheduleViewport(size: size, initialSeason: '1'),
    liturgies: const [kiahkMass, weeklyMass],
    seasons: [kiahk],
    now: CairoTime.at(2026, 12, 14, 9 * 60),
  );
}

Future<void> _expectModeToggleWraps(WidgetTester tester) async {
  final toggleFinder = find.byKey(const Key('scheduleModeToggle'));
  await _scrollTo(tester, toggleFinder);
  final weeklyLabel = tester.widget<Text>(find.byKey(const Key('scheduleModeWeekly')));
  final seasonsLabel = tester.widget<Text>(find.byKey(const Key('scheduleModeSeasons')));
  expect(
    {
      'exception': tester.takeException(),
      'fittedBoxCount': find.descendant(of: toggleFinder, matching: find.byType(FittedBox)).evaluate().length,
      'toggleMinHeightOk': tester.getSize(toggleFinder).height >= 48,
      'weeklySoftWrap': weeklyLabel.softWrap,
      'weeklyMaxLines': weeklyLabel.maxLines,
      'seasonsSoftWrap': seasonsLabel.softWrap,
      'seasonsMaxLines': seasonsLabel.maxLines,
    },
    {
      'exception': null,
      'fittedBoxCount': 0,
      'toggleMinHeightOk': true,
      'weeklySoftWrap': true,
      'weeklyMaxLines': null,
      'seasonsSoftWrap': true,
      'seasonsMaxLines': null,
    },
  );
}

Future<void> _expectSeasonBannerChrome(WidgetTester tester) async {
  final bannerFinder = find.byKey(const Key('seasonModeBanner'));
  await _scrollTo(tester, bannerFinder);
  final bannerCard = tester.widget<PosterSurfaceCard>(bannerFinder);
  final weeklyLinkSize = tester.getSize(find.byKey(const Key('seasonModeWeeklyLink')));
  expect(
    {
      'variant': bannerCard.variant,
      'linkMinWidthOk': weeklyLinkSize.width >= 48,
      'linkMinHeightOk': weeklyLinkSize.height >= 48,
    },
    {
      'variant': PosterSurfaceVariant.parchment,
      'linkMinWidthOk': true,
      'linkMinHeightOk': true,
    },
  );
}

Future<void> _expectTimeBadgeWraps(WidgetTester tester) async {
  final timeBadgeFinder = find.byKey(const ValueKey('liturgyTime-kiahk-mass'));
  await _scrollTo(tester, timeBadgeFinder);
  final timeTextWidget = tester.widget<Text>(
    find.descendant(of: timeBadgeFinder, matching: find.byType(Text)),
  );
  final timeText = timeTextWidget.data ?? '';
  final shareSize = tester.getSize(find.byKey(const ValueKey('liturgyShare-kiahk-mass')));
  expect(
    {
      'exception': tester.takeException(),
      'softWrap': timeTextWidget.softWrap,
      'maxLines': timeTextWidget.maxLines,
      'overflow': timeTextWidget.overflow,
      'hasStartBidi': timeText.contains('\u206605:00\u2069'),
      'hasEndBidi': timeText.contains('\u206608:00\u2069'),
      'noArabicIndic': !RegExp(_arabicIndicRe).hasMatch(timeText),
      'shareMinWidthOk': shareSize.width >= 48,
      'shareMinHeightOk': shareSize.height >= 48,
    },
    {
      'exception': null,
      'softWrap': true,
      'maxLines': null,
      'overflow': null,
      'hasStartBidi': true,
      'hasEndBidi': true,
      'noArabicIndic': true,
      'shareMinWidthOk': true,
      'shareMinHeightOk': true,
    },
  );
}

Future<void> _testActiveSeasonAt200Scale(WidgetTester tester, Size size) async {
  await _pumpArabicSchedule(tester, _activeSeasonScenario(size));
  await _expectModeToggleWraps(tester);
  await _expectSeasonBannerChrome(tester);
  await _expectTimeBadgeWraps(tester);
}

Future<void> _testCompactNoCurrentSeasonsChromeAndBidi(WidgetTester tester) async {
  final nativityFast = Season(
    id: 'nativity_fast',
    key: 'nativity_fast',
    nameAr: 'صوم الميلاد',
    nameEn: 'Nativity Fast',
    startsAt: CairoTime.at(2026, 11, 25),
    endsAt: CairoTime.at(2027, 1, 6),
    replacesRegular: false,
  );
  final upcomingLit = Liturgy(
    id: 'nf-1',
    type: 'mass',
    nameAr: 'قداس صوم الميلاد',
    nameEn: 'Nativity Fast Mass',
    seasonKey: 'nativity_fast',
    date: CairoTime.at(2026, 11, 26),
    start: '07:00',
    end: '09:00',
  );

  await _pumpArabicSchedule(
    tester,
    _ScheduleScenario(
      viewport: const _ScheduleViewport(size: Size(390, 844), initialSeason: '1'),
      liturgies: [upcomingLit],
      seasons: [nativityFast],
      now: CairoTime.at(2026, 11, 6, 16 * 60),
    ),
  );

  final noticeFinder = find.byKey(const Key('noCurrentSeasons'));
  await _scrollTo(tester, noticeFinder);
  final noticeCard = tester.widget<PosterSurfaceCard>(noticeFinder);
  final noticeText = _joinedText(tester, noticeFinder);
  expect(
    {
      'exception': tester.takeException(),
      'variant': noticeCard.variant,
      'hasBidiDate': noticeText.contains('\u206625\u2069 نوفمبر'),
      'noArabicIndic': !RegExp(_arabicIndicRe).hasMatch(noticeText),
    },
    {
      'exception': null,
      'variant': PosterSurfaceVariant.parchment,
      'hasBidiDate': true,
      'noArabicIndic': true,
    },
  );
}

_ScheduleScenario _notHeldAndValidUntilScenario() {
  final moses = Season(
    id: 'moses',
    key: 'revival_moses',
    nameAr: 'نهضة الأنبا موسى',
    nameEn: 'Anba Moussa Revival',
    startsAt: CairoTime.at(2027, 6, 20),
    endsAt: CairoTime.at(2027, 7, 5),
    replacesRegular: false,
  );
  final apostles = Season(
    id: 'apostles',
    key: 'apostles',
    nameAr: 'صوم الرسل',
    nameEn: "Apostles' Fast",
    startsAt: CairoTime.at(2027, 6, 15),
    endsAt: CairoTime.at(2027, 7, 12),
    replacesRegular: false,
  );
  const sampleService = Liturgy(
    id: 'rev-moses-3',
    type: 'other',
    nameAr: 'نهضة الأربعاء',
    nameEn: 'Wednesday Revival',
    weekday: 3,
    start: '18:30',
    end: '21:00',
    seasonKey: 'revival_moses',
    sample: true,
  );
  final overridingService = Liturgy(
    id: 'apostles-wed-real',
    type: 'other',
    nameAr: 'عشية الرسل',
    nameEn: 'Apostles Vespers',
    date: CairoTime.at(2027, 6, 23),
    start: '18:30',
    end: '20:30',
    seasonKey: 'apostles',
  );
  final limitedWeekly = Liturgy(
    id: 'limited-weekly',
    type: 'mass',
    nameAr: 'قداس صيفي محدود',
    nameEn: 'Limited Summer Mass',
    weekday: 5,
    start: '08:00',
    end: '10:00',
    validFrom: CairoTime.at(2027, 6, 1),
    validUntil: CairoTime.at(2027, 6, 30),
  );
  return _ScheduleScenario(
    viewport: const _ScheduleViewport(size: Size(390, 844), initialSeason: '0'),
    liturgies: [sampleService, overridingService, limitedWeekly],
    seasons: [moses, apostles],
    now: CairoTime.at(2027, 6, 22, 10 * 60),
  );
}

Future<void> _testSeasonalNotHeldOnAndValidUntilBidi(WidgetTester tester) async {
  await _pumpArabicSchedule(tester, _notHeldAndValidUntilScenario());

  final notHeldFinder = find.byKey(const Key('notHeldOn'));
  await _scrollTo(tester, notHeldFinder);
  final notHeldText = _joinedText(tester, notHeldFinder);

  final validUntilFinder = find.byKey(const ValueKey('validUntilPill-limited-weekly'));
  await _scrollTo(tester, validUntilFinder);
  final validUntilText = _joinedText(tester, validUntilFinder);

  expect(
    {
      'exception': tester.takeException(),
      'notHeldBidi': notHeldText.contains('\u206623\u2069 يونيو'),
      'validUntilBidi': validUntilText.contains('\u206630\u2069 يونيو \u20662027\u2069'),
      'noArabicIndic': !RegExp(_arabicIndicRe).hasMatch('$notHeldText $validUntilText'),
    },
    {
      'exception': null,
      'notHeldBidi': true,
      'validUntilBidi': true,
      'noArabicIndic': true,
    },
  );
}
