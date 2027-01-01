// Android/IO implementation of PlatformAppUpdater (ADR-058 / PR B §3.3).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../domain/app_update.dart';
import '../domain/error_privacy.dart';
import 'error_reporting.dart';

export '../domain/app_update.dart'
    show UpdateDownloadProgress, UpdateIntegrityException, UpdateSignatureException;

String _manifestUrlForOrigin(String origin) {
  final trimmed = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
  return '$trimmed/app/android/version.json';
}

PlatformAppUpdater createPlatformAppUpdater({
  MethodChannel? channel,
  dynamic clientFactory,
  dynamic cacheDirectory,
  String? defaultManifestUrl,
  Duration? timeout,
  Duration? downloadTimeout,
}) =>
    PlatformAppUpdater(
      channel: channel,
      clientFactory: clientFactory as HttpClient Function()?,
      cacheDirectory: cacheDirectory as Directory?,
      defaultManifestUrl: defaultManifestUrl,
      timeout: timeout ?? PlatformAppUpdater.manifestTimeout,
      downloadTimeout: downloadTimeout ?? PlatformAppUpdater.downloadIdleTimeout,
    );

/// Service managing in-app APK updates on Android.
class PlatformAppUpdater {
  static const MethodChannel _defaultChannel = MethodChannel('church_portal/installer');
  static const String dismissedKey = 'church_portal_update_dismissed';
  static const Duration manifestTimeout = Duration(seconds: 8);
  static const Duration downloadIdleTimeout = Duration(seconds: 30);

  /// Primary manifest URL derived from the unified `SITE_ORIGIN` default.
  static String get defaultPrimaryManifestUrl => _manifestUrlForOrigin(AppConfig.siteOrigin);

  /// Bounded fallback manifest host chain mirroring `.github/workflows/deploy.yml`.
  static const List<String> fallbackManifestUrls = <String>[
    'https://maximos-domadios-church.pages.dev/app/android/version.json',
    'https://maximos-domadios-church.web.app/app/android/version.json',
    'https://github.com/Kerollosmm/church-portal/releases/latest/download/version.json',
  ];

  final MethodChannel channel;
  final HttpClient Function()? clientFactory;
  final Directory? cacheDirectory;
  final String defaultManifestUrl;
  final bool _usesDefaultManifestUrl;
  final Duration timeout;
  final Duration downloadTimeout;

  /// Test hook to override how `.part` file sinks are opened during download.
  @visibleForTesting
  IOSink Function(File file, FileMode mode)? openFileSink;

  /// Test hook to override `SharedPreferences.getInstance()` in tests.
  @visibleForTesting
  Future<SharedPreferences> Function()? sharedPreferencesProvider;

  PlatformAppUpdater({
    MethodChannel? channel,
    this.clientFactory,
    this.cacheDirectory,
    String? defaultManifestUrl,
    this.timeout = manifestTimeout,
    this.downloadTimeout = downloadIdleTimeout,
  })  : channel = channel ?? _defaultChannel,
        defaultManifestUrl = defaultManifestUrl ?? defaultPrimaryManifestUrl,
        _usesDefaultManifestUrl = defaultManifestUrl == null;

  /// True when running on native Android.
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Queries the primary supported ABI (arm64-v8a or armeabi-v7a).
  Future<String> getSupportedAbi() async {
    try {
      final abi = await channel.invokeMethod<String>('supportedAbi');
      if (abi != null && abi.isNotEmpty) return shippedApkAbi(abi);
    } catch (_) {}
    return 'arm64-v8a';
  }

  /// True if unknown apps installation permission has been granted for this app.
  Future<bool> canRequestPackageInstalls() async {
    try {
      final canInstall = await channel.invokeMethod<bool>('canRequestPackageInstalls');
      if (canInstall != null) return canInstall;
    } catch (_) {}
    return true;
  }

  /// Launches the system unknown apps permission settings screen for this app.
  Future<void> openManageUnknownApps() async {
    try {
      await channel.invokeMethod<void>('openManageUnknownApps');
    } catch (_) {}
  }

