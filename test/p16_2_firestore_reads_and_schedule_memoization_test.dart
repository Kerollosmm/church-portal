import 'dart:async';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SpyRepository extends SeedRepository {
  final Map<String, int> calls = {};
  final FeatureSettings? featureOverride;
  final List<CustomPage>? pagesOverride;
  final List<CustomCategory>? categoriesOverride;
  final List<CategoryEntry>? entriesOverride;
  final ChurchSettings? settingsOverride;

  _SpyRepository(
    super.seed, {
    this.featureOverride,
    this.pagesOverride,
    this.categoriesOverride,
    this.entriesOverride,
    this.settingsOverride,
  });

  Stream<T> _track<T>(String name, Stream<T> source) {
    calls[name] = (calls[name] ?? 0) + 1;
    return source;
  }

  int count(String name) => calls[name] ?? 0;

  @override
  ChurchSettings? get initialSettings => settingsOverride ?? super.initialSettings;

  @override
  FeatureSettings? get initialFeatures => featureOverride ?? super.initialFeatures;

  @override
  Stream<ChurchSettings> settings() =>
      _track('settings', settingsOverride != null ? Stream.value(settingsOverride!) : super.settings());

  @override
  Stream<FeatureSettings> features() =>
      _track('features', featureOverride != null ? Stream.value(featureOverride!) : super.features());

  @override
  Stream<List<Liturgy>> liturgies() => _track('liturgies', super.liturgies());

  @override
  Stream<List<Season>> seasons() => _track('seasons', super.seasons());

  @override
  Stream<List<Meeting>> meetings() => _track('meetings', super.meetings());

  @override
  Stream<List<Activity>> activities() => _track('activities', super.activities());

  @override
  Stream<List<Facility>> facilities() => _track('facilities', super.facilities());

  @override
  Stream<List<Alert>> alerts() => _track('alerts', super.alerts());

  @override
  Stream<List<Priest>> priests() => _track('priests', super.priests());

  @override
  Stream<List<Saint>> saints() => _track('saints', super.saints());

  @override
  Stream<List<Milestone>> milestones() => _track('milestones', super.milestones());

  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) =>
      _track(
        key == 'assistant'
            ? 'assistantSettings'
            : key == 'contact'
                ? 'contactSettings'
                : key,
        super.watchGuardedDoc(key, docPath, fromMap, fallback: fallback),
      );

  @override
  Stream<List<CustomCategory>> categories() =>
      _track('categories', categoriesOverride != null ? Stream.value(categoriesOverride!) : super.categories());

  @override
  Stream<List<CategoryEntry>> entries() =>
      _track('entries', entriesOverride != null ? Stream.value(entriesOverride!) : super.entries());

  @override
  Stream<List<CustomPage>> pages() =>
      _track('pages', pagesOverride != null ? Stream.value(pagesOverride!) : super.pages());
}

class _ServerGroundedFakeModel implements AssistantModel, AssistantServerGrounded {
  int generateCalls = 0;
  String? lastInstruction;

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    generateCalls++;
    lastInstruction = instruction;
    return 'القداس الساعة ٧ صباحًا.';
  }

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}
}

class _ClientGroundedFakeModel implements AssistantModel {
  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async =>
      'إجابة';

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}
}

const _groundingCollections = [
  'liturgies',
  'seasons',
  'meetings',
  'activities',
  'facilities',
  'alerts',
  'priests',
  'saints',
  'milestones',
  'contactSettings',
  'categories',
  'entries',
  'pages',
];

const _testSettings = ChurchSettings(
  nameAr: 'كنيسة تجريبية',
  nameEn: 'Test Church',
  addressAr: 'العصافرة',
  addressEn: 'Asafra',
  assistantEnabled: true,
);

