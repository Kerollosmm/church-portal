// Field-level schema validation, parsing, row checks, and cover-image URL checks.
import '../../../core/media_url.dart' show normalizeMediaUrlForStorage;
import '../../../domain/assistant_quota.dart' show isValidSourceDomains;
import '../../../domain/assistant_settings.dart' show countNonEmptyLines, isUsableModelName;
import '../../../domain/bidi.dart' show stripBidiMarks;
import '../../../domain/cairo_time.dart';
import '../../../domain/custom_content.dart' show isValidSlug;
import '../../../domain/date_input.dart' show parseArabicFlexibleDate;
import '../../../domain/media.dart' show MediaSource, isRelativeMediaPath, isValidImageUrl;
import '../../../domain/rules.dart' show normalizeDigits;
import '../admin_schema.dart';
import 'admin_input_parsers.dart';

/// Error key for l10n (`required`, `invalid`, `invalidUrl`, `invalidPublicUrl`,
/// `invalidPhone`, `invalidTime`, `invalidDate`, `invalidSlug`, `outOfRange`,
/// `tooLong`, `tooManyLines`, `retiredAssistantModel`, `invalidSourceDomains`)
/// or null when valid.
String _normalizeUrlForField(FieldDef f, String v) {
  final cleaned = stripBidiMarks(v).trim();
  if (cleaned.isEmpty) return '';
  if (f.allowMediaPath) {
    final media = normalizeMediaUrlForStorage(cleaned);
    if (isRelativeMediaPath(media)) return media;
    return normalizeMediaUrlForStorage(normalizeUrlInput(cleaned));
  }
  return normalizeUrlInput(cleaned);
}

String _storedFieldValue(FieldDef f, String v) {
  if (f.type == FieldType.phone) return normalizePhoneInput(v);
  if (f.type == FieldType.url) return _normalizeUrlForField(f, v);
  return v;
}

String? validateFieldValue(FieldDef f, String? raw) {
  final v = (raw ?? '').trim();
  if (v.isEmpty) return f.required ? 'required' : null;
  // Phones are stored without separators and media URLs without first-party
  // origins: measure what will be stored.
  final stored = _storedFieldValue(f, v);
  if (stored.length > f.effectiveMaxLength) return 'tooLong';
  if (f.slug && !isValidSlug(v)) return 'invalidSlug';
  if (f.pattern.isNotEmpty && !RegExp('^(?:${f.pattern})\$').hasMatch(v)) return 'invalid';
  final assistantErr = _validateAssistantField(f, v);
  if (assistantErr != null) return assistantErr;
  return _validateTypedField(f, stored);
}

String? _validateAssistantField(FieldDef f, String v) {
  if (f.key == 'model' && !isUsableModelName(v)) return 'retiredAssistantModel';
  if (f.key == 'sourceDomains' && !isValidSourceDomains(v)) return 'invalidSourceDomains';
  if (f.maxLines > 0 && countNonEmptyLines(v) > f.maxLines) return 'tooManyLines';
  return null;
}

String? _validateTypedField(FieldDef f, String v) => switch (f.type) {
      FieldType.integer || FieldType.decimal => _validateNumericField(f, v),
      FieldType.time || FieldType.date || FieldType.dateTime || FieldType.looseDate =>
        _validateTemporalField(f.type, v),
      FieldType.url => _validateUrlField(f, v),
      FieldType.phone => isValidPhone(v) ? null : 'invalidPhone',
      _ => null,
    };

String? _validateUrlField(FieldDef f, String v) {
  if (f.allowMediaPath && isRelativeMediaPath(v)) return null;
  if (isValidUrl(v, allowPath: f.allowPath, publicRouteOnly: f.publicRouteOnly, httpsOnly: f.httpsOnly)) {
    return null;
  }
  return f.publicRouteOnly ? 'invalidPublicUrl' : 'invalidUrl';
}

String? _validateNumericField(FieldDef f, String v) {
  final n = f.type == FieldType.integer
      ? int.tryParse(normalizeDigits(v))
      : double.tryParse(normalizeDecimalInput(v));
  if (n == null || !n.isFinite) return 'invalid';
  return _inRange(f, n) ? null : 'outOfRange';
}