  /// Verifies that the downloaded APK's signing certificate matches the installed application.
  Future<bool> verifyApkSignature(String filePath, {String? expectedCertSha256}) async =>
      (await _verifyApkSignatureOutcome(filePath, expectedCertSha256: expectedCertSha256)).valid;

  Future<({bool valid, Object? error, StackTrace? stackTrace})> _verifyApkSignatureOutcome(
    String filePath, {
    String? expectedCertSha256,
  }) async {
    try {
      final match = await channel.invokeMethod<bool>('verifyApkSignature', {
        'filePath': filePath,
        'expectedCertSha256': ?expectedCertSha256,
      });
      return (valid: match ?? false, error: null, stackTrace: null);
    } catch (e, st) {
      // Fail closed (PR B §3.3): no proven certificate match → never launch the installer.
      _reportUpdateError(e, st, source: 'verify_apk_signature', localFilePath: filePath);
      return (valid: false, error: e, stackTrace: st);
    }
  }

  /// Launches the native package installer intent for the given APK file path.
  Future<void> installApk(String filePath) async {
    try {
      await channel.invokeMethod<void>('installApk', {'filePath': filePath});
    } catch (e, st) {
      _reportUpdateError(e, st, source: 'install_apk', localFilePath: filePath);
      rethrow;
    }
  }

  /// Resolves the local cache directory used for update files.
  Future<Directory> getUpdatesDirectory() async {
    if (cacheDirectory != null) {
      final dir = Directory('${cacheDirectory!.path}/updates');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return dir;
    }
    try {
      final cachePath = await channel.invokeMethod<String>('getCacheDir');
      if (cachePath != null && cachePath.isNotEmpty) {
        final dir = Directory('$cachePath/updates');
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        return dir;
      }
    } catch (_) {}
    final dir = Directory('${Directory.systemTemp.path}/updates');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  /// Ordered manifest URLs tried by [checkForUpdate].
  ///
  /// When an explicit [manifestUrl] or custom constructor [defaultManifestUrl]
  /// is supplied, only that URL is queried. Otherwise the unified primary
  /// `SITE_ORIGIN` URL is tried first, followed by [fallbackManifestUrls].
  @visibleForTesting
  List<String> manifestCandidateUrls({String? manifestUrl}) {
    if (manifestUrl != null) return <String>[manifestUrl];
    if (!_usesDefaultManifestUrl) return <String>[defaultManifestUrl];
    final seen = <String>{defaultManifestUrl};
    return <String>[
      defaultManifestUrl,
      for (final url in fallbackManifestUrls)
        if (seen.add(url)) url,
    ];
  }

  static const List<String> _connectivityErrorMarkers = <String>[
    'socketexception',
    'failed host lookup',
    'network is unreachable',
    'connection refused',
    'connection reset',
    'connection closed before full header',
    'software caused connection abort',
    'no route to host',
    'offline',
  ];

  static bool _isConnectivityError(Object error) {
    if (error is SocketException || error is TimeoutException) return true;
    if (error is _DownloadHttpStatusException) return false;
    final raw = error is HttpException ? error.message : error.toString();
    final text = raw.toLowerCase();
    return _connectivityErrorMarkers.any(text.contains);
  }

  static String _scrubLocalPath(String message, String? localFilePath) {
    var sanitized = scrubText(message);
    if (localFilePath != null && localFilePath.isNotEmpty) {
      sanitized = sanitized.replaceAll(localFilePath, '[path]');
    }
    return sanitized;
  }

  static Object _sanitizeErrorForReporting(Object error, {String? localFilePath}) {
    if (error is PlatformException) {
      return PlatformException(
        code: error.code,
        message: error.message == null ? null : _scrubLocalPath(error.message!, localFilePath),
      );
    }
    if (error is HttpException) {
      return HttpException(_scrubLocalPath(error.message, localFilePath));
    }
    if (error is FileSystemException) {
      return FileSystemException(_scrubLocalPath(error.message, localFilePath));
    }
    if (error is UpdateIntegrityException) {
      return UpdateIntegrityException(_scrubLocalPath(error.message, localFilePath));
    }
    return error;
  }

  static void _reportUpdateError(
    Object error,
    StackTrace stack, {
    required String source,
    String? localFilePath,
  }) {
    ErrorReporting.capture(
      _sanitizeErrorForReporting(error, localFilePath: localFilePath),
      stack,
      section: 'app_update',
      source: source,
    );
  }

  Future<(UpdateManifest, Uri)> _parseManifestResponse(
    HttpClientResponse response,
    Uri uri,
  ) async {
    final body = await response.transform(utf8.decoder).join();
    final decoded = jsonDecode(body);
    return (parseAppReleaseManifestJson(decoded), uri);
  }

  Future<(UpdateManifest, Uri)?> _fetchSingleManifest(
    HttpClient client,
    String targetUrl,
    Duration attemptTimeout,
  ) async {
    try {
      return await () async {
        final uri = Uri.parse(targetUrl);
        final request = await client.getUrl(uri);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          _reportUpdateError(
            HttpException('Manifest request failed with status ${response.statusCode}'),
            StackTrace.current,
            source: 'manifest_http_status',
          );
          return null;
        }
        try {
          return await _parseManifestResponse(response, uri);
        } on FormatException catch (e, st) {
          _reportUpdateError(e, st, source: 'manifest_parse');
          return null;
        }
      }().timeout(attemptTimeout);
    } catch (e, st) {
      if (!_isConnectivityError(e)) {
        _reportUpdateError(e, st, source: 'manifest_fetch');
      }
      return null;
    }
  }

