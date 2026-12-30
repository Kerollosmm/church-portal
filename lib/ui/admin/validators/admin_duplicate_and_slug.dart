// Slug generation, trash slug resolution, and document duplication defaults.
import '../../../data/admin_repository.dart' show AdminDoc;
import '../../../domain/admin_serialization.dart';
import '../../../domain/cairo_time.dart';
import '../../../domain/custom_content.dart' show PageBlock, PagePlacements, isValidSlug, slugMaxLength;
import '../../../domain/media.dart' show MediaImage, MediaSource, allMediaContentCollections;
import '../../../domain/models.dart' show isSoftDeleted;
import '../../../domain/rules.dart' show normalizeDigits;
import '../admin_schema.dart' show collectionById;
import 'admin_editor_helpers.dart' show deepCopyValue;
import 'admin_input_parsers.dart' show dateRe, daysInMonth, formatPickedDate, isValidDate;

const _arabicSlugMap = <String, String>{
  'ا': 'a', 'أ': 'a', 'إ': 'a', 'آ': 'a', 'ى': 'a',
  'ب': 'b', 'ت': 't', 'ة': 't', 'ث': 'th',
  'ج': 'g', 'ح': 'h', 'خ': 'kh',
  'د': 'd', 'ذ': 'dh', 'ر': 'r', 'ز': 'z',
  'س': 's', 'ش': 'sh', 'ص': 's', 'ض': 'd',
  'ط': 't', 'ظ': 'z', 'ع': 'a', 'غ': 'gh',
  'ف': 'f', 'ق': 'q', 'ك': 'k', 'ل': 'l',
  'م': 'm', 'ن': 'n', 'ه': 'h', 'و': 'w', 'ؤ': 'w',
  'ي': 'y', 'ئ': 'y', 'ء': '',
};

final _edgeHyphenRe = RegExp(r'^-+|-+$');
final _diacriticTatweelRe = RegExp(r'[\u0640\u064B-\u065F\u0670]');
final _nonSlugCharsRe = RegExp(r'[^a-z0-9]+');
final _copySuffixRe = RegExp(r'-copy(?:-\d+)?$');

String _fitSlug(String s, int maxLen) {
  var out = s.length > maxLen ? s.substring(0, maxLen) : s;
  out = out.replaceAll(_edgeHyphenRe, '');
  return out.isEmpty ? 'page' : out;
}

/// Deterministic URL slug generated from an Arabic or Latin [title], always
/// satisfying [isValidSlug] and unique against [taken] (P1-14).
String slugFromTitle(String title, {required Set<String> taken}) {
  final normalized = normalizeDigits(title).replaceAll(_diacriticTatweelRe, '');
  final buf = StringBuffer();
  for (final rune in normalized.runes) {
    final ch = String.fromCharCode(rune);
    buf.write(_arabicSlugMap[ch] ?? ch.toLowerCase());
  }
  final cleaned = buf
      .toString()
      .replaceAll(_nonSlugCharsRe, '-')
      .replaceAll(_edgeHyphenRe, '');
  final base = _fitSlug(cleaned.isEmpty ? 'page' : cleaned, slugMaxLength);
  if (!taken.contains(base)) return base;
  for (var n = 2;; n++) {
    final suffix = '-$n';
    final candidate = '${_fitSlug(base, slugMaxLength - suffix.length)}$suffix';
    if (!taken.contains(candidate)) return candidate;
  }
}

/// Collections that support duplicating an item into an unsaved draft.
const duplicatableCollections = {'pages', 'liturgies', 'meetings', 'alerts', 'seasons', 'entries'};

/// Result of preparing unsaved defaults for duplicating a document.
typedef DuplicatePageResult = ({
  Map<String, Object?> defaults,
  bool droppedOwnedImage,
  bool droppedDonationBlocks,
});
typedef DuplicateDocResult = DuplicatePageResult;

/// Result of checking a trashed `pages` / `categories` doc's slug against
/// currently live slugs before restoring it from «المحذوفات مؤخرًا».
typedef RestoreSlugResolution = ({
  bool collided,
  String originalSlug,
  String proposedSlug,
});

