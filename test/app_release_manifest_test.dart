import 'dart:async';
import 'dart:convert';

import 'package:church_portal/data/app_release_source.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _sampleManifestJson({
  int schema = 1,
  String version = '1.5.2',
  int build = 19,
  int minSupportedBuild = 8,
  String publishedAt = '2026-12-23T12:33:35.090Z',
  Map<String, dynamic>? apks,
}) =>
    {
      'schema': schema,
      'version': version,
      'build': build,
      'minSupportedBuild': minSupportedBuild,
      'publishedAt': publishedAt,
      'notesAr': 'ملاحظات الاختبار',
      'notesEn': '',
      'certSha256': 'abc123',
      'apks': apks ??
          {
            'arm64-v8a': {
              'url': 'https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.5.2/church-portal-arm64.apk',
              'sha256': 'deadbeef',
              'size': 15701769,
            },
            'armeabi-v7a': {
              'url': 'https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.5.2/church-portal-arm32.apk',
              'sha256': 'cafebabe',
              'size': 15350045,
            },
          },
    };

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  group('app_update release manifest helpers', () {
    test('resolveReleaseManifestUrl normalizes trailing slashes', () {
      expect(
        resolveReleaseManifestUrl('https://maximos-domadios-church.pages.dev'),
        'https://maximos-domadios-church.pages.dev/app/android/version.json',
      );
      expect(
        resolveReleaseManifestUrl('https://maximos-domadios-church.pages.dev/'),
        'https://maximos-domadios-church.pages.dev/app/android/version.json',
      );
    });

    test('isSafeReleaseDownloadUrl accepts http(s) and root-relative paths only', () {
      expect(
        isSafeReleaseDownloadUrl('https://github.com/Kerollosmm/church-portal/releases/download/apk-v1.5.2/app.apk'),
        isTrue,
      );
      expect(isSafeReleaseDownloadUrl('http://localhost:8080/app/android/app.apk'), isTrue);
      expect(isSafeReleaseDownloadUrl('/app/android/church-portal-arm64.apk'), isTrue);

      expect(isSafeReleaseDownloadUrl(''), isFalse);
      expect(isSafeReleaseDownloadUrl('   '), isFalse);
      expect(isSafeReleaseDownloadUrl('//evil.example/app.apk'), isFalse);
      expect(isSafeReleaseDownloadUrl('javascript:alert(1)'), isFalse);
      expect(isSafeReleaseDownloadUrl('data:text/html,hi'), isFalse);
      expect(isSafeReleaseDownloadUrl('file:///etc/passwd'), isFalse);
      expect(isSafeReleaseDownloadUrl('https://example.com/my app.apk'), isFalse);
    });

    test('parseAppReleaseManifestJson validates required fields strictly', () {
      final manifest = parseAppReleaseManifestJson(_sampleManifestJson());
      expect(manifest.schema, 1);
      expect(manifest.version, '1.5.2');
      expect(manifest.build, 19);
      expect(releaseApkForAbi(manifest, kArm64Abi)?.size, 15701769);
      expect(releaseApkForAbi(manifest, kArm32Abi)?.size, 15350045);

      expect(() => parseAppReleaseManifestJson(null), throwsFormatException);
      expect(() => parseAppReleaseManifestJson(['list']), throwsFormatException);
      expect(() => parseAppReleaseManifestJson(_sampleManifestJson(schema: 2)), throwsFormatException);
      expect(() => parseAppReleaseManifestJson(_sampleManifestJson(version: '  ')), throwsFormatException);
      expect(() => parseAppReleaseManifestJson(_sampleManifestJson(build: 0)), throwsFormatException);
      final missingApks = _sampleManifestJson()..remove('apks');
      expect(() => parseAppReleaseManifestJson(missingApks), throwsFormatException);
    });

    test('releaseApkForAbi filters out unsafe URLs', () {
      final manifest = parseAppReleaseManifestJson(_sampleManifestJson(apks: {
        'arm64-v8a': {'url': 'javascript:alert(1)', 'sha256': '', 'size': 10},
        'armeabi-v7a': {'url': 'https://example.com/arm32.apk', 'sha256': '', 'size': 20},
      }));
      expect(releaseApkForAbi(manifest, kArm64Abi), isNull);
      expect(releaseApkForAbi(manifest, kArm32Abi)?.url, 'https://example.com/arm32.apk');
    });

    test('releaseApkSizeMb converts bytes to binary MiB and handles non-positive values', () {
      expect(releaseApkSizeMb(0), 0.0);
      expect(releaseApkSizeMb(-100), 0.0);
      expect(releaseApkSizeMb(15701769), closeTo(14.97, 0.01));
    });

    test('formatReleasePublishedAt converts UTC ISO timestamp to Africa/Cairo time', () {
      // 2026-12-23T12:33:35.090Z -> 14:33 in Cairo (UTC+2 in winter)
      final ar = formatReleasePublishedAt('2026-12-23T12:33:35.090Z', arabic: true);
      final en = formatReleasePublishedAt('2026-12-23T12:33:35.090Z', arabic: false);
      expect(ar, contains('٢٣ ديسمبر ٢٠٢٦'));
      expect(ar, contains('02:33 م'));
      expect(en, contains('23 Dec 2026'));
      expect(en, contains('02:33 PM'));
      expect(formatReleasePublishedAt('', arabic: true), isEmpty);
      expect(formatReleasePublishedAt('not-a-date', arabic: false), isEmpty);
    });
  });

  group('AppReleaseSource', () {
    test('defaultManifestUri resolves /app/android/version.json on web and non-web', () {
      expect(
        AppReleaseSource.defaultManifestUri(
          isWeb: true,
          baseUri: Uri.parse('https://preview.example.com/admin?section=advanced'),
        ).toString(),
        'https://preview.example.com/app/android/version.json',
      );
      expect(
        AppReleaseSource.defaultManifestUri(
          isWeb: false,
          siteOrigin: 'https://maximos-domadios-church.pages.dev/',
        ).toString(),
        'https://maximos-domadios-church.pages.dev/app/android/version.json',
      );
    });

    test('fetchLatest sends Accept header and parses valid JSON manifest', () async {
      Uri? requestedUri;
      String? acceptHeader;
      final client = MockClient((req) async {
        requestedUri = req.url;
        acceptHeader = req.headers['accept'];
        return http.Response(
          jsonEncode(_sampleManifestJson()),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final src = AppReleaseSource(
        client: client,
        manifestUri: Uri.parse('https://example.com/app/android/version.json'),
      );
      final manifest = await src.fetchLatest();
      expect(requestedUri.toString(), 'https://example.com/app/android/version.json');
      expect(acceptHeader, 'application/json');
      expect(manifest.version, '1.5.2');
      expect(manifest.build, 19);
    });

    test('fetchLatest throws AppReleaseLoadException on 404, 500, and 509', () async {
      for (final status in [404, 500, 509]) {
        final client = MockClient((_) async => http.Response('err', status));
        final src = AppReleaseSource(
          client: client,
          manifestUri: Uri.parse('https://example.com/app/android/version.json'),
        );
        await expectLater(src.fetchLatest(), throwsA(isA<AppReleaseLoadException>()));
      }
    });

    test('fetchLatest rejects HTML SPA fallback returning HTTP 200', () async {
      final client = MockClient((_) async => http.Response('<!doctype html><html></html>', 200));
      final src = AppReleaseSource(
        client: client,
        manifestUri: Uri.parse('https://example.com/app/android/version.json'),
      );
      await expectLater(src.fetchLatest(), throwsFormatException);
    });

    test('fetchLatest times out cleanly', () async {
      final client = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response(jsonEncode(_sampleManifestJson()), 200);
      });
      final src = AppReleaseSource(
        client: client,
        manifestUri: Uri.parse('https://example.com/app/android/version.json'),
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(src.fetchLatest(), throwsA(isA<TimeoutException>()));
    });
  });
}
