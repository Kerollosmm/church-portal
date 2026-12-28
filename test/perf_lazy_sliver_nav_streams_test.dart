import 'dart:async';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Repository that records every stream subscription opened against it and
/// exposes controllers to push live updates to custom collections.
class _TrackingRepository implements ContentRepository {
  final Set<String> subscribed = {};

  final _settings = StreamController<ChurchSettings>.broadcast();
  final _features = StreamController<FeatureSettings>.broadcast();
  final _alerts = StreamController<List<Alert>>.broadcast();
  final _seasons = StreamController<List<Season>>.broadcast();
  final _liturgies = StreamController<List<Liturgy>>.broadcast();
  final _milestones = StreamController<List<Milestone>>.broadcast();
  final _saints = StreamController<List<Saint>>.broadcast();
  final _categories = StreamController<List<CustomCategory>>.broadcast();
  final _entries = StreamController<List<CategoryEntry>>.broadcast();
  final _pages = StreamController<List<CustomPage>>.broadcast();

  ChurchSettings currentSettings = const ChurchSettings(
    nameAr: 'كنيسة الشهيد',
    nameEn: 'St. George Church',
    addressAr: 'القاهرة',
    addressEn: 'Cairo',
  );
  FeatureSettings currentFeatures = FeatureSettings.defaults;
  List<Milestone> currentMilestones = const [
    Milestone(id: 'm1', year: 1990, titleAr: 'تأسيس الكنيسة', titleEn: 'Church Founded'),
  ];
  List<Saint> currentSaints = const [
    Saint(id: 's1', nameAr: 'مارجرجس', nameEn: 'St. George', bioAr: 'سيرة', bioEn: 'Bio'),
  ];
  List<CustomCategory> currentCategories = const [
    CustomCategory(id: 'c1', slug: 'youth', nameAr: 'الشباب', nameEn: 'Youth', showInNav: true),
  ];
  List<CategoryEntry> currentEntries = const [
    CategoryEntry(id: 'e1', categoryId: 'c1', titleAr: 'اجتماع الشباب', titleEn: 'Youth Meeting'),
  ];
  List<CustomPage> currentPages = const [
    CustomPage(
      id: 'p1',
      slug: 'retreat',
      titleAr: 'خلوة روحية',
      titleEn: 'Spiritual Retreat',
      placement: PagePlacements.nav,
      featured: true,
    ),
  ];

  Stream<T> _track<T>(String name, T Function() initial, Stream<T> updates) {
    return Stream<T>.multi((controller) {
      subscribed.add(name);
      controller.add(initial());
      final sub = updates.listen(controller.add, onError: controller.addError);
      controller.onCancel = sub.cancel;
    });
  }

  void pushPages(List<CustomPage> next) {
    currentPages = next;
    _pages.add(next);
  }

  void pushCategories(List<CustomCategory> next) {
    currentCategories = next;
    _categories.add(next);
  }

  void pushEntries(List<CategoryEntry> next) {
    currentEntries = next;
    _entries.add(next);
  }

  void dispose() {
    for (final c in <StreamController<dynamic>>[
      _settings,
      _features,
      _alerts,
      _seasons,
      _liturgies,
      _milestones,
      _saints,
      _categories,
      _entries,
      _pages,
    ]) {
      unawaited(c.close());
    }
  }

  @override
  bool get isLive => true;

  @override
  ChurchSettings? get initialSettings => null;

  @override
  FeatureSettings? get initialFeatures => null;
  @override
  ValueListenable<bool> get servingSeed => ValueNotifier<bool>(false);
  @override
  Stream<ChurchSettings> settings() => _track('settings/church', () => currentSettings, _settings.stream);
  @override
  Stream<FeatureSettings> features() => _track('settings/features', () => currentFeatures, _features.stream);
  @override
  Stream<List<Alert>> alerts() => _track('alerts', () => const [], _alerts.stream);
  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async =>
      const NewsArchivePage(items: []);
  @override
  Stream<List<Season>> seasons() => _track('seasons', () => const [], _seasons.stream);
  @override
  Stream<List<Liturgy>> liturgies() => _track('liturgies', () => const [], _liturgies.stream);
  @override
  Stream<List<Meeting>> meetings() => _track('meetings', () => const [], const Stream.empty());
  @override
  Stream<List<Activity>> activities() => _track('activities', () => const [], const Stream.empty());
  @override
  Stream<List<Facility>> facilities() => _track('facilities', () => const [], const Stream.empty());
  @override
  Stream<List<Priest>> priests() => _track('priests', () => const [], const Stream.empty());
  @override
  Stream<List<Milestone>> milestones() => _track('milestones', () => currentMilestones, _milestones.stream);
  @override
  Stream<List<Saint>> saints() => _track('saints', () => currentSaints, _saints.stream);
  @override
  Stream<List<CustomCategory>> categories() => _track('categories', () => currentCategories, _categories.stream);
  @override
  Stream<List<CategoryEntry>> entries() => _track('entries', () => currentEntries, _entries.stream);
  @override
  Stream<List<CustomPage>> pages() => _track('pages', () => currentPages, _pages.stream);
  @override
  Stream<List<T>> watchCustomCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap,
  ) =>
      Stream.value(const []);
  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) =>
      Stream.value(fallback);
  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async =>
      ContactSubmitResult.sent;
  @override
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  }) async =>
      true;
}

