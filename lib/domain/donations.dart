// Pure-Dart domain models and validators for categorized donations (`donations/{id}`).
// No Flutter / Firebase imports so business logic stays unit-testable and
// isolated from main.dart.js.

import 'bidi.dart' show ltrIsolate;
import 'features.dart' show Hideable, publicItems;
import 'media.dart' show MediaImage;
import 'rules.dart' show normalizeDigits, normalizeEgyptianPhone;

const donationMaxMethods = 12;
const donationTitleMax = 200;
const donationDescMax = 1000;
const donationWarningMax = 500;
const donationMethodLabelMax = 120;
const donationMethodValueMax = 160;
const donationMethodIbanMax = 40;
const donationMethodNotesMax = 500;
const donationMethodEncodedMax = 4000;

/// Supported transfer method types stored in `donations/{id}.methods`.
class DonationMethodTypes {
  DonationMethodTypes._();

  static const bank = 'bank';
  static const instapay = 'instapay';
  static const vodafoneCash = 'vodafone_cash';
  static const wallet = 'wallet';
  static const other = 'other';

  static const all = <String>[
    bank,
    instapay,
    vodafoneCash,
    wallet,
    other,
  ];
}

String _cleanField(String raw) =>
    raw.replaceAll(DonationMethod.separator, '').replaceAll('\u001e', '').trim();

/// One copyable transfer method inside a [DonationCategory].
class DonationMethod {
  static const separator = '\u001f';

  final String type;
  final String labelAr;
  final String labelEn;
  final String value;
  final String iban;
  final String notesAr;
  final String notesEn;

  const DonationMethod({
    required this.type,
    this.labelAr = '',
    this.labelEn = '',
    required this.value,
    this.iban = '',
    this.notesAr = '',
    this.notesEn = '',
  });

  bool get isUsable => DonationMethodTypes.all.contains(type) && value.trim().isNotEmpty;

  /// Encodes as a 7-slot `U+001F`-separated string (`<= 4000` chars in rules).
  String encode() => [
        _cleanField(type),
        _cleanField(labelAr),
        _cleanField(labelEn),
        _cleanField(value),
        _cleanField(iban),
        _cleanField(notesAr),
        _cleanField(notesEn),
      ].join(separator);

  Map<String, String> toMap() => {
        'type': type,
        'labelAr': labelAr,
        'labelEn': labelEn,
        'value': value,
        'iban': iban,
        'notesAr': notesAr,
        'notesEn': notesEn,
      };

  static DonationMethod? fromStored(Object? v) {
    if (v is Map) return fromMap(v);
    if (v is! String) return null;
    final parts = v.split(separator);
    if (parts.length != 7) return null;
    final method = DonationMethod(
      type: parts[0].trim(),
      labelAr: parts[1].trim(),
      labelEn: parts[2].trim(),
      value: parts[3].trim(),
      iban: parts[4].trim(),
      notesAr: parts[5].trim(),
      notesEn: parts[6].trim(),
    );
    return method.isUsable ? method : null;
  }

  static DonationMethod? fromMap(Object? v) {
    if (v is! Map) return null;
    String s(Object? x) => x is String ? x.trim() : '';
    final method = DonationMethod(
      type: s(v['type']),
      labelAr: s(v['labelAr']),
      labelEn: s(v['labelEn']),
      value: s(v['value']),
      iban: s(v['iban']),
      notesAr: s(v['notesAr']),
      notesEn: s(v['notesEn']),
    );
    return method.isUsable ? method : null;
  }
}

/// Public donation category (`donations/{id}`).
class DonationCategory implements Hideable {
  final String id;
  final String titleAr;
  final String titleEn;
  final String descAr;
  final String descEn;
  final String warningAr;
  final String warningEn;
  final MediaImage? image;
  final List<DonationMethod> methods;
  @override
  final bool visible;
  @override
  final int order;