  Future<(UpdateManifest, Uri)?> _fetchManifestWithFallback(List<String> urls) async {
    final stopwatch = Stopwatch()..start();
    final HttpClient client;
    try {
      client = clientFactory != null ? clientFactory!() : HttpClient();
      client.connectionTimeout = timeout;
    } catch (e, st) {
      if (!_isConnectivityError(e)) {
        _reportUpdateError(e, st, source: 'manifest_fetch');
      }
      return null;
    }
    try {
      for (var i = 0; i < urls.length; i++) {
        final remaining = timeout - stopwatch.elapsed;
        if (remaining <= Duration.zero) return null;
        final remainingAttempts = urls.length - i;
        final attemptTimeout =
            remainingAttempts > 1 ? Duration(milliseconds: (remaining.inMilliseconds / remainingAttempts).ceil()) : remaining;
        final result = await _fetchSingleManifest(client, urls[i], attemptTimeout);
        if (result != null) return result;
      }
      return null;
    } finally {
      if (clientFactory == null) {
        client.close(force: true);
      }
    }
  }

  /// Checks whether an in-app update should be offered.
  Future<UpdateDecision?> checkForUpdate({
    required int currentBuild,
    int? installApkBuild,
    String? manifestUrl,
  }) async {
    final urls = manifestCandidateUrls(manifestUrl: manifestUrl);
    final fetched = await _fetchManifestWithFallback(urls);
    if (fetched == null) {
      return UpdateDecision.none;
    }
    final (manifest, manifestUri) = fetched;

    int? dismissedBuild;
    try {
      final prefs = await SharedPreferences.getInstance();
      dismissedBuild = prefs.getInt(dismissedKey);
    } catch (_) {}

    final abi = await getSupportedAbi();

    final decision = decideUpdate(
      currentBuild: currentBuild,
      installApkBuild: installApkBuild,
      manifest: manifest,
      dismissedBuild: dismissedBuild,
      abi: abi,
    );
    return _bindDecisionAssetOrigin(decision, manifestUri);
  }

  UpdateDecision _bindDecisionAssetOrigin(UpdateDecision decision, Uri manifestUri) {
    final asset = decision.asset;
    if (!decision.hasUpdate || asset == null) return decision;
    final resolved = resolveReleaseDownloadUri(asset.url, manifestUri: manifestUri);
    if (resolved == null) return UpdateDecision.none;
    final resolvedUrl = resolved.toString();
    if (resolvedUrl == asset.url) return decision;
    return UpdateDecision(
      hasUpdate: decision.hasUpdate,
      forced: decision.forced,
      asset: ApkAsset(url: resolvedUrl, sha256: asset.sha256, size: asset.size),
      targetBuild: decision.targetBuild,
      targetVersion: decision.targetVersion,
      notesAr: decision.notesAr,
      notesEn: decision.notesEn,
      certSha256: decision.certSha256,
    );
  }