/// Resolves a safe `slug` when restoring a soft-deleted `pages` or `categories`
/// document. When [originalSlug] is valid and absent from [takenSlugs], returns
/// `collided: false`; otherwise proposes a unique valid slug.
RestoreSlugResolution resolveRestoreSlug(
  Map<String, dynamic> data, {
  required Set<String> takenSlugs,
}) {
  final original = (data['slug'] is String ? data['slug'] as String : '').trim();
  final title = [
    data['titleAr'],
    data['nameAr'],
    data['titleEn'],
    data['nameEn'],
  ].whereType<String>().map((s) => s.trim()).firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final valid = isValidSlug(original);
  final collided = valid && takenSlugs.contains(original);
  if (valid && !collided) {
    return (collided: false, originalSlug: original, proposedSlug: original);
  }
  final proposed = valid ? slugFromTitle(original, taken: takenSlugs) : slugFromTitle(title, taken: takenSlugs);
  return (collided: true, originalSlug: original, proposedSlug: proposed);
}

typedef _TitleAffix = ({String text, String affix, int maxLen, bool isPrefix});

String _affixTitle(_TitleAffix spec) {
  final trimmed = spec.text.trim();
  if (trimmed.isEmpty) return '';
  if (spec.isPrefix) {
    final combined = trimmed.startsWith(spec.affix) ? trimmed : '${spec.affix}$trimmed';
    return combined.length > spec.maxLen ? combined.substring(0, spec.maxLen) : combined;
  }
  if (trimmed.endsWith(spec.affix)) {
    return trimmed.length > spec.maxLen ? trimmed.substring(0, spec.maxLen) : trimmed;
  }
  final maxBase = spec.maxLen - spec.affix.length;
  final base = maxBase <= 0 ? '' : (trimmed.length > maxBase ? trimmed.substring(0, maxBase).trimRight() : trimmed);
  final combined = '$base${spec.affix}';
  return combined.length > spec.maxLen ? combined.substring(0, spec.maxLen) : combined;
}

({Map<String, dynamic>? image, bool droppedOwned}) _copyDuplicateImage(Object? rawImg) {
  final img = MediaImage.fromMap(rawImg);
  if (img != null && img.source == MediaSource.url) {
    return (image: img.toMap(), droppedOwned: false);
  }
  final droppedOwned =
      rawImg is Map && (rawImg['source'] == MediaSource.inline || rawImg['source'] == MediaSource.storage);
  return (image: null, droppedOwned: droppedOwned);
}

/// Returns a deep copy of [source] with document identity and audit metadata
/// (`id`, `updatedAt`, `updatedBy`, `createdAt`, `deletedAt`) removed.
Map<String, dynamic> stripDocMeta(Map<String, dynamic> source) {
  const stripped = {'id', 'updatedAt', 'updatedBy', 'createdAt', 'deletedAt'};
  return <String, dynamic>{
    for (final e in source.entries)
      if (!stripped.contains(e.key)) e.key: deepCopyValue(e.value),
  };
}

/// Shifts [value] (`DateTime` or ISO-8601 string) by +1 year on the
/// Africa/Cairo calendar, preserving Cairo wall-clock time across DST changes
/// and clamping Feb 29 to Feb 28 in non-leap years.
DateTime? shiftCairoYear(Object? value) {
  final dt = switch (value) {
    final DateTime d => d,
    final String s when s.trim().isNotEmpty => DateTime.tryParse(s.trim()),
    _ => null,
  };
  if (dt == null) return null;
  final c = CairoTime.fromInstant(dt);
  final targetYear = c.year + 1;
  final targetDay = c.day.clamp(1, daysInMonth(targetYear, c.month));
  return CairoTime.at(targetYear, c.month, targetDay, c.hour * 60 + c.minute).toUtc();
}

String? _shiftSingleDate(Object? item) {
  if (item is! String) return null;
  final norm = normalizeDigits(item.trim());
  final m = dateRe.firstMatch(norm);
  if (m == null || !isValidDate(norm)) return null;
  final y = int.parse(m[1]!) + 1;
  final mo = int.parse(m[2]!);
  final d = int.parse(m[3]!).clamp(1, daysInMonth(y, mo));
  return formatPickedDate(y, mo, d);
}

/// Shifts a season's `replaceDates` (`YYYY-MM-DD` strings) by +1 year,
/// clamping Feb 29 to Feb 28 in non-leap years and deduplicating/sorting.
List<String> shiftReplaceDatesYear(Object? raw) {
  if (raw is! List) return const [];
  final shifted = <String>{
    for (final item in raw) ?_shiftSingleDate(item),
  };
  return shifted.toList()..sort();
}

typedef _SlugCandidate = ({String rawSlug, String fallbackTitle, Set<String> taken});

