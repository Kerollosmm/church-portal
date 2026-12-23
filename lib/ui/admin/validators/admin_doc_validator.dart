// Document-level cross-field validation and season overlap checks for admin saves.
import '../../../data/admin_repository.dart' show AdminDoc;
import '../../../domain/assistant_settings.dart' show AssistantLimits;
import '../../../domain/bidi.dart' show stripBidiMarks;
import '../../../domain/cairo_time.dart';
import '../../../domain/rules.dart' show normalizeDigits;
import '../../../domain/donations.dart' show validateDonationMethods;
import '../../../domain/models.dart' show Season, isSoftDeleted, parseDate;
import 'admin_block_validators.dart';
import 'admin_field_validators.dart';
import 'admin_input_parsers.dart';
import '../admin_schema.dart';

/// Cross-field checks for a collected document: error key or null.
String? validateDocument(
  CollectionDef? def,
  Map<String, dynamic> data, {
  List<AdminDoc> existingDocs = const [],
  String? docId,
  List<Season> seasons = const [],
  bool checkOwnerQuotas = true,
}) {
  final anyOfErr = _validateRequiredAnyOf(def, data);
  if (anyOfErr != null) return anyOfErr;
  final liturgyErr = _validateLiturgyDocument(def, data, seasons);
  if (liturgyErr != null) return liturgyErr;
  final timeErr = _validateTimeOrder(def, data);
  if (timeErr != null) return timeErr;
  final startsAt = parseDate(data['startsAt']);
  final endsAt = parseDate(data['endsAt']);
  final dateOrderErr = _validateDateOrder(data, startsAt, endsAt);
  if (dateOrderErr != null) return dateOrderErr;
  final seasonErr = def?.name == 'seasons'
      ? _validateSeasonDocument(data, startsAt, endsAt, existingDocs, docId)
      : null;
  if (seasonErr != null) return seasonErr;
  final leadErr = _validateReminderDefaultLead(data);
  if (leadErr != null) return leadErr;
  final quotaErr = _validateAssistantQuotas(data, checkOwnerQuotas: checkOwnerQuotas);
  if (quotaErr != null) return quotaErr;
  final blockErr = validatePageBlocks(data['blocks']);
  if (blockErr != null) return blockErr;
  if (def?.name == 'donations') {
    final methodErr = validateDonationMethods(data['methods']);
    if (methodErr != null) return methodErr;
  }
  // A cover image with a bad link blocks the save (old docs may carry one);
  // it is never dropped silently.
  return invalidImageUrl(data['image']) != null ? 'invalidCoverImage' : null;
}

String? _validateAssistantQuotas(Map<String, dynamic> data, {required bool checkOwnerQuotas}) {
  if (!checkOwnerQuotas) return null;
  final season = data['perDaySeason'];
  if (season is! int) return null;
  final daily = data['perDay'] is int ? data['perDay'] as int : AssistantLimits.perDayDefault;
  return season <= daily ? 'assistantSeasonQuotaMustExceedDaily' : null;
}

String? _validateLiturgyDocument(CollectionDef? def, Map<String, dynamic> data, List<Season> seasons) {
  if (def?.name != 'liturgies') return null;
  if (!_isBlankValue(data['weekday']) && !_isBlankValue(data['date'])) {
    return 'weekdayAndDateConflict';
  }
  return _validateDatedSeasonalLiturgyWindow(data, seasons);
}

String? _validateDatedSeasonalLiturgyWindow(Map<String, dynamic> data, List<Season> seasons) {
  final key = _nonEmptyString(data['seasonKey'])?.trim() ?? '';
  if (key.isEmpty) return null;
  final date = parseDate(data['date']);
  if (date == null) return null;
  final matching = [for (final s in seasons) if (s.key == key) s];
  if (matching.isEmpty || matching.any((s) => s.startsAt == null || s.endsAt == null)) {
    return null;
  }
  return matching.any((s) => _datedLiturgyFitsBoundedSeason(data, date, s))
      ? null
      : 'seasonalLiturgyOutsideWindow';
}

