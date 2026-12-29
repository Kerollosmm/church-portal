// Pure helpers for plain-link and scripture sharing with zero tracking parameters.

import 'bidi.dart' show formatBidiScriptureRef, formatWesternBidi, stripBidiMarks;

/// Canonical production origin for all public URLs and shares (ADR-019).
const String kCanonicalOrigin = 'https://maximos-domadios-church.web.app';

/// Conservative cross-platform URL length limit for `https://wa.me/?text=...`
/// links before mobile browsers / WhatsApp clients risk truncating the message.
const int kWhatsAppSafeUriLength = 1800;

final RegExp _arabicScriptRe = RegExp(r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]');
final RegExp _anyDigitRe = RegExp(r'[0-9٠-٩۰-۹]');

bool _hasArabicScript(String text) => _arabicScriptRe.hasMatch(text);

String _formatBidiScheduleToken(String value, {required bool english}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (!_anyDigitRe.hasMatch(trimmed)) return trimmed;
  final isRtl = !english || _hasArabicScript(trimmed);
  return isRtl ? formatWesternBidi(trimmed) : stripBidiMarks(formatWesternBidi(trimmed));
}

/// Result of checking a WhatsApp message against `wa.me` encoded URI length limits.
class WhatsAppLaunchCheck {
  final Uri uri;
  final int encodedLength;
  final int maxLength;

  const WhatsAppLaunchCheck({
    required this.uri,
    required this.encodedLength,
    required this.maxLength,
  });

  bool get exceedsLimit => encodedLength > maxLength;
}

/// Builds the raw (untruncated) `https://wa.me/?text=...` URI for [text]
/// and checks whether its encoded length exceeds [maxLength].
WhatsAppLaunchCheck checkWhatsAppShareUri(
  String text, {
  int maxLength = kWhatsAppSafeUriLength,
}) {
  final uri = Uri.https('wa.me', '/', {'text': text.trim()});
  final encoded = uri.toString();
  return WhatsAppLaunchCheck(
    uri: uri,
    encodedLength: encoded.length,
    maxLength: maxLength,
  );
}

int _whatsAppUriLength(String text) =>
    Uri.https('wa.me', '/', {'text': text}).toString().length;

bool _isHttpUrl(String value) =>
    value.startsWith('https://') || value.startsWith('http://');

int _safeEndIndex(String text, int index) {
  if (index <= 0) return 0;
  if (index >= text.length) return text.length;
  final prev = text.codeUnitAt(index - 1);
  // Avoid splitting a UTF-16 surrogate pair.
  if (prev >= 0xD800 && prev <= 0xDBFF) return index - 1;
  return index;
}

String _trimAtCleanBoundary(String text, int maxEnd) {
  final end = _safeEndIndex(text, maxEnd);
  if (end <= 0) return '';
  var slice = text.substring(0, end);
  if (end < text.length) {
    final minKeep = (slice.length * 0.55).floor();
    // Prefer a sentence or newline boundary in the last 25% of the slice.
    final sentenceFloor = (slice.length * 0.75).floor();
    var cut = -1;
    for (var i = slice.length - 1; i >= sentenceFloor; i--) {
      final ch = slice[i];
      if (ch == '\n') {
        cut = i;
        break;
      }
      if ((ch == '.' || ch == '!' || ch == '?' || ch == '؟') &&
          (i + 1 == slice.length || slice[i + 1] == ' ' || slice[i + 1] == '\n')) {
        cut = i + 1;
        break;
      }
    }
    if (cut == -1) {
      for (var i = slice.length - 1; i >= minKeep; i--) {
        final ch = slice[i];
        if (ch == ' ' || ch == '\n' || ch == '\t') {
          cut = i;
          break;
        }
      }
    }
    if (cut > 0) slice = slice.substring(0, cut);
  }
  return slice.replaceFirst(RegExp(r'[\s،,:;\-–—]+$'), '');
}