  const DonationCategory({
    required this.id,
    required this.titleAr,
    this.titleEn = '',
    this.descAr = '',
    this.descEn = '',
    this.warningAr = '',
    this.warningEn = '',
    this.image,
    this.methods = const [],
    this.visible = true,
    this.order = 0,
  });

  bool get isUsable => titleAr.trim().isNotEmpty;

  factory DonationCategory.fromMap(String id, Map<String, dynamic> m) {
    String s(Object? v) => v is String ? v.trim() : '';
    final rawMethods = m['methods'];
    final parsedMethods = <DonationMethod>[];
    if (rawMethods is List) {
      for (final entry in rawMethods) {
        final parsed = DonationMethod.fromStored(entry);
        if (parsed != null) parsedMethods.add(parsed);
      }
    }
    return DonationCategory(
      id: id,
      titleAr: s(m['titleAr']),
      titleEn: s(m['titleEn']),
      descAr: s(m['descAr']),
      descEn: s(m['descEn']),
      warningAr: s(m['warningAr']),
      warningEn: s(m['warningEn']),
      image: MediaImage.fromMap(m['image']),
      methods: List<DonationMethod>.unmodifiable(parsedMethods),
      visible: m['visible'] != false,
      order: switch (m['order']) {
        final int v => v,
        final num v => v.toInt(),
        final String v => int.tryParse(v.trim()) ?? 0,
        _ => 0,
      },
    );
  }
}

/// Filters to visible, usable categories and sorts stably by `order`.
List<DonationCategory> publicDonationCategories(Iterable<DonationCategory> all) =>
    publicItems(all.where((c) => c.isUsable));

/// One structured validation issue inside `donations/{id}.methods`.
typedef DonationMethodIssue = ({int rowIndex, String field, String code});

final _egMobileRe = RegExp(r'^01[0125]\d{8}$');
final _egIbanRe = RegExp(r'^EG\d{27}$');
final _ibanStripRe = RegExp(r'[\s\-]+');
final _instapayHandleRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}@instapay$', caseSensitive: false);
final _unsafeUrlSchemeRe = RegExp(r'^(?:http:|javascript:|data:|vbscript:|file:|[a-z][a-z0-9+.-]*://)');
final _whitespaceRe = RegExp(r'\s');

/// Normalizes an Egyptian mobile number (`01[0125]\d{8}`) from ASCII or
/// Arabic-Indic digits. Returns `null` for landlines or invalid numbers.
String? normalizeEgyptianMobile(String raw) {
  final phone = normalizeEgyptianPhone(raw);
  return phone != null && _egMobileRe.hasMatch(phone) ? phone : null;
}

/// Normalizes an IBAN by converting Arabic-Indic digits to ASCII, removing
/// spaces/hyphens, and uppercasing the country prefix.
String normalizeDonationIban(String raw) =>
    normalizeDigits(raw).replaceAll(_ibanStripRe, '').toUpperCase();

int _ibanMod97(String iban) {
  final rearranged = '${iban.substring(4)}${iban.substring(0, 4)}';
  var rem = 0;
  for (var i = 0; i < rearranged.length; i++) {
    final code = rearranged.codeUnitAt(i);
    rem = code >= 0x30 && code <= 0x39
        ? (rem * 10 + (code - 0x30)) % 97
        : (rem * 100 + (code - 0x41 + 10)) % 97;
  }
  return rem;
}

/// Validates an Egyptian IBAN: 29 chars (`EG` + 27 digits) and ISO 7064 mod-97.
bool isValidEgyptianIban(String raw) {
  final iban = normalizeDonationIban(raw);
  return _egIbanRe.hasMatch(iban) && _ibanMod97(iban) == 1;
}

/// Returns true when [raw] is a well-formed `https://` payment URL.
bool isValidHttpsPaymentUrl(String raw) {
  final s = raw.trim();
  if (s.isEmpty || _whitespaceRe.hasMatch(s)) return false;
  final uri = Uri.tryParse(s);
  if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
  return uri.hasAuthority && uri.host.isNotEmpty && uri.host.contains('.');
}

