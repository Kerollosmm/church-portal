// Pure helpers for plain-link and scripture sharing with zero tracking parameters.

import 'bidi.dart' show formatBidiScriptureRef, formatWesternBidi, stripBidiMarks;
import 'rules.dart' show normalizeDigits;

/// Canonical production origin for all public URLs and shares (ADR-019).
const String kCanonicalOrigin = 'https://maximos-domadios-church.web.app';

/// Conservative cross-platform URL length limit for `https://wa.me/?text=...`
/// links before mobile browsers / WhatsApp clients risk truncating the message.
const int kWhatsAppSafeUriLength = 1800;

/// Alias for [kWhatsAppSafeUriLength].
const int kMaxWhatsappUriLength = kWhatsAppSafeUriLength;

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

final RegExp _trailingPunctuationRe = RegExp(r'[\s،,:;\-–—]+$');

bool _isSentencePunctuation(String ch) =>
    ch == '.' || ch == '!' || ch == '?' || ch == '؟';

bool _isWordSeparator(String ch) => ch == ' ' || ch == '\n' || ch == '\t';

bool _isSentenceEndAt(String slice, int i) {
  final ch = slice[i];
  if (ch == '\n') return true;
  if (!_isSentencePunctuation(ch)) return false;
  return i + 1 == slice.length || slice[i + 1] == ' ' || slice[i + 1] == '\n';
}

int _findSentenceCut(String slice, int floor) {
  for (var i = slice.length - 1; i >= floor; i--) {
    if (!_isSentenceEndAt(slice, i)) continue;
    return slice[i] == '\n' ? i : i + 1;
  }
  return -1;
}

int _findWordCut(String slice, int floor) {
  for (var i = slice.length - 1; i >= floor; i--) {
    if (_isWordSeparator(slice[i])) return i;
  }
  return -1;
}

String _trimAtCleanBoundary(String text, int maxEnd) {
  final end = _safeEndIndex(text, maxEnd);
  if (end <= 0) return '';
  final slice = text.substring(0, end);
  if (end >= text.length) {
    return slice.replaceFirst(_trailingPunctuationRe, '');
  }
  // Prefer a sentence or newline boundary in the last 25% of the slice.
  final sentenceCut = _findSentenceCut(slice, (slice.length * 0.75).floor());
  final cut = sentenceCut > 0
      ? sentenceCut
      : _findWordCut(slice, (slice.length * 0.55).floor());
  final trimmed = cut > 0 ? slice.substring(0, cut) : slice;
  return trimmed.replaceFirst(_trailingPunctuationRe, '');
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

int _trimTrailingBlankLines(List<String> lines) {
  var count = 0;
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
    count++;
  }
  return count;
}

bool _hasEarlierNonEmptyLine(List<String> lines) =>
    lines.length >= 2 && lines.take(lines.length - 1).any((l) => l.trim().isNotEmpty);

String _lastNonEmptyLineBeforeTail(List<String> lines) =>
    lines.take(lines.length - 1).lastWhere((l) => l.trim().isNotEmpty, orElse: () => '').trim();

bool _isQuotedLine(String line) =>
    line.startsWith('«') ||
    line.endsWith('»') ||
    line.startsWith('"') ||
    line.endsWith('"');

bool _isParishOrSignature(String tail, String cleanParish) =>
    (cleanParish.isNotEmpty && tail == cleanParish) ||
    (tail.length <= 120 && !tail.contains('\n') && !_isQuotedLine(tail));

bool _isCompactTrailingRef(List<String> lines, String footerSep) {
  if (footerSep != '\n' || !_hasEarlierNonEmptyLine(lines)) return false;
  final tail = lines.last.trim();
  if (tail.isEmpty || tail.length > 80 || _isQuotedLine(tail)) return false;
  final prev = _lastNonEmptyLineBeforeTail(lines);
  return prev.endsWith('»') || prev.endsWith('"') || lines.first.trim().length > tail.length;
}

({String remaining, List<String> footer, String footerSep}) _extractShareFooter(
  String trimmed, {
  required String cleanParish,
}) {
  final lines = trimmed.split('\n');
  if (lines.isEmpty || !_isHttpUrl(lines.last.trim())) {
    return (remaining: trimmed, footer: const <String>[], footerSep: '');
  }
  final footer = <String>[lines.removeLast().trim()];
  final footerSep = _trimTrailingBlankLines(lines) > 0 ? '\n\n' : '\n';
  if (_hasEarlierNonEmptyLine(lines) && _isParishOrSignature(lines.last.trim(), cleanParish)) {
    footer.insert(0, lines.removeLast().trim());
    _trimTrailingBlankLines(lines);
  }
  if (_isCompactTrailingRef(lines, footerSep)) {
    footer.insert(0, lines.removeLast().trim());
    _trimTrailingBlankLines(lines);
  }
  return (remaining: lines.join('\n').trim(), footer: footer, footerSep: footerSep);
}

({String header, String body, String headerSep}) _splitShareHeader(String remaining) {
  if (remaining.isEmpty) return (header: '', body: '', headerSep: '');
  final sep = remaining.contains('\n\n') ? '\n\n' : '\n';
  final idx = remaining.indexOf(sep);
  if (idx < 0) return (header: '', body: remaining, headerSep: '');
  final first = remaining.substring(0, idx).trim();
  final rest = remaining.substring(idx + sep.length).trim();
  final looksLikeHeader = rest.isNotEmpty &&
      first.length <= 160 &&
      !first.contains('\n') &&
      !first.startsWith('«') &&
      !first.startsWith('"');
  return looksLikeHeader
      ? (header: first, body: rest, headerSep: sep)
      : (header: '', body: remaining, headerSep: '');
}

