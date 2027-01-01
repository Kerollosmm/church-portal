import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/app_updater_io.dart' show PlatformAppUpdater;
import 'package:church_portal/data/error_reporting.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/update_banner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late HttpServer testServer;
  late List<int> samplePayload;
  late String sampleSha256;

  setUpAll(() async {
    samplePayload = utf8.encode('church-portal-test-apk-payload-content-1234567890');
    sampleSha256 = sha256.convert(samplePayload).toString();
  });

  setUp(() async {
    HttpOverrides.global = _RealHttpOverrides();
    tempDir = await Directory.systemTemp.createTemp('church_portal_update_test_');
    testServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    ErrorReporting.debugSink = null;
    await testServer.close(force: true);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('AppUpdater IO downloader and verification tests', () {
    test('downloadUpdate validates matching SHA-256 and renames .part to .apk', () async {
      testServer.listen((HttpRequest request) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.binary;
        request.response.contentLength = samplePayload.length;
        request.response.add(samplePayload);
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
      );

      final asset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      final progressEvents = await updater.downloadUpdate(asset, build: 101).toList();

      expect(progressEvents.isNotEmpty, isTrue);
      final lastProgress = progressEvents.last;
      expect(lastProgress.isDone, isTrue);
      expect(lastProgress.downloadedBytes, samplePayload.length);
      expect(lastProgress.totalBytes, samplePayload.length);
      expect(lastProgress.percent, 1.0);

      final updatesDir = Directory('${tempDir.path}/updates');
      final finalFile = File('${updatesDir.path}/church-portal-101.apk');
      final partFile = File('${updatesDir.path}/church-portal-101.apk.part');

      expect(finalFile.existsSync(), isTrue);
      expect(partFile.existsSync(), isFalse);
      expect(await finalFile.readAsBytes(), samplePayload);
    });

    test('downloadUpdate throws UpdateIntegrityException and deletes file on hash mismatch', () async {
      testServer.listen((HttpRequest request) {
        request.response.statusCode = HttpStatus.ok;
        request.response.add(samplePayload);
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
      );

      final mismatchAsset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
        size: samplePayload.length,
      );

      await expectLater(
        updater.downloadUpdate(mismatchAsset, build: 102).drain(),
        throwsA(isA<UpdateIntegrityException>()),
      );

      final updatesDir = Directory('${tempDir.path}/updates');
      final partFile = File('${updatesDir.path}/church-portal-102.apk.part');
      final finalFile = File('${updatesDir.path}/church-portal-102.apk');

      expect(partFile.existsSync(), isFalse);
      expect(finalFile.existsSync(), isFalse);
    });

    test('downloadUpdate generates HTTP Range header on partial file and resumes download', () async {
      final halfLength = samplePayload.length ~/ 2;
      final existingBytes = samplePayload.sublist(0, halfLength);
      final remainingBytes = samplePayload.sublist(halfLength);

      final updatesDir = Directory('${tempDir.path}/updates');
      await updatesDir.create(recursive: true);
      final partFile = File('${updatesDir.path}/church-portal-103.apk.part');
      await partFile.writeAsBytes(existingBytes, flush: true);

      String? receivedRangeHeader;

      testServer.listen((HttpRequest request) {
        receivedRangeHeader = request.headers.value(HttpHeaders.rangeHeader);
        if (receivedRangeHeader != null && receivedRangeHeader!.startsWith('bytes=')) {
          request.response.statusCode = HttpStatus.partialContent; // 206
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $halfLength-${samplePayload.length - 1}/${samplePayload.length}',
          );
          request.response.add(remainingBytes);
        } else {
          request.response.statusCode = HttpStatus.ok;
          request.response.add(samplePayload);
        }
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
      );

      final asset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      final progressEvents = await updater.downloadUpdate(asset, build: 103).toList();

      expect(receivedRangeHeader, 'bytes=$halfLength-');
      expect(progressEvents.last.isDone, isTrue);

      final finalFile = File('${updatesDir.path}/church-portal-103.apk');
      expect(finalFile.existsSync(), isTrue);
      expect(partFile.existsSync(), isFalse);
      expect(await finalFile.readAsBytes(), samplePayload);
    });

    test('downloadUpdate fails with TimeoutException when response stream stalls mid-download', () async {
      expect(PlatformAppUpdater.downloadIdleTimeout, const Duration(seconds: 30));

      final stalledSockets = <Socket>[];
      final stalledServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      stalledServer.listen((socket) {
        stalledSockets.add(socket);
        socket.write(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: application/octet-stream\r\n'
          'Content-Length: ${samplePayload.length}\r\n'
          '\r\n',
        );
        socket.add(samplePayload.sublist(0, 8));
        // Deliberately stop sending bytes so the stream idles/stalls.
      });
      addTearDown(() async {
        for (final s in stalledSockets) {
          s.destroy();
        }
        await stalledServer.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
        downloadTimeout: const Duration(milliseconds: 120),
      );
      final asset = ApkAsset(
        url: 'http://${stalledServer.address.host}:${stalledServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      await expectLater(
        updater.downloadUpdate(asset, build: 104).drain(),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('downloadUpdate rejects invalid size, empty sha256, and unsafe URL before cache check', () async {
      final updatesDir = Directory('${tempDir.path}/updates');
      await updatesDir.create(recursive: true);
      final cachedFile = File('${updatesDir.path}/church-portal-105.apk');
      await cachedFile.writeAsBytes(const <int>[]);

      final updater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'https://example.com/app/android/version.json',
      );
      for (final badAsset in [
        ApkAsset(url: 'https://example.com/app.apk', sha256: sampleSha256, size: 0),
        ApkAsset(url: 'https://example.com/app.apk', sha256: sampleSha256, size: -1),
        ApkAsset(url: 'https://example.com/app.apk', sha256: '   ', size: samplePayload.length),
        ApkAsset(url: 'javascript:alert(1)', sha256: sampleSha256, size: samplePayload.length),
      ]) {
        await expectLater(
          updater.downloadUpdate(badAsset, build: 105).drain(),
          throwsA(isA<UpdateIntegrityException>()),
          reason: '${badAsset.url}|${badAsset.size}|${badAsset.sha256}',
        );
      }
      // Guard fired before stale cleanup or cached-file read.
      expect(cachedFile.existsSync(), isTrue);
    });

    test('checkForUpdate rejects malformed manifest via parseAppReleaseManifestJson', () async {
      testServer.listen((HttpRequest request) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'schema': 99,
          'version': '',
          'build': 0,
          'apks': 'invalid',
        }));
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/version.json',
      );
      final decision = await updater.checkForUpdate(currentBuild: 1);
      expect(decision, same(UpdateDecision.none));
    });

    test('downloadUpdate resolves root-relative APK URL against winning manifest origin', () async {
      testServer.listen((HttpRequest request) {
        if (request.uri.path == '/app/android/version.json') {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'schema': 1,
            'version': '2.0.0',
            'build': 106,
            'minSupportedBuild': 1,
            'publishedAt': '2026-12-20T10:00:00Z',
            'notesAr': '',
            'notesEn': '',
            'certSha256': '',
            'apks': {
              'arm64-v8a': {
                'url': '/app/android/church-portal-arm64.apk',
                'sha256': sampleSha256,
                'size': samplePayload.length,
              },
            },
          }));
        } else if (request.uri.path == '/app/android/church-portal-arm64.apk') {
          request.response.statusCode = HttpStatus.ok;
          request.response.add(samplePayload);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/app/android/version.json',
      );
      final decision = await updater.checkForUpdate(currentBuild: 1);
      expect(decision?.hasUpdate, isTrue);
      final events = await updater.downloadUpdate(decision!.asset!, build: decision.targetBuild).toList();
      expect(events.last.isDone, isTrue);
    });

    test('checkForUpdate binds root-relative APK URL to winning host across later checks', () async {
      final serverB = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => serverB.close(force: true));

      final hits = {'a': 0, 'b': 0};
      void bindHost(HttpServer server, String key, int build) {
        server.listen((request) {
          if (request.uri.path == '/app/android/version.json') {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'schema': 1, 'version': '2.0.$build', 'build': build, 'minSupportedBuild': 1,
                'publishedAt': '2026-12-20T10:00:00Z', 'notesAr': '', 'notesEn': '', 'certSha256': '',
                'apks': {
                  'arm64-v8a': {'url': '/app/android/church-portal-arm64.apk', 'sha256': sampleSha256, 'size': samplePayload.length},
                },
              }));
          } else if (request.uri.path == '/app/android/church-portal-arm64.apk') {
            hits[key] = hits[key]! + 1;
            if (key == 'a') {
              request.response..statusCode = HttpStatus.ok..add(samplePayload);
            } else {
              request.response.statusCode = HttpStatus.notFound;
            }
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          request.response.close();
        });
      }

      bindHost(testServer, 'a', 107);
      bindHost(serverB, 'b', 108);
      final hostA = 'http://${testServer.address.host}:${testServer.port}';
      final hostB = 'http://${serverB.address.host}:${serverB.port}';
      final updater = AppUpdater(cacheDirectory: tempDir, defaultManifestUrl: '$hostA/app/android/version.json');
      final decisionA = await updater.checkForUpdate(currentBuild: 1, manifestUrl: '$hostA/app/android/version.json');
      final decisionB = await updater.checkForUpdate(currentBuild: 1, manifestUrl: '$hostB/app/android/version.json');
      final events = await updater.downloadUpdate(decisionA!.asset!, build: decisionA.targetBuild).toList();

      expect({
        'assetAOrigin': Uri.parse(decisionA.asset!.url).origin,
        'assetBOrigin': Uri.parse(decisionB!.asset!.url).origin,
        'hostADownloads': hits['a'],
        'hostBDownloads': hits['b'],
        'done': events.last.isDone,
      }, {
        'assetAOrigin': hostA,
        'assetBOrigin': hostB,
        'hostADownloads': 1,
        'hostBDownloads': 0,
        'done': true,
      });
    });
  });

  group('Dismiss update persistence tests', () {
    test('dismissUpdate persists dismissed build to SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final updater = AppUpdater(cacheDirectory: tempDir);

      await updater.dismissUpdate(42);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(AppUpdater.dismissedKey), 42);
    });

    test('dismissUpdate completes without throwing when SharedPreferences throws PlatformException', () async {
      final updater = PlatformAppUpdater(cacheDirectory: tempDir)
        ..sharedPreferencesProvider = () async => throw PlatformException(
              code: 'PREFS_ERR',
              message: 'SharedPreferences storage unavailable',
            );

      await expectLater(updater.dismissUpdate(42), completes);
    });

    test('checkForUpdate ignores persisted dismissed build and only clears when installed build >= manifest build',
        () async {
      SharedPreferences.setMockInitialValues({
        AppUpdater.dismissedKey: 50,
      });

      final manifestData = {
        'schema': 1,
        'version': '1.5.0',
        'build': 50,
        'minSupportedBuild': 1,
        'publishedAt': '2026-11-08T10:00:00Z',
        'notesAr': 'ملاحظات',
        'notesEn': 'Notes',
        'certSha256': '',
        'apks': {
          'arm64-v8a': {
            'url': 'https://example.com/app.apk',
            'sha256': 'abc',
            'size': 12345,
          },
        },
      };

      testServer.listen((HttpRequest request) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(manifestData));
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/version.json',
      );

      final pending = await updater.checkForUpdate(
        currentBuild: 10,
        installApkBuild: 50,
      );
      expect(pending, isNotNull);
      expect(pending!.hasUpdate, isTrue);
      expect(pending.isForced, isFalse);

      final updated = await updater.checkForUpdate(
        currentBuild: 50,
        installApkBuild: 50,
      );
      expect(updated, isNotNull);
      expect(updated!.hasUpdate, isFalse);
    });

    test('checkForUpdate sets 8 s connectionTimeout and returns UpdateDecision.none when server stalls', () async {
      expect(PlatformAppUpdater.manifestTimeout, const Duration(seconds: 8));

      final stalledSockets = <Socket>[];
      final stalledServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      stalledServer.listen((socket) {
        stalledSockets.add(socket);
        // Accept TCP connection and intentionally never send HTTP headers/body.
      });
      addTearDown(() async {
        for (final s in stalledSockets) {
          s.destroy();
        }
        await stalledServer.close();
      });

      final seenTimeouts = <Duration?>[];
      final defaultClient = HttpClient();
      final defaultUpdater = AppUpdater(
        cacheDirectory: tempDir,
        clientFactory: () => defaultClient,
        defaultManifestUrl: 'http://${stalledServer.address.host}:${stalledServer.port}/version.json',
      );
      // Verify default connectionTimeout is wired before the stalled test runs.
      unawaited(
        defaultUpdater
            .checkForUpdate(currentBuild: 1, installApkBuild: 2)
            .catchError((_) => null),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      seenTimeouts.add(defaultClient.connectionTimeout);
      defaultClient.close(force: true);
      expect(seenTimeouts.single, const Duration(seconds: 8));

      final fastTimeoutUpdater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${stalledServer.address.host}:${stalledServer.port}/version.json',
        timeout: const Duration(milliseconds: 120),
      );
      final decision = await fastTimeoutUpdater.checkForUpdate(
        currentBuild: 1,
        installApkBuild: 2,
      );
      expect(decision, isNotNull);
      expect(decision!.hasUpdate, isFalse);
    });

    test('checkForUpdate returns forced update from version.json even when installApkBuild is stale (0 or 7)',
        () async {
      SharedPreferences.setMockInitialValues({});

      final manifestData = {
        'schema': 1,
        'version': '1.0.7',
        'build': 8,
        'minSupportedBuild': 8,
        'publishedAt': '2026-12-04T10:00:00Z',
        'notesAr': 'تحديث إلزامي',
        'notesEn': 'Required update',
        'certSha256': 'AA:BB',
        'apks': {
          'arm64-v8a': {
            'url': 'https://example.com/app-arm64.apk',
            'sha256': 'abc',
            'size': 12345,
          },
        },
      };

      testServer.listen((HttpRequest request) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(manifestData));
        request.response.close();
      });

      final updater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/version.json',
      );

      for (final staleBuild in [null, 0, 7]) {
        final decision = await updater.checkForUpdate(
          currentBuild: 7,
          installApkBuild: staleBuild,
        );
        expect(decision, isNotNull);
        expect(decision!.hasUpdate, isTrue);
        expect(decision.isForced, isTrue);
        expect(decision.targetBuild, 8);
      }
    });

    test('updateDecisionProvider resolves forced update from manifest without gating on installApkBuild', () async {
      SharedPreferences.setMockInitialValues({});
      final manifestData = {
        'schema': 1,
        'version': '1.0.7',
        'build': 8,
        'minSupportedBuild': 8,
        'publishedAt': '2026-12-04T10:00:00Z',
        'notesAr': 'تحديث إلزامي',
        'notesEn': 'Required update',
        'certSha256': 'AA:BB',
        'apks': {
          'arm64-v8a': {
            'url': 'https://example.com/app-arm64.apk',
            'sha256': 'abc',
            'size': 12345,
          },
        },
      };

      testServer.listen((HttpRequest request) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(manifestData));
        request.response.close();
      });

      final updater = _SupportedAppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/version.json',
      );
      final container = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 7),
        ],
      );
      addTearDown(container.dispose);

      final decision = await container.read(updateDecisionProvider.future);
      expect(decision, isNotNull);
      expect(decision!.hasUpdate, isTrue);
      expect(decision.isForced, isTrue);
      expect(decision.targetBuild, 8);
    });
  });

  group('UpdateBanner widget tests', () {
    Widget buildBannerWrapper({
      required UpdateDecision decision,
      AppUpdater? customUpdater,
    }) {
      return ProviderScope(
        overrides: [
          if (customUpdater != null) appUpdaterProvider.overrideWithValue(customUpdater),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: UpdateBanner(
              decision: decision,
              autoStartDownload: false,
            ),
          ),
        ),
      );
    }

    testWidgets('optional update shows non-dismissible banner without close button and does not auto-open UpdateSheet',
        (tester) async {
      const decision = UpdateDecision(
        hasUpdate: true,
        forced: false,
        targetVersion: '2.1.0',
        targetBuild: 210,
        notesAr: 'تحسينات وإصلاحات جديدة',
        notesEn: 'New improvements and fixes',
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(buildBannerWrapper(decision: decision));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('appUpdateBanner')), findsOneWidget);
      expect(find.byType(UpdateSheet), findsNothing);
      expect(find.textContaining('2.1.0'), findsOneWidget);
      expect(find.text('تحديث الآن'), findsOneWidget);
      expect(find.byKey(const Key('dismissUpdateButton')), findsNothing);
    });

    testWidgets('forced update hides dismiss button', (tester) async {
      const forcedDecision = UpdateDecision(
        hasUpdate: true,
        forced: true,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(buildBannerWrapper(decision: forcedDecision));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('appUpdateBanner')), findsOneWidget);
      expect(find.byKey(const Key('dismissUpdateButton')), findsNothing);
    });

    testWidgets('optional UpdateSheet closes back to the persistent banner', (tester) async {
      const decision = UpdateDecision(
        hasUpdate: true,
        forced: false,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(buildBannerWrapper(decision: decision));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('updateNowButton')));
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);

      await tester.tap(find.descendant(
        of: find.byType(UpdateSheet),
        matching: find.byIcon(Icons.close_rounded),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(UpdateSheet), findsNothing);
      expect(find.byKey(const Key('appUpdateBanner')), findsOneWidget);
      expect(find.byKey(const Key('dismissUpdateButton')), findsNothing);
    });

    testWidgets('banner stays visible on start and resume while newer build exists and disappears once updated',
        (tester) async {
      var installedBuild = 10;
      var checkCalls = 0;
      const manifest = UpdateManifest(
        schema: 1,
        version: '1.1.0',
        build: 11,
        minSupportedBuild: 8,
        publishedAt: '2026-12-14T10:00:00Z',
        notesAr: 'تحسينات جديدة',
        notesEn: 'New improvements',
        certSha256: '',
        apks: {
          'arm64-v8a': ApkAsset(url: 'https://example.com/app.apk', sha256: 'abc', size: 1000),
        },
      );
      final updater = _LifecycleCheckUpdater(
        onCheck: (currentBuild) {
          checkCalls++;
          return decideUpdate(currentBuild: installedBuild, manifest: manifest, dismissedBuild: 11);
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appUpdaterProvider.overrideWithValue(updater),
            currentAppBuildProvider.overrideWith((ref) async => installedBuild),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: UpdateBanner(autoStartDownload: false)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(checkCalls, 1);
      expect(find.byKey(const Key('appUpdateBanner')), findsOneWidget);
      expect(find.byKey(const Key('dismissUpdateButton')), findsNothing);

      // Resuming while still on build 10 re-checks and keeps the banner visible.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(checkCalls, 2);
      expect(find.byKey(const Key('appUpdateBanner')), findsOneWidget);

      // Once installed build >= manifest build, resuming hides the banner.
      installedBuild = 11;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(checkCalls, 3);
      expect(find.byKey(const Key('appUpdateBanner')), findsNothing);
    });

    testWidgets('tapping update now button opens modal sheet with release notes', (tester) async {
      const decision = UpdateDecision(
        hasUpdate: true,
        forced: false,
        targetVersion: '2.1.0',
        targetBuild: 210,
        notesAr: 'ملاحظات الإصدار التجريبية',
        notesEn: 'Test release notes',
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(buildBannerWrapper(decision: decision));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('updateNowButton')));
      await tester.pumpAndSettle();

      expect(find.byType(UpdateSheet), findsOneWidget);
      expect(find.text('تحديث التطبيق'), findsOneWidget);
      expect(find.text('إصدار \u20662.1.0\u2069'), findsOneWidget);
      expect(find.text('ملاحظات الإصدار التجريبية'), findsOneWidget);
      expect(find.byKey(const Key('startDownloadButton')), findsOneWidget);
    });

    testWidgets('forced update auto-opens modal sheet with non-dismissible barrier without tap', (tester) async {
      const forcedDecision = UpdateDecision(
        hasUpdate: true,
        forced: true,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(buildBannerWrapper(decision: forcedDecision));
      await tester.pumpAndSettle();

      expect(find.byType(UpdateSheet), findsOneWidget);
      final modalBarrierFinder = find.byType(ModalBarrier);
      expect(modalBarrierFinder, findsWidgets);
      final barrier = tester.widget<ModalBarrier>(modalBarrierFinder.last);
      expect(barrier.dismissible, isFalse);
    });

    testWidgets('repeated rebuilds while forced UpdateSheet is open do not stack duplicate sheets', (tester) async {
      const forcedDecision = UpdateDecision(
        hasUpdate: true,
        forced: true,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      late StateSetter triggerRebuild;
      var tick = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: StatefulBuilder(
              builder: (context, setState) {
                triggerRebuild = setState;
                return Scaffold(
                  body: Column(
                    children: [
                      const UpdateBanner(decision: forcedDecision, autoStartDownload: false),
                      Text('tick-$tick'),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);

      for (var i = 1; i <= 3; i++) {
        triggerRebuild(() => tick = i);
        await tester.pumpAndSettle();
      }
      expect(find.byType(UpdateSheet), findsOneWidget);
    });

    testWidgets('hideBanner hides banner strip but still auto-opens forced UpdateSheet', (tester) async {
      const forcedDecision = UpdateDecision(
        hasUpdate: true,
        forced: true,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(
              body: UpdateBanner(
                decision: forcedDecision,
                autoStartDownload: false,
                hideBanner: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('appUpdateBanner')), findsNothing);
      expect(find.byType(UpdateSheet), findsOneWidget);
    });

    testWidgets('standalone UpdateSheet registers localized strings cleanly', (tester) async {
      const decision = UpdateDecision(
        hasUpdate: true,
        forced: false,
        targetVersion: '2.1.0',
        targetBuild: 210,
        notesAr: 'تحديث منفرد',
        notesEn: 'Standalone update',
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: SingleChildScrollView(
                child: UpdateSheet(decision: decision, autoStart: false),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('تحديث التطبيق'), findsOneWidget);
      expect(find.text('تحديث منفرد'), findsOneWidget);
    });

    testWidgets('forced update sheet blocks Android Back', (tester) async {
      const forcedDecision = UpdateDecision(
        hasUpdate: true,
        forced: true,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(buildBannerWrapper(decision: forcedDecision));
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);
    });

    testWidgets('optional update sheet pops on Android Back', (tester) async {
      const optionalDecision = UpdateDecision(
        hasUpdate: true,
        forced: false,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );
      await tester.pumpWidget(buildBannerWrapper(decision: optionalDecision));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('updateNowButton')));
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsNothing);
    });

    testWidgets('permissionNeeded re-checks install permission on app resume', (tester) async {
      final fakeUpdater = _FakeResumeAppUpdater(cacheDirectory: tempDir);
      const decision = UpdateDecision(
        hasUpdate: true,
        forced: true,
        targetVersion: '2.1.0',
        targetBuild: 210,
        asset: ApkAsset(url: 'https://example.com/test.apk', sha256: 'abc', size: 1000),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appUpdaterProvider.overrideWithValue(fakeUpdater)],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(
              body: SingleChildScrollView(
                child: UpdateSheet(decision: decision, autoStart: true),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('openSettingsButton')), findsOneWidget);
      expect(fakeUpdater.installCalls, 0);

      // Resuming before permission is granted keeps the permission prompt.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('openSettingsButton')), findsOneWidget);
      expect(fakeUpdater.installCalls, 0);

      // Grant permission in Settings and resume again -> triggers install.
      fakeUpdater.canInstall = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(fakeUpdater.installCalls, 1);
    });
  });

  group('Post-upgrade cleanup, signature deletion, and updater telemetry', () {
    test('updateDecisionProvider cleans builds <= currentBuild, skips null/pending, and forwards activeDownloadBuild',
        () async {
      final cleanupCalls = <(int? keepBuild, int? maxBuild)>[];
      UpdateDecision? nextDecision = UpdateDecision.none;
      int? fakeActiveBuild;
      var throwOnCleanup = false;

      final updater = _CleanupTrackingUpdater(
        onCheck: (_) async => nextDecision,
        getActiveDownloadBuild: () => fakeActiveBuild,
        onCleanup: ({int? keepBuild, int? maxBuild}) async {
          cleanupCalls.add((keepBuild, maxBuild));
          if (throwOnCleanup) throw StateError('disk error');
        },
      );

      // 1. UpdateDecision.none triggers cleanup with maxBuild == currentBuild and tolerates errors.
      throwOnCleanup = true;
      final containerNone = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 10),
        ],
      );
      addTearDown(containerNone.dispose);
      final decisionNone = await containerNone.read(updateDecisionProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(decisionNone, same(UpdateDecision.none));
      expect(cleanupCalls, [(null, 10)]);

      // 2. Active download build is forwarded as keepBuild.
      throwOnCleanup = false;
      fakeActiveBuild = 11;
      final containerActive = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 10),
        ],
      );
      addTearDown(containerActive.dispose);
      final decisionActive = await containerActive.read(updateDecisionProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(decisionActive, same(UpdateDecision.none));
      expect(cleanupCalls, [(null, 10), (11, 10)]);

      // 3. null decision does NOT invoke cleanupStaleUpdates.
      fakeActiveBuild = null;
      nextDecision = null;
      final containerNull = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 10),
        ],
      );
      addTearDown(containerNull.dispose);
      final decisionNull = await containerNull.read(updateDecisionProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(decisionNull, isNull);
      expect(cleanupCalls.length, 2);

      // 4. Pending update does NOT invoke cleanupStaleUpdates.
      nextDecision = const UpdateDecision(
        hasUpdate: true,
        targetBuild: 11,
        targetVersion: '1.1.0',
        asset: ApkAsset(url: 'https://example.com/app.apk', sha256: 'abc', size: 1000),
      );
      final containerPending = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 10),
        ],
      );
      addTearDown(containerPending.dispose);
      final decisionPending = await containerPending.read(updateDecisionProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(decisionPending?.hasUpdate, isTrue);
      expect(cleanupCalls.length, 2);
    });

    test('offline updateDecisionProvider check preserves cached newer APK and resumable partial file', () async {
      final updatesDir = Directory('${tempDir.path}/updates')..createSync(recursive: true);
      final obsoleteApk = File('${updatesDir.path}/church-portal-8.apk')..writeAsStringSync('obsolete');
      final installedApk = File('${updatesDir.path}/church-portal-10.apk')..writeAsStringSync('installed');
      final pendingApk = File('${updatesDir.path}/church-portal-11.apk')..writeAsStringSync('pending-apk');
      final pendingPart = File('${updatesDir.path}/church-portal-11.apk.part')..writeAsStringSync('pending-part');

      final offlineUpdater = _SupportedAppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'https://example.com/version.json',
        clientFactory: () => throw const SocketException('Failed host lookup'),
      );
      final container = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(offlineUpdater),
          currentAppBuildProvider.overrideWith((ref) async => 10),
        ],
      );
      addTearDown(container.dispose);

      final decision = await container.read(updateDecisionProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(decision, same(UpdateDecision.none));
      // Known installed/obsolete builds (<= currentBuild) are removed.
      expect(obsoleteApk.existsSync(), isFalse);
      expect(installedApk.existsSync(), isFalse);
      // Pending newer update files (> currentBuild) survive the offline check.
      expect(pendingApk.existsSync(), isTrue);
      expect(pendingPart.existsSync(), isTrue);
    });

    test('cleanup during active download preserves its partial file and allows download to complete', () async {
      final updatesDir = Directory('${tempDir.path}/updates')..createSync(recursive: true);
      final staleApk = File('${updatesDir.path}/church-portal-8.apk')..writeAsStringSync('stale');

      final firstChunkSent = Completer<void>();
      final allowFinish = Completer<void>();
      final splitAt = samplePayload.length ~/ 2;

      testServer.listen((HttpRequest request) async {
        if (request.uri.path == '/version.json') {
          request.response
            ..statusCode = HttpStatus.serviceUnavailable
            ..close();
          return;
        }
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentLength = samplePayload.length;
        request.response.add(samplePayload.sublist(0, splitAt));
        await request.response.flush();
        if (!firstChunkSent.isCompleted) firstChunkSent.complete();
        await allowFinish.future;
        request.response.add(samplePayload.sublist(splitAt));
        await request.response.close();
      });

      final updater = _SupportedAppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/version.json',
      );
      final asset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      final events = <UpdateDownloadProgress>[];
      final downloadDone = Completer<void>();
      final sub = updater.downloadUpdate(asset, build: 11).listen(
            events.add,
            onError: downloadDone.completeError,
            onDone: downloadDone.complete,
          );
      addTearDown(sub.cancel);

      await firstChunkSent.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(updater.activeDownloadBuild, 11);

      final partFile = File('${updatesDir.path}/church-portal-11.apk.part');
      expect(partFile.existsSync(), isTrue);

      // Re-create a stale file and trigger both updateDecisionProvider (failing check)
      // and a direct cleanupStaleUpdates() call without keepBuild while download is active.
      staleApk.writeAsStringSync('stale-again');
      final container = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 11),
        ],
      );
      addTearDown(container.dispose);

      await container.read(updateDecisionProvider.future);
      await updater.cleanupStaleUpdates();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(staleApk.existsSync(), isFalse);
      expect(partFile.existsSync(), isTrue);

      allowFinish.complete();
      await downloadDone.future;

      expect(updater.activeDownloadBuild, isNull);
      expect(events.last.isDone, isTrue);
      expect(File(events.last.filePath!).existsSync(), isTrue);
    });

    test('updateDecisionProvider deletes stale APK and .part files on disk when installed build is current', () async {
      final updatesDir = Directory('${tempDir.path}/updates')..createSync(recursive: true);
      final staleApk = File('${updatesDir.path}/church-portal-8.apk')..writeAsStringSync('old-apk');
      final stalePart = File('${updatesDir.path}/church-portal-8.apk.part')..writeAsStringSync('old-part');
      final nonApk = File('${updatesDir.path}/keep.txt')..writeAsStringSync('keep');

      testServer.listen((HttpRequest request) {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'schema': 1,
            'version': '1.0.8',
            'build': 8,
            'minSupportedBuild': 1,
            'publishedAt': '2026-12-20T10:00:00Z',
            'notesAr': '',
            'notesEn': '',
            'certSha256': '',
            'apks': {
              'arm64-v8a': {
                'url': 'https://example.com/app.apk',
                'sha256': sampleSha256,
                'size': samplePayload.length,
              },
            },
          }))
          ..close();
      });

      final updater = _SupportedAppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'http://${testServer.address.host}:${testServer.port}/version.json',
      );
      final container = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(updater),
          currentAppBuildProvider.overrideWith((ref) async => 8),
        ],
      );
      addTearDown(container.dispose);

      final decision = await container.read(updateDecisionProvider.future);
      // Allow the non-blocking cleanup microtask to complete.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(decision?.hasUpdate, isFalse);
      expect(staleApk.existsSync(), isFalse);
      expect(stalePart.existsSync(), isFalse);
      expect(nonApk.existsSync(), isTrue);
    });

    test('installDownloadedUpdate deletes signature-rejected cached APK so retry fetches fresh copy', () async {
      var downloadRequests = 0;
      testServer.listen((HttpRequest request) {
        downloadRequests++;
        request.response
          ..statusCode = HttpStatus.ok
          ..add(samplePayload)
          ..close();
      });

      const channel = MethodChannel('church_portal/installer_sig_delete_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'verifyApkSignature') return false;
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final updater = AppUpdater(channel: channel, cacheDirectory: tempDir);
      final asset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      final firstEvents = await updater.downloadUpdate(asset, build: 201).toList();
      final cachedPath = firstEvents.last.filePath!;
      expect(downloadRequests, 1);
      expect(File(cachedPath).existsSync(), isTrue);

      await expectLater(
        updater.installDownloadedUpdate(cachedPath),
        throwsA(isA<UpdateSignatureException>()),
      );
      expect(File(cachedPath).existsSync(), isFalse);

      // Retrying download must hit the server again instead of returning the rejected cached file.
      final retryEvents = await updater.downloadUpdate(asset, build: 201).toList();
      expect(retryEvents.last.isDone, isTrue);
      expect(downloadRequests, 2);

      // Files outside cacheDir/updates/ must NOT be deleted on signature failure.
      final outsideFile = File('${tempDir.path}/outside.apk')..writeAsStringSync('keep');
      await expectLater(
        updater.installDownloadedUpdate(outsideFile.path),
        throwsA(isA<UpdateSignatureException>()),
      );
      expect(outsideFile.existsSync(), isTrue);
    });

    test('checkForUpdate reports non-200 status, parse error, and fetch error while suppressing offline errors',
        () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));

      var mode = 'status503';
      testServer.listen((HttpRequest request) {
        if (mode == 'status503') {
          request.response
            ..statusCode = HttpStatus.serviceUnavailable
            ..write('Service Unavailable')
            ..close();
        } else if (mode == 'invalidJson') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('{not valid json')
            ..close();
        } else {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'schema': 99, 'version': '', 'build': 0, 'apks': 'bad'}))
            ..close();
        }
      });

      final manifestUrl = 'http://${testServer.address.host}:${testServer.port}/version.json?token=secret123';
      final updater = AppUpdater(cacheDirectory: tempDir, defaultManifestUrl: manifestUrl);

      // 1. Non-200 manifest status
      expect(await updater.checkForUpdate(currentBuild: 1), same(UpdateDecision.none));
      expect(captured.length, 1);
      expect(captured.last.$2['section'], 'app_update');
      expect(captured.last.$2['source'], 'manifest_http_status');
      expect(captured.last.$1.toString(), isNot(contains('secret123')));

      // 2. Invalid JSON body
      captured.clear();
      mode = 'invalidJson';
      expect(await updater.checkForUpdate(currentBuild: 1), same(UpdateDecision.none));
      expect(captured.length, 1);
      expect(captured.last.$2['section'], 'app_update');
      expect(captured.last.$2['source'], 'manifest_parse');

      // 3. Schema parse error
      captured.clear();
      mode = 'badSchema';
      expect(await updater.checkForUpdate(currentBuild: 1), same(UpdateDecision.none));
      expect(captured.length, 1);
      expect(captured.last.$2['section'], 'app_update');
      expect(captured.last.$2['source'], 'manifest_parse');

      // 4. Non-connectivity fetch error
      captured.clear();
      final brokenClientUpdater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'https://example.com/version.json',
        clientFactory: () => throw StateError('TLS store unavailable'),
      );
      expect(await brokenClientUpdater.checkForUpdate(currentBuild: 1), same(UpdateDecision.none));
      expect(captured.length, 1);
      expect(captured.last.$2['section'], 'app_update');
      expect(captured.last.$2['source'], 'manifest_fetch');

      // 5. Expected offline SocketException stays quiet (0 events)
      captured.clear();
      final offlineUpdater = AppUpdater(
        cacheDirectory: tempDir,
        defaultManifestUrl: 'https://example.com/version.json',
        clientFactory: () => throw const SocketException('Failed host lookup'),
      );
      expect(await offlineUpdater.checkForUpdate(currentBuild: 1), same(UpdateDecision.none));
      expect(captured, isEmpty);
    });

    test('downloadUpdate reports integrity and HTTP status once while suppressing timeout and socket errors', () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));

      var return500 = false;
      testServer.listen((HttpRequest request) {
        if (return500) {
          request.response
            ..statusCode = HttpStatus.internalServerError
            ..close();
          return;
        }
        request.response
          ..statusCode = HttpStatus.ok
          ..add(samplePayload)
          ..close();
      });

      final updater = AppUpdater(cacheDirectory: tempDir);

      // 1. Integrity mismatch -> source: download_integrity
      final badHashAsset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
        size: samplePayload.length,
      );
      await expectLater(
        updater.downloadUpdate(badHashAsset, build: 301).drain(),
        throwsA(isA<UpdateIntegrityException>()),
      );
      expect(captured.length, 1);
      expect(captured.single.$1, isA<UpdateIntegrityException>());
      expect(captured.single.$2['section'], 'app_update');
      expect(captured.single.$2['source'], 'download_integrity');

      // 2. HTTP 500 -> source: download
      captured.clear();
      return500 = true;
      final validAsset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk?token=secret999',
        sha256: sampleSha256,
        size: samplePayload.length,
      );
      await expectLater(
        updater.downloadUpdate(validAsset, build: 302).drain(),
        throwsA(isA<HttpException>()),
      );
      expect(captured.length, 1);
      expect(captured.single.$1, isA<HttpException>());
      expect(captured.single.$2['section'], 'app_update');
      expect(captured.single.$2['source'], 'download');
      expect(captured.single.$1.toString(), isNot(contains('secret999')));

      // 3. Download timeout -> rethrown to caller, suppressed from Sentry (0 events)
      captured.clear();
      final stalledSockets = <Socket>[];
      final stalledServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      stalledServer.listen((socket) {
        stalledSockets.add(socket);
        socket.write(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: application/octet-stream\r\n'
          'Content-Length: ${samplePayload.length}\r\n'
          '\r\n',
        );
        socket.add(samplePayload.sublist(0, 4));
      });
      addTearDown(() async {
        for (final s in stalledSockets) {
          s.destroy();
        }
        await stalledServer.close();
      });

      final timeoutUpdater = AppUpdater(
        cacheDirectory: tempDir,
        downloadTimeout: const Duration(milliseconds: 100),
      );
      final stalledAsset = ApkAsset(
        url: 'http://${stalledServer.address.host}:${stalledServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );
      await expectLater(
        timeoutUpdater.downloadUpdate(stalledAsset, build: 303).drain(),
        throwsA(isA<TimeoutException>()),
      );
      expect(captured, isEmpty);

      // 4. Download SocketException -> rethrown to caller, suppressed from Sentry (0 events)
      captured.clear();
      final offlineDownloadUpdater = AppUpdater(
        cacheDirectory: tempDir,
        clientFactory: () => throw const SocketException('Network is unreachable'),
      );
      await expectLater(
        offlineDownloadUpdater.downloadUpdate(stalledAsset, build: 304).drain(),
        throwsA(isA<SocketException>()),
      );
      expect(captured, isEmpty);
    });

    test('downloadUpdate closes sink and preserves primary download error when flush throws', () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));

      final stalledSockets = <Socket>[];
      final stalledServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      stalledServer.listen((socket) {
        stalledSockets.add(socket);
        socket.write(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: application/octet-stream\r\n'
          'Content-Length: ${samplePayload.length}\r\n'
          '\r\n',
        );
        socket.add(samplePayload.sublist(0, 4));
      });
      addTearDown(() async {
        for (final s in stalledSockets) {
          s.destroy();
        }
        await stalledServer.close();
      });

      _FlushFailingIOSink? failingSink;
      final updater = PlatformAppUpdater(
        cacheDirectory: tempDir,
        downloadTimeout: const Duration(milliseconds: 100),
      )..openFileSink = (file, mode) => failingSink = _FlushFailingIOSink(
          file.openWrite(mode: mode),
          const FileSystemException('No space left on device'),
        );
      final asset = ApkAsset(
        url: 'http://${stalledServer.address.host}:${stalledServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      await expectLater(
        updater.downloadUpdate(asset, build: 305).drain(),
        throwsA(isA<TimeoutException>()),
      );
      expect(failingSink?.flushCalls, 1);
      expect(failingSink?.closeCalls, 1);
      expect(captured, isEmpty);
    });

    test('downloadUpdate closes sink and surfaces flush error after completed stream', () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));

      testServer.listen((HttpRequest request) {
        request.response
          ..statusCode = HttpStatus.ok
          ..add(samplePayload)
          ..close();
      });

      _FlushFailingIOSink? failingSink;
      final updater = PlatformAppUpdater(cacheDirectory: tempDir)
        ..openFileSink = (file, mode) => failingSink = _FlushFailingIOSink(
              file.openWrite(mode: mode),
              const FileSystemException('No space left on device'),
            );
      final asset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      await expectLater(
        updater.downloadUpdate(asset, build: 306).drain(),
        throwsA(isA<FileSystemException>()),
      );
      expect(failingSink?.flushCalls, 1);
      expect(failingSink?.closeCalls, 1);
      expect(captured.length, 1);
      expect(captured.single.$1, isA<FileSystemException>());
      expect(captured.single.$2['source'], 'download');
    });

    test('downloadUpdate reports HTTP 500 even when asset URL contains connectivity marker', () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));
      testServer.listen((HttpRequest request) {
        request.response
          ..statusCode = HttpStatus.internalServerError
          ..close();
      });

      final updater = AppUpdater(cacheDirectory: tempDir);
      final asset = ApkAsset(
        url: 'http://${testServer.address.host}:${testServer.port}/offline/church-portal.apk',
        sha256: sampleSha256,
        size: samplePayload.length,
      );

      await expectLater(
        updater.downloadUpdate(asset, build: 307).drain(),
        throwsA(isA<HttpException>()),
      );
      expect(captured, hasLength(1));
      expect(captured.single.$1, isA<HttpException>());
      expect(captured.single.$2, containsPair('source', 'download'));
    });

    test('installApk, signature mismatch, and verifyApkSignature each emit one scrubbed event without duplicates',
        () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));

      const channel = MethodChannel('church_portal/installer_telemetry_test');
      var verifyMode = 'ok';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'verifyApkSignature') {
          if (verifyMode == 'throw') {
            throw PlatformException(
              code: 'VERIFY_ERR',
              message: 'Failed on ${call.arguments['filePath']} for user@example.com',
            );
          }
          return verifyMode == 'ok';
        }
        if (call.method == 'canRequestPackageInstalls') return true;
        if (call.method == 'installApk') {
          throw PlatformException(
            code: 'INSTALL_ERR',
            message: 'Cannot open ${call.arguments['filePath']} for user@example.com',
          );
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final updater = AppUpdater(channel: channel, cacheDirectory: tempDir);
      final apkPath = '${tempDir.path}/updates/church-portal-401.apk';

      // 1. installApk PlatformException via installDownloadedUpdate -> 1 event, source: install_apk, path & email scrubbed
      await expectLater(
        updater.installDownloadedUpdate(apkPath),
        throwsA(isA<PlatformException>()),
      );
      expect(captured.length, 1);
      expect(captured.single.$1, isA<PlatformException>());
      expect(captured.single.$2['section'], 'app_update');
      expect(captured.single.$2['source'], 'install_apk');
      expect(captured.single.$1.toString(), isNot(contains(apkPath)));
      expect(captured.single.$1.toString(), isNot(contains('user@example.com')));

      // 2. Signature mismatch -> 1 event, source: signature_verification (no duplicate)
      captured.clear();
      verifyMode = 'mismatch';
      await expectLater(
        updater.installDownloadedUpdate(apkPath),
        throwsA(isA<UpdateSignatureException>()),
      );
      expect(captured.length, 1);
      expect(captured.single.$1, isA<UpdateSignatureException>());
      expect(captured.single.$2['section'], 'app_update');
      expect(captured.single.$2['source'], 'signature_verification');

      // 3. verifyApkSignature channel failure -> 1 event, source: verify_apk_signature, path & email scrubbed
      captured.clear();
      verifyMode = 'throw';
      expect(await updater.verifyApkSignature(apkPath), isFalse);
      expect(captured.length, 1);
      expect(captured.single.$1, isA<PlatformException>());
      expect(captured.single.$2['section'], 'app_update');
      expect(captured.single.$2['source'], 'verify_apk_signature');
      expect(captured.single.$1.toString(), isNot(contains(apkPath)));
      expect(captured.single.$1.toString(), isNot(contains('user@example.com')));

      // 4. installDownloadedUpdate on verifyApkSignature exception -> preserves cached APK and emits 1 event (#35)
      captured.clear();
      final cachedFile = File(apkPath)..createSync(recursive: true)..writeAsBytesSync([1, 2, 3]);
      await expectLater(
        updater.installDownloadedUpdate(apkPath),
        throwsA(isA<PlatformException>()),
      );
      expect(cachedFile.existsSync(), isTrue);
      expect(captured.length, 1);
      expect(captured.single.$2['source'], 'verify_apk_signature');
    });
  });
}

