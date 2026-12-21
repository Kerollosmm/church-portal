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

final RegExp _explicitTzSuffixRe = RegExp(r'(?:[Zz]|[+-]\d{2}:?\d{2})$');
final RegExp _isoYmdPrefixRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');
final RegExp _cairoDateTimeRe =
    RegExp(r'^([^\sT]+)(?:\s+|T)(\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?$');

bool _isRealYmd(int year, int month, int day) {
  if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) return false;
  final check = DateTime.utc(year, month, day);
  return check.year == year && check.month == month && check.day == day;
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
  if (raw == null) {
    return (instant: null, isPresent: false, isInvalid: false);
  }
  if (raw is DateTime) {
    return (instant: raw.toUtc(), isPresent: true, isInvalid: false);
  }
  if (raw is int) {
    return (
      instant: DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true),
      isPresent: true,
      isInvalid: false,
    );
  }
  if (raw is String) {
    final cleaned = normalizeDigits(stripBidiMarks(raw)).trim();
    if (cleaned.isEmpty) {
      return (instant: null, isPresent: false, isInvalid: false);
    }

    // 1) ISO-8601 with explicit timezone suffix (Z or ±HH:MM / ±HHMM).
    if (_explicitTzSuffixRe.hasMatch(cleaned)) {
      final ymd = _isoYmdPrefixRe.firstMatch(cleaned);
      if (ymd != null &&
          !_isRealYmd(
            int.parse(ymd[1]!),
            int.parse(ymd[2]!),
            int.parse(ymd[3]!),
          )) {
        return (instant: null, isPresent: true, isInvalid: true);
      }
      final parsed = DateTime.tryParse(cleaned);
      if (parsed != null) {
        return (instant: parsed.toUtc(), isPresent: true, isInvalid: false);
      }
      return (instant: null, isPresent: true, isInvalid: true);
    }

    // 2) Cairo wall-clock date + time (space or T separator).
    if (_cairoDateTimeRe.firstMatch(cleaned) case final m?) {
      final d = parseArabicFlexibleDate(m[1]!);
      if (d == null) {
        return (instant: null, isPresent: true, isInvalid: true);
      }
      final hour = int.parse(m[2]!);
      final minute = int.parse(m[3]!);
      final second = m[4] == null ? 0 : int.parse(m[4]!);
      if (hour > 23 || minute > 59 || second > 59) {
        return (instant: null, isPresent: true, isInvalid: true);
      }
      final instant = CairoTime.at(d.year, d.month, d.day, hour * 60 + minute)
          .add(Duration(seconds: second))
          .toUtc();
      return (instant: instant, isPresent: true, isInvalid: false);
    }

    // 3) Date-only in Cairo time (start of day for startsAt, 23:59:59 for endsAt).
    final dateOnly = parseArabicFlexibleDate(cleaned);
    if (dateOnly != null) {
      final instant = endOfDay
          ? CairoTime.at(dateOnly.year, dateOnly.month, dateOnly.day, 23 * 60 + 59)
              .add(const Duration(seconds: 59))
              .toUtc()
          : CairoTime.at(dateOnly.year, dateOnly.month, dateOnly.day).toUtc();
      return (instant: instant, isPresent: true, isInvalid: false);
    }

    return (instant: null, isPresent: true, isInvalid: true);
  }

  // Duck-typed Firestore Timestamp without importing cloud_firestore.
  try {
    final dynamic d = (raw as dynamic).toDate();
    if (d is DateTime) {
      return (instant: d.toUtc(), isPresent: true, isInvalid: false);
    }
  } catch (_) {}

  return (instant: null, isPresent: true, isInvalid: true);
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
/// A non-empty unparseable [endsAt] (or [invalidEndsAt] == true) is never
/// silently treated as active/unbounded; it resolves to
/// [AlertScheduleStatus.expired] (unless already [AlertScheduleStatus.hidden]).
AlertScheduleStatus resolveAlertScheduleStatus({
  required bool active,
  required bool visible,
  Object? startsAt,
  Object? endsAt,
  bool invalidEndsAt = false,
  DateTime? now,
}) {
  if (!active || !visible) return AlertScheduleStatus.hidden;
  final current = (now ?? CairoTime.now()).toUtc();
  if (isAlertEndsAtExpired(endsAt, now: current, invalidEndsAt: invalidEndsAt)) {
    return AlertScheduleStatus.expired;
  }
  if (isAlertStartsAtScheduled(startsAt, now: current)) {
    return AlertScheduleStatus.scheduled;
  }
  return AlertScheduleStatus.live;
}
