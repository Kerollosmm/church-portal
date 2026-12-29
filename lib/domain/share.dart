// Pure helpers for plain-link and scripture sharing with zero tracking parameters.

/// Canonical production origin for all public URLs and shares (ADR-019).
const String kCanonicalOrigin = 'https://maximos-domadios-church.web.app';

/// Safe cross-platform `https://wa.me/?text=...` URI length limit.
const int kMaxWhatsappUriLength = 1800;

String _toWesternNumerals(String input) {
  if (input.isEmpty) return input;
  final buf = StringBuffer();
  for (final code in input.codeUnits) {
    if (code >= 0x0660 && code <= 0x0669) {
      buf.writeCharCode(0x30 + (code - 0x0660));
    } else if (code >= 0x06F0 && code <= 0x06F9) {
      buf.writeCharCode(0x30 + (code - 0x06F0));
    } else {
      buf.writeCharCode(code);
    }
  }
  return buf.toString();
}

int _safeUtf16Cut(String text, int maxCodeUnits) {
  if (maxCodeUnits <= 0) return 0;
  if (maxCodeUnits >= text.length) return text.length;
  var cut = maxCodeUnits;
  final prev = text.codeUnitAt(cut - 1);
  if (prev >= 0xD800 && prev <= 0xDBFF) cut -= 1;
  return cut;
}

String _truncateOnWordBoundary(String text, int maxChars) {
  final trimmed = text.trim();
  if (trimmed.length <= maxChars) return trimmed;
  if (maxChars <= 1) return '…';
  final cut = _safeUtf16Cut(trimmed, maxChars - 1);
  var slice = trimmed.substring(0, cut).trimRight();
  final lastSpace = slice.lastIndexOf(RegExp(r'\s'));
  if (lastSpace > cut ~/ 2) {
    slice = slice.substring(0, lastSpace).trimRight();
  }
  return '$slice…';
}

int _waUriLength(String payload) => Uri.https('wa.me', '/', {'text': payload}).toString().length;