(String, String) _stripClosingBodyQuote(String body) {
  if (body.length < 2) return (body, '');
  if (body.startsWith('«') && body.endsWith('»')) {
    return (body.substring(0, body.length - 1), '»');
  }
  if (body.startsWith('"') && body.endsWith('"')) {
    return (body.substring(0, body.length - 1), '"');
  }
  return (body, '');
}

String _fitShareBody({
  required String body,
  required int maxUriLength,
  required String prefix,
  required String suffix,
  required String closingQuote,
}) {
  if (body.isEmpty) return '';
  final withHeader = _fitBodyToUriBudget(
    body,
    maxUriLength: maxUriLength,
    prefix: prefix,
    suffix: suffix,
    closingQuote: closingQuote,
  );
  if (withHeader.isNotEmpty) return '$prefix$withHeader$suffix';
  if (prefix.isEmpty) return '';
  final withoutHeader = _fitBodyToUriBudget(
    body,
    maxUriLength: maxUriLength,
    prefix: '',
    suffix: suffix,
    closingQuote: closingQuote,
  );
  return withoutHeader.isEmpty ? '' : '$withoutHeader$suffix';
}

String _fallbackTruncatedShare({
  required String trimmed,
  required String header,
  required List<String> footer,
  required String sep,
  required int maxUriLength,
}) {
  final candidates = <String>[
    [if (header.isNotEmpty) header, ...footer].join(sep),
    footer.join(sep),
    if (footer.isNotEmpty) footer.last,
  ];
  for (final candidate in candidates) {
    if (candidate.isNotEmpty && _whatsAppUriLength(candidate) <= maxUriLength) {
      return candidate;
    }
  }
  return _fitBodyToUriBudget(trimmed, maxUriLength: maxUriLength, prefix: '', suffix: '');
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

  final (:remaining, :footer, :footerSep) = _extractShareFooter(
    trimmed,
    cleanParish: parishName?.trim() ?? '',
  );
  final (:header, body: rawBody, :headerSep) = _splitShareHeader(remaining);
  final (body, closingQuote) = _stripClosingBodyQuote(rawBody);
  final suffix = footer.isEmpty ? '' : '$footerSep${footer.join(footerSep)}';
  final prefix = header.isEmpty ? '' : '$header$headerSep';

  final fitted = _fitShareBody(
    body: body,
    maxUriLength: maxUriLength,
    prefix: prefix,
    suffix: suffix,
    closingQuote: closingQuote,
  );
  if (fitted.isNotEmpty) return fitted;

  final fallbackSep = footerSep.isNotEmpty ? footerSep : (headerSep.isNotEmpty ? headerSep : '\n');
  return _fallbackTruncatedShare(
    trimmed: trimmed,
    header: header,
    footer: footer,
    sep: fallbackSep,
    maxUriLength: maxUriLength,
  );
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

/// Formats a Katameros or Synaxarium reading passage for 1-tap WhatsApp
/// sharing, cleanly truncating long passage bodies with an ellipsis so the
/// resulting `https://wa.me/?text=...` URI stays within [maxUriLength]
/// (default [kWhatsAppSafeUriLength]) while preserving the title, scripture
/// reference, optional [parishName], and canonical `/readings/<iso>` URL.
String formatPassageWhatsappText({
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
  int maxUriLength = kWhatsAppSafeUriLength,
}) =>
    truncateWhatsAppShareText(
      formatPassageShareText(
        title: title,
        ref: ref,
        intro: intro,
        text: text,
        conclusion: conclusion,
        parishName: parishName,
        url: url,
        path: path,
        origin: origin,
        english: english,
      ),
      maxUriLength: maxUriLength,
      parishName: parishName,
    );

String _truncateNewsBody(String body, int maxChars) {
  if (body.length <= maxChars) return body;
  if (maxChars <= 1) return '…';
  final clean = _trimAtCleanBoundary(body, maxChars - 1);
  return clean.isEmpty ? '…' : '$clean…';
}

/// Formats a parish announcement share payload with title, bounded body
/// snippet, optional [parishName], and canonical portal URL (`/news` or
/// resolved internal link) using Western numerals (0-9) and zero tracking
/// parameters.
String formatNewsShareText({
  required String title,
  String body = '',
  String? parishName,
  String? url,
  String path = '/news',
  String origin = kCanonicalOrigin,
  bool english = false,
  int maxBodyChars = 220,
}) {
  final cleanTitle = normalizeDigits(title.trim());
  final normalizedBody = normalizeDigits(body.trim().replaceAll(RegExp(r'\s+'), ' '));
  final snippet = normalizedBody.isEmpty ? '' : _truncateNewsBody(normalizedBody, maxBodyChars);
  final cleanParish = parishName?.trim() ?? '';
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  return [
    if (cleanTitle.isNotEmpty) cleanTitle,
    if (snippet.isNotEmpty) snippet,
    if (cleanParish.isNotEmpty) cleanParish,
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n');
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
