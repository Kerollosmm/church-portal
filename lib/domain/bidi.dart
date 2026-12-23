// Pure-Dart Unicode BiDi isolation helpers shared across domain, public UI,
// and admin UI without pulling deferred modules into main.dart.js (ADR-208).

import 'rules.dart' show normalizeDigits;

final RegExp _bidiControlMarksRe = RegExp(r'[\u200E\u200F\u061C\u202A-\u202E\u2066-\u2069]');
final RegExp _trailingScriptureRange = RegExp(r'([0-9٠-٩۰-۹][0-9٠-٩۰-۹\s:,\-–—./]*)$');
final RegExp _arabicIndicDigitsRe = RegExp(r'[٠-٩۰-۹]');
final RegExp _rangeDashRe = RegExp(r'[\-–—]');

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

/// Formats a numeric/date/time display token with Western ASCII digits (`0–9`)
/// and Unicode Left-to-Right Isolate (`\u2066`…`\u2069`) marks so numerals
/// never reorder inside Arabic RTL text. Display-only — keep [normalizeDigits]
/// for admin/form input normalization.
String formatWesternBidi(String value) => ltrIsolate(normalizeDigits(value));

String _formatBidiScriptureSegment(String segment) {
  final m = _trailingScriptureRange.firstMatch(segment);
  if (m == null) return segment;
  final prefix = segment.substring(0, m.start);
  var range = m.group(1)!;
  // In Unicode UAX #9 (Rule W4/N1), a hyphen between Arabic-Indic digits (AN)
  // resolves to the embedding direction (R inside RTL), flipping `٢٤:٤٢-٤٧` to
  // `٤٧-٢٤:٤٢` in Skwasm. Flanking each dash with LRM (`\u200E`) forces LTR
  // resolution around the dash while keeping Western-digit refs unchanged.
  if (_arabicIndicDigitsRe.hasMatch(range)) {
    range = range.replaceAll(',', '،').replaceAllMapped(_rangeDashRe, (d) => '\u200E${d[0]}\u200E');
  }
  return '$prefix\u2066$range\u2069';
}

/// Isolates the trailing chapter/verse range LTR (`\u2066...\u2069`) in RTL text
/// for each `;`-separated passage segment so `متى 10:24-33`,
/// `1 كورنثوس 12: 1-11`, and multi-passage refs keep book names RTL and
/// numeric ranges LTR.
String formatBidiScriptureRef(String ref, {required bool isRtl}) {
  if (!isRtl || ref.isEmpty) return ref;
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