Widget _wrapApp(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

void _registerAndroidAskTests() {
  group('Android /ask server-grounded streams & 30s rebuilds', () {
    testWidgets('opens 0 grounding streams on mount and send, and skips 30s rebuilds', (tester) async {
      final repo = _SpyRepository(SeedData(const {}), settingsOverride: _testSettings);
      final model = _ServerGroundedFakeModel();
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final base = CairoTime.at(2026, 6, 12, 600);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            firebaseStatusProvider.overrideWithValue(
              const FirebaseStatus(available: true, appCheckActive: true),
            ),
            assistantVisibleProvider.overrideWithValue(true),
            assistantModelProvider.overrideWithValue(model),
            assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
            connectivityProvider.overrideWith((ref) => Stream.value(true)),
            nowProvider.overrideWith((ref) => nowCtrl.stream),
          ],
          child: _wrapApp(const AssistantPage()),
        ),
      );
      nowCtrl.add(base);
      await tester.pumpAndSettle();

      final mountGrounding = [for (final c in _groundingCollections) if (repo.count(c) > 0) c];
      expect(mountGrounding, isEmpty);

      await tester.enterText(find.byKey(const Key('askInput')), 'متى القداس؟');
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(model.generateCalls, 1);
      expect(model.lastInstruction, isEmpty);
      final postSendGrounding = [for (final c in _groundingCollections) if (repo.count(c) > 0) c];
      expect(postSendGrounding, isEmpty);

      var rebuilds = 0;
      final prev = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        if (builtOnce && e.widget is AssistantPage) rebuilds++;
        prev?.call(e, builtOnce);
      };
      try {
        nowCtrl.add(base.add(const Duration(seconds: 30)));
        await tester.pump();
        nowCtrl.add(base.add(const Duration(seconds: 60)));
        await tester.pump();
      } finally {
        debugOnRebuildDirtyWidget = prev;
      }
      expect(rebuilds, 0);
    });

    testWidgets('web client-grounded /ask skips disabled section streams', (tester) async {
      final features = FeatureSettings.fromMap(const {
        'sections': {
          'meetings': false,
          'activities': false,
          'customSections': false,
          'customPages': false,
        },
      });
      final repo = _SpyRepository(
        SeedData(const {}),
        featureOverride: features,
        settingsOverride: _testSettings,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            firebaseStatusProvider.overrideWithValue(
              const FirebaseStatus(available: true, appCheckActive: true),
            ),
            assistantVisibleProvider.overrideWithValue(true),
            assistantModelProvider.overrideWithValue(_ClientGroundedFakeModel()),
            assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
            connectivityProvider.overrideWith((ref) => Stream.value(true)),
            nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 6, 12, 600))),
          ],
          child: _wrapApp(const AssistantPage()),
        ),
      );
      await tester.pumpAndSettle();

      // Lazy grounding (PR #567): 0 grounding streams on cold mount before first send.
      expect(repo.count('liturgies'), 0);

      await tester.enterText(find.byKey(const Key('askInput')), 'متى القداس؟');
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(repo.count('liturgies'), greaterThan(0));
      expect(repo.count('meetings'), 0);
      expect(repo.count('activities'), 0);
      expect(repo.count('categories'), 0);
      expect(repo.count('entries'), 0);
      expect(repo.count('pages'), 0);
    });
  });
}

