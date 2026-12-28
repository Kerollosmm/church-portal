import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/not_found_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/deferred_loader.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:church_portal/ui/widgets/milestone_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _loadSeed() => SeedData(
      jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>,
    );

final _fixedNow = CairoTime.at(2026, 11, 1, 12 * 60);

class _HomePumpConfig {
  final Size surfaceSize;
  final Locale locale;
  final FeatureSettings features;
  final bool settingsError;

  const _HomePumpConfig({
    this.surfaceSize = const Size(390, 844),
    this.locale = const Locale('ar'),
    this.features = FeatureSettings.defaults,
    this.settingsError = false,
  });
}

Future<SeedData> _pumpHome(
  WidgetTester tester, [
  _HomePumpConfig config = const _HomePumpConfig(),
]) async {
  await tester.binding.setSurfaceSize(config.surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final seed = _loadSeed();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        featuresProvider.overrideWithValue(config.features),
        nowProvider.overrideWith((_) => Stream.value(_fixedNow)),
        if (config.settingsError)
          settingsProvider.overrideWithStream((_) => Stream.error(Exception('offline'))),
      ],
      child: MaterialApp(
        locale: config.locale,
        theme: buildTheme(config.locale),
        home: const Scaffold(body: HomePage()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return seed;
}

Future<void> _expectMapLoadsOnScroll(WidgetTester tester) async {
  await _pumpHome(tester);
  // Initially below the fold on mobile, so ChurchMap is not mounted yet.
  expect(find.byType(ChurchMap), findsNothing);

  await tester.scrollUntilVisible(
    find.byType(ChurchMap),
    400,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  expect(find.byType(ChurchMap), findsOneWidget);
}

Future<void> _expectMapErrorCard(WidgetTester tester) async {
  await _pumpHome(
    tester,
    const _HomePumpConfig(
      surfaceSize: Size(800, 1400),
      locale: Locale('en'),
      features: FeatureSettings(homeOrder: [HomeBlocks.map]),
      settingsError: true,
    ),
  );
  expect(find.byKey(const Key('homeMapError')), findsOneWidget);
  expect(find.byType(ChurchMap), findsNothing);
}

Future<void> _expectMilestonesLoadOnScroll(WidgetTester tester) async {
  final seed = await _pumpHome(tester);
  final firstKey = ValueKey('homeMilestone-${seed.milestones.first.id}');
  expect(find.byType(MilestoneCard), findsNothing);

  await tester.scrollUntilVisible(
    find.byKey(firstKey),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  expect(find.byKey(firstKey), findsOneWidget);
  expect(find.byType(MilestoneCard), findsWidgets);
}

Future<void> _expectCustomLoadingPlaceholderAndRetry(WidgetTester tester) async {
  var attempt = 0;
  Completer<void> pending = Completer<void>();
  Future<void> load() {
    attempt++;
    return attempt == 1 ? pending.future : Future<void>.value();
  }

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DeferredLoader(
          source: 'map_embed',
          loadLibrary: load,
          loadingPlaceholder: const SizedBox(key: Key('customSkeleton'), height: 300),
          builder: (_) => const Text('loaded-map'),
        ),
      ),
    ),
  );

  expect(find.byKey(const Key('customSkeleton')), findsOneWidget);
  expect(tester.getSize(find.byKey(const Key('customSkeleton'))).height, 300);
  expect(find.byType(BootSafeSpinner), findsNothing);

  pending.completeError(Exception('offline'));
  await tester.pumpAndSettle();
  expect(find.byType(ErrorState), findsOneWidget);

  await tester.tap(find.byIcon(Icons.refresh));
  await tester.pumpAndSettle();
  expect(find.text('loaded-map'), findsOneWidget);
}

Future<void> _expectNotFoundRoute(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1000, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final seed = _loadSeed();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        nowProvider.overrideWith((_) => Stream.value(_fixedNow)),
        routerProvider.overrideWith(
          (ref) => buildAppRouter(ref, isWeb: true, initialLocation: '/does-not-exist-404'),
        ),
      ],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp.router(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          routerConfig: ref.watch(routerProvider),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(find.byType(NotFoundPage), findsOneWidget);
  expect(find.byKey(const Key('notFoundWatermark')), findsOneWidget);
  expect(find.byKey(const Key('notFoundHomeButton')), findsOneWidget);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Deferred Home widgets & NotFoundPage routing', () {
    testWidgets('scrolling to HomeBlocks.map loads ChurchMap on demand', _expectMapLoadsOnScroll);
    testWidgets('HomeBlocks.map renders Key(homeMapError) when settingsProvider errors', _expectMapErrorCard);
    testWidgets('scrolling to _MilestonesBlock loads MilestoneCard with homeMilestone keys', _expectMilestonesLoadOnScroll);
    testWidgets('DeferredLoader preserves custom loadingPlaceholder height and keeps retry', _expectCustomLoadingPlaceholderAndRetry);
    testWidgets('navigating to an unknown route renders NotFoundPage via deferred router page', _expectNotFoundRoute);
  });
}