String? _validateTemporalField(FieldType type, String v) => switch (type) {
      FieldType.time => parseFieldTime(v) != null ? null : 'invalidTime',
      FieldType.dateTime => isValidDateTime(v) ? null : 'invalidDate',
      FieldType.date => isValidDate(v) ? null : 'invalidDate',
      FieldType.looseDate => isValidLooseDate(v) ? null : 'invalidDate',
      _ => null,
    };

bool _inRange(FieldDef f, num n) => (f.min == null || n >= f.min!) && (f.max == null || n <= f.max!);

/// Converts a validated text input to the stored value (null = blank).
Object? parseFieldValue(FieldDef f, String raw) {
  final v = raw.trim();
  return switch (f.type) {
    FieldType.time => _parseTimeField(v),
    FieldType.integer => v.isEmpty ? null : int.tryParse(normalizeDigits(v)),
    FieldType.decimal => v.isEmpty ? null : double.tryParse(normalizeDecimalInput(v)),
    FieldType.dateTime => _parseInstantField(v, withTime: true),
    FieldType.date => _parseInstantField(v),
    FieldType.looseDate => normalizeDigits(stripBidiMarks(v)).trim(),
    FieldType.url => _normalizeUrlForField(f, v),
    FieldType.phone => normalizePhoneInput(v),
    _ => v,
  };
}

String _parseTimeField(String v) {
  if (v.isEmpty) return '';
  final t = parseFieldTime(v);
  return t == null ? v : formatPickedTime(t.$1, t.$2);
}

DateTime? _parseInstantField(String v, {bool withTime = false}) {
  if (withTime) {
    final dt = parseFlexibleDateTime(v);
    if (dt == null) return null;
    return CairoTime.at(dt.$1, dt.$2, dt.$3, dt.$4 * 60 + dt.$5).toUtc();
  }
  final d = parseArabicFlexibleDate(v);
  if (d == null) return null;
  return CairoTime.at(d.year, d.month, d.day, 0).toUtc();
}

/// Error key (`requiredTitleAnyLang`) when a list row (its sub-field texts in
/// [row]) has none of [FieldDef.rowRequireAnyOf] filled, else null.
String? validateRowAnyOf(FieldDef list, Map<String, String> row) {
  if (list.rowRequireAnyOf.isEmpty) return null;
  return list.rowRequireAnyOf.any((k) => (row[k] ?? '').trim().isNotEmpty) ? null : 'requiredTitleAnyLang';
}

/// Error key (`endDateBeforeStart`) when a row's [FieldDef.rowNotBefore] end
/// date is set and earlier than its start date.
String? validateRowOrder(FieldDef list, Map<String, String> row) {
  final o = list.rowNotBefore;
  if (o == null) return null;
  final end = normalizeDigits(stripBidiMarks(row[o.key] ?? '')).trim();
  final start = normalizeDigits(stripBidiMarks(row[o.value] ?? '')).trim();
  if (end.isEmpty || start.isEmpty) return null;
  final endDt = parseFieldDateTime(end);
  final startDt = parseFieldDateTime(start);
  if (endDt != null && startDt != null) {
    final endVal = DateTime.utc(endDt.$1, endDt.$2, endDt.$3, endDt.$4, endDt.$5);
    final startVal = DateTime.utc(startDt.$1, startDt.$2, startDt.$3, startDt.$4, startDt.$5);
    return endVal.isBefore(startVal) ? 'endDateBeforeStart' : null;
  }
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

/// Normalizes an admin image URL input by stripping BiDi marks, converting
/// `media/...` or first-party `/media/...` URLs to `/media/...`, and adding
/// `https://` to bare hostnames so validator length checks and storage match.
String normalizeImageUrlInput(String raw) {
  final cleaned = stripBidiMarks(raw).trim();
  if (cleaned.isEmpty) return '';
  final mediaFirst = normalizeMediaUrlForStorage(cleaned);
  return normalizeMediaUrlForStorage(normalizeUrlInput(mediaFirst));
}
