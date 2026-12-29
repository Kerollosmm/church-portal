import 'dart:async';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/app_install.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/apk_install_guide.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class FakeInstallEnv implements InstallEnv {
  void Function()? installListener;
  @override
  void Function() listenInstallChanges(void Function() onChange) {
    installListener = onChange;
    return () => installListener = null;
  }

  @override
  String userAgent;
  @override
  String platform;
  @override
  int maxTouchPoints;
  @override
  bool isStandalone;
  @override
  bool hasDeferredPrompt;
  @override
  bool installedEventReceived;
  final Map<String, dynamic> storage;
  int promptCalls = 0;

  FakeInstallEnv({
    this.userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0.0.0 Mobile Safari/537.36',
    this.platform = 'Linux armv8l',
    this.maxTouchPoints = 5,
    this.isStandalone = false,
    this.hasDeferredPrompt = false,
    this.installedEventReceived = false,
    Map<String, dynamic>? storage,
  }) : storage = storage ?? {};

  @override
  void clearInstalledSessionFlag() {
    installedEventReceived = false;
  }

  @override
  Future<bool> promptInstall() async {
    promptCalls++;
    return true;
  }

  @override
  Map<String, dynamic>? readJson(String key) => storage[key] as Map<String, dynamic>?;

  @override
  void writeJson(String key, Map<String, dynamic> data) {
    storage[key] = data;
  }

  @override
  void remove(String key) {
    storage.remove(key);
  }
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  Widget buildTestable({
    Key? scopeKey,
    required Widget child,
    required FakeInstallEnv installEnv,
    InstallSettings? installSettings,
    Locale locale = const Locale('ar'),
    bool contentReady = true,
    Stream<bool>? connectivityStream,
    EdgeInsets viewInsets = EdgeInsets.zero,
    Future<UpdateManifest> Function()? releaseLoader,
  }) {
    final settings = installSettings ??
        const InstallSettings(
          enabled: true,
          titleAr: 'تطبيق الكنيسة',
          titleEn: 'Church App',
          bodyAr: 'ثبّت التطبيق للمتابعة',
          bodyEn: 'Install the app',
          androidUrl: 'https://example.com/app.apk',
          apkVersion: '1.1.0',
          apkSizeMb: 18.4,
          reshowDays: 14,
          remindDays: 3,
        );

    return ProviderScope(
      key: scopeKey,
      overrides: [
        installEnvProvider.overrideWithValue(installEnv),
        installSettingsProvider.overrideWithValue(settings),
        contentReadyProvider.overrideWithValue(contentReady),
        appReleaseLoaderProvider.overrideWithValue(
          releaseLoader ?? () => Future.error(Exception('manifest not configured in test')),
        ),
        if (connectivityStream != null)
          connectivityProvider.overrideWith((_) => connectivityStream),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        home: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(viewInsets: viewInsets),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('InstallBanner renders on Android with APK download button from live manifest even when legacy androidUrl is empty', (tester) async {
    final env = FakeInstallEnv();
    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
      installSettings: const InstallSettings(
        enabled: true,
        titleAr: 'تطبيق الكنيسة',
        titleEn: 'Church App',
        bodyAr: 'ثبّت التطبيق للمتابعة',
        bodyEn: 'Install the app',
        androidUrl: '',
      ),
      releaseLoader: () async => const UpdateManifest(
        schema: 1,
        version: '1.5.2',
        build: 19,
        minSupportedBuild: 8,
        publishedAt: '2026-12-23T12:00:00Z',
        notesAr: '',
        notesEn: '',
        certSha256: '',
        apks: {
          'arm64-v8a': ApkAsset(
            url: 'https://example.com/live-arm64.apk',
            sha256: '',
            size: 15728640,
          ),
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(InstallBanner), findsOneWidget);
    expect(find.text('تطبيق الكنيسة'), findsOneWidget);
    expect(find.text('تحميل التطبيق'), findsOneWidget);
    expect(find.text('لاحقًا'), findsOneWidget);
  });

  testWidgets('a late appinstalled event hides the banner (CodeRabbit)', (tester) async {
    final env = FakeInstallEnv();
    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
    ));
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsOneWidget);
    expect(env.installListener, isNotNull);

    env.installedEventReceived = true;
    env.installListener!();
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsNothing);
  });

  testWidgets('Close button ✕ writes dismissedUntil in storage', (tester) async {
    final env = FakeInstallEnv();
    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
    ));
    await tester.pumpAndSettle();

    final closeBtn = find.byTooltip('إغلاق');
    expect(closeBtn, findsOneWidget);
    await tester.tap(closeBtn);
    await tester.pumpAndSettle();

    expect(env.storage.containsKey(installStorageKey), isTrue);
    expect(find.text('تطبيق الكنيسة'), findsNothing);
  });

  testWidgets('Later button writes remindUntil in storage', (tester) async {
    final env = FakeInstallEnv();
    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
    ));
    await tester.pumpAndSettle();

    final laterBtn = find.text('لاحقًا');
    expect(laterBtn, findsOneWidget);
    await tester.tap(laterBtn);
    await tester.pumpAndSettle();

    expect(env.storage.containsKey(installStorageKey), isTrue);
    expect(find.text('تطبيق الكنيسة'), findsNothing);
  });

  testWidgets('InstallBanner on iOS shows how-to-install button and sheet', (tester) async {
    final env = FakeInstallEnv(
      userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
      platform: 'iPhone',
    );
    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
    ));
    await tester.pumpAndSettle();

    final howToBtn = find.text('طريقة الإضافة');
    expect(howToBtn, findsOneWidget);

    await tester.tap(howToBtn);
    await tester.pumpAndSettle();

    expect(find.text('إضافة الموقع للشاشة الرئيسية'), findsOneWidget);
    expect(find.text('اضغط زر المشاركة في أسفل المتصفح'), findsOneWidget);
    expect(find.text('اختر «إضافة إلى الشاشة الرئيسية»'), findsOneWidget);
  });

  testWidgets('showApkInstallGuide modal renders 5 steps without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showApkInstallGuide(context, apkSizeMb: 18.4),
              child: const Text('Open Guide'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Guide'));
    await tester.pumpAndSettle();

    expect(find.text('دليل تثبيت تطبيق الكنيسة (APK)'), findsOneWidget);
    expect(find.text('الخطوة 1 من 5'), findsOneWidget);

    // Navigate to step 2
    final nextBtn = find.text('التالي');
    await tester.ensureVisible(nextBtn);
    await tester.tap(nextBtn);
    await tester.pumpAndSettle();
    expect(find.text('الخطوة 2 من 5'), findsOneWidget);
  });

  testWidgets('InstallBanner PWA prompt button uses install label instead of Download app (AR & EN)', (tester) async {
    const pwaSettings = InstallSettings(
      enabled: true,
      titleAr: 'تطبيق الكنيسة',
      titleEn: 'Church App',
      bodyAr: 'ثبّت التطبيق للمتابعة',
      bodyEn: 'Install the app',
      androidUrl: '',
    );

    for (final (locale, expectedLabel, unexpectedLabel) in [
      (const Locale('ar'), 'ثبّت التطبيق', 'تحميل التطبيق'),
      (const Locale('en'), 'Install app', 'Download app'),
    ]) {
      final env = FakeInstallEnv(hasDeferredPrompt: true);
      await tester.pumpWidget(buildTestable(
        child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
        installEnv: env,
        installSettings: pwaSettings,
        locale: locale,
      ));
      await tester.pumpAndSettle();

      expect(find.text(expectedLabel), findsOneWidget);
      expect(find.text(unexpectedLabel), findsNothing);
    }
  });

  testWidgets('InstallBanner renders nothing on /ask, /contact, and /search routes', (tester) async {
    final env = FakeInstallEnv();
    for (final path in const [
      '/ask',
      '/ask/thread',
      '/contact',
      '/contact/sent',
      '/search',
      '/search?q=mass',
    ]) {
      await tester.pumpWidget(buildTestable(
        child: InstallBanner(currentPath: path, delay: Duration.zero, isWeb: true),
        installEnv: env,
        connectivityStream: Stream.value(true),
      ));
      await tester.pumpAndSettle();

      expect(find.text('تطبيق الكنيسة'), findsNothing, reason: 'Banner should be hidden on $path');
      expect(find.text('تحميل التطبيق'), findsNothing, reason: 'Banner button should be hidden on $path');
    }
  });

  testWidgets('InstallBanner hides when connectivityProvider emits false and returns when online', (tester) async {
    final env = FakeInstallEnv();
    final connectivity = StreamController<bool>();
    addTearDown(connectivity.close);

    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
      connectivityStream: connectivity.stream,
    ));
    connectivity.add(true);
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsOneWidget);

    connectivity.add(false);
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsNothing);

    connectivity.add(true);
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsOneWidget);
  });

  testWidgets('InstallBanner hides when soft keyboard inset is positive and returns when closed', (tester) async {
    final env = FakeInstallEnv();

    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
      connectivityStream: Stream.value(true),
      viewInsets: const EdgeInsets.only(bottom: 280),
    ));
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsNothing);

    await tester.pumpWidget(buildTestable(
      child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
      installEnv: env,
      connectivityStream: Stream.value(true),
      viewInsets: EdgeInsets.zero,
    ));
    await tester.pumpAndSettle();
    expect(find.text('تطبيق الكنيسة'), findsOneWidget);
  });

  testWidgets('InstallBanner responsive layout across 320, 400, and 1400 px in AR (RTL) and EN (LTR)', (tester) async {
    addTearDown(tester.view.reset);

    for (final width in const [320.0, 400.0, 1400.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;

      for (final (locale, expectedTitle) in const [
        (Locale('ar'), 'تطبيق الكنيسة'),
        (Locale('en'), 'Church App'),
      ]) {
        final env = FakeInstallEnv();
        await tester.pumpWidget(buildTestable(
          child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
          installEnv: env,
          locale: locale,
          connectivityStream: Stream.value(true),
        ));
        await tester.pumpAndSettle();

        expect(find.text(expectedTitle), findsOneWidget, reason: '$width/$locale on /');
        expect(tester.takeException(), isNull, reason: '$width/$locale on /');

        for (final suppressedPath in const ['/ask', '/contact', '/search']) {
          await tester.pumpWidget(buildTestable(
            child: InstallBanner(currentPath: suppressedPath, delay: Duration.zero, isWeb: true),
            installEnv: env,
            locale: locale,
            connectivityStream: Stream.value(true),
          ));
          await tester.pumpAndSettle();

          expect(find.text(expectedTitle), findsNothing, reason: '$width/$locale on $suppressedPath');
          expect(tester.takeException(), isNull, reason: '$width/$locale on $suppressedPath');
        }
      }
    }
  });

  testWidgets('InstallBanner localizes version and MB caption from live manifest only (AR & EN) and ignores stale settings',
      (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    for (final (locale, version, sizeBytes, expected) in const [
      (Locale('ar'), '2.0.0', 15728640, 'إصدار \u20662.0.0\u2069 • \u206615.0\u2069 م.ب'),
      (Locale('en'), '2.0.0', 15728640, 'v\u20662.0.0\u2069 • \u206615.0\u2069 MB'),
      (Locale('ar'), '', 15728640, '\u206615.0\u2069 م.ب'),
      (Locale('ar'), '2.0.0', 0, 'إصدار \u20662.0.0\u2069'),
      (Locale('ar'), '', 0, null),
    ]) {
      final env = FakeInstallEnv();
      const staleSettings = InstallSettings(
        enabled: true,
        titleAr: 'تطبيق الكنيسة',
        titleEn: 'Church App',
        bodyAr: 'ثبّت التطبيق',
        bodyEn: 'Install app',
        androidUrl: 'https://example.com/stale.apk',
        apkVersion: '0.9.9',
        apkSizeMb: 99.9,
      );
      await tester.pumpWidget(buildTestable(
        scopeKey: ValueKey('scope-$locale-$version-$sizeBytes'),
        child: InstallBanner(
          key: ValueKey('banner-$locale-$version-$sizeBytes'),
          currentPath: '/',
          delay: Duration.zero,
          isWeb: true,
        ),
        installEnv: env,
        installSettings: staleSettings,
        locale: locale,
        releaseLoader: () async => UpdateManifest(
          schema: 1,
          version: version,
          build: 20,
          minSupportedBuild: 1,
          publishedAt: '2026-12-23T12:00:00Z',
          notesAr: '',
          notesEn: '',
          certSha256: '',
          apks: {
            'arm64-v8a': ApkAsset(
              url: 'https://example.com/live-arm64.apk',
              sha256: '',
              size: sizeBytes,
            ),
          },
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('0.9.9'), findsNothing);
      expect(find.textContaining('99.9'), findsNothing);
      if (expected != null) {
        expect(find.text(expected), findsOneWidget);
      } else {
        expect(find.textContaining('•'), findsNothing);
        expect(find.textContaining('م.ب'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    }

    // Error state: falls back calmly to browser install steps with zero stale APK URL or version shown.
    await tester.pumpWidget(buildTestable(
      scopeKey: const ValueKey('scope-error'),
      child: const InstallBanner(
        key: ValueKey('banner-error'),
        currentPath: '/',
        delay: Duration.zero,
        isWeb: true,
      ),
      installEnv: FakeInstallEnv(),
      installSettings: const InstallSettings(
        enabled: true,
        titleAr: 'تطبيق الكنيسة',
        titleEn: 'Church App',
        bodyAr: 'ثبّت التطبيق',
        bodyEn: 'Install app',
        androidUrl: 'https://example.com/fallback.apk',
        apkVersion: '0.9.9',
        apkSizeMb: 99.9,
      ),
      releaseLoader: () => Future.error(Exception('509')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('طريقة التثبيت'), findsOneWidget);
    expect(find.text('تحميل التطبيق'), findsNothing);
    expect(find.textContaining('0.9.9'), findsNothing);
    expect(find.textContaining('99.9'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showApkInstallGuide localizes older-phone MB label in AR and EN and omits zero size', (tester) async {
    for (final (locale, olderSize, expected) in const [
      (Locale('ar'), 16.2, 'هاتف قديم؟ (16.2 م.ب)'),
      (Locale('en'), 16.2, 'Older phone? (16.2 MB)'),
      (Locale('ar'), 0.0, 'هاتف قديم؟'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey('guide-$locale-$olderSize'),
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showApkInstallGuide(
                  context,
                  apkSizeMb: 18.4,
                  olderApkSizeMb: olderSize,
                  onDownloadOlder: () {},
                ),
                child: const Text('Open Guide'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Guide'));
      await tester.pumpAndSettle();

      expect(find.text(expected), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
