// Pure helpers for plain-link and scripture sharing with zero tracking parameters.

/// Canonical production origin for all public URLs and shares (ADR-019).
const String kCanonicalOrigin = 'https://maximos-domadios-church.web.app';

/// Resolves [origin] + [path] into a canonical share URL with normalized
/// leading/trailing slashes and zero added tracking parameters.
String canonicalShareUrl({
  required String path,
  String origin = kCanonicalOrigin,
}) {
  final base = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
  final cleanPath = path.isEmpty ? '/' : (path.startsWith('/') ? path : '/$path');
  return '$base$cleanPath';
}

/// Builds a WhatsApp share URI (`https://wa.me/?text=...`) containing either
/// explicit pre-formatted [text] (if non-empty) or [title] + canonical URL.
Uri whatsappShareUri({
  required String title,
  required String path,
  String? text,
  String origin = kCanonicalOrigin,
}) {
  final custom = text?.trim() ?? '';
  if (custom.isNotEmpty) {
    return Uri.https('wa.me', '/', {'text': custom});
  }
  final canonical = canonicalShareUrl(path: path, origin: origin);
  final trimmed = title.trim();
  final payload = trimmed.isEmpty ? canonical : '$trimmed\n$canonical';
  return Uri.https('wa.me', '/', {'text': payload});
}

String _stripOuterGuillemets(String text) {
  var s = text.trim();
  if (s.startsWith('«') && s.endsWith('»') && s.length >= 2) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

String _resolveShareUrl({
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
}) {
  final explicit = url?.trim() ?? '';
  if (explicit.isNotEmpty) return explicit;
  return canonicalShareUrl(path: path, origin: origin);
}

/// Formats Verse of the Day share payload (#110): `«{verse}»\n{ref}\n{url}`
/// without tracking parameters (omitting `{ref}` when empty).
String formatVerseShareText({
  required String verse,
  String ref = '',
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
}) {
  final cleanVerse = _stripOuterGuillemets(verse);
  final cleanRef = ref.trim();
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin);
  return [
    if (cleanVerse.isNotEmpty) '«$cleanVerse»',
    if (cleanRef.isNotEmpty) cleanRef,
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n');
}

/// Formats a Katameros reading passage for clipboard copy or share (#121):
/// title + scripture reference, optional intro, passage text, optional
/// conclusion, and canonical URL without tracking parameters.
String formatPassageShareText({
  String title = '',
  String ref = '',
  String intro = '',
  required String text,
  String conclusion = '',
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
}) {
  final header = [title.trim(), ref.trim()].where((s) => s.isNotEmpty).join(' — ');
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin);
  return [
    if (header.isNotEmpty) header,
    if (intro.trim().isNotEmpty) intro.trim(),
    if (text.trim().isNotEmpty) text.trim(),
    if (conclusion.trim().isNotEmpty) conclusion.trim(),
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n\n');
}

/// Builds a Web Share API (`navigator.share`) map without duplicating [url]
/// inside [text] (browsers like Chrome for Android concatenate `text` + `url`).
Map<String, String> webSharePayload({
  required String title,
  required String text,
  String? url,
}) {
  final cleanTitle = title.trim();
  final cleanUrl = url?.trim() ?? '';
  var cleanText = text.trim();

  if (cleanUrl.isNotEmpty) {
    if (cleanText == cleanUrl) {
      cleanText = '';
    } else if (cleanText.endsWith('\n$cleanUrl')) {
      cleanText = cleanText.substring(0, cleanText.length - cleanUrl.length - 1).trim();
    } else if (cleanText.endsWith(cleanUrl)) {
      cleanText = cleanText.substring(0, cleanText.length - cleanUrl.length).trim();
    }
    if (cleanText == cleanTitle) cleanText = '';
  }

  return <String, String>{
    if (cleanTitle.isNotEmpty) 'title': cleanTitle,
    if (cleanText.isNotEmpty) 'text': cleanText,
    if (cleanUrl.isNotEmpty) 'url': cleanUrl,
  };
}
