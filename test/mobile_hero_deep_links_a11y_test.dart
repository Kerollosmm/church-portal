import 'dart:async' show unawaited;

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/readings.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _FakeInstallEnv implements InstallEnv {
  @override
  String userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0.0.0 Mobile Safari/537.36';
  @override
  String platform = 'Linux armv8l';
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;

  _FakeInstallEnv();

  @override
  int get maxTouchPoints => 5;

  @override
  void clearInstalledSessionFlag() {}

  @override
  Future<bool> promptInstall() async => false;

  @override
  Map<String, dynamic>? readJson(String key) => null;

  @override
  void writeJson(String key, Map<String, dynamic> data) {}

  @override
  void remove(String key) {}

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
}

class _FakeReadingsStore extends ReadingsStore {
  final Map<String, ReadingsFetchResult> results;
  _FakeReadingsStore(this.results);

  @override
  Future<ReadingsFetchResult> fetchReadings(String dateIso, {bool forceFetch = false}) async {
    return results[dateIso] ?? const ReadingsNotAvailable();
  }
}

ReadingItem _item({
  required String kind,
  required String titleAr,
  required String titleEn,
  required String refAr,
  required String refEn,
  required String textAr,
  required String textEn,
}) =>
    ReadingItem(
      kind: kind,
      titleAr: titleAr,
      titleEn: titleEn,
      refAr: refAr,
      refEn: refEn,
      introAr: '',
      introEn: '',
      textAr: textAr,
      textEn: textEn,
      conclusionAr: '',
      conclusionEn: '',
    );

DayReadings _sampleReadingsWithSynaxarium({bool includeSynaxarium = true}) {
  final longBody = List.generate(18, (i) => 'الآية رقم ${i + 1} من القراءة الليتورجية اليومية.').join('\n');
  final liturgyReadings = <ReadingItem>[
    _item(
      kind: 'pauline',
      titleAr: 'البولس',
      titleEn: 'Pauline',
      refAr: 'رومية 1: 1-17',
      refEn: 'Romans 1:1-17',
      textAr: longBody,
      textEn: 'Pauline reading text.',
    ),
    _item(
      kind: 'catholic',
      titleAr: 'الكاثوليكون',
      titleEn: 'Catholic',
      refAr: 'يعقوب 1: 1-12',
      refEn: 'James 1:1-12',
      textAr: longBody,
      textEn: 'Catholic reading text.',
    ),
    _item(
      kind: 'acts',
      titleAr: 'الإبركسيس',
      titleEn: 'Acts',
      refAr: 'أعمال 2: 1-13',
      refEn: 'Acts 2:1-13',
      textAr: longBody,
      textEn: 'Acts reading text.',
    ),
    if (includeSynaxarium)
      _item(
        kind: 'synaxarium',
        titleAr: 'السنكسار',
        titleEn: 'Synaxarium',
        refAr: '28 برمهات',
        refEn: '28 Baramhat',
        textAr: 'تذكار استشهاد القديس العظيم مارجرجس.',
        textEn: 'Commemoration of St. George.',
      ),
    _item(
      kind: 'gospel',
      titleAr: 'الإنجيل',
      titleEn: 'Gospel',
      refAr: 'يوحنا 3: 16-21',
      refEn: 'John 3:16-21',
      textAr: longBody,
      textEn: 'Gospel reading text.',
    ),
  ];
  return DayReadings(
    date: '2026-04-06',
    coptic: '28 برمهات 1742',
    titleAr: 'تذكار القديسين',
    titleEn: 'Commemoration of the Saints',
    sections: [
      ReadingsSection(
        key: 'liturgy',
        titleAr: 'القداس الإلهي',
        titleEn: 'Divine Liturgy',
        readings: liturgyReadings,
      ),
    ],
    source: 'katameros',
    bibleAr: 'فاندايك',
    bibleEn: 'NKJV',
  );
}