bool _hasUnsafeUrlScheme(String trimmed) {
  final lower = trimmed.toLowerCase();
  return !lower.startsWith('https://') && _unsafeUrlSchemeRe.hasMatch(lower);
}

bool _isMalformedHttpsUrl(String trimmed) =>
    trimmed.toLowerCase().startsWith('https:') && !isValidHttpsPaymentUrl(trimmed);

bool _isMobileMethodType(String type) =>
    type == DonationMethodTypes.vodafoneCash || type == DonationMethodTypes.wallet;

bool _isValidInstapayValue(String value) =>
    normalizeEgyptianMobile(value) != null ||
    _instapayHandleRe.hasMatch(value) ||
    isValidHttpsPaymentUrl(value);

/// Normalizes a transfer method `value` to canonical ASCII digits before
/// validation and persistence.
String normalizeDonationMethodValue(String type, String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (_isMobileMethodType(type) || type == DonationMethodTypes.instapay) {
    return normalizeEgyptianMobile(trimmed) ?? normalizeDigits(trimmed);
  }
  return normalizeDigits(trimmed);
}

String? _validateTypedMethodValue(String type, String value) => switch (type) {
      DonationMethodTypes.vodafoneCash || DonationMethodTypes.wallet =>
        normalizeEgyptianMobile(value) == null ? 'donationMethodInvalidMobile' : null,
      DonationMethodTypes.instapay =>
        _isValidInstapayValue(value) ? null : 'donationMethodInvalidInstapay',
      DonationMethodTypes.bank || DonationMethodTypes.other || 'cash' =>
        _isMalformedHttpsUrl(value) ? 'donationMethodUnsafeUrl' : null,
      _ => 'donationMethodInvalid',
    };

/// Validates a transfer method `value` for [type]. Returns an error key or `null`.
String? validateDonationMethodValue(String type, String raw) {
  final value = normalizeDonationMethodValue(type, raw);
  if (value.isEmpty) return 'donationMethodInvalid';
  if (value.length > donationMethodValueMax) return 'donationMethodFieldTooLong';
  if (_hasUnsafeUrlScheme(value)) return 'donationMethodUnsafeUrl';
  return _validateTypedMethodValue(type, value);
}

/// Validates an optional Egyptian `iban` subfield. Returns an error key or `null`.
String? validateDonationMethodIban(String raw) {
  final iban = normalizeDonationIban(raw);
  if (iban.isEmpty) return null;
  if (iban.length > donationMethodIbanMax) return 'donationMethodFieldTooLong';
  return isValidEgyptianIban(iban) ? null : 'donationMethodInvalidIban';
}

bool _hasOversizedTextFields(DonationMethod m) =>
    m.labelAr.length > donationMethodLabelMax ||
    m.labelEn.length > donationMethodLabelMax ||
    m.notesAr.length > donationMethodNotesMax ||
    m.notesEn.length > donationMethodNotesMax;

/// Returns structured validation issues for a parsed [DonationMethod] row.
List<DonationMethodIssue> validateDonationMethodRow(DonationMethod method, {int rowIndex = 0}) {
  final issues = <DonationMethodIssue>[];
  if (!DonationMethodTypes.all.contains(method.type)) {
    issues.add((rowIndex: rowIndex, field: 'type', code: 'donationMethodInvalid'));
    return issues;
  }
  final valueErr = validateDonationMethodValue(method.type, method.value);
  if (valueErr != null) {
    issues.add((rowIndex: rowIndex, field: 'value', code: valueErr));
  }
  final ibanErr = validateDonationMethodIban(method.iban);
  if (ibanErr != null) {
    issues.add((rowIndex: rowIndex, field: 'iban', code: ibanErr));
  }
  if (_hasOversizedTextFields(method)) {
    issues.add((rowIndex: rowIndex, field: '', code: 'donationMethodFieldTooLong'));
  }
  if (method.encode().length > donationMethodEncodedMax) {
    issues.add((rowIndex: rowIndex, field: '', code: 'donationMethodTooLong'));
  }
  return issues;
}

