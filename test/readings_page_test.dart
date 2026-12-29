import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:church_portal/core/launch.dart';

import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_calendar.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets, contrastRatio;
import 'package:church_portal/domain/readings.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/state/readings_providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/deferred_action.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeInstallEnv implements InstallEnv {
  @override
  String userAgent;
  @override
  String platform;
  @override
  int maxTouchPoints;
  @override
  bool isStandalone;
  @override
  bool hasDeferredPrompt;
  @override
  bool installedEventReceived;
  final Map<String, dynamic> storage;

  FakeInstallEnv({
    this.userAgent = 'TestAgent',
    this.platform = 'Linux armv8l',
    this.maxTouchPoints = 5,
    this.isStandalone = false,
    this.hasDeferredPrompt = false,
    this.installedEventReceived = false,
    Map<String, dynamic>? storage,
  }) : storage = storage ?? {};

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};

  @override
  void clearInstalledSessionFlag() {
    installedEventReceived = false;
  }

  @override
  Future<bool> promptInstall() async => true;

  @override
  Map<String, dynamic>? readJson(String key) => storage[key] as Map<String, dynamic>?;

  @override
  void writeJson(String key, Map<String, dynamic> data) {
    storage[key] = data;
  }

  @override
  void remove(String key) {
    storage.remove(key);
  }
}

final sampleFixture = {
  'date': '2026-11-08',
  'coptic': '29/2/1743',
  'titleAr': 'تذكار الأعياد الثلاثة السيدية',
  'titleEn': 'Feast of the Three Major Feasts',
  'sections': [
    {
      'key': 'vespers',
      'titleAr': 'العشية',
      'titleEn': 'Vespers',
      'readings': [
        {
          'kind': 'psalm',
          'titleAr': 'المزمور',
          'titleEn': 'Psalm',
          'refAr': 'مزامير 144:5,7',
          'refEn': 'Psalms 144:5,7',
          'introAr': 'مزمور لداود',
          'introEn': 'A Psalm of David',
          'textAr':
              'يَارَبُّ، طَأْطِئْ سَمَاوَاتِكَ وَٱنْزِلْ، ٱلْمِسِ ٱلْجِبَالَ فَتُدَخِّنَ. أَبْرِقْ بُرُوقًا وَبَدِّدْهُمْ، أَرْسِلْ سِهَامَكَ وَأَزْعِجْهُمْ.',
          'textEn': 'Bow down Your heavens, O LORD, and come down.',
          'conclusionAr': 'هللويا',
          'conclusionEn': 'Alleluia',
        },
        {
          'kind': 'gospel',
          'titleAr': 'الإنجيل',
          'titleEn': 'Gospel',
          'refAr': 'لوقا 7:36-50',
          'refEn': 'Luke 7:36-50',
          'introAr': '',
          'introEn': '',
          'textAr': 'وَسَأَلَهُ وَاحِدٌ مِنَ ٱلْفَرِّيسِيِّينَ أَنْ يَأْكُلَ مَعَهُ، فَدَخَلَ بَيْتَ ٱلْفَرِّيسِيِّ وَٱتَّكَأَ.',
          'textEn': 'Then one of the Pharisees asked Him to eat with him.',
          'conclusionAr': '',
          'conclusionEn': '',
        },
      ],
    },
    {
      'key': 'liturgy',
      'titleAr': 'قداس',
      'titleEn': 'Liturgy',
      'readings': [
        {
          'kind': 'pauline',
          'titleAr': 'البولس',
          'titleEn': 'Pauline Epistle',
          'refAr': 'رومية 3:1-31',
          'refEn': 'Romans 3:1-31',
          'introAr': 'فصل من رسالة بولس',
          'introEn': 'A chapter from the epistle of Paul',
          'textAr': 'إِذًا مَا هُوَ فَضْلُ ٱلْيَهُودِيِّ، أَوْ مَا هُوَ نَفْعُ ٱلْخِتَانِ؟ كَثِيرٌ عَلَى كُلِّ وَجْهٍ!',
          'textEn': 'What advantage then has the Jew, or what is the profit of circumcision?',
          'conclusionAr': 'نعمة الله الآب فلتحل معكم',
          'conclusionEn': 'The grace of God the Father be with you',
        },
        {
          'kind': 'gospel',
          'titleAr': 'الإنجيل',
          'titleEn': 'Gospel',
          'refAr': 'يوحنا 15:1-12',
          'refEn': 'John 15:1-12',
          'introAr': '',
          'introEn': '',
          'textAr':
              'أَنَا ٱلْكَرْمَةُ ٱلْحَقِيقِيَّةُ وَأَبِي ٱلْكَرَّامُ. كُلُّ غُصْنٍ فِيَّ لَا يَأْتِي بِثَمَرٍ يَنْزِعُهُ.',
          'textEn': 'I am the true vine, and My Father is the vinedresser.',
          'conclusionAr': 'والمجد لله دائماً',
          'conclusionEn': 'Glory to God forever',
        },
      ],
    },
  ],
  'source': 'api.katameros.app',
  'bibleAr': 'Van Dyck',
  'bibleEn': 'refs-only',
};

