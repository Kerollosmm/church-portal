// sitemap.xml from the published content (ADR-038). Pure Dart: the Deploy
// workflow exports the public collections read-only
// (tool/export_public_content.js) and tool/gen_sitemap.dart turns them into
// build/web/sitemap.xml with these rules, so the sitemap lists exactly the
// URLs the app itself treats as indexable (setDocumentRouteMeta).

import 'custom_content.dart';
import 'features.dart';
import 'item_detail.dart';
import 'models.dart';

/// Canonical origin of the live site (index.html / document_lang.dart).
const sitemapOrigin = 'https://maximos-domadios-church.web.app';

/// The fixed public pages, in sitemap order. `/ask` (the assistant) is left
/// out like before: its page also depends on App Check and the model.
const sitemapStaticPaths = [
  '/',
  '/about',
  '/mass-schedule',
  '/church-education',
  '/church-activities',
  '/public-services',
  '/donations',
  '/contact',
];

/// Everything [sitemapPaths] needs: the section switches and the raw
/// (unfiltered) collections as `fromMap` reads them.
class SitemapContent {
  final FeatureSettings features;
  final List<Meeting> meetings;
  final List<Activity> activities;
  final List<Facility> facilities;
  final List<Priest> priests;
  final List<Saint> saints;
  final List<Milestone> milestones;
  final List<CustomCategory> categories;
  final List<CategoryEntry> entries;
  final List<CustomPage> pages;
  final DateTime? now;

  const SitemapContent({
    required this.features,
    this.meetings = const [],
    this.activities = const [],
    this.facilities = const [],
    this.priests = const [],
    this.saints = const [],
    this.milestones = const [],
    this.categories = const [],
    this.entries = const [],
    this.pages = const [],
    this.now,
  });

  /// Detail-page items of each kind, in collection order.
  Map<DetailKind, List<Object>> get detailItems => {
        DetailKind.meeting: meetings,
        DetailKind.activity: activities,
        DetailKind.facility: facilities,
        DetailKind.priest: priests,
        DetailKind.saint: saints,
        DetailKind.milestone: milestones,
      };
}

/// The indexable public paths, without duplicates, in a stable order:
/// - fixed pages whose section is on ([FeatureSettings.routeEnabled], the
///   same check as `FeatureGate`);
/// - `/section/<slug>` for each non-empty public category
///   ([publicNonEmptyCategories]: visible, usable, first of a slug, at least
///   one visible entry or visible section page, matching the nav) and
///   `/page/<slug>` for each public custom page ([publicPages]) while their
///   section switch is on. A page kept out of the menu (`showInNav: false`) is
///   still indexable, exactly like the app (`CustomPageView` is indexable
///   whenever the page exists);
/// - the detail page of every item whose page opens ([detailItemOpens]:
///   listed, `detailsEnabled` not false, its section — for priests the one
///   matching their status — on).
///
/// Category items (`entries`) have no page of their own, so only their
/// category's URL is listed (and used to drop empty categories).
bool _isDraftDetailItem(Object o) {
  if (o is Priest) return isTestOrDraftPriest(o);
  if (o is Saint) return isTestOrDraftSaint(o);
  return false;
}

void _appendDetailPaths(SitemapContent c, FeatureSettings f, void Function(String) add) {
  c.detailItems.forEach((kind, items) {
    for (final o in items) {
      if (_isDraftDetailItem(o)) continue;
      final path = detailPathFor(kind, detailItemId(o));
      if (f.routeEnabled(path) && detailItemOpens(o, f)) add(path);
    }
  });
}

List<String> sitemapPaths(SitemapContent c, {DateTime? now}) {
  final effectiveNow = now ?? c.now;
  final f = c.features;
  final out = <String>[];
  final seen = <String>{};
  void add(String p) {
    if (seen.add(p)) out.add(p);
  }

  for (final p in sitemapStaticPaths) {
    if (f.routeEnabled(p)) add(p);
  }
  final visiblePages = f.enabled(Sections.customPages) ? c.pages : const <CustomPage>[];
  for (final cat in publicNonEmptyCategories(c.categories, c.entries, visiblePages, now: effectiveNow)) {
    if (f.routeEnabled(cat.path)) add(cat.path);
  }
  for (final page in publicPages(c.pages, now: effectiveNow)) {
    if (f.routeEnabled(page.path)) add(page.path);
  }
  _appendDetailPaths(c, f, add);
  return out;
}

String _xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// A sitemaps.org `<urlset>` of [paths] on [origin].
String sitemapXml(Iterable<String> paths, {String origin = sitemapOrigin}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<!-- Generated at deploy time from Firestore by tool/gen_sitemap.dart (ADR-038). -->')
    ..writeln('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">');
  for (final p in paths) {
    b.writeln('  <url><loc>${_xmlEscape('$origin$p')}</loc></url>');
  }
  b.writeln('</urlset>');
  return b.toString();
}

List<T> _exported<T>(Map<String, dynamic> export, String name, T Function(String, Map<String, dynamic>) f) {
  final raw = export[name];
  if (raw is! List) throw FormatException('export has no "$name" list');
  return [
    for (final d in raw)
      if (d is Map && d['id'] is String)
        if (!isSoftDeleted(d['data'] is Map ? Map<String, dynamic>.from(d['data'] as Map) : null))
          f(d['id'] as String, Map<String, dynamic>.from((d['data'] as Map?) ?? const {})),
  ];
}

/// [SitemapContent] from a read-only export (tool/export_public_content.js):
/// `{"features": {...} | null, "<collection>": [{"id", "data"}], ...}`. A
/// missing `settings/features` uses [seedFeatures] (the bundled seed's copy),
/// like the app. Throws [FormatException] when a collection is missing.
SitemapContent sitemapContentFromExport(
  Map<String, dynamic> export, {
  Map<String, dynamic>? seedFeatures,
  DateTime? now,
}) {
  final stored = export['features'];
  return SitemapContent(
    features: FeatureSettings.fromMap(stored is Map ? Map<String, dynamic>.from(stored) : seedFeatures),
    meetings: _exported(export, 'meetings', Meeting.fromMap),
    activities: _exported(export, 'activities', Activity.fromMap),
    facilities: _exported(export, 'facilities', Facility.fromMap),
    priests: _exported(export, 'priests', Priest.fromMap),
    saints: _exported(export, 'saints', Saint.fromMap),
    milestones: _exported(export, 'milestones', Milestone.fromMap),
    categories: _exported(export, 'categories', CustomCategory.fromMap),
    entries: _exported(export, 'entries', CategoryEntry.fromMap),
    pages: _exported(export, 'pages', CustomPage.fromMap),
    now: now ?? parseDate(export['exportedAt']),
  );
}
