// Pure-Dart Cairo-time schedule parsing and status evaluation for alerts.
// Zero Flutter, Firebase, or /admin imports so domain models, public filters,
// and admin UI share the exact same schedule rules.

import 'bidi.dart' show stripBidiMarks;
import 'cairo_time.dart';
import 'date_input.dart' show parseArabicFlexibleDate;
import 'rules.dart' show normalizeDigits;

/// Schedule-aware visibility state of an alert evaluated in Cairo time.
enum AlertScheduleStatus { live, scheduled, expired, hidden }

/// Parsed result for a raw alert `startsAt` / `endsAt` boundary value.
///
/// - Empty / `null` input -> `isPresent: false, isInvalid: false, instant: null`.
/// - Valid input -> `isPresent: true, isInvalid: false, instant: <UTC DateTime>`.
/// - Non-empty unparseable input -> `isPresent: true, isInvalid: true, instant: null`.
typedef ParsedAlertScheduleBoundary = ({
  DateTime? instant,
  bool isPresent,
  bool isInvalid,
});

/// Immutable schedule window inputs for evaluating an alert's visibility status.
typedef AlertScheduleWindow = ({
  Object? startsAt,
  Object? endsAt,
  bool invalidEndsAt,
});

const ParsedAlertScheduleBoundary _absentBoundary = (
  instant: null,
  isPresent: false,
  isInvalid: false,
);

const ParsedAlertScheduleBoundary _invalidBoundary = (
  instant: null,
  isPresent: true,
  isInvalid: true,
);

final RegExp _explicitTzSuffixRe = RegExp(r'(?:[Zz]|[+-]\d{2}:?\d{2})$');
final RegExp _isoYmdPrefixRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');
final RegExp _cairoDateTimeRe =
    RegExp(r'^([^\sT]+)(?:\s+|T)(\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?$');

ParsedAlertScheduleBoundary _validBoundary(DateTime instant) => (
      instant: instant.toUtc(),
      isPresent: true,
      isInvalid: false,
    );

bool _inRange(int value, int min, int max) => value >= min && value <= max;

bool _isRealYmd(int year, int month, int day) {
  if (year < 1) return false;
  if (!_inRange(month, 1, 12)) return false;
  if (!_inRange(day, 1, 31)) return false;
  final check = DateTime.utc(year, month, day);
  return (check.year, check.month, check.day) == (year, month, day);
}

bool _isValidHms(int hour, int minute, int second) {
  if (hour > 23) return false;
  if (minute > 59) return false;
  return second <= 59;
}

bool _hasInvalidIsoYmdPrefix(String cleaned) {
  final ymd = _isoYmdPrefixRe.firstMatch(cleaned);
  if (ymd == null) return false;
  return !_isRealYmd(
    int.parse(ymd[1]!),
    int.parse(ymd[2]!),
    int.parse(ymd[3]!),
  );
}

ParsedAlertScheduleBoundary _parseExplicitTzIso(String cleaned) {
  if (_hasInvalidIsoYmdPrefix(cleaned)) return _invalidBoundary;
  final parsed = DateTime.tryParse(cleaned);
  return parsed == null ? _invalidBoundary : _validBoundary(parsed);
}

ParsedAlertScheduleBoundary _parseCairoDateTime(RegExpMatch m) {
  final d = parseArabicFlexibleDate(m[1]!);
  if (d == null) return _invalidBoundary;
  final hour = int.parse(m[2]!);
  final minute = int.parse(m[3]!);
  final second = m[4] == null ? 0 : int.parse(m[4]!);
  if (!_isValidHms(hour, minute, second)) return _invalidBoundary;
  final instant = CairoTime.at(d.year, d.month, d.day, hour * 60 + minute)
      .add(Duration(seconds: second));
  return _validBoundary(instant);
}

ParsedAlertScheduleBoundary _parseCairoDateOnly(
  String cleaned, {
  required bool endOfDay,
}) {
  final dateOnly = parseArabicFlexibleDate(cleaned);
  if (dateOnly == null) return _invalidBoundary;
  final instant = endOfDay
      ? CairoTime.at(dateOnly.year, dateOnly.month, dateOnly.day, 23 * 60 + 59)
          .add(const Duration(seconds: 59))
      : CairoTime.at(dateOnly.year, dateOnly.month, dateOnly.day);
  return _validBoundary(instant);
}

ParsedAlertScheduleBoundary _parseStringBoundary(
  String raw, {
  required bool endOfDay,
}) {
  final cleaned = normalizeDigits(stripBidiMarks(raw)).trim();
  if (cleaned.isEmpty) return _absentBoundary;
  if (_explicitTzSuffixRe.hasMatch(cleaned)) {
    return _parseExplicitTzIso(cleaned);
  }
  final dateTimeMatch = _cairoDateTimeRe.firstMatch(cleaned);
  if (dateTimeMatch != null) return _parseCairoDateTime(dateTimeMatch);
  return _parseCairoDateOnly(cleaned, endOfDay: endOfDay);
}