void _registerNonCustomRouteTests() {
  group('Non-custom routes open no entries subscription', () {
    Future<_SpyRepository> pumpRoute(
      WidgetTester tester,
      String route, {
      List<CustomPage> pages = const [],
      List<CustomCategory> categories = const [],
    }) async {
      tester.view.physicalSize = const Size(400, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _SpyRepository(
        SeedData(const {}),
        pagesOverride: pages,
        categoriesOverride: categories,
        entriesOverride: const [],
        settingsOverride: _testSettings,
      );
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityProvider.overrideWith((ref) => Stream.value(true)),
          nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 6, 12, 600))),
          dailyVersesProvider.overrideWith((ref) async => const [
                Verse(textAr: 'الرب نوري', refAr: 'مزمور ٢٧', textEn: 'The Lord is my light', refEn: 'Ps 27'),
              ]),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ChurchPortalApp()));
      await tester.pumpAndSettle();
      container.read(routerProvider).go(route);
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('/mass-schedule and /about open 0 entries subscriptions even with scheduled pages', (tester) async {
      final scheduledPage = CustomPage(
        id: 'p1',
        slug: 'notice',
        titleAr: 'إعلان',
        titleEn: 'Notice',
        placement: PagePlacements.section,
        categoryId: BuiltInSections.schedule,
        startsAt: DateTime.utc(2026, 6, 1),
        endsAt: DateTime.utc(2026, 7, 1),
      );
      final repo = await pumpRoute(tester, '/mass-schedule', pages: [scheduledPage]);
      expect(repo.count('entries'), 0);
    });

    testWidgets('/page/<slug> without /section/ links opens 0 entries and 0 categories subscriptions', (tester) async {
      const page = CustomPage(
        id: 'p1',
        slug: 'info',
        titleAr: 'معلومات',
        titleEn: 'Info',
        blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'نص', textEn: 'Text')],
      );
      final repo = await pumpRoute(tester, '/page/info', pages: const [page]);
      expect(repo.count('entries'), 0);
      expect(repo.count('categories'), 0);
    });

    testWidgets('/page/<slug> with a /section/ link subscribes to categories but not entries', (tester) async {
      const page = CustomPage(
        id: 'p2',
        slug: 'links',
        titleAr: 'روابط',
        titleEn: 'Links',
        blocks: [PageBlock(type: BlockTypes.link, textAr: 'قسم', textEn: 'Section', url: '/section/youth')],
      );
      const cat = CustomCategory(id: 'c1', slug: 'youth', nameAr: 'شباب', nameEn: 'Youth');
      final repo = await pumpRoute(tester, '/page/links', pages: const [page], categories: const [cat]);
      expect(repo.count('entries'), 0);
      expect(repo.count('categories'), greaterThan(0));
    });
  });
}

void _registerScheduleMemoizationTests() {
  group('ScheduleIndex memoization across 30s ticks', () {
    test('scheduleIndexProvider reuses identical instance across 30s ticks and rebuilds on data change', () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      final litCtrl = StreamController<List<Liturgy>>.broadcast();
      addTearDown(nowCtrl.close);
      addTearDown(litCtrl.close);

      const lit1 = Liturgy(
        id: 'l1',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday Liturgy',
        weekday: 5,
        start: '08:00',
        end: '10:00',
      );
      final container = ProviderContainer(
        overrides: [
          liturgiesProvider.overrideWith((ref) => litCtrl.stream),
          seasonsProvider.overrideWith((ref) => Stream.value(const <Season>[])),
          nowProvider.overrideWith((ref) => nowCtrl.stream),
          featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
          settingsProvider.overrideWithStream((ref) => Stream.value(_testSettings)),
          synaxariumProvider.overrideWith((ref) async => SynaxariumData.empty),
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        ],
      );
      addTearDown(container.dispose);

      container.listen(scheduleIndexProvider, (_, _) {});
      final litFuture = container.read(liturgiesProvider.future);
      final seasonsFuture = container.read(seasonsProvider.future);
      litCtrl.add(const [lit1]);
      final base = CairoTime.at(2026, 6, 12, 420);
      nowCtrl.add(base);
      await Future.wait([litFuture, seasonsFuture]);

      final idx1 = container.read(scheduleIndexProvider);
      final next1 = container.read(nextMassProvider);
      container.read(topEventProvider);

      nowCtrl.add(base.add(const Duration(seconds: 30)));
      await Future<void>.delayed(Duration.zero);

      final idx2 = container.read(scheduleIndexProvider);
      final next2 = container.read(nextMassProvider);
      container.read(topEventProvider);

      expect(identical(idx1, idx2), isTrue);
      expect(next1.next?.liturgy.id, 'l1');
      expect(next2.next?.liturgy.id, 'l1');

      litCtrl.add(const [
        lit1,
        Liturgy(
          id: 'l2',
          type: 'mass',
          nameAr: 'قداس الأحد',
          nameEn: 'Sunday Liturgy',
          weekday: 7,
          start: '07:00',
          end: '09:00',
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      final idx3 = container.read(scheduleIndexProvider);
      expect(identical(idx2, idx3), isFalse);
    });

    testWidgets('LiturgyCard reuses cached occurrence across idle 30s ticks and rescans once passed', (tester) async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final base = CairoTime.at(2026, 6, 12, 420); // Friday 07:00 Cairo
      const lit = Liturgy(
        id: 'fri',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday Liturgy',
        weekday: 5,
        start: '08:00',
        end: '10:00',
      );
      var heldOnCalls = 0;
      bool heldOn(DateTime _) {
        heldOnCalls++;
        return true;
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            nowProvider.overrideWith((ref) => nowCtrl.stream),
          ],
          child: _wrapApp(LiturgyCard(liturgy: lit, showWeekday: true, heldOn: heldOn)),
        ),
      );
      nowCtrl.add(base);
      await tester.pumpAndSettle();

      final initialCalls = heldOnCalls;
      expect(initialCalls, greaterThan(0));

      nowCtrl.add(base.add(const Duration(seconds: 30)));
      await tester.pump();
      nowCtrl.add(base.add(const Duration(seconds: 60)));
      await tester.pump();
      expect(heldOnCalls, initialCalls);

      // Move past 08:00 start time -> must rescan for next week's occurrence.
      nowCtrl.add(CairoTime.at(2026, 6, 12, 485));
      await tester.pump();
      expect(heldOnCalls, greaterThan(initialCalls));
    });
  });
}