List<DonationMethodIssue> _validateRawMethodEntry(Object? item, int rowIndex) {
  if (item is String && item.length > donationMethodEncodedMax) {
    return [(rowIndex: rowIndex, field: '', code: 'donationMethodTooLong')];
  }
  final method = DonationMethod.fromStored(item);
  if (method == null) {
    return [(rowIndex: rowIndex, field: 'value', code: 'donationMethodInvalid')];
  }
  return validateDonationMethodRow(method, rowIndex: rowIndex);
}

/// Validates raw `methods` field from Firestore or the admin form and returns
/// all structured per-row issues (empty list when valid).
List<DonationMethodIssue> validateDonationMethodIssues(Object? rawMethods) {
  if (rawMethods == null) return const [];
  if (rawMethods is! List) return const [(rowIndex: -1, field: '', code: 'invalid')];
  if (rawMethods.length > donationMaxMethods) {
    return const [(rowIndex: -1, field: '', code: 'donationMethodsTooMany')];
  }
  final issues = <DonationMethodIssue>[];
  for (var i = 0; i < rawMethods.length; i++) {
    issues.addAll(_validateRawMethodEntry(rawMethods[i], i));
  }
  return issues;
}

/// Validates raw `methods` field from Firestore or the admin form.
/// Returns the first error key or `null` if valid.
String? validateDonationMethods(Object? rawMethods) {
  final issues = validateDonationMethodIssues(rawMethods);
  return issues.isEmpty ? null : issues.first.code;
}

/// Returns `true` only when [value] is a well-formed `https://` URL with a
/// non-empty host and no embedded whitespace (rejects `http://`, `javascript:`,
/// `data:`, scheme-less links, and plain handles).
bool isHttpsPaymentUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) return false;
  final uri = Uri.tryParse(trimmed);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

String _pickDonationText(String ar, String en, {required bool english}) {
  final primary = english ? en.trim() : ar.trim();
  if (primary.isNotEmpty) return primary;
  return english ? ar.trim() : en.trim();
}

String _donationTypeLabel(String type, {required bool english}) => switch (type) {
      DonationMethodTypes.bank => english ? 'Bank transfer' : 'تحويل بنكي',
      DonationMethodTypes.instapay => english ? 'InstaPay' : 'إنستاباي',
      DonationMethodTypes.vodafoneCash => english ? 'Vodafone Cash' : 'فودافون كاش',
      DonationMethodTypes.wallet => english ? 'Mobile wallet' : 'محفظة إلكترونية',
      _ => english ? 'Other method' : 'وسيلة أخرى',
    };

String _formatDonationMethodSummary(DonationMethod method, {required bool english}) {
  final value = ltrIsolate(method.value);
  if (value.isEmpty) return '';
  final customLabel = _pickDonationText(method.labelAr, method.labelEn, english: english);
  final label = customLabel.isNotEmpty ? customLabel : _donationTypeLabel(method.type, english: english);
  final iban = ltrIsolate(method.iban);
  final notes = _pickDonationText(method.notesAr, method.notesEn, english: english);
  return [
    '• $label: $value',
    if (iban.isNotEmpty) 'IBAN: $iban',
    if (notes.isNotEmpty) notes,
  ].join('\n');
}

