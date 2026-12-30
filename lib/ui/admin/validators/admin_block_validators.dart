// Custom page block validators (heading, image, list, details) mirrored in firestore.rules.
import '../../../core/media_url.dart' show normalizeMediaUrlForStorage;
import '../../../domain/custom_content.dart'
    show
        BlockTypes,
        ListStyles,
        PageBlock,
        blockAccountPackedMax,
        blockTextMax,
        detailsBodyMax,
        detailsSummaryMax,
        listBlockMaxItems,
        listItemMax;
import '../../../domain/media.dart' show isValidImageUrl;
import 'admin_input_parsers.dart' show isValidUrl;

/// Validates a [BlockTypes.image] block URL: must be a valid HTTPS image URL
/// or a safe relative `/media/...` path (normalizing first-party URLs and
/// `media/...` paths first).
String? validateImageBlockUrl(String? raw) =>
    isValidImageUrl(normalizeMediaUrlForStorage(raw ?? '')) ? null : 'blockImageUrl';

/// Validates a [BlockTypes.button] / [BlockTypes.link] URL: required + valid URL or in-app path.
String? validateLinkBlockUrl(String? raw) {
  final v = (raw ?? '').trim();
  if (v.isEmpty) return 'required';
  return isValidUrl(v, allowPath: true, publicRouteOnly: true) ? null : 'invalidPublicUrl';
}

/// Validates a heading block in custom pages: Arabic heading text is required.
String? validateHeadingBlock(Map<String, String> row, String blockType) {
  if (blockType == BlockTypes.heading && (row['textAr'] ?? '').trim().isEmpty) {
    return 'required';
  }
  return null;
}

/// Validates a paragraph block: at least one of Arabic or English text must be non-empty.
String? validateParagraphBlock(Map<String, String> row, String blockType) {
  if (blockType != BlockTypes.paragraph) return null;
  final ar = (row['textAr'] ?? '').trim();
  final en = (row['textEn'] ?? '').trim();
  return (ar.isEmpty && en.isEmpty) ? 'blockParagraphRequired' : null;
}

int _packedDonationTextLen(String notes, String warning) {
  final n = _cleanBlockText(notes);
  final w = _cleanBlockText(warning);
  return w.isEmpty ? n.length : n.length + 1 + w.length;
}

bool _donationTextExceedsCap(String notes, String warning) =>
    _packedDonationTextLen(notes, warning) > blockTextMax;

/// Validates a donation block: at least one payment method, warning, or note
/// must be non-empty, and packed notes+warning must fit [blockTextMax].
String? validateDonationBlock(Map<String, String> row, String blockType) {
  if (blockType != BlockTypes.donation) return null;
  const keys = ['bank', 'account', 'iban', 'instapay', 'wallet', 'textAr', 'textEn', 'warningAr', 'warningEn'];
  if (!keys.any((k) => (row[k] ?? '').trim().isNotEmpty)) return 'blockDonationRequired';
  final arTooLong = _donationTextExceedsCap(row['textAr'] ?? '', row['warningAr'] ?? '');
  final enTooLong = _donationTextExceedsCap(row['textEn'] ?? '', row['warningEn'] ?? '');
  return (arTooLong || enTooLong) ? 'blockDonationNotesWarningTooLong' : null;
}

/// One validation issue inside a [BlockTypes.list] block.
typedef ListBlockIssue = ({int? itemIndex, bool isEn, String code});

String _cleanBlockText(String raw) =>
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
  _collectArListItemIssues(issues, arItems);
  _collectEnListItemIssues(issues, enItems);
  if (style.isNotEmpty && !ListStyles.all.contains(style)) {
    issues.add((itemIndex: null, isEn: false, code: 'invalid'));
  }
  return issues;
}

void _collectArListItemIssues(List<ListBlockIssue> issues, List<String> arItems) {
  for (var i = 0; i < arItems.length; i++) {
    final clean = _cleanBlockText(arItems[i]);
    if (clean.isEmpty) {
      issues.add((itemIndex: i, isEn: false, code: 'blockListItemRequired'));
    } else if (clean.length > listItemMax) {
      issues.add((itemIndex: i, isEn: false, code: 'blockListItemTooLong'));
    }
  }
}

void _collectEnListItemIssues(List<ListBlockIssue> issues, List<String> enItems) {
  for (var i = 0; i < enItems.length; i++) {
    if (_cleanBlockText(enItems[i]).length > listItemMax) {
      issues.add((itemIndex: i, isEn: true, code: 'blockListItemTooLong'));
    }
  }
}

/// One validation issue inside a [BlockTypes.details] block.
typedef DetailsBlockIssue = ({String? field, bool isEn, String code});

typedef _DetailsPartSpec = ({String field, int maxLength, String requiredCode, String tooLongCode});

