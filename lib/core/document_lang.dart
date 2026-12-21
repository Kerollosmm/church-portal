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
    '/donations' => 'donations',
    '/contact' => 'contact',
    '/search' => 'search',
    '/notifications' || '/notifications/battery' => 'notifications',
    '/ask' => 'ask',
    '/news' => 'news',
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

/// Default site-wide `<head>` metadata matching `web/index.html` and
/// `tool/gen_og_shells.mjs`.
const kDefaultDocumentTitle = 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود';
const kDefaultDocumentDescription =
    'مواعيد القداسات والاجتماعات وطرق التواصل — العصافرة قبلي، الإسكندرية';
const kDefaultOgImageUrl = '$kCanonicalOrigin/og-image.jpg';
const kDefaultOgImageWidth = 1200;
const kDefaultOgImageHeight = 630;
const kDefaultOgImageAlt = 'ختم كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود';

const _approvedOgImageHosts = <String>{
  'maximos-domadios-church.web.app',
  'firebasestorage.googleapis.com',
  'storage.googleapis.com',
  'i.ytimg.com',
};

const _staticRouteHeadMeta = <String, (String, String)>{
  '/about': (
    'عن الكنيسة والآباء والشفعاء',
    'تاريخ الكنيسة، شفعاء الكنيسة، الآباء الكهنة، ومحطات قصتنا في العصافرة قبلي.',
  ),
  '/news': (
    'أخبار وإعلانات الكنيسة',
    'أرشيف أخبار وإعلانات وتنويهات الكنيسة الحالية والسابقة مرتبة من الأحدث.',
  ),
  '/mass-schedule': (
    'مواعيد القداسات والعشيات',
    'مواعيد القداسات الإلهية الأسبوعية وصلوات العشية والتسبحة والمواسم الكنسية.',
  ),
  '/church-education': (
    'التربية الكنسية والاجتماعات',
    'اجتماعات مدارس الأحد والشباب والأسرة ومواعيدها وأماكنها بالكنيسة.',
  ),
  '/church-activities': (
    'الأنشطة والكورالات',
    'الكورالات، الكشافة، والأنشطة الكنسية والخدمية في كنيسة القديسين.',
  ),
  '/public-services': (
    'الخدمات العامة',
    'الخدمات المجتمعية والعامة المقدمة من الكنيسة: الحضانة، القاعات، المكتبة، والخدمات الطبية.',
  ),
  '/donations': (
    'التبرعات والعشور',
    'طرق ووسائل التبرع الرسمية لكنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود.',
  ),
  '/contact': (
    'التواصل والخريطة',
    'أرقام التليفون، العنوان بشارع 45 العصافرة قبلي، الخريطة، ونموذج التواصل.',
  ),
  '/readings': (
    'القطمارس وآية اليوم',
    'القراءات الكنسية اليومية (القطمارس) وآية اليوم من الكنيسة.',
  ),
  '/notifications': (
    'الإشعارات والتذكيرات',
    'اشترك في إشعارات الكنيسة وتذكيرات القداسات والاجتماعات والمواسم الكنسية.',
  ),
  '/ask': (
    'اسأل الكنيسة',
    'اسأل عن مواعيد القداسات والاجتماعات والخدمات الكنسية ومعلومات الكنيسة.',
  ),
  '/search': (
    'بحث في موقع الكنيسة',
    'ابحث في مواعيد القداسات والاجتماعات والأنشطة والخدمات ومحتوى الكنيسة.',
  ),
};

String _cleanMetaText(String? raw, {int maxLength = 220}) {
  final collapsed = (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty || collapsed.length <= maxLength) return collapsed;
  return '${collapsed.substring(0, maxLength - 1).trimRight()}…';
}

/// Returns [rawUrl] when it uses HTTPS on an approved host (or a safe relative
/// `/...` portal path), otherwise [kDefaultOgImageUrl].
String sanitizeOgImageUrl(String? rawUrl) {
  final trimmed = (rawUrl ?? '').trim();
  if (trimmed.isEmpty) return kDefaultOgImageUrl;
  final candidate = trimmed.startsWith('/') && !trimmed.startsWith('//')
      ? '$kCanonicalOrigin$trimmed'
      : trimmed;
  final uri = Uri.tryParse(candidate);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return kDefaultOgImageUrl;
  }
  return _approvedOgImageHosts.contains(uri.host.toLowerCase())
      ? uri.toString()
      : kDefaultOgImageUrl;
}

String _formatDefaultDocumentTitle(String routeTitle) {
  final cleaned = _cleanMetaText(routeTitle, maxLength: 120);
  if (cleaned.isEmpty) return kDefaultDocumentTitle;
  if (cleaned.contains(kDefaultDocumentTitle)) return cleaned;
  return _cleanMetaText('$cleaned — $kDefaultDocumentTitle', maxLength: 120);
}

(String, String) _defaultMetaForPath(String normalizedPath) {
  final exact = _staticRouteHeadMeta[normalizedPath];
  if (exact != null) return (_formatDefaultDocumentTitle(exact.$1), exact.$2);
  if (normalizedPath.startsWith('/readings/')) {
    final datePart = normalizedPath.substring('/readings/'.length);
    return (
      _formatDefaultDocumentTitle('قراءات اليوم $datePart'),
      'القراءات الكنسية اليومية (القطمارس) — $datePart',
    );
  }
  return (kDefaultDocumentTitle, kDefaultDocumentDescription);
}

