import 'package:flutter/foundation.dart' show kIsWeb;

import '../config/app_config.dart';
import '../domain/media.dart';

String? _currentWebOrigin() {
  if (!kIsWeb) return null;
  final base = Uri.base;
  if (!base.hasScheme || (base.scheme != 'http' && base.scheme != 'https')) return null;
  return base.origin;
}

/// Resolves relative `/media/...` (or `media/...`) paths and known site-host
/// `/media/...` URLs against `Uri.base.origin` on web and
/// [AppConfig.siteOrigin] on non-web platforms. External URLs stay untouched.
String resolveMediaUrl(String url) => resolveMediaUrlWithOrigin(
      url,
      isWeb: kIsWeb,
      fallbackOrigin: AppConfig.siteOrigin,
      currentOrigin: _currentWebOrigin(),
    );

/// Strips known site-host origins (and the current web origin) when the URL
/// path is a safe `/media/...` path so Firestore stores `/media/...` cleanly.
/// External URLs stay untouched.
String normalizeMediaUrlForStorage(String url) =>
    normalizeMediaUrlForStorageWithOrigin(url, currentOrigin: _currentWebOrigin());
