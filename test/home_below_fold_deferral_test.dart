import 'dart:async';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _CountingRepo extends SeedRepository {
  _CountingRepo(
    super.seed, {
    this.customAlerts,
    this.customLiturgies,
    this.customSeasons,
    this.customCategories = const [],
    this.customEntries = const [],
    this.customPages = const [],
    this.liturgiesStream,
  });

  final List<Alert>? customAlerts;
  final List<Liturgy>? customLiturgies;
  final List<Season>? customSeasons;
  final List<CustomCategory> customCategories;
  final List<CategoryEntry> customEntries;
  final List<CustomPage> customPages;
  final Stream<List<Liturgy>>? liturgiesStream;

  int settingsCalls = 0;
  int featuresCalls = 0;
  int alertsCalls = 0;
  int liturgiesCalls = 0;
  int seasonsCalls = 0;
  int milestonesCalls = 0;
  int saintsCalls = 0;
  int categoriesCalls = 0;
  int entriesCalls = 0;
  int pagesCalls = 0;

  @override
  Stream<ChurchSettings> settings() {
    settingsCalls++;
    return super.settings();
  }

  @override
  Stream<FeatureSettings> features() {
    featuresCalls++;
    return super.features();
  }

  @override
  Stream<List<Alert>> alerts() {
    alertsCalls++;
    return customAlerts != null ? Stream.value(customAlerts!) : super.alerts();
  }

  @override
  Stream<List<Liturgy>> liturgies() {
    liturgiesCalls++;
    if (liturgiesStream != null) return liturgiesStream!;
    return customLiturgies != null ? Stream.value(customLiturgies!) : super.liturgies();
  }

  @override
  Stream<List<Season>> seasons() {
    seasonsCalls++;
    return customSeasons != null ? Stream.value(customSeasons!) : super.seasons();
  }

  @override
  Stream<List<Milestone>> milestones() {
    milestonesCalls++;
    return super.milestones();
  }

  @override
  Stream<List<Saint>> saints() {
    saintsCalls++;
    return super.saints();
  }

  @override
  Stream<List<CustomCategory>> categories() {
    categoriesCalls++;
    return Stream.value(customCategories);
  }

  @override
  Stream<List<CategoryEntry>> entries() {
    entriesCalls++;
    return Stream.value(customEntries);
  }

  @override
  Stream<List<CustomPage>> pages() {
    pagesCalls++;
    return Stream.value(customPages);
  }
}

SeedData _buildSeed({
  bool followSeason = false,
  bool bannerEnabled = false,
  String bannerAr = '',
  String bannerLink = '',
}) =>
    SeedData({
      'settings': {
        'church': {
          'nameAr': 'كنيسة القديسين مكسيموس ودوماديوس',
          'nameEn': 'Sts. Maximus & Domadius Church',
          'addressAr': 'العصافرة قبلي، الإسكندرية',
          'addressEn': 'El-Asafra, Alexandria',
          'phones': [
            {'labelAr': 'مكتب الكنيسة', 'labelEn': 'Office', 'number': '01000000000', 'isMobile': true},
          ],
        },
        'features': {
          'heroMotion': false,
          'bannerEnabled': bannerEnabled,
          'bannerAr': bannerAr,
          'bannerLink': bannerLink,
          'occasions': {'followSeason': followSeason},
        },
      },
      'alerts': {
        'al-1': {
          'titleAr': 'تنويه عاجل عن القداس',
          'titleEn': 'Urgent Liturgy Notice',
          'bodyAr': 'تغيير موعد القداس غداً',
          'bodyEn': 'Liturgy time changed tomorrow',
          'active': true,
          'visible': true,
          'priority': 1,
        },
      },
      'liturgies': {
        'sun-1': {
          'nameAr': 'القداس الأول',
          'nameEn': 'First Liturgy',
          'type': 'mass',
          'weekday': 7,
          'start': '07:00',
          'end': '09:00',
          'visible': true,
        },
      },
      'milestones': {
        'ms-1': {'year': 1990, 'titleAr': 'تأسيس الكنيسة', 'titleEn': 'Founding', 'visible': true},
      },
      'saints': {
        'maximus-domadius': {
          'nameAr': 'القديسان مكسيموس ودوماديوس',
          'nameEn': 'Sts Maximus & Domadius',
          'bioAr': 'سيرة القديسين',
          'bioEn': 'Saints bio',
          'visible': true,
        },
      },
    });