String _fitSectionedWhatsappText({
  required String prefix,
  required String body,
  required String suffix,
  required int maxUriLength,
}) {
  String compose(String mid) => [
        if (prefix.isNotEmpty) prefix,
        if (mid.isNotEmpty) mid,
        if (suffix.isNotEmpty) suffix,
      ].join('\n\n');

  final full = compose(body);
  if (_waUriLength(full) <= maxUriLength) return full;

  if (body.isNotEmpty) {
    var lo = 0;
    var hi = body.length;
    var best = '';
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      final candidateBody = mid == 0 ? '' : _truncateOnWordBoundary(body, mid);
      final candidate = compose(candidateBody);
      if (_waUriLength(candidate) <= maxUriLength) {
        best = candidate;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (best.isNotEmpty) return best;
  }

  final withoutBody = compose('');
  if (_waUriLength(withoutBody) <= maxUriLength) return withoutBody;

  if (prefix.isNotEmpty) {
    var lo = 0;
    var hi = prefix.length;
    var best = suffix;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      final p = mid == 0 ? '' : _truncateOnWordBoundary(prefix, mid);
      final candidate = [if (p.isNotEmpty) p, if (suffix.isNotEmpty) suffix].join('\n\n');
      if (_waUriLength(candidate) <= maxUriLength) {
        best = candidate;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (_waUriLength(best) <= maxUriLength) return best;
  }
  return suffix.isNotEmpty ? suffix : _truncateOnWordBoundary(full, 120);
}

String _boundWhatsappPayload(String payload, {int maxUriLength = kMaxWhatsappUriLength}) {
  if (_waUriLength(payload) <= maxUriLength) return payload;
  final lines = payload.split('\n');
  final lastLine = lines.isNotEmpty ? lines.last.trim() : '';
  final hasTrailingUrl = lastLine.startsWith('https://') || lastLine.startsWith('http://');
  if (hasTrailingUrl && lines.length > 1) {
    final body = lines.sublist(0, lines.length - 1).join('\n').trim();
    return _fitSectionedWhatsappText(prefix: '', body: body, suffix: lastLine, maxUriLength: maxUriLength);
  }
  return _fitSectionedWhatsappText(prefix: '', body: payload, suffix: '', maxUriLength: maxUriLength);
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
/// explicit pre-formatted [text] (if non-empty) or [title] + canonical URL,
/// bounded within [maxUriLength] (default [kMaxWhatsappUriLength]).
Uri whatsappShareUri({
  required String title,
  required String path,
  String? text,
  String origin = kCanonicalOrigin,
  bool english = false,
  int maxUriLength = kMaxWhatsappUriLength,
}) {
  final custom = text?.trim() ?? '';
  if (custom.isNotEmpty) {
    return Uri.https('wa.me', '/', {'text': _boundWhatsappPayload(custom, maxUriLength: maxUriLength)});
  }
  final canonical = canonicalShareUrl(path: path, origin: origin, english: english);
  final trimmed = title.trim();
  final payload = trimmed.isEmpty ? canonical : '$trimmed\n$canonical';
  return Uri.https('wa.me', '/', {'text': _boundWhatsappPayload(payload, maxUriLength: maxUriLength)});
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

/// Formats Verse of the Day share payload (#110, ADR-208): `«{verse}»\n{ref}\n{url}`
/// in Arabic or `"{verse}"\n{ref}\n{url}` in English, without tracking
/// parameters (omitting `{ref}` when empty).
String formatVerseShareText({
  required String verse,
  String ref = '',
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
  bool english = false,
}) {
  final cleanVerse = _stripOuterQuotes(verse);
  final cleanRef = ref.trim();
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  return [
    if (cleanVerse.isNotEmpty) (english ? '"$cleanVerse"' : '«$cleanVerse»'),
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
  bool english = false,
}) {
  final header = [title.trim(), ref.trim()].where((s) => s.isNotEmpty).join(' — ');
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  return [
    if (header.isNotEmpty) header,
    if (intro.trim().isNotEmpty) intro.trim(),
    if (text.trim().isNotEmpty) text.trim(),
    if (conclusion.trim().isNotEmpty) conclusion.trim(),
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n\n');
}

/// Formats a Katameros or Synaxarium reading passage for 1-tap WhatsApp
/// sharing, cleanly truncating long passage bodies with an ellipsis so the
/// resulting `https://wa.me/?text=...` URI stays within [maxUriLength]
/// (default [kMaxWhatsappUriLength]) while preserving the title, scripture
/// reference, and canonical `/readings/<iso>` URL.
String formatPassageWhatsappText({
  String title = '',
  String ref = '',
  String intro = '',
  required String text,
  String conclusion = '',
  String? url,
  String path = '/readings',
  String origin = kCanonicalOrigin,
  bool english = false,
  int maxUriLength = kMaxWhatsappUriLength,
}) {
  final header = [title.trim(), ref.trim()].where((s) => s.isNotEmpty).join(' — ');
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  final body = [
    if (intro.trim().isNotEmpty) intro.trim(),
    if (text.trim().isNotEmpty) text.trim(),
    if (conclusion.trim().isNotEmpty) conclusion.trim(),
  ].join('\n\n');
  return _fitSectionedWhatsappText(
    prefix: header,
    body: body,
    suffix: targetUrl,
    maxUriLength: maxUriLength,
  );
}

/// Formats a parish announcement share payload with title, bounded body
/// snippet, and canonical portal URL (`/news` or resolved internal link)
/// using Western numerals (0-9) and zero tracking parameters.
String formatNewsShareText({
  required String title,
  String body = '',
  String? url,
  String path = '/news',
  String origin = kCanonicalOrigin,
  bool english = false,
  int maxBodyChars = 220,
}) {
  final cleanTitle = _toWesternNumerals(title.trim());
  final normalizedBody = _toWesternNumerals(body.trim().replaceAll(RegExp(r'\s+'), ' '));
  final snippet = normalizedBody.isEmpty ? '' : _truncateOnWordBoundary(normalizedBody, maxBodyChars);
  final targetUrl = _resolveShareUrl(url: url, path: path, origin: origin, english: english);
  return [
    if (cleanTitle.isNotEmpty) cleanTitle,
    if (snippet.isNotEmpty) snippet,
    if (targetUrl.isNotEmpty) targetUrl,
  ].join('\n');
}

String _pathWithHighlight(String path, String? highlightId) {
  final id = highlightId?.trim() ?? '';
  if (id.isEmpty) return path;
  final uri = Uri.parse(path.isEmpty ? '/' : (path.startsWith('/') ? path : '/$path'));
  return Uri(path: uri.path, queryParameters: {...uri.queryParameters, 'highlight': id}).toString();
}

String _formatCardShareLines(String title, String a, String b, String location, String targetUrl) {
  final when = [a.trim(), b.trim()].where((s) => s.isNotEmpty).join(' • ');
  return [title.trim(), when, location.trim(), targetUrl].where((s) => s.isNotEmpty).join('\n');
}

/// Formats a schedule/liturgy card share payload with title, day/time, optional
/// location, and canonical URL (`?highlight=<id>` when given).
String formatScheduleShareText({
  required String title, String day = '', String time = '', String location = '',
  String? url, String path = '/mass-schedule', String? highlightId,
  String origin = kCanonicalOrigin, bool english = false,
}) => _formatCardShareLines(
      title, day, time, location,
      _resolveShareUrl(url: url, path: _pathWithHighlight(path, highlightId), origin: origin, english: english),
    );

/// Formats a church event / feast card share payload with title, date/time,
/// optional location, and canonical URL without tracking parameters.
String formatEventShareText({
  required String title, String date = '', String time = '', String location = '',
  String? url, String path = '/', String origin = kCanonicalOrigin, bool english = false,
}) => _formatCardShareLines(title, date, time, location, _resolveShareUrl(url: url, path: path, origin: origin, english: english));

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