bool _datedLiturgyFitsBoundedSeason(Map<String, dynamic> data, DateTime date, Season season) {
  final cal = CairoTime.calendarDate(date);
  final endCairo = CairoTime.fromInstant(season.endsAt!);
  final effectiveEnd = (endCairo.hour == 0 && endCairo.minute == 0 && endCairo.second == 0 && endCairo.millisecond == 0)
      ? CairoTime.at(endCairo.year, endCairo.month, endCairo.day + 1)
      : season.endsAt!;
  final st = parseFieldTime(_nonEmptyString(data['start']) ?? '');
  if (st != null) {
    final startInstant = CairoTime.at(cal.year, cal.month, cal.day, st.$1 * 60 + st.$2);
    return !startInstant.isBefore(season.startsAt!) && startInstant.isBefore(effectiveEnd);
  }
  final dayStart = CairoTime.at(cal.year, cal.month, cal.day);
  final dayEnd = CairoTime.at(cal.year, cal.month, cal.day + 1);
  return season.startsAt!.isBefore(dayEnd) && effectiveEnd.isAfter(dayStart);
}

String? _validateRequiredAnyOf(CollectionDef? def, Map<String, dynamic> data) {
  final keys = def?.requireAnyOf;
  if (keys == null || keys.isEmpty) return null;
  return keys.every((k) => _isBlankValue(data[k])) ? 'needWeekdayOrDate' : null;
}

bool _isBlankValue(Object? value) => value == null || value == '';

String? _nonEmptyString(Object? value) => value is String && value.isNotEmpty ? value : null;

String? _validateTimeOrder(CollectionDef? def, Map<String, dynamic> data) {
  final start = _nonEmptyString(data['start']);
  final end = _nonEmptyString(data['end']);
  if (start == null || end == null) return null;
  final st = parseFieldTime(start);
  final et = parseFieldTime(end);
  final diff = (st != null && et != null) ? (et.$1 * 60 + et.$2) - (st.$1 * 60 + st.$2) : end.compareTo(start);
  if (def?.name == 'liturgies') {
    // Liturgies may cross midnight (end < start), e.g. midnight praise;
    // identical start and end times are invalid zero-duration entries.
    return diff == 0 ? 'endSameAsStart' : null;
  }
  return diff <= 0 ? 'endBeforeStart' : null;
}

String? _validateDateOrder(
  Map<String, dynamic> data,
  DateTime? startsAt,
  DateTime? endsAt,
) {
  if (startsAt != null && endsAt != null && !endsAt.isAfter(startsAt)) {
    return 'endBeforeStart';
  }
  final vf = parseDate(data['validFrom']), vu = parseDate(data['validUntil']);
  if (vf != null && vu != null && CairoTime.calendarDate(vu).isBefore(CairoTime.calendarDate(vf))) {
    return 'endDateBeforeStart';
  }
  return null;
}

String? _validateSeasonDocument(
  Map<String, dynamic> data,
  DateTime? startsAt,
  DateTime? endsAt,
  List<AdminDoc> existingDocs,
  String? docId,
) {
  final announceFrom = parseDate(data['announceFrom']);
  if (announceFrom != null && startsAt != null && announceFrom.isAfter(startsAt)) {
    return 'announceAfterStart';
  }
  // Hidden by `showWhen` while the season replaces every regular service.
  final replaceErr = data['replacesRegular'] == true ? null : _validateSeasonReplaceDates(data['replaceDates'], startsAt, endsAt);
  if (replaceErr != null) return replaceErr;
  return _validateSeasonActiveKey(data, existingDocs, docId);
}

String? _validateSeasonReplaceDates(Object? replaceDates, DateTime? startsAt, DateTime? endsAt) {
  if (replaceDates is! List || (startsAt == null && endsAt == null)) return null;
  final startDay = startsAt == null ? null : CairoTime.calendarDate(startsAt);
  final endDay = endsAt == null ? null : CairoTime.calendarDate(endsAt);
  for (final raw in replaceDates) {
    if (raw is! String) continue;
    final day = _parseCalendarDay(raw.trim());
    if (day == null) continue;
    if ((startDay != null && day.isBefore(startDay)) || (endDay != null && day.isAfter(endDay))) {
      return 'seasonReplaceDateOutsideWindow';
    }
  }
  return null;
}

DateTime? _parseCalendarDay(String trimmed) {
  final d = parseFieldDateTime(trimmed);
  if (d == null) return null;
  return DateTime(d.$1, d.$2, d.$3);
}

String? _validateSeasonActiveKey(Map<String, dynamic> data, List<AdminDoc> existingDocs, String? docId) {
  final key = data['key'] is String ? (data['key'] as String).trim() : '';
  // Same key is fine across years (nativity-2027 / nativity-2028); only
  // active seasons whose windows overlap would double-match the same days.
  if (key.isEmpty || data['active'] == false) return null;
  for (final other in overlappingActiveSeasons(data, existingDocs: existingDocs, docId: docId)) {
    if ('${other.data['key'] ?? ''}'.trim() == key) {
      return 'seasonDuplicateActiveKey';
    }
  }
  return null;
}

