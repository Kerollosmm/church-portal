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

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  group('Deferred Home widgets & NotFoundPage routing', () {
    testWidgets('scrolling to HomeBlocks.map loads ChurchMap on demand', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final seed = _loadSeed();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: HomePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially below the fold on mobile, so ChurchMap is not mounted yet.
      expect(find.byType(ChurchMap), findsNothing);

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byType(ChurchMap),
        400,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      expect(find.byType(ChurchMap), findsOneWidget);
    });

    testWidgets('HomeBlocks.map renders Key(homeMapError) when settingsProvider errors', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final seed = _loadSeed();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresProvider.overrideWithValue(const FeatureSettings(homeOrder: [HomeBlocks.map])),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
            settingsProvider.overrideWithStream((_) => Stream.error(Exception('offline'))),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: HomePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('homeMapError')), findsOneWidget);
      expect(find.byType(ChurchMap), findsNothing);
    });

    testWidgets('scrolling to _MilestonesBlock loads MilestoneCard with homeMilestone keys', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final seed = _loadSeed();
      final firstId = seed.milestones.first.id;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: HomePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MilestoneCard), findsNothing);

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('homeMilestone-$firstId')),
        300,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('homeMilestone-$firstId')), findsOneWidget);
      expect(find.byType(MilestoneCard), findsWidgets);
    });

    testWidgets('navigating to an unknown route renders NotFoundPage via deferred router page', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final seed = _loadSeed();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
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
    });
  });
}
