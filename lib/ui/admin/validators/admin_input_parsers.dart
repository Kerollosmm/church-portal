// Pure scalar input parsers, validators, and pickers formatting for admin forms.
import '../../../domain/bidi.dart' show stripBidiMarks;
import '../../../domain/cairo_time.dart';
import '../../../domain/custom_content.dart' show canonicalRoute;
import '../../../domain/date_input.dart' show parseArabicFlexibleDate;
import '../../../domain/rules.dart' show normalizeDigits;

final _urlBadCharRe = RegExp(r'[\s\\]');
final _urlSchemePrefixRe = RegExp(r'^[^/?#]*:');
final _urlHostPortPrefixRe = RegExp(r'^[^/:?#]+\.[A-Za-z0-9-]+:\d+(?:[/?#]|$)');

final timeRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
final dateTimeRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})$');
final dateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final _looseDateRe = RegExp(r'^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?$');
final _flexibleDateTimeSplitRe = RegExp(r'^([^\sT]+)(?:\s+|T)([^\s]+)$');
final _fieldTimeRe = RegExp(r'^(\d{1,2}):(\d{2})$');
final _phoneSepRe = RegExp(r'[\s\-().\u2010-\u2015\u2212]');
final _phoneRe = RegExp(r'^\+?[0-9]{5,15}$');

String _cleanTemporalInput(String raw) => normalizeDigits(stripBidiMarks(raw)).trim();

/// Normalizes a decimal string by stripping invisible BiDi marks, converting
/// Arabic-Indic and Persian digits, and mapping Arabic decimal separator `٫`
/// (U+066B) and comma `,` to `.`.
String normalizeDecimalInput(String raw) =>
    normalizeDigits(stripBidiMarks(raw)).trim().replaceAll('٫', '.').replaceAll(',', '.');

/// Strips invisible BiDi marks, trims whitespace, and prepends `https://` when
/// a non-empty input does not start with `/` and has no explicit scheme (no `:`
/// before the first `/`, `?`, or `#`).
String normalizeUrlInput(String raw) {
  final cleaned = stripBidiMarks(raw).trim();
  if (cleaned.isEmpty ||
      cleaned.startsWith('/') ||
      (_urlSchemePrefixRe.hasMatch(cleaned) && !_urlHostPortPrefixRe.hasMatch(cleaned))) {
    return cleaned;
  }
  return 'https://$cleaned';
}

/// Real calendar date (rejects e.g. 2027-02-30, which would otherwise roll over).
bool isCalendarDate(int y, int m, int d) {
  if (m < 1 || m > 12) return false;
  if (d < 1) return false;
  final dt = DateTime.utc(y, m, d);
  return (dt.year, dt.month, dt.day) == (y, m, d);
}

/// Parses a flexible date-time string (`d/M/yyyy`, `d-M-yyyy`, `yyyy/M/d`,
/// `yyyy-M-d` followed by space or `T` and an explicit `HH:mm` time, with
/// Arabic-Indic digits and Unicode bidi marks normalized). Returns `null` for
/// date-only strings or invalid dates/times (e.g. `24:00`).
(int, int, int, int, int)? parseFlexibleDateTime(String raw) {
  final cleaned = _cleanTemporalInput(raw);
  final m = _flexibleDateTimeSplitRe.firstMatch(cleaned);
  if (m == null) return null;
  final d = parseArabicFlexibleDate(m[1]!);
  if (d == null) return null;
  final t = parseFieldTime(m[2]!);
  if (t == null) return null;
  return (d.year, d.month, d.day, t.$1, t.$2);
}

bool isValidDate(String v) => parseArabicFlexibleDate(v) != null;

bool isValidDateTime(String v) => parseFlexibleDateTime(v) != null;

/// Picker output (ADR-049): the admin picks on a 12-hour AM/PM picker, but
/// the time is stored as strictly zero-padded 24-hour "HH:mm" (00:00 …
/// 23:59). Out-of-range parts are clamped, never wrapped.
String formatPickedTime(int hour, int minute) =>
    '${two(hour.clamp(0, 23))}:${two(minute.clamp(0, 59))}';

/// Picker output (ADR-049): a calendar date as strictly "YYYY-MM-DD".
String formatPickedDate(int year, int month, int day) =>
    '${year.toString().padLeft(4, '0')}-${two(month)}-${two(day)}';

/// Formats wall-clock [dt] fields verbatim for a date-and-time input:
/// `"YYYY-MM-DD HH:mm"` (unlike [fmtDateTime], this does not convert an
/// instant from UTC to Cairo; callers pass Cairo wall-clock components).
String formatPickedDateTime(DateTime dt) =>
    '${formatPickedDate(dt.year, dt.month, dt.day)} ${formatPickedTime(dt.hour, dt.minute)}';