String? _validateReminderDefaultLead(Map<String, dynamic> data) {
  // App & notifications (ADR-057): the default lead must be one of the
  // offered leads (firestore.rules denies the save otherwise).
  final leads = data['reminderLeads'], lead = data['reminderDefaultLead'];
  if (lead is int && leads is List && !leads.contains(lead)) {
    return 'reminderDefaultLeadNotOffered';
  }
  return null;
}

final _isoDateTimeRe = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?$',
);
final _dmyBoundaryDateRe = RegExp(r'^\d{1,2}([/-])\d{1,2}\1\d{4}$');

({DateTime? date, bool malformed}) _parseSeasonBoundary(Object? value) {
  if (value == null) return (date: null, malformed: false);
  if (value is DateTime) return (date: value, malformed: false);
  if (value is int) return (date: DateTime.fromMillisecondsSinceEpoch(value, isUtc: true), malformed: false);
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return (date: null, malformed: false);
    final dt = parseFlexibleDateTime(trimmed);
    if (dt != null) {
      return (
        date: CairoTime.at(dt.$1, dt.$2, dt.$3, dt.$4 * 60 + dt.$5).toUtc(),
        malformed: false,
      );
    }
    final norm = normalizeDigits(stripBidiMarks(trimmed)).trim();
    if (dateRe.hasMatch(norm) || _dmyBoundaryDateRe.hasMatch(norm)) {
      final fieldDt = parseFieldDateTime(norm);
      if (fieldDt != null) {
        return (
          date: CairoTime.at(fieldDt.$1, fieldDt.$2, fieldDt.$3, 0).toUtc(),
          malformed: false,
        );
      }
    }
    final m = _isoDateTimeRe.firstMatch(trimmed);
    if (m != null &&
        isCalendarDate(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)) &&
        int.parse(m[4]!) <= 23 &&
        int.parse(m[5]!) <= 59 &&
        (m[6] == null || int.parse(m[6]!) <= 59)) {
      final parsed = DateTime.tryParse(trimmed);
      if (parsed != null) return (date: parsed, malformed: false);
    }
    return (date: null, malformed: true);
  }
  return (date: null, malformed: true);
}

/// Active, non-deleted sibling seasons in [existingDocs] whose `[startsAt, endsAt]`
/// window overlaps [data]'s window (when [data] itself is active).
///
/// Non-empty unparseable `startsAt`/`endsAt` strings (via [rawStartsAt]/[rawEndsAt]
/// or directly inside [data]) short-circuit to an empty list instead of being
/// treated as unbounded open-ended seasons; intentionally blank/null values still
/// behave as open-ended.
List<AdminDoc> overlappingActiveSeasons(
  Map<String, dynamic> data, {
  List<AdminDoc> existingDocs = const [],
  String? docId,
  String? rawStartsAt,
  String? rawEndsAt,
}) {
  if (data['active'] == false) return const [];
  final s1 = _parseSeasonBoundary(rawStartsAt ?? data['startsAt']);
  final e1 = _parseSeasonBoundary(rawEndsAt ?? data['endsAt']);
  if (s1.malformed || e1.malformed) return const [];
  if (!_isValidSeasonWindow(s1.date, e1.date)) return const [];
  return [
    for (final other in existingDocs)
      if (_isOverlappingSibling(other, docId, s1.date, e1.date)) other,
  ];
}

bool _isOverlappingSibling(AdminDoc other, String? docId, DateTime? s1, DateTime? e1) {
  if (!_isActiveSiblingSeason(other, docId)) return false;
  final s2 = parseDate(other.data['startsAt']), e2 = parseDate(other.data['endsAt']);
  if (!_isValidSeasonWindow(s2, e2)) return false;
  return _windowsOverlap(s1, e1, s2, e2);
}

bool _isActiveSiblingSeason(AdminDoc other, String? docId) =>
    (docId == null || other.id != docId) && !isSoftDeleted(other.data) && other.data['active'] != false;

bool _isValidSeasonWindow(DateTime? start, DateTime? end) =>
    start == null || end == null || end.isAfter(start);

bool _windowsOverlap(DateTime? s1, DateTime? e1, DateTime? s2, DateTime? e2) =>
    (s1 == null || e2 == null || s1.isBefore(e2)) && (s2 == null || e1 == null || s2.isBefore(e1));

