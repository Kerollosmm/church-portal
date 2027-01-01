import 'dart:async';

import 'package:church_portal/core/connectivity_env.dart';
import 'package:church_portal/core/deferred_chunk_loader.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/app_release_fetch_web.dart' as app_release_web;
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/app_latest_release_card.dart';
import 'package:church_portal/ui/widgets/app_latest_release_section.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/deferred_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

UpdateManifest _testManifest({
  String version = '1.5.2',
  int build = 19,
  String publishedAt = '2026-12-23T12:33:35.090Z',
  Map<String, ApkAsset>? apks,
}) =>
    UpdateManifest(
      schema: 1,
      version: version,
      build: build,
      minSupportedBuild: 8,
      publishedAt: publishedAt,
      notesAr: '',
      notesEn: '',
      certSha256: 'abc',
      apks: apks ??
          const {
            'arm64-v8a': ApkAsset(
              url: 'https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.5.2/church-portal-arm64.apk',
              sha256: 's1',
              size: 15701769,
            ),
            'armeabi-v7a': ApkAsset(
              url: 'https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.5.2/church-portal-arm32.apk',
              sha256: 's2',
              size: 15350045,
            ),
          },
    );

Widget _app(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await AppLatestReleaseSection.preloadInstallGuideForTest();
  });
  _registerCardStateTests();
  _registerCardResponsiveTests();
  _registerSectionTests();
  _registerHomePageVisibilityTests();
  _registerAdminTests();
}

