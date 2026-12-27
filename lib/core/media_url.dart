import 'package:flutter/foundation.dart' show kIsWeb;

import '../config/app_config.dart';
import '../domain/media.dart';

export '../domain/media.dart' show downscaleYoutubeThumbnailUrl, kYoutubeThumbnailDownscaleMaxPx;

const _webSchemes = {'http', 'https'};

String? _currentWebOrigin() {
  if (!kIsWeb) return null;
  final base = Uri.base;
  return _webSchemes.contains(base.scheme) ? base.origin : null;
}

/// Resolves relative `/media/...` (or `media/...`) paths and known site-host
/// `/media/...` URLs against `Uri.base.origin` on web and
/// [AppConfig.siteOrigin] on non-web platforms. When [targetPhysicalPx] is
/// bounded (`<= 480`), downscales standard `i.ytimg.com` thumbnails to
/// `mqdefault.jpg`. Other external URLs stay untouched.
String resolveMediaUrl(String url, {int? targetPhysicalPx}) => downscaleYoutubeThumbnailUrl(
      resolveMediaUrlWithOrigin(
        url,
        isWeb: kIsWeb,
        fallbackOrigin: AppConfig.siteOrigin,
        currentOrigin: _currentWebOrigin(),
      ),
      targetPhysicalPx: targetPhysicalPx,
    );

/// Strips known site-host origins (and the current web origin) when the URL
/// path is a safe `/media/...` path so Firestore stores `/media/...` cleanly.
/// External URLs stay untouched.
String normalizeMediaUrlForStorage(String url) =>
    normalizeMediaUrlForStorageWithOrigin(url, currentOrigin: _currentWebOrigin());
