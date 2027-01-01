import 'dart:convert';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/launch.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_calendar.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets, blendOver, contrastRatio;
import 'package:church_portal/domain/readings.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/state/readings_providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemInstallEnv implements InstallEnv {
  @override
  String userAgent = 'TestAgent';
  @override
  String platform = 'Linux';
  @override
  int maxTouchPoints = 5;
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;
  final Map<String, Map<String, dynamic>> storage = {};

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
  @override
  void clearInstalledSessionFlag() => installedEventReceived = false;
  @override
  Future<bool> promptInstall() async => true;
  @override
  Map<String, dynamic>? readJson(String key) => storage[key];
  @override
  void writeJson(String key, Map<String, dynamic> data) => storage[key] = Map<String, dynamic>.from(data);
  @override
  void remove(String key) => storage.remove(key);
}

Map<String, dynamic> _sampleReadings({String date = '2026-11-08', int repeat = 4}) {
  final body = List.filled(repeat, 'أَنَا هُوَ الرَّاعِي الصَّالِحُ وَالرَّاعِي الصَّالِحُ يَبْذِلُ نَفْسَهُ عَنِ الْخِرَافِ.').join(' ');
  Map<String, dynamic> r(String kind, String ar, String en) => {
        'kind': kind,
        'titleAr': ar,
        'titleEn': en,
        'refAr': 'يوحنا 10:11-12',
        'refEn': 'John 10:11-12',
        'introAr': 'فصل من بشارة معلمنا يوحنا البشير بركته على جميعنا آمين.',
        'textAr': body,
        'textEn': '',
        'verses': [
          {'number': '11', 'text': body},
          {'number': '12', 'text': 'وَأَمَّا الَّذِي هُوَ أَجِيرٌ فَيَهْرُبُ.'},
        ],
      };
  return {
    'date': date,
    'coptic': '29/2/1743',
    'titleAr': 'تذكار الأعياد الثلاثة السيدية',
    'titleEn': 'Feast of the Three Major Feasts',
    'sections': [
      {'key': 'vespers', 'titleAr': 'العشية', 'titleEn': 'Vespers', 'readings': [r('psalm', 'المزمور', 'Psalm'), r('gospel', 'الإنجيل', 'Gospel')]},
      {'key': 'matins', 'titleAr': 'باكر', 'titleEn': 'Matins', 'readings': [r('psalm', 'المزمور', 'Psalm'), r('gospel', 'الإنجيل', 'Gospel')]},
      {
        'key': 'liturgy',
        'titleAr': 'القداس',
        'titleEn': 'Liturgy',
        'readings': [
          r('pauline', 'البولس', 'Pauline Epistle'),
          r('catholic', 'الكاثوليكون', 'Catholic Epistle'),
          r('acts', 'الإبركسيس', 'Acts of the Apostles'),
          r('gospel', 'الإنجيل', 'Gospel'),
        ],
      },
    ],
  };
}