String _duplicateSlug(_SlugCandidate input) {
  final trimmed = input.rawSlug.trim();
  if (!isValidSlug(trimmed)) return slugFromTitle(input.fallbackTitle, taken: input.taken);
  final stripped = trimmed.replaceFirst(_copySuffixRe, '');
  final stem = stripped.isEmpty ? trimmed : stripped;
  final first = '${_fitSlug(stem, slugMaxLength - 5)}-copy';
  if (!input.taken.contains(first)) return first;
  for (var n = 2;; n++) {
    final suffix = '-copy-$n';
    final candidate = '${_fitSlug(stem, slugMaxLength - suffix.length)}$suffix';
    if (!input.taken.contains(candidate)) return candidate;
  }
}

/// Builds safe initial field values for duplicating a `pages` document:
/// resets `visible` and `featured` to false, avoids double-prefixing titles,
/// reserves a unique valid slug against [takenSlugs], deep-copies blocks, and
/// drops uploaded/storage cover images so the original retains ownership.
DuplicatePageResult buildDuplicatePageDefaults(
  Map<String, dynamic> source, {
  required Set<String> takenSlugs,
  bool stripDonationBlocks = false,
}) {
  final titleAr = _affixTitle((
    text: source['titleAr'] is String ? source['titleAr'] as String : '',
    affix: 'نسخة من ',
    maxLen: 200,
    isPrefix: true,
  ));
  final titleEn = _affixTitle((
    text: source['titleEn'] is String ? source['titleEn'] as String : '',
    affix: 'Copy of ',
    maxLen: 200,
    isPrefix: true,
  ));
  final subtitleAr = source['subtitleAr'] is String ? (source['subtitleAr'] as String).trim() : '';
  final subtitleEn = source['subtitleEn'] is String ? (source['subtitleEn'] as String).trim() : '';
  final rawPlacement = source['placement'] is String ? source['placement'] as String : '';
  final placement = PagePlacements.all.contains(rawPlacement)
      ? rawPlacement
      : (source['showInNav'] == true ? PagePlacements.nav : PagePlacements.link);
  final categoryId = source['categoryId'] is String ? source['categoryId'] as String : '';
  final order = source['order'] is int
      ? source['order'] as int
      : (source['order'] is num ? (source['order'] as num).toInt() : 0);
  var droppedDonationBlocks = false;
  final blocks = <dynamic>[];
  for (final b in (source['blocks'] is List ? source['blocks'] as List : const [])) {
    if (stripDonationBlocks && PageBlock.fromStored(b)?.isDonation == true) {
      droppedDonationBlocks = true;
      continue;
    }
    if (b is String) {
      blocks.add(b);
    } else if (b is Map) {
      blocks.add(Map<String, dynamic>.from(b));
    }
  }

  // MediaImage.ownedMediaId only covers inline; check source explicitly so both
  // inline and storage covers are dropped while external https URLs stay intact.
  final imgCopy = _copyDuplicateImage(source['image']);
  final slug = _duplicateSlug((
    rawSlug: source['slug'] is String ? source['slug'] as String : '',
    fallbackTitle: titleAr.isEmpty ? titleEn : titleAr,
    taken: takenSlugs,
  ));

  return (
    defaults: <String, Object?>{
      'titleAr': titleAr,
      'titleEn': titleEn,
      'subtitleAr': subtitleAr,
      'subtitleEn': subtitleEn,
      'image': imgCopy.image,
      'blocks': blocks,
      'placement': placement,
      'categoryId': categoryId,
      'showInNav': placement == PagePlacements.nav,
      'featured': false,
      'visible': false,
      'slug': slug,
      'order': order,
    },
    droppedOwnedImage: imgCopy.droppedOwned,
    droppedDonationBlocks: droppedDonationBlocks,
  );
}

bool _copyDuplicateCover(Map<String, dynamic> data, String collection) {
  if (!data.containsKey('image')) return false;
  if (!allMediaContentCollections.contains(collection)) {
    data.remove('image');
    return false;
  }
  final imgCopy = _copyDuplicateImage(data['image']);
  data['image'] = imgCopy.image;
  return imgCopy.droppedOwned;
}

bool _copyDuplicateGallery(Map<String, dynamic> data) {
  final rawGallery = data['gallery'];
  if (rawGallery is! List) return false;
  var droppedOwned = false;
  final copiedGallery = <Map<String, dynamic>>[];
  for (final raw in rawGallery) {
    final imgCopy = _copyDuplicateImage(raw);
    if (imgCopy.image != null) copiedGallery.add(imgCopy.image!);
    droppedOwned = droppedOwned || imgCopy.droppedOwned;
  }
  data['gallery'] = copiedGallery;
  return droppedOwned;
}

bool _copyDuplicateMedia(Map<String, dynamic> data, String collection) {
  final droppedCover = _copyDuplicateCover(data, collection);
  final droppedGallery = _copyDuplicateGallery(data);
  return droppedCover || droppedGallery;
}

