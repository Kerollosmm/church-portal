import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Riverpod 3 AsyncError retry backoff precedence (ADR-176)', () {
    testWidgets(
      '/search maps AsyncError with isLoading=true to SearchSourcePhase.error and renders ErrorState with retry',
      _testSearchPageRetryBackoffError,
    );
    testWidgets(
      '/search keeps SearchSourcePhase.ready when AsyncValue hasValue during background loading or error',
      _testSearchPageHasValuePrecedence,
    );
    testWidgets(
      'linkedBuiltInState returns waiting=false and AsyncSection renders EmptyState when customPagesProvider is in AsyncError retry backoff',
      _testLinkedBuiltInStateRetryBackoff,
    );
    testWidgets(
      '/admin renders ErrorState with working retry when adminAuthLoadedProvider is in AsyncError retry backoff',
      _testAdminPageAuthRetryBackoff,
    );
  });
}

Map<String, dynamic> _loadSeedRaw() =>
    jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;

Future<void> _pumpFrames(WidgetTester tester, {int count = 6}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void _checkRetryBackoffState(
  AsyncValue<Object?> state, {
  bool? retrying,
  bool? isRefreshing,
}) {
  expect(
    (
      hasValue: state.hasValue,
      hasError: state.hasError,
      isLoading: state.isLoading,
      retrying: retrying == null ? null : state.retrying,
      isRefreshing: isRefreshing == null ? null : state.isRefreshing,
    ),
    (
      hasValue: false,
      hasError: true,
      isLoading: true,
      retrying: retrying,
      isRefreshing: isRefreshing,
    ),
  );
}

void _checkSearchErrorRendered() {
  expect(find.byKey(const Key('site-search-error')), findsOneWidget);
  expect(find.byKey(const Key('site-search-loading')), findsNothing);
  expect(find.byType(SkeletonList), findsNothing);
}

Future<void> _testSearchPageRetryBackoffError(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  var failActivities = true;
  var attempts = 0;
  final repo = _BackoffSearchRepo(
    SeedData(_loadSeedRaw()),
    activitiesStream: () {
      attempts++;
      if (failActivities) {
        // Exception (not Error) triggers Riverpod 3 automatic retry backoff,
        // keeping hasError=true and isLoading=true simultaneously.
        return Stream<List<Activity>>.error(Exception('transient firestore error'));
      }
      return Stream.value(const [
        Activity(id: 'act-ok', titleAr: 'نشاط اختبار', titleEn: 'ZZBackoffHit', category: 'general'),
      ]);
    },
  );

  final container = ProviderContainer(
    // Use a long backoff so the provider stays in retrying/isLoading=true state
    // during assertions without racing timer expiration.
    retry: (retryCount, error) => const Duration(minutes: 5),
    overrides: [repositoryProvider.overrideWithValue(repo)],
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
  router.go('/search?q=ZZBackoffHit');
  await _pumpFrames(tester, count: 12);

  _checkRetryBackoffState(container.read(activitiesProvider), retrying: true);
  expect(container.read(searchIndexProvider).sources.activities, SearchSourcePhase.error);
  _checkSearchErrorRendered();

  // Manual retry via PosterStateCard immediately invalidates and recovers.
  failActivities = false;
  await tester.tap(find.descendant(of: find.byKey(const Key('site-search-error')), matching: find.byType(FilledButton)));
  await _pumpFrames(tester, count: 10);

  expect(attempts, greaterThanOrEqualTo(2));
  expect(find.byKey(const Key('site-search-error')), findsNothing);
  expect(find.byKey(const ValueKey('search-hit-activity-act-ok')), findsOneWidget);
}

Future<void> _testSearchPageHasValuePrecedence(WidgetTester tester) async {
  final ctrl = StreamController<List<Activity>>.broadcast();
  addTearDown(ctrl.close);

  final repo = _BackoffSearchRepo(
    SeedData(_loadSeedRaw()),
    activitiesStream: () => ctrl.stream,
  );
  final container = ProviderContainer(
    retry: (retryCount, error) => const Duration(minutes: 5),
    overrides: [repositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(container.dispose);

  final sub = container.listen(searchIndexProvider, (_, _) {});
  addTearDown(sub.close);

  ctrl.add(const [Activity(id: 'a1', titleAr: 'نشاط', titleEn: 'CachedActivity', category: 'general')]);
  await _pumpFrames(tester);
  expect(container.read(searchIndexProvider).sources.activities, SearchSourcePhase.ready);

  // Subsequent stream error preserves previous data -> stays ready.
  ctrl.addError(Exception('transient drop'));
  await _pumpFrames(tester);
  final state = container.read(activitiesProvider);
  expect(state.hasValue, isTrue);
  expect(state.hasError, isTrue);
  expect(container.read(searchIndexProvider).sources.activities, SearchSourcePhase.ready);
}

Future<void> _testLinkedBuiltInStateRetryBackoff(WidgetTester tester) async {
  final pagesRepo = _BackoffSearchRepo(
    SeedData(_loadSeedRaw()),
    pagesStream: () => Stream<List<CustomPage>>.error(Exception('pages backoff error')),
  );
  final container = ProviderContainer(
    retry: (retryCount, error) => const Duration(minutes: 5),
    overrides: [
      repositoryProvider.overrideWithValue(pagesRepo),
      featuresStreamProvider.overrideWithValue(AsyncData(FeatureSettings.defaults)),
      meetingsProvider.overrideWithValue(const AsyncData(<Meeting>[])),
    ],
  );
  addTearDown(container.dispose);

  ({bool waiting, bool hasPages})? captured;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        home: Scaffold(
          body: PageBody(
            header: const CustomizablePageHeader(
              pageKey: CustomizablePages.education,
              title: 'الاجتماعات',
              icon: Icons.groups_rounded,
            ),
            children: [
              Consumer(
                builder: (context, ref, _) {
                  captured = linkedBuiltInState(ref, BuiltInSections.meetings);
                  return AsyncSection<List<Meeting>>(
                    provider: meetingsProvider,
                    isEmpty: (list) => list.isEmpty,
                    builder: (_, _) => const SizedBox.shrink(),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await _pumpFrames(tester);

  _checkRetryBackoffState(container.read(customPagesProvider));
  expect(captured, (waiting: false, hasPages: false));
  expect(find.byType(EmptyState), findsOneWidget);
  expect(find.byType(SkeletonList), findsNothing);
}

Future<void> _testAdminPageAuthRetryBackoff(WidgetTester tester) async {
  // Construct an AsyncValue with hasValue=false, hasError=true, isLoading=true,
  // isRefreshing=false (matching Riverpod 3 retry backoff state).
  // ignore: invalid_use_of_internal_member
  final backoffError = const AsyncLoading<bool>().copyWithPrevious(
    AsyncError<bool>(Exception('auth script load failed'), StackTrace.empty),
    isRefresh: false,
  );
  _checkRetryBackoffState(backoffError, isRefreshing: false);

  final observer = _InvalidationObserver();
  final container = ProviderContainer(
    observers: [observer],
    overrides: [
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
      adminRepositoryProvider.overrideWithValue(null),
      adminAuthLoadedProvider.overrideWithValue(backoffError),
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
        home: const AdminPage(),
      ),
    ),
  );
  await _pumpFrames(tester);

  expect(find.byType(PosterStateCard), findsOneWidget);
  expect(find.byType(CircularProgressIndicator), findsNothing);
  final retryBtn = find.descendant(of: find.byType(PosterStateCard), matching: find.byType(FilledButton));
  expect(retryBtn, findsOneWidget);

  // Tapping Retry invalidates adminAuthLoadedProvider.
  await tester.tap(retryBtn);
  await _pumpFrames(tester);
  expect(observer.disposedProviders, contains(adminAuthLoadedProvider));
}

final class _InvalidationObserver extends ProviderObserver {
  final List<Object?> disposedProviders = [];

  @override
  void didDisposeProvider(ProviderObserverContext context) {
    disposedProviders.add(context.provider);
  }
}

class _BackoffSearchRepo extends SeedRepository {
  final Stream<List<Activity>> Function()? activitiesStream;
  final Stream<List<CustomPage>> Function()? pagesStream;

  _BackoffSearchRepo(super.seed, {this.activitiesStream, this.pagesStream});

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'activities' && activitiesStream != null
          ? activitiesStream!() as Stream<List<T>>
          : super.watchCollection(collection, fromMap, sort: sort);

  @override
  Stream<List<CustomPage>> pages() => pagesStream?.call() ?? super.pages();
}
