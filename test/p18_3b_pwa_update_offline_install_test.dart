import 'dart:async';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/app_install.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/apk_install_guide.dart';
import 'package:church_portal/ui/widgets/common.dart' show launchInstallEntry, preloadInstallGuideForTest;
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _TestInstallEnv implements InstallEnv {
  @override
  String userAgent;
  @override
  String platform;
  @override
  int maxTouchPoints = 5;
  @override
  bool isStandalone = false;
  @override
  bool hasDeferredPrompt;
  @override
  bool installedEventReceived = false;
  final bool promptResult;
  int promptCalls = 0;
  final Map<String, dynamic> storage = {};

  _TestInstallEnv({
    this.userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/122.0.0.0 Mobile Safari/537.36',
    this.platform = 'Linux armv8l',
    this.hasDeferredPrompt = false,
    this.promptResult = false,
  });

  @override
  void clearInstalledSessionFlag() => installedEventReceived = false;

  @override
  Future<bool> promptInstall() async {
    promptCalls += 1;
    return promptResult;
  }

  @override
  Map<String, dynamic>? readJson(String key) => storage[key] as Map<String, dynamic>?;

  @override
  void writeJson(String key, Map<String, dynamic> data) => storage[key] = data;

  @override
  void remove(String key) => storage.remove(key);

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await InstallBanner.preloadGuideForTest();
    await preloadInstallGuideForTest();
  });

  group('P18-3b domain: /notifications suppression & platform install resolution', () {
    final now = DateTime.utc(2026, 12, 16, 12, 0);
    const settings = InstallSettings();

    test('shouldShowInstallBanner suppresses /notifications and subpaths', () {
      for (final path in const [
        '/notifications',
        '/notifications/',
        '/notifications/battery',
        '/notifications?from_push=1',
      ]) {
        expect(
          shouldShowInstallBanner(
            settings: settings,
            os: InstallOs.ios,
            isStandalone: false,
            installedEventReceived: false,
            dismissedUntil: null,
            now: now,
            path: path,
            isWeb: true,
          ),
          isFalse,
          reason: 'Expected banner suppressed on $path',
        );
      }
    });

    test('resolveInstallAction routes in-app browsers on Android and iOS to inAppBrowserSteps', () {
      expect(
        resolveInstallAction(
          os: InstallOs.ios,
          inAppBrowser: true,
        ),
        InstallAction.inAppBrowserSteps,
      );
      expect(
        resolveInstallAction(
          os: InstallOs.android,
          androidUrl: 'https://example.com/app.apk',
          hasPrompt: true,
          inAppBrowser: true,
        ),
        InstallAction.inAppBrowserSteps,
      );
    });

    test('resolveInstallEntryAction routes desktop and other to desktopSteps or pwaPrompt', () {
      expect(
        resolveInstallEntryAction(os: InstallOs.desktop, hasPrompt: false),
        InstallAction.desktopSteps,
      );
      expect(
        resolveInstallEntryAction(os: InstallOs.desktop, hasPrompt: true),
        InstallAction.pwaPrompt,
      );
      expect(
        resolveInstallEntryAction(os: InstallOs.other, hasPrompt: false),
        InstallAction.desktopSteps,
      );
      expect(
        resolveInstallEntryAction(os: InstallOs.ios, inAppBrowser: true),
        InstallAction.inAppBrowserSteps,
      );
      expect(
        resolveInstallEntryAction(os: InstallOs.android, inAppBrowser: true),
        InstallAction.inAppBrowserSteps,
      );
    });
  });

  group('P18-3b widget: InstallBanner bottom-inset coordination & /notifications suppression', () {
    Widget buildBannerHost({
      Key? appKey,
      required _TestInstallEnv env,
      required String currentPath,
      bool hidden = false,
      Locale locale = const Locale('ar'),
      Stream<bool>? connectivityStream,
      ValueChanged<double>? onBottomInsetChanged,
    }) {
      return ProviderScope(
        overrides: [
          installEnvProvider.overrideWithValue(env),
          installSettingsProvider.overrideWithValue(const InstallSettings(
            enabled: true,
            titleAr: 'تطبيق الكنيسة',
            titleEn: 'Church App',
            bodyAr: 'ثبّت التطبيق',
            bodyEn: 'Install the app',
            androidUrl: 'https://example.com/app.apk',
          )),
          contentReadyProvider.overrideWithValue(true),
          if (connectivityStream != null) connectivityProvider.overrideWith((_) => connectivityStream),
        ],
        child: MaterialApp(
          key: appKey,
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale),
          home: Scaffold(
            body: Stack(
              children: [
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 0,
                  child: InstallBanner(
                    currentPath: currentPath,
                    delay: Duration.zero,
                    isWeb: true,
                    hidden: hidden,
                    onBottomInsetChanged: onBottomInsetChanged,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('reports positive bottom inset when visible and resets to 0 on hidden, dismiss, offline, and dispose',
        (tester) async {
      final reported = <double>[];
      final env = _TestInstallEnv();
      final connectivity = StreamController<bool>();
      addTearDown(connectivity.close);

      await tester.pumpWidget(buildBannerHost(
        env: env,
        currentPath: '/',
        connectivityStream: connectivity.stream,
        onBottomInsetChanged: reported.add,
      ));
      connectivity.add(true);
      await tester.pumpAndSettle();

      expect(reported, isNotEmpty);
      expect(reported.last, greaterThan(100));

      // Hiding via AppShell (drawer open / focus mode) resets inset to 0
      await tester.pumpWidget(buildBannerHost(
        env: env,
        currentPath: '/',
        hidden: true,
        connectivityStream: connectivity.stream,
        onBottomInsetChanged: reported.add,
      ));
      await tester.pumpAndSettle();
      expect(reported.last, 0);

      // Showing again restores positive inset
      await tester.pumpWidget(buildBannerHost(
        env: env,
        currentPath: '/',
        hidden: false,
        connectivityStream: connectivity.stream,
        onBottomInsetChanged: reported.add,
      ));
      await tester.pumpAndSettle();
      expect(reported.last, greaterThan(100));

      // Going offline resets inset to 0
      connectivity.add(false);
      await tester.pumpAndSettle();
      expect(reported.last, 0);

      // Back online restores positive inset
      connectivity.add(true);
      await tester.pumpAndSettle();
      expect(reported.last, greaterThan(100));

      // Dismissing resets inset to 0
      await tester.tap(find.byTooltip('إغلاق'));
      await tester.pumpAndSettle();
      expect(reported.last, 0);
    });

    testWidgets('suppresses InstallBanner on /notifications and /notifications/battery', (tester) async {
      final env = _TestInstallEnv(
        userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1',
        platform: 'iPhone',
      );
      for (final path in const ['/notifications', '/notifications/battery']) {
        await tester.pumpWidget(buildBannerHost(
          env: env,
          currentPath: path,
        ));
        await tester.pumpAndSettle();
        expect(find.text('تطبيق الكنيسة'), findsNothing, reason: 'Banner must stay hidden on $path');
      }
    });

    testWidgets('InstallBanner opens in-app browser steps sheet on Facebook iOS & Instagram Android', (tester) async {
      // iOS Facebook in-app browser
      final iosFbEnv = _TestInstallEnv(
        userAgent:
            'Mozilla/5.0 (iPhone; CPU iPhone OS 17_3 like Mac OS X) AppleWebKit/605.1.15 Mobile/21D50 [FBAN/FBIOS;FBAV/450.0;]',
        platform: 'iPhone',
      );
      await tester.pumpWidget(buildBannerHost(
        appKey: const ValueKey('inapp-ios'),
        env: iosFbEnv,
        currentPath: '/',
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('طريقة التثبيت'));
      await tester.pumpAndSettle();
      expect(find.text('افتح الموقع في Safari أولًا'), findsOneWidget);

      // Android Instagram in-app browser
      final androidIgEnv = _TestInstallEnv(
        userAgent:
            'Mozilla/5.0 (Linux; Android 14; SM-S918B; wv) AppleWebKit/537.36 Chrome/122.0.0.0 Mobile Safari/537.36 Instagram 320.0 Android',
        platform: 'Linux armv8l',
      );
      await tester.pumpWidget(buildBannerHost(
        appKey: const ValueKey('inapp-android'),
        env: androidIgEnv,
        currentPath: '/',
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Install guide'));
      await tester.pumpAndSettle();
      expect(find.text('Open in your browser first'), findsOneWidget);
    });
  });

  group('P18-3b widget: desktop & in-app browser step sheets across 320/400/1400 px in AR (RTL) & EN (LTR)', () {
    testWidgets('desktop & in-app browser sheets render without overflow in AR and EN', (tester) async {
      addTearDown(tester.view.reset);

      for (final width in const [320.0, 400.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;

        for (final (locale, desktopTitle, inAppIosTitle, inAppAndroidTitle) in const [
          (Locale('ar'), 'تثبيت التطبيق على الكمبيوتر', 'افتح الموقع في Safari أولًا', 'افتح الموقع في المتصفح أولًا'),
          (Locale('en'), 'Install app on desktop', 'Open in Safari first', 'Open in your browser first'),
        ]) {
          await tester.pumpWidget(MaterialApp(
            key: ValueKey('sheets-$width-$locale'),
            locale: locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(locale),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    TextButton(
                      onPressed: () => showDesktopInstallSteps(ctx),
                      child: const Text('Desktop'),
                    ),
                    TextButton(
                      onPressed: () => showInAppBrowserInstallSteps(ctx, os: InstallOs.ios),
                      child: const Text('InAppIos'),
                    ),
                    TextButton(
                      onPressed: () => showInAppBrowserInstallSteps(ctx, os: InstallOs.android),
                      child: const Text('InAppAndroid'),
                    ),
                  ],
                ),
              ),
            ),
          ));

          final doneLabel = locale.languageCode == 'ar' ? 'تم' : 'Done';

          await tester.tap(find.text('Desktop'));
          await tester.pumpAndSettle();
          expect(find.text(desktopTitle), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'Desktop $width/$locale');
          await tester.ensureVisible(find.text(doneLabel));
          await tester.tap(find.text(doneLabel));
          await tester.pumpAndSettle();

          await tester.tap(find.text('InAppIos'));
          await tester.pumpAndSettle();
          expect(find.text(inAppIosTitle), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'InAppIos $width/$locale');
          await tester.ensureVisible(find.text(doneLabel));
          await tester.tap(find.text(doneLabel));
          await tester.pumpAndSettle();

          await tester.tap(find.text('InAppAndroid'));
          await tester.pumpAndSettle();
          expect(find.text(inAppAndroidTitle), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'InAppAndroid $width/$locale');
          await tester.ensureVisible(find.text(doneLabel));
          await tester.tap(find.text(doneLabel));
          await tester.pumpAndSettle();
        }
      }
    });

    testWidgets('launchInstallEntry on desktop when prompt cannot open falls back to desktop steps', (tester) async {
      final env = _TestInstallEnv(
        userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/122.0.0.0 Safari/537.36',
        platform: 'Win32',
        hasDeferredPrompt: true,
        promptResult: false,
      );
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => launchInstallEntry(ctx, env, const InstallSettings()),
                child: const Text('Get app'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('Get app'));
      await tester.pumpAndSettle();
      expect(env.promptCalls, 1);
      expect(find.text('Install app on desktop'), findsOneWidget);
    });
  });
}