void _registerCardStateTests() {
  group('AppLatestReleaseCard states', () {
    testWidgets('shows loading skeleton while fetching', _testLoadingState);
    testWidgets('shows calm error state with 48px retry button and recovers callback', _testErrorState);
    testWidgets('renders version without build badge, Cairo publish date, and simplified download buttons with sizes', _testLoadedState);
    testWidgets('renders English version without build badge and simplified download buttons with sizes', _testLoadedStateEnglish);
    testWidgets('shows calm notice when apks map has no safe URLs', (tester) async {
      await _pumpCardWithApks(tester, const {
        'arm64-v8a': ApkAsset(url: 'javascript:alert(1)', sha256: '', size: 100),
      });
      expect(find.byKey(const ValueKey('app-release-no-links')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-download-arm64')), findsNothing);
      expect(find.byKey(const ValueKey('app-release-download-arm32')), findsNothing);
    });
    testWidgets('only renders present safe ABI button when one ABI is missing', (tester) async {
      await _pumpCardWithApks(tester, const {
        'arm64-v8a': ApkAsset(url: 'https://example.com/arm64.apk', sha256: '', size: 1024 * 1024 * 15),
      });
      expect(find.byKey(const ValueKey('app-release-download-arm64')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-download-arm32')), findsNothing);
    });
  });
}

Future<void> _pumpCardWithApks(WidgetTester tester, Map<String, ApkAsset> apks) async {
  await tester.pumpWidget(_app(AppLatestReleaseCard(manifest: _testManifest(apks: apks))));
  await tester.pumpAndSettle();
}

Future<void> _testLoadingState(WidgetTester tester) async {
  await tester.pumpWidget(_app(const AppLatestReleaseCard(loading: true)));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-loading')), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-card')), findsNothing);
}

Future<void> _testErrorState(WidgetTester tester) async {
  var retried = 0;
  await tester.pumpWidget(_app(AppLatestReleaseCard(
    error: Exception('offline'),
    onRetry: () => retried++,
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-error')), findsOneWidget);
  expect(find.text('تعذر تحميل بيانات الإصدار'), findsOneWidget);
  expect(find.textContaining('version.json'), findsNothing);
  final retryBtn = find.text('إعادة المحاولة');
  expect(retryBtn, findsOneWidget);
  final btnBox = tester.getSize(find.byType(FilledButton));
  expect(btnBox.height, greaterThanOrEqualTo(48));
  expect(btnBox.width, greaterThanOrEqualTo(48));
  await tester.tap(retryBtn);
  expect(retried, 1);

  await tester.pumpWidget(_app(
    AppLatestReleaseCard(error: Exception('SocketException: 503'), onRetry: () {}),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  expect(find.text('Unable to load release info'), findsOneWidget);
  expect(find.textContaining('version.json'), findsNothing);
  expect(find.textContaining('SocketException'), findsNothing);
}

Future<void> _testLoadedState(WidgetTester tester) async {
  final downloaded = <String>[];
  final m = _testManifest();
  await tester.pumpWidget(_app(AppLatestReleaseCard(
    manifest: m,
    readOnlyNote: true,
    onRefresh: () {},
    onDownload: (url) async => downloaded.add(url),
  )));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-version')), findsOneWidget);
  expect(find.textContaining('1.5.2'), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-build')), findsNothing);
  expect(find.textContaining('البناء'), findsNothing);
  expect(find.textContaining('19'), findsNothing);
  expect(find.textContaining('23 ديسمبر 2026'), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-readonly-badge')), findsOneWidget);

  final arm64Btn = find.byKey(const ValueKey('app-release-download-arm64'));
  final arm32Btn = find.byKey(const ValueKey('app-release-download-arm32'));
  expect(arm64Btn, findsOneWidget);
  expect(arm32Btn, findsOneWidget);
  expect(find.descendant(of: arm64Btn, matching: find.text('هاتف جديد')), findsOneWidget);
  expect(find.descendant(of: arm32Btn, matching: find.text('هاتف قديم')), findsOneWidget);
  expect(find.descendant(of: arm64Btn, matching: find.textContaining('15.0')), findsOneWidget);
  expect(find.descendant(of: arm32Btn, matching: find.textContaining('14.6')), findsOneWidget);
  expect(find.textContaining('م.ب'), findsNWidgets(2));
  expect(find.textContaining('arm64-v8a'), findsNothing);
  expect(find.textContaining('armeabi-v7a'), findsNothing);
  expect(tester.getSize(arm64Btn).height, greaterThanOrEqualTo(48));
  expect(tester.getSize(arm32Btn).height, greaterThanOrEqualTo(48));
  expect(tester.getSize(find.byKey(const ValueKey('app-release-refresh'))).height, greaterThanOrEqualTo(48));

  await tester.tap(arm64Btn);
  await tester.tap(arm32Btn);
  expect(downloaded, [m.apks['arm64-v8a']!.url, m.apks['armeabi-v7a']!.url]);
}

Future<void> _testLoadedStateEnglish(WidgetTester tester) async {
  await tester.pumpWidget(_app(
    AppLatestReleaseCard(manifest: _testManifest()),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('app-release-version')), findsOneWidget);
  expect(find.textContaining('1.5.2'), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-build')), findsNothing);
  expect(find.textContaining('Build'), findsNothing);
  expect(find.text('New phone'), findsOneWidget);
  expect(find.text('Older phone'), findsOneWidget);
  expect(find.textContaining('15.0'), findsOneWidget);
  expect(find.textContaining('14.6'), findsOneWidget);
  expect(find.textContaining('MB'), findsNWidgets(2));
  expect(find.textContaining('arm64-v8a'), findsNothing);
  expect(find.textContaining('armeabi-v7a'), findsNothing);
}

void _registerCardResponsiveTests() {
  testWidgets(
    'AppLatestReleaseCard responsive without overflow at 320, 400, 1400 px in AR (RTL) and EN (LTR) + 1.6x scale',
    (tester) async {
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      for (final width in const [320.0, 400.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        for (final scale in const [1.0, 1.6]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (final locale in const [Locale('ar'), Locale('en')]) {
            await tester.pumpWidget(_app(
              AppLatestReleaseCard(
                manifest: _testManifest(),
                readOnlyNote: true,
                onRefresh: () {},
              ),
              locale: locale,
            ));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$width/$scale/$locale');
          }
        }
      }
    },
  );
}

void _registerSectionTests() {
  group('AppLatestReleaseSection (public)', () {
    testWidgets(
      'hides when installSettings.enabled is false on mobile web',
      (tester) => _expectSectionHidden(tester, installEnabled: false),
    );
    testWidgets(
      'hides when Sections.appRelease is false on mobile web',
      (tester) => _expectSectionHidden(tester, sectionEnabled: false),
    );
    testWidgets(
      'hides completely on native (!kIsWeb) at mobile widths without fetching',
      _testSectionHiddenOnNative,
    );
    testWidgets(
      'hides completely on tablet and desktop web (>= 600) without fetching',
      _testSectionHiddenOnWideWeb,
    );
    testWidgets(
      'shows on mobile web (< 600) with simplified labels and no build badge',
      _testSectionVisibleOnMobileWeb,
    );
    testWidgets(
      'hides on iPhone, iPad, and iPadOS desktop-mode Safari browsers without fetching',
      _testSectionHiddenOnIosBrowsers,
    );
    testWidgets('transitions loading -> error -> retry -> loaded cleanly on mobile web', _testSectionLifecycle);
    testWidgets(
      'tapping arm64 or arm32 button launches APK download and opens 5-step install guide with matched size',
      _testSectionDownloadOpensInstallGuide,
    );
    testWidgets(
      'guards download and install guide as one operation across rapid or cross-ABI taps while loading',
      _testSectionDownloadDeduplicatesDoubleTap,
    );
    testWidgets(
      'scopes deferred action guard to mounted section context so replacement instance is not suppressed',
      _testSectionGuardScopedToMountedContext,
    );
    testWidgets(
      'preserves explicit onDownload override without opening default install guide',
      _testSectionExplicitOnDownloadOverride,
    );
    testWidgets(
      'Retry on online DeferredLoadException triggers page reload without invalidating provider',
      _testSectionRetryForceReloadsOnOnlineDeferredError,
    );
    testWidgets(
      'Retry falls back to provider invalidation when forceReload returns false, offline, or non-deferred error',
      _testSectionRetryFallbacks,
    );
  });

  group('app_release_fetch_web deferred chunk recovery', () {
    test('triggers stale-chunk reload, reports to Sentry, and rethrows on reload-triggered and reload-suppressed failures',
        () async {
      final captured = <(Object, Map<String, String>)>[];
      final reloadCalls = <Object>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));
      addTearDown(() {
        ErrorReporting.debugSink = null;
        debugLoadHeadlessDeferredChunkOverride = null;
        debugReloadHeadlessDeferredChunkOverride = null;
      });

      final staleErr = DeferredLoadException('part main.dart.js_12.part.js not loaded');
      debugLoadHeadlessDeferredChunkOverride = (section, _) async {
        expect(section, 'app_release');
        throw staleErr;
      };
      debugReloadHeadlessDeferredChunkOverride = (e) {
        reloadCalls.add(e);
        return true;
      };

      await expectLater(app_release_web.fetchLatestAppRelease(), throwsA(same(staleErr)));
      expect(reloadCalls, [same(staleErr)]);
      expect(captured, hasLength(1));
      expect(captured.single.$2['section'], 'app_release');
      expect(captured.single.$2['source'], 'deferred_chunk_reload');

      // Reload suppressed (e.g. offline or reload budget spent) -> source: deferred_chunk + rethrow.
      captured.clear();
      reloadCalls.clear();
      debugReloadHeadlessDeferredChunkOverride = (e) {
        reloadCalls.add(e);
        return false;
      };

      await expectLater(app_release_web.fetchLatestAppRelease(), throwsA(same(staleErr)));
      expect(reloadCalls, [same(staleErr)]);
      expect(captured, hasLength(1));
      expect(captured.single.$2['section'], 'app_release');
      expect(captured.single.$2['source'], 'deferred_chunk');
    });
  });
}

class _FakeInstallEnv extends InstallEnv {
  @override
  final String userAgent;
  @override
  final String platform;
  @override
  final int maxTouchPoints;

  const _FakeInstallEnv({
    required this.userAgent,
    this.platform = '',
    this.maxTouchPoints = 0,
  });

  @override
  bool get isStandalone => false;
  @override
  bool get hasDeferredPrompt => false;
  @override
  bool get installedEventReceived => false;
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

Future<void> _testSectionHiddenOnIosBrowsers(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  const iosEnvs = [
    _FakeInstallEnv(
      userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
      platform: 'iPhone',
      maxTouchPoints: 5,
    ),
    _FakeInstallEnv(
      userAgent: 'Mozilla/5.0 (iPad; CPU OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
      platform: 'iPad',
      maxTouchPoints: 5,
    ),
    _FakeInstallEnv(
      userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.4 Safari/605.1.15',
      platform: 'MacIntel',
      maxTouchPoints: 5,
    ),
  ];

  for (final env in iosEnvs) {
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        installEnvProvider.overrideWithValue(env),
        installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
        appReleaseLoaderProvider.overrideWithValue(() async => throw StateError('should not fetch on iOS')),
      ],
      child: _app(const AppLatestReleaseSection(isWebOverride: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing, reason: env.userAgent);
    expect(find.byKey(const ValueKey('app-release-card')), findsNothing, reason: env.userAgent);
    expect(tester.getSize(find.byType(AppLatestReleaseSection)), Size.zero, reason: env.userAgent);
  }
}

Future<void> _testSectionHiddenOnNative(WidgetTester tester) async {
  addTearDown(tester.view.reset);
  for (final isWebOverride in const [null, false]) {
    for (final width in const [320.0, 390.0, 599.0]) {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
          appReleaseLoaderProvider.overrideWithValue(
            () async => throw StateError('should not fetch on native at $width'),
          ),
        ],
        child: _app(AppLatestReleaseSection(isWebOverride: isWebOverride)),
      ));
      await tester.pumpAndSettle();
      final reason = 'isWebOverride=$isWebOverride width=$width';
      expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing, reason: reason);
      expect(find.byKey(const ValueKey('app-release-card')), findsNothing, reason: reason);
      expect(tester.getSize(find.byType(AppLatestReleaseSection)), Size.zero, reason: reason);
    }
  }
}

Future<void> _testSectionHiddenOnWideWeb(WidgetTester tester) async {
  addTearDown(tester.view.reset);
  for (final width in const [600.0, 768.0, 1024.0, 1400.0]) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
        appReleaseLoaderProvider.overrideWithValue(() async => throw StateError('should not fetch at $width')),
      ],
      child: _app(const AppLatestReleaseSection(isWebOverride: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing, reason: 'width=$width');
    expect(find.byKey(const ValueKey('app-release-card')), findsNothing, reason: 'width=$width');
    expect(tester.getSize(find.byType(AppLatestReleaseSection)), Size.zero, reason: 'width=$width');
  }
}

Future<void> _testSectionVisibleOnMobileWeb(WidgetTester tester) async {
  addTearDown(tester.view.reset);
  for (final width in const [320.0, 390.0, 599.0]) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
        appReleaseLoaderProvider.overrideWithValue(() async => _testManifest()),
      ],
      child: _app(const AppLatestReleaseSection(isWebOverride: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-app-release-section')), findsOneWidget, reason: 'width=$width');
    expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget, reason: 'width=$width');
    expect(find.byKey(const ValueKey('app-release-version')), findsOneWidget, reason: 'width=$width');
    expect(find.byKey(const ValueKey('app-release-build')), findsNothing, reason: 'width=$width');
    expect(find.text('هاتف جديد'), findsOneWidget, reason: 'width=$width');
    expect(find.text('هاتف قديم'), findsOneWidget, reason: 'width=$width');
  }
}

Future<void> _expectSectionHidden(
  WidgetTester tester, {
  bool installEnabled = true,
  bool sectionEnabled = true,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      featuresProvider.overrideWithValue(FeatureSettings.fromMap({
        'sections': {Sections.appRelease: sectionEnabled},
        'installPrompt': installEnabled,
      })),
      installSettingsProvider.overrideWithValue(InstallSettings(enabled: installEnabled)),
      appReleaseLoaderProvider.overrideWithValue(() async => throw StateError('should not fetch')),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing);
}

Future<void> _testSectionLifecycle(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  var calls = 0;
  final completer = Completer<UpdateManifest>();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() {
        calls++;
        if (calls == 1) return completer.future;
        return Future.value(_testManifest(version: '1.5.2', build: 19));
      }),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pump();
  expect(find.byKey(const ValueKey('app-release-loading')), findsOneWidget);

  completer.completeError(Exception('509'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-error')), findsOneWidget);

  await tester.tap(find.text('إعادة المحاولة'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);
  expect(find.textContaining('1.5.2'), findsOneWidget);
  expect(calls, 2);
}

List<String> _mockUrlLauncher(WidgetTester tester) {
  final launched = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    final args = call.arguments;
    if (args is Map && args['url'] is String) launched.add(args['url'] as String);
    return true;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  return launched;
}

Future<void> _testSectionDownloadOpensInstallGuide(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final launched = _mockUrlLauncher(tester);
  final manifest = _testManifest();

  for (final testCase in [
    (
      buttonKey: const ValueKey('app-release-download-arm64'),
      expectedUrl: manifest.apks['arm64-v8a']!.url,
      expectedSize: '15.0',
    ),
    (
      buttonKey: const ValueKey('app-release-download-arm32'),
      expectedUrl: manifest.apks['armeabi-v7a']!.url,
      expectedSize: '14.6',
    ),
  ]) {
    launched.clear();
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
        appReleaseLoaderProvider.overrideWithValue(() async => manifest),
      ],
      child: _app(const AppLatestReleaseSection(isWebOverride: true)),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(testCase.buttonKey));
    await tester.pumpAndSettle();

    expect(launched, [testCase.expectedUrl], reason: '${testCase.buttonKey}');
    expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget, reason: '${testCase.buttonKey}');
    expect(find.text('الخطوة 1 من 5'), findsOneWidget, reason: '${testCase.buttonKey}');

    // Advance to step 2 to confirm the matched APK size is rendered in the guide.
    final nextBtn = find.text('التالي');
    await tester.ensureVisible(nextBtn);
    await tester.pumpAndSettle();
    await tester.tap(nextBtn);
    await tester.pumpAndSettle();
    expect(find.text('الخطوة 2 من 5'), findsOneWidget, reason: '${testCase.buttonKey}');
    expect(find.textContaining('حجم الملف تقريبًا ${testCase.expectedSize} م.ب'), findsOneWidget,
        reason: '${testCase.buttonKey}');

    // Close the modal bottom sheet before the next iteration.
    final closeBtn = find.byIcon(Icons.close);
    await tester.ensureVisible(closeBtn);
    await tester.pumpAndSettle();
    await tester.tap(closeBtn);
    await tester.pumpAndSettle();
    expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsNothing);
  }
}

Future<void> _testSectionDownloadDeduplicatesDoubleTap(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final launched = _mockUrlLauncher(tester);
  final manifest = _testManifest();
  final loadCompleter = Completer<void>();
  var loadCalls = 0;
  debugDeferredActionLoader = (source, load) {
    if (source == 'apk_install_guide') {
      loadCalls++;
      return loadCompleter.future.then((_) => load());
    }
    return load();
  };
  addTearDown(() => debugDeferredActionLoader = null);

  await tester.pumpWidget(ProviderScope(
    overrides: [
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() async => manifest),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pumpAndSettle();

  final arm64Btn = find.byKey(const ValueKey('app-release-download-arm64'));
  final arm32Btn = find.byKey(const ValueKey('app-release-download-arm32'));
  await tester.tap(arm64Btn);
  await tester.tap(arm64Btn);
  await tester.tap(arm32Btn);
  await tester.pump();
  expect(loadCalls, 1);
  expect(launched, [manifest.apks['arm64-v8a']!.url]);

  loadCompleter.complete();
  await tester.pumpAndSettle();
  expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget);

  final nextBtn = find.text('التالي');
  await tester.ensureVisible(nextBtn);
  await tester.pumpAndSettle();
  await tester.tap(nextBtn);
  await tester.pumpAndSettle();
  expect(find.textContaining('حجم الملف تقريبًا 15.0 م.ب'), findsOneWidget);
}

Future<void> _testSectionGuardScopedToMountedContext(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final launched = _mockUrlLauncher(tester);
  final manifest = _testManifest();
  final completers = <Completer<void>>[];
  debugDeferredActionLoader = (source, load) {
    if (source == 'apk_install_guide') {
      final completer = Completer<void>();
      completers.add(completer);
      return completer.future.then((_) => load());
    }
    return load();
  };
  addTearDown(() => debugDeferredActionLoader = null);

  Widget buildSection(Key key) => ProviderScope(
        key: key,
        overrides: [
          installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
          appReleaseLoaderProvider.overrideWithValue(() async => manifest),
        ],
        child: _app(const AppLatestReleaseSection(isWebOverride: true)),
      );

  await tester.pumpWidget(buildSection(const ValueKey('section-1')));
  await tester.pumpAndSettle();

  // Start loading the guide on the first section instance.
  await tester.tap(find.byKey(const ValueKey('app-release-download-arm64')));
  await tester.pump();
  expect(completers.length, 1);
  expect(launched, [manifest.apks['arm64-v8a']!.url]);

  // Unmount the first instance and mount a replacement before the first load completes.
  await tester.pumpWidget(buildSection(const ValueKey('section-2')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('app-release-download-arm32')));
  await tester.pump();
  expect(completers.length, 2);
  expect(launched, [manifest.apks['arm64-v8a']!.url, manifest.apks['armeabi-v7a']!.url]);

  // Completing the obsolete load does not open a guide.
  completers[0].complete();
  await tester.pumpAndSettle();
  expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsNothing);

  // Completing the replacement instance's load opens its matching guide (14.6 MB).
  completers[1].complete();
  await tester.pumpAndSettle();
  expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget);

  final nextBtn = find.text('التالي');
  await tester.ensureVisible(nextBtn);
  await tester.pumpAndSettle();
  await tester.tap(nextBtn);
  await tester.pumpAndSettle();
  expect(find.textContaining('حجم الملف تقريبًا 14.6 م.ب'), findsOneWidget);
}