/// The time already in a field, for prefilling the picker: "HH:mm", also a
/// legacy unpadded "9:00" (Arabic-Indic digits and bidi marks too); null when
/// blank or not a time.
(int, int)? parseFieldTime(String raw) {
  final m = _fieldTimeRe.firstMatch(_cleanTemporalInput(raw));
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  return h <= 23 && min <= 59 ? (h, min) : null;
}

/// The date (and time) already in a date / date-time field, for prefilling
/// the pickers; null when blank or invalid.
(int, int, int, int, int)? parseFieldDateTime(String raw) {
  final dt = parseFlexibleDateTime(raw);
  if (dt != null) return dt;
  final d = parseArabicFlexibleDate(raw);
  if (d != null) return (d.year, d.month, d.day, 0, 0);
  return null;
}

/// YYYY, YYYY-MM or YYYY-MM-DD (accepts Arabic-Indic digits and strips bidi marks).
bool isValidLooseDate(String v) {
  final norm = _cleanTemporalInput(v);
  final m = _looseDateRe.firstMatch(norm);
  if (m == null) return false;
  final y = int.parse(m[1]!);
  if (m[2] == null) return y >= 1000;
  final mo = int.parse(m[2]!);
  if (m[3] == null) return mo >= 1 && mo <= 12;
  return isCalendarDate(y, mo, int.parse(m[3]!));
}

/// Days in Gregorian calendar [month] (1–12) of [year].
int daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;

/// Parses a `looseDate` string (`YYYY`, `YYYY-MM`, or `YYYY-MM-DD`, including
/// Arabic-Indic digits and bidi marks) into parts; returns null when blank or invalid.
({int year, int? month, int? day})? parseLooseDate(String raw) {
  final v = _cleanTemporalInput(raw);
  if (!isValidLooseDate(v)) return null;
  final m = _looseDateRe.firstMatch(v)!;
  return (
    year: int.parse(m[1]!),
    month: m[2] == null ? null : int.parse(m[2]!),
    day: m[3] == null ? null : int.parse(m[3]!),
  );
}

/// Formats `YYYY`, `YYYY-MM`, or `YYYY-MM-DD` from [looseDate] picker parts.
String formatLooseDateValue(int year, [int? month, int? day]) {
  final y = year.clamp(1000, 9999).toString().padLeft(4, '0');
  if (month == null) return y;
  final m = month.clamp(1, 12);
  if (day == null) return '$y-${two(m)}';
  final d = day.clamp(1, daysInMonth(year.clamp(1000, 9999), m));
  return '$y-${two(m)}-${two(d)}';
}

/// http(s) URL with a host (bare hostnames normalize to `https://`); with
/// [allowPath] also an in-app path like /about. When [publicRouteOnly] is true,
/// in-app paths must also match [canonicalRoute] (including `/news`). Relative
/// non-public paths such as `/app/*.apk` stay valid when [publicRouteOnly] is
/// false. When [httpsOnly] is true, explicit `http://` links are rejected.
bool isValidUrl(
  String v, {
  bool allowPath = false,
  bool publicRouteOnly = false,
  bool httpsOnly = false,
}) {
  final norm = normalizeUrlInput(v);
  if (norm.isEmpty || _urlBadCharRe.hasMatch(norm)) return false;
  if (allowPath && norm.startsWith('/')) {
    if (norm.startsWith('//')) return false;
    return !publicRouteOnly || canonicalRoute(norm) != null;
  }
  final u = Uri.tryParse(norm);
  if (u == null ||
      !u.host.contains('.') ||
      u.host.startsWith('.') ||
      u.host.endsWith('.') ||
      u.host.contains('..')) {
    return false;
  }
  return httpsOnly ? u.scheme == 'https' : (u.scheme == 'https' || u.scheme == 'http');
}

/// Phone stored as typed digits ("03 536 8888" / "+20 100 …" / Arabic digits ok).
String normalizePhoneInput(String v) => normalizeDigits(stripBidiMarks(v)).replaceAll(_phoneSepRe, '');

bool isValidPhone(String v) => _phoneRe.hasMatch(normalizePhoneInput(v));

String two(int n) => n.toString().padLeft(2, '0');

String fmtDateTime(DateTime v) {
  final c = CairoTime.fromInstant(v);
  return '${c.year}-${two(c.month)}-${two(c.day)} ${two(c.hour)}:${two(c.minute)}';
}

String fmtDate(DateTime v) {
  final c = CairoTime.calendarDate(v);
  return '${c.year}-${two(c.month)}-${two(c.day)}';
}
