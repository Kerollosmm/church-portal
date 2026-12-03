// Pure validation / conversion for the admin forms (unit-tested).
import '../../data/admin_repository.dart' show AdminDoc;
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart'
    show
        BlockTypes,
        ListStyles,
        PageBlock,
        detailsBodyMax,
        detailsSummaryMax,
        isValidSlug,
        listBlockMaxItems,
        listItemMax;
import '../../domain/media.dart' show MediaSource, isValidImageUrl;
import '../../domain/models.dart' show isSoftDeleted, parseDate;
import '../../domain/rules.dart' show normalizeDigits;
import 'admin_schema.dart';
import 'validators/admin_input_parsers.dart';

export 'validators/admin_duplicate_and_slug.dart';
export 'validators/admin_editor_helpers.dart' hide deepCopyValue;
export 'validators/admin_input_parsers.dart';
export 'validators/admin_notify_validators.dart';

/// Error key for l10n (`required`, `invalid`, `invalidUrl`, `invalidPhone`,
/// `invalidTime`, `invalidDate`, `outOfRange`, `tooLong`) or null when valid.
String? validateFieldValue(FieldDef f, String? raw) {
  final v = (raw ?? '').trim();
  if (v.isEmpty) return f.required ? 'required' : null;
  // Phones are stored without separators: measure what will be stored.
  final stored = f.type == FieldType.phone ? normalizePhoneInput(v) : v;
  if (stored.length > f.effectiveMaxLength) return 'tooLong';
  if (f.slug && !isValidSlug(v)) return 'invalidSlug';
  if (f.pattern.isNotEmpty && !RegExp('^(?:${f.pattern})\$').hasMatch(v)) return 'invalid';
  switch (f.type) {
    case FieldType.time:
      return parseFieldTime(v) != null ? null : 'invalidTime';
    case FieldType.integer:
      final n = int.tryParse(normalizeDigits(v));
      if (n == null) return 'invalid';
      return _inRange(f, n) ? null : 'outOfRange';
    case FieldType.decimal:
      final n = double.tryParse(normalizeDigits(v));
      if (n == null || n.isNaN || n.isInfinite) return 'invalid';
      return _inRange(f, n) ? null : 'outOfRange';
    case FieldType.dateTime:
      return isValidDateTime(normalizeDigits(v)) ? null : 'invalidDate';
    case FieldType.date:
      return isValidDate(normalizeDigits(v)) ? null : 'invalidDate';
    case FieldType.looseDate:
      return isValidLooseDate(v) ? null : 'invalidDate';
    case FieldType.url:
      return isValidUrl(v, allowPath: f.allowPath) ? null : 'invalidUrl';
    case FieldType.phone:
      return isValidPhone(v) ? null : 'invalidPhone';
    default:
      return null;
  }
}

bool _inRange(FieldDef f, num n) => (f.min == null || n >= f.min!) && (f.max == null || n <= f.max!);

/// Converts a validated text input to the stored value (null = blank).
Object? parseFieldValue(FieldDef f, String raw) {
  final v = raw.trim();
  switch (f.type) {
    case FieldType.time:
      if (v.isEmpty) return '';
      final t = parseFieldTime(v);
      return t == null ? v : formatPickedTime(t.$1, t.$2);
    case FieldType.integer:
      return v.isEmpty ? null : int.tryParse(normalizeDigits(v));
    case FieldType.decimal:
      return v.isEmpty ? null : double.tryParse(normalizeDigits(v));
    case FieldType.dateTime:
      final norm = normalizeDigits(v);
      final m = dateTimeRe.firstMatch(norm);
      return (m == null || !isValidDateTime(norm))
          ? null
          : CairoTime.at(
                  int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!) * 60 + int.parse(m[5]!))
              .toUtc();
    case FieldType.date:
      final norm = normalizeDigits(v);
      final m = dateRe.firstMatch(norm);
      return (m == null || !isValidDate(norm)) ? null : CairoTime.at(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)).toUtc();
    case FieldType.phone:
      return normalizePhoneInput(v);
    default:
      return v;
  }
}