void _applyDuplicateTitlesAndSlug(
  Map<String, dynamic> data,
  String collection,
  Set<String> takenSlugs,
) {
  final (arKey, enKey) = switch (collection) {
    'liturgies' || 'meetings' || 'seasons' => ('nameAr', 'nameEn'),
    _ => ('titleAr', 'titleEn'),
  };
  if (data.containsKey(arKey)) {
    data[arKey] = _affixTitle((
      text: data[arKey] is String ? data[arKey] as String : '',
      affix: ' (نسخة)',
      maxLen: 300,
      isPrefix: false,
    ));
  }
  if (data.containsKey(enKey)) {
    data[enKey] = _affixTitle((
      text: data[enKey] is String ? data[enKey] as String : '',
      affix: ' (copy)',
      maxLen: 300,
      isPrefix: false,
    ));
  }
  final colDef = collectionById(collection);
  final hasSlug = colDef?.fields.any((f) => f.slug) ?? false;
  if (!hasSlug) {
    data.remove('slug');
    return;
  }
  final arTitle = '${data[arKey] ?? ''}';
  final fallbackTitle = arTitle.trim().isNotEmpty ? arTitle : '${data[enKey] ?? ''}';
  data['slug'] = _duplicateSlug((
    rawSlug: data['slug'] is String ? data['slug'] as String : '',
    fallbackTitle: fallbackTitle,
    taken: takenSlugs,
  ));
}

void _shiftSeasonDuplicateDates(Map<String, dynamic> data) {
  data['announceUpcoming'] = false;
  for (final key in const ['announceFrom', 'startsAt', 'endsAt']) {
    if (data[key] != null) data[key] = shiftCairoYear(data[key]);
  }
  if (data.containsKey('replaceDates')) {
    data['replaceDates'] = shiftReplaceDatesYear(data['replaceDates']);
  }
}

/// Builds safe initial field values for duplicating a document in [collection]:
/// delegates `pages` to [buildDuplicatePageDefaults]; for `liturgies`,
/// `meetings`, `alerts`, `seasons`, and `entries`, strips identity/audit keys,
/// appends « (نسخة)» / " (copy)" to the Arabic/English title or name, forces
/// `visible: false` (where present) and `active: false` (`alerts`, `seasons`),
/// keeps external URL images while dropping owned inline/storage references,
/// shifts `seasons` dates (`startsAt`, `endsAt`, `replaceDates`) by +1 year,
/// and clears stale `sample` and schedule (`startsAt`, `endsAt`) fields on
/// `entries`.
DuplicateDocResult buildDuplicateDocDefaults(
  String collection,
  Map<String, dynamic> source, {
  Set<String> takenSlugs = const {},
  bool stripDonationBlocks = false,
}) {
  if (collection == 'pages') {
    return buildDuplicatePageDefaults(
      source,
      takenSlugs: takenSlugs,
      stripDonationBlocks: stripDonationBlocks,
    );
  }
  final data = stripDocMeta(source);
  final droppedOwnedImage = _copyDuplicateMedia(data, collection);
  _applyDuplicateTitlesAndSlug(data, collection, takenSlugs);

  final colDef = collectionById(collection);
  if (colDef?.hasVisible ?? const {'liturgies', 'meetings', 'alerts', 'entries'}.contains(collection)) {
    data['visible'] = false;
  }
  if (collection == 'alerts' || collection == 'seasons') {
    data['active'] = false;
  }
  if (collection == 'seasons') {
    _shiftSeasonDuplicateDates(data);
  }
  if (collection == 'entries') {
    data['sample'] = false;
    data.remove('startsAt');
    data.remove('endsAt');
  }

  return (
    defaults: Map<String, Object?>.from(data),
    droppedOwnedImage: droppedOwnedImage,
    droppedDonationBlocks: false,
  );
}

/// Slugs currently reserved by other documents in the same collection
/// (includes hidden docs and locally undoable soft-deletes; ignores
/// non-pending soft-deletes and trims whitespace).
Set<String> collectTakenSlugs(
  Iterable<AdminDoc> docs, {
  String? excludeId,
  bool Function(String id)? isPendingDelete,
}) =>
    {
      for (final x in docs)
        if (x.id != excludeId &&
            (!isSoftDeleted(x.data) || (isPendingDelete?.call(x.id) ?? false)) &&
            x.data['slug'] is String)
          if ((x.data['slug'] as String).trim() case final slug when slug.isNotEmpty) slug,
    };