/// Visible, non-deleted sibling liturgies in [existingDocs] whose `[start, end)`
/// interval (including midnight-crossing times) overlaps [data] on the same
/// `seasonKey` and day/validity window.
List<AdminDoc> overlappingLiturgies(
  Map<String, dynamic> data, {
  List<AdminDoc> existingDocs = const [],
  String? docId,
}) {
  final target = _parseLiturgySlot(data);
  if (target == null) return const [];
  return [
    for (final other in existingDocs)
      if (_isOverlappingLiturgySibling(other, docId, target)) other,
  ];
}

class _LiturgySlot {
  final String seasonKey;
  final int? dateDayKey;
  final int weekday;
  final int? validFromKey;
  final int? validUntilKey;
  final int startMin;
  final int endMin;
  const _LiturgySlot({
    required this.seasonKey,
    required this.dateDayKey,
    required this.weekday,
    required this.validFromKey,
    required this.validUntilKey,
    required this.startMin,
    required this.endMin,
  });
}

int _calendarDayKey(DateTime date) {
  final c = CairoTime.calendarDate(date);
  return c.year * 10000 + c.month * 100 + c.day;
}

int? _optionalDayKey(Object? raw) {
  final d = parseDate(raw);
  return d == null ? null : _calendarDayKey(d);
}

(int, int)? _parseLiturgyIntervalMinutes(Map<String, dynamic> data) {
  final st = parseFieldTime(_nonEmptyString(data['start']) ?? '');
  if (st == null) return null;
  final startMin = st.$1 * 60 + st.$2;
  final endStr = _nonEmptyString(data['end']);
  if (endStr == null) return (startMin, startMin + 120);
  final et = parseFieldTime(endStr);
  if (et == null) return (startMin, startMin + 120);
  final rawEnd = et.$1 * 60 + et.$2;
  if (rawEnd == startMin) return null;
  return (startMin, rawEnd < startMin ? rawEnd + 24 * 60 : rawEnd);
}

_LiturgySlot? _parseLiturgySlot(Map<String, dynamic> data) {
  if (isSoftDeleted(data) || data['visible'] == false) return null;
  final interval = _parseLiturgyIntervalMinutes(data);
  if (interval == null) return null;
  final date = parseDate(data['date']);
  final cal = date == null ? null : CairoTime.calendarDate(date);
  final weekday = cal != null ? cal.weekday : (data['weekday'] is int ? data['weekday'] as int : null);
  if (weekday == null || weekday < 1 || weekday > 7) return null;
  return _LiturgySlot(
    seasonKey: _nonEmptyString(data['seasonKey'])?.trim() ?? '',
    dateDayKey: cal == null ? null : cal.year * 10000 + cal.month * 100 + cal.day,
    weekday: weekday,
    validFromKey: _optionalDayKey(data['validFrom']),
    validUntilKey: _optionalDayKey(data['validUntil']),
    startMin: interval.$1,
    endMin: interval.$2,
  );
}

bool _isOverlappingLiturgySibling(AdminDoc other, String? docId, _LiturgySlot target) {
  if (docId != null && other.id == docId) return false;
  final slot = _parseLiturgySlot(other.data);
  if (slot == null || slot.seasonKey != target.seasonKey) return false;
  if (!_liturgyDaysOverlap(target, slot)) return false;
  return target.startMin < slot.endMin && slot.startMin < target.endMin;
}

bool _liturgyDaysOverlap(_LiturgySlot a, _LiturgySlot b) {
  if (a.dateDayKey != null && b.dateDayKey != null) return a.dateDayKey == b.dateDayKey;
  if (a.weekday != b.weekday) return false;
  if (a.dateDayKey != null) return _dayKeyInRange(a.dateDayKey!, b.validFromKey, b.validUntilKey);
  if (b.dateDayKey != null) return _dayKeyInRange(b.dateDayKey!, a.validFromKey, a.validUntilKey);
  return _dayRangesOverlap(a.validFromKey, a.validUntilKey, b.validFromKey, b.validUntilKey);
}

bool _dayKeyInRange(int dayKey, int? fromKey, int? untilKey) =>
    (fromKey == null || dayKey >= fromKey) && (untilKey == null || dayKey <= untilKey);

bool _dayRangesOverlap(int? fromA, int? untilA, int? fromB, int? untilB) =>
    (fromA == null || untilB == null || fromA <= untilB) &&
    (fromB == null || untilA == null || fromB <= untilA);