Future<void> _testSectionExplicitOnDownloadOverride(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final launched = _mockUrlLauncher(tester);
  final overridden = <String>[];
  final manifest = _testManifest();

  await tester.pumpWidget(ProviderScope(
    overrides: [
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() async => manifest),
    ],
    child: _app(AppLatestReleaseSection(
      isWebOverride: true,
      onDownload: (url) async => overridden.add(url),
    )),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('app-release-download-arm64')));
  await tester.pumpAndSettle();

  expect(overridden, [manifest.apks['arm64-v8a']!.url]);
  expect(launched, isEmpty);
  expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsNothing);
}

class _FixedConnectivityEnv extends ConnectivityEnv {
  @override
  final bool isOnline;

  const _FixedConnectivityEnv(this.isOnline);

  @override
  Future<bool> checkOnline() async => isOnline;

  @override
  Stream<bool> get onOnlineChanged => const Stream<bool>.empty();
}

Future<void> _testSectionRetryForceReloadsOnOnlineDeferredError(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  var fetchCalls = 0;
  var forceReloadCalls = 0;
  debugForceAppReleasePageReload = () {
    forceReloadCalls++;
    return true;
  };
  addTearDown(() {
    tester.view.reset();
    debugForceAppReleasePageReload = null;
  });

  await tester.pumpWidget(ProviderScope(
    overrides: [
      connectivityEnvProvider.overrideWithValue(const _FixedConnectivityEnv(true)),
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() async {
        fetchCalls++;
        throw DeferredLoadException('part main.dart.js_12.part.js not loaded');
      }),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-error')), findsOneWidget);
  expect(fetchCalls, 1);

  await tester.tap(find.text('إعادة المحاولة'));
  await tester.pumpAndSettle();
  expect(forceReloadCalls, 1);
  expect(fetchCalls, 1);
}

Future<void> _testSectionRetryFallbacks(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.reset();
    debugForceAppReleasePageReload = null;
  });

  // 1) Online DeferredLoadException where forceReload returns false -> invalidates provider.
  var fetchCalls = 0;
  var forceReloadCalls = 0;
  debugForceAppReleasePageReload = () {
    forceReloadCalls++;
    return false;
  };
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      connectivityEnvProvider.overrideWithValue(const _FixedConnectivityEnv(true)),
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() async {
        fetchCalls++;
        if (fetchCalls == 1) throw DeferredLoadException('part not loaded');
        return _testManifest();
      }),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('إعادة المحاولة'));
  await tester.pumpAndSettle();
  expect(forceReloadCalls, 1);
  expect(fetchCalls, 2);
  expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);

  // 2) Offline DeferredLoadException -> skips forceReload and invalidates provider.
  fetchCalls = 0;
  forceReloadCalls = 0;
  debugForceAppReleasePageReload = () {
    forceReloadCalls++;
    return true;
  };
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      connectivityEnvProvider.overrideWithValue(const _FixedConnectivityEnv(false)),
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() async {
        fetchCalls++;
        if (fetchCalls == 1) throw DeferredLoadException('Failed to fetch');
        return _testManifest();
      }),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('إعادة المحاولة'));
  await tester.pumpAndSettle();
  expect(forceReloadCalls, 0);
  expect(fetchCalls, 2);
  expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);

  // 3) Online non-deferred error -> skips forceReload and invalidates provider.
  fetchCalls = 0;
  forceReloadCalls = 0;
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      connectivityEnvProvider.overrideWithValue(const _FixedConnectivityEnv(true)),
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(() async {
        fetchCalls++;
        if (fetchCalls == 1) throw Exception('HTTP 503');
        return _testManifest();
      }),
    ],
    child: _app(const AppLatestReleaseSection(isWebOverride: true)),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('إعادة المحاولة'));
  await tester.pumpAndSettle();
  expect(forceReloadCalls, 0);
  expect(fetchCalls, 2);
  expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);
}

