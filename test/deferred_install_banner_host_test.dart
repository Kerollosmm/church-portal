import 'dart:async';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/deferred_action.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _TestInstallEnv implements InstallEnv {
  @override
  String userAgent;
  @override
  String platform;
  @override
  int maxTouchPoints;
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;
  final Map<String, dynamic> storage = {};

  _TestInstallEnv({
    this.userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/122.0.0.0 Mobile Safari/537.36',
    this.platform = 'Linux armv8l',
    this.maxTouchPoints = 5,
  });

  @override
  void clearInstalledSessionFlag() => installedEventReceived = false;
  @override
  Future<bool> promptInstall() async => false;
  @override
  Map<String, dynamic>? readJson(String key) => storage[key] as Map<String, dynamic>?;
  @override
  void writeJson(String key, Map<String, dynamic> data) => storage[key] = data;
  @override
  void remove(String key) => storage.remove(key);
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
}

GoRouter _makeRouter(String initialLocation) => GoRouter(
      initialLocation: initialLocation,
      routes: [
        ShellRoute(
          builder: (_, state, child) => AppShell(location: state.uri.toString(), child: child),
          routes: [
            for (final p in const ['/', '/about', '/admin', '/ask', '/contact', '/notifications', '/search'])
              GoRoute(path: p, builder: (_, _) => Text('Page:$p')),
          ],
        ),
      ],
    );

Widget _buildShellApp({
  required GoRouter router,
  required InstallEnv env,
  bool contentReady = true,
}) =>
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        featuresReadyProvider.overrideWithValue(true),
        contentReadyProvider.overrideWithValue(contentReady),
        installEnvProvider.overrideWithValue(env),
        installSettingsProvider.overrideWithValue(
          const InstallSettings(
            enabled: true,
            titleAr: 'تطبيق الكنيسة',
            titleEn: 'Church App',
            bodyAr: 'ثبّت التطبيق',
            bodyEn: 'Install app',
            androidUrl: 'https://example.com/app.apk',
          ),
        ),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('ar'),
        theme: buildTheme(const Locale('ar')),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
      ),
    );

void _registerHostTests() {
  testWidgets('does not load install_banner chunk on desktop web', (tester) async {
    tester.view.physicalSize = const Size(1366, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final loadedSources = <String>[];
    debugDeferredActionLoader = (source, load) async {
      loadedSources.add(source);
    };

    final env = _TestInstallEnv(
      userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/122.0.0.0 Safari/537.36',
      platform: 'Linux x86_64',
      maxTouchPoints: 0,
    );
    await tester.pumpWidget(_buildShellApp(router: _makeRouter('/'), env: env));
    await tester.pump(const Duration(seconds: 5));

    expect(loadedSources, isNot(contains('install_banner')));
    expect(find.byType(InstallBanner), findsNothing);
  });

  testWidgets('does not load install_banner chunk on suppressed routes', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final loadedSources = <String>[];
    debugDeferredActionLoader = (source, load) async {
      loadedSources.add(source);
    };

    for (final path in const ['/admin', '/ask', '/contact', '/notifications', '/search']) {
      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: _buildShellApp(router: _makeRouter(path), env: _TestInstallEnv()),
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      expect(loadedSources, isNot(contains('install_banner')), reason: 'suppressed on $path');
      expect(find.byType(InstallBanner), findsNothing, reason: 'no banner on $path');
    }
  });

  testWidgets('loads chunk behind 4s delay and mounts InstallBanner on eligible mobile web', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final loadedSources = <String>[];
    debugDeferredActionLoader = (source, load) async {
      loadedSources.add(source);
    };

    await tester.pumpWidget(_buildShellApp(router: _makeRouter('/'), env: _TestInstallEnv()));
    await tester.pump();
    expect(loadedSources, contains('install_banner'));
    expect(find.byType(InstallBanner), findsNothing);

    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(InstallBanner), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(InstallBanner), findsOneWidget);
    expect(find.text('تطبيق الكنيسة'), findsOneWidget);
  });

  testWidgets('keeps banner unmounted if user navigates to suppressed route during 4s window', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    debugDeferredActionLoader = (source, load) async {};
    final router = _makeRouter('/');
    await tester.pumpWidget(_buildShellApp(router: router, env: _TestInstallEnv()));
    await tester.pump(const Duration(seconds: 2));

    router.go('/search');
    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(InstallBanner), findsNothing);
  });

  testWidgets('fails silently without reload loop when chunk load fails offline', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var loadAttempts = 0;
    var reloadAttempts = 0;
    debugDeferredActionLoader = (source, load) async {
      loadAttempts++;
      throw DeferredLoadException('Loading install_banner failed: network error');
    };
    debugDeferredActionAttemptReload = (error) {
      reloadAttempts++;
      return false;
    };

    await tester.pumpWidget(_buildShellApp(router: _makeRouter('/'), env: _TestInstallEnv()));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();

    expect(loadAttempts, 1);
    expect(reloadAttempts, 1);
    expect(find.byType(InstallBanner), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await AppShell.preloadInstallBannerForTest();
  });

  setUp(() {
    debugInstallBannerIsWeb = true;
  });

  tearDown(() {
    debugInstallBannerIsWeb = null;
    debugDeferredActionLoader = null;
    debugDeferredActionAttemptReload = null;
  });

  group('AppShell deferred InstallBanner host', _registerHostTests);
}
