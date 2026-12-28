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
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:church_portal/ui/widgets/milestone_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _loadSeed() => SeedData(
      jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>,
    );

final _fixedNow = CairoTime.at(2026, 11, 1, 12 * 60);

Future<SeedData> _pumpHome(
  WidgetTester tester, {
  Size surfaceSize = const Size(390, 844),
  Locale locale = const Locale('ar'),
  FeatureSettings features = FeatureSettings.defaults,
  bool settingsError = false,
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final seed = _loadSeed();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        featuresProvider.overrideWithValue(features),
        nowProvider.overrideWith((_) => Stream.value(_fixedNow)),
        if (settingsError)
          settingsProvider.overrideWithStream((_) => Stream.error(Exception('offline'))),
      ],
      child: MaterialApp(
        locale: locale,
        theme: buildTheme(locale),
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
    surfaceSize: const Size(800, 1400),
    locale: const Locale('en'),
    features: const FeatureSettings(homeOrder: [HomeBlocks.map]),
    settingsError: true,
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
    testWidgets('navigating to an unknown route renders NotFoundPage via deferred router page', _expectNotFoundRoute);
  });
}