/// Cross-field checks for a collected document: error key or null.
/// Error key (`requiredTitleAnyLang`) when an [list] row (its sub-field
/// texts in [row]) has none of [FieldDef.rowRequireAnyOf] filled, else null.
String? validateRowAnyOf(FieldDef list, Map<String, String> row) {
  if (list.rowRequireAnyOf.isEmpty) return null;
  return list.rowRequireAnyOf.any((k) => (row[k] ?? '').trim().isNotEmpty) ? null : 'requiredTitleAnyLang';
}

/// Error key (`endDateBeforeStart`) when a row's [FieldDef.rowNotBefore] end
/// date is set and earlier than its start date (YYYY-MM-DD compare as text).
String? validateRowOrder(FieldDef list, Map<String, String> row) {
  final o = list.rowNotBefore;
  if (o == null) return null;
  final end = normalizeDigits((row[o.key] ?? '').trim());
  final start = normalizeDigits((row[o.value] ?? '').trim());
  if (end.isEmpty || start.isEmpty) return null;
  return end.compareTo(start) < 0 ? 'endDateBeforeStart' : null;
}

/// Error key (`duplicateKey`) when row [index]'s [FieldDef.rowUniqueKey]
/// value (in [values], one per row) is set and an earlier row has it too.
String? validateRowUnique(FieldDef list, List<String> values, int index) {
  if (list.rowUniqueKey.isEmpty || index >= values.length) return null;
  final v = values[index].trim();
  if (v.isEmpty) return null;
  for (var j = 0; j < index; j++) {
    if (values[j].trim() == v) return 'duplicateKey';
  }
  return null;
}

/// Validates a heading block in custom pages: Arabic heading text is required.
String? validateHeadingBlock(Map<String, String> row, String blockType) {
  if (blockType == BlockTypes.heading && (row['textAr'] ?? '').trim().isEmpty) {
    return 'required';
  }
  return null;
}

/// One validation issue inside a [BlockTypes.list] block.
typedef ListBlockIssue = ({int? itemIndex, bool isEn, String code});

String _cleanListItem(String raw) =>
    raw.replaceAll(PageBlock.separator, '').replaceAll(PageBlock.listSeparator, '').trim();

/// Validates a [BlockTypes.list] block's items and style against the limits
/// mirrored in `firestore.rules` (`validListBlock`).
List<ListBlockIssue> validateListBlock({
  required List<String> arItems,
  List<String> enItems = const [],
  String style = ListStyles.bullet,
}) {
  final issues = <ListBlockIssue>[];
  if (arItems.isEmpty) {
    issues.add((itemIndex: null, isEn: false, code: 'blockListEmpty'));
  }
  if (arItems.length > listBlockMaxItems || enItems.length > listBlockMaxItems) {
    issues.add((itemIndex: null, isEn: false, code: 'blockListTooMany'));
  }
  for (var i = 0; i < arItems.length; i++) {
    final clean = _cleanListItem(arItems[i]);
    if (clean.isEmpty) {
      issues.add((itemIndex: i, isEn: false, code: 'blockListItemRequired'));
    } else if (clean.length > listItemMax) {
      issues.add((itemIndex: i, isEn: false, code: 'blockListItemTooLong'));
    }
  }
  for (var i = 0; i < enItems.length; i++) {
    if (_cleanListItem(enItems[i]).length > listItemMax) {
      issues.add((itemIndex: i, isEn: true, code: 'blockListItemTooLong'));
    }
  }
  if (style.isNotEmpty && !ListStyles.all.contains(style)) {
    issues.add((itemIndex: null, isEn: false, code: 'invalid'));
  }
  return issues;
}

/// One validation issue inside a [BlockTypes.details] block.
typedef DetailsBlockIssue = ({String? field, bool isEn, String code});

String _cleanDetailsText(String raw) =>
    raw.replaceAll(PageBlock.separator, '').replaceAll(PageBlock.listSeparator, '').trim();