_CountingRepo _buildRepo({
  bool followSeason = false,
  bool bannerEnabled = false,
  String bannerAr = '',
  String bannerLink = '',
  List<Alert>? customAlerts,
  List<Liturgy>? customLiturgies,
  List<Season>? customSeasons,
  Stream<List<Liturgy>>? liturgiesStream,
}) =>
    _CountingRepo(
      _buildSeed(
        followSeason: followSeason,
        bannerEnabled: bannerEnabled,
        bannerAr: bannerAr,
        bannerLink: bannerLink,
      ),
      customAlerts: customAlerts,
      customLiturgies: customLiturgies,
      customSeasons: customSeasons,
      liturgiesStream: liturgiesStream,
      customCategories: const [
        CustomCategory(id: 'cat-1', slug: 'youth', nameAr: 'خدمة الشباب', nameEn: 'Youth', showInNav: true),
      ],
      customEntries: const [
        CategoryEntry(id: 'ent-1', categoryId: 'cat-1', titleAr: 'اجتماع الشباب', titleEn: 'Youth Meeting'),
      ],
      customPages: const [
        CustomPage(
          id: 'pg-1',
          slug: 'guide',
          titleAr: 'دليل الكنيسة',
          titleEn: 'Church Guide',
          showInNav: true,
          featured: true,
        ),
      ],
    );

