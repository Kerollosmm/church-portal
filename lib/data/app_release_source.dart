// Single-source read-only client for the live `/app/android/version.json`
// release manifest (deferred-loaded on web so `package:http` stays out of
// `main.dart.js`).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../domain/app_update.dart';

/// Raised when `/app/android/version.json` cannot be fetched or validated.
class AppReleaseLoadException implements Exception {
  final String message;
  const AppReleaseLoadException(this.message);

  @override
  String toString() => 'AppReleaseLoadException: $message';
}

/// Fetches the live Android release manifest strictly from `/app/android/version.json`.
class AppReleaseSource {
  static const Duration defaultTimeout = Duration(seconds: 8);

  final http.Client? _client;
  final Uri manifestUri;
  final Duration timeout;

  AppReleaseSource({
    http.Client? client,
    Uri? manifestUri,
    this.timeout = defaultTimeout,
  })  : _client = client, // ignore: prefer_initializing_formals
        manifestUri = manifestUri ?? defaultManifestUri();

  /// Resolves `/app/android/version.json` against the current web origin or
  /// [AppConfig.siteOrigin] on non-web platforms.
  static Uri defaultManifestUri({
    bool? isWeb,
    Uri? baseUri,
    String? siteOrigin,
  }) {
    final web = isWeb ?? kIsWeb;
    if (web) {
      return (baseUri ?? Uri.base).resolve(kAppReleaseManifestPath);
    }
    return Uri.parse(resolveReleaseManifestUrl(siteOrigin ?? AppConfig.siteOrigin));
  }

  /// Reads and validates `/app/android/version.json`.
  ///
  /// Throws [AppReleaseLoadException] or [FormatException] / [TimeoutException]
  /// on HTTP errors, HTML SPA fallbacks, malformed payloads, or timeouts —
  /// callers display a calm fallback state without fabricating version data.
  Future<UpdateManifest> fetchLatest() async {
    final client = _client ?? http.Client();
    try {
      final res = await client
          .get(manifestUri, headers: const {'Accept': 'application/json'})
          .timeout(timeout);
      if (res.statusCode != 200) {
        throw AppReleaseLoadException('HTTP ${res.statusCode}');
      }
      final body = utf8.decode(res.bodyBytes);
      final decoded = jsonDecode(body);
      return parseAppReleaseManifestJson(decoded);
    } finally {
      if (_client == null) client.close();
    }
  }
}