/// Validates a [BlockTypes.details] block's summary and body against the limits
/// mirrored in `firestore.rules` (`validDetailsBlock`).
List<DetailsBlockIssue> validateDetailsBlock({
  required String summaryAr,
  required String bodyAr,
  String summaryEn = '',
  String bodyEn = '',
}) {
  final issues = <DetailsBlockIssue>[];
  final sAr = _cleanDetailsText(summaryAr);
  final bAr = _cleanDetailsText(bodyAr);
  final sEn = _cleanDetailsText(summaryEn);
  final bEn = _cleanDetailsText(bodyEn);
  if (sAr.isEmpty) {
    issues.add((field: 'summary', isEn: false, code: 'blockDetailsSummaryRequired'));
  } else if (sAr.length > detailsSummaryMax) {
    issues.add((field: 'summary', isEn: false, code: 'blockDetailsSummaryTooLong'));
  }
  if (bAr.isEmpty) {
    issues.add((field: 'body', isEn: false, code: 'blockDetailsBodyRequired'));
  } else if (bAr.length > detailsBodyMax) {
    issues.add((field: 'body', isEn: false, code: 'blockDetailsBodyTooLong'));
  }
  if (sEn.length > detailsSummaryMax) {
    issues.add((field: 'summary', isEn: true, code: 'blockDetailsSummaryTooLong'));
  }
  if (bEn.length > detailsBodyMax) {
    issues.add((field: 'body', isEn: true, code: 'blockDetailsBodyTooLong'));
  }
  return issues;
}

/// The stored image map's URL when it is set but not a usable image link
/// (e.g. an old doc saved before validation), or null when there is no
/// image or the link is fine. A bad link must block the save with a clear
/// error, never be dropped silently.
String? invalidImageUrl(Object? image) {
  if (image is! Map) return null;
  final source = image['source'];
  if (source != MediaSource.url && source != MediaSource.storage) return null;
  final url = image['url'];
  if (url is! String || url.trim().isEmpty) return null;
  return isValidImageUrl(url) ? null : url.trim();
}