DateTime? _tryExtractTimestampDate(Object raw) {
  try {
    final dynamic d = (raw as dynamic).toDate();
    return d is DateTime ? d : null;
  } catch (_) {
    return null;
  }
}

/// Parses an alert `startsAt` / `endsAt` value into a UTC instant via
/// Africa/Cairo wall-clock semantics (minute precision, not date-only).
///
/// Supported inputs:
/// - `null` or blank `String` -> not present (`instant: null`, `isInvalid: false`).
/// - `DateTime` (including `TZDateTime`) -> converted via `.toUtc()`.
/// - Firestore `Timestamp` (duck-typed `.toDate()` without importing
///   `cloud_firestore`) -> converted via `.toUtc()`.
/// - `int` epoch milliseconds -> UTC `DateTime`.
/// - `String` with Arabic-Indic / Persian digits and Unicode bidi marks
///   normalized:
///   - ISO-8601 with explicit `Z` or `±HH:MM` offset
///   - Space or `T` separated date-time (`YYYY-MM-DD HH:mm[:ss]`,
///     `YYYY-MM-DDTHH:mm[:ss]`, `D/M/YYYY HH:mm`, etc.) interpreted as
///     Africa/Cairo wall-clock time
///   - Date-only (`YYYY-MM-DD`, `D/M/YYYY`, etc.) interpreted in Cairo time
///     as `00:00:00` (or `23:59:59` when [endOfDay] is true)
/// - Any other non-empty / unparseable value -> `isInvalid: true`.
ParsedAlertScheduleBoundary parseAlertScheduleBoundary(
  Object? raw, {
  bool endOfDay = false,
}) {
  if (raw == null) return _absentBoundary;
  if (raw is DateTime) return _validBoundary(raw);
  if (raw is int) {
    return _validBoundary(DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true));
  }
  if (raw is String) return _parseStringBoundary(raw, endOfDay: endOfDay);
  final tsDate = _tryExtractTimestampDate(raw);
  return tsDate == null ? _invalidBoundary : _validBoundary(tsDate);
}

/// Parses an alert `startsAt` / `endsAt` input into a UTC instant via Cairo
/// wall-clock semantics, or `null` if blank or unparseable.
DateTime? parseAlertScheduleInstant(Object? raw, {bool endOfDay = false}) =>
    parseAlertScheduleBoundary(raw, endOfDay: endOfDay).instant;

/// Whether a raw `endsAt` value is expired (or non-empty unparseable) relative
/// to [now] in Cairo time at minute/instant precision.
bool isAlertEndsAtExpired(
  Object? endsAt, {
  DateTime? now,
  bool invalidEndsAt = false,
}) {
  if (invalidEndsAt) return true;
  final parsed = parseAlertScheduleBoundary(endsAt, endOfDay: true);
  if (parsed.isInvalid) return true;
  if (parsed.instant == null) return false;
  final current = (now ?? CairoTime.now()).toUtc();
  return current.isAfter(parsed.instant!);
}

/// Whether a raw `startsAt` value is in the future relative to [now] in Cairo
/// time at minute/instant precision.
bool isAlertStartsAtScheduled(Object? startsAt, {DateTime? now}) {
  final parsed = parseAlertScheduleBoundary(startsAt);
  if (parsed.instant == null) return false;
  final current = (now ?? CairoTime.now()).toUtc();
  return current.isBefore(parsed.instant!);
}

/// Evaluates whether an alert is `live`, `scheduled`, `expired`, or `hidden`
/// at [now] (defaulting to [CairoTime.now]) at minute/instant precision.
///
/// A non-empty unparseable `window.endsAt` (or `window.invalidEndsAt == true`)
/// is never silently treated as active/unbounded; it resolves to
/// [AlertScheduleStatus.expired] (unless already [AlertScheduleStatus.hidden]).
AlertScheduleStatus evaluateAlertScheduleStatus({
  required bool active,
  required bool visible,
  AlertScheduleWindow window = const (
    startsAt: null,
    endsAt: null,
    invalidEndsAt: false,
  ),
  DateTime? now,
}) {
  if (!active || !visible) return AlertScheduleStatus.hidden;
  final current = (now ?? CairoTime.now()).toUtc();
  if (isAlertEndsAtExpired(
    window.endsAt,
    now: current,
    invalidEndsAt: window.invalidEndsAt,
  )) {
    return AlertScheduleStatus.expired;
  }
  if (isAlertStartsAtScheduled(window.startsAt, now: current)) {
    return AlertScheduleStatus.scheduled;
  }
  return AlertScheduleStatus.live;
}
