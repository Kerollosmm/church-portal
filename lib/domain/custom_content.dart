// Admin-defined categories (sections) with their items, and custom pages
// (ADR-027). Pure Dart: no Flutter / Firebase imports.
//
// * `categories/{id}`: a public category (its own page at /section/<slug>).
// * `entries/{id}`: an item assigned to a category (`categoryId`).
// * `pages/{id}`: a generic page (/page/<slug>) built from ordered blocks.
//
// The built-in sections (meetings, activities…) are NOT migrated:
// they keep their own collections, fields and pages and coexist with these
// (see ADR-027 in docs/memory-bank/10-decisions-and-history.md).

import 'features.dart' show FeatureSettings, Hideable, Sections, sectionsForPath;
import 'media.dart';

String _s(Object? v) => v is String ? v : (v == null ? '' : v.toString());
bool _b(Object? v, bool def) => v is bool ? v : def;
int _i(Object? v) => v is int ? v : (v is num ? v.toInt() : 0);
DateTime? _dateTime(Object? v) {
  if (v is DateTime) return v;
  if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
  if (v is int) return DateTime.fromMillisecondsSinceEpoch(v, isUtc: true);
  return null;
}

/// Whether an optional `[startsAt, endsAt]` display window contains [now].
///
/// When [now] is `null`, returns `true` so callers/tests that omit a clock
/// retain the unscheduled-check behavior. Both bounds are inclusive.
bool isWithinSchedule(DateTime? startsAt, DateTime? endsAt, DateTime? now) {
  if (now == null) return true;
  if (startsAt != null && now.isBefore(startsAt)) return false;
  if (endsAt != null && now.isAfter(endsAt)) return false;
  return true;
}

/// Boundary state key for loaded scheduled custom pages and category entries.
///
/// Only changes when [now] crosses an actual `startsAt` (`>=`) or `endsAt`
/// (`>`) of a loaded item, allowing [nowProvider.select] to avoid 30s rebuild
/// churn on `AppShell` and `HomePage`.
String customScheduleStateKey({
  Iterable<CustomPage> pages = const [],
  Iterable<CategoryEntry> entries = const [],
  required DateTime now,
}) {
  final buf = StringBuffer();
  for (final p in pages) {
    if (p.startsAt != null || p.endsAt != null) {
      buf.write(
        'p:${p.id}:${p.startsAt != null && !now.isBefore(p.startsAt!) ? 1 : 0}'
        ':${p.endsAt != null && now.isAfter(p.endsAt!) ? 1 : 0};',
      );
    }
  }
  for (final e in entries) {
    if (e.startsAt != null || e.endsAt != null) {
      buf.write(
        'e:${e.id}:${e.startsAt != null && !now.isBefore(e.startsAt!) ? 1 : 0}'
        ':${e.endsAt != null && now.isAfter(e.endsAt!) ? 1 : 0};',
      );
    }
  }
  return buf.toString();
}

/// URL slugs: lower-case latin letters / digits joined by single hyphens.
const slugMaxLength = 60;
final _slugRe = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

bool isValidSlug(String s) => s.length <= slugMaxLength && _slugRe.hasMatch(s);

/// Public path of a category / a custom page.
String categoryPath(String slug) => '/section/$slug';
String customPagePath(String slug) => '/page/$slug';

/// True when [url] is an in-app path (starts with a single `/`, not `//`).
bool isInternalAppLink(String url) {
  final l = url.trim();
  return l.startsWith('/') && !l.startsWith('//');
}

const _knownExactRoutes = <String>{
  '/',
  '/about',
  '/mass-schedule',
  '/church-education',
  '/church-activities',
  '/public-services',
  '/donations',
  '/contact',
  '/search',
  '/notifications',
  '/notifications/battery',
  '/readings',
  '/ask',
  '/news',
};

const _detailRoutePrefixes = <String>[
  '/church-education/',
  '/church-activities/',
  '/public-services/',
  '/about/priests/',
  '/about/saints/',
  '/about/milestones/',
];

final _readingsDateRe = RegExp(r'^/readings/\d{4}-\d{2}-\d{2}$');

String _canonicalInternalPath(String path) => switch (path) {
      '/activities' => '/church-activities',
      '/priests' => '/about',
      '/notices' => '/notifications',
      '/page/donations' => '/donations',
      _ => path,
    };