String? _validateTimeOrder(CollectionDef? def, Map<String, dynamic> data) {
  final start = data['start'], end = data['end'];
  if (start is! String || end is! String || start.isEmpty || end.isEmpty) return null;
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

String? validateDocument(
  CollectionDef? def,
  Map<String, dynamic> data, {
  List<AdminDoc> existingDocs = const [],
  String? docId,
}) {
  if (def != null && def.requireAnyOf.isNotEmpty && def.requireAnyOf.every((k) => data[k] == null || data[k] == '')) {
    return 'needWeekdayOrDate';
  }
  final timeErr = _validateTimeOrder(def, data);
  if (timeErr != null) return timeErr;
  final s = parseDate(data['startsAt']), e = parseDate(data['endsAt']);
  if (s != null && e != null && !e.isAfter(s)) return 'endBeforeStart';
  final vf = parseDate(data['validFrom']), vu = parseDate(data['validUntil']);
  if (vf != null && vu != null && CairoTime.calendarDate(vu).isBefore(CairoTime.calendarDate(vf))) {
    return 'endDateBeforeStart';
  }
  if (def?.name == 'seasons') {
    final startsAt = parseDate(s);
    final endsAt = parseDate(e);
    final announceFrom = parseDate(data['announceFrom']);
    if (announceFrom != null && startsAt != null && announceFrom.isAfter(startsAt)) {
      return 'announceAfterStart';
    }
    final replaceDates = data['replaceDates'];
    if (replaceDates is List && (startsAt != null || endsAt != null)) {
      final startDay = startsAt == null ? null : CairoTime.calendarDate(startsAt);
      final endDay = endsAt == null ? null : CairoTime.calendarDate(endsAt);
      for (final raw in replaceDates) {
        if (raw is! String) continue;
        final trimmed = raw.trim();
        if (!isValidDate(trimmed)) continue;
        final m = dateRe.firstMatch(trimmed)!;
        final day = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
        if ((startDay != null && day.isBefore(startDay)) || (endDay != null && day.isAfter(endDay))) {
          return 'seasonReplaceDateOutsideWindow';
        }
      }
    }
    final key = data['key'] is String ? (data['key'] as String).trim() : '';
    // Same key is fine across years (nativity-2027 / nativity-2028); only
    // active seasons whose windows overlap would double-match the same days.
    if (key.isNotEmpty && data['active'] != false) {
      for (final other in overlappingActiveSeasons(data, existingDocs: existingDocs, docId: docId)) {
        if ('${other.data['key'] ?? ''}'.trim() == key) {
          return 'seasonDuplicateActiveKey';
        }
      }
    }
  }
  // App & notifications (ADR-057): the default lead must be one of the
  // offered leads (firestore.rules denies the save otherwise).
  final leads = data['reminderLeads'], lead = data['reminderDefaultLead'];
  if (lead is int && leads is List && !leads.contains(lead)) return 'reminderDefaultLeadNotOffered';
  // Custom page blocks (firestore.rules validPageBlock): an image needs an
  // https picture link; a heading block requires Arabic heading text; a list
  // block requires 1..20 non-blank AR items (<=200 chars), optional EN items
  // (<=200 chars), a valid style, and empty url/instapay/wallet slots; a
  // details block requires AR summary (1..200) and AR body (1..3500) plus
  // optional EN summary/body and empty url/account/instapay/wallet slots.
  final blocks = data['blocks'];
  if (blocks is List) {
    for (final raw in blocks) {
      final b = PageBlock.fromStored(raw);
      if (b != null) {
        if (b.type == BlockTypes.heading && b.textAr.trim().isEmpty) return 'blockHeadingRequired';
        if (b.type == BlockTypes.image && !b.url.startsWith('https://')) return 'blockImageUrl';
        if (b.type == BlockTypes.list) {
          if (b.url.isNotEmpty || b.instapay.isNotEmpty || b.wallet.isNotEmpty) return 'invalid';
          final rawAr = b.textAr.isEmpty ? const <String>[] : b.textAr.split(PageBlock.listSeparator);
          final rawEn = b.textEn.isEmpty ? const <String>[] : b.textEn.split(PageBlock.listSeparator);
          final issues = validateListBlock(arItems: rawAr, enItems: rawEn, style: b.account);
          if (issues.isNotEmpty) return issues.first.code;
        }
        if (b.type == BlockTypes.details) {
          if (b.url.isNotEmpty || b.account.isNotEmpty || b.instapay.isNotEmpty || b.wallet.isNotEmpty) {
            return 'invalid';
          }
          if (b.textAr.split(PageBlock.listSeparator).length != 2) return 'invalid';
          if (b.textEn.isNotEmpty && b.textEn.split(PageBlock.listSeparator).length != 2) return 'invalid';
          final d = b.details;
          final issues = validateDetailsBlock(
            summaryAr: d.summaryAr,
            bodyAr: d.bodyAr,
            summaryEn: d.summaryEn,
            bodyEn: d.bodyEn,
          );
          if (issues.isNotEmpty) return issues.first.code;
        }
      }
    }
  }
  // A cover image with a bad link blocks the save (old docs may carry one);
  // it is never dropped silently.
  if (invalidImageUrl(data['image']) != null) return 'invalidCoverImage';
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
  final s1 = parseDate(data['startsAt']);
  final e1 = parseDate(data['endsAt']);
  if (s1 != null && e1 != null && !e1.isAfter(s1)) return const [];
  final out = <AdminDoc>[];
  for (final other in existingDocs) {
    if (docId != null && other.id == docId) continue;
    if (isSoftDeleted(other.data) || other.data['active'] == false) continue;
    final s2 = parseDate(other.data['startsAt']);
    final e2 = parseDate(other.data['endsAt']);
    if (s2 != null && e2 != null && !e2.isAfter(s2)) continue;
    final overlaps = (s1 == null || e2 == null || s1.isBefore(e2)) &&
        (s2 == null || e1 == null || s2.isBefore(e1));
    if (overlaps) out.add(other);
  }
  return out;
}