Widget _buildHomeApp({bool? isWebOverride, bool failOnFetch = false, InstallEnv? installEnv}) {
  final seed = SeedData(const {
    'settings': {
      'church': {
        'nameAr': 'كنيسة القديسين مكسيموس ودوماديوس',
        'nameEn': 'Sts. Maximus & Domadius Church',
      },
      'features': {
        'heroMotion': false,
        'installPrompt': true,
        'sections': {'appRelease': true},
        'homeOrder': <String>[],
      },
    },
  });
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => Scaffold(body: HomePage(isWebOverride: isWebOverride))),
    ],
  );
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      if (installEnv != null) installEnvProvider.overrideWithValue(installEnv),
      repositoryProvider.overrideWithValue(SeedRepository(seed)),
      featuresProvider.overrideWithValue(FeatureSettings.fromMap({
        'heroMotion': false,
        'installPrompt': true,
        'sections': {Sections.appRelease: true},
        'homeOrder': const <String>[],
      })),
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: true)),
      appReleaseLoaderProvider.overrideWithValue(
        failOnFetch ? () async => throw StateError('should not fetch') : () async => _testManifest(),
      ),
    ],
    child: MaterialApp.router(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      routerConfig: router,
    ),
  );
}

void _registerHomePageVisibilityTests() {
  testWidgets(
    'HomePage hides home-appRelease completely on native (!kIsWeb) at mobile width without fetching',
    (tester) async {
      addTearDown(tester.view.reset);
      for (final isWebOverride in const [null, false]) {
        tester.view.physicalSize = const Size(390, 2400);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(_buildHomeApp(isWebOverride: isWebOverride, failOnFetch: true));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
        await tester.pumpAndSettle();
        final reason = 'isWebOverride=$isWebOverride';
        expect(find.byKey(const ValueKey('home-appRelease')), findsNothing, reason: reason);
        expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing, reason: reason);
        expect(find.byKey(const ValueKey('app-release-card')), findsNothing, reason: reason);
      }
    },
  );
  testWidgets(
    'HomePage hides home-appRelease on desktop/tablet web (>= 600) and shows it on mobile web (< 600)',
    (tester) async {
      addTearDown(tester.view.reset);
      for (final width in const [1280.0, 768.0, 600.0]) {
        tester.view.physicalSize = Size(width, 2400);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(_buildHomeApp(isWebOverride: true, failOnFetch: true));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-appRelease')), findsNothing, reason: 'width=$width');
        expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing, reason: 'width=$width');
        expect(find.byKey(const ValueKey('app-release-card')), findsNothing, reason: 'width=$width');
      }

      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(_buildHomeApp(isWebOverride: true));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-appRelease')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-app-release-section')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-version')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-build')), findsNothing);
      expect(find.text('هاتف جديد'), findsOneWidget);
      expect(find.text('هاتف قديم'), findsOneWidget);
    },
  );
  testWidgets(
    'HomePage omits home-appRelease and 160px deferred placeholder on iPhone, iPad, and iPadOS desktop-mode Safari while rendering on Android',
    (tester) async {
      addTearDown(tester.view.reset);
      const iosEnvs = [
        _FakeInstallEnv(
          userAgent:
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
          platform: 'iPhone',
          maxTouchPoints: 5,
        ),
        _FakeInstallEnv(
          userAgent:
              'Mozilla/5.0 (iPad; CPU OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
          platform: 'iPad',
          maxTouchPoints: 5,
        ),
        _FakeInstallEnv(
          userAgent:
              'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.4 Safari/605.1.15',
          platform: 'MacIntel',
          maxTouchPoints: 5,
        ),
      ];
      for (final env in iosEnvs) {
        tester.view.physicalSize = const Size(390, 2400);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(_buildHomeApp(isWebOverride: true, failOnFetch: true, installEnv: env));
        await tester.pumpAndSettle();
        // Before scrolling: HomePage does not even add the deferred slot (no 160px CLS placeholder).
        final body = tester.widget<PageBody>(find.byType(PageBody));
        expect(body.children.any((w) => w.key == const ValueKey('home-appRelease')), isFalse, reason: env.userAgent);
        expect(find.byKey(const ValueKey('home-appRelease')), findsNothing, reason: env.userAgent);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
        await tester.pumpAndSettle();
        // After scrolling: still absent and never fetched.
        expect(find.byKey(const ValueKey('home-appRelease')), findsNothing, reason: env.userAgent);
        expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing, reason: env.userAgent);
        expect(find.byKey(const ValueKey('app-release-card')), findsNothing, reason: env.userAgent);
      }

      // Non-iOS (Android) still mounts the deferred slot and renders the card on scroll.
      const androidEnv = _FakeInstallEnv(
        userAgent:
            'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36',
        platform: 'Linux armv8l',
        maxTouchPoints: 5,
      );
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(_buildHomeApp(isWebOverride: true, installEnv: androidEnv));
      await tester.pumpAndSettle();
      final androidBody = tester.widget<PageBody>(find.byType(PageBody));
      expect(androidBody.children.any((w) => w.key == const ValueKey('home-appRelease')), isTrue);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-appRelease')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-app-release-section')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);
    },
  );
}

