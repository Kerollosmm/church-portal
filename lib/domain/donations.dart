// Pure-Dart domain models and validators for categorized donations (`donations/{id}`).
// No Flutter / Firebase imports so business logic stays unit-testable and
// isolated from main.dart.js.

import 'bidi.dart' show ltrIsolate;
import 'features.dart' show Hideable, publicItems;
import 'media.dart' show MediaImage;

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

bool _hasOversizedMethodFields(DonationMethod m) =>
    m.labelAr.length > donationMethodLabelMax ||
    m.labelEn.length > donationMethodLabelMax ||
    m.value.length > donationMethodValueMax ||
    m.iban.length > donationMethodIbanMax ||
    m.notesAr.length > donationMethodNotesMax ||
    m.notesEn.length > donationMethodNotesMax;

String? _validateSingleDonationMethod(Object? item) {
  if (item is String && item.length > donationMethodEncodedMax) {
    return 'donationMethodTooLong';
  }
  final method = DonationMethod.fromStored(item);
  if (method == null) return 'donationMethodInvalid';
  if (_hasOversizedMethodFields(method)) return 'donationMethodFieldTooLong';
  if (method.encode().length > donationMethodEncodedMax) {
    return 'donationMethodTooLong';
  }
  return null;
}

/// Validates raw `methods` field from Firestore or the admin form.
/// Returns an error key or `null` if valid.
String? validateDonationMethods(Object? rawMethods) {
  if (rawMethods == null) return null;
  if (rawMethods is! List) return 'invalid';
  if (rawMethods.length > donationMaxMethods) return 'donationMethodsTooMany';
  for (final item in rawMethods) {
    final err = _validateSingleDonationMethod(item);
    if (err != null) return err;
  }
  return null;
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

/// Three empty starter category templates for `/admin` `+ Add` (zero numbers).
List<Map<String, Object?>> donationCategoryTemplates() => [
      {
        'titleAr': 'تبرعات عامة للكنيسة',
        'titleEn': 'General Church Donations',
        'descAr': '',
        'descEn': '',
        'warningAr': '',
        'warningEn': '',
        'methods': <String>[],
        'visible': true,
        'order': 0,
      },
      {
        'titleAr': 'بناء الكنيسة',
        'titleEn': 'Church Building',
        'descAr': '',
        'descEn': '',
        'warningAr': '',
        'warningEn': '',
        'methods': <String>[],
        'visible': true,
        'order': 1,
      },
      {
        'titleAr': 'خدمة إخوة الرب',
        'titleEn': 'Brethren of the Lord Ministry',
        'descAr': '',
        'descEn': '',
        'warningAr': '',
        'warningEn': '',
        'methods': <String>[],
        'visible': true,
        'order': 2,
      },
    ];
