import 'package:flutter/foundation.dart' show visibleForTesting;

import '../domain/share.dart' show kCanonicalOrigin;
import 'document_lang_stub.dart' if (dart.library.js_interop) 'document_lang_web.dart' as impl;

export '../domain/share.dart' show kCanonicalOrigin;

/// Keeps `<html lang>` in sync with the app locale on web so screen readers
/// use the right language; no-op on other platforms.
void setDocumentLanguage(String languageCode) {
  _activeLanguageCode = languageCode;
  impl.setDocumentLanguage(languageCode);
}

String _normalizeRoutePath(String path) {
  var p = path;
  final cut = p.indexOf(RegExp('[?#]'));
  if (cut >= 0) p = p.substring(0, cut);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p.isEmpty ? '/' : (p.startsWith('/') ? p : '/$p');
}

/// Canonical URL of an app [path]: `''`/`'/'` → `'$kCanonicalOrigin/'`,
/// `/subpage` → `'$kCanonicalOrigin/subpage'` (trailing `/`, query and
/// fragment stripped).
String canonicalUrlForPath(String path) {
  final p = _normalizeRoutePath(path);
  return p == '/' ? '$kCanonicalOrigin/' : '$kCanonicalOrigin$p';
}

/// Shareable canonical URL for [path] (`?lang=en` when [english] is true).
String shareableUrlForPath(String path, {bool english = false}) =>
    '${canonicalUrlForPath(path)}${english ? '?lang=en' : ''}';

/// Formats a browser `<title>` with the page [topic] first followed by
/// [siteName] (WCAG 2.2 SC 2.4.2 / G88 / G127). Returns [siteName] alone when
/// [topic] is null, blank, or identical to [siteName].
String formatDocumentTitle({String? topic, required String siteName}) {
  final cleanSite = siteName.trim();
  final cleanTopic = topic?.trim() ?? '';
  if (cleanTopic.isEmpty || cleanTopic == cleanSite) return cleanSite;
  if (cleanSite.isEmpty) return cleanTopic;
  return '$cleanTopic - $cleanSite';
}

/// Localization key (`lib/core/l10n.dart`) for the default topic of [path],
/// or `null` when [path] is dynamic without a static section label.
String? routeTitleKeyForPath(String path) {
  final p = _normalizeRoutePath(path);
  return switch (p) {
    '/' => 'home',
    '/about' => 'about',
    '/mass-schedule' => 'massSchedule',
    '/church-education' => 'education',
    '/church-activities' => 'activities',
    '/public-services' => 'publicServices',
    '/contact' => 'contact',
    '/search' => 'search',
    '/notifications' || '/notifications/battery' => 'notifications',
    '/ask' => 'ask',
    '/admin' => 'admin',
    '/readings' => 'readings',
    _ => _dynamicRouteFallbackKey(p),
  };
}

String? _dynamicRouteFallbackKey(String normalizedPath) {
  if (normalizedPath.startsWith('/readings/')) return 'readings';
  if (normalizedPath.startsWith('/about/')) return 'about';
  if (normalizedPath.startsWith('/church-education/')) return 'education';
  if (normalizedPath.startsWith('/church-activities/')) return 'activities';
  if (normalizedPath.startsWith('/public-services/')) return 'publicServices';
  return null;
}

/// What the document `<head>` should say about the current route: a
/// `<link rel="canonical">` URL (null = no link), whether
/// `<meta name="robots" content="noindex">` is present, and an optional
/// resolved `<title>`. Never pairs `noindex` with a canonical URL: Google
/// warns against pairing `noindex` with a canonical pointing elsewhere.
class DocumentHeadSpec {
  final String? canonicalUrl;
  final bool noIndex;
  final String? title;
  const DocumentHeadSpec({required this.canonicalUrl, required this.noIndex, this.title});

  @override
  String toString() => 'DocumentHeadSpec(canonicalUrl: $canonicalUrl, noIndex: $noIndex, title: $title)';
}

/// Head spec for [path]: indexable routes get their canonical URL and no
/// `noindex`; non-indexable ones (`/admin`, 404, a switched-off section) get
/// `noindex` and no canonical link.
DocumentHeadSpec routeHeadSpec({required String path, required bool indexable, String? title}) => indexable
    ? DocumentHeadSpec(canonicalUrl: canonicalUrlForPath(path), noIndex: false, title: title)
    : DocumentHeadSpec(canonicalUrl: null, noIndex: true, title: title);

/// Records each [DocumentHeadSpec] applied (widget tests run off the web,
/// where the platform implementation is a no-op).
@visibleForTesting
void Function(DocumentHeadSpec spec)? debugOnRouteMeta;

String? _activeLanguageCode;
DocumentHeadSpec? _activeHeadSpec;
String? _activeHeadPath;
String? _activeTitleLanguageCode;

/// Returns the last title applied via [setDocumentRouteMeta] when it matches
/// [languageCode] (and normalized [path], if provided). Used by
/// `MaterialApp.router.onGenerateTitle` so app-root rebuilds never revert
/// `document.title` to the static church name.
String? activeDocumentTitleForLanguage(String languageCode, {String? path}) {
  final title = _activeHeadSpec?.title;
  if (title == null || title.isEmpty || _activeTitleLanguageCode != languageCode) return null;
  if (path != null && _activeHeadPath != _normalizeRoutePath(path)) return null;
  return title;
}

/// Re-applies the active [DocumentHeadSpec] idempotently on web (no-op when
/// nothing has changed or on non-web platforms).
void reapplyActiveDocumentHead() {
  final spec = _activeHeadSpec;
  if (spec != null) impl.applyDocumentHead(spec);
}

/// Clears tracked active head state between tests.
@visibleForTesting
void resetDocumentHeadState() {
  _activeLanguageCode = null;
  _activeHeadSpec = null;
  _activeHeadPath = null;
  _activeTitleLanguageCode = null;
}

/// Syncs `<title>`, `<link rel="canonical">`, and
/// `<meta name="robots" content="noindex">` with the current route on web;
/// no-op on other platforms.
void setDocumentRouteMeta({required String path, required bool indexable, String? title}) {
  final spec = routeHeadSpec(path: path, indexable: indexable, title: title);
  _activeHeadSpec = spec;
  _activeHeadPath = _normalizeRoutePath(path);
  _activeTitleLanguageCode = (title != null && title.isNotEmpty) ? _activeLanguageCode : null;
  debugOnRouteMeta?.call(spec);
  impl.applyDocumentHead(spec);
}
