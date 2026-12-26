// Pure domain models and decision logic for in-app APK updates (ADR-058 / PR B §3.3).

import 'time_format.dart';

/// Canonical live release manifest path served from Hosting / Cloudflare Pages.
const String kAppReleaseManifestPath = '/app/android/version.json';

/// Primary ABI keys shipped in `/app/android/version.json`.
const String kArm64Abi = 'arm64-v8a';
const String kArm32Abi = 'armeabi-v7a';

int _readInt(Object? raw, {int fallback = 0}) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite) return raw.toInt();
  return fallback;
}

class ApkAsset {
  final String url;
  final String sha256;
  final int size;

  const ApkAsset({
    required this.url,
    required this.sha256,
    required this.size,
  });

  factory ApkAsset.fromJson(Map<String, dynamic> json) => ApkAsset(
        url: json['url'] is String ? (json['url'] as String).trim() : '',
        sha256: json['sha256'] is String ? (json['sha256'] as String).trim() : '',
        size: _readInt(json['size']),
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        'sha256': sha256,
        'size': size,
      };
}

class UpdateManifest {
  final int schema;
  final String version;
  final int build;
  final int minSupportedBuild;
  final String publishedAt;
  final String notesAr;
  final String notesEn;
  final String certSha256;
  final Map<String, ApkAsset> apks;

  const UpdateManifest({
    required this.schema,
    required this.version,
    required this.build,
    required this.minSupportedBuild,
    required this.publishedAt,
    required this.notesAr,
    required this.notesEn,
    required this.certSha256,
    required this.apks,
  });

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final rawApks = json['apks'];
    final Map<String, ApkAsset> apksMap = {};
    if (rawApks is Map) {
      for (final entry in rawApks.entries) {
        if (entry.value is Map<String, dynamic>) {
          apksMap[entry.key.toString()] = ApkAsset.fromJson(entry.value as Map<String, dynamic>);
        } else if (entry.value is Map) {
          apksMap[entry.key.toString()] =
              ApkAsset.fromJson(Map<String, dynamic>.from(entry.value as Map));
        }
      }
    }

    return UpdateManifest(
      schema: _readInt(json['schema'], fallback: 1),
      version: json['version'] is String ? (json['version'] as String).trim() : '',
      build: _readInt(json['build']),
      minSupportedBuild: _readInt(json['minSupportedBuild']),
      publishedAt: json['publishedAt'] is String ? (json['publishedAt'] as String).trim() : '',
      notesAr: json['notesAr'] is String ? json['notesAr'] as String : '',
      notesEn: json['notesEn'] is String ? json['notesEn'] as String : '',
      certSha256: json['certSha256'] is String ? (json['certSha256'] as String).trim() : '',
      apks: Map.unmodifiable(apksMap),
    );
  }

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'version': version,
        'build': build,
        'minSupportedBuild': minSupportedBuild,
        'publishedAt': publishedAt,
        'notesAr': notesAr,
        'notesEn': notesEn,
        'certSha256': certSha256,
        'apks': apks.map((k, v) => MapEntry(k, v.toJson())),
      };
}

/// Resolves [kAppReleaseManifestPath] against [origin] cleanly.
String resolveReleaseManifestUrl(String origin) {
  final trimmed = origin.trim();
  final base = trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  return '$base$kAppReleaseManifestPath';
}

bool _hasHttpOrigin(Uri? uri) {
  if (uri == null || uri.host.isEmpty) return false;
  return uri.scheme == 'https' || uri.scheme == 'http';
}

/// Validates that an APK download link from `version.json` uses `http(s)` with
/// a host or a safe root-relative path (rejects `javascript:`, `data:`, `//`).
bool isSafeReleaseDownloadUrl(String url) {
  final t = url.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return false;
  if (t.startsWith('//')) return false;
  if (t.startsWith('/')) return true;
  return _hasHttpOrigin(Uri.tryParse(t));
}

/// Resolves [url] from `version.json` to an absolute `http(s)` [Uri], or `null`
/// when it fails [isSafeReleaseDownloadUrl] or is a root-relative path without
/// a valid `http(s)` [manifestUri] origin.
Uri? resolveReleaseDownloadUri(String url, {Uri? manifestUri}) {
  final t = url.trim();
  if (!isSafeReleaseDownloadUrl(t)) return null;
  if (t.startsWith('/')) {
    return _hasHttpOrigin(manifestUri) ? manifestUri!.resolve(t) : null;
  }
  final uri = Uri.tryParse(t);
  return _hasHttpOrigin(uri) ? uri : null;
}

bool _isUsableApkAsset(ApkAsset? asset) {
  if (asset == null || asset.size <= 0) return false;
  if (asset.sha256.trim().isEmpty) return false;
  return isSafeReleaseDownloadUrl(asset.url);
}

/// Validates and parses a decoded JSON object from `/app/android/version.json`.
///
/// Rejects wrong schemas, empty versions, non-positive builds, and missing
/// `apks` maps so callers never render fabricated or HTML-fallback payloads.
UpdateManifest parseAppReleaseManifestJson(Object? decoded) {
  if (decoded is! Map) {
    throw const FormatException('Release manifest must be a JSON object');
  }
  final map = decoded is Map<String, dynamic> ? decoded : Map<String, dynamic>.from(decoded);
  if (map['schema'] is! int || map['schema'] != 1) {
    throw const FormatException('Unsupported release manifest schema');
  }
  final rawVersion = map['version'];
  if (rawVersion is! String || rawVersion.trim().isEmpty) {
    throw const FormatException('Release manifest missing version');
  }
  final rawBuild = map['build'];
  if (rawBuild is! int || rawBuild <= 0) {
    throw const FormatException('Release manifest missing valid build number');
  }
  if (map['apks'] is! Map) {
    throw const FormatException('Release manifest missing apks map');
  }
  return UpdateManifest.fromJson(map);
}

