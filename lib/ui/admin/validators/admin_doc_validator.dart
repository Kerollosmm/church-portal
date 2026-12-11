// Document-level cross-field validation and season overlap checks for admin saves.
import '../../../data/admin_repository.dart' show AdminDoc;
import '../../../domain/cairo_time.dart';
import '../../../domain/models.dart' show isSoftDeleted, parseDate;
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
}) {
  final anyOfErr = _validateRequiredAnyOf(def, data);
  if (anyOfErr != null) return anyOfErr;
  final timeErr = _validateTimeOrder(def, data);
  if (timeErr != null) return timeErr;
  final startsAt = parseDate(data['startsAt']);
  final endsAt = parseDate(data['endsAt']);
  final dateOrderErr = _validateDateOrder(data, startsAt, endsAt);
  if (dateOrderErr != null) return dateOrderErr;
  if (def?.name == 'seasons') {
    final seasonErr = _validateSeasonDocument(data, startsAt, endsAt, existingDocs, docId);
    if (seasonErr != null) return seasonErr;
  }
  final leadErr = _validateReminderDefaultLead(data);
  if (leadErr != null) return leadErr;
  final blockErr = validatePageBlocks(data['blocks']);
  if (blockErr != null) return blockErr;
  // A cover image with a bad link blocks the save (old docs may carry one);
  // it is never dropped silently.
  return invalidImageUrl(data['image']) != null ? 'invalidCoverImage' : null;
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
  if (!isValidDate(trimmed)) return null;
  final m = dateRe.firstMatch(trimmed)!;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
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

/// Active, non-deleted sibling seasons in [existingDocs] whose `[startsAt, endsAt]`
/// window overlaps [data]'s window (when [data] itself is active).
List<AdminDoc> overlappingActiveSeasons(
  Map<String, dynamic> data, {
  List<AdminDoc> existingDocs = const [],
  String? docId,
}) {
  if (data['active'] == false) return const [];
  final s1 = parseDate(data['startsAt']), e1 = parseDate(data['endsAt']);
  if (!_isValidSeasonWindow(s1, e1)) return const [];
  return [
    for (final other in existingDocs)
      if (_isOverlappingSibling(other, docId, s1, e1)) other,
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