Widget _wrapReadings({
  Locale locale = const Locale('ar'),
  String dateIso = '2026-11-08',
  ThemeData? theme,
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: appLocalizationsDelegates,
    theme: theme ?? buildTheme(locale),
    home: Scaffold(body: ReadingsPage(dateIso: dateIso)),
  );
  if (container != null) return UncontrolledProviderScope(container: container, child: app);
  return ProviderScope(
    overrides: [
      installEnvProvider.overrideWithValue(_MemInstallEnv()),
      nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 9, 12 * 60).toUtc())),
      dailyVersesProvider.overrideWithValue(const AsyncData([
        Verse(textAr: 'كُنْ أَمِينًا إِلَى الْمَوْتِ', refAr: 'رؤ ٢: ١٠', textEn: 'Be faithful until death', refEn: 'Rev 2:10'),
      ])),
    ],
    child: app,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await preloadReadingsDatePickerForTest();
  });

  group('Insight 1 — Local dark reading mode wraps subtree & date picker in dark Theme', () {
    testWidgets('dark reading mode supplies Brightness.dark, >= 3:1 focusColor, and dark context.pal', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings())});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
      await tester.pumpAndSettle();

      final theme = Theme.of(tester.element(find.byKey(const Key('readingsDateHeaderText'))));
      final pal = theme.extension<OccasionColors>()!;
      final focusOverBg = blendOver(theme.focusColor.toARGB32() | 0xFF000000, theme.focusColor.a, pal.background.toARGB32());
      final focusOverSurf = blendOver(theme.focusColor.toARGB32() | 0xFF000000, theme.focusColor.a, pal.surface.toARGB32());
      expect({
        'brightness': theme.brightness,
        'palDark': pal.dark,
        'focusOverBgOk': contrastRatio(focusOverBg, pal.background.toARGB32()) >= 3.0,
        'focusOverSurfOk': contrastRatio(focusOverSurf, pal.surface.toARGB32()) >= 3.0,
        'tooltipStyled': theme.tooltipTheme.decoration is BoxDecoration,
      }, {
        'brightness': Brightness.dark,
        'palDark': true,
        'focusOverBgOk': true,
        'focusOverSurfOk': true,
        'tooltipStyled': true,
      });
    });

    testWidgets('showReadingsDatePicker wraps dark palette in dark Theme with >= 3:1 day borders and RTL chevrons', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings())});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('readingsDateHeaderTap')));
      await tester.pumpAndSettle();

      final dialogTheme = Theme.of(tester.element(find.byKey(const Key('datePickerYearLabel'))));
      final prevIcon = tester.widget<Icon>(find.descendant(of: find.byKey(const Key('datePickerPrevYear')), matching: find.byType(Icon)));
      final nextIcon = tester.widget<Icon>(find.descendant(of: find.byKey(const Key('datePickerNextYear')), matching: find.byType(Icon)));
      final dayMat = tester.widget<Material>(find.ancestor(of: find.byKey(const ValueKey('copticDay_1')), matching: find.byType(Material)).first);
      final dayBorder = (dayMat.shape! as RoundedRectangleBorder).side.color.toARGB32();
      expect({
        'brightness': dialogTheme.brightness,
        'prevIcon': prevIcon.icon,
        'nextIcon': nextIcon.icon,
        'dayBorderContrastOk': contrastRatio(dayBorder, kDarkReadingColors.surface.toARGB32()) >= 3.0,
      }, {
        'brightness': Brightness.dark,
        'prevIcon': Icons.chevron_right_rounded,
        'nextIcon': Icons.chevron_left_rounded,
        'dayBorderContrastOk': true,
      });
    });
  });

  group('Insight 2 — Collapse exits focus mode, resyncs jump bar, and controls stay minimal', () {
    testWidgets('Collapse All in overflow menu exits focus mode and minimal controls stay single-row at 390px', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 6))});
      final container = ProviderContainer(overrides: [
        installEnvProvider.overrideWithValue(_MemInstallEnv()),
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 9, 12 * 60).toUtc())),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar'), container: container));
      await tester.pumpAndSettle();

      final fontTop = tester.getRect(find.byKey(const Key('fontSizeControl'))).top;
      final moreTop = tester.getRect(find.byKey(const Key('readingsMoreMenuButton'))).top;
      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pump();
      await tester.tap(find.byKey(const Key('readingsCollapseAllButton')));
      await tester.pumpAndSettle();

      expect({
        'sameRow': (fontTop - moreTop).abs() < 4.0,
        'focusExited': container.read(readerFocusModeProvider) == false,
      }, {
        'sameRow': true,
        'focusExited': true,
      });
    });

    testWidgets('collapsing active section resyncs jump bar highlight to the section header', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 2))});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('en')));
      await tester.pumpAndSettle();

      final pal = buildTheme(const Locale('en')).extension<OccasionColors>()!;
      final paulineChip = find.byKey(const ValueKey('jumpChip_reading_liturgy_0'));
      await tester.ensureVisible(paulineChip);
      await tester.tap(paulineChip);
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 280));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sectionToggle_section_liturgy')));
      await tester.pumpAndSettle();

      final paulineMat = tester.widget<Material>(
        find.ancestor(of: paulineChip, matching: find.byType(Material)).first,
      );
      expect(paulineMat.color, isNot(pal.primary));
    });
  });

  group('Insight 3 — Preferences persist & dark toggle hidden on dark occasion themes', () {
    test('ReadingDarkModeNotifier and ReadingSpacingNotifier persist via installEnvProvider', () {
      final env = _MemInstallEnv();
      final c1 = ProviderContainer(overrides: [installEnvProvider.overrideWithValue(env)]);
      c1.read(readingDarkModeProvider.notifier).setDark(true);
      c1.read(readingSpacingProvider.notifier).setSpacing(ReadingSpacing.line);
      c1.dispose();

      final c2 = ProviderContainer(overrides: [installEnvProvider.overrideWithValue(env)]);
      addTearDown(c2.dispose);
      expect({
        'dark': c2.read(readingDarkModeProvider),
        'spacing': c2.read(readingSpacingProvider),
      }, {
        'dark': true,
        'spacing': ReadingSpacing.line,
      });
    });

    testWidgets('readingDarkModeToggle is hidden during dark occasion theme (Holy Week)', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings())});
      final holyWeekTheme = buildTheme(
        const Locale('ar'),
        palette: ThemePresets.palettes[ThemePresets.holyWeek]!,
        key: ThemePresets.holyWeek,
      );
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar'), theme: holyWeekTheme));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('readingDarkModeToggle')), findsNothing);
    });
  });

  group('Insights 4, 5, 6 & Calm Reading Surface — Status line, borderless passages, overflow menu & focus-hide', () {
    testWidgets('slim status line, borderless passages, distinct intro color, jump chips, and dark overflow menu pass contrast', (tester) async {
      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 1))});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
      await tester.pumpAndSettle();

      final chipMat = tester.widget<Material>(
        find.ancestor(of: find.byKey(const ValueKey('jumpChip_section_matins')), matching: find.byType(Material)).first,
      );
      final chipBorder = (chipMat.shape! as StadiumBorder).side.color.toARGB32();
      final passageContainer = tester.widget<Container>(
        find.descendant(of: find.byType(ReadingPassageCard).first, matching: find.byType(Container)).first,
      );
      final passageBorder = (passageContainer.decoration! as BoxDecoration).border! as Border;
      final introWidget = tester.widget<Text>(find.textContaining('فصل من بشارة').first);
      final bodyWidget = tester.widget<Text>(find.textContaining('أَنَا هُوَ الرَّاعِي').first);

      final introColor = introWidget.style!.color!;
      final bodyColor = bodyWidget.style?.color ?? bodyWidget.textSpan?.style?.color ?? kDarkReadingColors.ink;

      final todayTextFinder = find.descendant(of: find.byKey(const Key('readingsHeaderTodayButton')), matching: find.byType(Text));
      final todayLabel = tester.widget<Text>(todayTextFinder);
      final todayColor = todayLabel.style?.color ?? DefaultTextStyle.of(tester.element(todayTextFinder)).style.color!;

      expect({
        'hasFastingStatus': find.byKey(const Key('readingsFastingStatus')).evaluate().isNotEmpty,
        'borderlessPassage': passageBorder.top == BorderSide.none && passageBorder.left == BorderSide.none,
        'distinctIntroColor': introColor != bodyColor && introColor != kDarkReadingColors.primary,
        'chipBorderContrastOk': contrastRatio(chipBorder, kDarkReadingColors.surface.toARGB32()) >= 3.0,
        'todayPillContrastOk': contrastRatio(todayColor.toARGB32(), kDarkReadingColors.surface.toARGB32()) >= 4.5,
      }, {
        'hasFastingStatus': true,
        'borderlessPassage': true,
        'distinctIntroColor': true,
        'chipBorderContrastOk': true,
        'todayPillContrastOk': true,
      });
    });

    testWidgets('renders cleanly without overflow at 320px width and 175% text scale', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 1))});
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.75)),
        child: _wrapReadings(locale: const Locale('ar')),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('readingsCopticDateText')), findsOneWidget);
      expect(CopticDate.fromGregorian(DateTime.utc(2026, 11, 8)).day, 29);
    });

    testWidgets('controls hide on scroll down and return on tapping a passage', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 6))});
      final container = ProviderContainer(overrides: [
        installEnvProvider.overrideWithValue(_MemInstallEnv()),
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 9, 12 * 60).toUtc())),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar'), container: container));
      await tester.pumpAndSettle();

      final initialState = tester.widget<AnimatedCrossFade>(find.byKey(const Key('readingsChromeAnimator'))).crossFadeState;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
      await tester.pumpAndSettle();
      final hiddenState = tester.widget<AnimatedCrossFade>(find.byKey(const Key('readingsChromeAnimator'))).crossFadeState;
      final hiddenFocus = container.read(readerFocusModeProvider);

      await tester.tap(find.byType(ReadingPassageCard).first);
      await tester.pumpAndSettle();
      final restoredState = tester.widget<AnimatedCrossFade>(find.byKey(const Key('readingsChromeAnimator'))).crossFadeState;
      final restoredFocus = container.read(readerFocusModeProvider);

      expect({
        'initialShown': initialState == CrossFadeState.showFirst,
        'hiddenOnScroll': hiddenFocus && hiddenState == CrossFadeState.showSecond,
        'restoredOnTap': !restoredFocus && restoredState == CrossFadeState.showFirst,
      }, {
        'initialShown': true,
        'hiddenOnScroll': true,
        'restoredOnTap': true,
      });
    });
  });

  group('Passage long-press actions menu (Share & Copy, keyboard + semantics)', () {
    testWidgets('hides per-block copy buttons and opens themed >=48dp menu on long-press', (tester) async {
      final shared = <({String title, String text, String? url})>[];
      debugNativeShare = ({required String title, required String text, String? url}) async {
        shared.add((title: title, text: text, url: url));
        return ShareOutcome.shared;
      };
      addTearDown(() => debugNativeShare = null);

      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 1))});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      final hasInlineCopyBtn = find.descendant(of: find.byType(ReadingPassageCard), matching: find.text('نسخ')).evaluate().isNotEmpty;
      await tester.tap(find.byKey(const Key('readingDarkModeToggle')));
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('readingPassage_vespers_0'));
      await tester.ensureVisible(card);
      await tester.longPress(card);
      await tester.pumpAndSettle();

      final shareTile = find.byKey(const Key('passageMenuShare'));
      final copyTile = find.byKey(const Key('passageMenuCopy'));
      final menuDark = Theme.of(tester.element(shareTile)).brightness == Brightness.dark;
      final heightsOk = tester.getSize(shareTile).height >= 48 && tester.getSize(copyTile).height >= 48;

      await tester.tap(shareTile);
      await tester.pumpAndSettle();

      expect({
        'hasInlineCopyBtn': hasInlineCopyBtn,
        'menuDark': menuDark,
        'heightsOk': heightsOk,
        'sharedCount': shared.length,
        'sharedHasUrl': shared.isNotEmpty && shared.single.text.contains('/readings/2026-11-08?tab=katameros'),
      }, {
        'hasInlineCopyBtn': false,
        'menuDark': true,
        'heightsOk': true,
        'sharedCount': 1,
        'sharedHasUrl': true,
      });
    });

    testWidgets('opens passage menu via keyboard shortcuts and semantics long-press action', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 1))});
        await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
        await tester.pumpAndSettle();

        final card = find.byKey(const ValueKey('readingPassage_vespers_0'));
        await tester.ensureVisible(card);
        final innerEl = tester.element(find.descendant(of: card, matching: find.byType(SelectionArea)).first);
        Focus.of(innerEl).requestFocus();
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await tester.pumpAndSettle();
        final openedByContextKey = find.byKey(const Key('readingPassageMenu')).evaluate().isNotEmpty;
        Navigator.of(tester.element(find.byKey(const Key('readingPassageMenu')))).pop();
        await tester.pumpAndSettle();

        Focus.of(innerEl).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final openedByEnter = find.byKey(const Key('readingPassageMenu')).evaluate().isNotEmpty;
        Navigator.of(tester.element(find.byKey(const Key('readingPassageMenu')))).pop();
        await tester.pumpAndSettle();

        final semNode = tester.getSemantics(card);
        final hasSemLongPress = semNode.getSemanticsData().hasAction(SemanticsAction.longPress);
        tester.semantics.longPress(find.semantics.byAction(SemanticsAction.longPress).first);
        await tester.pumpAndSettle();
        final openedBySemantics = find.byKey(const Key('readingPassageMenu')).evaluate().isNotEmpty;

        expect({
          'openedByContextKey': openedByContextKey,
          'openedByEnter': openedByEnter,
          'hasSemLongPress': hasSemLongPress,
          'openedBySemantics': openedBySemantics,
        }, {
          'openedByContextKey': true,
          'openedByEnter': true,
          'hasSemLongPress': true,
          'openedBySemantics': true,
        });
      } finally {
        handle.dispose();
      }
    });
  });

  group('Pre-merge polish — Intro contrast, أ- 100% أ+, centered 320px date & liturgical Today pill', () {
    test('readingsNoteColor meets WCAG AA >= 4.5:1 and stays quieter than body text in light & dark', () {
      final lightPal = buildTheme(const Locale('ar')).extension<OccasionColors>()!;
      final lightNote = readingsNoteColor(lightPal).toARGB32();
      final lightBg = lightPal.background.toARGB32();
      final lightCr = contrastRatio(lightNote, lightBg);
      final lightBodyCr = contrastRatio(lightPal.ink.toARGB32(), lightBg);

      final darkNote = readingsNoteColor(kDarkReadingColors).toARGB32();
      final darkBg = kDarkReadingColors.background.toARGB32();
      final darkCr = contrastRatio(darkNote, darkBg);
      final darkBodyCr = contrastRatio(kDarkReadingColors.ink.toARGB32(), darkBg);

      expect({
        'lightAA': lightCr >= 4.5,
        'lightQuieterThanBody': lightCr < lightBodyCr,
        'lightDarkerThanGold': lightCr > contrastRatio(lightPal.goldText.toARGB32(), lightBg),
        'darkAA': darkCr >= 4.5,
        'darkQuieterThanBody': darkCr < darkBodyCr,
        'darkLighterThanScript': darkCr > contrastRatio(kDarkReadingColors.script.toARGB32(), darkBg),
      }, {
        'lightAA': true,
        'lightQuieterThanBody': true,
        'lightDarkerThanGold': true,
        'darkAA': true,
        'darkQuieterThanBody': true,
        'darkLighterThanScript': true,
      });
    });

    testWidgets('320px RTL shows أ- 100% أ+ with tabular figures, centered two-line date without ·, and no crowding', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 1))});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      final minusLabel = find.descendant(of: find.byKey(const Key('fontSizeMinus')), matching: find.text('أ-'));
      final plusLabel = find.descendant(of: find.byKey(const Key('fontSizePlus')), matching: find.text('أ+'));
      final resetText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('fontSizeReset')), matching: find.text('100%')));
      final resetRect = tester.getRect(find.byKey(const Key('fontSizeReset')));
      final controlsTop = tester.getRect(find.byKey(const Key('fontSizeControl'))).top;
      final moreTop = tester.getRect(find.byKey(const Key('readingsMoreMenuButton'))).top;
      final dateRect = tester.getRect(find.byKey(const Key('pickReadingsDateButton')));
      final gregRect = tester.getRect(find.byKey(const Key('readingsDateHeaderText')));
      final copticRect = tester.getRect(find.byKey(const Key('readingsCopticDateText')));

      final katamerosRect = tester.getRect(find.byKey(const Key('katamerosTabButton')));
      final verseRect = tester.getRect(find.byKey(const Key('verseTabButton')));

      expect({
        'hasArabicStepLabels': minusLabel.evaluate().isNotEmpty && plusLabel.evaluate().isNotEmpty,
        'hasTabularFigures': resetText.style?.fontFeatures?.contains(const FontFeature.tabularFigures()) ?? false,
        'minResetWidth48': resetRect.width >= 48.0,
        'controlsSingleRow': (controlsTop - moreTop).abs() < 4.0,
        'tabsAboveControlsRow': (katamerosRect.center.dy - verseRect.center.dy).abs() < 4.0 &&
            controlsTop >= katamerosRect.bottom - 1.0,
        'noDanglingDot': find.text('·').evaluate().isEmpty,
        'twoLineNarrowDate': copticRect.top >= gregRect.bottom - 1.0,
        'dateCentered': (dateRect.center.dx - 160.0).abs() <= 2.0,
      }, {
        'hasArabicStepLabels': true,
        'hasTabularFigures': true,
        'minResetWidth48': true,
        'controlsSingleRow': true,
        'tabsAboveControlsRow': true,
        'noDanglingDot': true,
        'twoLineNarrowDate': true,
        'dateCentered': true,
      });
    });

    Future<void> verifyHeaderRowCase(
      WidgetTester tester, {
      required double width,
      required bool dark,
      required double scale,
    }) async {
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1.0;

      final env = _MemInstallEnv();
      env.writeJson(readingFontScaleStorageKey, {'scale': scale});
      final container = ProviderContainer(overrides: [
        installEnvProvider.overrideWithValue(env),
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 8, 9 * 60).toUtc())),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(container.dispose);
      container.read(readingDarkModeProvider.notifier).setDark(dark);

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 1)),
      });
      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: _wrapReadings(locale: const Locale('ar'), container: container),
        ),
      );
      await tester.pumpAndSettle();

      final label = 'w=$width dark=$dark scale=$scale';
      final resetRect = tester.getRect(find.byKey(const Key('fontSizeReset')));
      expect(resetRect.width, greaterThanOrEqualTo(48.0), reason: 'reset width >= 48 ($label)');
      expect(resetRect.height, greaterThanOrEqualTo(48.0), reason: 'reset height >= 48 ($label)');

      final darkMovedToMenu = width < 374;
      if (darkMovedToMenu) {
        expect(find.byKey(const Key('readingDarkModeToggle')), findsNothing, reason: 'dark toggle moved to menu ($label)');
      }

      final tabKeys = <Key>[
        const Key('katamerosTabButton'),
        const Key('verseTabButton'),
      ];
      final controlKeys = <Key>[
        const Key('fontSizeMinus'),
        const Key('fontSizePlus'),
        if (!darkMovedToMenu) const Key('readingDarkModeToggle'),
        const Key('readingsMoreMenuButton'),
      ];
      final tabRects = {for (final k in tabKeys) k: tester.getRect(find.byKey(k))};
      final controlRects = {for (final k in controlKeys) k: tester.getRect(find.byKey(k))};
      final tabRowY = tabRects[const Key('katamerosTabButton')]!.center.dy;
      final tabRowBottom = tabRects[const Key('katamerosTabButton')]!.bottom;
      final controlRowY = controlRects[const Key('readingsMoreMenuButton')]!.center.dy;

      for (final entry in tabRects.entries) {
        final r = entry.value;
        expect((r.center.dy - tabRowY).abs(), lessThan(8.0), reason: '${entry.key} same tab row ($label)');
        expect(r.left, greaterThanOrEqualTo(0.0), reason: '${entry.key} left >= 0 ($label)');
        expect(r.right, lessThanOrEqualTo(width), reason: '${entry.key} right <= $width ($label)');
        expect(r.width, greaterThanOrEqualTo(48.0), reason: '${entry.key} width >= 48 ($label)');
        expect(r.height, greaterThanOrEqualTo(48.0), reason: '${entry.key} height >= 48 ($label)');
      }

      for (final entry in controlRects.entries) {
        final r = entry.value;
        expect(r.top, greaterThanOrEqualTo(tabRowBottom - 1.0), reason: '${entry.key} below tabs ($label)');
        expect((r.center.dy - controlRowY).abs(), lessThan(8.0), reason: '${entry.key} same control row ($label)');
        expect(r.left, greaterThanOrEqualTo(0.0), reason: '${entry.key} left >= 0 ($label)');
        expect(r.right, lessThanOrEqualTo(width), reason: '${entry.key} right <= $width ($label)');
        expect(r.width, greaterThanOrEqualTo(48.0), reason: '${entry.key} width >= 48 ($label)');
        expect(r.height, greaterThanOrEqualTo(48.0), reason: '${entry.key} height >= 48 ($label)');
      }

      if (darkMovedToMenu) {
        await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
        await tester.pumpAndSettle();
        final menuDarkFinder = find.descendant(
          of: find.byKey(const Key('readingsMoreMenu')),
          matching: find.byKey(const Key('readingDarkModeToggle')),
        );
        expect(menuDarkFinder, findsOneWidget, reason: 'dark toggle inside menu ($label)');
        expect(tester.getRect(menuDarkFinder).height, greaterThanOrEqualTo(48.0), reason: 'menu dark toggle height >= 48 ($label)');
        await tester.tap(menuDarkFinder);
        await tester.pumpAndSettle();
        expect(container.read(readingDarkModeProvider), !dark, reason: 'menu dark toggle flips mode ($label)');
      }

      expect(tester.takeException(), isNull, reason: 'no overflow ($label)');
    }

    testWidgets('tabs and controls use a structured two-row layout at 320/360/400px RTL in light/dark and 100%/145%', (tester) async {
      addTearDown(tester.view.reset);
      for (final width in [320.0, 360.0, 400.0]) {
        for (final dark in [false, true]) {
          for (final scale in [1.0, 1.45]) {
            await verifyHeaderRowCase(tester, width: width, dark: dark, scale: scale);
          }
        }
      }
    });

    testWidgets('Today pill respects 18:00 liturgical rollover — hidden on tomorrow Vespers, shown on ended civil day', (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(date: '2026-11-08', repeat: 1)),
        'church_portal_readings_2026-11-09': jsonEncode(_sampleReadings(date: '2026-11-09', repeat: 1)),
      });
      final afterVespers = CairoTime.at(2026, 11, 8, 18 * 60 + 30).toUtc();

      final c1 = ProviderContainer(overrides: [
        installEnvProvider.overrideWithValue(_MemInstallEnv()),
        nowProvider.overrideWithValue(AsyncData(afterVespers)),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(c1.dispose);
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar'), dateIso: '2026-11-09', container: c1));
      await tester.pumpAndSettle();
      final hiddenOnVespersTomorrow = find.byKey(const Key('readingsHeaderTodayButton')).evaluate().isEmpty;

      final c2 = ProviderContainer(overrides: [
        installEnvProvider.overrideWithValue(_MemInstallEnv()),
        nowProvider.overrideWithValue(AsyncData(afterVespers)),
        dailyVersesProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(c2.dispose);
      await tester.pumpWidget(KeyedSubtree(
        key: UniqueKey(),
        child: _wrapReadings(locale: const Locale('ar'), dateIso: '2026-11-08', container: c2),
      ));
      await tester.pumpAndSettle();
      final shownOnEndedCivilDay = find.byKey(const Key('readingsHeaderTodayButton')).evaluate().isNotEmpty;

      expect({
        'hiddenOnVespersTomorrow': hiddenOnVespersTomorrow,
        'shownOnEndedCivilDay': shownOnEndedCivilDay,
      }, {
        'hiddenOnVespersTomorrow': true,
        'shownOnEndedCivilDay': true,
      });
    });

    testWidgets('readingsMoreMenu scrolls without overflow on short landscape phone viewport', (tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({'church_portal_readings_2026-11-08': jsonEncode(_sampleReadings(repeat: 2))});
      await tester.pumpWidget(_wrapReadings(locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pumpAndSettle();

      final sheet = find.byKey(const Key('readingsMoreMenu'));
      final scroller = find.ancestor(of: sheet, matching: find.byType(SingleChildScrollView));
      await tester.ensureVisible(find.byKey(const Key('readingsWhatsappShare')));
      await tester.pumpAndSettle();

      expect({
        'noOverflow': tester.takeException() == null,
        'hasScroller': scroller.evaluate().isNotEmpty,
        'whatsappVisible': find.byKey(const Key('readingsWhatsappShare')).evaluate().isNotEmpty,
      }, {
        'noOverflow': true,
        'hasScroller': true,
        'whatsappVisible': true,
      });
    });
  });
}
