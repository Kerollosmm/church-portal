// ADR-142: the admin date preview draws one Cairo day exactly as a visitor
// would see it at a simulated moment — running/next service, parallel halls,
// the announced season badge, effective FeatureSettings and suppressed masses.
import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:church_portal/ui/admin/visitor_visual_summary_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import 'admin/admin_test_helpers.dart';

tz.TZDateTime cairo(int y, int m, int d, [int h = 0, int min = 0]) => CairoTime.at(y, m, d, h * 60 + min);

void main() {
  setUpAll(CairoTime.ensureInitialized);
  registerAdminStrings();

  group('ScheduleDatePreviewSheet simulated time', _registerSimulatedTimeGroup);
  group('VisitorVisualSummaryCard in ScheduleDatePreviewSheet', _registerVisualSummaryGroup);
  group('showScheduleDatePreview timeout fallback & re-entry guard', _registerTimeoutAndGuardGroup);
}

const _regular = Liturgy(
  id: 'regular-sun',
  type: 'mass',
  nameAr: 'القداس الأسبوعي',
  nameEn: 'Weekly liturgy',
  weekday: 7,
  start: '07:00',
  end: '09:00',
);

final _revivalSeason = Season(
  id: 'revival',
  key: 'revival_maximus',
  nameAr: 'نهضة القديسين',
  nameEn: 'Saints revival',
  startsAt: DateTime.utc(2027, 4, 1),
  endsAt: DateTime.utc(2027, 5, 31),
  replacesRegular: false,
);

const _revivalMain = Liturgy(
  id: 'revival-main',
  type: 'vespers',
  nameAr: 'نهضة مسائية',
  nameEn: 'Evening revival',
  weekday: 7,
  start: '18:00',
  end: '20:00',
  seasonKey: 'revival_maximus',
  program: ProgramInfo(venue: 'main'),
);

const _revivalLower = Liturgy(
  id: 'revival-lower',
  type: 'vespers',
  nameAr: 'نهضة القاعة',
  nameEn: 'Lower-hall revival',
  weekday: 7,
  start: '18:00',
  end: '20:00',
  seasonKey: 'revival_maximus',
  order: 1,
  program: ProgramInfo(venue: 'lower'),
);

Finder _keyStartingWith(String prefix) => find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(prefix),
      description: 'widget key starting with "$prefix"',
    );

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('ar'),
  double textScale = 1.0,
}) =>
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: MediaQuery(
            data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child,
          ),
        ),
      ),
    );

void _registerSimulatedTimeGroup() {
  testWidgets('advancing to the revival swaps the running service and its parallel hall', _testRevivalSwap);
  testWidgets('an overnight vigil begun the day before still runs after midnight', _testOvernightVigil);
  testWidgets('suppressed regular masses stay inside a collapsed ExpansionTile', _testCollapsedSuppressed);
  testWidgets('the unannounced badge is judged at the simulated moment, not at real now', _testUnannouncedAtSimInstant);
  testWidgets('effective feature pills follow a staged preset inside its window', _testStagedFeaturePills);
  testWidgets('wedding-off pill reflects Coptic multi-day fasts and skips ordinary and weekly Wed/Fri days', _testWeddingOffCalendarFasts);
  testWidgets('wedding-off pill reflects active fasting seasons and respects preview-include-inactive toggle', _testWeddingOffFastingSeasons);
  testWidgets('a next service on a future Cairo day shows its formatted date (#289)', _testFutureDayNextDate);
  testWidgets('normalizes EET (UTC+2) and EEST (UTC+3) UTC midnight-start initialDate and now to Cairo time', _testUtcMidnightStartCairoTime);
  testWidgets('preserves local date-only initialDate while converting UTC now to Cairo time', _testLocalDateOnlyPreserved);
  testWidgets('lays out without overflow at 320/400/1400 px RTL & LTR, including 200% text', _testResponsiveWidths);
}

Future<void> _testRevivalSwap(WidgetTester tester) async {
  const regular = _regular;
  final revivalSeason = _revivalSeason;
  const revivalMain = _revivalMain;
  const revivalLower = _revivalLower;
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [regular, revivalMain, revivalLower],
          seasons: [revivalSeason],
          initialDate: DateTime(2027, 4, 25),
          now: cairo(2027, 4, 25, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      // Morning: the weekly mass runs, the revival is next with the lower hall.
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('القداس الأسبوعي')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('preview-next-revival-main')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('preview-next-revival-main')),
          matching: find.textContaining('القاعة السفلية'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('preview-quick-1800')));
      await tester.pumpAndSettle();

      // Evening: the revival now runs, and its lower hall runs beside it.
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('نهضة مسائية')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.textContaining('القاعة السفلية')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('القداس الأسبوعي')),
        findsNothing,
      );
    }

Future<void> _testOvernightVigil(WidgetTester tester) async {
  final keyStartingWith = _keyStartingWith;
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pascha = Season(
        id: 'pascha',
        key: 'pascha',
        nameAr: 'عيد القيامة',
        nameEn: 'Pascha',
        startsAt: DateTime.utc(2027, 5, 1),
        endsAt: DateTime.utc(2027, 6, 1),
        replacesRegular: false,
      );
      final vigil = Liturgy(
        id: 'vigil',
        type: 'mass',
        nameAr: 'قداس العيد',
        nameEn: 'Pascha vigil',
        date: DateTime(2027, 5, 1),
        start: '22:30',
        end: '03:30',
        seasonKey: 'pascha',
        program: const ProgramInfo(venue: 'main'),
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: [vigil],
          seasons: [pascha],
          initialDate: DateTime(2027, 5, 2),
          now: cairo(2027, 5, 2, 0, 30),
        ),
      ));
      await tester.pumpAndSettle();

      expect(keyStartingWith('preview-hit-vigil-'), findsOneWidget);
      expect(find.textContaining('بدأ أمس'), findsWidgets);
      expect(
        find.descendant(of: find.byKey(const Key('preview-now')), matching: find.text('قداس العيد')),
        findsOneWidget,
      );
    }

Future<void> _testCollapsedSuppressed(WidgetTester tester) async {
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final lent = Season(
        id: 'lent',
        key: 'great_lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
        replacesRegular: true,
      );
      const lentMass = Liturgy(
        id: 'lent-mass',
        type: 'mass',
        nameAr: 'قداس الصوم',
        nameEn: 'Lent liturgy',
        weekday: 5,
        start: '08:00',
        end: '10:00',
        seasonKey: 'great_lent',
      );
      const regularFriday = Liturgy(
        id: 'regular-fri',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday liturgy',
        weekday: 5,
        start: '07:00',
        end: '09:00',
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [regularFriday, lentMass],
          seasons: [lent],
          initialDate: DateTime(2027, 3, 12),
          now: cairo(2027, 3, 12, 7, 0),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('preview-suppressed-regular')), findsOneWidget);
      expect(find.text('قداس الجمعة'), findsNothing);
      expect(find.text('قداس الصوم'), findsWidgets);

      await tester.tap(find.byKey(const Key('preview-suppressed-regular')));
      await tester.pumpAndSettle();

      expect(find.text('قداس الجمعة'), findsOneWidget);
    }