String _stripTrailingSlashes(String path) {
  var out = path;
  while (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

bool _isKnownDetailRoute(String path) {
  for (final prefix in _detailRoutePrefixes) {
    if (!path.startsWith(prefix)) continue;
    final id = path.substring(prefix.length);
    return id.isNotEmpty && !id.contains('/');
  }
  return false;
}

bool _isValidCustomTargetPath(String path) {
  if (path.startsWith('/page/')) {
    final slug = path.substring('/page/'.length);
    return !slug.contains('/') && isValidSlug(slug);
  }
  if (path.startsWith('/section/')) {
    final slug = path.substring('/section/'.length);
    return !slug.contains('/') && isValidSlug(slug);
  }
  return false;
}

bool _isKnownPublicRoute(String path) =>
    _knownExactRoutes.contains(path) ||
    _isValidCustomTargetPath(path) ||
    _readingsDateRe.hasMatch(path) ||
    _isKnownDetailRoute(path);

/// Canonicalizes an internal in-app path (stripping trailing slashes, mapping
/// legacy aliases `/activities`, `/priests`, `/notices`, `/donations`, and
/// rejecting unknown, admin, or malformed routes).
///
/// Returns `null` when [raw] is not a recognized public internal route. When
/// [preserveQuery] is true, any `?query` and `#fragment` from [raw] are kept.
String? canonicalRoute(String raw, {bool preserveQuery = false}) {
  final trimmed = raw.trim();
  if (!isInternalAppLink(trimmed) || trimmed.contains(' ') || trimmed.contains('\\')) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  final path = _stripTrailingSlashes(uri.path);
  if (path.isEmpty || path.contains('//') || path.contains('..')) return null;
  final canonical = _canonicalInternalPath(path);
  if (!_isKnownPublicRoute(canonical)) return null;
  if (!preserveQuery) return canonical;
  final q = uri.hasQuery ? '?${uri.query}' : '';
  final f = uri.hasFragment ? '#${uri.fragment}' : '';
  return '$canonical$q$f';
}

/// Whether a custom [page]'s parent section (when `effectivePlacement ==
/// PagePlacements.section`) is publicly visible given [features] and optional
/// loaded public [categories].
///
/// Standalone (`nav` or `link`) pages always return `true`. Section-placed
/// pages targeting a built-in section require `features.routeEnabled(...)`
/// (covering both section toggles and active season presets). Section-placed
/// pages targeting a custom category require `Sections.customSections` to be
/// enabled and, when [categories] is provided, a matching visible usable
/// category.
bool isPageParentVisible(
  CustomPage page, {
  required FeatureSettings features,
  Iterable<CustomCategory>? categories,
}) {
  if (page.effectivePlacement != PagePlacements.section) return true;
  final cid = page.categoryId.trim();
  if (cid.isEmpty) return true;
  final builtInPath = BuiltInSections.pathFor(cid);
  if (builtInPath != null) {
    return features.routeEnabled(builtInPath);
  }
  if (!features.enabled(Sections.customSections)) return false;
  if (categories == null) return true;
  return publicCategories(categories).any((c) => c.id == cid);
}

bool _customTargetExists(
  String path, {
  required FeatureSettings features,
  Iterable<CustomPage>? pages,
  Iterable<CustomCategory>? categories,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
}) {
  if (path.startsWith('/page/')) {
    final slug = path.substring('/page/'.length);
    if (pageSlugs != null && !pageSlugs.contains(slug)) return false;
    if (pages == null) return true;
    for (final p in pages) {
      if (p.slug == slug) {
        return isPageParentVisible(p, features: features, categories: categories);
      }
    }
    return false;
  }
  if (path.startsWith('/section/')) {
    final slug = path.substring('/section/'.length);
    if (categorySlugs != null) return categorySlugs.contains(slug);
    return categories == null || categories.any((c) => c.slug == slug);
  }
  return true;
}

/// Validates and canonicalizes a public link ([raw]) against [features] and
/// optional loaded public [pages] / [categories] (or O(1) [pageSlugs] /
/// [categorySlugs]). Returns `null` when [raw] is empty, an unknown or
/// disabled internal route, or targets a hidden/missing custom page or section.
/// External links are returned trimmed unchanged.
String? resolvePublicLink(
  String raw, {
  required FeatureSettings features,
  Iterable<CustomPage>? pages,
  Iterable<CustomCategory>? categories,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (!isInternalAppLink(trimmed)) return trimmed;

  final path = canonicalRoute(trimmed);
  if (path == null || !features.routeEnabled(path)) return null;
  final exists = _customTargetExists(
    path,
    features: features,
    pages: pages,
    categories: categories,
    pageSlugs: pageSlugs,
    categorySlugs: categorySlugs,
  );
  if (!exists) return null;
  return canonicalRoute(trimmed, preserveQuery: true);
}

/// Returns whether any link in [rawLinks] canonicalizes to `/page/<slug>` or
/// `/section/<slug>` so public widgets can conditionally watch
/// `customPagesProvider` / `categoriesProvider` with zero extra reads when no
/// custom links are displayed.
({bool pages, bool categories}) customLinkTargets(Iterable<String?> rawLinks) {
  var pages = false;
  var categories = false;
  for (final raw in rawLinks) {
    if (raw == null || raw.isEmpty) continue;
    final path = canonicalRoute(raw);
    if (path == null) continue;
    if (path.startsWith('/page/')) pages = true;
    if (path.startsWith('/section/')) categories = true;
    if (pages && categories) break;
  }
  return (pages: pages, categories: categories);
}

/// Why a non-empty [PageBlock] is hidden on a public custom page.
enum PageBlockHiddenReason {
  /// Image block hidden because site-wide images (`Sections.media`) are off.
  imagesDisabled,

  /// Button/link block whose URL is empty or not a valid public internal route.
  invalidLink,

  /// Button/link block targeting a section paused by an active seasonal preset
  /// (e.g. `/church-education` while `PresetOption.hideMeetings` is active).
  sectionPausedByPreset,

  /// Button/link block targeting a section turned off in site settings.
  sectionDisabled,

  /// Button/link block targeting a `/page/<slug>` that is missing, hidden, or
  /// outside its schedule.
  missingPageTarget,

  /// Button/link block targeting a `/section/<slug>` that is missing, hidden,
  /// or has no visible content.
  missingSectionTarget,
}

/// Returns the reason [block] would be hidden on a public custom page, or
/// `null` when it is visible.
///
/// Mirrors [resolvePublicLink] and serves as the single source of truth for
/// [isPageBlockVisible] and admin preview diagnostics.
PageBlockHiddenReason? pageBlockHiddenReason(
  PageBlock block, {
  required FeatureSettings features,
  Iterable<CustomPage>? pages,
  Iterable<CustomCategory>? categories,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
  DateTime? now,
}) {
  if (block.type == BlockTypes.image) {
    return features.showImages ? null : PageBlockHiddenReason.imagesDisabled;
  }
  if (block.type != BlockTypes.button && block.type != BlockTypes.link) {
    return null;
  }
  final trimmed = block.url.trim();
  if (trimmed.isEmpty) return PageBlockHiddenReason.invalidLink;
  if (!isInternalAppLink(trimmed)) return null;

  final path = canonicalRoute(trimmed);
  if (path == null) return PageBlockHiddenReason.invalidLink;

  if (!features.routeEnabled(path)) {
    final targetSections = sectionsForPath(path);
    final isMeetingsRoute = targetSections != null &&
        targetSections.length == 1 &&
        targetSections.first == Sections.meetings;
    if (isMeetingsRoute &&
        (features.meetingsHiddenByPreset ||
            (now != null && features.isMeetingsPausedByPresetAt(now)))) {
      return PageBlockHiddenReason.sectionPausedByPreset;
    }
    return PageBlockHiddenReason.sectionDisabled;
  }

  final exists = _customTargetExists(
    path,
    features: features,
    pages: pages,
    categories: categories,
    pageSlugs: pageSlugs,
    categorySlugs: categorySlugs,
  );
  if (!exists) {
    if (path.startsWith('/page/')) {
      return PageBlockHiddenReason.missingPageTarget;
    }
    if (path.startsWith('/section/')) {
      return PageBlockHiddenReason.missingSectionTarget;
    }
    return PageBlockHiddenReason.invalidLink;
  }
  return null;
}

/// Whether [block] should be rendered on a public custom page given [features]
/// and the loaded public [pages] / [categories] (or prebuilt [pageSlugs] /
/// [categorySlugs] sets for O(1) lookup). Internal button and link targets
/// whose route is unknown, disabled, or whose target `/page/<slug>` or
/// `/section/<slug>` does not exist (or is hidden) are hidden; external links
/// are unchanged.
bool isPageBlockVisible(
  PageBlock block, {
  required FeatureSettings features,
  Iterable<CustomPage>? pages,
  Iterable<CustomCategory>? categories,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
}) =>
    pageBlockHiddenReason(
      block,
      features: features,
      pages: pages,
      categories: categories,
      pageSlugs: pageSlugs,
      categorySlugs: categorySlugs,
    ) ==
    null;

/// Icons an admin can pick for a category (mapped to Material icons in the UI).
class CategoryIcons {
  CategoryIcons._();
  static const all = [
    'star', 'church', 'people', 'heart', 'book', 'music', 'medical', 'school', 'event', 'volunteer', 'donate', 'info', //
  ];
}

/// An admin-defined public category (section).
class CustomCategory implements Hideable {
  final String id, slug, nameAr, nameEn, introAr, introEn, icon;

  /// Default image display style of its items (ADR-023); '' = card.
  final String imageStyle;
  final bool showInNav;
  @override
  final bool visible;
  @override
  final int order;

  const CustomCategory({
    required this.id,
    required this.slug,
    required this.nameAr,
    this.nameEn = '',
    this.introAr = '',
    this.introEn = '',
    this.icon = 'star',
    this.imageStyle = '',
    this.showInNav = true,
    this.visible = true,
    this.order = 0,
  });

  factory CustomCategory.fromMap(String id, Map<String, dynamic> m) => CustomCategory(
        id: id,
        slug: _s(m['slug']),
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        introAr: _s(m['introAr']),
        introEn: _s(m['introEn']),
        icon: CategoryIcons.all.contains(m['icon']) ? m['icon'] as String : 'star',
        imageStyle: _s(m['imageStyle']),
        showInNav: _b(m['showInNav'], true),
        visible: _b(m['visible'], true),
        order: _i(m['order']),
      );

  String get path => categoryPath(slug);

  /// Usable on the site: a valid slug and a name.
  bool get isUsable => isValidSlug(slug) && (nameAr.trim().isNotEmpty || nameEn.trim().isNotEmpty);
}

/// An item assigned to a [CustomCategory].
class CategoryEntry implements Hideable {
  final String id, categoryId, titleAr, titleEn, descAr, descEn, contactPhone, externalUrl;
  final String externalLabelAr, externalLabelEn, imageStyle;
  final MediaImage? image;
  final DateTime? startsAt, endsAt;
  final bool sample;
  @override
  final bool visible;
  @override
  final int order;

  const CategoryEntry({
    required this.id,
    required this.categoryId,
    required this.titleAr,
    this.titleEn = '',
    this.descAr = '',
    this.descEn = '',
    this.contactPhone = '',
    this.externalUrl = '',
    this.externalLabelAr = '',
    this.externalLabelEn = '',
    this.imageStyle = '',
    this.image,
    this.startsAt,
    this.endsAt,
    this.sample = false,
    this.visible = true,
    this.order = 0,
  });

  factory CategoryEntry.fromMap(String id, Map<String, dynamic> m) => CategoryEntry(
        id: id,
        categoryId: _s(m['categoryId']),
        titleAr: _s(m['titleAr']),
        titleEn: _s(m['titleEn']),
        descAr: _s(m['descAr']),
        descEn: _s(m['descEn']),
        contactPhone: _s(m['contactPhone']),
        externalUrl: _s(m['externalUrl']),
        externalLabelAr: _s(m['externalLabelAr']),
        externalLabelEn: _s(m['externalLabelEn']),
        imageStyle: _s(m['imageStyle']),
        image: MediaImage.fromMap(m['image']),
        startsAt: _dateTime(m['startsAt']),
        endsAt: _dateTime(m['endsAt']),
        sample: _b(m['sample'], false),
        visible: _b(m['visible'], true),
        order: _i(m['order']),
      );
}

/// Public categories: visible, usable, unique slugs (the first by order wins),
/// sorted by `order` (stable).
List<CustomCategory> publicCategories(Iterable<CustomCategory> all) {
  final indexed = all.where((c) => c.visible && c.isUsable).toList().asMap().entries.toList()
    ..sort((a, b) {
      final o = a.value.order.compareTo(b.value.order);
      return o != 0 ? o : a.key.compareTo(b.key);
    });
  final seen = <String>{};
  return [
    for (final e in indexed)
      if (seen.add(e.value.slug)) e.value,
  ];
}

/// The public items of [categoryId] (visible, within schedule if [now] is given,
/// sorted by `order`, stable).
List<CategoryEntry> entriesOf(String categoryId, Iterable<CategoryEntry> all, {DateTime? now}) {
  final indexed = all
      .where((e) => e.visible && e.categoryId == categoryId && isWithinSchedule(e.startsAt, e.endsAt, now))
      .toList()
      .asMap()
      .entries
      .toList()
    ..sort((a, b) {
      final o = a.value.order.compareTo(b.value.order);
      return o != 0 ? o : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}

/// Entry ids an admin's category deletion must hide (ADR-027: deleting a
/// category hides its items, never deletes them). Already-hidden items are
/// left alone (nothing to write).
List<String> entryIdsToHide(String categoryId, Iterable<({String id, Map<String, dynamic> data})> entries) => [
      for (final e in entries)
        if (e.data['categoryId'] == categoryId && e.data['visible'] != false) e.id,
    ];

/// Page ids placed inside [categoryId] (`placement == 'section'`) that must be
/// unlinked back to `'link'` when [categoryId] is deleted.
List<String> pageIdsToUnlink(String categoryId, Iterable<({String id, Map<String, dynamic> data})> pages) => [
      for (final p in pages)
        if (p.data['placement'] == PagePlacements.section && p.data['categoryId'] == categoryId) p.id,
    ];

/// Client-side cascade manifest fields persisted in local browser/device
/// storage when a custom `categories/{id}` document is soft-deleted so Trash
/// restore recovers the exact cascade-hidden entries and detached section
/// pages across reloads without changing Firestore document schemas.
class CategoryTrashManifestFields {
  CategoryTrashManifestFields._();
  static const hiddenEntryIds = 'trashedHiddenEntryIds';
  static const unlinkedPageIds = 'trashedUnlinkedPageIds';
  static const savedAtMs = 'savedAtMs';
  static const deletedAtMs = 'deletedAtMs';
  static const pendingRecovery = 'pendingRecovery';
}

/// Persisted cascade manifest for a soft-deleted `categories/{id}` doc.
///
/// A `null` set means no manifest was recorded (legacy trashed category or
/// deleted from another browser/device); a non-null set (possibly empty) means
/// an explicit manifest was recorded at delete time.
typedef CategoryTrashManifest = ({
  Set<String>? hiddenEntryIds,
  Set<String>? unlinkedPageIds,
  int? deletedAtMs,
  bool pendingRecovery,
});

/// Parses [CategoryTrashManifestFields] from a JSON map.
CategoryTrashManifest parseCategoryTrashManifest(Map<String, dynamic> data) {
  Set<String>? parseList(String key) {
    final raw = data[key];
    if (raw is! List) return null;
    return {
      for (final item in raw)
        if (item is String && item.isNotEmpty) item,
    };
  }

  final rawDeletedAtMs = data[CategoryTrashManifestFields.deletedAtMs];
  return (
    hiddenEntryIds: parseList(CategoryTrashManifestFields.hiddenEntryIds),
    unlinkedPageIds: parseList(CategoryTrashManifestFields.unlinkedPageIds),
    deletedAtMs: rawDeletedAtMs is num ? rawDeletedAtMs.toInt() : null,
    pendingRecovery: data[CategoryTrashManifestFields.pendingRecovery] == true,
  );
}

/// Builds a deduplicated JSON-encodable manifest entry to persist client-side
/// when soft-deleting a custom category or retaining unfinished child recovery.
Map<String, dynamic> categoryTrashManifestEntry({
  required Iterable<String> hiddenEntryIds,
  required Iterable<String> unlinkedPageIds,
  DateTime? savedAt,
  DateTime? deletedAt,
  bool pendingRecovery = false,
}) {
  List<String> dedupe(Iterable<String> ids) {
    final out = <String>[];
    final seen = <String>{};
    for (final id in ids) {
      if (id.isEmpty || !seen.add(id)) continue;
      out.add(id);
    }
    return out;
  }

  return {
    CategoryTrashManifestFields.hiddenEntryIds: dedupe(hiddenEntryIds),
    CategoryTrashManifestFields.unlinkedPageIds: dedupe(unlinkedPageIds),
    if (savedAt != null) CategoryTrashManifestFields.savedAtMs: savedAt.toUtc().millisecondsSinceEpoch,
    if (deletedAt != null) CategoryTrashManifestFields.deletedAtMs: deletedAt.toUtc().millisecondsSinceEpoch,
    if (pendingRecovery) CategoryTrashManifestFields.pendingRecovery: true,
  };
}

/// Whether a page [data] is eligible to be automatically re-attached when
/// restoring a trashed category whose manifest recorded [pageId].
///
/// Only non-soft-deleted pages that are still detached (`placement == 'link'`
/// and empty `categoryId`) are eligible. Pages that have since been
/// soft-deleted, moved to top-level navigation (`placement == 'nav'`), or
/// manually attached to another section are left untouched.
bool isPageEligibleForCategoryRestore(
  String pageId,
  Map<String, dynamic> data,
  Set<String> recordedPageIds,
) {
  if (!recordedPageIds.contains(pageId)) return false;
  if (data['deletedAt'] != null) return false;
  final rawPlacement = _s(data['placement']).trim();
  final placement = rawPlacement.isEmpty ? PagePlacements.link : rawPlacement;
  final categoryId = _s(data['categoryId']).trim();
  return placement == PagePlacements.link && categoryId.isEmpty;
}

/// Entry ids belonging to [categoryId] that should be unhidden when restoring
/// a trashed category.
///
/// When [recordedEntryIds] is non-null (persisted manifest or same-session
/// cache), only non-soft-deleted hidden entries in [recordedEntryIds] are
/// returned. When [recordedEntryIds] is null (legacy trashed category without
/// a manifest), falls back to matching hidden entries whose `updatedAt` is
/// within ±5 seconds of [categoryUpdatedAt].
List<String> entryIdsToRestore(
  String categoryId,
  Iterable<({String id, Map<String, dynamic> data, DateTime? updatedAt})> entries, {
  Set<String>? recordedEntryIds,
  DateTime? categoryUpdatedAt,
}) {
  final out = <String>[];
  for (final e in entries) {
    if (e.data['deletedAt'] != null || e.data['categoryId'] != categoryId || e.data['visible'] != false) {
      continue;
    }
    if (recordedEntryIds != null) {
      if (recordedEntryIds.contains(e.id)) out.add(e.id);
      continue;
    }
    if (categoryUpdatedAt != null &&
        e.updatedAt != null &&
        e.updatedAt!.difference(categoryUpdatedAt).abs() <= const Duration(seconds: 5)) {
      out.add(e.id);
    }
  }
  return out;
}

/// Page ids that should be automatically re-attached (`placement: 'section'`)
/// when restoring a trashed category whose manifest recorded [recordedPageIds].
List<String> pageIdsToRestore(
  Iterable<({String id, Map<String, dynamic> data})> pages, {
  required Set<String>? recordedPageIds,
}) {
  if (recordedPageIds == null || recordedPageIds.isEmpty) return const [];
  return [
    for (final p in pages)
      if (isPageEligibleForCategoryRestore(p.id, p.data, recordedPageIds)) p.id,
  ];
}

// ------------------------------------------------------------ custom pages

/// Block types of a custom page body.
class BlockTypes {
  BlockTypes._();
  static const heading = 'heading';
  static const paragraph = 'paragraph';
  static const image = 'image';
  static const button = 'button';
  static const link = 'link';
  static const donation = 'donation';
  static const list = 'list';
  static const details = 'details';
  static const all = [heading, paragraph, image, button, link, donation, list, details];

  /// Fields each type uses (the editor shows only these). A block is
  /// stored as ONE string, its 7 fields in [PageBlock.fieldOrder] joined by
  /// U+001F (firestore.rules validPageBlock: one regex per block keeps 20
  /// blocks within the 1,000-expression budget of a write).
  static const fieldsOf = <String, List<String>>{
    heading: ['textAr', 'textEn'],
    paragraph: ['textAr', 'textEn'],
    image: ['url', 'textAr', 'textEn'],
    button: ['textAr', 'textEn', 'url'],
    link: ['textAr', 'textEn', 'url'],
    donation: ['account', 'instapay', 'wallet', 'textAr', 'textEn'],
    list: ['account', 'textAr', 'textEn'],
    details: ['textAr', 'textEn'],
  };
}

/// Limits shared with firestore.rules (validPage / validPageBlock).
const pageMaxBlocks = 20;
const blockTextMax = 4000;
const blockAccountMax = 120, blockInstapayMax = 80, blockWalletMax = 30;
const blockBankMax = 80, blockIbanMax = 38, blockAccountPackedMax = 240;
const blockWarningMax = 500;
const listBlockMaxItems = 20;
const listItemMax = 200;
const detailsSummaryMax = 200;
const detailsBodyMax = 3500;

/// Display style for a list block in custom pages.
class ListStyles {
  ListStyles._();
  static const bullet = 'bullet';
  static const numbered = 'numbered';
  static const all = [bullet, numbered];
}

/// One bilingual item inside a [BlockTypes.list] block.
typedef PageListItem = ({String ar, String en});

/// Bilingual summary and body of a [BlockTypes.details] block.
typedef PageDetailsData = ({String summaryAr, String summaryEn, String bodyAr, String bodyEn});

/// Structured fields of a [BlockTypes.donation] block (ADR-225).
///
/// Extra fields (`bank`, `iban`, `warningAr`, `warningEn`) are packed into
/// existing `PageBlock` slots using U+001E ([PageBlock.listSeparator]) so
/// `firestore.rules` `validPageBlock` stays a single regex (0 extra rules
/// expressions). Legacy unpacked donation blocks decode cleanly as fallback.
typedef PageDonationData = ({
  String bank,
  String account,
  String iban,
  String instapay,
  String wallet,
  String notesAr,
  String notesEn,
  String warningAr,
  String warningEn,
});

/// One block of a custom page. Unused fields are ''.
class PageBlock {
  final String type, textAr, textEn, url, account, instapay, wallet;
  const PageBlock({
    required this.type,
    this.textAr = '',
    this.textEn = '',
    this.url = '',
    this.account = '',
    this.instapay = '',
    this.wallet = '',
  });

  /// Stored field order (the admin editor's sub-fields follow it too).
  static const fieldOrder = ['type', 'textAr', 'textEn', 'url', 'account', 'instapay', 'wallet'];
  static const separator = '\u001f';
  static const listSeparator = '\u001e';

  /// Builds a list block from bilingual [items] and a [ListStyles] value.
  factory PageBlock.list({
    required List<PageListItem> items,
    String style = ListStyles.bullet,
  }) {
    String clean(String s) => s.replaceAll(separator, '').replaceAll(listSeparator, '').trim();
    final cleanedAr = <String>[];
    final cleanedEn = <String>[];
    var hasEn = false;
    for (final it in items) {
      cleanedAr.add(clean(it.ar));
      final en = clean(it.en);
      if (en.isNotEmpty) hasEn = true;
      cleanedEn.add(en);
    }
    return PageBlock(
      type: BlockTypes.list,
      textAr: cleanedAr.join(listSeparator),
      textEn: hasEn ? cleanedEn.join(listSeparator) : '',
      account: ListStyles.all.contains(style) ? style : ListStyles.bullet,
    );
  }

  /// Builds a collapsible details block from bilingual summary and body.
  factory PageBlock.details({
    required String summaryAr,
    required String bodyAr,
    String summaryEn = '',
    String bodyEn = '',
  }) {
    String clean(String s) => s.replaceAll(separator, '').replaceAll(listSeparator, '').trim();
    final sAr = clean(summaryAr);
    final bAr = clean(bodyAr);
    final sEn = clean(summaryEn);
    final bEn = clean(bodyEn);
    return PageBlock(
      type: BlockTypes.details,
      textAr: (sAr.isEmpty && bAr.isEmpty) ? '' : '$sAr$listSeparator$bAr',
      textEn: (sEn.isEmpty && bEn.isEmpty) ? '' : '$sEn$listSeparator$bEn',
    );
  }

  static String _cleanPacked(String raw) =>
      raw.replaceAll(separator, '').replaceAll(listSeparator, '').trim();

  static String _packOptionalTail(String head, String tail) =>
      tail.isEmpty ? head : '$head$listSeparator$tail';

  static (String, String) _unpackPair(String raw) {
    if (raw.isEmpty) return ('', '');
    final idx = raw.indexOf(listSeparator);
    if (idx == -1) return (raw.replaceAll(separator, '').trim(), '');
    final first = raw.substring(0, idx).replaceAll(separator, '').trim();
    final second = raw.substring(idx + 1).replaceAll(listSeparator, '').replaceAll(separator, '').trim();
    return (first, second);
  }

  /// Builds a structured [BlockTypes.donation] block from [data] (ADR-225).
  ///
  /// When `bank`, `iban`, `warningAr`, and `warningEn` are all empty, the
  /// encoded form omits U+001E and stays byte-identical to legacy donation
  /// blocks.
  factory PageBlock.donation(PageDonationData data) {
    final bank = _cleanPacked(data.bank);
    final acc = _cleanPacked(data.account);
    final iban = _cleanPacked(data.iban);
    final instapay = _cleanPacked(data.instapay);
    final wallet = _cleanPacked(data.wallet);
    final notesAr = _cleanPacked(data.notesAr);
    final notesEn = _cleanPacked(data.notesEn);
    final warningAr = _cleanPacked(data.warningAr);
    final warningEn = _cleanPacked(data.warningEn);
    final packedAccount =
        (bank.isEmpty && iban.isEmpty) ? acc : '$acc$listSeparator$bank$listSeparator$iban';
    return PageBlock(
      type: BlockTypes.donation,
      textAr: _packOptionalTail(notesAr, warningAr),
      textEn: _packOptionalTail(notesEn, warningEn),
      account: packedAccount,
      instapay: instapay,
      wallet: wallet,
    );
  }

  /// The stored form: the 7 fields joined by U+001F (separators typed into a
  /// text are dropped).
  String encode() => [for (final v in toMap().values) '$v'.replaceAll(separator, '')].join(separator);

  /// A stored block: the encoded string (or, tolerantly, a map). Unknown
  /// types and malformed values read as null (skipped when rendering).
  static PageBlock? fromStored(Object? v) {
    if (v is String) {
      final parts = v.split(separator);
      if (parts.length != fieldOrder.length) return null;
      return fromMap({for (var i = 0; i < parts.length; i++) fieldOrder[i]: parts[i]});
    }
    return fromMap(v);
  }

  /// Unknown types read as null (skipped when rendering).
  static PageBlock? fromMap(Object? v) {
    if (v is! Map) return null;
    final t = _s(v['type']);
    if (!BlockTypes.all.contains(t)) return null;
    return PageBlock(
      type: t,
      textAr: _s(v['textAr']),
      textEn: _s(v['textEn']),
      url: _s(v['url']).trim(),
      account: _s(v['account']),
      instapay: _s(v['instapay']),
      wallet: _s(v['wallet']),
    );
  }

  Map<String, dynamic> toMap() => {
        'type': type,
        'textAr': textAr,
        'textEn': textEn,
        'url': url,
        'account': account,
        'instapay': instapay,
        'wallet': wallet,
      };

  bool get isDonation => type == BlockTypes.donation;

  /// Resolved display style for a [BlockTypes.list] block.
  String get listStyle => account == ListStyles.numbered ? ListStyles.numbered : ListStyles.bullet;

  /// Decoded bilingual items for a [BlockTypes.list] block (empty for other types).
  List<PageListItem> get listItems {
    if (type != BlockTypes.list || textAr.isEmpty) return const [];
    final arParts = textAr.split(listSeparator);
    final enParts = textEn.isEmpty ? const <String>[] : textEn.split(listSeparator);
    final out = <PageListItem>[];
    for (var i = 0; i < arParts.length; i++) {
      final ar = arParts[i].trim();
      if (ar.isEmpty) continue;
      final en = i < enParts.length ? enParts[i].trim() : '';
      out.add((ar: ar, en: en));
    }
    return out;
  }

  /// Decoded bilingual summary and body for a [BlockTypes.details] block.
  PageDetailsData get details {
    if (type != BlockTypes.details) {
      return (summaryAr: '', summaryEn: '', bodyAr: '', bodyEn: '');
    }
    (String, String) splitPair(String raw) {
      if (raw.isEmpty) return ('', '');
      final idx = raw.indexOf(listSeparator);
      if (idx == -1) return (raw.replaceAll(separator, '').trim(), '');
      final s = raw.substring(0, idx).replaceAll(separator, '').trim();
      final b = raw.substring(idx + 1).replaceAll(listSeparator, '').replaceAll(separator, '').trim();
      return (s, b);
    }

    final (sAr, bAr) = splitPair(textAr);
    final (sEn, bEn) = splitPair(textEn);
    return (summaryAr: sAr, summaryEn: sEn, bodyAr: bAr, bodyEn: bEn);
  }

  /// Resolves the localized `(summary, body)` pair at the **block level**:
  /// English is shown only when [isAr] is false AND both `summaryEn` and
  /// `bodyEn` are non-empty; otherwise both fields use Arabic (never mixed).
  ({String summary, String body})? resolveDetails({required bool isAr}) {
    if (type != BlockTypes.details) return null;
    final d = details;
    final hasAr = d.summaryAr.isNotEmpty && d.bodyAr.isNotEmpty;
    final hasEn = d.summaryEn.isNotEmpty && d.bodyEn.isNotEmpty;
    if (!isAr && hasEn) return (summary: d.summaryEn, body: d.bodyEn);
    if (hasAr) return (summary: d.summaryAr, body: d.bodyAr);
    if (hasEn) return (summary: d.summaryEn, body: d.bodyEn);
    return null;
  }

  /// Decoded structured fields for a [BlockTypes.donation] block (ADR-225).
  ///
  /// Legacy unpacked blocks (without U+001E) decode cleanly with `bank`,
  /// `iban`, `warningAr`, and `warningEn` empty.
  PageDonationData get donation {
    if (type != BlockTypes.donation) {
      return (
        bank: '',
        account: '',
        iban: '',
        instapay: '',
        wallet: '',
        notesAr: '',
        notesEn: '',
        warningAr: '',
        warningEn: '',
      );
    }
    final accParts = account.split(listSeparator);
    final acc = accParts.isNotEmpty ? accParts[0].replaceAll(separator, '').trim() : '';
    final bank = accParts.length > 1 ? accParts[1].replaceAll(separator, '').trim() : '';
    final iban = accParts.length > 2 ? accParts[2].replaceAll(separator, '').trim() : '';
    final (notesAr, warningAr) = _unpackPair(textAr);
    final (notesEn, warningEn) = _unpackPair(textEn);
    return (
      bank: bank,
      account: acc,
      iban: iban,
      instapay: instapay.trim(),
      wallet: wallet.trim(),
      notesAr: notesAr,
      notesEn: notesEn,
      warningAr: warningAr,
      warningEn: warningEn,
    );
  }

  bool get _isDonationEmpty {
    final d = donation;
    return d.bank.isEmpty &&
        d.account.isEmpty &&
        d.iban.isEmpty &&
        d.instapay.isEmpty &&
        d.wallet.isEmpty &&
        d.notesAr.isEmpty &&
        d.notesEn.isEmpty &&
        d.warningAr.isEmpty &&
        d.warningEn.isEmpty;
  }

  /// Nothing to show (e.g. a button without a link, an empty paragraph).
  bool get isEmpty => switch (type) {
        BlockTypes.image => url.isEmpty,
        BlockTypes.button || BlockTypes.link => url.isEmpty,
        BlockTypes.donation => _isDonationEmpty,
        BlockTypes.list => listItems.isEmpty,
        BlockTypes.details => resolveDetails(isAr: true) == null,
        _ => textAr.trim().isEmpty && textEn.trim().isEmpty,
      };
}

/// Built-in sections a custom page (`placement == 'section'`) can link to.
/// IDs use the `builtin_<key>` prefix with the canonical [Sections] key
/// (`meetings` for `/church-education`, matching `settings/features.sections`).
class BuiltInSections {
  BuiltInSections._();
  static const schedule = 'builtin_schedule';
  static const meetings = 'builtin_meetings';
  static const activities = 'builtin_activities';
  static const services = 'builtin_services';
  static const about = 'builtin_about';
  static const contact = 'builtin_contact';

  static const all = <CustomCategory>[
    CustomCategory(id: schedule, slug: 'mass-schedule', nameAr: 'مواعيد القداسات', nameEn: 'Mass schedule', icon: 'event'),
    CustomCategory(id: meetings, slug: 'church-education', nameAr: 'التربية الكنسية والاجتماعات', nameEn: 'Sunday school & meetings', icon: 'school'),
    CustomCategory(id: activities, slug: 'church-activities', nameAr: 'الأنشطة والكورالات', nameEn: 'Activities & choirs', icon: 'people'),
    CustomCategory(id: services, slug: 'public-services', nameAr: 'الخدمات العامة', nameEn: 'Public services', icon: 'volunteer'),
    CustomCategory(id: about, slug: 'about', nameAr: 'عن الكنيسة', nameEn: 'About the church', icon: 'church'),
    CustomCategory(id: contact, slug: 'contact', nameAr: 'تواصل معنا', nameEn: 'Contact us', icon: 'info'),
  ];

  static CustomCategory? byId(String id) {
    for (final c in all) {
      if (c.id == id) return c;
    }
    return null;
  }

  static bool isBuiltIn(String id) => switch (id) {
        schedule || meetings || activities || services || about || contact => true,
        _ => false,
      };

  /// True when built-in section [id] has at least one visible scheduled section
  /// page. Avoids [all] / [byId] so public bundles tree-shake admin section metadata.
  static bool isNonEmpty(String id, Iterable<CustomPage> pages, {DateTime? now}) =>
      isBuiltIn(id) &&
      isCategoryNonEmpty(CustomCategory(id: id, slug: '', nameAr: '', nameEn: ''), const [], pages, now: now);

  /// Public route path for built-in section [id], or null if unknown.
  static String? pathFor(String id) {
    final c = byId(id);
    return c == null ? null : '/${c.slug}';
  }

  /// Maps a [CustomizablePages] key to its canonical built-in section ID, or null.
  static String? idForPageKey(String pageKey) => switch (pageKey) {
        'schedule' => schedule,
        'education' || 'meetings' => meetings,
        'activities' => activities,
        'services' => services,
        'about' => about,
        'contact' => contact,
        _ => null,
      };
}

/// Where a custom page is placed on the public site (P1-18).
class PagePlacements {
  PagePlacements._();
  static const link = 'link';
  static const nav = 'nav';
  static const section = 'section';
  static const all = [link, nav, section];
}

/// An admin-built page (`/page/<slug>`).
class CustomPage implements Hideable {
  final String id, slug, titleAr, titleEn, subtitleAr, subtitleEn;
  final MediaImage? image;
  final List<PageBlock> blocks;
  final List<Object?>? rawBlocks;
  final String placement, categoryId;
  final bool showInNav, featured;
  @override
  final bool visible;
  @override
  final int order;
  final DateTime? updatedAt, startsAt, endsAt;

  const CustomPage({
    required this.id,
    required this.slug,
    required this.titleAr,
    this.titleEn = '',
    this.subtitleAr = '',
    this.subtitleEn = '',
    this.image,
    this.blocks = const [],
    this.rawBlocks,
    this.placement = '',
    this.categoryId = '',
    this.showInNav = false,
    this.featured = false,
    this.visible = true,
    this.order = 0,
    this.updatedAt,
    this.startsAt,
    this.endsAt,
  });

  factory CustomPage.fromMap(String id, Map<String, dynamic> m) {
    final nav = _b(m['showInNav'], false);
    final rawP = _s(m['placement']);
    final p = PagePlacements.all.contains(rawP) ? rawP : (nav ? PagePlacements.nav : PagePlacements.link);
    final raw = m['blocks'];
    return CustomPage(
      id: id,
      slug: _s(m['slug']),
      titleAr: _s(m['titleAr']),
      titleEn: _s(m['titleEn']),
      subtitleAr: _s(m['subtitleAr']),
      subtitleEn: _s(m['subtitleEn']),
      image: MediaImage.fromMap(m['image']),
      rawBlocks: raw is List ? List<Object?>.unmodifiable(raw) : null,
      placement: p,
      categoryId: _s(m['categoryId']),
      // Off by default: a page is reached from notices / links unless placed in nav.
      showInNav: p == PagePlacements.nav,
      featured: _b(m['featured'], false),
      visible: _b(m['visible'], true),
      order: _i(m['order']),
      updatedAt: _dateTime(m['updatedAt']),
      startsAt: _dateTime(m['startsAt']),
      endsAt: _dateTime(m['endsAt']),
    );
  }

  /// Resolved placement, preserving backward compatibility for const fixtures
  /// constructed with only [showInNav].
  String get effectivePlacement =>
      PagePlacements.all.contains(placement) ? placement : (showInNav ? PagePlacements.nav : PagePlacements.link);

  bool get inNav => effectivePlacement == PagePlacements.nav;

  String get path => customPagePath(slug);
  bool get isUsable => isValidSlug(slug) && (titleAr.trim().isNotEmpty || titleEn.trim().isNotEmpty);
}

/// Lazily parses [CustomPage.rawBlocks] for deferred callers, falling back to
/// [CustomPage.blocks] for in-memory fixtures and const instances.
List<PageBlock> parseCustomPageBlocks(CustomPage page) {
  final raw = page.rawBlocks;
  if (raw == null) return page.blocks;
  return [for (final b in raw) ?PageBlock.fromStored(b)];
}

/// Public custom pages (visible, usable, unique slugs, within schedule if [now]
/// is given), sorted by `order`.
List<CustomPage> publicPages(Iterable<CustomPage> all, {DateTime? now}) {
  final indexed = all
      .where((p) => p.visible && p.isUsable && isWithinSchedule(p.startsAt, p.endsAt, now))
      .toList()
      .asMap()
      .entries
      .toList()
    ..sort((a, b) {
      final o = a.value.order.compareTo(b.value.order);
      return o != 0 ? o : a.key.compareTo(b.key);
    });
  final seen = <String>{};
  return [
    for (final e in indexed)
      if (seen.add(e.value.slug)) e.value,
  ];
}

/// Visible usable custom pages placed inside custom category or built-in
/// section [categoryId] (and within schedule if [now] is given).
List<CustomPage> sectionPages(String categoryId, Iterable<CustomPage> all, {DateTime? now}) => [
      for (final p in publicPages(all, now: now))
        if (p.effectivePlacement == PagePlacements.section && p.categoryId == categoryId) p,
    ];

/// Visible usable custom pages featured on the home page (within schedule if
/// [now] is given), sorted by `order` ascending, then `updatedAt` descending
/// (newest first, non-null before null), then original index on ties. Slugs
/// are deduplicated (first wins).
List<CustomPage> featuredPages(Iterable<CustomPage> all, {DateTime? now}) {
  final indexed = all
      .toList()
      .asMap()
      .entries
      .where((e) =>
          e.value.visible &&
          e.value.isUsable &&
          e.value.featured &&
          isWithinSchedule(e.value.startsAt, e.value.endsAt, now))
      .toList()
    ..sort((a, b) {
      final pA = a.value;
      final pB = b.value;
      final o = pA.order.compareTo(pB.order);
      if (o != 0) return o;
      final uA = pA.updatedAt;
      final uB = pB.updatedAt;
      if (uA != null && uB != null) {
        final u = uB.compareTo(uA);
        if (u != 0) return u;
      } else if (uA != null) {
        return -1;
      } else if (uB != null) {
        return 1;
      }
      return a.key.compareTo(b.key);
    });
  final seen = <String>{};
  return [
    for (final e in indexed)
      if (seen.add(e.value.slug)) e.value,
  ];
}

/// Immutable single-pass index over custom categories, entries, and pages.
///
/// Computes public pages once ($O(P \log P)$), groups visible scheduled entries
/// by `categoryId` in one pass ($O(E + \sum E_c \log E_c)$), computes non-empty
/// public categories in $O(C \log C)$, and exposes O(1) slug lookup sets for
/// [isPageBlockVisible].
class CustomContentIndex {
  final List<CustomPage> pages;
  final List<CustomCategory> nonEmptyCategories;
  final Map<String, List<CategoryEntry>> entriesByCategory;
  final Map<String, List<CustomPage>> sectionPagesByCategory;
  final Set<String> publicPageSlugs;
  final Set<String> publicCategorySlugs;

  const CustomContentIndex._({
    required this.pages,
    required this.nonEmptyCategories,
    required this.entriesByCategory,
    required this.sectionPagesByCategory,
    required this.publicPageSlugs,
    required this.publicCategorySlugs,
  });

  factory CustomContentIndex.build({
    Iterable<CustomCategory>? categories = const [],
    Iterable<CategoryEntry> entries = const [],
    Iterable<CustomPage> pages = const [],
    FeatureSettings? features,
    DateTime? now,
  }) {
    final pubCats = categories == null ? null : publicCategories(categories);
    final rawPubPages = publicPages(pages, now: now);
    final pubPages = features == null
        ? rawPubPages
        : [
            for (final p in rawPubPages)
              if (isPageParentVisible(p, features: features, categories: pubCats)) p,
          ];
    final pageSlugs = <String>{for (final p in pubPages) p.slug};

    final sectionPagesBuckets = <String, List<CustomPage>>{};
    for (final p in pubPages) {
      if (p.effectivePlacement == PagePlacements.section && p.categoryId.isNotEmpty) {
        (sectionPagesBuckets[p.categoryId] ??= <CustomPage>[]).add(p);
      }
    }
    final sectionPagesMap = <String, List<CustomPage>>{
      for (final b in sectionPagesBuckets.entries) b.key: List<CustomPage>.unmodifiable(b.value),
    };

    final indexedEntries = <String, List<(int, CategoryEntry)>>{};
    var idx = 0;
    for (final e in entries) {
      if (e.visible && isWithinSchedule(e.startsAt, e.endsAt, now)) {
        (indexedEntries[e.categoryId] ??= <(int, CategoryEntry)>[]).add((idx, e));
      }
      idx++;
    }
    final entriesMap = <String, List<CategoryEntry>>{};
    for (final b in indexedEntries.entries) {
      final list = b.value;
      if (list.length > 1) {
        list.sort((a, b) {
          final o = a.$2.order.compareTo(b.$2.order);
          return o != 0 ? o : a.$1.compareTo(b.$1);
        });
      }
      entriesMap[b.key] = List<CategoryEntry>.unmodifiable([for (final item in list) item.$2]);
    }

    final nonEmpty = pubCats == null
        ? const <CustomCategory>[]
        : <CustomCategory>[
            for (final c in pubCats)
              if ((entriesMap[c.id]?.isNotEmpty ?? false) || (sectionPagesMap[c.id]?.isNotEmpty ?? false)) c,
          ];
    final catSlugs = <String>{for (final c in nonEmpty) c.slug};

    return CustomContentIndex._(
      pages: List<CustomPage>.unmodifiable(pubPages),
      nonEmptyCategories: List<CustomCategory>.unmodifiable(nonEmpty),
      entriesByCategory: Map<String, List<CategoryEntry>>.unmodifiable(entriesMap),
      sectionPagesByCategory: Map<String, List<CustomPage>>.unmodifiable(sectionPagesMap),
      publicPageSlugs: Set<String>.unmodifiable(pageSlugs),
      publicCategorySlugs: Set<String>.unmodifiable(catSlugs),
    );
  }

  /// Visible scheduled entries for [categoryId], sorted stably by `order`.
  List<CategoryEntry> entriesFor(String categoryId) => entriesByCategory[categoryId] ?? const [];

  /// Visible scheduled section pages placed inside [categoryId], sorted stably by `order`.
  List<CustomPage> sectionPagesFor(String categoryId) => sectionPagesByCategory[categoryId] ?? const [];

  /// Whether [categoryId] has at least one visible scheduled entry or section page.
  bool hasContent(String categoryId) =>
      (entriesByCategory[categoryId]?.isNotEmpty ?? false) ||
      (sectionPagesByCategory[categoryId]?.isNotEmpty ?? false);
}

/// True when [category] (either a custom category or one of
/// [BuiltInSections.all]) has at least one visible scheduled entry or at least
/// one visible scheduled section page.
bool isCategoryNonEmpty(
  CustomCategory category,
  Iterable<CategoryEntry> entries,
  Iterable<CustomPage> pages, {
  DateTime? now,
}) =>
    entriesOf(category.id, entries, now: now).isNotEmpty ||
    sectionPages(category.id, pages, now: now).isNotEmpty;

/// Public categories that have at least one visible scheduled entry or visible
/// scheduled section page.
List<CustomCategory> publicNonEmptyCategories(
  Iterable<CustomCategory> categories,
  Iterable<CategoryEntry> entries,
  Iterable<CustomPage> pages, {
  DateTime? now,
}) =>
    CustomContentIndex.build(
      categories: categories,
      entries: entries,
      pages: pages,
      now: now,
    ).nonEmptyCategories;

/// Public availability status of a [LinkTarget] for admin picker badges and
/// inline URL warnings.
enum LinkTargetStatus {
  live,
  hidden,
  scheduled,
  expired,
  emptySection,
  disabledRoute,
}

/// A link button target an admin can pick (notices' "Learn more", page
/// buttons): an in-app path or an external URL.
class LinkTarget {
  final String path, labelAr, labelEn;
  final LinkTargetStatus status;
  const LinkTarget(
    this.path,
    this.labelAr,
    this.labelEn, {
    this.status = LinkTargetStatus.live,
  });
}

/// Built-in in-app routes offered by the link picker.
const builtInLinkTargets = [
  LinkTarget('/', 'الرئيسية', 'Home'),
  LinkTarget('/mass-schedule', 'مواعيد القداسات', 'Mass schedule'),
  LinkTarget('/church-education', 'التربية الكنسية والاجتماعات', 'Sunday school & meetings'),
  LinkTarget('/church-activities', 'الأنشطة والكورالات', 'Activities & choirs'),
  LinkTarget('/public-services', 'الخدمات العامة', 'Public services'),
  LinkTarget('/donations', 'التبرعات والعشور', 'Donations & tithes'),
  LinkTarget('/about', 'عن الكنيسة', 'About the church'),
  LinkTarget('/contact', 'تواصل معنا', 'Contact us'),
];

/// Classifies public availability of a [CustomPage] at [now] under [features].
/// Classifies public availability of a [CustomPage] under optional [features],
/// [categories], and clock [now].
LinkTargetStatus pageLinkTargetStatus(
  CustomPage page, {
  FeatureSettings? features,
  Iterable<CustomCategory>? categories,
  DateTime? now,
}) {
  if (!page.visible) return LinkTargetStatus.hidden;
  if (now != null) {
    if (page.endsAt != null && now.isAfter(page.endsAt!)) return LinkTargetStatus.expired;
    if (page.startsAt != null && now.isBefore(page.startsAt!)) return LinkTargetStatus.scheduled;
  }
  if (features != null && !features.routeEnabled(customPagePath(page.slug))) {
    return LinkTargetStatus.disabledRoute;
  }
  if (page.effectivePlacement == PagePlacements.section) {
    final cid = page.categoryId.trim();
    if (cid.isNotEmpty) {
      final builtInPath = BuiltInSections.pathFor(cid);
      if (builtInPath != null) {
        if (features != null && !features.routeEnabled(builtInPath)) {
          return LinkTargetStatus.disabledRoute;
        }
      } else {
        if (features != null && !features.enabled(Sections.customSections)) {
          return LinkTargetStatus.disabledRoute;
        }
        if (categories != null && !publicCategories(categories).any((c) => c.id == cid)) {
          return LinkTargetStatus.hidden;
        }
      }
    }
  }
  return LinkTargetStatus.live;
}

/// Classifies public availability of a [CustomCategory] under [features] and
/// optional [publicCategorySlugs]. When [publicCategorySlugs] is `null` (e.g.
/// partial snapshot failure), visible categories are not flagged as empty.
LinkTargetStatus categoryLinkTargetStatus(
  CustomCategory category, {
  FeatureSettings? features,
  Set<String>? publicCategorySlugs,
}) {
  if (!category.visible) return LinkTargetStatus.hidden;
  if (features != null && !features.routeEnabled(categoryPath(category.slug))) {
    return LinkTargetStatus.disabledRoute;
  }
  if (publicCategorySlugs != null && !publicCategorySlugs.contains(category.slug)) {
    return LinkTargetStatus.emptySection;
  }
  return LinkTargetStatus.live;
}

/// Picker targets: custom pages first (the common case: a notice pointing at
/// a donations page), then categories, then the built-in routes. Hidden,
/// scheduled, expired, empty, or disabled targets are included with their
/// [LinkTargetStatus] so the admin UI can mark them while still letting
/// servants prepare links before going live.
List<LinkTarget> linkTargets({
  Iterable<({String slug, String titleAr, String titleEn})> pages = const [],
  Iterable<({String slug, String titleAr, String titleEn})> categories = const [],
  Iterable<CustomPage>? customPages,
  Iterable<CustomCategory>? customCategories,
  FeatureSettings? features,
  DateTime? now,
  Set<String>? publicCategorySlugs,
  Map<String, LinkTargetStatus> pageStatuses = const {},
  Map<String, LinkTargetStatus> categoryStatuses = const {},
}) {
  final out = <LinkTarget>[];
  if (customPages != null) {
    for (final p in customPages) {
      if (isValidSlug(p.slug)) {
        out.add(LinkTarget(
          customPagePath(p.slug),
          p.titleAr,
          p.titleEn,
          status: pageLinkTargetStatus(
            p,
            features: features,
            categories: customCategories,
            now: now,
          ),
        ));
      }
    }
  } else {
    for (final p in pages) {
      if (isValidSlug(p.slug)) {
        out.add(LinkTarget(
          customPagePath(p.slug),
          p.titleAr,
          p.titleEn,
          status: pageStatuses[p.slug] ??
              (features != null && !features.routeEnabled(customPagePath(p.slug))
                  ? LinkTargetStatus.disabledRoute
                  : LinkTargetStatus.live),
        ));
      }
    }
  }
  if (customCategories != null) {
    for (final c in customCategories) {
      if (isValidSlug(c.slug)) {
        out.add(LinkTarget(
          categoryPath(c.slug),
          c.nameAr,
          c.nameEn,
          status: categoryLinkTargetStatus(
            c,
            features: features,
            publicCategorySlugs: publicCategorySlugs,
          ),
        ));
      }
    }
  } else {
    for (final c in categories) {
      if (isValidSlug(c.slug)) {
        out.add(LinkTarget(
          categoryPath(c.slug),
          c.titleAr,
          c.titleEn,
          status: categoryStatuses[c.slug] ??
              (features != null && !features.routeEnabled(categoryPath(c.slug))
                  ? LinkTargetStatus.disabledRoute
                  : (publicCategorySlugs != null && !publicCategorySlugs.contains(c.slug)
                      ? LinkTargetStatus.emptySection
                      : LinkTargetStatus.live)),
        ));
      }
    }
  }
  for (final t in builtInLinkTargets) {
    if (features != null && !features.routeEnabled(t.path)) {
      out.add(LinkTarget(t.path, t.labelAr, t.labelEn, status: LinkTargetStatus.disabledRoute));
    } else {
      out.add(t);
    }
  }
  return out;
}

/// Returns `true` when raw page [data] contains at least one stored `donation`
/// block (encoded string or map form), mirroring `pageHasDonationBlock` in
/// `firestore.rules`.
bool pageDataHasDonationBlock(Map<String, dynamic>? data) {
  if (data == null) return false;
  final blocks = data['blocks'];
  return blocks is List && blocks.any((item) => PageBlock.fromStored(item)?.isDonation == true);
}

/// Resolved public link targets, statuses, and preview slug sets at one instant
/// under one [FeatureSettings] snapshot.
typedef ResolvedCustomLinkPreview = ({
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
  List<LinkTarget> targets,
  Map<String, LinkTargetStatus> statuses,
});

/// Cached collection snapshots needed to recompute custom link availability
/// and preview slugs whenever [FeatureSettings.effectiveAt] or schedules
/// cross a boundary while an editor remains open.
class CustomLinkPreviewSource {
  final List<CustomPage> pages;
  final List<CustomCategory>? categories;
  final List<CategoryEntry> entries;
  final bool pagesOk;
  final bool categoriesOk;
  final bool entriesOk;

  const CustomLinkPreviewSource({
    this.pages = const [],
    this.categories,
    this.entries = const [],
    this.pagesOk = true,
    this.categoriesOk = true,
    this.entriesOk = true,
  });

  ResolvedCustomLinkPreview resolve({
    required FeatureSettings features,
    required DateTime nowUtc,
  }) {
    final index = CustomContentIndex.build(
      categories: categoriesOk ? categories : null,
      entries: entries,
      pages: pages,
      features: features,
      now: nowUtc,
    );
    final pageSlugs = pagesOk ? index.publicPageSlugs : null;
    final categorySlugs =
        (categoriesOk && entriesOk && pagesOk) ? index.publicCategorySlugs : null;
    final targets = linkTargets(
      customPages: pages,
      customCategories: categoriesOk ? categories : null,
      features: features,
      now: nowUtc,
      publicCategorySlugs: categorySlugs,
    );
    return (
      pageSlugs: pageSlugs,
      categorySlugs: categorySlugs,
      targets: targets,
      statuses: {for (final t in targets) t.path: t.status},
    );
  }
}