String _fitBodyToUriBudget(
  String body, {
  required int maxUriLength,
  required String prefix,
  required String suffix,
  String closingQuote = '',
}) {
  var lo = 0;
  var hi = body.length;
  var best = 0;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final end = _safeEndIndex(body, mid);
    final candidate = '$prefix${body.substring(0, end)}…$closingQuote$suffix';
    if (_whatsAppUriLength(candidate) <= maxUriLength) {
      best = end;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  if (best <= 0) return '';
  final clean = _trimAtCleanBoundary(body, best);
  if (clean.isEmpty) return '';
  return '$clean…$closingQuote';
}

/// Ensures [text] encodes into a `https://wa.me/?text=...` URI no longer than
/// [maxUriLength] characters, preserving the header/reference, parish branding,
/// and canonical URL while trimming over-budget body text cleanly at a word or
/// sentence boundary with an ellipsis.
String truncateWhatsAppShareText(
  String text, {
  int maxUriLength = kWhatsAppSafeUriLength,
  String? parishName,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || _whatsAppUriLength(trimmed) <= maxUriLength) {
    return trimmed;
  }

  final sep = trimmed.contains('\n\n') ? '\n\n' : '\n';
  final segments = trimmed
      .split(sep)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  final footer = <String>[];
  final cleanParish = parishName?.trim() ?? '';
  if (segments.isNotEmpty && _isHttpUrl(segments.last)) {
    footer.add(segments.removeLast());
  }
  if (segments.length >= 2 && footer.isNotEmpty) {
    final tail = segments.last;
    final isParishOrSignature =
        (cleanParish.isNotEmpty && tail == cleanParish) ||
        (tail.length <= 120 && !tail.contains('\n'));
    if (isParishOrSignature) {
      footer.insert(0, segments.removeLast());
    }
  }
  if (sep == '\n' &&
      segments.length >= 2 &&
      footer.isNotEmpty &&
      segments.first.length > segments.last.length &&
      segments.last.length <= 80 &&
      !segments.last.contains('\n')) {
    footer.insert(0, segments.removeLast());
  }

  var header = '';
  if (segments.length >= 2) {
    final first = segments.first;
    final looksLikeHeader =
        first.length <= 160 &&
        !first.contains('\n') &&
        !first.startsWith('«') &&
        !first.startsWith('"');
    if (looksLikeHeader) {
      header = segments.removeAt(0);
    }
  }

  var body = segments.join(sep);
  var closingQuote = '';
  if (body.startsWith('«') && body.endsWith('»') && body.length >= 2) {
    body = body.substring(0, body.length - 1);
    closingQuote = '»';
  } else if (body.startsWith('"') && body.endsWith('"') && body.length >= 2) {
    body = body.substring(0, body.length - 1);
    closingQuote = '"';
  }

  final suffix = footer.isEmpty ? '' : '$sep${footer.join(sep)}';
  final prefix = header.isEmpty ? '' : '$header$sep';

  if (body.isNotEmpty) {
    final withHeader = _fitBodyToUriBudget(
      body,
      maxUriLength: maxUriLength,
      prefix: prefix,
      suffix: suffix,
      closingQuote: closingQuote,
    );
    if (withHeader.isNotEmpty) {
      return '$prefix$withHeader$suffix';
    }
    if (prefix.isNotEmpty) {
      final withoutHeader = _fitBodyToUriBudget(
        body,
        maxUriLength: maxUriLength,
        prefix: '',
        suffix: suffix,
        closingQuote: closingQuote,
      );
      if (withoutHeader.isNotEmpty) {
        return '$withoutHeader$suffix';
      }
    }
  }

  final headerAndFooter = [if (header.isNotEmpty) header, ...footer].join(sep);
  if (headerAndFooter.isNotEmpty && _whatsAppUriLength(headerAndFooter) <= maxUriLength) {
    return headerAndFooter;
  }
  final footerOnly = footer.join(sep);
  if (footerOnly.isNotEmpty && _whatsAppUriLength(footerOnly) <= maxUriLength) {
    return footerOnly;
  }
  if (footer.isNotEmpty && _whatsAppUriLength(footer.last) <= maxUriLength) {
    return footer.last;
  }
  final hardTrimmed = _fitBodyToUriBudget(
    trimmed,
    maxUriLength: maxUriLength,
    prefix: '',
    suffix: '',
  );
  if (hardTrimmed.isNotEmpty) return hardTrimmed;
  return '';
}

/// Resolves [origin] + [path] into a canonical share URL with normalized
/// leading/trailing slashes and zero added tracking parameters. When
/// [english] is true, merges `lang=en` into the query parameters while
/// preserving existing parameters such as `tab`. Arabic remains canonical and
/// parameter-free.
String canonicalShareUrl({
  required String path,
  String origin = kCanonicalOrigin,
  bool english = false,
}) {
  final base = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
  final cleanPath = path.isEmpty ? '/' : (path.startsWith('/') ? path : '/$path');
  final raw = '$base$cleanPath';
  if (!english) return raw;
  final uri = Uri.parse(raw);
  final qp = Map<String, String>.from(uri.queryParameters)..['lang'] = 'en';
  return uri.replace(queryParameters: qp).toString();
}

/// Builds a WhatsApp share URI (`https://wa.me/?text=...`) containing either
/// explicit pre-formatted [text] (if non-empty) or [title] + optional
/// [parishName] + canonical URL, guaranteed not to exceed [maxUriLength]
/// encoded characters.
Uri whatsappShareUri({
  required String title,
  required String path,
  String? text,
  String? parishName,
  String origin = kCanonicalOrigin,
  bool english = false,
  int maxUriLength = kWhatsAppSafeUriLength,
}) {
  final custom = text?.trim() ?? '';
  if (custom.isNotEmpty) {
    final guarded = truncateWhatsAppShareText(
      custom,
      maxUriLength: maxUriLength,
      parishName: parishName,
    );
    return Uri.https('wa.me', '/', {'text': guarded});
  }
  final canonical = canonicalShareUrl(path: path, origin: origin, english: english);
  final trimmed = title.trim();
  final cleanParish = parishName?.trim() ?? '';
  final payload = [
    if (trimmed.isNotEmpty) trimmed,
    if (cleanParish.isNotEmpty) cleanParish,
    canonical,
  ].join('\n');
  final guarded = truncateWhatsAppShareText(
    payload,
    maxUriLength: maxUriLength,
    parishName: cleanParish,
  );
  return Uri.https('wa.me', '/', {'text': guarded});
}

String _stripOuterQuotes(String text) {
  var s = text.trim();
  if (((s.startsWith('«') && s.endsWith('»')) || (s.startsWith('"') && s.endsWith('"'))) && s.length >= 2) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

String _resolveShareUrl({
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
  bool english = false,
}) {
  final explicit = url?.trim() ?? '';
  if (explicit.isNotEmpty) return explicit;
  return canonicalShareUrl(path: path, origin: origin, english: english);
}

/// Formats Verse of the Day share payload (#110, ADR-208): `«{verse}»\n{ref}\n{parishName}\n{url}`
/// for Arabic/RTL verse text or `"{verse}"\n{ref}\n{parishName}\n{url}` for
/// non-Arabic English verse text, with BiDi-isolated Western scripture
/// references and zero tracking parameters.
String formatVerseShareText({
  required String verse,
  String ref = '',
  String? parishName,
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
  bool english = false,
}) {
  final cleanVerse = _stripOuterQuotes(verse);
  final rawRef = ref.trim();
  final cleanRef = rawRef.isEmpty
      ? ''
      : formatBidiScriptureRef(rawRef, isRtl: !english || _hasArabicScript(rawRef));
  final cleanParish = parishName?.trim() ?? '';
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  final useArabicQuotes = !english || _hasArabicScript(cleanVerse);
  return [
    if (cleanVerse.isNotEmpty) (useArabicQuotes ? '«$cleanVerse»' : '"$cleanVerse"'),
    if (cleanRef.isNotEmpty) cleanRef,
    if (cleanParish.isNotEmpty) cleanParish,
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n');
}

/// Formats a Katameros reading passage for clipboard copy or share (#121):
/// title + BiDi-isolated scripture reference, optional intro, passage text,
/// optional conclusion, optional [parishName], and canonical URL without
/// tracking parameters.
String formatPassageShareText({
  String title = '',
  String ref = '',
  String intro = '',
  required String text,
  String conclusion = '',
  String? parishName,
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
  bool english = false,
}) {
  final rawRef = ref.trim();
  final cleanRef = rawRef.isEmpty
      ? ''
      : formatBidiScriptureRef(rawRef, isRtl: !english || _hasArabicScript(rawRef));
  final header = [title.trim(), cleanRef].where((s) => s.isNotEmpty).join(' — ');
  final cleanParish = parishName?.trim() ?? '';
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  return [
    if (header.isNotEmpty) header,
    if (intro.trim().isNotEmpty) intro.trim(),
    if (text.trim().isNotEmpty) text.trim(),
    if (conclusion.trim().isNotEmpty) conclusion.trim(),
    if (cleanParish.isNotEmpty) cleanParish,
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n\n');
}

String _pathWithHighlight(String path, String? highlightId) {
  final id = highlightId?.trim() ?? '';
  if (id.isEmpty) return path;
  final uri = Uri.parse(path.isEmpty ? '/' : (path.startsWith('/') ? path : '/$path'));
  return Uri(path: uri.path, queryParameters: {...uri.queryParameters, 'highlight': id}).toString();
}

String _formatCardShareLines(
  String title,
  String a,
  String b,
  String location,
  String? parishName,
  String targetUrl, {
  required bool english,
}) {
  final formattedA = _formatBidiScheduleToken(a, english: english);
  final formattedB = _formatBidiScheduleToken(b, english: english);
  final when = [formattedA, formattedB].where((s) => s.isNotEmpty).join(' • ');
  final cleanLocation = location.trim();
  final cleanParish = parishName?.trim() ?? '';
  final includeParish = cleanParish.isNotEmpty && !cleanLocation.contains(cleanParish);
  return [
    title.trim(),
    when,
    cleanLocation,
    if (includeParish) cleanParish,
    targetUrl,
  ].where((s) => s.isNotEmpty).join('\n');
}

/// Formats a schedule/liturgy card share payload with title, BiDi-isolated
/// day/time, optional location, optional [parishName], and canonical URL
/// (`?highlight=<id>` when given).
String formatScheduleShareText({
  required String title, String day = '', String time = '', String location = '',
  String? parishName, String? url, String path = '/mass-schedule', String? highlightId,
  String origin = kCanonicalOrigin, bool english = false,
}) => _formatCardShareLines(
      title, day, time, location, parishName,
      _resolveShareUrl(url: url, path: _pathWithHighlight(path, highlightId), origin: origin, english: english),
      english: english,
    );

/// Formats a church event / feast card share payload with title, BiDi-isolated
/// date/time, optional location, optional [parishName], and canonical URL
/// without tracking parameters.
String formatEventShareText({
  required String title, String date = '', String time = '', String location = '',
  String? parishName, String? url, String path = '/', String origin = kCanonicalOrigin, bool english = false,
}) => _formatCardShareLines(
      title, date, time, location, parishName,
      _resolveShareUrl(url: url, path: path, origin: origin, english: english),
      english: english,
    );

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