Widget buildTestWidget({
  required FakeInstallEnv installEnv,
  String dateIso = '2026-11-08',
  String? initialTab,
  Locale locale = const Locale('ar'),
}) {
  return ProviderScope(
    overrides: [
      installEnvProvider.overrideWithValue(installEnv),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(
        body: ReadingsPage(
          dateIso: dateIso,
          initialTab: initialTab,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'church_portal_readings_2026-11-08': jsonEncode(sampleFixture),
      'church_portal_readings_2026-11-07': jsonEncode(sampleFixture),
      'church_portal_readings_2026-11-09': jsonEncode(sampleFixture),
    });
  });

  group('Arrow button navigation', () {
    testWidgets('prevDayButton and nextDayButton use proper directional icons and shift date',
        (tester) async {
      final env = FakeInstallEnv();
      await tester.pumpWidget(buildTestWidget(installEnv: env, dateIso: '2026-11-08'));
      await tester.pumpAndSettle();

      final prevBtn = find.byKey(const Key('prevDayButton'));
      final nextBtn = find.byKey(const Key('nextDayButton'));

      expect(prevBtn, findsOneWidget);
      expect(nextBtn, findsOneWidget);

      final prevIcon = tester.widget<Icon>(find.descendant(of: prevBtn, matching: find.byType(Icon)));
      final nextIcon = tester.widget<Icon>(find.descendant(of: nextBtn, matching: find.byType(Icon)));

      expect(prevIcon.icon, Icons.arrow_forward_rounded);
      expect(nextIcon.icon, Icons.arrow_back_rounded);
      expect(prevIcon.textDirection, TextDirection.ltr);
      expect(nextIcon.textDirection, TextDirection.ltr);

      // Verify localized date displayed initially (no raw ISO date)
      final nov8 = DateTime.utc(2026, 11, 8);
      final nov7 = DateTime.utc(2026, 11, 7);
      expect(find.textContaining('2026-11-08'), findsNothing);
      expect(find.textContaining(formatDate(nov8, arabic: true)), findsOneWidget);

      // Tap prevDayButton -> shifts to 2026-11-07
      await tester.tap(prevBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('2026-11-07'), findsNothing);
      expect(find.textContaining(formatDate(nov7, arabic: true)), findsOneWidget);

      // Tap nextDayButton -> shifts back to 2026-11-08
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('2026-11-08'), findsNothing);
      expect(find.textContaining(formatDate(nov8, arabic: true)), findsOneWidget);
    });
  });

  group('Font scaling', () {
    testWidgets('scales between 0.85 and 2.0 and persists to InstallEnv', (tester) async {
      final env = FakeInstallEnv();
      await tester.pumpWidget(buildTestWidget(installEnv: env, dateIso: '2026-11-08'));
      await tester.pumpAndSettle();

      final minusBtn = find.byKey(const Key('fontSizeMinus'));
      final plusBtn = find.byKey(const Key('fontSizePlus'));
      final resetBtn = find.byKey(const Key('fontSizeReset'));

      expect(minusBtn, findsOneWidget);
      expect(plusBtn, findsOneWidget);
      expect(resetBtn, findsOneWidget);

      // Default scale is 1.0 -> 100%
      expect(find.text('100%'), findsOneWidget);

      // Tap plus -> scale increases to 1.15
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      expect(find.text('115%'), findsOneWidget);
      expect(env.storage[readingFontScaleStorageKey], {'scale': 1.15});
      expect(env.storage[readingPrefsStorageKey], {'scale': 1.15});

      // Tap reset -> resets to 100%
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      expect(env.storage[readingFontScaleStorageKey], {'scale': 1.0});

      // Tap minus -> scale decreases to 0.85
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      expect(find.text('85%'), findsOneWidget);
      expect(env.storage[readingFontScaleStorageKey], {'scale': 0.85});

      // At 0.85, minus is disabled
      final minusWidget = tester.widget<IconButton>(minusBtn);
      expect(minusWidget.onPressed, isNull);

      // Increase to max 2.0 (85% -> 100% -> 115% -> 130% -> 145% -> 160% -> 175% -> 190% -> 200%)
      for (var i = 0; i < 9; i++) {
        await tester.tap(plusBtn);
        await tester.pumpAndSettle();
      }
      expect(find.text('200%'), findsOneWidget);
      expect(env.storage[readingFontScaleStorageKey], {'scale': 2.0});

      // At 2.0, plus is disabled
      final plusWidget = tester.widget<IconButton>(plusBtn);
      expect(plusWidget.onPressed, isNull);
    });
  });

  group('Responsive layouts', () {
    for (final width in [320.0, 400.0, 1400.0]) {
      for (final isAr in [true, false]) {
        testWidgets('renders cleanly at width ${width.toInt()}px in ${isAr ? "Arabic (RTL)" : "English (LTR)"} at 2.0x scale',
            (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final env = FakeInstallEnv(storage: {
            readingFontScaleStorageKey: {'scale': 2.0},
          });

          await tester.pumpWidget(buildTestWidget(
            installEnv: env,
            dateIso: '2026-11-08',
            locale: isAr ? const Locale('ar') : const Locale('en'),
          ));
          await tester.pumpAndSettle();

          // Zero overflow errors
          expect(tester.takeException(), isNull);

          // Verify commemoration banner and reading cards are rendered
          expect(find.byKey(const Key('commemoration_item')), findsOneWidget);
          expect(find.byKey(const Key('reading_vespers_0')), findsOneWidget);
        });
      }
    }
  });

  group('Adaptive scroll focus mode', () {
    testWidgets('scrolling down >= 40 dp past 60 px offset activates focus mode, scrolling up deactivates',
        (tester) async {
      final env = FakeInstallEnv();
      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(env),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially focus mode is false
      expect(container.read(readerFocusModeProvider), isFalse);

      // Drag down (scroll down = negative delta in drag)
      // Drag by 120 px down past 60 px offset
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -120));
      await tester.pumpAndSettle();

      expect(container.read(readerFocusModeProvider), isTrue);

      // Drag up by 60 px (scroll up = positive delta in drag)
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 60));
      await tester.pumpAndSettle();

      expect(container.read(readerFocusModeProvider), isFalse);
    });

    testWidgets('AppShell hides and restores chrome during focus mode and resets on route change',
        (tester) async {
      final env = FakeInstallEnv();
      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(env),
        ],
      );
      addTearDown(container.dispose);

      var location = '/readings/2026-11-08';

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: StatefulBuilder(
              builder: (context, setState) {
                return AppShell(
                  location: location,
                  child: const SizedBox(height: 2000),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially in readings route, focus mode is false
      expect(container.read(readerFocusModeProvider), isFalse);
      expect(find.byKey(const Key('sealTabHome')), findsOneWidget);

      // Set focus mode to true
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pumpAndSettle();

      // SealTab opacity should be 0.0 via FadeTransition (zero saveLayer).
      final fadeTransition = tester.widget<FadeTransition>(
        find.ancestor(
          of: find.byKey(const Key('sealTabHome')),
          matching: find.byType(FadeTransition),
        ).first,
      );
      expect(fadeTransition.opacity.value, 0.0);

      // Set focus mode to false -> restores
      container.read(readerFocusModeProvider.notifier).setFocus(false);
      await tester.pumpAndSettle();

      final restoredFade = tester.widget<FadeTransition>(
        find.ancestor(
          of: find.byKey(const Key('sealTabHome')),
          matching: find.byType(FadeTransition),
        ).first,
      );
      expect(restoredFade.opacity.value, 1.0);

      // Activate focus mode again, then change route away from /readings
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pumpAndSettle();
      expect(container.read(readerFocusModeProvider), isTrue);

      // Change location to '/'
      location = '/';
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: StatefulBuilder(
              builder: (context, setState) {
                return AppShell(
                  location: location,
                  child: const SizedBox(height: 2000),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Route change away from /readings resets focus mode to false
      expect(container.read(readerFocusModeProvider), isFalse);
    });

    testWidgets('AppShell + ReadingsPage keeps pinned jump bar below top system inset in focus mode',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = FakeInstallEnv();
      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(env),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              return MediaQuery(
                data: mq.copyWith(padding: mq.padding.copyWith(top: 24.0)),
                child: child!,
              );
            },
            home: const AppShell(
              location: '/readings/2026-11-08',
              isWeb: false,
              child: ReadingsPage(dateIso: '2026-11-08'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll down far enough to collapse the AppBar into focus mode and pin the jump bar.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();

      expect(container.read(readerFocusModeProvider), isTrue);
      final jumpBar = find.byKey(const Key('readingsJumpBar'));
      expect(jumpBar, findsOneWidget);
      expect(tester.getTopLeft(jumpBar).dy, greaterThanOrEqualTo(24.0));

      final firstChip = find.byKey(const ValueKey('jumpChip_section_vespers'));
      expect(firstChip, findsOneWidget);
      expect(tester.getTopLeft(firstChip).dy, greaterThanOrEqualTo(24.0));
    });
  });

  group('RepaintBoundary isolation', () {
    testWidgets('WarmBackdrop is wrapped in a RepaintBoundary', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(const Locale('ar')),
          home: const Scaffold(
            body: WarmBackdrop(),
          ),
        ),
      );
      await tester.pump();

      final backdropFinder = find.byKey(const Key('warmBackdrop'));
      expect(backdropFinder, findsOneWidget);

      final boundaryAncestor = find.ancestor(
        of: backdropFinder,
        matching: find.byType(RepaintBoundary),
      );
      expect(boundaryAncestor, findsWidgets);
    });

    testWidgets('HeroVideo subtree uses RepaintBoundary', (tester) async {
      final fileContent = File('lib/ui/widgets/hero_video_io.dart').readAsStringSync();
      expect(fileContent, contains('RepaintBoundary'));
    });
  });
  group('320 px at 2.0x OS text scale + 2.0x reader scale (ADR-061)', () {
    for (final lang in const ['ar', 'en']) {
      testWidgets('Katameros tab at 320x640 with simultaneous 2.0x scales ($lang)', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final env = FakeInstallEnv(storage: {
          readingFontScaleStorageKey: {'scale': 2.0},
        });

        await tester.pumpWidget(buildTestWidget(
          installEnv: env,
          dateIso: '2026-11-08',
          locale: Locale(lang),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Header controls and sticky jump bar allow up to 2.0x OS text scaling (WCAG 1.4.4, ADR-171)
        final fontCtrl = tester.element(find.byKey(const Key('fontSizeControl')));
        final headerScaler = MediaQuery.textScalerOf(fontCtrl);
        expect(headerScaler.scale(16) / 16, lessThanOrEqualTo(2.0));
        expect(headerScaler.scale(16) / 16, closeTo(2.0, 0.01));

        final jumpBar = tester.element(find.byKey(const Key('readingsJumpBar')));
        final jumpBarScaler = MediaQuery.textScalerOf(jumpBar);
        expect(jumpBarScaler.scale(16) / 16, lessThanOrEqualTo(2.0));
        expect(jumpBarScaler.scale(16) / 16, closeTo(2.0, 0.01));

        // Scroll down to bring reading card into view in SliverList
        final itemTitle = lang == 'ar' ? 'المزمور' : 'Psalm';
        await tester.scrollUntilVisible(
          find.text(itemTitle),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // Reading card body textScaler is clamped to 2.5 (from 2.0 * 2.0 = 4.0)
        final cardElement = tester.element(find.text(itemTitle).first);
        expect(MediaQuery.textScalerOf(cardElement), const TextScaler.linear(2.5));
      });

      testWidgets('Verse tab at 320x640 with simultaneous 2.0x scales ($lang)', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final env = FakeInstallEnv(storage: {
          readingFontScaleStorageKey: {'scale': 2.0},
        });

        await tester.pumpWidget(buildTestWidget(
          installEnv: env,
          dateIso: '2026-11-08',
          initialTab: 'verse',
          locale: Locale(lang),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Header controls allow up to 2.0x OS text scaling (WCAG 1.4.4, ADR-171)
        final fontCtrl = tester.element(find.byKey(const Key('fontSizeControl')));
        final headerScaler = MediaQuery.textScalerOf(fontCtrl);
        expect(headerScaler.scale(16) / 16, lessThanOrEqualTo(2.0));
        expect(headerScaler.scale(16) / 16, closeTo(2.0, 0.01));

        // Verse tab body textScaler is clamped to 2.5
        final verseBody = tester.element(find.byKey(const Key('dailyVerseCard')));
        expect(MediaQuery.textScalerOf(verseBody), const TextScaler.linear(2.5));
      });
    }
  });

  group('Katameros fallback and 404 vs network error UI (Bug #5)', () {
    Widget buildWithStore({
      required ReadingsStore store,
      String dateIso = '2026-12-25',
      Locale locale = const Locale('ar'),
      DateTime? fixedNow,
    }) {
      return ProviderScope(
        overrides: [
          installEnvProvider.overrideWithValue(FakeInstallEnv()),
          if (fixedNow != null) nowProvider.overrideWith((ref) => Stream.value(fixedNow)),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale),
          home: Scaffold(
            body: ReadingsPage(
              dateIso: dateIso,
              store: store,
            ),
          ),
        ),
      );
    }

    testWidgets('out-of-window date falls back to live Katameros API on Hosting 404 and renders readings',
        (tester) async {
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'title': 'عيد الميلاد المجيد',
              'copticDate': '29/4/1743',
              'sections': [
                {
                  'id': 3,
                  'title': 'القداس',
                  'subSections': [
                    {
                      'id': 1,
                      'title': 'المزمور والإنجيل',
                      'readings': [
                        {
                          'passages': [
                            {
                              'bookId': 19,
                              'bookTranslation': 'مزامير',
                              'ref': '2:7',
                              'verses': [
                                {'text': 'قَالَ لِي أَنْتَ ابْنِي.'},
                              ],
                            },
                          ],
                        },
                      ],
                    },
                  ],
                },
              ],
            })),
            200,
          );
        }),
      );
      addTearDown(store.close);

      await tester.pumpWidget(buildWithStore(store: store, dateIso: '2027-01-07'));
      await tester.pumpAndSettle();

      expect(find.text('عيد الميلاد المجيد'), findsOneWidget);
      expect(find.textContaining('قَالَ لِي أَنْتَ ابْنِي.'), findsOneWidget);
      expect(find.byIcon(Icons.wifi_off_rounded), findsNothing);
      expect(find.byIcon(Icons.event_busy_rounded), findsNothing);
    });

    testWidgets('both Hosting and Katameros 404 on out-of-window date shows event_busy and Go to today button',
        (tester) async {
      final todayIso = '2026-11-08';
      final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.path.contains(todayIso)) {
            return http.Response.bytes(utf8.encode(jsonEncode(sampleFixture)), 200);
          }
          return http.Response('Not Found', 404);
        }),
      );
      addTearDown(store.close);

      await tester.pumpWidget(buildWithStore(
        store: store,
        dateIso: '2026-12-25',
        locale: const Locale('ar'),
        fixedNow: fixedNow,
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.event_busy_rounded), findsOneWidget);
      expect(
        find.text('قراءات هذا اليوم غير متوفرة حاليًا.'),
        findsOneWidget,
      );
      final goTodayBtn = find.byKey(const Key('readingsGoToTodayButton'));
      expect(goTodayBtn, findsOneWidget);
      expect(find.byKey(const Key('readingsRetryButton')), findsNothing);

      await tester.tap(goTodayBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-08'), findsNothing);
      expect(find.textContaining(formatDate(DateTime.utc(2026, 11, 8), arabic: true)), findsOneWidget);
      expect(find.byKey(const Key('commemoration_item')), findsOneWidget);
    });

    testWidgets('both 404 when already on today shows Retry button instead of Go to today', (tester) async {
      final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
      SharedPreferences.setMockInitialValues({});
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response('Not Found', 404)),
      );
      addTearDown(store.close);

      await tester.pumpWidget(buildWithStore(
        store: store,
        dateIso: '2026-11-08',
        locale: const Locale('en'),
        fixedNow: fixedNow,
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.event_busy_rounded), findsOneWidget);
      expect(
        find.text('Readings for this date are not available right now.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('readingsGoToTodayButton')), findsNothing);
      expect(find.byKey(const Key('readingsRetryButton')), findsOneWidget);
    });

    testWidgets('network error shows wifi_off + Retry, and toggling AR <-> EN updates error copy immediately',
        (tester) async {
      var fail = true;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async {
          if (fail) return http.Response('Error', 500);
          return http.Response.bytes(utf8.encode(jsonEncode(sampleFixture)), 200);
        }),
      );
      addTearDown(store.close);

      // Start in Arabic
      await tester.pumpWidget(buildWithStore(
        store: store,
        dateIso: '2026-12-25',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
      expect(
        find.text('تعذّر تحميل قراءات هذا اليوم — اتصل بالإنترنت وحاول مجددًا'),
        findsOneWidget,
      );

      // Toggle locale to English without re-fetching -> copy updates immediately
      await tester.pumpWidget(buildWithStore(
        store: store,
        dateIso: '2026-12-25',
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(
        find.text('Could not load readings for this day. Connect to the internet and try again.'),
        findsOneWidget,
      );

      // Tap Retry when recovered -> loads readings
      fail = false;
      await tester.tap(find.byKey(const Key('readingsRetryButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('commemoration_item')), findsOneWidget);
    });

    testWidgets('error states render cleanly at 320 / 400 / 1400 px with 2.0x text scale in RTL & LTR',
        (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 800);
          final store = ReadingsStore(
            baseUrl: 'https://hosting.example',
            katamerosApiBase: 'https://katameros.example/readings/gregorian',
            client: MockClient((_) async => http.Response('Not Found', 404)),
          );
          await tester.pumpWidget(buildWithStore(
            store: store,
            dateIso: '2026-12-25',
            locale: locale,
            fixedNow: CairoTime.at(2026, 11, 8, 12 * 60).toUtc(),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'overflow at width=$width lang=${locale.languageCode}');
          store.close();
        }
      }
    });
  });

  group('Date picker and header Today button', () {
    Widget buildHarness({
      required ReadingsStore store,
      required String dateIso,
      required DateTime fixedNow,
      Locale locale = const Locale('ar'),
      String? initialTab,
    }) {
      return ProviderScope(
        key: ValueKey('$dateIso-${locale.languageCode}-${fixedNow.microsecondsSinceEpoch}'),
        overrides: [
          installEnvProvider.overrideWithValue(FakeInstallEnv()),
          nowProvider.overrideWithValue(AsyncValue.data(fixedNow)),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          theme: buildTheme(locale),
          home: Scaffold(
            body: ReadingsPage(
              dateIso: dateIso,
              initialTab: initialTab,
              store: store,
            ),
          ),
        ),
      );
    }

    Map<String, dynamic> readingsFor(String iso, String titleAr, String titleEn) => {
          ...sampleFixture,
          'date': iso,
          'titleAr': titleAr,
          'titleEn': titleEn,
        };

    testWidgets('calendar button opens showDatePicker and loads picked date; Today button hidden on today, shown off-today, and returns to today',
        (tester) async {
      final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
      SharedPreferences.setMockInitialValues({});
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.path.contains('2026-11-08')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode(readingsFor('2026-11-08', 'قراءات اليوم 8', 'Readings Nov 8'))),
              200,
            );
          }
          if (req.url.path.contains('2026-11-15')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode(readingsFor('2026-11-15', 'قراءات يوم 15', 'Readings Nov 15'))),
              200,
            );
          }
          return http.Response('Not Found', 404);
        }),
      );
      addTearDown(store.close);

      // Start on today (2026-11-08) in Arabic -> Today button hidden.
      await tester.pumpWidget(buildHarness(
        store: store,
        dateIso: '2026-11-08',
        fixedNow: fixedNow,
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('قراءات اليوم 8'), findsOneWidget);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsNothing);
      expect(find.byKey(const Key('pickReadingsDateButton')), findsOneWidget);

      // Open Coptic/Gregorian date picker, switch to Gregorian tab, and pick day 15 (2026-11-15).
      await tester.tap(find.byKey(const Key('pickReadingsDateButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('readingsDatePickerDialog')), findsOneWidget);

      await tester.tap(find.byKey(const Key('datePickerGregorianTab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('gregorianDay_15')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('datePickerConfirmButton')));
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-15'), findsNothing);
      expect(find.textContaining(formatDate(DateTime.utc(2026, 11, 15), arabic: true)), findsOneWidget);
      expect(find.text('قراءات يوم 15'), findsOneWidget);

      // Header Today («اليوم») pill is shown directly near the date when off-today.
      final todayBtn = find.byKey(const Key('readingsHeaderTodayButton'));
      expect(todayBtn, findsOneWidget);
      expect(find.descendant(of: todayBtn, matching: find.text('اليوم')), findsOneWidget);

      // Tap Today -> returns to 2026-11-08 and hides the Today pill.
      await tester.tap(todayBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-08'), findsNothing);
      expect(find.textContaining(formatDate(DateTime.utc(2026, 11, 8), arabic: true)), findsOneWidget);
      expect(find.text('قراءات اليوم 8'), findsOneWidget);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsNothing);
    });

    group('Deferred date picker loading, error, stale-chunk reload & disposal', () {
      Object? capturedError;
      Map<String, String>? capturedTags;

      setUp(() {
        SharedPreferences.setMockInitialValues({});
        capturedError = null;
        capturedTags = null;
        ErrorReporting.debugSink = (error, stack, tags) {
          capturedError = error;
          capturedTags = tags;
        };
      });

      tearDown(() {
        ErrorReporting.debugSink = null;
        debugDeferredActionLoader = null;
        debugDeferredActionAttemptReload = null;
        debugDeferredActionForceReload = null;
        debugDeferredActionIsOnline = null;
      });

      ReadingsStore makeStore() => ReadingsStore(
            baseUrl: 'https://hosting.example',
            katamerosApiBase: 'https://katameros.example/readings/gregorian',
            client: MockClient((req) async {
              final iso = RegExp(r'\d{4}-\d{2}-\d{2}').firstMatch(req.url.path)?.group(0) ?? '2026-11-08';
              return http.Response.bytes(
                utf8.encode(jsonEncode(readingsFor(iso, 'قراءات $iso', 'Readings $iso'))),
                200,
              );
            }),
          );

      for (final (locale, expectedErr, expectedRetry) in [
        (const Locale('ar'), 'تعذّر تحميل المحتوى الآن', 'إعادة المحاولة'),
        (const Locale('en'), 'Could not load data', 'Retry'),
      ]) {
        testWidgets(
            'shows inline spinner, deduplicates concurrent taps, reports error, and retries on network failure (${locale.languageCode})',
            (tester) async {
          final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
          final store = makeStore();
          addTearDown(store.close);

          var loadCalls = 0;
          final firstCompleter = Completer<void>();
          debugDeferredActionLoader = (source, load) {
            expect(source, 'readings_date_picker');
            loadCalls++;
            if (loadCalls == 1) return firstCompleter.future;
            return load();
          };

          await tester.pumpWidget(buildHarness(
            store: store,
            dateIso: '2026-11-08',
            fixedNow: fixedNow,
            locale: locale,
          ));
          await tester.pumpAndSettle();

          final pickBtn = find.byKey(const Key('pickReadingsDateButton'));
          final headerTap = find.byKey(const Key('readingsDateHeaderTap'));
          expect(find.byType(DeferredActionSpinner), findsNothing);

          // First tap starts deferred load and swaps calendar icon for inline spinner.
          await tester.tap(pickBtn);
          await tester.pump();
          expect(loadCalls, 1);
          expect(find.descendant(of: pickBtn, matching: find.byType(DeferredActionSpinner)), findsOneWidget);

          // Rapid duplicate tap and cross-trigger tap while in flight are deduplicated.
          await tester.tap(pickBtn);
          await tester.tap(headerTap);
          await tester.pump();
          expect(loadCalls, 1);

          // Transient failure clears spinner, reports to ErrorReporting, and shows localized Retry SnackBar.
          firstCompleter.completeError(Exception('Failed to fetch date picker chunk'));
          await tester.pumpAndSettle();

          expect(find.byType(DeferredActionSpinner), findsNothing);
          expect(capturedError, isA<Exception>());
          expect(capturedTags?['section'], 'deferred_chunk');
          expect(capturedTags?['source'], 'readings_date_picker');
          expect(find.text(expectedErr), findsOneWidget);
          expect(find.text(expectedRetry), findsOneWidget);

          // Tapping Retry re-runs loadLibrary() and opens readingsDatePickerDialog.
          await tester.tap(find.text(expectedRetry));
          await tester.pumpAndSettle();
          expect(loadCalls, 2);
          expect(find.byKey(const Key('readingsDatePickerDialog')), findsOneWidget);
        });
      }

      testWidgets('stale DeferredLoadException triggers auto-reload with 4s fallback and online Retry calls forceReload',
          (tester) async {
        final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
        final store = makeStore();
        addTearDown(store.close);

        var autoReloadCalls = 0;
        var forceReloadCalls = 0;
        var loadCalls = 0;
        const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_12.part.js failed: '
            'Success callback invoked but part main.dart.js_12.part.js not loaded.';
        debugDeferredActionLoader = (source, load) {
          expect(source, 'readings_date_picker');
          loadCalls++;
          return Future<void>.error(DeferredLoadException(mismatch));
        };
        debugDeferredActionAttemptReload = (err) {
          autoReloadCalls++;
          return true;
        };
        debugDeferredActionForceReload = () {
          forceReloadCalls++;
          return true;
        };
        debugDeferredActionIsOnline = () => true;

        await tester.pumpWidget(buildHarness(
          store: store,
          dateIso: '2026-11-08',
          fixedNow: fixedNow,
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pickReadingsDateButton')));
        await tester.pump();

        // Auto-reload triggered; spinner stays visible during 4s fallback window.
        expect(autoReloadCalls, 1);
        expect(find.byType(DeferredActionSpinner), findsOneWidget);
        expect(find.text('Could not load data'), findsNothing);

        await tester.pump(const Duration(seconds: 3, milliseconds: 900));
        expect(find.byType(DeferredActionSpinner), findsOneWidget);
        expect(find.text('Could not load data'), findsNothing);

        // Past 4s: falls back to retry SnackBar + ErrorReporting.
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(find.byType(DeferredActionSpinner), findsNothing);
        expect(capturedError, isA<DeferredLoadException>());
        expect(capturedTags?['section'], 'deferred_chunk');
        expect(capturedTags?['source'], 'readings_date_picker');
        expect(find.text('Could not load data'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // Online Retry invokes forceReload instead of calling loadLibrary() again.
        await tester.tap(find.text('Retry'));
        await tester.pump();
        expect(forceReloadCalls, 1);
        expect(loadCalls, 1);
        expect(find.byType(DeferredActionSpinner), findsOneWidget);

        // Drain the 4s fallback timer cleanly so no timers remain pending.
        await tester.pump(const Duration(seconds: 4, milliseconds: 100));
        await tester.pumpAndSettle();
        expect(find.byType(DeferredActionSpinner), findsNothing);
      });

      testWidgets('unmounting ReadingsPage during pending 4s reload fallback cancels timer cleanly', (tester) async {
        final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
        final store = makeStore();
        addTearDown(store.close);

        var autoReloadCalls = 0;
        const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_12.part.js failed: '
            'Success callback invoked but part main.dart.js_12.part.js not loaded.';
        debugDeferredActionLoader = (source, load) => Future<void>.error(DeferredLoadException(mismatch));
        debugDeferredActionAttemptReload = (err) {
          autoReloadCalls++;
          return true;
        };

        await tester.pumpWidget(buildHarness(
          store: store,
          dateIso: '2026-11-08',
          fixedNow: fixedNow,
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pickReadingsDateButton')));
        await tester.pump();
        expect(autoReloadCalls, 1);
        expect(find.byType(DeferredActionSpinner), findsOneWidget);

        // Unmount ReadingsPage while the 4s fallback timer is still active.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));

        expect(capturedError, isNull);
        expect(tester.takeException(), isNull);
      });

      testWidgets('retrying after date change uses updated currentDate rather than stale closure state',
          (tester) async {
        final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
        final store = makeStore();
        addTearDown(store.close);

        var loadCalls = 0;
        debugDeferredActionLoader = (source, load) {
          loadCalls++;
          if (loadCalls == 1) return Future<void>.error(Exception('Temporary offline error'));
          return load();
        };

        await tester.pumpWidget(buildHarness(
          store: store,
          dateIso: '2026-11-08',
          fixedNow: fixedNow,
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        // Fail first open on 2026-11-08 -> Retry SnackBar appears.
        await tester.tap(find.byKey(const Key('pickReadingsDateButton')));
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsOneWidget);

        // Navigate to 2026-11-09 before tapping Retry.
        await tester.tap(find.byKey(const Key('nextDayButton')));
        await tester.pumpAndSettle();
        expect(find.text('Readings 2026-11-09'), findsOneWidget);

        // Retry opens picker initialized to 2026-11-09; confirming without changing day stays on 2026-11-09.
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('readingsDatePickerDialog')), findsOneWidget);

        await tester.tap(find.byKey(const Key('datePickerConfirmButton')));
        await tester.pumpAndSettle();
        expect(find.text('Readings 2026-11-09'), findsOneWidget);
        expect(find.text('Readings 2026-11-08'), findsNothing);
      });
    });

    testWidgets('Today button shows English label on off-today date (incl. Verse tab) and wraps without overflow at 320/400/1400 px x 2.0x scale',
        (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;

      final fixedNow = CairoTime.at(2026, 11, 8, 12 * 60).toUtc();
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 900);
          final store = ReadingsStore(
            baseUrl: 'https://hosting.example',
            katamerosApiBase: 'https://katameros.example/readings/gregorian',
            client: MockClient((_) async => http.Response.bytes(
                  utf8.encode(jsonEncode(readingsFor('2026-11-15', 'قراءات يوم 15', 'Readings Nov 15'))),
                  200,
                )),
          );
          await tester.pumpWidget(buildHarness(
            store: store,
            dateIso: '2026-11-15',
            fixedNow: fixedNow,
            locale: locale,
            initialTab: 'verse',
          ));
          await tester.pumpAndSettle();

          final todayBtn = find.byKey(const Key('readingsHeaderTodayButton'));
          expect(todayBtn, findsOneWidget);
          expect(
            find.descendant(of: todayBtn, matching: find.text(locale.languageCode == 'ar' ? 'اليوم' : 'Today')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull, reason: 'overflow at width=$width lang=${locale.languageCode}');
          store.close();
        }
      }
    });

    test('formatBidiScriptureRef isolates numeric verse ranges LTR in RTL only', () {
      expect(
        formatBidiScriptureRef('متى 10:24-33', isRtl: true),
        'متى \u206610:24-33\u2069',
      );
      expect(
        formatBidiScriptureRef('1 كورنثوس 12: 1-11', isRtl: true),
        '1 كورنثوس \u206612: 1-11\u2069',
      );
      expect(
        formatBidiScriptureRef('يوحنا ٣: ١٦', isRtl: true),
        'يوحنا \u20663: 16\u2069',
      );
      expect(
        formatBidiScriptureRef('متى ١٠:٢٤-٣٣', isRtl: true),
        'متى \u206610:24-33\u2069',
      );
      expect(
        formatBidiScriptureRef('Matthew 10:24-33', isRtl: false),
        'Matthew 10:24-33',
      );
    });

    testWidgets('scripture reference chips isolate numeric verse ranges LTR in Arabic', (tester) async {
      final bidiFixture = {
        'date': '2026-11-22',
        'coptic': '13/3/1743',
        'titleAr': 'الأحد',
        'titleEn': 'Sunday',
        'sections': [
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس',
                'titleEn': 'Pauline',
                'refAr': '1 كورنثوس 12: 1-11',
                'refEn': '1 Corinthians 12:1-11',
                'textAr': 'نص البولس',
                'textEn': 'Pauline text',
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'متى 10:24-33',
                'refEn': 'Matthew 10:24-33',
                'textAr': 'نص الإنجيل',
                'textEn': 'Gospel text',
              },
            ],
          },
        ],
      };
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(bidiFixture)), 200)),
      );
      addTearDown(store.close);
      await tester.pumpWidget(buildHarness(
        store: store,
        dateIso: '2026-11-22',
        fixedNow: CairoTime.at(2026, 11, 8, 12 * 60).toUtc(),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('1 كورنثوس \u206612: 1-11\u2069'), findsOneWidget);
      expect(find.text('متى \u206610:24-33\u2069'), findsOneWidget);
    });

    testWidgets('passages are selectable and per-passage copy works cleanly across widths and locales (#121)',
        (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final copyFixture = {
        'date': '2026-11-22',
        'coptic': '١٣ هاتور ١٧٤٣',
        'titleAr': 'الأحد',
        'titleEn': 'Sunday',
        'sections': [
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس',
                'titleEn': 'Pauline Epistle',
                'refAr': '1 كورنثوس 12: 1-11',
                'refEn': '1 Corinthians 12:1-11',
                'textAr': 'نص البولس الأول',
                'textEn': 'First Pauline passage',
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'متى 10:24-33',
                'refEn': 'Matthew 10:24-33',
                'textAr': 'نص الإنجيل المبارك',
                'textEn': 'Blessed Gospel text',
              },
            ],
          },
        ],
      };

      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;

      for (final width in [320.0, 390.0, 1400.0]) {
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          copied.clear();
          tester.view.physicalSize = Size(width, 900);

          final store = ReadingsStore(
            baseUrl: 'https://hosting.example',
            katamerosApiBase: 'https://katameros.example/readings/gregorian',
            client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(copyFixture)), 200)),
          );
          addTearDown(store.close);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            buildHarness(
              store: store,
              dateIso: '2026-11-22',
              fixedNow: CairoTime.at(2026, 11, 8, 12 * 60).toUtc(),
              locale: locale,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(SelectionArea), findsWidgets);
          expect(find.byKey(const Key('copyPassage_liturgy_0')), findsNothing);
          final passageCard = find.byKey(const Key('readingPassage_liturgy_0'));
          expect(passageCard, findsOneWidget);
          await Scrollable.ensureVisible(tester.element(passageCard), alignment: 0.5);
          await tester.pumpAndSettle();
          await tester.longPress(passageCard);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('passageMenuCopy')));
          await tester.pumpAndSettle();

          expect(copied, hasLength(1));
          expect(copied.single, contains('https://maximos-domadios-church.web.app/readings/2026-11-22?tab=katameros'));
          if (locale.languageCode == 'ar') {
            expect(copied.single, contains('نص البولس الأول'));
            expect(find.text('تم النسخ'), findsOneWidget);
          } else {
            expect(copied.single, contains('1 Corinthians 12:1-11'));
            expect(find.text('Copied'), findsOneWidget);
          }
          expect(tester.takeException(), isNull, reason: 'overflow at width=$width lang=${locale.languageCode}');
        }
      }
    });

    testWidgets('failed passage copy shows passageCopyFailed rather than linkCopyFailed', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard_error', message: 'denied');
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final fixture = {
        'date': '2026-11-22',
        'coptic': '١٣ هاتور ١٧٤٣',
        'titleAr': 'الأحد',
        'titleEn': 'Sunday',
        'sections': [
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس',
                'titleEn': 'Pauline Epistle',
                'refAr': '1 كورنثوس 12: 1-11',
                'refEn': '1 Corinthians 12:1-11',
                'textAr': 'نص البولس الأول',
                'textEn': 'First Pauline passage',
              },
            ],
          },
        ],
      };

      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(fixture)), 200)),
      );
      addTearDown(store.close);

      await tester.pumpWidget(
        buildHarness(
          store: store,
          dateIso: '2026-11-22',
          fixedNow: CairoTime.at(2026, 11, 8, 12 * 60).toUtc(),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final passageCard = find.byKey(const Key('readingPassage_liturgy_0'));
      await Scrollable.ensureVisible(tester.element(passageCard), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.longPress(passageCard);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('passageMenuCopy')));
      await tester.pumpAndSettle();

      expect(find.text('تعذّر النسخ تلقائيًا. يمكنك تحديد النص ونسخه يدويًا.'), findsOneWidget);
      expect(find.textContaining('رابط'), findsNothing);
    });

    testWidgets('sharing while loading a new date does not leak the prior date feast title', (tester) async {
      final sharedCalls = <({String title, String text, String? url})>[];
      debugNativeShare = ({required String title, required String text, String? url}) async {
        sharedCalls.add((title: title, text: text, url: url));
        return ShareOutcome.shared;
      };
      addTearDown(() => debugNativeShare = null);

      final pendingSecondDay = Completer<http.Response>();
      final day1Fixture = {
        'date': '2026-11-22',
        'coptic': '١٣ هاتور ١٧٤٣',
        'titleAr': 'عيد تجلي الرب',
        'titleEn': 'Feast of the Transfiguration',
        'sections': [
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'متى 17:1-9',
                'refEn': 'Matthew 17:1-9',
                'textAr': 'نص الإنجيل',
                'textEn': 'Gospel text',
              },
            ],
          },
        ],
      };

      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((request) async {
          if (request.url.path.contains('2026-11-22') || request.url.path.contains('22-11-2026')) {
            return http.Response.bytes(utf8.encode(jsonEncode(day1Fixture)), 200);
          }
          return pendingSecondDay.future;
        }),
      );
      addTearDown(store.close);
      addTearDown(() {
        if (!pendingSecondDay.isCompleted) {
          pendingSecondDay.complete(http.Response('Not Found', 404));
        }
      });

      await tester.pumpWidget(
        buildHarness(
          store: store,
          dateIso: '2026-11-22',
          fixedNow: CairoTime.at(2026, 11, 22, 12 * 60).toUtc(),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nextDayButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('shareReadingButton')));
      await tester.pump();

      expect(sharedCalls, hasLength(1));
      expect(sharedCalls.single.title, 'قراءات اليوم');
      expect(sharedCalls.single.text, isNot(contains('عيد تجلي الرب')));
      expect(sharedCalls.single.url, contains('/readings/2026-11-23?tab=katameros'));

      pendingSecondDay.complete(http.Response('Not Found', 404));
      await tester.pumpAndSettle();
    });
  });

  group('PR 7B Readings polish (#112, #113, #109, #114)', () {
    Widget build7BHarness({
      required ReadingsStore store,
      required String dateIso,
      required DateTime fixedNow,
      Locale locale = const Locale('ar'),
      String? initialTab,
      String themeKey = 'goldenHour',
    }) {
      return ProviderScope(
        key: ValueKey('$dateIso-${locale.languageCode}-${fixedNow.microsecondsSinceEpoch}'),
        overrides: [
          installEnvProvider.overrideWithValue(FakeInstallEnv()),
          nowProvider.overrideWithValue(AsyncValue.data(fixedNow)),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          theme: buildTheme(locale, palette: ThemePresets.palettes[themeKey]!, key: themeKey),
          home: Scaffold(
            body: ReadingsPage(
              dateIso: dateIso,
              initialTab: initialTab,
              store: store,
            ),
          ),
        ),
      );
    }

    Map<String, dynamic> fixtureFor(String iso, {String coptic = '11/3/1743'}) => {
          ...sampleFixture,
          'date': iso,
          'coptic': coptic,
        };

    testWidgets('header displays localized weekday + formatDate + CopticDate without raw ISO date (#113)',
        (tester) async {
      final date = DateTime.utc(2026, 11, 20);
      final expectedCopticAr = CopticDate.fromGregorian(date).format(arabic: true);
      final expectedCopticEn = CopticDate.fromGregorian(date).format(arabic: false);
      final fixedNow = CairoTime.at(2026, 11, 20, 12 * 60).toUtc();

      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(fixtureFor('2026-11-20', coptic: '11/3/1743'))),
              200,
            )),
      );
      addTearDown(store.close);

      // Arabic
      await tester.pumpWidget(build7BHarness(store: store, dateIso: '2026-11-20', fixedNow: fixedNow));
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-20'), findsNothing);
      expect(find.textContaining('11/3/1743'), findsNothing);
      expect(find.textContaining(weekdayName(date.weekday, arabic: true)), findsOneWidget);
      expect(find.textContaining(formatDate(date, arabic: true)), findsOneWidget);
      expect(find.textContaining(expectedCopticAr), findsOneWidget);

      // English
      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '2026-11-20',
        fixedNow: fixedNow,
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-20'), findsNothing);
      expect(find.textContaining('11/3/1743'), findsNothing);
      expect(find.textContaining(weekdayName(date.weekday, arabic: false)), findsOneWidget);
      expect(find.textContaining(formatDate(date, arabic: false)), findsOneWidget);
      expect(find.textContaining(expectedCopticEn), findsOneWidget);
    });

    testWidgets('/readings/<tomorrowIso> shows "Tomorrow\'s readings" badge cleanly across widths, locales & themes (#112)',
        (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;

      final fixedNow = CairoTime.at(2026, 11, 20, 12 * 60).toUtc();
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(fixtureFor('2026-11-21'))),
              200,
            )),
      );
      addTearDown(store.close);

      for (final themeKey in const ['goldenHour', 'holyWeek']) {
        for (final width in const [320.0, 400.0, 1400.0]) {
          for (final locale in const [Locale('ar'), Locale('en')]) {
            tester.view.physicalSize = Size(width, 900);
            tester.platformDispatcher.textScaleFactorTestValue = 2.0;

            await tester.pumpWidget(build7BHarness(
              store: store,
              dateIso: '2026-11-21',
              fixedNow: fixedNow,
              locale: locale,
              themeKey: themeKey,
            ));
            await tester.pumpAndSettle();

            final badge = find.byKey(const Key('tomorrowReadingsBadge'));
            expect(badge, findsOneWidget);
            expect(
              find.descendant(
                of: badge,
                matching: find.text(locale.languageCode == 'ar' ? 'قراءات الغد' : "Tomorrow's readings"),
              ),
              findsOneWidget,
            );
            final badgeContainer = tester.widget<Container>(badge);
            final deco = badgeContainer.decoration! as BoxDecoration;
            final label = tester.widget<Text>(find.descendant(of: badge, matching: find.byType(Text)));
            expect(
              contrastRatio(label.style!.color!.toARGB32(), deco.color!.toARGB32()),
              greaterThanOrEqualTo(4.5),
            );
            expect(tester.takeException(), isNull, reason: '$themeKey width=$width lang=${locale.languageCode}');
          }
        }
      }

      // Also visible on Verse tab, hidden on today and past dates.
      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '2026-11-21',
        fixedNow: fixedNow,
        initialTab: 'verse',
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsOneWidget);

      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '2026-11-20',
        fixedNow: fixedNow,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsNothing);
    });

    testWidgets('invalid overflow date /readings/2026-13-45 falls back to today with noindex (#114)', (tester) async {
      final applied = <DocumentHeadSpec>[];
      debugOnRouteMeta = applied.add;
      addTearDown(() => debugOnRouteMeta = null);

      final fixedNow = CairoTime.at(2026, 11, 20, 12 * 60).toUtc();
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(fixtureFor('2026-11-20'))),
              200,
            )),
      );
      addTearDown(store.close);

      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '2026-13-45',
        fixedNow: fixedNow,
      ));
      await tester.pumpAndSettle();

      expect(applied.last.noIndex, isTrue);
      expect(applied.last.canonicalUrl, isNull);
      expect(find.textContaining(formatDate(DateTime.utc(2026, 11, 20), arabic: true)), findsOneWidget);
    });

    testWidgets('offline outside-window date shows network error UI instead of 404 notAvailable (#109)',
        (tester) async {
      final fixedNow = CairoTime.at(2026, 11, 20, 12 * 60).toUtc();
      SharedPreferences.setMockInitialValues({});
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => throw Exception('offline')),
      );
      addTearDown(store.close);

      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '2026-12-25',
        fixedNow: fixedNow,
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
      expect(find.byIcon(Icons.event_busy_rounded), findsNothing);
    });

    testWidgets('pre-Coptic-epoch date /readings/0200-01-01 falls back to today with noindex cleanly', (tester) async {
      final applied = <DocumentHeadSpec>[];
      debugOnRouteMeta = applied.add;
      addTearDown(() => debugOnRouteMeta = null);

      final fixedNow = CairoTime.at(2026, 11, 20, 12 * 60).toUtc();
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(fixtureFor('2026-11-20'))),
              200,
            )),
      );
      addTearDown(store.close);

      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '0200-01-01',
        fixedNow: fixedNow,
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(applied.last.noIndex, isTrue);
      expect(applied.last.canonicalUrl, isNull);
      expect(find.textContaining(formatDate(DateTime.utc(2026, 11, 20), arabic: true)), findsOneWidget);
    });

    testWidgets('long localized header wraps without maxLines clipping at 320px x 2.0x text scale', (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 900);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;

      final fixedNow = CairoTime.at(2026, 9, 23, 12 * 60).toUtc();
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(fixtureFor('2026-09-23'))),
              200,
            )),
      );
      addTearDown(store.close);

      await tester.pumpWidget(build7BHarness(
        store: store,
        dateIso: '2026-09-23',
        fixedNow: fixedNow,
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      final headerText = tester.widget<Text>(find.byKey(const Key('readingsDateHeaderText')));
      expect(headerText.maxLines, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('Centered reading column, RTL section headers, sticky jump bar, and loaders', () {
    testWidgets('at 1400px desktop width, header, jump bar, and Katameros cards center within 800px',
        (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);

      final env = FakeInstallEnv();
      await tester.pumpWidget(buildTestWidget(
        installEnv: env,
        dateIso: '2026-11-08',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      // Header tabs & minimal controls live inside the 800px centered column.
      final katamerosTabRect = tester.getRect(find.byKey(const Key('katamerosTabButton')));
      final verseTabRect = tester.getRect(find.byKey(const Key('verseTabButton')));
      final moreBtnRect = tester.getRect(find.byKey(const Key('readingsMoreMenuButton')));
      final minLeft = (1400 - kReadingsMaxWidth) / 2 - 2;
      final maxRight = 1400 - (1400 - kReadingsMaxWidth) / 2 + 2;
      for (final rect in [katamerosTabRect, verseTabRect, moreBtnRect]) {
        expect(rect.left, greaterThanOrEqualTo(minLeft));
        expect(rect.right, lessThanOrEqualTo(maxRight));
      }

      // Jump bar renders and its chips are inside the centered 800px column.
      expect(find.byKey(const Key('readingsJumpBar')), findsOneWidget);
      final firstChip = find.byKey(const ValueKey('jumpChip_section_vespers'));
      expect(firstChip, findsOneWidget);
      final chipRect = tester.getRect(firstChip);
      expect(chipRect.left, greaterThanOrEqualTo((1400 - kReadingsMaxWidth) / 2 - 2));
      expect(chipRect.right, lessThanOrEqualTo(1400 - (1400 - kReadingsMaxWidth) / 2 + 2));

      // Reading cards and section headers are capped at 800px and centered.
      final commemorationRect = tester.getRect(find.byKey(const ValueKey('commemoration_item')));
      expect(commemorationRect.width, closeTo(kReadingsMaxWidth, 1.0));
      expect(commemorationRect.center.dx, closeTo(700.0, 1.0));

      final readingCardRect = tester.getRect(find.byKey(const ValueKey('reading_vespers_0')));
      expect(readingCardRect.width, closeTo(kReadingsMaxWidth, 1.0));
      expect(readingCardRect.center.dx, closeTo(700.0, 1.0));
    });

    testWidgets('_SectionHeaderItem uses ClipRRect and EdgeAccent with BorderDirectional(start: ...)',
        (tester) async {
      final env = FakeInstallEnv();
      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(buildTestWidget(
          installEnv: env,
          dateIso: '2026-11-08',
          locale: locale,
        ));
        await tester.pumpAndSettle();

        final sectionHeader = find.byKey(const ValueKey('section_vespers'));
        expect(sectionHeader, findsOneWidget);

        expect(
          find.descendant(of: sectionHeader, matching: find.byType(ClipRRect)),
          findsOneWidget,
        );

        final decoratedBoxes = tester.widgetList<DecoratedBox>(
          find.descendant(of: sectionHeader, matching: find.byType(DecoratedBox)),
        );
        final accentBox = decoratedBoxes.firstWhere(
          (b) => b.decoration is BoxDecoration && (b.decoration as BoxDecoration).border is BorderDirectional,
        );
        final border = (accentBox.decoration as BoxDecoration).border! as BorderDirectional;
        expect(border.start.width, 3);
        expect(border.end, BorderSide.none);
      }
    });

    testWidgets('tapping a jump bar chip scrolls the matching liturgical reading into view',
        (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(400, 600);

      final longParagraph = List.filled(18, 'نص طويل لقراءة القطمارس اليومي من الكتاب المقدس.').join(' ');
      final longFixture = {
        ...sampleFixture,
        'sections': [
          {
            'key': 'vespers',
            'titleAr': 'العشية',
            'titleEn': 'Vespers',
            'readings': [
              {
                'kind': 'psalm',
                'titleAr': 'المزمور',
                'titleEn': 'Psalm',
                'refAr': 'مزامير 144:5,7',
                'refEn': 'Psalms 144:5,7',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'لوقا 7:36-50',
                'refEn': 'Luke 7:36-50',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
            ],
          },
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس',
                'titleEn': 'Pauline Epistle',
                'refAr': 'رومية 3:1-31',
                'refEn': 'Romans 3:1-31',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'يوحنا 15:1-12',
                'refEn': 'John 15:1-12',
                'textAr': 'أنا الكرمة الحقيقية وأبي الكرام.',
                'textEn': 'I am the true vine.',
              },
            ],
          },
        ],
      };

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(longFixture),
      });

      final env = FakeInstallEnv();
      await tester.pumpWidget(buildTestWidget(
        installEnv: env,
        dateIso: '2026-11-08',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Tap the Liturgy Gospel jump chip (reading_liturgy_1).
      final gospelChip = find.byKey(const ValueKey('jumpChip_reading_liturgy_1'));
      expect(gospelChip, findsOneWidget);
      await tester.ensureVisible(gospelChip);
      await tester.pumpAndSettle();
      await tester.tap(gospelChip);
      await tester.pumpAndSettle();

      // Target Gospel card is now mounted and scrolled into view.
      final gospelCard = find.byKey(const ValueKey('reading_liturgy_1'));
      expect(gospelCard, findsOneWidget);
      final rect = tester.getRect(gospelCard);
      expect(rect.top, lessThan(600));
      expect(rect.bottom, greaterThan(0));
    });

    testWidgets('Katameros loading state renders width-constrained SkeletonList instead of bare spinner',
        (tester) async {
      final pending = Completer<http.Response>();
      SharedPreferences.setMockInitialValues({});
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) => pending.future),
      );
      addTearDown(store.close);
      addTearDown(() {
        if (!pending.isCompleted) pending.complete(http.Response('Not Found', 404));
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [installEnvProvider.overrideWithValue(FakeInstallEnv())],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(
              body: ReadingsPage(dateIso: '2026-12-25', store: store),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SkeletonList'), findsOneWidget);

      pending.complete(http.Response('Not Found', 404));
      await tester.pumpAndSettle();
    });

    test('readings_page.dart has zero inline isAr ? ... : ... UI copy ternaries', () {
      final source = File('lib/ui/pages/readings_page.dart').readAsStringSync();
      expect(RegExp(r'\bisAr\s*\?').allMatches(source), isEmpty);
    });

    testWidgets(
        'empty section followed by duplicate liturgy sections mounts without duplicate GlobalKey errors',
        (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 2000);

      final duplicateLiturgyFixture = {
        ...sampleFixture,
        'sections': [
          {
            'key': 'liturgy',
            'titleAr': 'قداس فارغ',
            'titleEn': 'Empty Liturgy',
            'readings': <Map<String, dynamic>>[],
          },
          {
            'key': 'liturgy',
            'titleAr': 'القداس الأول',
            'titleEn': 'First Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس ١',
                'titleEn': 'Pauline 1',
                'refAr': 'رومية 1:1',
                'refEn': 'Romans 1:1',
                'textAr': 'نص البولس الأول',
                'textEn': 'First Pauline',
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل ١',
                'titleEn': 'Gospel 1',
                'refAr': 'يوحنا 1:1',
                'refEn': 'John 1:1',
                'textAr': 'نص الإنجيل الأول',
                'textEn': 'First Gospel',
              },
            ],
          },
          {
            'key': 'liturgy',
            'titleAr': 'القداس الثاني',
            'titleEn': 'Second Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس ٢',
                'titleEn': 'Pauline 2',
                'refAr': 'رومية 2:1',
                'refEn': 'Romans 2:1',
                'textAr': 'نص البولس الثاني',
                'textEn': 'Second Pauline',
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل ٢',
                'titleEn': 'Gospel 2',
                'refAr': 'يوحنا 2:1',
                'refEn': 'John 2:1',
                'textAr': 'نص الإنجيل الثاني',
                'textEn': 'Second Gospel',
              },
            ],
          },
        ],
      };

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(duplicateLiturgyFixture),
      });

      final env = FakeInstallEnv();
      await tester.pumpWidget(buildTestWidget(
        installEnv: env,
        dateIso: '2026-11-08',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('jumpChip_section_liturgy')), findsOneWidget);
      expect(find.byKey(const ValueKey('jumpChip_section_liturgy_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('jumpChip_reading_liturgy_0')), findsOneWidget);
      expect(find.byKey(const ValueKey('jumpChip_reading_liturgy_1_0')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('jumpChip_reading_liturgy_1_0')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Evening liturgical rollover alignment', () {
    testWidgets('after 18:00 rollover, active liturgical day hides tomorrow badge and Today jumps to it',
        (tester) async {
      final eveningNow = CairoTime.at(2026, 11, 4, 19 * 60).toUtc(); // liturgical day = 2026-11-05
      final store = _makeRolloverReadingsStore();
      addTearDown(store.close);

      // Active liturgical day (2026-11-05): neither tomorrow badge nor Today action shown.
      await tester.pumpWidget(_buildRolloverReadingsHarness(
        store: store,
        dateIso: '2026-11-05',
        nowStream: Stream.value(eveningNow),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsNothing);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsNothing);

      // Next liturgical day (2026-11-06): tomorrow badge and Today pill shown.
      await tester.pumpWidget(_buildRolloverReadingsHarness(
        store: store,
        dateIso: '2026-11-06',
        nowStream: Stream.value(eveningNow),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsOneWidget);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsOneWidget);

      // Ended civil day (2026-11-04): no tomorrow badge, Today pill jumps to 2026-11-05.
      await tester.pumpWidget(_buildRolloverReadingsHarness(
        store: store,
        dateIso: '2026-11-04',
        nowStream: Stream.value(eveningNow),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsNothing);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('readingsHeaderTodayButton')));
      await tester.pumpAndSettle();
      expect(find.text('Readings 2026-11-05'), findsOneWidget);
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsNothing);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsNothing);
    });

    testWidgets('crossing 18:00 rollover while ReadingsPage stays open updates badge and Today button',
        (tester) async {
      final nowController = StreamController<DateTime>();
      addTearDown(nowController.close);
      nowController.add(CairoTime.at(2026, 11, 4, 17 * 60 + 59).toUtc());

      final store = _makeRolloverReadingsStore();
      addTearDown(store.close);

      await tester.pumpWidget(_buildRolloverReadingsHarness(
        store: store,
        dateIso: '2026-11-05',
        nowStream: nowController.stream,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsOneWidget);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsOneWidget);

      nowController.add(CairoTime.at(2026, 11, 4, 18 * 60 + 1).toUtc());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tomorrowReadingsBadge')), findsNothing);
      expect(find.byKey(const Key('readingsHeaderTodayButton')), findsNothing);
    });
  });

  group('Route history replacement', () {
    testWidgets('tab switches replace history while date changes push history', (tester) async {
      final navUpdates = _recordReadingsNavUpdates();
      final router = GoRouter(
        initialLocation: '/readings/2026-11-08?lang=en',
        routes: [
          GoRoute(
            path: '/readings/:date',
            builder: (context, state) => Scaffold(
              body: ReadingsPage(
                dateIso: state.pathParameters['date'] ?? '',
                initialTab: state.uri.queryParameters['tab'],
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [installEnvProvider.overrideWithValue(FakeInstallEnv())],
          child: MaterialApp.router(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      navUpdates.clear();

      await tester.tap(find.byKey(const Key('verseTabButton')));
      await tester.pumpAndSettle();
      expect(navUpdates, [(uri: '/readings/2026-11-08?lang=en&tab=verse', replace: true)]);

      await tester.tap(find.byKey(const Key('katamerosTabButton')));
      await tester.pumpAndSettle();
      expect(navUpdates.length, 2);
      expect(navUpdates.last, (uri: '/readings/2026-11-08?lang=en&tab=katameros', replace: true));

      await tester.tap(find.byKey(const Key('prevDayButton')));
      await tester.pumpAndSettle();
      expect(navUpdates.length, 3);
      expect(navUpdates.last, (uri: '/readings/2026-11-07?lang=en&tab=katameros', replace: false));
    });

    testWidgets(
      'revisiting /readings/:date under the same ProviderScope serves from shared _memoryCache with 0 HTTP calls and 0 SharedPreferences decodes (ADR-167)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        var httpCalls = 0;
        var cacheDecodes = 0;
        final sharedStore = ReadingsStore(
          baseUrl: 'https://hosting.example',
          onCacheDecode: (_) => cacheDecodes++,
          client: MockClient((req) async {
            httpCalls++;
            return http.Response.bytes(utf8.encode(jsonEncode(sampleFixture)), 200);
          }),
        );
        addTearDown(sharedStore.close);

        final router = GoRouter(
          initialLocation: '/readings/2026-11-08',
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, _) => const Scaffold(body: Center(child: Text('Home Screen'))),
            ),
            GoRoute(
              path: '/readings/:date',
              builder: (_, state) => Scaffold(
                body: ReadingsPage(dateIso: state.pathParameters['date']!),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(FakeInstallEnv()),
              readingsStoreProvider.overrideWithValue(sharedStore),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('ar')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('تذكار الأعياد الثلاثة السيدية'), findsOneWidget);
        expect(httpCalls, 1);
        expect(cacheDecodes, 0);

        // Navigate away to dispose ReadingsPage; shared store must stay open and keep _memoryCache.
        router.go('/home');
        await tester.pumpAndSettle();
        expect(find.text('Home Screen'), findsOneWidget);
        expect(find.byType(ReadingsPage), findsNothing);

        // Revisit the same date: must hit _memoryCache with 0 HTTP calls and 0 SharedPreferences JSON decodes.
        router.go('/readings/2026-11-08');
        await tester.pumpAndSettle();
        expect(find.text('تذكار الأعياد الثلاثة السيدية'), findsOneWidget);
        expect(httpCalls, 1);
        expect(cacheDecodes, 0);
      },
    );
  });

  group('Multi-passage bidi refs, Arabic fallback RTL, and jump bar scroll sync (ADR-170)', () {
    testWidgets('Katameros card in English mode applies TextDirection.rtl to Arabic fallback fields and isolates multi-passage Arabic refs',
        (tester) async {
      final fallbackFixture = {
        ...sampleFixture,
        'sections': [
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس',
                'titleEn': 'Pauline Epistle',
                'refAr': '1 كورنثوس 12: 1-11; 2 كورنثوس 4: 6-10',
                'refEn': '',
                'introAr': 'فصل من رسالة معلمنا بولس',
                'introEn': '',
                'textAr': 'وَأَمَّا مِنْ جِهَةِ الْمَوَاهِبِ الرُّوحِيَّةِ أَيُّهَا الإِخْوَةُ.',
                'textEn': '',
                'conclusionAr': 'نعمة الله الآب',
                'conclusionEn': '',
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'يوحنا 15:1-12',
                'refEn': 'John 15:1-12',
                'introAr': 'مقدمة عربية',
                'introEn': 'English intro',
                'textAr': 'نص عربي',
                'textEn': 'English gospel passage.',
                'conclusionAr': 'خاتمة عربية',
                'conclusionEn': 'English conclusion',
              },
            ],
          },
        ],
      };

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(fallbackFixture),
      });

      await tester.pumpWidget(buildTestWidget(
        installEnv: FakeInstallEnv(),
        dateIso: '2026-11-08',
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      const expectedFormattedRef = '1 كورنثوس \u206612: 1-11\u2069; 2 كورنثوس \u20664: 6-10\u2069';
      expect(tester.widget<Text>(find.text(expectedFormattedRef)).textDirection, TextDirection.rtl);
      expect(tester.widget<Text>(find.text('فصل من رسالة معلمنا بولس')).textDirection, TextDirection.rtl);
      expect(
        tester.widget<Text>(find.text('وَأَمَّا مِنْ جِهَةِ الْمَوَاهِبِ الرُّوحِيَّةِ أَيُّهَا الإِخْوَةُ.')).textDirection,
        TextDirection.rtl,
      );
      expect(tester.widget<Text>(find.text('نعمة الله الآب')).textDirection, TextDirection.rtl);

      // English-populated passage remains LTR.
      expect(tester.widget<Text>(find.text('John 15:1-12')).textDirection, TextDirection.ltr);
      expect(tester.widget<Text>(find.text('English intro')).textDirection, TextDirection.ltr);
      expect(tester.widget<Text>(find.text('English gospel passage.')).textDirection, TextDirection.ltr);
      expect(tester.widget<Text>(find.text('English conclusion')).textDirection, TextDirection.ltr);
    });

    testWidgets('Daily Verse tab in English mode uses disp.rtl for Arabic fallback text and bidi reference',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(FakeInstallEnv()),
            dailyVersesProvider.overrideWith(
              (ref) async => const [
                Verse(
                  textAr: 'الرَّبُّ رَاعِيَّ فَلَا يُعْوِزُنِي شَيْءٌ.',
                  refAr: '1 كورنثوس 12: 1-11; مزامير 23:1',
                  textEn: '',
                  refEn: '',
                ),
              ],
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(
              body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const expectedRef = '1 كورنثوس \u206612: 1-11\u2069; مزامير \u206623:1\u2069';
      expect(
        tester.widget<Text>(find.text('الرَّبُّ رَاعِيَّ فَلَا يُعْوِزُنِي شَيْءٌ.')).textDirection,
        TextDirection.rtl,
      );
      expect(tester.widget<Text>(find.text(expectedRef)).textDirection, TextDirection.rtl);
    });

    testWidgets('manual vertical scroll updates active jump bar chip and preserves chip-tap navigation',
        (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(400, 600);

      final longParagraph = List.filled(20, 'نص طويل لقراءة القطمارس اليومي من الكتاب المقدس.').join(' ');
      final longFixture = {
        ...sampleFixture,
        'sections': [
          {
            'key': 'vespers',
            'titleAr': 'العشية',
            'titleEn': 'Vespers',
            'readings': [
              {
                'kind': 'psalm',
                'titleAr': 'المزمور',
                'titleEn': 'Psalm',
                'refAr': 'مزامير 144:5,7',
                'refEn': 'Psalms 144:5,7',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'لوقا 7:36-50',
                'refEn': 'Luke 7:36-50',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
            ],
          },
          {
            'key': 'liturgy',
            'titleAr': 'القداس',
            'titleEn': 'Liturgy',
            'readings': [
              {
                'kind': 'pauline',
                'titleAr': 'البولس',
                'titleEn': 'Pauline Epistle',
                'refAr': 'رومية 3:1-31',
                'refEn': 'Romans 3:1-31',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'يوحنا 15:1-12',
                'refEn': 'John 15:1-12',
                'textAr': longParagraph,
                'textEn': longParagraph,
              },
            ],
          },
        ],
      };

      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(longFixture),
      });

      await tester.pumpWidget(buildTestWidget(
        installEnv: FakeInstallEnv(),
        dateIso: '2026-11-08',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      bool isChipSelected(String id) {
        final chip = find.byKey(ValueKey('jumpChip_$id'));
        final mat = tester.widget<Material>(
          find.ancestor(of: chip, matching: find.byType(Material)).first,
        );
        final pal = Theme.of(tester.element(chip)).extension<OccasionColors>()!;
        return mat.color == pal.primary;
      }

      // Initially Vespers is selected.
      expect(isChipSelected('section_vespers'), isTrue);
      expect(isChipSelected('reading_liturgy_1'), isFalse);

      // Manually scroll down until the Liturgy Gospel card reaches near the top.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('reading_liturgy_1')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -350));
      await tester.pumpAndSettle();

      expect(isChipSelected('reading_liturgy_1'), isTrue);
      expect(isChipSelected('section_vespers'), isFalse);

      // Tap Vespers chip -> jumps back to top and keeps Vespers active.
      final vespersChip = find.byKey(const ValueKey('jumpChip_section_vespers'));
      await tester.ensureVisible(vespersChip);
      await tester.pumpAndSettle();
      await tester.tap(vespersChip);
      await tester.pumpAndSettle();

      expect(isChipSelected('section_vespers'), isTrue);
    });
  });

  group('WCAG 2.2 semantics, 200% scaling, and 48dp touch targets (ADR-171)', () {
    testWidgets('tab bar and tabs expose tabBar/tab roles and toggle selected state', (tester) async {
      final sem = tester.ensureSemantics();
      try {
        await tester.pumpWidget(buildTestWidget(
          installEnv: FakeInstallEnv(),
          dateIso: '2026-11-08',
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        final tabBarFinder = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.role == SemanticsRole.tabBar,
        );
        expect(tabBarFinder, findsOneWidget);
        expect(
          tester.getSemantics(tabBarFinder).getSemanticsData().role,
          SemanticsRole.tabBar,
        );

        final katamerosTab = find.byKey(const Key('katamerosTabButton'));
        final verseTab = find.byKey(const Key('verseTabButton'));

        var katData = tester.getSemantics(katamerosTab).getSemanticsData();
        var verseData = tester.getSemantics(verseTab).getSemanticsData();
        expect(katData.role, SemanticsRole.tab);
        expect(katData.flagsCollection.isButton, isTrue);
        expect(katData.flagsCollection.isSelected, Tristate.isTrue);
        expect(verseData.role, SemanticsRole.tab);
        expect(verseData.flagsCollection.isButton, isTrue);
        expect(verseData.flagsCollection.isSelected, Tristate.isFalse);

        await tester.tap(verseTab);
        await tester.pumpAndSettle();

        katData = tester.getSemantics(katamerosTab).getSemanticsData();
        verseData = tester.getSemantics(verseTab).getSemanticsData();
        expect(katData.flagsCollection.isSelected, Tristate.isFalse);
        expect(verseData.flagsCollection.isSelected, Tristate.isTrue);
      } finally {
        sem.dispose();
      }
    });

    testWidgets('jump bar chips expose button and selected semantics and toggle on tap', (tester) async {
      final sem = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildTestWidget(
          installEnv: FakeInstallEnv(),
          dateIso: '2026-11-08',
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        final firstChip = find.byKey(const ValueKey('jumpChip_section_vespers'));
        final secondChip = find.byKey(const ValueKey('jumpChip_reading_liturgy_0'));

        var firstData = tester.getSemantics(firstChip).getSemanticsData();
        var secondData = tester.getSemantics(secondChip).getSemanticsData();
        expect(firstData.flagsCollection.isButton, isTrue);
        expect(firstData.flagsCollection.isSelected, Tristate.isTrue);
        expect(secondData.flagsCollection.isButton, isTrue);
        expect(secondData.flagsCollection.isSelected, Tristate.isFalse);

        await tester.tap(secondChip);
        await tester.pumpAndSettle();

        firstData = tester.getSemantics(firstChip).getSemanticsData();
        secondData = tester.getSemantics(secondChip).getSemanticsData();
        expect(firstData.flagsCollection.isSelected, Tristate.isFalse);
        expect(secondData.flagsCollection.isSelected, Tristate.isTrue);
      } finally {
        sem.dispose();
      }
    });

    testWidgets('date header, commemoration, section headers, and passage titles expose header semantics',
        (tester) async {
      final sem = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(800, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildTestWidget(
          installEnv: FakeInstallEnv(),
          dateIso: '2026-11-08',
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        expect(
          tester.getSemantics(find.byKey(const Key('readingsDateHeaderText'))).getSemanticsData().flagsCollection.isHeader,
          isTrue,
        );
        expect(
          tester.getSemantics(find.text('Feast of the Three Major Feasts')).getSemanticsData().flagsCollection.isHeader,
          isTrue,
        );
        expect(
          tester
              .getSemantics(
                find.descendant(
                  of: find.byKey(const ValueKey('section_vespers')),
                  matching: find.text('Vespers'),
                ),
              )
              .getSemanticsData()
              .flagsCollection
              .isHeader,
          isTrue,
        );
        expect(
          tester.getSemantics(find.text('Psalm').first).getSemanticsData().flagsCollection.isHeader,
          isTrue,
        );
      } finally {
        sem.dispose();
      }
    });

    for (final lang in const ['ar', 'en']) {
      testWidgets('fontSizeReset exposes button role, enabled state, and localized label ($lang)', (tester) async {
        final sem = tester.ensureSemantics();
        try {
          await tester.pumpWidget(buildTestWidget(
            installEnv: FakeInstallEnv(),
            dateIso: '2026-11-08',
            locale: Locale(lang),
          ));
          await tester.pumpAndSettle();

          final expectedPrefix = lang == 'ar' ? 'إعادة ضبط حجم الخط' : 'Reset text size';
          final resetFinder = find.byKey(const Key('fontSizeReset'));

          var resetData = tester.getSemantics(resetFinder).getSemanticsData();
          expect(resetData.flagsCollection.isButton, isTrue);
          expect(resetData.flagsCollection.isEnabled, Tristate.isFalse);
          expect(resetData.label, '$expectedPrefix 100%');

          await tester.tap(find.byKey(const Key('fontSizePlus')));
          await tester.pumpAndSettle();

          resetData = tester.getSemantics(resetFinder).getSemanticsData();
          expect(resetData.flagsCollection.isButton, isTrue);
          expect(resetData.flagsCollection.isEnabled, Tristate.isTrue);
          expect(resetData.label, '$expectedPrefix 115%');

          await tester.tap(resetFinder);
          await tester.pumpAndSettle();

          resetData = tester.getSemantics(resetFinder).getSemanticsData();
          expect(resetData.flagsCollection.isEnabled, Tristate.isFalse);
          expect(resetData.label, '$expectedPrefix 100%');
        } finally {
          sem.dispose();
        }
      });
    }

    testWidgets('loading, error, invalid-date, and verse loading/empty states expose liveRegion semantics',
        (tester) async {
      final sem = tester.ensureSemantics();
      try {
        // 1. Katameros loading state
        final pending = Completer<http.Response>();
        final loadingStore = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          client: MockClient((_) => pending.future),
        );
        addTearDown(loadingStore.close);

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('live-region-katameros'),
            overrides: [
              installEnvProvider.overrideWithValue(FakeInstallEnv()),
              nowProvider.overrideWith((ref) => Stream.value(DateTime.utc(2026, 11, 8, 10))),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('en')),
              home: Scaffold(body: ReadingsPage(dateIso: '2026-12-25', store: loadingStore)),
            ),
          ),
        );
        await tester.pump();

        final skeletonFinder = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SkeletonList');
        final loadingData = tester.getSemantics(skeletonFinder).getSemanticsData();
        expect(loadingData.flagsCollection.isLiveRegion, isTrue);
        expect(loadingData.label, contains('Loading readings'));

        // 2. Katameros error state (complete pending with 404 -> notAvailable)
        pending.complete(http.Response('Not Found', 404));
        await tester.pumpAndSettle();

        final errorTextFinder = find.text('Readings for this date are not available right now.');
        expect(errorTextFinder, findsOneWidget);
        expect(tester.getSemantics(errorTextFinder).getSemanticsData().flagsCollection.isLiveRegion, isTrue);

        // 3. Invalid-date state
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('live-region-invalid-date'),
            overrides: [
              installEnvProvider.overrideWithValue(FakeInstallEnv()),
              nowProvider.overrideWith((ref) => Stream.value(DateTime.utc(2026, 11, 8, 10))),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('en')),
              home: Scaffold(body: ReadingsPage(dateIso: 'not-a-date', store: loadingStore)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final invalidNotice = find.byKey(const Key('readingsInvalidDateNotice'));
        expect(invalidNotice, findsOneWidget);
        expect(tester.getSemantics(invalidNotice).getSemanticsData().flagsCollection.isLiveRegion, isTrue);

        // 4. Verse loading state
        final verseCompleter = Completer<List<Verse>>();
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('live-region-verse'),
            overrides: [
              installEnvProvider.overrideWithValue(FakeInstallEnv()),
              nowProvider.overrideWith((ref) => Stream.value(DateTime.utc(2026, 11, 8, 10))),
              dailyVersesProvider.overrideWith((ref) => verseCompleter.future),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('en')),
              home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', initialTab: 'verse', store: loadingStore)),
            ),
          ),
        );
        await tester.pump();

        final verseLoadingNode = tester.getSemantics(find.byType(CircularProgressIndicator)).getSemanticsData();
        expect(verseLoadingNode.flagsCollection.isLiveRegion, isTrue);
        expect(verseLoadingNode.label, contains('Loading readings'));

        // 5. Verse empty state
        verseCompleter.complete(const <Verse>[]);
        await tester.pumpAndSettle();

        final emptyVerseFinder = find.text('No verse available for this day');
        expect(emptyVerseFinder, findsOneWidget);
        expect(tester.getSemantics(emptyVerseFinder).getSemanticsData().flagsCollection.isLiveRegion, isTrue);
      } finally {
        sem.dispose();
      }
    });

    testWidgets('all header and jump-bar controls meet 48dp touch targets and androidTapTargetGuideline',
        (tester) async {
      final sem = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Use a non-today date and 1.15x reader scale so both Today button and fontSizeReset are active.
        final env = FakeInstallEnv(storage: {
          readingFontScaleStorageKey: {'scale': 1.15},
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(env),
              nowProvider.overrideWith((ref) => Stream.value(DateTime.utc(2026, 11, 10, 10))),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('en')),
              home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final key in const [
          Key('prevDayButton'),
          Key('pickReadingsDateButton'),
          Key('nextDayButton'),
          Key('readingsHeaderTodayButton'),
          Key('katamerosTabButton'),
          Key('verseTabButton'),
          Key('fontSizeMinus'),
          Key('fontSizeReset'),
          Key('fontSizePlus'),
          Key('readingDarkModeToggle'),
          Key('readingsMoreMenuButton'),
        ]) {
          final size = tester.getSize(find.byKey(key));
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$key width=${size.width}');
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$key height=${size.height}');
        }

        for (final chipKey in const [
          ValueKey('jumpChip_section_vespers'),
          ValueKey('jumpChip_reading_liturgy_0'),
        ]) {
          final size = tester.getSize(find.byKey(chipKey));
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$chipKey width=${size.width}');
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$chipKey height=${size.height}');
        }

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        // Verify all actions inside the «⋯» menu also meet 48dp touch target height.
        await tester.tap(find.byKey(const Key('readingsMoreMenuButton')));
        await tester.pumpAndSettle();
        for (final menuKey in const [
          Key('readingSpacingToggle'),
          Key('readingsCollapseAllButton'),
          Key('shareReadingButton'),
          Key('readingsWhatsappShare'),
        ]) {
          final size = tester.getSize(find.byKey(menuKey));
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$menuKey height=${size.height}');
        }
      } finally {
        sem.dispose();
      }
    });

    testWidgets('header and jump bar clamp OS text scaling at 2.0x when OS scale exceeds 200%', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(buildTestWidget(
        installEnv: FakeInstallEnv(),
        dateIso: '2026-11-08',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final headerScale = MediaQuery.textScalerOf(tester.element(find.byKey(const Key('fontSizeControl')))).scale(16) / 16;
      final jumpScale = MediaQuery.textScalerOf(tester.element(find.byKey(const Key('readingsJumpBar')))).scale(16) / 16;
      expect(headerScale, closeTo(2.0, 0.01));
      expect(jumpScale, closeTo(2.0, 0.01));
    });

    testWidgets('displays Epiphany Paramoun fast badge on 2027-01-18 instead of non-fasting', (tester) async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2027-01-18': jsonEncode({
          ...sampleFixture,
          'date': '2027-01-18',
          'coptic': '10/5/1743',
          'titleAr': 'برمون عيد الغطاس المجيد',
          'titleEn': 'Epiphany Paramoun',
        }),
      });
      await tester.pumpWidget(buildTestWidget(
        installEnv: FakeInstallEnv(),
        dateIso: '2027-01-18',
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final badgeAr = tester.widget<Text>(find.byKey(const Key('readingsFastingStatus')));
      expect(badgeAr.data, 'برمون عيد الغطاس المجيد');
      expect(badgeAr.style?.fontWeight, FontWeight.w700);

      await tester.pumpWidget(buildTestWidget(
        installEnv: FakeInstallEnv(),
        dateIso: '2027-01-18',
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      final badgeEn = tester.widget<Text>(find.byKey(const Key('readingsFastingStatus')));
      expect(badgeEn.data, 'Epiphany Paramoun');
      expect(badgeEn.style?.fontWeight, FontWeight.w700);
    });
  });

  group('Offline 7-day readiness status badge', () {
    testWidgets('shows Arabic badge with Western numerals + BiDi isolation and updates reactively after prefetch',
        (tester) async {
      final fixedNow = CairoTime.at(2026, 11, 8, 10 * 60).toUtc();
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-11-08': jsonEncode(sampleFixture),
      });
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        client: MockClient((req) async {
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(
            utf8.encode(jsonEncode({...sampleFixture, 'date': iso})),
            200,
          );
        }),
      );
      addTearDown(store.close);

      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(FakeInstallEnv()),
          nowProvider.overrideWith((_) => Stream.value(fixedNow)),
          readingsStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('readingsOfflineStatusBadge')), findsOneWidget);
      final initialText = tester.widget<Text>(find.byKey(const Key('readingsOfflineStatusText')));
      expect(initialText.data, 'محفوظ بدون إنترنت \u20661/7\u2069');
      expect(initialText.style?.fontSize, greaterThanOrEqualTo(12.0));

      // Trigger 7-day foreground prefetch -> badge updates reactively to 7/7.
      expect(await store.prefetchForegroundWindow(todayCairo: fixedNow), isTrue);
      await tester.pumpAndSettle();

      final updatedText = tester.widget<Text>(find.byKey(const Key('readingsOfflineStatusText')));
      expect(updatedText.data, 'محفوظ بدون إنترنت \u20667/7\u2069');

      // Check WCAG AA contrast in light mode and local dark reading mode.
      final lightBadge = tester.widget<Container>(find.byKey(const Key('readingsOfflineStatusBadge')));
      final lightBg = (lightBadge.decoration as BoxDecoration).color!.toARGB32();
      final lightFg = updatedText.style!.color!.toARGB32();
      expect(contrastRatio(lightFg, lightBg), greaterThanOrEqualTo(4.5));

      container.read(readingDarkModeProvider.notifier).setDark(true);
      await tester.pumpAndSettle();

      final darkBadge = tester.widget<Container>(find.byKey(const Key('readingsOfflineStatusBadge')));
      final darkText = tester.widget<Text>(find.byKey(const Key('readingsOfflineStatusText')));
      final darkBg = (darkBadge.decoration as BoxDecoration).color!.toARGB32();
      final darkFg = darkText.style!.color!.toARGB32();
      expect(contrastRatio(darkFg, darkBg), greaterThanOrEqualTo(4.5));
    });

    testWidgets('offline status badge renders without overflow at 320/400/1400 px in Arabic RTL at 2.0x text scale',
        (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;

      final fixedNow = CairoTime.at(2026, 11, 8, 10 * 60).toUtc();
      SharedPreferences.setMockInitialValues({
        for (var i = 0; i < 7; i++)
          '${ReadingsStore.prefix}2026-11-${(8 + i).toString().padLeft(2, '0')}': jsonEncode(sampleFixture),
      });

      for (final width in [320.0, 400.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              installEnvProvider.overrideWithValue(FakeInstallEnv()),
              nowProvider.overrideWith((_) => Stream.value(fixedNow)),
            ],
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('ar')),
              home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'width=$width');
        expect(find.byKey(const Key('readingsOfflineStatusBadge')), findsOneWidget, reason: 'width=$width');
        final badgeText = tester.widget<Text>(find.byKey(const Key('readingsOfflineStatusText')));
        expect(badgeText.data, contains('\u20667/7\u2069'), reason: 'width=$width');
      }
    });
  });

  group('ReadingsPage._loadReadings error reporting hardening', () {
    tearDown(() => ErrorReporting.debugSink = null);

    testWidgets('reports unexpected non-connectivity exception with source page', (tester) async {
      final events = <({Object error, Map<String, String> tags})>[];
      ErrorReporting.debugSink = (e, _, tags) => events.add((error: e, tags: Map<String, String>.from(tags)));

      final store = _ThrowingFetchReadingsStore(StateError('unexpected storage corruption'));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [installEnvProvider.overrideWithValue(FakeInstallEnv())],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', store: store)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(events, hasLength(1));
      expect(events.single.tags, {'section': 'content:readings', 'source': 'page'});
      expect(events.single.error, isA<StateError>());
      expect(find.text(readingsPageStrings['readingsNetworkError']![0]), findsOneWidget);
    });

    testWidgets('suppresses connectivity exceptions and does not double-report ReadingsNetworkError', (tester) async {
      final events = <Map<String, String>>[];
      ErrorReporting.debugSink = (_, _, tags) => events.add(Map<String, String>.from(tags));

      final connStore = _ThrowingFetchReadingsStore(TimeoutException('slow network'));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [installEnvProvider.overrideWithValue(FakeInstallEnv())],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', store: connStore)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(events, isEmpty);

      SharedPreferences.setMockInitialValues({});
      final hosting500Store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async => null,
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('err', 500);
          return http.Response('not found', 404);
        }),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [installEnvProvider.overrideWithValue(FakeInstallEnv())],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-12-29', store: hosting500Store)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hosting 500 was reported once by ReadingsStore; ReadingsPage must NOT add a 'page' report.
      expect(events, [
        {'section': 'content:readings', 'source': 'hosting'},
      ]);
    });
  });

  group('Offline cache chip and reconnect auto-retry', () {
    testWidgets('shows readingsOfflineCacheChip only when offline and fromCache is true, with AA contrast and no overflow',
        (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final connectivity = StreamController<bool>.broadcast();
      addTearDown(connectivity.close);

      final readings = DayReadings.fromJson(sampleFixture);
      final cachedStore = _ScriptedReadingsStore([ReadingsLoaded(readings, fromCache: true)]);

      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(FakeInstallEnv()),
          connectivityProvider.overrideWith((_) => connectivity.stream),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', store: cachedStore)),
          ),
        ),
      );
      connectivity.add(false);
      await tester.pumpAndSettle();

      // Offline + fromCache: true -> chip is shown with Arabic copy.
      expect(find.byKey(const Key('readingsOfflineCacheChip')), findsOneWidget);
      expect(find.text(readingsPageStrings['readingsOfflineCache']![0]), findsOneWidget);

      // WCAG AA contrast in light and local dark reading modes.
      final lightChip = tester.widget<Container>(find.byKey(const Key('readingsOfflineCacheChip')));
      final lightText = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('readingsOfflineCacheChip')), matching: find.byType(Text)),
      );
      expect(
        contrastRatio(lightText.style!.color!.toARGB32(), (lightChip.decoration as BoxDecoration).color!.toARGB32()),
        greaterThanOrEqualTo(4.5),
      );

      container.read(readingDarkModeProvider.notifier).setDark(true);
      await tester.pumpAndSettle();
      final darkChip = tester.widget<Container>(find.byKey(const Key('readingsOfflineCacheChip')));
      final darkText = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('readingsOfflineCacheChip')), matching: find.byType(Text)),
      );
      expect(
        contrastRatio(darkText.style!.color!.toARGB32(), (darkChip.decoration as BoxDecoration).color!.toARGB32()),
        greaterThanOrEqualTo(4.5),
      );
      container.read(readingDarkModeProvider.notifier).setDark(false);
      await tester.pumpAndSettle();

      // Responsive check at 320/400/1400 px with 2.0x text scale.
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      for (final width in [320.0, 400.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width=$width');
        expect(find.byKey(const Key('readingsOfflineCacheChip')), findsOneWidget, reason: 'width=$width');
      }
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();

      // Online + fromCache: true -> chip disappears.
      connectivity.add(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('readingsOfflineCacheChip')), findsNothing);

      // Offline + fromCache: false -> chip remains hidden.
      final liveStore = _ScriptedReadingsStore([ReadingsLoaded(readings, fromCache: false)]);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            installEnvProvider.overrideWithValue(FakeInstallEnv()),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', store: liveStore)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('readingsOfflineCacheChip')), findsNothing);
    });

    testWidgets('auto-retries with forceFetch on offline-to-online transition from ReadingsNetworkError', (tester) async {
      final connectivity = StreamController<bool>.broadcast();
      addTearDown(connectivity.close);

      final readings = DayReadings.fromJson(sampleFixture);
      final store = _ScriptedReadingsStore([
        const ReadingsNetworkError(),
        ReadingsLoaded(readings, fromCache: false),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(FakeInstallEnv()),
            connectivityProvider.overrideWith((_) => connectivity.stream),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', store: store)),
          ),
        ),
      );
      connectivity.add(false);
      await tester.pumpAndSettle();

      // Initially showing network error screen.
      expect(find.text(readingsPageStrings['readingsNetworkError']![0]), findsOneWidget);
      expect(store.calls, [(dateIso: '2026-11-08', forceFetch: false)]);

      // Connectivity returns -> automatically retries with forceFetch: true and displays readings.
      connectivity.add(true);
      await tester.pumpAndSettle();

      expect(store.calls, [
        (dateIso: '2026-11-08', forceFetch: false),
        (dateIso: '2026-11-08', forceFetch: true),
      ]);
      expect(find.text(readingsPageStrings['readingsNetworkError']![0]), findsNothing);
      expect(find.byKey(const Key('readingsColumnCard')), findsOneWidget);
      expect(find.byKey(const Key('readingsOfflineCacheChip')), findsNothing);
    });

    testWidgets('does not auto-retry on offline-to-online transition from ReadingsNotAvailable', (tester) async {
      final connectivity = StreamController<bool>.broadcast();
      addTearDown(connectivity.close);

      final store = _ScriptedReadingsStore([const ReadingsNotAvailable()]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(FakeInstallEnv()),
            connectivityProvider.overrideWith((_) => connectivity.stream),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-11-08', store: store)),
          ),
        ),
      );
      connectivity.add(false);
      await tester.pumpAndSettle();

      expect(find.text(readingsPageStrings['readingsNotAvailable']![0]), findsOneWidget);
      expect(store.calls, hasLength(1));

      // Connectivity returns -> must NOT retry ReadingsNotAvailable.
      connectivity.add(true);
      await tester.pumpAndSettle();

      expect(store.calls, hasLength(1));
      expect(find.text(readingsPageStrings['readingsNotAvailable']![0]), findsOneWidget);
    });

    testWidgets('#31 readingsOfflineStatusBadge sets excludeSemantics so label replaces visible child text',
        (tester) async {
      final sem = tester.ensureSemantics();
      try {
        final fixedNow = CairoTime.at(2026, 11, 8, 10 * 60).toUtc();
        final readings = DayReadings.fromJson(sampleFixture);
        SharedPreferences.setMockInitialValues({
          '${ReadingsStore.prefix}2026-11-08': jsonEncode(sampleFixture),
        });
        final store = _ScriptedReadingsStore([ReadingsLoaded(readings, fromCache: true)]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(FakeInstallEnv()),
              nowProvider.overrideWith((_) => Stream.value(fixedNow)),
              readingsStoreProvider.overrideWithValue(store),
            ],
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('ar')),
              home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final badgeFinder = find.byKey(const Key('readingsOfflineStatusBadge'));
        expect(badgeFinder, findsOneWidget);
        final badgeSemantics = tester.widget<Semantics>(
          find.ancestor(of: badgeFinder, matching: find.byType(Semantics)).first,
        );
        expect(badgeSemantics.excludeSemantics, isTrue);
        final semData = tester.getSemantics(badgeFinder).getSemanticsData();
        expect('محفوظ بدون إنترنت'.allMatches(semData.label).length, 1);
      } finally {
        sem.dispose();
      }
    });

    testWidgets('#30 jump bar extent clamps text scaling at 2.0x when OS scale is 5.0x', (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(400, 800);

      Future<double> measureJumpBarHeight(double textScale) async {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('jump-bar-scale-$textScale'),
            overrides: [installEnvProvider.overrideWithValue(FakeInstallEnv())],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('en')),
              home: const Scaffold(body: ReadingsPage(dateIso: '2026-11-08')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.getSize(find.byKey(const Key('readingsJumpBar'))).height;
      }

      final heightAt2x = await measureJumpBarHeight(2.0);
      final heightAt5x = await measureJumpBarHeight(5.0);
      expect(heightAt5x, closeTo(heightAt2x, 0.01));
    });
  });
}