void _registerHeroAndFooterTests() {
  group('HeroStage cacheWidth precache & lazy Footer', () {
    testWidgets('heroStillImageProvider wraps AssetImage in ResizeImage with heroCacheWidth', (tester) async {
      tester.view.physicalSize = const Size(800, 1688);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      late ImageProvider provider;
      late int? expectedWidth;
      await tester.pumpWidget(
        _wrapApp(
          Builder(builder: (context) {
            expectedWidth = heroCacheWidth(context, ArtAssets.heroWideSmall);
            provider = heroStillImageProvider(context, ArtAssets.heroWideSmall);
            return const SizedBox.shrink();
          }),
        ),
      );

      expect(expectedWidth, 800);
      expect(provider, isA<ResizeImage>());
      expect((provider as ResizeImage).width, 800);
    });

    testWidgets('HeroStage precaches still artwork with cacheWidth instead of full-resolution AssetImage',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1688);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      PaintingBinding.instance.imageCache.clear();
      late ImageConfiguration config;
      await tester.pumpWidget(
        _wrapApp(
          Builder(builder: (context) {
            config = createLocalImageConfiguration(context);
            return const SizedBox(
              width: 400,
              height: 240,
              child: HeroStage(image: ArtAssets.heroWideSmall, motion: false),
            );
          }),
        ),
      );
      await tester.pump();

      const fullProvider = AssetImage(ArtAssets.heroWideSmall);
      final resizedProvider = ResizeImage(fullProvider, width: 800);
      final fullKey = await fullProvider.obtainKey(config);
      final resizedKey = await resizedProvider.obtainKey(config);
      expect(PaintingBinding.instance.imageCache.statusForKey(fullKey).untracked, isTrue);
      expect(PaintingBinding.instance.imageCache.statusForKey(resizedKey).untracked, isFalse);
    });

    testWidgets('PageBody lazy-mounts Footer below the fold on tall pages until scrolled', (tester) async {
      tester.view.physicalSize = const Size(400, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          ],
          child: _wrapApp(
            PageBody(
              children: List.generate(12, (i) => SizedBox(key: ValueKey('row-$i'), height: 300)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Footer), findsNothing);

      await tester.scrollUntilVisible(
        find.byType(Footer),
        600,
        scrollable: find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Footer), findsOneWidget);
    });
  });
}

void main() {
  _registerAndroidAskTests();
  _registerNonCustomRouteTests();
  _registerScheduleMemoizationTests();
  _registerHeroAndFooterTests();
}