/// Formats a localized, BiDi-safe plain-text summary of [category]'s official
/// transfer methods for chat sharing or clipboard copy, isolating account
/// numbers, IBANs, handles, and URLs with [ltrIsolate] and omitting empty fields.
String formatDonationShareSummary(
  DonationCategory category, {
  bool english = false,
  String? pageUrl,
}) {
  final header = [
    _pickDonationText(category.titleAr, category.titleEn, english: english),
    _pickDonationText(category.descAr, category.descEn, english: english),
    _pickDonationText(category.warningAr, category.warningEn, english: english),
  ].where((line) => line.isNotEmpty).join('\n');

  final methodBlocks = category.methods
      .map((m) => _formatDonationMethodSummary(m, english: english))
      .where((block) => block.isNotEmpty);

  final isolatedUrl = ltrIsolate(pageUrl ?? '');
  return [
    if (header.isNotEmpty) header,
    ...methodBlocks,
    if (isolatedUrl.isNotEmpty) isolatedUrl,
  ].join('\n\n');
}

/// Returns the localization key for a transfer method count (0, 1, 2, 3-10, 11+).
String donationMethodCountKey(int count) {
  if (count <= 0) return 'donationsMethodsCountZero';
  if (count == 1) return 'donationsMethodsCountOne';
  if (count == 2) return 'donationsMethodsCountTwo';
  if (count <= 10) return 'donationsMethodsCountFew';
  return 'donationsMethodsCountMany';
}

final _pureNumericGroupRe = RegExp(r'^[\d\s\-]+$');
final _ibanLikeRe = RegExp(r'^[A-Za-z]{2}\d{2}[A-Za-z0-9]{11,30}$');

String _groupInChunks(String compact, int size) {
  final buf = StringBuffer();
  for (var i = 0; i < compact.length; i++) {
    if (i > 0 && i % size == 0) buf.write(' ');
    buf.write(compact[i]);
  }
  return buf.toString();
}

/// Formats a donation transfer number for LTR display using Latin digits:
/// - IBANs in space-separated groups of 4 (`EG38 0019 ...`)
/// - Egyptian mobile numbers in `4-3-4` (`0100 123 4567`)
/// - Other long numeric account numbers (>= 8 digits) in groups of 4
/// URLs, handles (`@`), and short/non-numeric strings are returned trimmed.
String formatDonationDisplayValue(String raw, {bool isIban = false}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (isHttpsPaymentUrl(trimmed) || trimmed.contains('@')) return trimmed;

  final ibanCompact = normalizeDonationIban(trimmed);
  if (isIban || _ibanLikeRe.hasMatch(ibanCompact)) {
    return _groupInChunks(ibanCompact, 4);
  }

  final mobile = normalizeEgyptianMobile(trimmed);
  if (mobile != null) {
    return '${mobile.substring(0, 4)} ${mobile.substring(4, 7)} ${mobile.substring(7)}';
  }

  final normalized = normalizeDigits(trimmed);
  if (_pureNumericGroupRe.hasMatch(normalized)) {
    final digits = normalized.replaceAll(_ibanStripRe, '');
    if (digits.length >= 8) return _groupInChunks(digits, 4);
    return digits;
  }
  return trimmed;
}

/// Returns the raw, unspaced Latin-digit value to place on the clipboard
/// when copying a transfer method number or IBAN.
String donationRawCopyValue(String raw, {bool isIban = false}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (isHttpsPaymentUrl(trimmed) || trimmed.contains('@')) return trimmed;

  final ibanCompact = normalizeDonationIban(trimmed);
  if (isIban || _ibanLikeRe.hasMatch(ibanCompact)) return ibanCompact;

  final mobile = normalizeEgyptianMobile(trimmed);
  if (mobile != null) return mobile;

  final normalized = normalizeDigits(trimmed);
  if (_pureNumericGroupRe.hasMatch(normalized)) {
    return normalized.replaceAll(_ibanStripRe, '');
  }
  return trimmed;
}

/// Single unified church giving starter template for `/admin` `+ Add` (zero numbers).
List<Map<String, Object?>> donationCategoryTemplates() => [
      {
        'titleAr': 'التبرعات والعشور',
        'titleEn': 'Donations & Tithes',
        'descAr': '',
        'descEn': '',
        'warningAr': '',
        'warningEn': '',
        'methods': <String>[],
        'visible': true,
        'order': 0,
      },
    ];