SeedData _baseSeed({Map<String, dynamic> features = const {}}) => SeedData({
      'settings': {
        'church': {
          'nameAr': 'كنيسة القديسين مكسيموس ودوماديوس والأنبا موسى الأسود',
          'nameEn': 'Saints Maximus & Domadius Church',
          'phones': [
            {'labelAr': 'سكرتارية الكنيسة', 'labelEn': 'Church office', 'number': '01234567890'},
          ],
        },
        'features': features,
      },
      'liturgies': {
        'm1': {
          'nameAr': 'القداس الإلهي الأول',
          'nameEn': 'First Divine Liturgy',
          'weekday': 1,
          'start': '07:00',
          'end': '09:00',
          'order': 1,
        },
      },
      'events': {
        'e1': {
          'titleAr': 'اجتماع الصلاة رقم 15',
          'titleEn': 'Prayer Meeting 15',
          'date': '2026-04-06',
          'start': '18:00',
          'end': '20:00',
          'order': 1,
        },
      },
    });

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await preloadInstallGuideForTest();
  });

  group('Requirement 1 — Compact mobile hero', () {
    testWidgets('narrow (<600px) hero uses reduced minHeight so TopEventCard surfaces above the fold while desktop keeps 780px',
        (tester) async {
      final now = CairoTime.at(2026, 4, 6, 8 * 60);
      final seed = _baseSeed();

      Future<void> pumpHome(Size size) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              featuresProvider.overrideWithValue(FeatureSettings.defaults),
              featuresReadyProvider.overrideWithValue(true),
              nowProvider.overrideWith((_) => Stream.value(now)),
              installSettingsProvider.overrideWithValue(const InstallSettings(enabled: false)),
            ],
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('ar')),
              home: const AppShell(location: '/', child: HomePage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // Mobile 390x844 (short title avoids Flutter Ahem square-glyph expansion
      // so the test measures the actual minHeight + compact padding behavior).
      final compactSeed = SeedData({
        'settings': {
          'church': {
            'nameAr': 'الكنيسة',
            'nameEn': 'Church',
          },
          'features': const {'dailyVerse': false, 'donations': false, 'about': false},
        },
        'events': {
          'e1': {
            'titleAr': 'اجتماع 15',
            'titleEn': 'Event 15',
            'date': '2026-04-06',
            'start': '18:00',
            'end': '20:00',
            'order': 1,
          },
        },
      });
      Future<void> pumpCompactHome(Size size) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(compactSeed)),
              featuresProvider.overrideWithValue(
                FeatureSettings.fromMap(const {'dailyVerse': false, 'donations': false, 'about': false, 'readings': false}),
              ),
              featuresReadyProvider.overrideWithValue(true),
              nowProvider.overrideWith((_) => Stream.value(now)),
              installSettingsProvider.overrideWithValue(const InstallSettings(enabled: false)),
            ],
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('ar')),
              home: const AppShell(location: '/', child: HomePage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpCompactHome(const Size(390, 844));
      final mobileHero = tester.widget<ConstrainedBox>(find.byKey(const Key('homeHero')));
      expect(mobileHero.constraints.minHeight, 460.0);
      final mobileHeroRect = tester.getRect(find.byKey(const Key('homeHero')));
      expect(mobileHeroRect.height, lessThan(700.0));
      final topEventRect = tester.getRect(find.byKey(const Key('topEventCard')));
      expect(topEventRect.top, lessThan(844.0), reason: 'TopEventCard must surface above or peeking at the 390x844 fold');

      // Mobile 360x800 uses the same 460px narrow minHeight (Ahem test glyphs wrap wider than real Arabic fonts)
      await pumpCompactHome(const Size(360, 800));
      final smallHero = tester.widget<ConstrainedBox>(find.byKey(const Key('homeHero')));
      expect(smallHero.constraints.minHeight, 460.0);
      final smallHeroRect = tester.getRect(find.byKey(const Key('homeHero')));
      expect(smallHeroRect.height, lessThan(760.0));

      // Tablet 768x1024 preserves 760px minHeight
      await pumpHome(const Size(768, 1024));
      final tabletHero = tester.widget<ConstrainedBox>(find.byKey(const Key('homeHero')));
      expect(tabletHero.constraints.minHeight, 760.0);

      // Desktop 1280x900 preserves 780px minHeight
      await pumpHome(const Size(1280, 900));
      final desktopHero = tester.widget<ConstrainedBox>(find.byKey(const Key('homeHero')));
      expect(desktopHero.constraints.minHeight, 780.0);
    });
  });

  group('Requirement 2 — Synaxarium deep-link support', () {
    testWidgets('/readings?tab=synaxarium and /reading?tab=synaxarium preserve tab=synaxarium through redirect',
        (tester) async {
      final now = CairoTime.at(2026, 4, 6, 10 * 60);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_baseSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
          nowProvider.overrideWith((_) => Stream.value(now)),
          isWebProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(routerProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      router.go('/readings?tab=synaxarium');
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/readings/2026-04-06');
      expect(router.routerDelegate.currentConfiguration.uri.queryParameters['tab'], 'synaxarium');

      router.go('/reading?tab=synaxarium');
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/readings/2026-04-06');
      expect(router.routerDelegate.currentConfiguration.uri.queryParameters['tab'], 'synaxarium');
    });

    testWidgets('ReadingsPage jumps to Synaxarium when initialTab=synaxarium and degrades gracefully when absent',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final withSynax = _FakeReadingsStore({
        '2026-04-06': ReadingsLoaded(_sampleReadingsWithSynaxarium(includeSynaxarium: true), fromCache: true),
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_baseSeed())),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 4, 6, 10 * 60))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(
              body: ReadingsPage(
                dateIso: '2026-04-06',
                initialTab: 'synaxarium',
                store: withSynax,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Synaxarium reading body is visible after auto-jump.
      expect(find.textContaining('تذكار استشهاد القديس العظيم مارجرجس'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Graceful degradation when Synaxarium is absent.
      final withoutSynax = _FakeReadingsStore({
        '2026-04-06': ReadingsLoaded(_sampleReadingsWithSynaxarium(includeSynaxarium: false), fromCache: true),
      });
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_baseSeed())),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 4, 6, 10 * 60))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(
              body: ReadingsPage(
                dateIso: '2026-04-06',
                initialTab: 'synaxarium',
                store: withoutSynax,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('البولس'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TopEventCard surfaces 1-tap Synaxarium button for commemorations and navigates to ?tab=synaxarium',
        (tester) async {
      String? navigatedTo;
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: SingleChildScrollView(child: TopEventCard())),
          ),
          GoRoute(
            path: '/readings/:date',
            builder: (_, state) {
              navigatedTo = state.uri.toString();
              return const Scaffold(body: Text('readings-target'));
            },
          ),
        ],
      );

      final synax = SynaxariumData(days: {
        '2026-04-06': const SynaxariumDay(
          ar: ['استشهاد القديس مارجرجس عام 303', 'تذكار 12 شهيد'],
          en: ['Martyrdom of St. George in 303'],
        ),
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 4, 6, 10 * 60))),
            synaxariumProvider.overrideWith((_) async => synax),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final synaxBtn = find.byKey(const Key('readSynaxariumButton'));
      expect(synaxBtn, findsOneWidget);
      final size = tester.getSize(synaxBtn);
      expect(size.width, greaterThanOrEqualTo(48.0));
      expect(size.height, greaterThanOrEqualTo(48.0));

      await tester.tap(synaxBtn);
      await tester.pumpAndSettle();
      expect(navigatedTo, '/readings/2026-04-06?tab=synaxarium');
    });
  });

  group('Requirement 3 — 1-tap hall booking shortcut', () {
    test('ContactSettings.resolveVisibleCategory resolves halls and booking aliases to booking slot', () {
      const cfg = ContactSettings.defaults;
      expect(cfg.resolveVisibleCategory('halls')?.slot, 'c2');
      expect(cfg.resolveVisibleCategory('HALLS')?.slot, 'c2');
      expect(cfg.resolveVisibleCategory('booking')?.slot, 'c2');
      expect(cfg.resolveVisibleCategory('c3')?.slot, 'c3');
      expect(cfg.resolveVisibleCategory('unknown')?.slot, 'c1');
      expect(cfg.resolveVisibleCategory(null)?.slot, 'c1');
    });

    testWidgets('_QuickContacts shows Hall Booking shortcut and navigates to /contact?category=halls pre-selecting booking',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const AppShell(location: '/', child: HomePage()),
          ),
          GoRoute(
            path: '/contact',
            builder: (_, state) => AppShell(
              location: '/contact',
              child: ContactPage(
                initialCategory: state.uri.queryParameters['category'],
                initialSubtype: state.uri.queryParameters['subtype'],
              ),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_baseSeed())),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 5, 4, 10 * 60))),
            installSettingsProvider.overrideWithValue(const InstallSettings(enabled: false)),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final hallBtn = find.byKey(const Key('quickBookHallButton'));
      await tester.scrollUntilVisible(hallBtn, 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(hallBtn, findsOneWidget);
      final btnSize = tester.getSize(hallBtn);
      expect(btnSize.width, greaterThanOrEqualTo(48.0));
      expect(btnSize.height, greaterThanOrEqualTo(48.0));

      await tester.tap(hallBtn);
      await tester.pumpAndSettle();

      // Pre-selected hall booking chip (c2) and wedding/condolence subtype chips are shown.
      final bookingChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c2')));
      expect(bookingChip.selected, isTrue);
      expect(find.byKey(const ValueKey('subtype-wedding')), findsOneWidget);
      expect(find.byKey(const ValueKey('subtype-condolence')), findsOneWidget);
    });
  });

  group('Requirement 4 — Live release manifest APK resolution', () {
    const arm64Manifest = UpdateManifest(
      schema: 1,
      version: '2.5.0',
      build: 250,
      minSupportedBuild: 1,
      publishedAt: '2026-04-06T00:00:00Z',
      notesAr: '',
      notesEn: '',
      certSha256: '',
      apks: {
        kArm64Abi: ApkAsset(
          url: 'https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm64.apk',
          size: 20 * 1024 * 1024,
          sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ),
        kArm32Abi: ApkAsset(
          url: 'https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm32.apk',
          size: 18 * 1024 * 1024,
          sha256: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        ),
      },
    );

    const arm32OnlyManifest = UpdateManifest(
      schema: 1,
      version: '2.5.0',
      build: 250,
      minSupportedBuild: 1,
      publishedAt: '2026-04-06T00:00:00Z',
      notesAr: '',
      notesEn: '',
      certSha256: '',
      apks: {
        kArm32Abi: ApkAsset(
          url: 'https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm32.apk',
          size: 18 * 1024 * 1024,
          sha256: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        ),
      },
    );

    testWidgets('launchInstallEntry resolves arm64 and arm32 APK from releaseManifest even when settings.androidUrl is empty',
        (tester) async {
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: Scaffold(
            body: Builder(builder: (c) {
              ctx = c;
              return const SizedBox.shrink();
            }),
          ),
        ),
      );

      // arm64 manifest with empty settings.androidUrl
      unawaited(launchInstallEntry(
        ctx,
        _FakeInstallEnv(),
        const InstallSettings(enabled: true, androidUrl: ''),
        releaseManifest: arm64Manifest,
      ));
      await tester.pumpAndSettle();
      expect(launched, ['https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm64.apk']);
      expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget);
      Navigator.of(ctx).pop();
      await tester.pumpAndSettle();

      // arm32-only manifest via async loadReleaseManifest with empty settings.androidUrl
      launched.clear();
      unawaited(launchInstallEntry(
        ctx,
        _FakeInstallEnv(),
        const InstallSettings(enabled: true, androidUrl: ''),
        loadReleaseManifest: () async => arm32OnlyManifest,
      ));
      await tester.pumpAndSettle();
      expect(launched, ['https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm32.apk']);
      expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget);
    });

    testWidgets('Footer and Drawer install entries resolve live appReleaseManifestProvider when settings.androidUrl is empty',
        (tester) async {
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_baseSeed())),
            installEnvProvider.overrideWithValue(_FakeInstallEnv()),
            installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true, androidUrl: '')),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            appReleaseLoaderProvider.overrideWithValue(() async => arm64Manifest),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const AppShell(
              location: '/',
              isWeb: true,
              child: SingleChildScrollView(child: Footer(isWeb: true)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Footer tap
      await tester.ensureVisible(find.byKey(const Key('footerInstallApp')));
      await tester.tap(find.byKey(const Key('footerInstallApp')));
      await tester.pumpAndSettle();
      expect(launched, ['https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm64.apk']);
      expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget);

      // Dismiss bottom sheet, then test Drawer tap
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      launched.clear();

      await tester.tap(find.byTooltip('القائمة'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('drawerInstallApp')));
      await tester.tap(find.byKey(const Key('drawerInstallApp')));
      await tester.pumpAndSettle();
      expect(launched, ['https://github.com/Kerollosmm/church-portal/releases/download/v2.5.0/app-arm64.apk']);
    });
  });

  group('Requirement 5 — >= 48x48dp navigation touch targets in RTL', () {
    testWidgets('TopUtilityBar copticDateLink, _LiveBadge, AccessibleNavLabel, and AccessibleServicesMenu are >= 48x48dp',
        (tester) async {
      final live = FeatureSettings.fromMap({
        'liveEnabled': true,
        'liveUrl': 'https://www.youtube.com/live/abc',
        'liveEndsAt': CairoTime.at(2026, 4, 6, 23 * 60).toUtc(),
        'liveBadgeHideOnHome': false,
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(live),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 4, 6, 19 * 60))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(
              body: Column(
                children: [
                  const TopUtilityBar(location: '/mass-schedule'),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AccessibleNavLabel(
                        key: const Key('testNavButton'),
                        label: 'القداسات',
                        selected: true,
                        color: Colors.brown,
                        onTap: () {},
                      ),
                      AccessibleServicesMenu(
                        label: 'خدمات',
                        selected: false,
                        itemBuilder: (_) => const [PopupMenuItem(value: 'a', child: Text('أ'))],
                        onSelected: (_) {},
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final dateSize = tester.getSize(find.byKey(const Key('copticDateLink')));
      expect(dateSize.width, greaterThanOrEqualTo(48.0));
      expect(dateSize.height, greaterThanOrEqualTo(48.0));

      final badgeSize = tester.getSize(find.byKey(const Key('topBarLiveBadge')));
      expect(badgeSize.width, greaterThanOrEqualTo(48.0));
      expect(badgeSize.height, greaterThanOrEqualTo(48.0));

      final navBtnSize = tester.getSize(find.byKey(const Key('testNavButton')));
      expect(navBtnSize.width, greaterThanOrEqualTo(48.0));
      expect(navBtnSize.height, greaterThanOrEqualTo(48.0));

      final menuSize = tester.getSize(find.byKey(const Key('servicesMenuButton')));
      expect(menuSize.width, greaterThanOrEqualTo(48.0));
      expect(menuSize.height, greaterThanOrEqualTo(48.0));
    });
  });

  group('Requirement 6 — RTL Western numeral BiDi isolation', () {
    test('isolateWesternNumeralsInText isolates Western and Arabic-Indic numerals in RTL without breaking URLs', () {
      expect(
        isolateWesternNumeralsInText('نهضة 15 أغسطس — القاعة ٣ الساعة 7:30', isRtl: true),
        'نهضة \u206615\u2069 أغسطس — القاعة \u20663\u2069 الساعة \u20667:30\u2069',
      );
      expect(
        isolateWesternNumeralsInText('الموقع https://example.com/v2/page3 مفتوح 24 ساعة', isRtl: true),
        'الموقع https://example.com/v2/page3 مفتوح \u206624\u2069 ساعة',
      );
      expect(
        isolateWesternNumeralsInText('Already \u2066123\u2069 isolated', isRtl: true),
        'Already \u2066123\u2069 isolated',
      );
      expect(
        isolateWesternNumeralsInText('Meeting 15 at 7:30', isRtl: false),
        'Meeting 15 at 7:30',
      );
    });

    testWidgets('InstallBanner detailsCaption wraps version and MB size with BiDi isolation marks in Arabic RTL',
        (tester) async {
      const manifest = UpdateManifest(
        schema: 1,
        version: '3.2.1',
        build: 321,
        minSupportedBuild: 1,
        publishedAt: '2026-04-06T00:00:00Z',
        notesAr: '',
        notesEn: '',
        certSha256: '',
        apks: {
          kArm64Abi: ApkAsset(
            url: 'https://github.com/Kerollosmm/church-portal/releases/download/v3.2.1/app-arm64.apk',
            size: 19293798, // ~18.4 MB
            sha256: 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
          ),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            installEnvProvider.overrideWithValue(_FakeInstallEnv()),
            installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
            contentReadyProvider.overrideWithValue(true),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            appReleaseLoaderProvider.overrideWithValue(() async => manifest),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(
              body: SingleChildScrollView(child: InstallBanner(isWeb: true, currentPath: '/', delay: Duration.zero)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final captionTexts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .where((s) => s.contains('3.2.1') && s.contains('18.4'))
          .toList();
      expect(captionTexts, isNotEmpty);
      expect(captionTexts.first, contains('\u20663.2.1\u2069'));
      expect(captionTexts.first, contains('\u206618.4\u2069'));
    });

    testWidgets('TopEventCard wraps Western numerals with BiDi isolation marks in title, speaker, topic, note, and bullets',
        (tester) async {
      final now = CairoTime.at(2026, 4, 6, 10 * 60);
      final churchEventFeatures = FeatureSettings.fromMap(const {
        'dayEvents': [
          {
            'id': 'e1',
            'titleAr': 'نهضة 15 أغسطس',
            'titleEn': 'Aug 15 Revival',
            'date': '2026-04-06',
            'speakerAr': 'أبونا متى 2',
            'topicAr': 'إصحاح 10:24-33',
            'noteAr': 'القاعة رقم ٣ بالطابق 2',
            'order': 1,
          },
        ],
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(churchEventFeatures),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(now)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: TopEventCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final allTexts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
      expect(allTexts, contains('نهضة \u206615\u2069 أغسطس'));
      expect(allTexts.any((t) => t.contains('أبونا متى \u20662\u2069')), isTrue);
      expect(allTexts.any((t) => t.contains('إصحاح \u206610:24-33\u2069')), isTrue);
      expect(allTexts.any((t) => t.contains('القاعة رقم \u20663\u2069 بالطابق \u20662\u2069')), isTrue);

      // Bulleted Synaxarium commemoration lines
      final synax = SynaxariumData(days: {
        '2026-04-06': const SynaxariumDay(
          ar: ['استشهاد القديسين 28 برمهات', 'تذكار 49 شهيداً بشيهيت'],
          en: ['Martyrdom on 28 Baramhat', '49 Martyrs of Scetis'],
        ),
      });
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(now)),
            synaxariumProvider.overrideWith((_) async => synax),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: SingleChildScrollView(child: TopEventCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final synaxTexts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
      expect(synaxTexts, contains('استشهاد القديسين \u206628\u2069 برمهات'));
      expect(synaxTexts, contains('• تذكار \u206649\u2069 شهيداً بشيهيت'));
    });
  });
}