void _registerAdminTests() {
  testWidgets(
    'AdvancedOwnerScreen displays manifest read-only with zero writes and single fetch on APK tab',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var fetchCount = 0;
      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {'errorReporting': true},
      });
      final downloaded = <String>[];

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdvancedOwnerScreen(
            repo: repo,
            onSendTestError: () async => true,
            loadRelease: () async {
              fetchCount++;
              return _testManifest(version: '1.5.2', build: 19);
            },
            onDownloadRelease: (url) async => downloaded.add(url),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-tab-apk')));
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('app-release-card'));
      expect(card, findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-version')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('1.5.2')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-build')), findsNothing);
      expect(find.descendant(of: card, matching: find.textContaining('البناء')), findsNothing);
      expect(find.byKey(const ValueKey('app-release-download-arm64')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-download-arm32')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('هاتف جديد')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('هاتف قديم')), findsOneWidget);
      expect(repo.savedPaths, isEmpty);

      await tester.tap(find.byKey(const ValueKey('app-release-refresh')));
      await tester.pumpAndSettle();
      expect(fetchCount, 2);

      await tester.tap(find.byKey(const ValueKey('app-release-download-arm64')));
      expect(downloaded.single, contains('church-portal-arm64.apk'));
      expect(repo.savedPaths, isEmpty);
    },
  );
}
