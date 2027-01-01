// Pure-Dart Unicode BiDi isolation helpers shared across domain, public UI,
// and admin UI without pulling deferred modules into main.dart.js (ADR-208).

import 'rules.dart' show normalizeDigits;

final RegExp _bidiControlMarksRe = RegExp(r'[\u200E\u200F\u061C\u202A-\u202E\u2066-\u2069]');
final RegExp _trailingScriptureRange = RegExp(r'([0-9٠-٩۰-۹][0-9٠-٩۰-۹\s:,\-–—./]*)$');

/// Strips invisible Unicode BiDi control marks (e.g. LRM/RLM/ALM/isolates
/// commonly pasted from WhatsApp or RTL text fields).
String stripBidiMarks(String input) => input.replaceAll(_bidiControlMarksRe, '');

/// Wraps inline LTR technical tokens (such as phone numbers, URLs, timestamps,
/// emails, bank accounts, or paths) in Unicode Left-to-Right Isolate
/// (`\u2066`…`\u2069`) marks so leading `+` signs, colons, hyphens, and digit
/// groups never reorder inside Arabic RTL text (ADR-185, ADR-208).
String ltrIsolate(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('\u2066') && trimmed.endsWith('\u2069')) return trimmed;
  return '\u2066$trimmed\u2069';
}

/// Wraps a non-empty value in Unicode First-Strong Isolate (`\u2068`…`\u2069`)
/// marks idempotently so pure-Arabic, pure-LTR (English, URLs, emails, phone
/// numbers, 12-hour times), and mixed value pairs each resolve their own base
/// direction without reordering surrounding diff arrows (`←` / `→`).
String firstStrongIsolate(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('\u2068') && trimmed.endsWith('\u2069')) return trimmed;
  return '\u2068$trimmed\u2069';
}

/// Formats a numeric/date/time display token with Western ASCII digits (`0–9`)
/// and Unicode Left-to-Right Isolate (`\u2066`…`\u2069`) marks so numerals
/// never reorder inside Arabic RTL text. Display-only — keep [normalizeDigits]
/// for admin/form input normalization.
String formatWesternBidi(String value) => ltrIsolate(normalizeDigits(value));

String _formatBidiScriptureSegment(String segment) {
  final normalized = normalizeDigits(segment);
  final m = _trailingScriptureRange.firstMatch(normalized);
  if (m == null) return normalized;
  final prefix = normalized.substring(0, m.start);
  final range = m.group(1)!;
  return '$prefix\u2066$range\u2069';
}

/// Isolates the trailing chapter/verse range LTR (`\u2066...\u2069`) in RTL text
/// for each `;`-separated passage segment so `متى 10:24-33`,
/// `1 كورنثوس 12: 1-11`, and multi-passage refs keep book names RTL and
/// numeric ranges LTR using Western digits.
String formatBidiScriptureRef(String ref, {required bool isRtl}) {
  if (ref.isEmpty) return ref;
  if (!isRtl) return normalizeDigits(ref);
  if (!ref.contains(';')) return _formatBidiScriptureSegment(ref);
  return ref
      .split(';')
      .map((segment) => _formatBidiScriptureSegment(segment.trim()))
      .where((segment) => segment.isNotEmpty)
      .join('; ');
}

/// Matches either an already-isolated LRI/PDI span (left untouched) or a
/// phone number (7+ digits, optionally starting with `+` and separated by
/// spaces or hyphens, in ASCII or Arabic-Indic digits).
final RegExp _embeddedPhoneRe = RegExp(
  r'(\u2066[^\u2069]*\u2069)|(?<![0-9٠-٩۰-۹])(\+?[0-9٠-٩۰-۹](?:[ \-]?[0-9٠-٩۰-۹]){6,14})(?![0-9٠-٩۰-۹])',
);

/// Wraps phone numbers embedded inside RTL prose in Unicode Left-to-Right
/// Isolate (`\u2066`…`\u2069`) marks so numbers such as `035368888`,
/// `012 3456 7890`, or `+20 3 536 8888` render left-to-right inside Arabic
/// notices and descriptions without flipping digit groups or `+` signs.
String isolatePhoneNumbersInText(String text, {required bool isRtl}) {
  if (!isRtl || text.isEmpty) return text;
  return text.replaceAllMapped(_embeddedPhoneRe, (m) {
    final alreadyIsolated = m.group(1);
    if (alreadyIsolated != null) return alreadyIsolated;
    return '\u2066${m.group(2)!}\u2069';
  });
}

const _bidiDigits = '0-9٠-٩۰-۹';
const _notEmailAhead = r'(?!\S*@\S+\.\S)';
const _bidiPhonePattern = '\\+?[$_bidiDigits](?:(?:[ ]$_notEmailAhead|\\-)?[$_bidiDigits]){6,14}';
const _bidiNumeralToken =
    '[$_bidiDigits]+(?:[:/\\-–—.,][$_bidiDigits]+)*%?'
    '(?:[ ]+[\\-–—][ ]+$_notEmailAhead[$_bidiDigits]+(?:[:/\\-–—.,][$_bidiDigits]+)*%?)*';

final RegExp _embeddedProseNumeralRe = RegExp(
  r'(\u2066[^\u2069]*\u2069|https?://\S+|www\.\S+|\S+@\S+\.\S+)'
  '|('
  '(?<![$_bidiDigits])$_bidiPhonePattern'
  '(?=[ ]*[/,][ ]*$_bidiPhonePattern(?![$_bidiDigits%]|[.:\\-–—][$_bidiDigits])'
  '|(?![$_bidiDigits%]|[.,:/\\-–—][$_bidiDigits]))'
  '|$_bidiNumeralToken'
  ')',
  caseSensitive: false,
);

/// Standardizes embedded numerals, phone numbers, percentages, and spaced or
/// compact numeric ranges in RTL prose to Western ASCII digits (`0–9`) wrapped
/// in Unicode Left-to-Right Isolate (`\u2066`…`\u2069`) marks while keeping
/// surrounding Arabic prose RTL and leaving URLs, emails, and already-isolated
/// spans intact.
String isolateWesternNumeralsInText(String text, {required bool isRtl}) {
  if (!isRtl || text.isEmpty) return text;
  return text.replaceAllMapped(_embeddedProseNumeralRe, (m) {
    final passthrough = m.group(1);
    if (passthrough != null) return passthrough;
    return formatWesternBidi(m.group(2)!);
  });
}