Future<void> _testUnannouncedAtSimInstant(WidgetTester tester) async {
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final nativity = Season(
        id: 'nat',
        key: 'nativity',
        nameAr: 'عيد الميلاد',
        nameEn: 'Nativity',
        startsAt: cairo(2027, 1, 6, 18, 0),
        endsAt: cairo(2027, 1, 7, 23, 59),
        announceUpcoming: false,
      );
      final feast = Liturgy(
        id: 'nat-mass',
        type: 'mass',
        nameAr: 'قداس العيد',
        nameEn: 'Nativity liturgy',
        date: DateTime(2027, 1, 6),
        start: '20:00',
        end: '23:00',
        seasonKey: 'nativity',
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: [feast],
          seasons: [nativity],
          initialDate: DateTime(2027, 1, 6),
          now: cairo(2027, 1, 6, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('preview-season-nat')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unannounced-nat')), findsOneWidget);

      await tester.tap(find.byKey(const Key('preview-quick-1800')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('preview-season-nat')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unannounced-nat')), findsNothing);
    }

Future<void> _testStagedFeaturePills(WidgetTester tester) async {
  const regular = _regular;
  final wrap = _wrap;
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final staged = SeasonPreset(
        seasonId: 'holy-week',
        seasonKey: 'holy_week',
        startsAt: cairo(2027, 4, 20, 18, 0),
        endsAt: cairo(2027, 4, 21),
        options: const [PresetOption.hideMeetings, PresetOption.heroMotionOff, PresetOption.theme],
        isStaged: true,
      );

      await tester.pumpWidget(wrap(
        ScheduleDatePreviewSheet(
          liturgies: const [regular],
          seasons: const [],
          features: FeatureSettings(seasonPreset: staged),
          initialDate: DateTime(2027, 4, 20),
          now: cairo(2027, 4, 20, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      // Outside the staged window the stored switches are untouched.
      expect(find.byKey(const Key('preview-feature-theme')), findsNothing);
      expect(find.byKey(const Key('preview-feature-meetings-off')), findsNothing);
      expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsNothing);

      await tester.tap(find.byKey(const Key('preview-quick-1800')));
      await tester.pumpAndSettle();

      // Inside it, the season's theme and its switch-offs are in effect.
      expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
      expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
    }

Future<void> _testWeddingOffCalendarFasts(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // Great Lent (2027-03-15, Coptic Easter 2027 is May 2): pill appears automatically.
  await tester.pumpWidget(_wrap(ScheduleDatePreviewSheet(
    key: const ValueKey('preview-lent'),
    liturgies: const [_regular],
    seasons: const [],
    initialDate: DateTime(2027, 3, 15),
    now: cairo(2027, 3, 15, 8, 0),
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);

  // Ordinary Tuesday (2027-10-05) and standalone weekly Wed/Fri fasts (2027-10-06, 2027-10-08): pill stays absent.
  for (final day in [DateTime(2027, 10, 5), DateTime(2027, 10, 6), DateTime(2027, 10, 8)]) {
    await tester.pumpWidget(_wrap(ScheduleDatePreviewSheet(
      key: ValueKey('preview-${day.toIso8601String()}'),
      liturgies: const [_regular],
      seasons: const [],
      initialDate: day,
      now: cairo(day.year, day.month, day.day, 8, 0),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview-feature-wedding-off')), findsNothing, reason: 'day=$day');
  }
}

Future<void> _testWeddingOffFastingSeasons(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final activeFast = Season(
    id: 'active-fast',
    key: SeasonKeys.marian,
    nameAr: 'صوم العذراء',
    nameEn: 'St. Mary Fast',
    startsAt: cairo(2027, 10, 1),
    endsAt: cairo(2027, 10, 15),
    active: true,
  );
  await tester.pumpWidget(_wrap(ScheduleDatePreviewSheet(
    key: const ValueKey('preview-active-fast'),
    liturgies: const [_regular],
    seasons: [activeFast],
    initialDate: DateTime(2027, 10, 5),
    now: cairo(2027, 10, 5, 8, 0),
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);

  final inactiveFast = Season(
    id: 'inactive-fast',
    key: SeasonKeys.marian,
    nameAr: 'صوم العذراء',
    nameEn: 'St. Mary Fast',
    startsAt: cairo(2027, 10, 1),
    endsAt: cairo(2027, 10, 15),
    active: false,
  );
  await tester.pumpWidget(_wrap(ScheduleDatePreviewSheet(
    key: const ValueKey('preview-inactive-fast'),
    liturgies: const [_regular],
    seasons: [inactiveFast],
    initialDate: DateTime(2027, 10, 5),
    now: cairo(2027, 10, 5, 8, 0),
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsNothing);

  await tester.tap(find.byKey(const Key('preview-include-inactive')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);
}

Future<void> _testResponsiveWidths(WidgetTester tester) async {
  const regular = _regular;
  final revivalSeason = _revivalSeason;
  const revivalMain = _revivalMain;
  const revivalLower = _revivalLower;
  final wrap = _wrap;
      final lent = Season(
        id: 'lent',
        key: 'great_lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 4, 30),
        replacesRegular: true,
      );
      const lentMass = Liturgy(
        id: 'lent-mass',
        type: 'mass',
        nameAr: 'قداس الصوم',
        nameEn: 'Lent liturgy',
        weekday: 7,
        start: '08:00',
        end: '10:00',
        seasonKey: 'great_lent',
      );

      for (final width in [320.0, 390.0, 400.0, 1366.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          for (final scale in const [1.0, 2.0]) {
            tester.view.physicalSize = Size(width, 2000);
            tester.view.devicePixelRatio = 1;

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(wrap(
              ScheduleDatePreviewSheet(
                key: ValueKey('preview-$width-${locale.languageCode}-$scale'),
                liturgies: const [regular, lentMass, revivalMain, revivalLower],
                seasons: [lent, revivalSeason],
                features: FeatureSettings(
                  today: TodaySettings(
                    liveEnabled: true,
                    liveUrl: 'https://youtu.be/church-live-stream-2027',
                    liveLabelAr: 'البث المباشر لقداس الصوم',
                    liveLabelEn: 'Great Lent liturgy live',
                    liveEndsAt: cairo(2027, 4, 25, 11, 0),
                  ),
                ),
                initialDate: DateTime(2027, 4, 25),
                now: cairo(2027, 4, 25, 8, 0),
              ),
              locale: locale,
              textScale: scale,
            ));
            await tester.pumpAndSettle();

            expect(find.byKey(const Key('preview-visual-summary')), findsOneWidget);
            expect(find.textContaining('18:00'), findsWidgets);
            expect(
              tester.takeException(),
              isNull,
              reason: 'w=$width locale=${locale.languageCode} scale=$scale',
            );
          }
        }
      }
      tester.view.reset();
}

Future<void> _testFutureDayNextDate(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // Saturday 2027-04-24: the weekly Sunday liturgy is tomorrow (#289).
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: const [],
      initialDate: DateTime(2027, 4, 24),
      now: cairo(2027, 4, 24, 8, 0),
    ),
  ));
  await tester.pumpAndSettle();

  final nextSection = find.byKey(const ValueKey('preview-next-regular-sun'));
  expect(nextSection, findsOneWidget);
  expect(
    find.descendant(of: nextSection, matching: find.byKey(const Key('preview-next-date'))),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: nextSection,
      matching: find.textContaining(formatDate(cairo(2027, 4, 25, 7), arabic: true)),
    ),
    findsOneWidget,
  );

  // Same-day «التالي» (Sunday before the liturgy) renders exactly as before.
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-same-day'),
      liturgies: const [_regular],
      seasons: const [],
      initialDate: DateTime(2027, 4, 25),
      now: cairo(2027, 4, 25, 6, 0),
    ),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('preview-next-regular-sun')), findsOneWidget);
  expect(find.byKey(const Key('preview-next-date')), findsNothing);
}

void _registerVisualSummaryGroup() {
  testWidgets('resolves kiahk and resurrection themes with 4 WCAG swatches and updated theme pill', _testSeasonThemeSwatches);
  testWidgets('resolves scheduled ThemeRange and Coptic Easter automatic occasion themes', _testScheduledAndEasterThemes);
  testWidgets('reflects effectiveHeroMotionProvider across global switch, staged preset, and Holy Week', _testHeroMotionStates);
  testWidgets('renders TopEvent seasonal programme service, DayEvent, and muted off/none notices', _testTopEventSummary);
  testWidgets('renders /media/... and https:// PDF buttons >= 48x48 and hides malformed or empty links', _testProgramPdfLinks);
  testWidgets('reflects active and expired/off live-stream banner state including staged preset live URL', _testLiveStreamSummary);
  testWidgets('preserves PR #438 unsaved-draft live preview through showSeasonWorkspacePreview', _testWorkspaceDraftPreview);
  testWidgets('showSeasonWorkspacePreview clears staged preset overrides when all options are unchecked', _testWorkspaceClearStagedPreset);
  testWidgets('showSeasonWorkspacePreview restores legacy non-staged preset baseline when all options are unchecked', _testWorkspaceClearLegacyPreset);
  testWidgets('showSeasonWorkspacePreview restores legacy previous liveUrl matching save even when stored liveUrl is empty', _testWorkspaceClearLegacyEmptyStoredLive);
  testWidgets('showSeasonWorkspacePreview preserves another season preset when all options are unchecked', _testWorkspaceUncheckedPreservesOtherSeasonPreset);
  test('FeatureSettings.withClearedSeasonPreset handles staged, legacy, and null presets', _testWithClearedSeasonPresetUnit);
  test('FeatureSettings.withClearedSeasonPreset restores legacy liveUrl/liveEndsAt when stored liveUrl is empty', _testWithClearedSeasonPresetEmptyStoredLive);
  testWidgets('showSeasonWorkspacePreview normalizes UTC draft startsAt and UTC now across EEST midnight', _testWorkspaceUtcMidnightPreview);
  testWidgets('showSeasonWorkspacePreview replaces orphaned preset when existingPresetOrphaned is true and preserves live-owner blocking', _testWorkspaceOrphanedPresetPreview);
}

void _expectSwatchesMatch(WidgetTester tester, ThemePalette expected) {
  final roles = {
    'background': expected.background,
    'surface': expected.surface,
    'primary': expected.primary,
    'accent': expected.script,
  };
  for (final e in roles.entries) {
    final box = tester.widget<Container>(find.byKey(ValueKey('preview-swatch-color-${e.key}')));
    final color = (box.decoration! as BoxDecoration).color;
    expect(color, Color(e.value), reason: 'swatch ${e.key}');
  }
}

Future<void> _testSeasonThemeSwatches(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final kiahkSeason = Season(
    id: 'kiahk-2027',
    key: 'kiahk',
    nameAr: 'شهر كيهك',
    nameEn: 'Kiahk',
    startsAt: DateTime.utc(2027, 12, 10),
    endsAt: DateTime.utc(2028, 1, 6),
  );
  const customOccasions = OccasionConfig(
    followSeason: true,
    custom: {
      ThemePresets.kiahk: {'primary': '#1E3A8A'},
    },
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: [kiahkSeason],
      features: const FeatureSettings(theme: ThemePresets.goldenHour, occasions: customOccasions),
      initialDate: DateTime(2027, 12, 15),
      now: cairo(2027, 12, 15, 8, 0),
    ),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
  expect(find.textContaining('شهر كيهك'), findsWidgets);
  expect(find.byKey(const Key('preview-summary-theme-source')), findsOneWidget);
  expect(find.text('من الموسم النشط'), findsOneWidget);
  _expectSwatchesMatch(tester, customOccasions.paletteFor(ThemePresets.kiahk));

  final paschaSeason = Season(
    id: 'pascha-2027',
    key: 'pascha',
    nameAr: 'عيد القيامة',
    nameEn: 'Resurrection',
    startsAt: DateTime.utc(2027, 5, 1),
    endsAt: DateTime.utc(2027, 6, 1),
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-resurrection'),
      liturgies: const [_regular],
      seasons: [paschaSeason],
      features: const FeatureSettings(theme: ThemePresets.goldenHour),
      initialDate: DateTime(2027, 5, 2),
      now: cairo(2027, 5, 2, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('preview-feature-theme')), findsOneWidget);
  expect(find.textContaining('Resurrection'), findsWidgets);
  expect(find.text('From active season'), findsOneWidget);
  _expectSwatchesMatch(tester, OccasionConfig.defaults.paletteFor(ThemePresets.resurrection));
}

Future<void> _testScheduledAndEasterThemes(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  const scheduled = FeatureSettings(
    theme: ThemePresets.goldenHour,
    occasions: OccasionConfig(
      auto: true,
      easter: true,
      schedule: [ThemeRange(theme: ThemePresets.marian, start: '2027-08-07', end: '2027-08-22')],
    ),
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: const [],
      features: scheduled,
      initialDate: DateTime(2027, 8, 15),
      now: cairo(2027, 8, 15, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.text('From scheduled range'), findsOneWidget);
  _expectSwatchesMatch(tester, scheduled.occasions.paletteFor(ThemePresets.marian));

  // Coptic Easter 2027 is 2027-05-02.
  final easter = orthodoxEaster(2027);
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-easter'),
      liturgies: const [_regular],
      seasons: const [],
      features: scheduled,
      initialDate: DateTime(easter.year, easter.month, easter.day),
      now: cairo(easter.year, easter.month, easter.day, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.text('From Coptic Easter'), findsOneWidget);
  _expectSwatchesMatch(tester, scheduled.occasions.paletteFor(ThemePresets.resurrection));
}

Future<void> _testHeroMotionStates(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final staged = SeasonPreset(
    seasonId: 'revival-preset',
    seasonKey: 'revival_maximus',
    startsAt: cairo(2027, 4, 20, 18, 0),
    endsAt: cairo(2027, 4, 21, 23, 0),
    options: const [PresetOption.heroMotionOff],
    isStaged: true,
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: const [],
      features: FeatureSettings(seasonPreset: staged),
      initialDate: DateTime(2027, 4, 20),
      now: cairo(2027, 4, 20, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.text('Animated (default)'), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsNothing);

  await tester.tap(find.byKey(const Key('preview-quick-1800')));
  await tester.pumpAndSettle();

  expect(find.text('Calm / static'), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);

  // Holy Week theme forces calm/static hero even when global heroMotion is true.
  final holyWeek = Season(
    id: 'hw',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: DateTime.utc(2027, 4, 24),
    endsAt: DateTime.utc(2027, 5, 2),
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-hw-hero'),
      liturgies: const [_regular],
      seasons: [holyWeek],
      features: const FeatureSettings(heroMotion: true),
      initialDate: DateTime(2027, 4, 26),
      now: cairo(2027, 4, 26, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.text('Calm / static'), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
}

Future<void> _testTopEventSummary(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  const eveningTalk = Liturgy(
    id: 'revival-talk',
    type: 'vespers',
    nameAr: 'الليلة الرابعة من النهضة',
    nameEn: 'Revival Night 4',
    weekday: 7,
    start: '19:00',
    end: '21:00',
    seasonKey: 'revival_maximus',
    program: ProgramInfo(
      speakerAr: 'القمص بولا',
      speakerEn: 'Fr. Paula',
      topicAr: 'الرجاء في التجربة',
      topicEn: 'Hope in trial',
    ),
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular, eveningTalk],
      seasons: [_revivalSeason],
      initialDate: DateTime(2027, 4, 25),
      now: cairo(2027, 4, 25, 18, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  final topBox = find.byKey(const Key('preview-summary-top-event'));
  expect(find.descendant(of: topBox, matching: find.text('Tonight at church')), findsOneWidget);
  expect(find.descendant(of: topBox, matching: find.text('Revival Night 4')), findsOneWidget);
  expect(find.descendant(of: topBox, matching: find.textContaining('Fr. Paula')), findsOneWidget);
  expect(find.descendant(of: topBox, matching: find.textContaining('Hope in trial')), findsOneWidget);
  expect(find.byKey(const Key('preview-summary-top-event-time')), findsOneWidget);

  // When topEvent is disabled, shows clear muted notice.
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-top-off'),
      liturgies: const [_regular, eveningTalk],
      seasons: [_revivalSeason],
      features: const FeatureSettings(today: TodaySettings(topEvent: false)),
      initialDate: DateTime(2027, 4, 25),
      now: cairo(2027, 4, 25, 18, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('preview-summary-top-event-off')), findsOneWidget);
}

Future<void> _testProgramPdfLinks(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final opened = <String>[];
  debugLaunchPreviewUrl = (url) async => opened.add(url);
  addTearDown(() => debugLaunchPreviewUrl = null);

  final mediaSeason = Season(
    id: 'hw-media',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: DateTime.utc(2027, 4, 24),
    endsAt: DateTime.utc(2027, 5, 2),
    program: const ProgramInfo(
      attachmentUrl: '/media/seasons/holy-week-2027.pdf',
      attachmentLabelAr: 'كتيب البصخة',
      attachmentLabelEn: 'Pascha Booklet',
    ),
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: [mediaSeason],
      initialDate: DateTime(2027, 4, 26),
      now: cairo(2027, 4, 26, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  final pdfBtn = find.byKey(const ValueKey('preview-pdf-hw-media'));
  expect(pdfBtn, findsOneWidget);
  expect(find.descendant(of: pdfBtn, matching: find.text('Pascha Booklet')), findsOneWidget);
  final size = tester.getSize(pdfBtn);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));

  await tester.tap(pdfBtn);
  await tester.pumpAndSettle();
  expect(opened, hasLength(1));
  expect(opened.single, endsWith('/media/seasons/holy-week-2027.pdf'));

  // Empty or malformed attachmentUrl cleanly hides the PDF section.
  final badSeason = Season(
    id: 'bad-pdf',
    key: 'revival_maximus',
    nameAr: 'نهضة',
    nameEn: 'Revival',
    startsAt: DateTime.utc(2027, 4, 1),
    endsAt: DateTime.utc(2027, 5, 31),
    program: const ProgramInfo(attachmentUrl: 'javascript:alert(1)'),
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: const ValueKey('preview-bad-pdf'),
      liturgies: const [_regular],
      seasons: [badSeason],
      initialDate: DateTime(2027, 4, 25),
      now: cairo(2027, 4, 25, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('preview-summary-pdfs')), findsNothing);
}

Future<void> _testLiveStreamSummary(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final staged = SeasonPreset(
    seasonId: 'hw-live',
    seasonKey: 'holy_week',
    startsAt: cairo(2027, 4, 20, 18, 0),
    endsAt: cairo(2027, 4, 20, 22, 0),
    options: const [PresetOption.live],
    stagedLiveUrl: 'https://youtu.be/pascha-live-2027',
    stagedLiveEndsAt: cairo(2027, 4, 20, 21, 0),
    isStaged: true,
  );
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      liturgies: const [_regular],
      seasons: const [],
      features: FeatureSettings(
        seasonPreset: staged,
        today: const TodaySettings(
          liveEnabled: true,
          liveLabelAr: 'بث البصخة المباشر',
          liveLabelEn: 'Pascha live stream',
        ),
      ),
      initialDate: DateTime(2027, 4, 20),
      now: cairo(2027, 4, 20, 8, 0),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  // Outside staged window -> off.
  expect(find.byKey(const Key('preview-summary-live-off')), findsOneWidget);

  // Inside staged window (18:00) -> active with label, URL, and auto-off time.
  await tester.tap(find.byKey(const Key('preview-quick-1800')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
  expect(find.text('Pascha live stream'), findsOneWidget);
  expect(find.textContaining('https://youtu.be/pascha-live-2027'), findsOneWidget);
  expect(find.byKey(const Key('preview-summary-live-until')), findsOneWidget);

  // After liveEndsAt (23:30) -> off again.
  await tester.tap(find.byKey(const Key('preview-quick-2330')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('preview-summary-live-off')), findsOneWidget);
}

Future<void> _testWorkspaceDraftPreview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final draft = Season(
    id: 'draft-kiahk',
    key: 'kiahk',
    nameAr: 'مسودة كيهك ٢٠٢٧',
    nameEn: 'Kiahk 2027 Draft',
    startsAt: cairo(2027, 12, 10, 0, 0),
    endsAt: cairo(2028, 1, 6, 23, 59),
    active: false,
    program: const ProgramInfo(attachmentUrl: '/media/kiahk-2027.pdf', attachmentLabelAr: 'برنامج كيهك'),
  );
  await tester.pumpWidget(_wrap(
    Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          key: const Key('open-draft-preview'),
          onPressed: () => showSeasonWorkspacePreview(
            ctx,
            draftSeason: draft,
            existingSeasons: const [],
            linkedServices: const [
              AdminDoc('kiahk-vigil', {
                'nameAr': 'تسبحة كيهك',
                'nameEn': 'Kiahk Vigil',
                'seasonKey': 'kiahk',
                'weekday': 5,
                'start': '21:00',
                'end': '03:00',
                'speakerAr': 'أبونا يوحنا',
              }),
            ],
            features: const FeatureSettings(today: TodaySettings(liveEnabled: true)),
            request: const PresetRequest(
              options: {PresetOption.heroMotionOff, PresetOption.theme, PresetOption.live},
              liveUrl: 'https://youtu.be/kiahk-vigil',
            ),
            now: cairo(2027, 12, 10, 18, 0),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('open-draft-preview')));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('preview-visual-summary')), findsOneWidget);
  expect(find.textContaining('شهر كيهك'), findsWidgets);
  expect(find.text('هادئ / ثابت'), findsOneWidget);
  expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
  expect(find.byKey(const ValueKey('preview-pdf-draft-kiahk')), findsOneWidget);
  expect(find.textContaining('تسبحة كيهك'), findsWidgets);
}

Future<void> _openWorkspacePreview(
  WidgetTester tester, {
  required Season draft,
  required FeatureSettings features,
  required PresetRequest request,
  required DateTime now,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(_wrap(
    Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          key: const Key('open-draft-preview'),
          onPressed: () => showSeasonWorkspacePreview(
            ctx,
            draftSeason: draft,
            existingSeasons: const [],
            linkedServices: const [],
            features: features,
            request: request,
            now: now,
          ),
          child: const Text('Open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('open-draft-preview')));
  await tester.pumpAndSettle();
}

void _expectNormalVisitorPreview() {
  expect(find.byKey(const Key('preview-feature-theme')), findsNothing);
  expect(find.byKey(const Key('preview-feature-meetings-off')), findsNothing);
  expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsNothing);
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsNothing);
  expect(find.byKey(const Key('preview-summary-live-off')), findsOneWidget);
  expect(find.text('هادئ / ثابت'), findsNothing);
}

Future<void> _testWorkspaceClearStagedPreset(WidgetTester tester) async {
  // Non-fasting window (Oct 2027) so wedding-off pill reflects only preset state.
  final startsAt = cairo(2027, 10, 14, 0, 0);
  final endsAt = cairo(2027, 10, 20, 23, 59);
  final draft = Season(
    id: 'revival-2027',
    key: 'revival_maximus',
    nameAr: 'نهضة ٢٠٢٧',
    nameEn: 'Revival 2027',
    startsAt: startsAt,
    endsAt: endsAt,
    active: true,
  );
  final existing = SeasonPreset(
    seasonId: 'revival-2027',
    seasonKey: 'revival_maximus',
    startsAt: startsAt,
    endsAt: endsAt,
    options: const [
      PresetOption.heroMotionOff,
      PresetOption.theme,
      PresetOption.hideMeetings,
      PresetOption.weddingOff,
      PresetOption.live,
    ],
    stagedLiveUrl: 'https://youtu.be/kiahk-vigil',
    isStaged: true,
  );
  await _openWorkspacePreview(
    tester,
    draft: draft,
    features: FeatureSettings(
      occasions: const OccasionConfig(auto: false, followSeason: false),
      seasonPreset: existing,
      today: const TodaySettings(liveEnabled: true),
    ),
    request: const PresetRequest(options: {}),
    now: cairo(2027, 10, 15, 18, 0),
  );
  _expectNormalVisitorPreview();
}

Future<void> _testWorkspaceClearLegacyPreset(WidgetTester tester) async {
  final draft = Season(
    id: 'revival-legacy',
    key: 'revival_maximus',
    nameAr: 'نهضة قديمة',
    nameEn: 'Legacy Revival',
    startsAt: cairo(2027, 10, 14, 0, 0),
    endsAt: cairo(2027, 10, 20, 23, 59),
    active: true,
  );
  const legacy = SeasonPreset(
    seasonId: 'revival-legacy',
    seasonKey: 'revival_maximus',
    options: [
      PresetOption.heroMotionOff,
      PresetOption.theme,
      PresetOption.hideMeetings,
      PresetOption.weddingOff,
      PresetOption.live,
    ],
    previous: {
      PresetPrev.theme: ThemePresets.goldenHour,
      PresetPrev.heroMotion: true,
      PresetPrev.meetings: true,
      PresetPrev.weddingBookingOff: false,
      PresetPrev.liveUrl: '',
      PresetPrev.liveEndsAt: null,
    },
    isStaged: false,
  );
  await _openWorkspacePreview(
    tester,
    draft: draft,
    features: const FeatureSettings(
      theme: ThemePresets.kiahk,
      heroMotion: false,
      sections: {Sections.meetings: false},
      weddingBookingOff: true,
      occasions: OccasionConfig(auto: false, followSeason: false),
      today: TodaySettings(liveEnabled: true, liveUrl: 'https://youtu.be/legacy-kiahk'),
      seasonPreset: legacy,
    ),
    request: const PresetRequest(options: {}),
    now: cairo(2027, 10, 15, 18, 0),
  );
  _expectNormalVisitorPreview();
}

Future<void> _testWorkspaceUncheckedPreservesOtherSeasonPreset(WidgetTester tester) async {
  final startsAt = cairo(2027, 12, 10, 0, 0);
  final endsAt = cairo(2028, 1, 6, 23, 59);
  final draft = Season(
    id: 'other-season',
    key: 'great_lent',
    nameAr: 'موسم آخر',
    nameEn: 'Other season',
    startsAt: startsAt,
    endsAt: endsAt,
    active: true,
  );
  final otherPreset = SeasonPreset(
    seasonId: 'kiahk-2027',
    seasonKey: 'kiahk',
    startsAt: startsAt,
    endsAt: endsAt,
    options: const [
      PresetOption.heroMotionOff,
      PresetOption.hideMeetings,
      PresetOption.weddingOff,
      PresetOption.live,
    ],
    stagedLiveUrl: 'https://youtu.be/other-live',
    isStaged: true,
  );
  await _openWorkspacePreview(
    tester,
    draft: draft,
    features: FeatureSettings(
      occasions: const OccasionConfig(auto: false),
      seasonPreset: otherPreset,
      today: const TodaySettings(liveEnabled: true),
    ),
    request: const PresetRequest(options: {}),
    now: cairo(2027, 12, 10, 18, 0),
  );
  expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-hero-motion-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
}

void _testWithClearedSeasonPresetUnit() {
  final dayEvent = DayEvent(id: 'e1', titleAr: 'اجتماع', titleEn: 'Event', date: DateTime(2027, 12, 10));
  const opts = ProgramOptions(venues: [ProgramOption('main', 'الكنيسة', 'Main')]);
  final base = FeatureSettings(
    today: const TodaySettings(liveEnabled: true, liveLabelEn: 'Live'),
    dayEvents: [dayEvent],
    programOptions: opts,
  );
  expect(identical(base.withClearedSeasonPreset(), base), isTrue);

  const staged = SeasonPreset(seasonId: 's1', seasonKey: 'kiahk', options: [PresetOption.heroMotionOff], isStaged: true);
  final clearedStaged = base.withSeasonPreset(staged).withClearedSeasonPreset();
  expect(clearedStaged.seasonPreset, isNull);
  expect(clearedStaged.dayEvents, [dayEvent]);
  expect(clearedStaged.programOptions, opts);

  const legacy = SeasonPreset(
    seasonId: 's2',
    seasonKey: 'kiahk',
    options: [PresetOption.heroMotionOff, PresetOption.theme, PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.live],
    previous: {
      PresetPrev.theme: ThemePresets.goldenHour,
      PresetPrev.heroMotion: true,
      PresetPrev.meetings: true,
      PresetPrev.weddingBookingOff: false,
      PresetPrev.liveUrl: 'https://youtu.be/prev',
    },
    isStaged: false,
  );
  final withLegacy = FeatureSettings(
    theme: ThemePresets.kiahk,
    heroMotion: false,
    sections: const {Sections.meetings: false},
    weddingBookingOff: true,
    today: const TodaySettings(liveEnabled: true, liveLabelEn: 'Live', liveUrl: 'https://youtu.be/season'),
    dayEvents: [dayEvent],
    programOptions: opts,
    seasonPreset: legacy,
  );
  final clearedLegacy = withLegacy.withClearedSeasonPreset();
  expect(clearedLegacy.seasonPreset, isNull);
  expect(clearedLegacy.theme, ThemePresets.goldenHour);
  expect(clearedLegacy.heroMotion, isTrue);
  expect(clearedLegacy.enabled(Sections.meetings), isTrue);
  expect(clearedLegacy.weddingBookingOff, isFalse);
  expect(clearedLegacy.today.liveUrl, 'https://youtu.be/prev');
  expect(clearedLegacy.today.liveLabelEn, 'Live');
  expect(clearedLegacy.dayEvents, [dayEvent]);
  expect(clearedLegacy.programOptions, opts);
}

Future<void> _testWorkspaceClearLegacyEmptyStoredLive(WidgetTester tester) async {
  final prevEnd = cairo(2027, 12, 10, 22, 0);
  final draft = Season(
    id: 'kiahk-legacy-live',
    key: 'kiahk',
    nameAr: 'كيهك قديم',
    nameEn: 'Legacy Kiahk',
    startsAt: cairo(2027, 12, 10, 0, 0),
    endsAt: cairo(2028, 1, 6, 23, 59),
    active: true,
  );
  final legacy = SeasonPreset(
    seasonId: 'kiahk-legacy-live',
    seasonKey: 'kiahk',
    options: const [PresetOption.live],
    previous: {PresetPrev.liveUrl: 'https://youtu.be/prev-live', PresetPrev.liveEndsAt: prevEnd},
    isStaged: false,
  );
  final plan = planWorkspaceSave(
    draft,
    const PresetRequest(options: {}),
    WorkspaceSaveContext(
      seasonPayload: const {},
      now: cairo(2027, 12, 10, 18, 0),
      existingPreset: legacy,
      sections: {for (final k in Sections.all) k: true},
    ),
  );
  expect(plan.docs['settings/features']?['liveUrl'], 'https://youtu.be/prev-live');
  expect(plan.docs['settings/features']?['liveEndsAt'], prevEnd);

  await _openWorkspacePreview(
    tester,
    draft: draft,
    features: FeatureSettings(
      occasions: const OccasionConfig(auto: false, followSeason: false),
      today: const TodaySettings(liveEnabled: true, liveUrl: '', liveLabelEn: 'Parish Live'),
      seasonPreset: legacy,
    ),
    request: const PresetRequest(options: {}),
    now: cairo(2027, 12, 10, 18, 0),
  );
  expect(find.byKey(const Key('preview-summary-live-active')), findsOneWidget);
  expect(find.textContaining('https://youtu.be/prev-live'), findsOneWidget);
  expect(find.byKey(const Key('preview-summary-live-until')), findsOneWidget);
}

void _testWithClearedSeasonPresetEmptyStoredLive() {
  final end = cairo(2027, 12, 10, 20, 0);
  final prevEnd = cairo(2027, 12, 10, 22, 0);
  final legacyWithPrev = SeasonPreset(
    seasonId: 's-live',
    seasonKey: 'kiahk',
    endsAt: end,
    options: const [PresetOption.live],
    previous: {PresetPrev.liveUrl: 'https://youtu.be/prev-live', PresetPrev.liveEndsAt: prevEnd},
    isStaged: false,
  );
  final storedEmpty = FeatureSettings(
    today: TodaySettings(liveEnabled: true, liveUrl: '', liveEndsAt: end),
    seasonPreset: legacyWithPrev,
  );
  final cleared = storedEmpty.withClearedSeasonPreset();
  expect(cleared.seasonPreset, isNull);
  expect(cleared.today.liveUrl, 'https://youtu.be/prev-live');
  expect(cleared.today.liveEndsAt, prevEnd);

  final passiveExpired = storedEmpty.effectiveAt(end);
  expect(passiveExpired.today.liveUrl, '');
  expect(passiveExpired.today.liveEndsAt, end);

  final legacyEmptyPrev = SeasonPreset(
    seasonId: 's-live-empty',
    seasonKey: 'kiahk',
    endsAt: end,
    options: const [PresetOption.live],
    previous: const {PresetPrev.liveUrl: '', PresetPrev.liveEndsAt: null},
    isStaged: false,
  );
  final clearedEmptyPrev = FeatureSettings(
    today: TodaySettings(liveEnabled: true, liveUrl: '', liveEndsAt: end),
    seasonPreset: legacyEmptyPrev,
  ).withClearedSeasonPreset();
  expect(clearedEmptyPrev.today.liveUrl, '');
  expect(clearedEmptyPrev.today.liveEndsAt, isNull);
}

class _MidnightStartCase {
  final Season season;
  final DateTime initialDate;
  final DateTime nowUtc;
  final DateTime expectedCairoDay;
  final String expectedCairoHm;
  final String rejectedUtcHm;

  const _MidnightStartCase({
    required this.season,
    required this.initialDate,
    required this.nowUtc,
    required this.expectedCairoDay,
    required this.expectedCairoHm,
    required this.rejectedUtcHm,
  });
}

Future<void> _expectMidnightStartPreview(WidgetTester tester, _MidnightStartCase c) async {
  await tester.pumpWidget(_wrap(
    ScheduleDatePreviewSheet(
      key: ValueKey('preview-midnight-${c.season.id}'),
      liturgies: const [_regular],
      seasons: [c.season],
      initialDate: c.initialDate,
      now: c.nowUtc,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  final expectedDate = formatDate(
    cairo(c.expectedCairoDay.year, c.expectedCairoDay.month, c.expectedCairoDay.day),
    arabic: false,
  );
  final dateBtn = find.byKey(const Key('preview-pick-date'));
  final timeBtn = find.byKey(const Key('preview-pick-time'));

  expect(find.descendant(of: dateBtn, matching: find.textContaining(expectedDate)), findsOneWidget);
  expect(find.byKey(ValueKey('preview-season-${c.season.id}')), findsOneWidget);
  expect(find.descendant(of: timeBtn, matching: find.textContaining(formatTimeLatin(c.expectedCairoHm))), findsOneWidget);
  expect(find.descendant(of: timeBtn, matching: find.textContaining(formatTimeLatin(c.rejectedUtcHm))), findsNothing);
}

Future<void> _testUtcMidnightStartCairoTime(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // Winter EET (UTC+2): 2026-04-05 00:00 Cairo is stored as 2026-04-04T22:00:00Z.
  final eetCase = _MidnightStartCase(
    season: Season(
      id: 'eet-midnight',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: DateTime.utc(2026, 4, 4, 22, 0),
      endsAt: DateTime.utc(2026, 4, 12, 21, 59),
    ),
    initialDate: DateTime.utc(2026, 4, 4, 22, 0),
    nowUtc: DateTime.utc(2026, 4, 4, 22, 15),
    expectedCairoDay: DateTime(2026, 4, 5),
    expectedCairoHm: '00:15',
    rejectedUtcHm: '22:15',
  );
  await _expectMidnightStartPreview(tester, eetCase);

  // Summer EEST (UTC+3): 2026-06-25 00:00 Cairo is stored as 2026-06-24T21:00:00Z.
  final eestCase = _MidnightStartCase(
    season: Season(
      id: 'eest-midnight',
      key: 'revival_maximus',
      nameAr: 'نهضة الصيف',
      nameEn: 'Summer Revival',
      startsAt: DateTime.utc(2026, 6, 24, 21, 0),
      endsAt: DateTime.utc(2026, 7, 5, 20, 59),
    ),
    initialDate: DateTime.utc(2026, 6, 24, 21, 0),
    nowUtc: DateTime.utc(2026, 6, 24, 21, 30),
    expectedCairoDay: DateTime(2026, 6, 25),
    expectedCairoHm: '00:30',
    rejectedUtcHm: '21:30',
  );
  await _expectMidnightStartPreview(tester, eestCase);
}

Future<void> _testLocalDateOnlyPreserved(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final localCase = _MidnightStartCase(
    season: Season(
      id: 'local-date-only',
      key: 'kiahk',
      nameAr: 'موسم الخريف',
      nameEn: 'Autumn Season',
      startsAt: DateTime.utc(2026, 11, 5, 22, 0),
      endsAt: DateTime.utc(2026, 11, 10, 21, 59),
    ),
    initialDate: DateTime(2026, 11, 6),
    nowUtc: DateTime.utc(2026, 11, 5, 22, 45),
    expectedCairoDay: DateTime(2026, 11, 6),
    expectedCairoHm: '00:45',
    rejectedUtcHm: '22:45',
  );
  await _expectMidnightStartPreview(tester, localCase);
}

Future<void> _testWorkspaceUtcMidnightPreview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final draft = Season(
    id: 'draft-eest',
    key: 'revival_maximus',
    nameAr: 'نهضة مسودة',
    nameEn: 'Draft Summer Revival',
    startsAt: DateTime.utc(2026, 6, 24, 21, 0),
    endsAt: DateTime.utc(2026, 7, 5, 20, 59),
    active: false,
  );
  await tester.pumpWidget(_wrap(
    Builder(
      builder: (ctx) => Center(
        child: ElevatedButton(
          key: const Key('open-eest-draft-preview'),
          onPressed: () => showSeasonWorkspacePreview(
            ctx,
            draftSeason: draft,
            existingSeasons: const [],
            linkedServices: const [],
            features: const FeatureSettings(),
            request: const PresetRequest(options: {}),
            now: DateTime.utc(2026, 6, 24, 21, 30),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
    locale: const Locale('en'),
  ));
  await tester.tap(find.byKey(const Key('open-eest-draft-preview')));
  await tester.pumpAndSettle();

  final dateBtn = find.byKey(const Key('preview-pick-date'));
  final timeBtn = find.byKey(const Key('preview-pick-time'));
  expect(find.descendant(of: dateBtn, matching: find.textContaining(formatDate(cairo(2026, 6, 25), arabic: false))), findsOneWidget);
  expect(find.byKey(const ValueKey('preview-season-draft-eest')), findsOneWidget);
  expect(find.descendant(of: timeBtn, matching: find.textContaining(formatTimeLatin('00:30'))), findsOneWidget);
  expect(find.descendant(of: timeBtn, matching: find.textContaining(formatTimeLatin('21:30'))), findsNothing);
}

Future<void> _testWorkspaceOrphanedPresetPreview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // Non-fasting date (Oct 15, 2026) and non-fasting season key so wedding-off
  // pill reflects only preset/switch state.
  final now = cairo(2026, 10, 15, 10, 0);
  final draft = Season(
    id: 'draft-revival',
    key: 'revival_maximus',
    nameAr: 'نهضة',
    nameEn: 'Parish Revival',
    startsAt: cairo(2026, 10, 14),
    endsAt: cairo(2026, 10, 20),
    active: true,
  );
  final orphanPreset = SeasonPreset(
    seasonId: 'deleted-owner',
    seasonKey: 'holy_week',
    options: const [PresetOption.weddingOff],
    appliedAt: cairo(2026, 10, 10),
    startsAt: cairo(2026, 10, 10),
    endsAt: cairo(2026, 10, 25),
    previous: const {},
    isStaged: true,
  );
  final featuresWithOrphan = FeatureSettings(seasonPreset: orphanPreset);

  Future<void> openPreview({
    required FeatureSettings features,
    required PresetRequest request,
    required bool existingPresetOrphaned,
    required String btnKey,
  }) async {
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (ctx) => Center(
          child: ElevatedButton(
            key: Key(btnKey),
            onPressed: () => showSeasonWorkspacePreview(
              ctx,
              draftSeason: draft,
              existingSeasons: const [],
              linkedServices: const [],
              features: features,
              request: request,
              now: now,
              existingPresetOrphaned: existingPresetOrphaned,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
      locale: const Locale('en'),
    ));
    await tester.tap(find.byKey(Key(btnKey)));
    await tester.pumpAndSettle();
  }

  // 1. Confirmed orphan: draft's hideMeetings replaces orphan's weddingOff.
  await openPreview(
    features: featuresWithOrphan,
    request: const PresetRequest(options: {PresetOption.hideMeetings}),
    existingPresetOrphaned: true,
    btnKey: 'open-orphan-confirmed',
  );
  expect(find.byKey(const Key('preview-feature-meetings-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsNothing);
  expect(find.byKey(const Key('preview-feature-english-off')), findsNothing);
  Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
  await tester.pumpAndSettle();

  // 2. Live owner (existingPresetOrphaned: false): blocking preserved.
  await openPreview(
    features: featuresWithOrphan,
    request: const PresetRequest(options: {PresetOption.hideMeetings}),
    existingPresetOrphaned: false,
    btnKey: 'open-live-owner',
  );
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsOneWidget);
  expect(find.byKey(const Key('preview-feature-meetings-off')), findsNothing);
  Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
  await tester.pumpAndSettle();

  // 3. After clearing the orphaned preset, previewing with all switches off
  // shows neither wedding-off nor english-off chips.
  await openPreview(
    features: featuresWithOrphan.withClearedSeasonPreset(),
    request: const PresetRequest(options: {}),
    existingPresetOrphaned: false,
    btnKey: 'open-after-clear',
  );
  expect(find.byKey(const Key('preview-feature-wedding-off')), findsNothing);
  expect(find.byKey(const Key('preview-feature-english-off')), findsNothing);
  expect(find.byKey(const Key('preview-feature-meetings-off')), findsNothing);
}

class _PreviewGuardBackend extends TestAdminBackend {
  final Stream<AdminDoc?>? Function(String path)? onWatchDoc;
  final Future<List<AdminDoc>> Function(String collection, int callNumber)? onGetActiveOnce;
  int liturgiesLoads = 0;

  _PreviewGuardBackend({
    super.initialCollections,
    super.initialDocs,
    this.onWatchDoc,
    this.onGetActiveOnce,
  });

  @override
  Stream<AdminDoc?> watchDoc(String path) => onWatchDoc?.call(path) ?? super.watchDoc(path);

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) {
    final callNumber = collection == 'liturgies' ? ++liturgiesLoads : 0;
    if (onGetActiveOnce != null) {
      return onGetActiveOnce!(collection, callNumber);
    }
    return super.getActiveOnce(collection);
  }
}

void _registerTimeoutAndGuardGroup() {
  testWidgets(
    'falls back to const FeatureSettings() and opens ScheduleDatePreviewSheet when settings/features stalls',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final stalledFeatures = StreamController<AdminDoc?>.broadcast();
      addTearDown(stalledFeatures.close);

      final repo = _PreviewGuardBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('regular-sun', {
              'type': 'mass',
              'nameAr': 'القداس الأسبوعي',
              'nameEn': 'Weekly liturgy',
              'weekday': 7,
              'start': '07:00',
              'end': '09:00',
              'visible': true,
            }),
          ],
          'seasons': const [],
        },
        onWatchDoc: (path) => path == 'settings/features' ? stalledFeatures.stream : null,
      );

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              key: const Key('open-stalled-preview'),
              onPressed: () => showScheduleDatePreview(
                ctx,
                repo: repo,
                featuresTimeout: const Duration(milliseconds: 50),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const Key('open-stalled-preview')));
      await tester.pump();
      expect(find.byType(ScheduleDatePreviewSheet), findsNothing);

      // Advance past featuresTimeout so _loadFeatures falls back to const FeatureSettings().
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();

      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
      final sheet = tester.widget<ScheduleDatePreviewSheet>(find.byType(ScheduleDatePreviewSheet));
      expect(identical(sheet.features, const FeatureSettings()), isTrue);
    },
  );

  testWidgets(
    'rapid repeated taps on SeasonsHubScreen preview button do not overlap loads or stack sheets',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pendingLiturgies = Completer<List<AdminDoc>>();
      final repo = _PreviewGuardBackend(
        initialCollections: {
          'liturgies': const [],
          'seasons': const [],
        },
        initialDocs: {
          'settings/features': const <String, dynamic>{},
        },
        onGetActiveOnce: (collection, callNumber) {
          if (collection == 'liturgies' && callNumber == 1) {
            return pendingLiturgies.future;
          }
          return Future.value(const <AdminDoc>[]);
        },
      );

      await tester.pumpWidget(_wrap(
        SeasonsHubScreen(
          repo: repo,
          now: () => cairo(2027, 4, 25, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      final btnFinder = find.byKey(const Key('admin-previewScheduleDate'));
      await tester.tap(btnFinder);
      await tester.pump();
      expect(tester.widget<ButtonStyleButton>(btnFinder).onPressed, isNull);

      // Subsequent taps while in-flight are ignored.
      await tester.tap(btnFinder, warnIfMissed: false);
      await tester.tap(btnFinder, warnIfMissed: false);
      await tester.pump();
      expect(repo.liturgiesLoads, 1);

      pendingLiturgies.complete(const <AdminDoc>[]);
      await tester.pumpAndSettle();

      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);

      // Dismissing releases the guard so the button is usable again.
      Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
      await tester.pumpAndSettle();
      expect(tester.widget<ButtonStyleButton>(btnFinder).onPressed, isNotNull);
    },
  );

  testWidgets(
    'rapid repeated taps on CollectionListScreen preview button do not overlap loads or stack sheets',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pendingLiturgies = Completer<List<AdminDoc>>();
      final repo = _PreviewGuardBackend(
        initialCollections: {
          'liturgies': const [],
          'seasons': const [],
        },
        initialDocs: {
          'settings/features': const <String, dynamic>{},
        },
        onGetActiveOnce: (collection, callNumber) {
          if (collection == 'liturgies' && callNumber == 1) {
            return pendingLiturgies.future;
          }
          return Future.value(const <AdminDoc>[]);
        },
      );

      await tester.pumpWidget(_wrap(
        CollectionListScreen(
          repo: repo,
          def: collectionById('liturgies')!,
          now: () => cairo(2027, 4, 25, 8, 0),
        ),
      ));
      await tester.pumpAndSettle();

      final btnFinder = find.byKey(const Key('admin-previewScheduleDate'));
      await tester.tap(btnFinder);
      await tester.pump();
      expect(tester.widget<IconButton>(btnFinder).onPressed, isNull);

      await tester.tap(btnFinder, warnIfMissed: false);
      await tester.tap(btnFinder, warnIfMissed: false);
      await tester.pump();
      expect(repo.liturgiesLoads, 1);

      pendingLiturgies.complete(const <AdminDoc>[]);
      await tester.pumpAndSettle();

      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);

      Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(btnFinder).onPressed, isNotNull);
    },
  );

  testWidgets(
    'in-flight guard clears on load error so SnackBarAction retry works and blocks overlapping retries',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final retryCompleter = Completer<List<AdminDoc>>();
      final repo = _PreviewGuardBackend(
        initialCollections: {
          'liturgies': const [],
          'seasons': const [],
        },
        initialDocs: {
          'settings/features': const <String, dynamic>{},
        },
        onGetActiveOnce: (collection, callNumber) {
          if (collection == 'liturgies') {
            if (callNumber == 1) return Future<List<AdminDoc>>.error(StateError('offline'));
            if (callNumber == 2) return retryCompleter.future;
          }
          return Future.value(const <AdminDoc>[]);
        },
      );

      late BuildContext hostContext;
      await tester.pumpWidget(_wrap(
        Builder(
          builder: (ctx) {
            hostContext = ctx;
            return Center(
              child: ElevatedButton(
                key: const Key('open-retry-preview'),
                onPressed: () => showScheduleDatePreview(ctx, repo: repo),
                child: const Text('Open'),
              ),
            );
          },
        ),
      ));

      await tester.tap(find.byKey(const Key('open-retry-preview')));
      await tester.pumpAndSettle();

      expect(repo.liturgiesLoads, 1);
      expect(find.byType(SnackBarAction), findsOneWidget);

      // Tap SnackBarAction retry; while retry is in-flight, another launch is ignored.
      await tester.tap(find.byType(SnackBarAction));
      await tester.pump();
      unawaited(showScheduleDatePreview(hostContext, repo: repo));
      await tester.pump();
      expect(repo.liturgiesLoads, 2);

      retryCompleter.complete(const <AdminDoc>[]);
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
    },
  );
}
