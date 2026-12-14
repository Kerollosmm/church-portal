import 'dart:async';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/update_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:church_portal/core/app_build_info_io.dart' as app_build_io;

void main() {
  final sampleManifest = UpdateManifest.fromJson({
    'schema': 1,
    'version': '1.2.0',
    'build': 3,
    'minSupportedBuild': 1,
    'publishedAt': '2026-11-08T10:00:00Z',
    'notesAr': 'تحسينات جديدة',
    'notesEn': 'New improvements',
    'certSha256': 'AB:CD:EF:12:34:56',
    'apks': {
      'arm64-v8a': {
        'url': 'https://github.com/releases/download/v1.2.0/church-portal-arm64.apk',
        'sha256': '64hexstring',
        'size': 18500000,
      },
      'armeabi-v7a': {
        'url': 'https://github.com/releases/download/v1.2.0/church-portal-arm32.apk',
        'sha256': '32hexstring',
        'size': 16500000,
      },
    },
  });

  group('UpdateDecision logic', () {
    test('returns none when manifest build <= currentBuild', () {
      final decision = decideUpdate(
        currentBuild: 3,
        installApkBuild: 3,
        manifest: sampleManifest,
      );
      expect(decision.hasUpdate, isFalse);
    });

    test('returns update when manifest build > currentBuild even without installApkBuild', () {
      final decision = decideUpdate(
        currentBuild: 1,
        manifest: sampleManifest,
        abi: 'arm64-v8a',
      );
      expect(decision.hasUpdate, isTrue);
      expect(decision.forced, isFalse);
      expect(decision.targetBuild, 3);
      expect(decision.targetVersion, '1.2.0');
      expect(decision.asset!.size, 18500000);
      expect(decision.asset!.url, contains('church-portal-arm64.apk'));
    });

    test('evaluates manifest directly even when installApkBuild drifts from manifest build', () {
      final decision = decideUpdate(
        currentBuild: 1,
        installApkBuild: 4, // admin value drifted from manifest build 3
        manifest: sampleManifest,
      );
      expect(decision.hasUpdate, isTrue);
      expect(decision.forced, isFalse);
      expect(decision.targetBuild, 3);
    });

    test('respects user dismissal when not forced', () {
      final decision = decideUpdate(
        currentBuild: 1,
        installApkBuild: 3,
        manifest: sampleManifest,
        dismissedBuild: 3,
      );
      expect(decision.hasUpdate, isFalse);
    });

    test('ignores dismissal when currentBuild < minSupportedBuild (forced)', () {
      final forcedManifest = UpdateManifest.fromJson({
        ...sampleManifest.toJson(),
        'minSupportedBuild': 2,
      });

      final decision = decideUpdate(
        currentBuild: 1, // 1 < 2 -> forced
        installApkBuild: 3,
        manifest: forcedManifest,
        dismissedBuild: 3,
      );
      expect(decision.hasUpdate, isTrue);
      expect(decision.forced, isTrue);
    });

    test('picks correct ABI asset', () {
      final arm32Decision = decideUpdate(
        currentBuild: 1,
        installApkBuild: 3,
        manifest: sampleManifest,
        abi: 'armeabi-v7a',
      );
      expect(arm32Decision.hasUpdate, isTrue);
      expect(arm32Decision.asset!.url, contains('church-portal-arm32.apk'));
    });

    test('a 32-bit abi name does not fall through to the arm64 apk', () {
      final decision = decideUpdate(
        currentBuild: 1,
        installApkBuild: 3,
        manifest: sampleManifest,
        abi: 'armeabi',
      );
      expect(decision.asset!.url, contains('church-portal-arm32.apk'));
    });

    group('minSupportedBuild = 8 launch gate', () {
      final release107Manifest = UpdateManifest.fromJson({
        ...sampleManifest.toJson(),
        'version': '1.0.7',
        'build': 8,
        'minSupportedBuild': 8,
      });

      test('forces update when currentBuild == 7, installApkBuild == 8, and minSupportedBuild == 8', () {
        final decision = decideUpdate(
          currentBuild: 7,
          installApkBuild: 8,
          manifest: release107Manifest,
          dismissedBuild: 8,
        );
        expect(decision.hasUpdate, isTrue);
        expect(decision.isForced, isTrue);
        expect(decision.targetBuild, 8);
        expect(decision.targetVersion, '1.0.7');
      });

      test('returns UpdateDecision.none when currentBuild == 8 and minSupportedBuild == 8', () {
        final decision = decideUpdate(
          currentBuild: 8,
          installApkBuild: 8,
          manifest: release107Manifest,
        );
        expect(decision.hasUpdate, isFalse);
        expect(decision, same(UpdateDecision.none));
      });

      test('forces update when installApkBuild is stale (0 or 7) and minSupportedBuild == 8', () {
        for (final staleInstallApkBuild in [null, 0, 7]) {
          final decision = decideUpdate(
            currentBuild: 7,
            installApkBuild: staleInstallApkBuild,
            manifest: release107Manifest,
            dismissedBuild: 8,
          );
          expect(decision.hasUpdate, isTrue, reason: 'installApkBuild=$staleInstallApkBuild');
          expect(decision.isForced, isTrue, reason: 'installApkBuild=$staleInstallApkBuild');
          expect(decision.targetBuild, 8, reason: 'installApkBuild=$staleInstallApkBuild');
          expect(decision.targetVersion, '1.0.7', reason: 'installApkBuild=$staleInstallApkBuild');
        }
      });
    });
  });

  test('shippedApkAbi keeps a 64-bit phone on the higher versionCode split', () {
    expect(shippedApkAbi('arm64-v8a'), 'arm64-v8a');
    expect(shippedApkAbi(' ARM64-V8A '), 'arm64-v8a');
    expect(shippedApkAbi('armeabi-v7a'), 'armeabi-v7a');
    expect(shippedApkAbi('armeabi'), 'armeabi-v7a');
    expect(shippedApkAbi('x86_64'), 'arm64-v8a');
  });

  group('Split-ABI build normalization', () {
    test('normalizeInstalledAppBuild strips ABI thousands digit', () {
      expect(normalizeInstalledAppBuild(2009), 9); // arm64 1.0.8+9
      expect(normalizeInstalledAppBuild(1009), 9); // arm32 1.0.8+9
      expect(normalizeInstalledAppBuild(9), 9); // plain pubspec build
    });

    test('readCurrentAppBuild returns normalized pubspec build from PackageInfo', () async {
      for (final (raw, expected) in const [('2009', 9), ('1009', 9), ('9', 9)]) {
        PackageInfo.setMockInitialValues(
          appName: 'Church Portal',
          packageName: 'com.asafrachurch.church_portal',
          version: '1.0.8',
          buildNumber: raw,
          buildSignature: '',
        );
        expect(await app_build_io.readCurrentAppBuild(), expected, reason: 'raw=$raw');
      }
    });

    test('decideUpdate compares normalized split-ABI build 2009 against manifest build 10', () {
      final optionalManifest = UpdateManifest.fromJson({
        ...sampleManifest.toJson(),
        'version': '1.0.9',
        'build': 10,
        'minSupportedBuild': 8,
      });
      final optionalDecision = decideUpdate(
        currentBuild: normalizeInstalledAppBuild(2009),
        manifest: optionalManifest,
      );
      expect(optionalDecision.hasUpdate, isTrue);
      expect(optionalDecision.forced, isFalse);
      expect(optionalDecision.targetBuild, 10);

      final forcedManifest = UpdateManifest.fromJson({
        ...optionalManifest.toJson(),
        'minSupportedBuild': 10,
      });
      final forcedDecision = decideUpdate(
        currentBuild: normalizeInstalledAppBuild(2009),
        manifest: forcedManifest,
      );
      expect(forcedDecision.hasUpdate, isTrue);
      expect(forcedDecision.forced, isTrue);
      expect(forcedDecision.targetBuild, 10);
    });
  });

  test('applicationId is stable and a release keystore cannot fall back to debug', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('applicationId = "com.asafrachurch.church_portal"'));
    expect(gradle, contains('versionCode = flutter.versionCode'));
    expect(gradle, contains('ANDROID_REQUIRE_RELEASE_SIGNING'));
    expect(gradle, contains('Refusing to sign with the debug keystore'));
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final build = RegExp(r'^version:\s*[0-9.]+\+(\d+)', multiLine: true).firstMatch(pubspec);
    expect(int.parse(build!.group(1)!), greaterThan(3), reason: 'build must rise past the published 1.0.2+3');
  });

  group('UpdateSheet localized version and MB labels (AR & EN)', () {
    testWidgets('shows localized version and MB download progress without overflow at narrow/scaled viewports',
        (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const decision = UpdateDecision(
        hasUpdate: true,
        forced: false,
        targetVersion: '2.1.0',
        targetBuild: 210,
        notesAr: 'تحسينات جديدة',
        notesEn: 'New improvements',
        asset: ApkAsset(url: 'https://example.com/app.apk', sha256: 'abc', size: 19293798),
      );

      for (final (locale, scale, expectedVer, expectedProgress) in const [
        (Locale('ar'), 1.6, 'إصدار 2.1.0', '9.2 م.ب / 18.4 م.ب (50%)'),
        (Locale('ar'), 1.3, 'إصدار 2.1.0', '9.2 م.ب / 18.4 م.ب (50%)'),
        (Locale('en'), 1.0, 'v2.1.0', '9.2 MB / 18.4 MB (50%)'),
      ]) {
        final ctrl = StreamController<UpdateDownloadProgress>.broadcast();
        addTearDown(ctrl.close);
        final updater = _ProgressStubUpdater(ctrl.stream);

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('sheet-$locale-$scale'),
            overrides: [appUpdaterProvider.overrideWithValue(updater)],
            child: MaterialApp(
              locale: locale,
              theme: buildTheme(locale),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: MediaQuery(
                data: MediaQueryData(size: const Size(320, 720), textScaler: TextScaler.linear(scale)),
                child: const Scaffold(
                  body: SingleChildScrollView(
                    child: UpdateSheet(decision: decision, autoStart: true),
                  ),
                ),
              ),
            ),
          ),
        );

        ctrl.add(const UpdateDownloadProgress(
          downloadedBytes: 9646899,
          totalBytes: 19293798,
          percent: 0.5,
        ));
        await tester.pump();
        await tester.pump();

        expect(find.text(expectedVer), findsOneWidget);
        expect(find.text(expectedProgress), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}

class _ProgressStubUpdater extends AppUpdater {
  final Stream<UpdateDownloadProgress> _stream;
  _ProgressStubUpdater(this._stream);

  @override
  Stream<UpdateDownloadProgress> downloadUpdate(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) =>
      _stream;
}