/// Returns the [ApkAsset] for [abi] only when its URL passes
/// [isSafeReleaseDownloadUrl].
ApkAsset? releaseApkForAbi(UpdateManifest manifest, String abi) {
  final asset = manifest.apks[abi];
  if (asset == null || !isSafeReleaseDownloadUrl(asset.url)) return null;
  return asset;
}

/// Converts APK byte length into binary megabytes (MiB), matching the in-app
/// updater progress dialog (`update_banner_io.dart`). Returns `0.0` for `<= 0`.
double releaseApkSizeMb(int bytes) => bytes > 0 ? bytes / (1024 * 1024) : 0.0;

/// Parses `publishedAt` ISO-8601 timestamp into UTC, or `null` when absent/bad.
DateTime? parseReleasePublishedAt(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  return DateTime.tryParse(t)?.toUtc();
}

/// Formats `publishedAt` in `Africa/Cairo` time (`formatDateTime`), or `''`
/// when absent or unparseable.
String formatReleasePublishedAt(String raw, {required bool arabic}) {
  final instant = parseReleasePublishedAt(raw);
  if (instant == null) return '';
  return formatDateTime(instant, arabic: arabic);
}

class UpdateDecision {
  final bool hasUpdate;
  final bool forced;
  final ApkAsset? asset;
  final int targetBuild;
  final String targetVersion;
  final String notesAr;
  final String notesEn;
  final String certSha256;

  const UpdateDecision({
    required this.hasUpdate,
    this.forced = false,
    this.asset,
    this.targetBuild = 0,
    this.targetVersion = '',
    this.notesAr = '',
    this.notesEn = '',
    this.certSha256 = '',
  });

  bool get isForced => forced;

  static const none = UpdateDecision(hasUpdate: false);
}

/// Download progress state for in-app APK updates.
class UpdateDownloadProgress {
  final int downloadedBytes;
  final int totalBytes;
  final double percent;
  final bool isDone;
  final String? filePath;

  const UpdateDownloadProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    required this.percent,
    this.isDone = false,
    this.filePath,
  });

  @override
  String toString() =>
      'UpdateDownloadProgress($downloadedBytes / $totalBytes, ${(percent * 100).toStringAsFixed(1)}%, done=$isDone)';
}

/// Thrown when a downloaded APK fails SHA-256 or size integrity check.
class UpdateIntegrityException implements Exception {
  final String message;
  const UpdateIntegrityException([this.message = 'Downloaded file integrity check failed']);

  @override
  String toString() => 'UpdateIntegrityException: $message';
}

/// Thrown when a downloaded APK signing certificate does not match the installed app.
class UpdateSignatureException implements Exception {
  final String message;
  const UpdateSignatureException([this.message = 'Downloaded APK signature mismatch']);

  @override
  String toString() => 'UpdateSignatureException: $message';
}

/// Normalizes an installed Android `versionCode` to the underlying
/// `pubspec.yaml` build number.
///
/// `flutter build apk --split-per-abi` sets `versionCode` to
/// `abiDigit * 1000 + pubspecBuild` (arm64 → 2xxx, arm32 → 1xxx). Values
/// `>= 1000` are reduced modulo 1000 so callers compare against the pubspec
/// build number published in `/app/android/version.json`.
int normalizeInstalledAppBuild(int buildNumber) =>
    buildNumber >= 1000 ? buildNumber % 1000 : buildNumber;

/// Manifest key for the APK this device should download.
///
/// `flutter build apk --split-per-abi` sets versionCode to
/// `abiDigit * 1000 + pubspecBuild` (arm64 → 2xxx, arm32 → 1xxx). Installing
/// the arm32 split over an arm64 install is a downgrade, and Android refuses
/// it. Prefer arm64 whenever that is the abi we were given; only the 32-bit
/// names select the arm32 file.
String shippedApkAbi(String raw) {
  final a = raw.trim().toLowerCase();
  if (a == 'arm64-v8a' || a == 'arm64') return 'arm64-v8a';
  if (a == 'armeabi-v7a' || a == 'armeabi' || a == 'arm32') return 'armeabi-v7a';
  // x86_64 emulators and an empty/unknown answer: the 64-bit split. A 32-bit
  // phone reports armeabi-v7a, so this does not hand it a 64-bit APK.
  return 'arm64-v8a';
}

/// Evaluates whether an update banner should be shown to the user.
///
/// `/app/android/version.json` ([manifest]) is the single source of truth for
/// Android updates (ADR-192); [installApkBuild] and [dismissedBuild] are
/// retained as optional parameters for call-site compatibility and do not
/// suppress an available update (ADR-200).
UpdateDecision decideUpdate({
  required int currentBuild,
  int? installApkBuild,
  UpdateManifest? manifest,
  int? dismissedBuild,
  String abi = 'arm64-v8a',
}) {
  if (manifest == null || manifest.build <= currentBuild) {
    return UpdateDecision.none;
  }

  final isForced = currentBuild < manifest.minSupportedBuild;

  // Pick the split this device can install over the one it already has.
  final key = shippedApkAbi(abi);
  final asset = manifest.apks[key] ??
      (key == 'armeabi-v7a' ? null : manifest.apks['arm64-v8a']) ??
      manifest.apks['armeabi-v7a'];

  if (!_isUsableApkAsset(asset)) {
    return UpdateDecision.none;
  }

  return UpdateDecision(
    hasUpdate: true,
    forced: isForced,
    asset: asset,
    targetBuild: manifest.build,
    targetVersion: manifest.version,
    notesAr: manifest.notesAr,
    notesEn: manifest.notesEn,
    certSha256: manifest.certSha256,
  );
}