/// What the document `<head>` should say about the current route: a
/// `<link rel="canonical">` URL (null = no link), whether
/// `<meta name="robots" content="noindex">` is present, and the route's
/// resolved `<title>`, description, Open Graph, and Twitter Card metadata.
/// Never combines `noindex` with a canonical link: Google warns against
/// pairing `noindex` with a canonical pointing elsewhere.
class DocumentHeadSpec {
  final String? canonicalUrl;
  final bool noIndex;
  final String title;
  final String description;
  final String ogUrl;
  final String ogImage;
  final int? ogImageWidth;
  final int? ogImageHeight;
  final String ogImageAlt;

  const DocumentHeadSpec({
    required this.canonicalUrl,
    required this.noIndex,
    this.title = kDefaultDocumentTitle,
    this.description = kDefaultDocumentDescription,
    this.ogUrl = '$kCanonicalOrigin/',
    this.ogImage = kDefaultOgImageUrl,
    this.ogImageWidth = kDefaultOgImageWidth,
    this.ogImageHeight = kDefaultOgImageHeight,
    this.ogImageAlt = kDefaultOgImageAlt,
  });

  (String?, bool, String, String, String, String, int?, int?, String) get _props => (
        canonicalUrl,
        noIndex,
        title,
        description,
        ogUrl,
        ogImage,
        ogImageWidth,
        ogImageHeight,
        ogImageAlt,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is DocumentHeadSpec && _props == other._props);

  @override
  int get hashCode => _props.hashCode;

  @override
  String toString() =>
      'DocumentHeadSpec(canonicalUrl: $canonicalUrl, noIndex: $noIndex, '
      'title: $title, ogUrl: $ogUrl)';
}

/// Head spec for [path]: indexable routes get their canonical URL and no
/// `noindex`; non-indexable ones (`/admin`, 404, a switched-off section) get
/// `noindex` and no canonical link. All routes get synced `<title>`,
/// description, `og:*`, and `twitter:*` metadata.
DocumentHeadSpec routeHeadSpec({
  required String path,
  required bool indexable,
  String? title,
  String? description,
  String? imageUrl,
}) {
  final normalized = _normalizeRoutePath(path);
  final url = canonicalUrlForPath(path);
  final defaults = _defaultMetaForPath(normalized);
  final cleanedTitle = _cleanMetaText(title, maxLength: 120);
  final resolvedTitle = cleanedTitle.isNotEmpty ? cleanedTitle : defaults.$1;
  final cleanedDesc = _cleanMetaText(description);
  final resolvedDesc = cleanedDesc.isNotEmpty ? cleanedDesc : defaults.$2;
  final resolvedImage = sanitizeOgImageUrl(imageUrl);
  final isDefaultImage = resolvedImage == kDefaultOgImageUrl;
  return DocumentHeadSpec(
    canonicalUrl: indexable ? url : null,
    noIndex: !indexable,
    title: resolvedTitle,
    description: resolvedDesc,
    ogUrl: url,
    ogImage: resolvedImage,
    ogImageWidth: isDefaultImage ? kDefaultOgImageWidth : null,
    ogImageHeight: isDefaultImage ? kDefaultOgImageHeight : null,
    ogImageAlt: isDefaultImage ? kDefaultOgImageAlt : resolvedTitle,
  );
}

/// Records each [DocumentHeadSpec] applied (widget tests run off the web,
/// where the platform implementation is a no-op).
@visibleForTesting
void Function(DocumentHeadSpec spec)? debugOnRouteMeta;

/// Records each [DocumentHeadSpec] forwarded to the platform `<head>` writer
/// after deduplication.
@visibleForTesting
void Function(DocumentHeadSpec spec)? debugOnApplyDocumentHead;

String? _activeLanguageCode;
DocumentHeadSpec? _activeHeadSpec;
DocumentHeadSpec? _lastAppliedHeadSpec;
int _headCacheGeneration = 0;
String? _activeHeadPath;
String? _activeTitleLanguageCode;

/// Current cache generation for platform head writers (bumped by
/// [resetDocumentHeadCacheForTest]).
int get documentHeadCacheGeneration => _headCacheGeneration;

void _applyHeadIfChanged(DocumentHeadSpec spec) {
  if (spec == _lastAppliedHeadSpec) return;
  _lastAppliedHeadSpec = spec;
  debugOnApplyDocumentHead?.call(spec);
  impl.applyDocumentHead(spec);
}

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
  if (spec != null) _applyHeadIfChanged(spec);
}

/// Clears the cached last-applied [DocumentHeadSpec] between tests so the next
/// head sync performs a full write.
@visibleForTesting
void resetDocumentHeadCacheForTest() {
  _lastAppliedHeadSpec = null;
  _headCacheGeneration++;
}

/// Clears tracked active head state between tests.
@visibleForTesting
void resetDocumentHeadState() {
  _activeLanguageCode = null;
  _activeHeadSpec = null;
  _activeHeadPath = null;
  _activeTitleLanguageCode = null;
  resetDocumentHeadCacheForTest();
}

/// Syncs `<title>`, `<link rel="canonical">`, `<meta name="robots">`,
/// description, `og:*`, and `twitter:*` tags with the current route on web;
/// no-op on other platforms.
void setDocumentRouteMeta({
  required String path,
  required bool indexable,
  String? title,
  String? description,
  String? imageUrl,
}) {
  final spec = routeHeadSpec(
    path: path,
    indexable: indexable,
    title: title,
    description: description,
    imageUrl: imageUrl,
  );
  _activeHeadSpec = spec;
  _activeHeadPath = _normalizeRoutePath(path);
  _activeTitleLanguageCode = (title != null && title.trim().isNotEmpty) ? _activeLanguageCode : null;
  debugOnRouteMeta?.call(spec);
  _applyHeadIfChanged(spec);
}