  final Map<int, int> _activeDownloadCounts = <int, int>{};

  static final RegExp _updateFileBuildPattern = RegExp(r'^church-portal-(\d+)\.apk(?:\.part)?$');

  /// The build number of an active [downloadUpdate] stream, if any.
  int? get activeDownloadBuild =>
      _activeDownloadCounts.isEmpty ? null : _activeDownloadCounts.keys.last;

  void _beginActiveDownload(int build) {
    _activeDownloadCounts[build] = (_activeDownloadCounts[build] ?? 0) + 1;
  }

  void _endActiveDownload(int build) {
    final remaining = (_activeDownloadCounts[build] ?? 0) - 1;
    if (remaining <= 0) {
      _activeDownloadCounts.remove(build);
    } else {
      _activeDownloadCounts[build] = remaining;
    }
  }

  static int? _parseBuildFromFilename(String name) {
    final match = _updateFileBuildPattern.firstMatch(name);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  /// Removes stale `.apk` and `.apk.part` files from the updates cache directory,
  /// preserving files for [keepBuild] and any active downloads (ADR-204).
  ///
  /// When [maxBuild] is provided, only files whose build number is `<= maxBuild`
  /// are deleted so pending newer downloads are preserved across offline checks.
  Future<void> cleanupStaleUpdates({int? keepBuild, int? maxBuild}) async {
    final updatesDir = await getUpdatesDirectory();
    _cleanupStaleFiles(
      updatesDir,
      keepBuild: keepBuild,
      maxBuild: maxBuild,
      protectedBuilds: _activeDownloadCounts.keys,
    );
  }

  static void _cleanupStaleFiles(
    Directory updatesDir, {
    int? keepBuild,
    int? maxBuild,
    Iterable<int> protectedBuilds = const <int>[],
  }) {
    if (!updatesDir.existsSync()) return;
    final protected = <int>{
      ?keepBuild,
      ...protectedBuilds,
    };
    final List<FileSystemEntity> entries;
    try {
      entries = updatesDir.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final entity in entries) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
      if (!name.endsWith('.apk') && !name.endsWith('.apk.part')) continue;
      final fileBuild = _parseBuildFromFilename(name);
      if (fileBuild != null && protected.contains(fileBuild)) continue;
      if (maxBuild != null && (fileBuild == null || fileBuild > maxBuild)) continue;
      try {
        entity.deleteSync();
      } catch (_) {}
    }
  }

  /// Streams progress while downloading an APK update with HTTP Range resumption.
  Stream<UpdateDownloadProgress> downloadUpdate(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) async* {
    _beginActiveDownload(build);
    try {
      await for (final progress in _downloadUpdateInternal(asset, build: build, onCancel: onCancel)) {
        yield progress;
      }
    } on UpdateIntegrityException catch (e, st) {
      _reportUpdateError(e, st, source: 'download_integrity');
      rethrow;
    } catch (e, st) {
      if (!_isConnectivityError(e)) {
        _reportUpdateError(e, st, source: 'download');
      }
      rethrow;
    } finally {
      _endActiveDownload(build);
    }
  }