class _RealHttpOverrides extends HttpOverrides {}

class _FlushFailingIOSink implements IOSink {
  final IOSink _inner;
  final Object _flushError;
  int flushCalls = 0;
  int closeCalls = 0;

  _FlushFailingIOSink(this._inner, this._flushError);

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  Future<dynamic> flush() async {
    flushCalls++;
    throw _flushError;
  }

  @override
  Future<dynamic> close() {
    closeCalls++;
    return _inner.close();
  }

  @override
  Future<dynamic> get done => _inner.done;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SupportedAppUpdater extends AppUpdater {
  _SupportedAppUpdater({
    super.cacheDirectory,
    super.defaultManifestUrl,
    super.clientFactory,
  });

  @override
  bool get isSupported => true;
}

class _LifecycleCheckUpdater extends AppUpdater {
  final UpdateDecision Function(int currentBuild) onCheck;
  _LifecycleCheckUpdater({required this.onCheck});

  @override
  bool get isSupported => true;

  @override
  Future<UpdateDecision?> checkForUpdate({
    required int currentBuild,
    int? installApkBuild,
    String? manifestUrl,
  }) async =>
      onCheck(currentBuild);
}

class _FakeResumeAppUpdater extends AppUpdater {
  bool canInstall = false;
  int installCalls = 0;

