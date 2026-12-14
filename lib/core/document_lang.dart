import 'package:flutter/foundation.dart' show visibleForTesting;

import '../domain/share.dart' show kCanonicalOrigin;
import 'document_lang_stub.dart' if (dart.library.js_interop) 'document_lang_web.dart' as impl;

export '../domain/share.dart' show kCanonicalOrigin;

/// Keeps `<html lang>` in sync with the app locale on web so screen readers
/// use the right language; no-op on other platforms.
void setDocumentLanguage(String languageCode) => impl.setDocumentLanguage(languageCode);

/// Canonical URL of an app [path]: `''`/`'/'` → `'$kCanonicalOrigin/'`,
/// `/subpage` → `'$kCanonicalOrigin/subpage'` (trailing `/`, query and
/// fragment stripped).
String canonicalUrlForPath(String path) {
  var p = path;
  final cut = p.indexOf(RegExp('[?#]'));
  if (cut >= 0) p = p.substring(0, cut);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  if (p.isEmpty || p == '/') return '$kCanonicalOrigin/';
  return p.startsWith('/') ? '$kCanonicalOrigin$p' : '$kCanonicalOrigin/$p';
}

/// Shareable canonical URL for [path] (`?lang=en` when [english] is true).
String shareableUrlForPath(String path, {bool english = false}) =>
    '${canonicalUrlForPath(path)}${english ? '?lang=en' : ''}';

/// Default site-wide `<head>` metadata matching `web/index.html` and
/// `tool/gen_og_shells.mjs`.
const kDefaultDocumentTitle = 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود';
const kDefaultDocumentDescription =
    'مواعيد القداسات والاجتماعات وطرق التواصل — العصافرة قبلي، الإسكندرية';
const kDefaultOgImageUrl = '$kCanonicalOrigin/og-image.jpg';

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

String _normalizeRoutePath(String path) {
  var p = path;
  final cut = p.indexOf(RegExp('[?#]'));
  if (cut >= 0) p = p.substring(0, cut);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  if (p.isEmpty || p == '/') return '/';
  return p.startsWith('/') ? p : '/$p';
}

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

String _formatDocumentTitle(String routeTitle) {
  final cleaned = _cleanMetaText(routeTitle, maxLength: 120);
  if (cleaned.isEmpty) return kDefaultDocumentTitle;
  if (cleaned.contains(kDefaultDocumentTitle)) return cleaned;
  return _cleanMetaText('$cleaned — $kDefaultDocumentTitle', maxLength: 120);
}

(String, String) _defaultMetaForPath(String normalizedPath) {
  final exact = _staticRouteHeadMeta[normalizedPath];
  if (exact != null) return (_formatDocumentTitle(exact.$1), exact.$2);
  if (normalizedPath.startsWith('/readings/')) {
    final datePart = normalizedPath.substring('/readings/'.length);
    return (
      _formatDocumentTitle('قراءات اليوم $datePart'),
      'القراءات الكنسية اليومية (القطمارس) — $datePart',
    );
  }
  return (kDefaultDocumentTitle, kDefaultDocumentDescription);
}

/// What the document `<head>` should say about the current route: a
/// `<link rel="canonical">` URL (null = no link), whether
/// `<meta name="robots" content="noindex">` is present, and the route's
/// description / Open Graph / Twitter Card metadata. Never combines `noindex`
/// with a canonical link: Google warns against pairing `noindex` with a
/// canonical pointing elsewhere.
class DocumentHeadSpec {
  final String? canonicalUrl;
  final bool noIndex;
  final String title;
  final String description;
  final String ogUrl;
  final String ogImage;

  const DocumentHeadSpec({
    required this.canonicalUrl,
    required this.noIndex,
    this.title = kDefaultDocumentTitle,
    this.description = kDefaultDocumentDescription,
    this.ogUrl = '$kCanonicalOrigin/',
    this.ogImage = kDefaultOgImageUrl,
  });

  @override
  String toString() =>
      'DocumentHeadSpec(canonicalUrl: $canonicalUrl, noIndex: $noIndex, '
      'title: $title, ogUrl: $ogUrl)';
}

/// Head spec for [path]: indexable routes get their canonical URL and no
/// `noindex`; non-indexable ones (`/admin`, 404, a switched-off section) get
/// `noindex` and no canonical link. All routes get synced description, `og:*`,
/// and `twitter:*` metadata.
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
  final resolvedTitle = (title ?? '').trim().isNotEmpty ? _formatDocumentTitle(title!) : defaults.$1;
  final cleanedDesc = _cleanMetaText(description);
  final resolvedDesc = cleanedDesc.isNotEmpty ? cleanedDesc : defaults.$2;
  return DocumentHeadSpec(
    canonicalUrl: indexable ? url : null,
    noIndex: !indexable,
    title: resolvedTitle,
    description: resolvedDesc,
    ogUrl: url,
    ogImage: sanitizeOgImageUrl(imageUrl),
  );
}

/// Records each [DocumentHeadSpec] applied (widget tests run off the web,
/// where the platform implementation is a no-op).
@visibleForTesting
void Function(DocumentHeadSpec spec)? debugOnRouteMeta;

/// Syncs `<link rel="canonical">`, `<meta name="robots">`, description,
/// `og:*`, and `twitter:*` tags with the current route on web; no-op on other
/// platforms.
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
  debugOnRouteMeta?.call(spec);
  impl.applyDocumentHead(spec);
}