  Stream<UpdateDownloadProgress> _downloadUpdateInternal(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) async* {
    final expectedHash = asset.sha256.trim().toLowerCase();
    if (asset.size <= 0) {
      throw UpdateIntegrityException('Invalid APK size: ${asset.size}');
    }
    if (expectedHash.isEmpty) {
      throw const UpdateIntegrityException('Missing APK SHA-256 checksum');
    }
    final uri = resolveReleaseDownloadUri(
      asset.url,
      manifestUri: Uri.tryParse(defaultManifestUrl),
    );
    if (uri == null) {
      throw UpdateIntegrityException('Invalid APK download URL: ${asset.url}');
    }

    final updatesDir = await getUpdatesDirectory();
    _cleanupStaleFiles(
      updatesDir,
      keepBuild: build,
      protectedBuilds: _activeDownloadCounts.keys,
    );
    final partFile = File('${updatesDir.path}/church-portal-$build.apk.part');
    final finalFile = File('${updatesDir.path}/church-portal-$build.apk');

    // If final verified file is already cached, return immediately
    if (finalFile.existsSync() && finalFile.lengthSync() == asset.size) {
      final calculatedHash = await _calculateFileSha256(finalFile);
      if (calculatedHash.toLowerCase() == expectedHash) {
        yield UpdateDownloadProgress(
          downloadedBytes: asset.size,
          totalBytes: asset.size,
          percent: 1.0,
          isDone: true,
          filePath: finalFile.path,
        );
        return;
      } else {
        try {
          finalFile.deleteSync();
        } catch (_) {}
      }
    }

    int existingBytes = 0;
    if (partFile.existsSync()) {
      existingBytes = partFile.lengthSync();
      if (existingBytes >= asset.size) {
        try {
          partFile.deleteSync();
        } catch (_) {}
        existingBytes = 0;
      }
    }

    final client = clientFactory != null ? clientFactory!() : HttpClient();
    client.connectionTimeout = timeout;
    client.autoUncompress = true;

    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = true;

      final bool isResume = existingBytes > 0;
      if (isResume) {
        request.headers.add(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }

      final response = await request.close().timeout(timeout);

      final bool serverAcceptsRange = response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok && response.statusCode != HttpStatus.partialContent) {
        throw _DownloadHttpStatusException(
          'Download failed with status ${response.statusCode}: ${response.reasonPhrase}',
          uri: uri,
        );
      }

      int downloadedBytes = 0;
      final digestAccumulator = _DigestAccumulator();
      final hashInput = sha256.startChunkedConversion(digestAccumulator);
      IOSink fileSink;

      if (serverAcceptsRange && isResume) {
        downloadedBytes = existingBytes;
        final existingStream = partFile.openRead();
        await for (final chunk in existingStream) {
          hashInput.add(chunk);
        }
        yield UpdateDownloadProgress(
          downloadedBytes: downloadedBytes,
          totalBytes: asset.size,
          percent: asset.size > 0 ? (downloadedBytes / asset.size).clamp(0.0, 1.0) : 0.0,
        );
        fileSink = _openPartFileSink(partFile, FileMode.append);
      } else {
        downloadedBytes = 0;
        fileSink = _openPartFileSink(partFile, FileMode.write);
      }

      var streamCompleted = false;
      ({Object error, StackTrace stackTrace})? cleanupFailure;
      try {
        await for (final chunk in response.timeout(downloadTimeout)) {
          hashInput.add(chunk);
          fileSink.add(chunk);
          downloadedBytes += chunk.length;
          yield UpdateDownloadProgress(
            downloadedBytes: downloadedBytes,
            totalBytes: asset.size,
            percent: asset.size > 0 ? (downloadedBytes / asset.size).clamp(0.0, 1.0) : 0.0,
          );
        }
        streamCompleted = true;
      } finally {
        cleanupFailure = await _closeDownloadSinks(
          fileSink: fileSink,
          hashInput: hashInput,
          captureFailure: streamCompleted,
        );
      }
      if (cleanupFailure != null) {
        Error.throwWithStackTrace(cleanupFailure.error, cleanupFailure.stackTrace);
      }

      final fileLength = await partFile.length();
      final actualHash = digestAccumulator.value.toString().toLowerCase();

      if (fileLength != asset.size || actualHash != expectedHash) {
        if (partFile.existsSync()) {
          try {
            await partFile.delete();
          } catch (_) {}
        }
        throw UpdateIntegrityException(
          'Integrity check failed: size=$fileLength (expected ${asset.size}), hash=$actualHash (expected $expectedHash)',
        );
      }

      if (finalFile.existsSync()) {
        try {
          await finalFile.delete();
        } catch (_) {}
      }
      await partFile.rename(finalFile.path);

      yield UpdateDownloadProgress(
        downloadedBytes: asset.size,
        totalBytes: asset.size,
        percent: 1.0,
        isDone: true,
        filePath: finalFile.path,
      );
    } finally {
      if (clientFactory == null) {
        client.close(force: true);
      }
    }
  }

  IOSink _openPartFileSink(File partFile, FileMode mode) =>
      openFileSink != null ? openFileSink!(partFile, mode) : partFile.openWrite(mode: mode);

  static Future<({Object error, StackTrace stackTrace})?> _closeDownloadSinks({
    required IOSink fileSink,
    required Sink<List<int>> hashInput,
    required bool captureFailure,
  }) async {
    Object? cleanupError;
    StackTrace? cleanupStack;
    try {
      await fileSink.flush();
    } catch (e, st) {
      if (captureFailure) {
        cleanupError = e;
        cleanupStack = st;
      }
    }
    try {
      await fileSink.close();
    } catch (e, st) {
      if (captureFailure && cleanupError == null) {
        cleanupError = e;
        cleanupStack = st;
      }
    }
    try {
      hashInput.close();
    } catch (_) {}
    if (cleanupError == null) return null;
    return (error: cleanupError, stackTrace: cleanupStack!);
  }

  static Future<String> _calculateFileSha256(File file) async {
    final digestAccumulator = _DigestAccumulator();
    final hashInput = sha256.startChunkedConversion(digestAccumulator);
    await for (final chunk in file.openRead()) {
      hashInput.add(chunk);
    }
    hashInput.close();
    return digestAccumulator.value.toString();
  }

  Future<void> _deleteRejectedCachedApk(String filePath) async {
    if (filePath.isEmpty) return;
    try {
      final file = File(filePath);
      if (!file.existsSync()) return;
      final updatesDir = await getUpdatesDirectory();
      final canonicalDir = updatesDir.resolveSymbolicLinksSync();
      final canonicalFile = file.resolveSymbolicLinksSync();
      final dirPrefix = canonicalDir.endsWith(Platform.pathSeparator)
          ? canonicalDir
          : '$canonicalDir${Platform.pathSeparator}';
      if (!canonicalFile.startsWith(dirPrefix)) return;
      await file.delete();
    } catch (_) {}
  }

  /// Verifies signature, checks install permissions, and triggers APK installation.
  Future<void> installDownloadedUpdate(String filePath, {String? expectedCertSha256}) async {
    final outcome = await _verifyApkSignatureOutcome(filePath, expectedCertSha256: expectedCertSha256);
    if (!outcome.valid) {
      if (outcome.error != null) {
        Error.throwWithStackTrace(outcome.error!, outcome.stackTrace ?? StackTrace.current);
      }
      await _deleteRejectedCachedApk(filePath);
      const error = UpdateSignatureException('APK signature does not match installed application');
      ErrorReporting.capture(
        error,
        StackTrace.current,
        section: 'app_update',
        source: 'signature_verification',
      );
      throw error;
    }

    final canInstall = await canRequestPackageInstalls();
    if (!canInstall) {
      await openManageUnknownApps();
      return;
    }

    await installApk(filePath);
  }

  /// Persists user dismissal of the given build number.
  Future<void> dismissUpdate(int build) async {
    try {
      final prefs = await (sharedPreferencesProvider ?? SharedPreferences.getInstance)();
      await prefs.setInt(dismissedKey, build);
    } catch (_) {}
  }
}

class _DownloadHttpStatusException implements HttpException {
  @override
  final String message;

  @override
  final Uri? uri;

  const _DownloadHttpStatusException(this.message, {this.uri});

  @override
  String toString() => uri == null
      ? 'HttpException: $message'
      : 'HttpException: $message, uri = $uri';
}

class _DigestAccumulator implements Sink<Digest> {
  Digest? _digest;
  Digest get value => _digest!;

  @override
  void add(Digest data) => _digest = data;

  @override
  void close() {}
}
