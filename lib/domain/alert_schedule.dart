// Pure-Dart Cairo-time schedule parsing and status evaluation for alerts.
// Zero Flutter, Firebase, or /admin imports so domain models, public filters,
// and admin UI share the exact same schedule rules.

import 'bidi.dart' show stripBidiMarks;
import 'cairo_time.dart';
import 'date_input.dart' show parseArabicFlexibleDate;
import 'rules.dart' show normalizeDigits;

/// Schedule-aware visibility state of an alert evaluated in Cairo time.
enum AlertScheduleStatus { live, scheduled, expired, hidden }

/// Visibility gate of an alert independent of its schedule window.
enum AlertVisibilityGate { published, hidden }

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

enum _BoundaryEdge { start, end }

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

bool _isRealIsoYmd(RegExpMatch ymd) {
  final year = int.parse(ymd[1]!);
  final month = int.parse(ymd[2]!);
  final day = int.parse(ymd[3]!);
  if (year < 1) return false;
  if (month < 1) return false;
  if (month > 12) return false;
  if (day < 1) return false;
  if (day > 31) return false;
  final check = DateTime.utc(year, month, day);
  return (check.year, check.month, check.day) == (year, month, day);
}

DateTime? _buildCairoDateTime(DateTime date, RegExpMatch m) {
  final hour = int.parse(m[2]!);
  final minute = int.parse(m[3]!);
  final second = m[4] == null ? 0 : int.parse(m[4]!);
  if (hour > 23) return null;
  if (minute > 59) return null;
  if (second > 59) return null;
  return CairoTime.at(date.year, date.month, date.day, hour * 60 + minute)
      .add(Duration(seconds: second));
}

ParsedAlertScheduleBoundary _parseCairoDateTime(RegExpMatch m) {
  final date = parseArabicFlexibleDate(m[1]!);
  if (date == null) return _invalidBoundary;
  final instant = _buildCairoDateTime(date, m);
  return instant == null ? _invalidBoundary : _validBoundary(instant);
}

class _BoundaryStringParser {
  final String _cleaned;
  final _BoundaryEdge _edge;

  _BoundaryStringParser(String raw, this._edge)
      : _cleaned = normalizeDigits(stripBidiMarks(raw)).trim();

  ParsedAlertScheduleBoundary parse() {
    if (_cleaned.isEmpty) return _absentBoundary;
    if (_explicitTzSuffixRe.hasMatch(_cleaned)) {
      return _parseExplicitTzIso();
    }
    final dateTimeMatch = _cairoDateTimeRe.firstMatch(_cleaned);
    if (dateTimeMatch != null) return _parseCairoDateTime(dateTimeMatch);
    return _parseCairoDateOnly();
  }

  bool _hasInvalidIsoYmdPrefix() {
    final ymd = _isoYmdPrefixRe.firstMatch(_cleaned);
    if (ymd == null) return false;
    return !_isRealIsoYmd(ymd);
  }

  ParsedAlertScheduleBoundary _parseExplicitTzIso() {
    if (_hasInvalidIsoYmdPrefix()) return _invalidBoundary;
    final parsed = DateTime.tryParse(_cleaned);
    return parsed == null ? _invalidBoundary : _validBoundary(parsed);
  }

  ParsedAlertScheduleBoundary _parseCairoDateOnly() {
    final dateOnly = parseArabicFlexibleDate(_cleaned);
    if (dateOnly == null) return _invalidBoundary;
    final instant = _edge == _BoundaryEdge.end
        ? CairoTime.at(dateOnly.year, dateOnly.month, dateOnly.day, 23 * 60 + 59)
            .add(const Duration(seconds: 59))
        : CairoTime.at(dateOnly.year, dateOnly.month, dateOnly.day);
    return _validBoundary(instant);
  }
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
  if (raw is String) {
    final edge = endOfDay ? _BoundaryEdge.end : _BoundaryEdge.start;
    return _BoundaryStringParser(raw, edge).parse();
  }
  final tsDate = _tryExtractTimestampDate(raw);
  return tsDate == null ? _invalidBoundary : _validBoundary(tsDate);
}

/// Parses an alert `startsAt` / `endsAt` input into a UTC instant via Cairo
/// wall-clock semantics, or `null` if blank or unparseable.
DateTime? parseAlertScheduleInstant(Object? raw, {bool endOfDay = false}) =>
    parseAlertScheduleBoundary(raw, endOfDay: endOfDay).instant;

/// Whether a raw `endsAt` value is expired (or non-empty unparseable) relative
/// to [now] in Cairo time at minute/instant precision.
bool isAlertEndsAtExpired(Object? endsAt, {DateTime? now}) {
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
  required AlertVisibilityGate visibility,
  AlertScheduleWindow window = const (
    startsAt: null,
    endsAt: null,
    invalidEndsAt: false,
  ),
  DateTime? now,
}) {
  if (visibility == AlertVisibilityGate.hidden) {
    return AlertScheduleStatus.hidden;
  }
  if (window.invalidEndsAt) return AlertScheduleStatus.expired;
  final current = (now ?? CairoTime.now()).toUtc();
  if (isAlertEndsAtExpired(window.endsAt, now: current)) {
    return AlertScheduleStatus.expired;
  }
  if (isAlertStartsAtScheduled(window.startsAt, now: current)) {
    return AlertScheduleStatus.scheduled;
  }
  return AlertScheduleStatus.live;
}