  _FakeResumeAppUpdater({super.cacheDirectory});

  @override
  Stream<UpdateDownloadProgress> downloadUpdate(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) =>
      Stream.value(
        const UpdateDownloadProgress(
          downloadedBytes: 1000,
          totalBytes: 1000,
          percent: 1.0,
          isDone: true,
          filePath: '/tmp/church-portal-210.apk',
        ),
      );

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<void> installDownloadedUpdate(String filePath, {String? expectedCertSha256}) async {
    installCalls++;
  }
}

class _CleanupTrackingUpdater extends AppUpdater {
  final Future<UpdateDecision?> Function(int currentBuild) onCheck;
  final int? Function()? getActiveDownloadBuild;
  final Future<void> Function({int? keepBuild, int? maxBuild}) onCleanup;

  _CleanupTrackingUpdater({
    required this.onCheck,
    required this.onCleanup,
    this.getActiveDownloadBuild,
  });

  @override
  bool get isSupported => true;

  @override
  int? get activeDownloadBuild => getActiveDownloadBuild?.call();

  @override
  Future<UpdateDecision?> checkForUpdate({
    required int currentBuild,
    int? installApkBuild,
    String? manifestUrl,
  }) =>
      onCheck(currentBuild);

  @override
  Future<void> cleanupStaleUpdates({int? keepBuild, int? maxBuild}) =>
      onCleanup(keepBuild: keepBuild, maxBuild: maxBuild);
}
