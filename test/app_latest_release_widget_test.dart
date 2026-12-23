import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/widgets/app_latest_release_card.dart';
import 'package:church_portal/ui/widgets/app_latest_release_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  setUpAll(CairoTime.ensureInitialized);
  _registerCardStateTests();
  _registerCardResponsiveTests();
  _registerSectionTests();
  _registerAdminTests();
}

void _registerCardStateTests() {
  group('AppLatestReleaseCard states', () {
    testWidgets('shows loading skeleton while fetching', _testLoadingState);
    testWidgets('shows calm error state with 48px retry button and recovers callback', _testErrorState);
    testWidgets('renders version, build, Cairo publish date, and ABI download buttons', _testLoadedState);
    testWidgets('shows calm notice when apks map has no safe URLs', _testUnsafeApks);
    testWidgets('only renders present safe ABI button when one ABI is missing', _testSingleAbi);
  });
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
  final retryBtn = find.text('إعادة المحاولة');
  expect(retryBtn, findsOneWidget);
  final btnBox = tester.getSize(find.byType(FilledButton));
  expect(btnBox.height, greaterThanOrEqualTo(48));
  expect(btnBox.width, greaterThanOrEqualTo(48));
  await tester.tap(retryBtn);
  expect(retried, 1);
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
  expect(find.textContaining('1.5.2'), findsOneWidget);
  expect(find.textContaining('19'), findsOneWidget);
  expect(find.textContaining('٢٣ ديسمبر ٢٠٢٦'), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-readonly-badge')), findsOneWidget);

  final arm64Btn = find.byKey(const ValueKey('app-release-download-arm64'));
  final arm32Btn = find.byKey(const ValueKey('app-release-download-arm32'));
  expect(arm64Btn, findsOneWidget);
  expect(arm32Btn, findsOneWidget);
  expect(tester.getSize(arm64Btn).height, greaterThanOrEqualTo(48));
  expect(tester.getSize(arm32Btn).height, greaterThanOrEqualTo(48));
  expect(tester.getSize(find.byKey(const ValueKey('app-release-refresh'))).height, greaterThanOrEqualTo(48));

  await tester.tap(arm64Btn);
  await tester.tap(arm32Btn);
  expect(downloaded, [m.apks['arm64-v8a']!.url, m.apks['armeabi-v7a']!.url]);
}

Future<void> _testUnsafeApks(WidgetTester tester) async {
  await tester.pumpWidget(_app(AppLatestReleaseCard(
    manifest: _testManifest(apks: const {
      'arm64-v8a': ApkAsset(url: 'javascript:alert(1)', sha256: '', size: 100),
    }),
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-no-links')), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-download-arm64')), findsNothing);
  expect(find.byKey(const ValueKey('app-release-download-arm32')), findsNothing);
}

Future<void> _testSingleAbi(WidgetTester tester) async {
  await tester.pumpWidget(_app(AppLatestReleaseCard(
    manifest: _testManifest(apks: const {
      'arm64-v8a': ApkAsset(url: 'https://example.com/arm64.apk', sha256: '', size: 1024 * 1024 * 15),
    }),
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('app-release-download-arm64')), findsOneWidget);
  expect(find.byKey(const ValueKey('app-release-download-arm32')), findsNothing);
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
    testWidgets('hides when installSettings.enabled is false', _testHiddenWhenInstallOff);
    testWidgets('hides when Sections.appRelease is false', _testHiddenWhenSectionOff);
    testWidgets('transitions loading -> error -> retry -> loaded cleanly', _testSectionLifecycle);
  });
}

Future<void> _testHiddenWhenInstallOff(WidgetTester tester) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      installSettingsProvider.overrideWithValue(const InstallSettings(enabled: false)),
      appReleaseLoaderProvider.overrideWithValue(() async => throw StateError('should not fetch')),
    ],
    child: _app(const AppLatestReleaseSection()),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing);
}

Future<void> _testHiddenWhenSectionOff(WidgetTester tester) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      featuresProvider.overrideWithValue(FeatureSettings.fromMap({
        'sections': {Sections.appRelease: false},
        'installPrompt': true,
      })),
      appReleaseLoaderProvider.overrideWithValue(() async => throw StateError('should not fetch')),
    ],
    child: _app(const AppLatestReleaseSection()),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('home-app-release-section')), findsNothing);
}

Future<void> _testSectionLifecycle(WidgetTester tester) async {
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
    child: _app(const AppLatestReleaseSection()),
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

      expect(find.byKey(const ValueKey('app-release-card')), findsOneWidget);
      expect(find.textContaining('1.5.2'), findsOneWidget);
      expect(find.textContaining('19'), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-download-arm64')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-release-download-arm32')), findsOneWidget);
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