class _ScriptedReadingsStore extends ReadingsStore {
  final List<ReadingsFetchResult> _results;
  final List<({String dateIso, bool forceFetch})> calls = [];
  int _index = 0;

  _ScriptedReadingsStore(this._results);

  @override
  Future<ReadingsFetchResult> fetchReadings(String dateIso, {bool forceFetch = false}) async {
    calls.add((dateIso: dateIso, forceFetch: forceFetch));
    final idx = _index < _results.length ? _index++ : _results.length - 1;
    return _results[idx];
  }
}

class _ThrowingFetchReadingsStore extends ReadingsStore {
  final Object _error;
  _ThrowingFetchReadingsStore(this._error);

  @override
  Future<ReadingsFetchResult> fetchReadings(String dateIso, {bool forceFetch = false}) async {
    throw _error;
  }
}

List<({String uri, bool replace})> _recordReadingsNavUpdates() {
  final updates = <({String uri, bool replace})>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.navigation, (call) async {
    if (call.method == 'routeInformationUpdated') {
      final args = call.arguments as Map<Object?, Object?>;
      updates.add((
        uri: (args['uri'] ?? args['location']).toString(),
        replace: args['replace'] == true,
      ));
    }
    return null;
  });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.navigation, null);
  });
  return updates;
}

ReadingsStore _makeRolloverReadingsStore() => ReadingsStore(
      baseUrl: 'https://hosting.example',
      katamerosApiBase: 'https://katameros.example/readings/gregorian',
      client: MockClient((req) async {
        final match = RegExp(r'\d{4}-\d{2}-\d{2}').firstMatch(req.url.path);
        final iso = match?.group(0) ?? '2026-11-05';
        return http.Response.bytes(
          utf8.encode(jsonEncode({...sampleFixture, 'date': iso, 'titleAr': 'قراءات $iso', 'titleEn': 'Readings $iso'})),
          200,
        );
      }),
    );

Widget _buildRolloverReadingsHarness({
  required ReadingsStore store,
  required String dateIso,
  required Stream<DateTime> nowStream,
}) {
  return ProviderScope(
    key: ValueKey('rollover-$dateIso-${nowStream.hashCode}'),
    overrides: [
      installEnvProvider.overrideWithValue(FakeInstallEnv()),
      nowProvider.overrideWith((ref) => nowStream),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildTheme(const Locale('en')),
      home: Scaffold(body: ReadingsPage(dateIso: dateIso, store: store)),
    ),
  );
}
