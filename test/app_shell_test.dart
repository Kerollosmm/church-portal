import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Widget _buildTestApp({String initialLocation = '/'}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    errorBuilder: (context, state) => AppShell(
      location: state.uri.toString(),
      isWeb: false,
      child: const Text('NotFoundScreen'),
    ),
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(
          location: state.uri.toString(),
          isWeb: false,
          child: child,
        ),
        routes: [
          GoRoute(path: '/', builder: (context, state) => const Text('HomeScreen')),
          GoRoute(path: '/about', builder: (context, state) => const Text('AboutScreen')),
          GoRoute(path: '/search', builder: (context, state) => const Text('SearchScreen')),
          GoRoute(path: '/notifications', builder: (context, state) => const Text('NotificationsScreen')),
        ],
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('ar'),
      theme: buildTheme(const Locale('ar')),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    ),
  );
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpAndSettle();

  final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
  scaffoldState.openEndDrawer();
  await tester.pumpAndSettle();
  expect(find.byType(Drawer), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('AppDrawer navigation uses hostContext after pop', () {
    testWidgets('nav tile tap closes drawer and navigates without deactivated context error', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await _openDrawer(tester);

      final aboutTile = find.descendant(
        of: find.byType(Drawer),
        matching: find.widgetWithText(ListTile, 'عن الكنيسة'),
      );
      expect(aboutTile, findsOneWidget);
      await tester.tap(aboutTile);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('AboutScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drawer search button closes drawer and navigates to /search', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await _openDrawer(tester);

      await tester.tap(find.byKey(const Key('drawerSearch')));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('SearchScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drawer seal long press closes drawer and navigates to /notifications', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await _openDrawer(tester);

      await tester.longPress(find.byKey(const ValueKey('drawer-seal-open-notifications')));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('NotificationsScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drawer navigation works from GoRouter.errorBuilder outside ShellRoute', (tester) async {
      await tester.pumpWidget(_buildTestApp(initialLocation: '/does-not-exist'));
      await _openDrawer(tester);
      expect(find.text('NotFoundScreen'), findsOneWidget);

      final aboutTile = find.descendant(
        of: find.byType(Drawer),
        matching: find.widgetWithText(ListTile, 'عن الكنيسة'),
      );
      await tester.tap(aboutTile);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('AboutScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