Widget _shellHomeApp({
  required _CountingRepo repo,
  required ValueNotifier<Locale> localeNotifier,
  Completer<void>? customNavIdleGate,
  DateTime? now,
}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.toString(), isWeb: false, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => const HomePage()),
        ],
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      nowProvider.overrideWith((ref) => Stream.value(now ?? CairoTime.at(2026, 11, 7, 10 * 60))),
      dailyVersesProvider.overrideWith((ref) async => const []),
      if (customNavIdleGate != null) customNavIdleGateProvider.overrideWithValue(() => customNavIdleGate.future),
    ],
    child: ValueListenableBuilder<Locale>(
      valueListenable: localeNotifier,
      builder: (_, locale, _) => MaterialApp.router(
        routerConfig: router,
        locale: locale,
        theme: buildTheme(locale),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  tearDown(ContentReady.resetForTest);

  group('Packet 5C — HomePage below-fold Firestore subscription deferral', () {
    testWidgets(
      'desktop 1280x720 Arabic RTL defers all below-fold streams on first paint and never duplicates on scroll or rebuild',
      (tester) async {
        ContentReady.debugIsWebOverride = true;
        ContentReady.debugAfterIdleOverride = (cb) => cb();

        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _buildRepo(followSeason: false);
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);
        final navIdleGate = Completer<void>();

        await tester.pumpWidget(_shellHomeApp(
          repo: repo,
          localeNotifier: locale,
          customNavIdleGate: navIdleGate,
        ));
        await tester.pump();
        await tester.pump();

        // Above-fold hero renders immediately in Arabic RTL; live bar is OFF by default.
        expect(find.byKey(const Key('homeHero')), findsOneWidget);
        expect(find.byKey(const Key('liveStreamBanner')), findsNothing);

        // Zero below-fold Firestore subscriptions on initial above-fold paint.
        expect(
          (
            repo.alertsCalls,
            repo.liturgiesCalls,
            repo.milestonesCalls,
            repo.saintsCalls,
            repo.categoriesCalls,
            repo.entriesCalls,
            repo.pagesCalls,
          ),
          (0, 0, 0, 0, 0, 0, 0),
        );

        // Even after ContentReady.signal(), below-fold sections remain unsubscribed until scrolled.
        ContentReady.signal();
        await tester.pumpAndSettle();
        expect(
          (
            repo.alertsCalls,
            repo.liturgiesCalls,
            repo.milestonesCalls,
            repo.saintsCalls,
            repo.categoriesCalls,
            repo.entriesCalls,
            repo.pagesCalls,
          ),
          (0, 0, 0, 0, 0, 0, 0),
        );

        final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;

        // Scroll to bring AlertBanner & NextMassCard into view.
        await tester.scrollUntilVisible(
          find.text('تنويه عاجل عن القداس'),
          300,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(repo.alertsCalls, 1);
        expect(repo.liturgiesCalls, 1);
        expect(repo.seasonsCalls, 1);
        expect(find.byType(NextMassCard), findsOneWidget);
        expect(find.text('القداس الأول'), findsOneWidget);

        // Continue scrolling through remaining below-fold discovery sections.
        await tester.scrollUntilVisible(
          find.byKey(const Key('featuredPage-guide')),
          400,
          scrollable: scrollable,
        );
        expect(repo.pagesCalls, 1);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('homePatron-maximus-domadius')),
          400,
          scrollable: scrollable,
        );
        expect(repo.saintsCalls, 1);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('homeMilestone-ms-1')),
          400,
          scrollable: scrollable,
        );
        expect(repo.milestonesCalls, 1);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('dir-cat-youth')),
          400,
          scrollable: scrollable,
        );
        expect(repo.categoriesCalls, 1);
        expect(repo.entriesCalls, 1);

        // Scroll back to top, back to bottom, and rebuild via locale toggle (AR -> EN -> AR).
        final position = tester.state<ScrollableState>(scrollable).position;
        position.jumpTo(0);
        await tester.pumpAndSettle();
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();

        locale.value = const Locale('en');
        await tester.pumpAndSettle();
        locale.value = const Locale('ar');
        await tester.pumpAndSettle();

        // Zero duplicate subscriptions across scroll round-trips and rebuilds.
        expect(
          (
            repo.alertsCalls,
            repo.liturgiesCalls,
            repo.seasonsCalls,
            repo.milestonesCalls,
            repo.saintsCalls,
            repo.categoriesCalls,
            repo.entriesCalls,
            repo.pagesCalls,
          ),
          (1, 1, 1, 1, 1, 1, 1, 1),
        );
      },
    );

    testWidgets(
      'tall viewport 1400x900 keeps all below-fold streams at 0 on frame 1 and activates peeking cards after first frame',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _buildRepo(followSeason: false);
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);
        final navIdleGate = Completer<void>();

        // Frame 1 (initial above-fold first paint): zero below-fold subscriptions.
        await tester.pumpWidget(_shellHomeApp(
          repo: repo,
          localeNotifier: locale,
          customNavIdleGate: navIdleGate,
        ));
        expect(find.byKey(const Key('homeHero')), findsOneWidget);
        expect(
          (
            repo.alertsCalls,
            repo.liturgiesCalls,
            repo.milestonesCalls,
            repo.saintsCalls,
            repo.categoriesCalls,
            repo.entriesCalls,
            repo.pagesCalls,
          ),
          (0, 0, 0, 0, 0, 0, 0),
        );

        // After first frame settles: peeking top-of-body cards activate cleanly,
        // while truly below-fold discovery sections stay unsubscribed until scrolled.
        await tester.pumpAndSettle();
        expect(repo.alertsCalls, 1);
        expect(repo.liturgiesCalls, 1);
        expect(
          (repo.milestonesCalls, repo.saintsCalls, repo.categoriesCalls, repo.entriesCalls, repo.pagesCalls),
          (0, 0, 0, 0, 0),
        );
      },
    );

    testWidgets(
      'mobile 390x740 Arabic RTL surfaces peeking top-of-body cards while deferring below-fold discovery streams until scroll',
      (tester) async {
        tester.view.physicalSize = const Size(390, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _buildRepo(followSeason: false);
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);

        await tester.pumpWidget(_shellHomeApp(repo: repo, localeNotifier: locale));
        await tester.pump();
        await tester.pump();

        expect(find.byKey(const Key('homeHero')), findsOneWidget);
        expect(find.byKey(const Key('liveStreamBanner')), findsNothing);
        // With the compact mobile hero (< 600px minHeight 460), top-of-body
        // alerts/liturgies cards peek at the mobile fold, while truly
        // below-fold discovery streams stay unsubscribed until scrolled.
        expect(
          (
            repo.milestonesCalls,
            repo.saintsCalls,
            repo.categoriesCalls,
            repo.entriesCalls,
            repo.pagesCalls,
          ),
          (0, 0, 0, 0, 0),
        );

        final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(
          find.text('تنويه عاجل عن القداس'),
          150,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();

        expect(repo.alertsCalls, 1);
        expect(repo.liturgiesCalls, 1);
        expect(repo.seasonsCalls, 1);
        expect(find.text('تنويه عاجل عن القداس'), findsOneWidget);
        expect(find.text('القداس الأول'), findsOneWidget);

        // Deep discovery sections still unsubscribed until scrolled near them.
        expect(repo.milestonesCalls, 0);
        expect(repo.categoriesCalls, 0);
        expect(repo.entriesCalls, 0);
      },
    );

    testWidgets(
      'custom-linked announcement banner defers customPages subscription while below the fold',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _buildRepo(
          followSeason: false,
          bannerEnabled: true,
          bannerAr: 'دليل الكنيسة الجديد',
          bannerLink: '/page/guide',
        );
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);
        final navIdleGate = Completer<void>();

        await tester.pumpWidget(_shellHomeApp(
          repo: repo,
          localeNotifier: locale,
          customNavIdleGate: navIdleGate,
        ));
        await tester.pumpAndSettle();

        expect(repo.pagesCalls, 0);

        final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(
          find.text('دليل الكنيسة الجديد'),
          300,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();

        expect(repo.pagesCalls, 1);
        expect(find.text('دليل الكنيسة الجديد'), findsOneWidget);
      },
    );

    testWidgets(
      'above-fold season theme (followSeason: true) still subscribes to seasons while keeping alerts and liturgies deferred',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final holyWeek = Season(
          id: 'hw',
          key: 'holy_week',
          nameAr: 'أسبوع الآلام',
          nameEn: 'Holy Week',
          startsAt: DateTime.utc(2026, 11, 1),
          endsAt: DateTime.utc(2026, 11, 15),
        );
        final repo = _buildRepo(followSeason: true, customSeasons: [holyWeek]);
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);
        final navIdleGate = Completer<void>();

        await tester.pumpWidget(_shellHomeApp(
          repo: repo,
          localeNotifier: locale,
          customNavIdleGate: navIdleGate,
        ));
        await tester.pumpAndSettle();

        // Above-fold season policy (effectiveHeroMotionProvider -> activeThemeProvider) stays active.
        expect(repo.seasonsCalls, 1);
        // Below-fold alerts & liturgies remain deferred.
        expect(repo.alertsCalls, 0);
        expect(repo.liturgiesCalls, 0);
        expect(repo.milestonesCalls, 0);
        expect(repo.saintsCalls, 0);
      },
    );

    testWidgets(
      'preserves loading skeleton and empty state for deferred NextMassCard and empty AlertBanner after scroll',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final liturgiesCtrl = StreamController<List<Liturgy>>();
        addTearDown(liturgiesCtrl.close);
        final repo = _buildRepo(
          followSeason: false,
          customAlerts: const [],
          customSeasons: const [],
          liturgiesStream: liturgiesCtrl.stream,
        );
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);
        final navIdleGate = Completer<void>();

        await tester.pumpWidget(_shellHomeApp(
          repo: repo,
          localeNotifier: locale,
          customNavIdleGate: navIdleGate,
        ));
        await tester.pumpAndSettle();

        expect(repo.liturgiesCalls, 0);
        expect(repo.alertsCalls, 0);

        final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(
          find.byType(NextMassCard),
          350,
          scrollable: scrollable,
        );
        await tester.pump();

        // Subscribed once; loading skeleton visible inside NextMassCard while stream is pending.
        expect(repo.liturgiesCalls, 1);
        expect(repo.alertsCalls, 1);
        expect(find.byType(NextMassCard), findsOneWidget);
        expect(
          find.descendant(of: find.byType(NextMassCard), matching: find.byType(SkeletonBox)),
          findsWidgets,
        );

        // Emit empty liturgies -> EmptyState renders cleanly inside NextMassCard.
        liturgiesCtrl.add(const []);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: find.byType(NextMassCard), matching: find.byType(EmptyState)),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'frame-budgeted activation queue activates at most 1 deferred section per frame and drains remaining visible slots',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _buildRepo(followSeason: false);
        final locale = ValueNotifier<Locale>(const Locale('ar'));
        addTearDown(locale.dispose);

        final activatedInFrame = <Object>[];
        final allActivated = <Object>[];
        HomePage.debugOnDeferredSectionActivated = (key) {
          activatedInFrame.add(key);
          allActivated.add(key);
        };
        addTearDown(() => HomePage.debugOnDeferredSectionActivated = null);

        await tester.pumpWidget(_shellHomeApp(repo: repo, localeNotifier: locale));
        await tester.pumpAndSettle();
        expect(allActivated, isEmpty);

        // Jump straight into the middle of the page so multiple deferred sections enter the viewport at once.
        final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;
        final position = tester.state<ScrollableState>(scrollable).position;
        position.jumpTo(900);

        // Pump frame-by-frame: no single frame may activate more than 1 deferred section.
        for (var frame = 0; frame < 8; frame++) {
          activatedInFrame.clear();
          await tester.pump();
          expect(
            activatedInFrame.length,
            lessThanOrEqualTo(1),
            reason: 'Frame $frame activated ${activatedInFrame.length} sections: $activatedInFrame',
          );
        }

        // After settling, every visible deferred section intersecting the viewport is activated and subscribed at most once.
        await tester.pumpAndSettle();
        final viewportHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
        final visibleDeferredKeys = <String>[];
        for (final element in find
            .byWidgetPredicate(
              (w) =>
                  w is KeyedSubtree &&
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith('deferredHome-'),
              skipOffstage: false,
            )
            .evaluate()) {
          final box = element.findRenderObject();
          if (box is! RenderBox || !box.hasSize || !box.attached || box.size.height <= 0) continue;
          final top = box.localToGlobal(Offset.zero).dy;
          final bottom = top + box.size.height;
          if (top < viewportHeight && bottom > 0) {
            final fullKey = (element.widget.key! as ValueKey<String>).value;
            visibleDeferredKeys.add(fullKey.substring('deferredHome-'.length));
          }
        }
        expect(visibleDeferredKeys.length, greaterThanOrEqualTo(2));
        expect(allActivated, containsAll(visibleDeferredKeys));
        expect(repo.liturgiesCalls, lessThanOrEqualTo(1));
        expect(repo.alertsCalls, lessThanOrEqualTo(1));
        expect(repo.pagesCalls, lessThanOrEqualTo(1));
        expect(repo.saintsCalls, lessThanOrEqualTo(1));
      },
    );
  });
}