const _summarySpec = (
  field: 'summary',
  maxLength: detailsSummaryMax,
  requiredCode: 'blockDetailsSummaryRequired',
  tooLongCode: 'blockDetailsSummaryTooLong',
);

const _bodySpec = (
  field: 'body',
  maxLength: detailsBodyMax,
  requiredCode: 'blockDetailsBodyRequired',
  tooLongCode: 'blockDetailsBodyTooLong',
);

/// Validates a [BlockTypes.details] block's summary and body against the limits
/// mirrored in `firestore.rules` (`validDetailsBlock`).
List<DetailsBlockIssue> validateDetailsBlock({
  required String summaryAr,
  required String bodyAr,
  String summaryEn = '',
  String bodyEn = '',
}) {
  final issues = <DetailsBlockIssue>[];
  _collectRequiredDetailsPart(issues, summaryAr, _summarySpec);
  _collectRequiredDetailsPart(issues, bodyAr, _bodySpec);
  _collectOptionalDetailsPart(issues, summaryEn, _summarySpec);
  _collectOptionalDetailsPart(issues, bodyEn, _bodySpec);
  return issues;
}

void _collectRequiredDetailsPart(List<DetailsBlockIssue> issues, String raw, _DetailsPartSpec spec) {
  final clean = _cleanBlockText(raw);
  if (clean.isEmpty) {
    issues.add((field: spec.field, isEn: false, code: spec.requiredCode));
  } else if (clean.length > spec.maxLength) {
    issues.add((field: spec.field, isEn: false, code: spec.tooLongCode));
  }
}

void _collectOptionalDetailsPart(List<DetailsBlockIssue> issues, String raw, _DetailsPartSpec spec) {
  if (_cleanBlockText(raw).length > spec.maxLength) {
    issues.add((field: spec.field, isEn: true, code: spec.tooLongCode));
  }
}

/// Validates encoded `pages.blocks` entries; returns the first error key or null.
String? validatePageBlocks(Object? rawBlocks) {
  if (rawBlocks is! List) return null;
  for (final raw in rawBlocks) {
    final b = PageBlock.fromStored(raw);
    if (b == null) continue;
    final err = _validatePageBlock(b);
    if (err != null) return err;
  }
  return null;
}

String? _validatePageBlock(PageBlock b) => switch (b.type) {
      BlockTypes.heading => b.textAr.trim().isEmpty ? 'blockHeadingRequired' : null,
      BlockTypes.paragraph =>
        (b.textAr.trim().isEmpty && b.textEn.trim().isEmpty) ? 'blockParagraphRequired' : null,
      BlockTypes.button || BlockTypes.link => validateLinkBlockUrl(b.url),
      BlockTypes.image => isValidImageUrl(b.url) ? null : 'blockImageUrl',
      BlockTypes.donation => _validateDonationPageBlock(b),
      BlockTypes.list => _validateListPageBlock(b),
      BlockTypes.details => _validateDetailsPageBlock(b),
      _ => null,
    };

bool _hasAnyNonEmpty(List<String> values) => values.any((v) => v.isNotEmpty);

String? _validateDonationPageBlock(PageBlock b) {
  if (b.isEmpty) return 'blockDonationRequired';
  if (b.account.length > blockAccountPackedMax) return 'invalid';
  if (b.textAr.length > blockTextMax || b.textEn.length > blockTextMax) {
    return 'blockDonationNotesWarningTooLong';
  }
  return null;
}

bool _isInvalidOptionalDetailsEn(PageBlock b) =>
    b.textEn.isNotEmpty && b.textEn.split(PageBlock.listSeparator).length != 2;

String? _validateListPageBlock(PageBlock b) {
  if (_hasAnyNonEmpty([b.url, b.instapay, b.wallet])) return 'invalid';
  final rawAr = b.textAr.isEmpty ? const <String>[] : b.textAr.split(PageBlock.listSeparator);
  final rawEn = b.textEn.isEmpty ? const <String>[] : b.textEn.split(PageBlock.listSeparator);
  final issues = validateListBlock(arItems: rawAr, enItems: rawEn, style: b.account);
  return issues.isEmpty ? null : issues.first.code;
}

String? _validateDetailsPageBlock(PageBlock b) {
  if (_hasAnyNonEmpty([b.url, b.account, b.instapay, b.wallet])) {
    return 'invalid';
  }
  if (b.textAr.split(PageBlock.listSeparator).length != 2) return 'invalid';
  if (_isInvalidOptionalDetailsEn(b)) return 'invalid';
  final d = b.details;
  final issues = validateDetailsBlock(
    summaryAr: d.summaryAr,
    bodyAr: d.bodyAr,
    summaryEn: d.summaryEn,
    bodyEn: d.bodyEn,
  );
  return issues.isEmpty ? null : issues.first.code;
}