class _BuildCounter extends StatelessWidget {
  final VoidCallback onBuild;
  final Widget child;
  const _BuildCounter({required this.onBuild, required this.child});

  @override
  Widget build(BuildContext context) {
    onBuild();
    return child;
  }
}

void main() {
  tearDown(ContentReady.resetForTest);

  testWidgets('cold load of / opens at most 5 above-the-fold streams on frame 1 and mounts below-the-fold on scroll',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = _TrackingRepository();
    addTearDown(repo.dispose);

    final idleGate = Completer<void>();

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        ShellRoute(
          builder: (context, state, child) => AppShell(location: state.uri.toString(), child: child),
          routes: [
            GoRoute(path: '/', builder: (_, _) => const HomePage()),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWith((ref) => Stream.value(DateTime(2026, 12, 11, 10, 0))),
          dailyVersesProvider.overrideWith((ref) async => const []),
          customNavIdleGateProvider.overrideWithValue(() => idleGate.future),
        ],
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Frame 1: at most 5 above-the-fold streams; zero below-the-fold or custom streams.
    expect(
      repo.subscribed,
      everyElement(isIn({'settings/church', 'settings/features', 'seasons', 'liturgies', 'alerts'})),
    );
    expect(repo.subscribed.length, lessThanOrEqualTo(5));
    expect(repo.subscribed, isNot(contains('milestones')));
    expect(repo.subscribed, isNot(contains('saints')));
    expect(repo.subscribed, isNot(contains('categories')));
    expect(repo.subscribed, isNot(contains('entries')));
    expect(repo.subscribed, isNot(contains('pages')));

    // Releasing idle gate attaches custom nav pages link without scrolling,
    // while desktop Services menu keeps categories/entries unsubscribed until
    // opened or scrolled into the Home directory.
    idleGate.complete();
    await tester.pump();
    await tester.pump();
    expect(repo.subscribed, contains('pages'));
    expect(repo.subscribed, isNot(contains('categories')));
    expect(repo.subscribed, isNot(contains('entries')));
    expect(find.text('Spiritual Retreat'), findsOneWidget);

    // Below-the-fold milestones and saints remain inactive until the user scrolls down.
    expect(repo.subscribed, isNot(contains('milestones')));
    expect(repo.subscribed, isNot(contains('saints')));

    // Scroll down to mount below-the-fold sections lazily.
    final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('homePatron-s1')),
      400,
      scrollable: scrollable,
    );
    expect(repo.subscribed, contains('saints'));

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('homeMilestone-m1')),
      400,
      scrollable: scrollable,
    );
    expect(repo.subscribed, contains('milestones'));

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('dir-cat-youth')),
      200,
      scrollable: scrollable,
    );
    expect(repo.subscribed, containsAll(['categories', 'entries']));
    expect(find.byKey(const ValueKey('dir-cat-youth')), findsOneWidget);
  });

  testWidgets('updates to custom pages, categories, and entries rebuild only leaf nav widgets, not AppShell or HomePage',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = _TrackingRepository();
    addTearDown(repo.dispose);

    var shellHostBuilds = 0;
    var homeChildBuilds = 0;

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        ShellRoute(
          builder: (context, state, child) => _BuildCounter(
            onBuild: () => shellHostBuilds++,
            child: AppShell(location: state.uri.toString(), child: child),
          ),
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => _BuildCounter(
                onBuild: () => homeChildBuilds++,
                child: const HomePage(),
              ),
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWith((ref) => Stream.value(DateTime(2026, 12, 11, 10, 0))),
          dailyVersesProvider.overrideWith((ref) async => const []),
        ],
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Spiritual Retreat'), findsOneWidget);

    final shellBuildsBefore = shellHostBuilds;
    final homeBuildsBefore = homeChildBuilds;

    // Push updates to pages, categories, and entries.
    repo.pushPages(const [
      CustomPage(
        id: 'p1',
        slug: 'retreat',
        titleAr: 'خلوة محدثة',
        titleEn: 'Updated Retreat',
        placement: PagePlacements.nav,
        featured: true,
      ),
    ]);
    repo.pushCategories(const [
      CustomCategory(id: 'c1', slug: 'youth', nameAr: 'الشباب', nameEn: 'Youth Updated', showInNav: true),
    ]);
    repo.pushEntries(const [
      CategoryEntry(id: 'e1', categoryId: 'c1', titleAr: 'اجتماع محدث', titleEn: 'Updated Meeting'),
    ]);
    await tester.pump();
    await tester.pump();

    // Leaf custom nav updated to the new label without rebuilding AppShell or HomePage.
    expect(find.text('Updated Retreat'), findsOneWidget);
    expect(shellHostBuilds, shellBuildsBefore);
    expect(homeChildBuilds, homeBuildsBefore);
  });

  test('ContentReady.isWeb gates customNavReadyProvider behind ContentReady.whenIdle', () async {
    ContentReady.debugIsWebOverride = true;
    ContentReady.debugAfterIdleOverride = (cb) => cb();

    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(customNavReadyProvider), isFalse);

    ContentReady.signal();
    await Future<void>.delayed(Duration.zero);

    expect(container.read(customNavReadyProvider), isTrue);
  });
}
