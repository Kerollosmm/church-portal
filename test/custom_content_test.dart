import 'admin/admin_test_helpers.dart' show triggerDocEditorSave;
// ADR-027 / ADR-028: admin-defined categories and their items, custom pages
// (blocks, donation info, link targets), contact categories (bookings,
// anonymous complaints / suggestions) and the admin inbox.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:church_portal/core/document_lang.dart' show kCanonicalOrigin;
import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart' show CustomizablePages, FeatureSettings, Sections;
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/block_editors.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/page_preview.dart';
import 'package:church_portal/ui/pages/category_page.dart' show CustomPageCard;
import 'package:church_portal/ui/pages/contact_page.dart' show resetContactRateLimiterForTest;
import 'package:church_portal/ui/pages/custom_page.dart' show CustomPageView, PageBlockView;
import 'package:church_portal/ui/widgets/cards.dart' show NextMassCard;
import 'package:church_portal/ui/pages/not_found_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/feature_gate.dart';
import 'package:church_portal/ui/widgets/golden.dart' show Reveal;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

SeedData _seed([Map<String, bool> sections = const {}]) {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final f = raw['settings']['features'] as Map;
  f['sections'] = {...(f['sections'] as Map), ...sections};
  return SeedData(raw);
}

const _cats = [
  CustomCategory(id: 'k1', slug: 'youth-trips', nameAr: 'رحلات الشباب', nameEn: 'Youth trips', introEn: 'Trips intro', order: 20),
  CustomCategory(id: 'k2', slug: 'hidden-cat', nameAr: 'مخفي', nameEn: 'Hidden', visible: false),
  CustomCategory(id: 'k3', slug: 'library', nameAr: 'المكتبة', nameEn: 'Library', order: 10, showInNav: false),
];
const _entries = [
  CategoryEntry(id: 'e1', categoryId: 'k1', titleAr: 'رحلة', titleEn: 'Alexandria trip', descEn: 'A day by the sea',
      contactPhone: '01012345678', externalUrl: '/page/donate', externalLabelEn: 'Register'),
  CategoryEntry(id: 'e2', categoryId: 'k1', titleAr: 'مخفية', titleEn: 'Hidden trip', visible: false),
  CategoryEntry(id: 'e3', categoryId: 'gone', titleAr: 'يتيمة', titleEn: 'Orphan item'),
];
const _pages = [
  CustomPage(id: 'p1', slug: 'donate', titleAr: 'التبرع لمبنى الخدمات', titleEn: 'Building donations', subtitleEn: 'Help us build',
      placement: PagePlacements.nav, showInNav: true, blocks: [
        PageBlock(type: BlockTypes.heading, textAr: 'المبنى الجديد', textEn: 'The new building'),
        PageBlock(type: BlockTypes.paragraph, textAr: 'نص', textEn: 'Every gift helps.'),
        PageBlock(type: BlockTypes.button, textEn: 'Contact us', url: '/contact'),
        PageBlock(type: BlockTypes.link, textEn: 'Diocese site', url: 'https://example.org'),
        PageBlock(type: BlockTypes.donation, account: 'CIB 1000200030004', instapay: 'church@instapay', wallet: '01012345678',
            textEn: 'Write "building" in the note.'),
        PageBlock(type: BlockTypes.button, textEn: 'No link'), // empty: not rendered
      ]),
  CustomPage(id: 'p2', slug: 'draft', titleAr: 'مسودة', visible: false),
  CustomPage(
      id: 'p3',
      slug: 'trips-faq',
      titleAr: 'تفاصيل الرحلات',
      titleEn: 'Trips guide',
      subtitleEn: 'Rules & fees',
      placement: PagePlacements.section,
      categoryId: 'k1',
      featured: true),
];

/// Seed data plus custom categories / pages; records contact submissions.
class _Repo extends SeedRepository with ContactSubmitService {
  _Repo([Map<String, bool> sections = const {}]) : super(_seed(sections));
  final sent = <Map<String, dynamic>>[];
  @override
  Stream<List<CustomCategory>> categories() => Stream.value(_cats);
  @override
  Stream<List<CategoryEntry>> entries() => Stream.value(_entries);
  @override
  Stream<List<CustomPage>> pages() => Stream.value(_pages);
  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    sent.add(payload);
    return ContactSubmitResult.sent;
  }
}

class _English extends LocaleNotifier {
  @override
  Locale build() => const Locale('en');
}

class _Arabic extends LocaleNotifier {
  @override
  Locale build() => const Locale('ar');
}

Future<(GoRouter, _Repo)> _pump(WidgetTester tester, String path,
    {Size size = const Size(420, 3000),
    _Repo? repo,
    bool settle = true,
    Locale locale = const Locale('en'),
    DateTime? now}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final r = repo ?? _Repo();
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(r),
    nowProvider.overrideWith((ref) => Stream.value(now ?? CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
    localeProvider.overrideWith(locale.languageCode == 'en' ? _English.new : _Arabic.new),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  router.go(path);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return (router, r);
}

/// In-memory admin backend.
class _Backend extends AdminBackend {
  _Backend({Map<String, List<AdminDoc>> lists = const {}, Map<String, Map<String, dynamic>> docs = const {}})
      : _lists = {...lists},
        _docs = {...docs};
  final Map<String, List<AdminDoc>> _lists;
  final Map<String, Map<String, dynamic>> _docs;
  final saves = <(String, String?, Map<String, dynamic>)>[];
  final updates = <(String, String, Map<String, dynamic>)>[];
  final deletes = <(String, String)>[];
  final batchCalls = <({Map<(String, String), Map<String, dynamic>> updates, List<(String, String)> deletes})>[];
  final watchedDocs = <String>[];
  final savedDocs = <String, Map<String, dynamic>>{};

  @override
  String get actor => 'admin@example.org';
  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(_lists[collection] ?? const []);
  @override
  Stream<AdminDoc?> watchDoc(String path) {
    watchedDocs.add(path);
    return Stream.value(_docs[path] == null ? null : AdminDoc(path.split('/').last, _docs[path]!));
  }
  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    saves.add((collection, id, data));
    return id ?? 'new-${saves.length}';
  }
  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async => savedDocs[path] = data;
  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async => updates.add((collection, id, data));
  @override
  Future<void> delete(String collection, String id) async => deletes.add((collection, id));
  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    batchCalls.add((updates: updates, deletes: deletes));
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
  }
  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}
  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}
  @override
  Future<void> removeAdmin(String uid) async {}
}

Widget _admin(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: child),
    );

void main() {
  group('domain: categories, items, pages (ADR-027)', () {
    test('slugs', () {
      for (final ok in ['a', 'youth-trips', 'new-building-2027', 'x1']) {
        expect(isValidSlug(ok), isTrue, reason: ok);
      }
      for (final bad in ['', 'Youth', 'a b', '-a', 'a-', 'a--b', 'رحلات', 'a_b', 'a' * 61]) {
        expect(isValidSlug(bad), isFalse, reason: bad);
      }
      expect(categoryPath('x'), '/section/x');
      expect(customPagePath('x'), '/page/x');
    });

    test('public categories: visible, usable, sorted, first slug wins', () {
      final list = publicCategories([
        ..._cats,
        const CustomCategory(id: 'k4', slug: 'library', nameAr: 'نسخة', order: 30),
        const CustomCategory(id: 'k5', slug: 'Bad Slug', nameAr: 'x'),
        const CustomCategory(id: 'k6', slug: 'no-name', nameAr: ' '),
      ]);
      expect(list.map((c) => c.id), ['k3', 'k1']);
    });

    test('items of a category; deleting a category hides (never deletes) its visible items', () {
      expect(entriesOf('k1', _entries).map((e) => e.id), ['e1']);
      expect(entriesOf('gone', _entries).map((e) => e.id), ['e3']);
      expect(
          entryIdsToHide('k1', [
            (id: 'a', data: {'categoryId': 'k1'}),
            (id: 'b', data: {'categoryId': 'k1', 'visible': false}),
            (id: 'c', data: {'categoryId': 'k2'}),
            (id: 'd', data: {'categoryId': 'k1', 'visible': true}),
          ]),
          ['a', 'd']);
      expect(
          pageIdsToUnlink('k1', [
            (id: 'p1', data: {'placement': 'section', 'categoryId': 'k1'}),
            (id: 'p2', data: {'placement': 'section', 'categoryId': 'k2'}),
            (id: 'p3', data: {'placement': 'link', 'categoryId': 'k1'}),
            (id: 'p4', data: {'placement': 'nav', 'categoryId': 'k1'}),
          ]),
          ['p1']);
    });

    test('page blocks: tolerant reader, unknown types dropped, empty blocks detected', () {
      const enc = PageBlock(type: BlockTypes.link, textEn: 'L', url: '/contact');
      expect(PageBlock.fromStored(enc.encode())!.toMap(), enc.toMap());
      expect(PageBlock.fromStored('paragraph\u001fonly two'), isNull);
      final p = CustomPage.fromMap('p', {
        'slug': 'x',
        'titleAr': 'ت',
        'blocks': [
          {'type': 'paragraph', 'textAr': 'نص'},
          enc.encode(),
          {'type': 'video', 'url': 'https://x.org'},
          'junk',
          {'type': 'donation', 'wallet': '010'},
        ],
      });
      expect(p.blocks, isEmpty, reason: 'CustomPage.fromMap defers block parsing out of eager bundle');
      expect(p.rawBlocks, hasLength(5));
      expect(parseCustomPageBlocks(p).map((b) => b.type), ['paragraph', 'link', 'donation']);
      expect(p.showInNav, isFalse, reason: 'pages are off the menu by default');
      expect(const PageBlock(type: BlockTypes.button, textEn: 'x').isEmpty, isTrue);
      expect(const PageBlock(type: BlockTypes.image, url: 'https://x.org/a.jpg').isEmpty, isFalse);
      expect(const PageBlock(type: BlockTypes.donation).isEmpty, isTrue);
      expect(const PageBlock(type: BlockTypes.heading, textEn: 'H').toMap().keys,
          ['type', 'textAr', 'textEn', 'url', 'account', 'instapay', 'wallet']);
      expect(publicPages(_pages).map((p) => p.slug), ['donate', 'trips-faq']);
    });

    test('pageBlockHiddenReason classifies every hidden reason and matches isPageBlockVisible', () {
      final now = DateTime.utc(2026, 4, 8, 12);
      final stagedPreset = SeasonPreset(
        seasonId: 'holy_week_2026',
        seasonKey: 'holy_week',
        startsAt: now.subtract(const Duration(days: 1)),
        endsAt: now.add(const Duration(days: 3)),
        options: const [PresetOption.hideMeetings],
        isStaged: true,
      );
      final effectiveStaged = const FeatureSettings().withSeasonPreset(stagedPreset).effectiveAt(now);
      final legacyPreset = SeasonPreset(
        seasonId: 'holy_week_legacy',
        seasonKey: 'holy_week',
        startsAt: now.subtract(const Duration(days: 1)),
        endsAt: now.add(const Duration(days: 3)),
        options: const [PresetOption.hideMeetings],
        previous: const {PresetPrev.meetings: true},
        isStaged: false,
      );
      final legacyFeatures = const FeatureSettings(sections: {Sections.meetings: false}).withSeasonPreset(legacyPreset);

      const imgBlock = PageBlock(type: BlockTypes.image, url: 'https://example.org/a.jpg');
      const paraBlock = PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة');
      const headingBlock = PageBlock(type: BlockTypes.heading, textAr: 'عنوان');
      const extBtn = PageBlock(type: BlockTypes.button, textAr: 'خارجي', url: 'https://example.org');
      const emptyUrlBtn = PageBlock(type: BlockTypes.button, textAr: 'بدون رابط', url: '   ');
      const badRouteLink = PageBlock(type: BlockTypes.link, textAr: 'مسار غير معروف', url: '/unknown-route');
      const adminRouteLink = PageBlock(type: BlockTypes.link, textAr: 'إدارة', url: '/admin');
      const meetingsBtn = PageBlock(type: BlockTypes.button, textAr: 'اجتماع الشباب', url: '/church-education');
      const meetingsDetailLink = PageBlock(type: BlockTypes.link, textAr: 'تفاصيل', url: '/church-education/youth');
      const activitiesBtn = PageBlock(type: BlockTypes.button, textAr: 'الأنشطة', url: '/church-activities');
      const missingPageLink = PageBlock(type: BlockTypes.link, textAr: 'صفحة مفقودة', url: '/page/missing-slug');
      const existingPageLink = PageBlock(type: BlockTypes.link, textAr: 'صفحة موجودة', url: '/page/live-slug');
      const missingSecLink = PageBlock(type: BlockTypes.link, textAr: 'قسم مفقود', url: '/section/missing-cat');
      const existingSecLink = PageBlock(type: BlockTypes.link, textAr: 'قسم موجود', url: '/section/live-cat');

      expect(
        pageBlockHiddenReason(imgBlock, features: const FeatureSettings(sections: {Sections.media: false})),
        PageBlockHiddenReason.imagesDisabled,
      );
      expect(pageBlockHiddenReason(imgBlock, features: const FeatureSettings()), isNull);
      expect(pageBlockHiddenReason(paraBlock, features: const FeatureSettings()), isNull);
      expect(pageBlockHiddenReason(headingBlock, features: const FeatureSettings()), isNull);
      expect(pageBlockHiddenReason(extBtn, features: const FeatureSettings()), isNull);

      expect(pageBlockHiddenReason(emptyUrlBtn, features: const FeatureSettings()), PageBlockHiddenReason.invalidLink);
      expect(pageBlockHiddenReason(badRouteLink, features: const FeatureSettings()), PageBlockHiddenReason.invalidLink);
      expect(pageBlockHiddenReason(adminRouteLink, features: const FeatureSettings()), PageBlockHiddenReason.invalidLink);

      expect(
        pageBlockHiddenReason(meetingsBtn, features: effectiveStaged),
        PageBlockHiddenReason.sectionPausedByPreset,
      );
      expect(
        pageBlockHiddenReason(meetingsDetailLink, features: effectiveStaged),
        PageBlockHiddenReason.sectionPausedByPreset,
      );
      expect(
        pageBlockHiddenReason(meetingsBtn, features: legacyFeatures, now: now),
        PageBlockHiddenReason.sectionPausedByPreset,
      );
      expect(
        pageBlockHiddenReason(meetingsBtn, features: const FeatureSettings(sections: {Sections.meetings: false})),
        PageBlockHiddenReason.sectionDisabled,
      );
      expect(
        pageBlockHiddenReason(activitiesBtn, features: const FeatureSettings(sections: {Sections.activities: false})),
        PageBlockHiddenReason.sectionDisabled,
      );

      expect(
        pageBlockHiddenReason(missingPageLink, features: const FeatureSettings(), pageSlugs: const {'live-slug'}),
        PageBlockHiddenReason.missingPageTarget,
      );
      expect(
        pageBlockHiddenReason(existingPageLink, features: const FeatureSettings(), pageSlugs: const {'live-slug'}),
        isNull,
      );
      expect(
        pageBlockHiddenReason(missingSecLink, features: const FeatureSettings(), categorySlugs: const {'live-cat'}),
        PageBlockHiddenReason.missingSectionTarget,
      );
      expect(
        pageBlockHiddenReason(existingSecLink, features: const FeatureSettings(), categorySlugs: const {'live-cat'}),
        isNull,
      );

      for (final b in [
        imgBlock,
        paraBlock,
        extBtn,
        emptyUrlBtn,
        badRouteLink,
        meetingsBtn,
        activitiesBtn,
        missingPageLink,
        existingPageLink,
        missingSecLink,
        existingSecLink,
      ]) {
        expect(
          isPageBlockVisible(
            b,
            features: effectiveStaged,
            pageSlugs: const {'live-slug'},
            categorySlugs: const {'live-cat'},
          ),
          pageBlockHiddenReason(
                b,
                features: effectiveStaged,
                pageSlugs: const {'live-slug'},
                categorySlugs: const {'live-cat'},
              ) ==
              null,
        );
      }
    });

    test('link targets: custom pages, then categories, then built-in routes', () {
      final t = linkTargets(
        pages: [(slug: 'donate', titleAr: 'تبرع', titleEn: 'Donate'), (slug: 'Bad', titleAr: '', titleEn: '')],
        categories: [(slug: 'youth-trips', titleAr: 'رحلات', titleEn: 'Trips')],
      );
      expect(t.first.path, '/page/donate');
      expect(t.first.status, LinkTargetStatus.live);
      expect(t[1].path, '/section/youth-trips');
      expect(t[1].status, LinkTargetStatus.live);
      expect(t.map((x) => x.path), containsAll(['/', '/mass-schedule', '/contact']));
      expect(t.where((x) => x.path.contains('Bad')), isEmpty);
    });

    test('link targets classify live, hidden, scheduled, expired, emptySection, and disabledRoute statuses', () {
      final now = DateTime.utc(2026, 12, 16, 12);
      final features = FeatureSettings.fromMap({
        'sections': {Sections.schedule: false},
      });
      final targets = linkTargets(
        customPages: [
          CustomPage(id: 'p1', slug: 'live-p', titleAr: 'صفحة نشطة', visible: true),
          CustomPage(id: 'p2', slug: 'hidden-p', titleAr: 'صفحة مخفية', visible: false),
          CustomPage(
            id: 'p3',
            slug: 'sched-p',
            titleAr: 'صفحة مجدولة',
            visible: true,
            startsAt: now.add(const Duration(hours: 2)),
          ),
          CustomPage(
            id: 'p4',
            slug: 'exp-p',
            titleAr: 'صفحة منتهية',
            visible: true,
            endsAt: now.subtract(const Duration(minutes: 5)),
          ),
        ],
        customCategories: const [
          CustomCategory(id: 'c1', slug: 'live-cat', nameAr: 'قسم نشط', visible: true),
          CustomCategory(id: 'c2', slug: 'hidden-cat', nameAr: 'قسم مخفي', visible: false),
          CustomCategory(id: 'c3', slug: 'empty-cat', nameAr: 'قسم فارغ', visible: true),
        ],
        features: features,
        now: now,
        publicCategorySlugs: const {'live-cat'},
      );
      final byPath = {for (final t in targets) t.path: t.status};
      expect(byPath['/page/live-p'], LinkTargetStatus.live);
      expect(byPath['/page/hidden-p'], LinkTargetStatus.hidden);
      expect(byPath['/page/sched-p'], LinkTargetStatus.scheduled);
      expect(byPath['/page/exp-p'], LinkTargetStatus.expired);
      expect(byPath['/section/live-cat'], LinkTargetStatus.live);
      expect(byPath['/section/hidden-cat'], LinkTargetStatus.hidden);
      expect(byPath['/section/empty-cat'], LinkTargetStatus.emptySection);
      expect(byPath['/mass-schedule'], LinkTargetStatus.disabledRoute);
      expect(byPath['/contact'], LinkTargetStatus.live);

      // Partial-failure safety: null publicCategorySlugs must not flag visible categories as emptySection.
      final partial = linkTargets(
        customCategories: const [
          CustomCategory(id: 'c3', slug: 'empty-cat', nameAr: 'قسم فارغ', visible: true),
        ],
        features: features,
        publicCategorySlugs: null,
      );
      expect(partial.firstWhere((t) => t.path == '/section/empty-cat').status, LinkTargetStatus.live);

      // When customPages section is off globally, visible in-schedule pages classify as disabledRoute.
      final pagesOff = FeatureSettings.fromMap({
        'sections': {Sections.customPages: false},
      });
      final offTargets = linkTargets(
        customPages: [
          CustomPage(id: 'p1', slug: 'live-p', titleAr: 'صفحة نشطة', visible: true),
        ],
        features: pagesOff,
        now: now,
      );
      expect(offTargets.firstWhere((t) => t.path == '/page/live-p').status, LinkTargetStatus.disabledRoute);
    });

    test('admin validators: slug, image blocks, blocks saved on their own write', () {
      final slugField = collectionById('pages')!.fields.firstWhere((f) => f.key == 'slug');
      expect(validateFieldValue(slugField, 'New Building'), 'invalidSlug');
      expect(validateFieldValue(slugField, 'new-building'), isNull);
      expect(validateFieldValue(slugField, ''), 'required');
      expect(
          validateDocument(collectionById('pages'), {
            'blocks': [const PageBlock(type: BlockTypes.image, url: '/x.jpg').encode()]
          }),
          'blockImageUrl');
      expect(
          validateDocument(collectionById('pages'), {
            'blocks': [
              {'type': 'image', 'url': 'https://x.org/a.jpg'},
              {'type': 'button', 'url': '/contact'}
            ]
          }),
          isNull);
      expect(splitSavePayload({'titleAr': 'x', 'blocks': [{}]}), [
        {'titleAr': 'x'},
        {
          'blocks': [{}]
        },
      ]);
      expect(collectionById('alerts')!.fields.firstWhere((f) => f.key == 'link').linkPicker, isTrue);
    });

    test('list blocks: encode/decode round-trip, styles, and separator stripping', () {
      final bullet = PageBlock.list(
        items: [(ar: 'تجربة أولى', en: 'First'), (ar: 'تجربة ثانية', en: 'Second')],
      );
      expect(bullet.type, BlockTypes.list);
      expect(bullet.listStyle, ListStyles.bullet);
      expect(bullet.isEmpty, isFalse);
      final bulletDec = PageBlock.fromStored(bullet.encode())!;
      expect(bulletDec.toMap(), bullet.toMap());
      expect(bulletDec.listStyle, ListStyles.bullet);
      expect(bulletDec.listItems, [(ar: 'تجربة أولى', en: 'First'), (ar: 'تجربة ثانية', en: 'Second')]);

      final numbered = PageBlock.list(
        items: [(ar: 'تجربة أ', en: 'A'), (ar: 'تجربة ب', en: 'B')],
        style: ListStyles.numbered,
      );
      expect(numbered.listStyle, ListStyles.numbered);
      final numDec = PageBlock.fromStored(numbered.encode())!;
      expect(numDec.toMap(), numbered.toMap());
      expect(numDec.listStyle, ListStyles.numbered);
      expect(numDec.listItems, [(ar: 'تجربة أ', en: 'A'), (ar: 'تجربة ب', en: 'B')]);

      // Invalid/empty account resolves safely to bullet.
      expect(
        PageBlock.list(items: [(ar: 'تجربة ١', en: '')], style: 'invalid').listStyle,
        ListStyles.bullet,
      );
      expect(
        const PageBlock(type: BlockTypes.list, textAr: 'تجربة ١', account: '').listStyle,
        ListStyles.bullet,
      );
      expect(
        const PageBlock(type: BlockTypes.list, textAr: 'تجربة ١', account: 'roman').listStyle,
        ListStyles.bullet,
      );

      // Separator characters (\u001f and \u001e) inside item text are stripped.
      final dirty = PageBlock.list(
        items: [
          (ar: ' تجربة\u001f١\u001e ', en: ' Test\u001e1\u001f '),
        ],
      );
      expect(dirty.textAr, 'تجربة١');
      expect(dirty.textEn, 'Test1');
      final dirtyDec = PageBlock.fromStored(dirty.encode())!;
      expect(dirtyDec.listItems, [(ar: 'تجربة١', en: 'Test1')]);
    });

    test('list blocks: parallel EN alignment, short EN, blank items, and malformed input', () {
      // Partial English preserves exact index alignment; all-empty EN encodes ''.
      final partial = PageBlock.list(
        items: [
          (ar: 'تجربة ١', en: 'Test 1'),
          (ar: 'تجربة ٢', en: ''),
          (ar: 'تجربة ٣', en: 'Test 3'),
        ],
      );
      expect(partial.textEn, isNotEmpty);
      expect(PageBlock.fromStored(partial.encode())!.listItems, [
        (ar: 'تجربة ١', en: 'Test 1'),
        (ar: 'تجربة ٢', en: ''),
        (ar: 'تجربة ٣', en: 'Test 3'),
      ]);

      final arOnly = PageBlock.list(
        items: [(ar: 'تجربة ١', en: ''), (ar: 'تجربة ٢', en: '  ')],
      );
      expect(arOnly.textEn, '');
      expect(PageBlock.fromStored(arOnly.encode())!.listItems, [
        (ar: 'تجربة ١', en: ''),
        (ar: 'تجربة ٢', en: ''),
      ]);

      // Short textEn decodes safely without RangeError.
      const shortEn = PageBlock(
        type: BlockTypes.list,
        textAr: 'تجربة أ\u001eتجربة ب\u001eتجربة ج',
        textEn: 'Only A',
      );
      expect(shortEn.listItems, [
        (ar: 'تجربة أ', en: 'Only A'),
        (ar: 'تجربة ب', en: ''),
        (ar: 'تجربة ج', en: ''),
      ]);

      // Blank items in malformed stored strings are skipped; all-blank is empty.
      const withBlanks = PageBlock(
        type: BlockTypes.list,
        textAr: ' \u001eتجربة صالحة\u001e\u001e  ',
        textEn: 'Ignored\u001eValid\u001e\u001e',
      );
      expect(withBlanks.listItems, [(ar: 'تجربة صالحة', en: 'Valid')]);
      expect(withBlanks.isEmpty, isFalse);

      const allBlank = PageBlock(
        type: BlockTypes.list,
        textAr: ' \u001e  \u001e',
        textEn: 'Orphan EN',
      );
      expect(allBlank.listItems, isEmpty);
      expect(allBlank.isEmpty, isTrue);
      expect(PageBlock.list(items: const []).isEmpty, isTrue);

      // Backward compatibility: unknown block type and wrong slot counts drop cleanly.
      expect(PageBlock.fromStored('list\u001fonly two'), isNull);
      expect(PageBlock.fromStored('video\u001f\u001f\u001fhttps://x.org\u001f\u001f\u001f'), isNull);
      final page = CustomPage.fromMap('list-compat', {
        'slug': 'list-compat',
        'titleAr': 'تجربة صفحة',
        'blocks': [
          PageBlock.list(items: [(ar: 'تجربة عنصر', en: 'Item')]).encode(),
          'list\u001fbad',
          {'type': 'video', 'url': 'https://x.org'},
        ],
      });
      final parsedList = parseCustomPageBlocks(page);
      expect(parsedList.length, 1);
      expect(parsedList.first.type, BlockTypes.list);
      expect(parsedList.first.listItems, [(ar: 'تجربة عنصر', en: 'Item')]);
    });

    test('list blocks: assistant grounding formats with "; " and omits raw \\u001e and empty lists', () {
      final listPage = CustomPage(
        id: 'lp1',
        slug: 'test-list',
        titleAr: 'تجربة قائمة',
        titleEn: 'Test list',
        blocks: [
          PageBlock.list(
            items: [
              (ar: 'تجربة بند ١', en: 'Item 1'),
              (ar: 'تجربة بند ٢', en: ''),
              (ar: 'تجربة بند ٣', en: 'Item 3'),
            ],
            style: ListStyles.numbered,
          ),
          PageBlock.list(items: const []),
        ],
      );
      final instr = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(nameAr: 'تجربة كنيسة', nameEn: 'Test Church', addressAr: '', addressEn: ''),
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: CairoTime.at(2026, 11, 2, 600),
        pages: [listPage],
      ));
      expect(instr, contains('- Item 1 (تجربة بند ١); تجربة بند ٢; Item 3 (تجربة بند ٣)'));
      expect(instr.contains(PageBlock.listSeparator), isFalse);

      final emptyOnlyPage = CustomPage(
        id: 'lp2',
        slug: 'empty-list',
        titleAr: 'تجربة قائمة فارغة',
        titleEn: 'Empty list',
        blocks: [
          const PageBlock(type: BlockTypes.list, textAr: ' \u001e '),
          const PageBlock(type: BlockTypes.paragraph, textAr: 'تجربة فقرة', textEn: 'After empty list'),
        ],
      );
      final emptyInstr = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(nameAr: 'تجربة كنيسة', nameEn: 'Test Church', addressAr: '', addressEn: ''),
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: CairoTime.at(2026, 11, 2, 600),
        pages: [emptyOnlyPage],
      ));
      expect(
        emptyInstr,
        contains('## Empty list (تجربة قائمة فارغة) (page /page/empty-list)\nAfter empty list (تجربة فقرة)'),
      );
      expect(emptyInstr.contains(PageBlock.listSeparator), isFalse);
    });

    test('details blocks: encode/decode round-trip, separator stripping, optional EN, and backward compatibility', () {
      expect(BlockTypes.all, contains(BlockTypes.details));
      expect(BlockTypes.fieldsOf[BlockTypes.details], ['textAr', 'textEn']);

      final full = PageBlock.details(
        summaryAr: '  تجربة ملخص\u001f\u001e ',
        bodyAr: ' تجربة تفاصيل\u001e طويلة\u001f ',
        summaryEn: ' Test summary\u001f ',
        bodyEn: ' Test details\u001e body ',
      );
      expect(full.type, BlockTypes.details);
      expect(full.url, '');
      expect(full.account, '');
      expect(full.instapay, '');
      expect(full.wallet, '');
      expect(full.isEmpty, isFalse);
      expect(full.details, (
        summaryAr: 'تجربة ملخص',
        summaryEn: 'Test summary',
        bodyAr: 'تجربة تفاصيل طويلة',
        bodyEn: 'Test details body',
      ));

      final roundTrip = PageBlock.fromStored(full.encode())!;
      expect(roundTrip.toMap(), full.toMap());
      expect(roundTrip.details, full.details);

      // Arabic-only keeps textEn completely empty.
      final arOnly = PageBlock.details(summaryAr: 'تجربة عنوان', bodyAr: 'تجربة متن');
      expect(arOnly.textEn, '');
      expect(arOnly.isEmpty, isFalse);
      expect(PageBlock.fromStored(arOnly.encode())!.details, (
        summaryAr: 'تجربة عنوان',
        summaryEn: '',
        bodyAr: 'تجربة متن',
        bodyEn: '',
      ));

      // Non-details blocks return empty tuple and null resolveDetails.
      const para = PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة');
      expect(para.details, (summaryAr: '', summaryEn: '', bodyAr: '', bodyEn: ''));
      expect(para.resolveDetails(isAr: true), isNull);
      expect(para.resolveDetails(isAr: false), isNull);

      // Tolerantly strips stray \u001e in body and handles missing \u001e.
      const stray = PageBlock(
        type: BlockTypes.details,
        textAr: 'تجربة عنوان\u001eجزء ١\u001eجزء ٢',
        textEn: 'OnlySummary',
      );
      expect(stray.details, (
        summaryAr: 'تجربة عنوان',
        summaryEn: 'OnlySummary',
        bodyAr: 'جزء ١جزء ٢',
        bodyEn: '',
      ));

      // Empty / incomplete blocks report isEmpty == true.
      expect(PageBlock.details(summaryAr: '', bodyAr: '').isEmpty, isTrue);
      expect(PageBlock.details(summaryAr: 'تجربة عنوان', bodyAr: '  ').isEmpty, isTrue);
      expect(PageBlock.details(summaryAr: '  ', bodyAr: 'تجربة تفاصيل').isEmpty, isTrue);

      // Backward compatibility: malformed slot counts and unknown block types drop cleanly.
      expect(PageBlock.fromStored('details\u001fonly two'), isNull);
      expect(PageBlock.fromStored('callout\u001f\u001f\u001f\u001f\u001f\u001f'), isNull);
      final compatPage = CustomPage.fromMap('details-compat', {
        'slug': 'details-compat',
        'titleAr': 'تجربة توافق',
        'blocks': [
          PageBlock.details(summaryAr: 'تجربة عنوان', bodyAr: 'تجربة تفاصيل').encode(),
          'details\u001fbad',
          {'type': 'callout', 'textAr': 'x'},
        ],
      });
      final parsedDetails = parseCustomPageBlocks(compatPage);
      expect(parsedDetails.length, 1);
      expect(parsedDetails.first.type, BlockTypes.details);
    });

    test('details blocks: resolveDetails enforces block-level language selection (never mixed)', () {
      // Full bilingual: AR -> AR, EN -> EN.
      final full = PageBlock.details(
        summaryAr: 'تجربة ملخص عربي',
        bodyAr: 'تجربة تفاصيل عربية',
        summaryEn: 'Test EN summary',
        bodyEn: 'Test EN body',
      );
      expect(full.resolveDetails(isAr: true), (summary: 'تجربة ملخص عربي', body: 'تجربة تفاصيل عربية'));
      expect(full.resolveDetails(isAr: false), (summary: 'Test EN summary', body: 'Test EN body'));

      // Partial EN (summaryEn only): EN UI falls back to Arabic for BOTH fields.
      final summaryEnOnly = PageBlock.details(
        summaryAr: 'تجربة ملخص عربي',
        bodyAr: 'تجربة تفاصيل عربية',
        summaryEn: 'Summary EN only',
        bodyEn: '',
      );
      expect(summaryEnOnly.resolveDetails(isAr: false), (summary: 'تجربة ملخص عربي', body: 'تجربة تفاصيل عربية'));

      // Partial EN (bodyEn only): EN UI falls back to Arabic for BOTH fields.
      final bodyEnOnly = PageBlock.details(
        summaryAr: 'تجربة ملخص عربي',
        bodyAr: 'تجربة تفاصيل عربية',
        summaryEn: '',
        bodyEn: 'Body EN only',
      );
      expect(bodyEnOnly.resolveDetails(isAr: false), (summary: 'تجربة ملخص عربي', body: 'تجربة تفاصيل عربية'));

      // EN-only (complete EN pair, empty AR): AR UI falls back cleanly to EN pair.
      final enOnly = PageBlock.details(
        summaryAr: '',
        bodyAr: '',
        summaryEn: 'Only EN summary',
        bodyEn: 'Only EN body',
      );
      expect(enOnly.isEmpty, isFalse);
      expect(enOnly.resolveDetails(isAr: true), (summary: 'Only EN summary', body: 'Only EN body'));
      expect(enOnly.resolveDetails(isAr: false), (summary: 'Only EN summary', body: 'Only EN body'));
    });

    test('details blocks: assistant grounding formats cleanly, clips body at 400, omits \\u001e and empty blocks', () {
      final longBodyAr = 'أ' * 500;
      final longBodyEn = 'b' * 500;
      final detailsPage = CustomPage(
        id: 'dp1',
        slug: 'test-details',
        titleAr: 'تجربة تفاصيل',
        titleEn: 'Test details',
        blocks: [
          PageBlock.details(
            summaryAr: 'تجربة سؤال',
            bodyAr: 'تجربة إجابة مختصرة',
            summaryEn: 'Test question',
            bodyEn: 'Short answer',
          ),
          PageBlock.details(
            summaryAr: 'تجربة تفاصيل طويلة',
            bodyAr: longBodyAr,
            summaryEn: 'Long details',
            bodyEn: longBodyEn,
          ),
          PageBlock.details(summaryAr: 'تجربة بلا جسم', bodyAr: ''),
        ],
      );
      final instr = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(nameAr: 'تجربة كنيسة', nameEn: 'Test Church', addressAr: '', addressEn: ''),
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: CairoTime.at(2026, 11, 2, 600),
        pages: [detailsPage],
      ));
      expect(instr, contains('- Test question (تجربة سؤال): Short answer (تجربة إجابة مختصرة)'));
      expect(instr, contains('- Long details (تجربة تفاصيل طويلة): ${'b' * 400}… (${'أ' * 400}…)'));
      expect(instr, isNot(contains('تجربة بلا جسم')));
      expect(instr.contains(PageBlock.listSeparator), isFalse);

      // Respects _pageTextBudget = 2500 when a page has multiple large details blocks.
      final bigPage = CustomPage(
        id: 'dp-budget',
        slug: 'budget-details',
        titleAr: 'تجربة ميزانية',
        titleEn: 'Budget details',
        blocks: [
          for (var i = 0; i < 6; i++)
            PageBlock.details(
              summaryAr: 'تجربة بند $i',
              bodyAr: 'أ' * 500,
              summaryEn: 'Item $i',
              bodyEn: 'x' * 500,
            ),
        ],
      );
      final budgetInstr = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(nameAr: 'تجربة كنيسة', nameEn: 'Test Church', addressAr: '', addressEn: ''),
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: CairoTime.at(2026, 11, 2, 600),
        pages: [bigPage],
      ));
      expect(budgetInstr, contains('Item 0'));
      expect(budgetInstr, isNot(contains('Item 5')));
    });
  });

  group('domain: contact categories (ADR-028)', () {
    final d = ContactSettings.defaults;
    test('code defaults mirror firestore.rules defaultContactCats()', () {
      expect(d.categories.map((c) => (c.slot, c.kind, c.allowsAnonymous)), [
        ('c1', 'general', false),
        ('c2', 'booking', false),
        ('c3', 'complaint', true),
        ('c4', 'suggestion', true),
      ]);
      expect(d.bySlot('c2')!.subtypes.map((s) => s.key), ['wedding', 'condolence']);
      expect(d.bySlot('c2')!.subtypes.map((s) => s.labelAr), ['فرح', 'عزاء']);
      expect(ContactSettings.fromMap(null), same(ContactSettings.defaults));
      // New categories get a fresh random id, never a legacy slot (PR #19).
      expect(d.newId(), matches(RegExp(r'^c[0-9a-z]{10}$')));
    });

    test('round trip, sorting, hidden ones and anonymous only for complaints / suggestions', () {
      final s = ContactSettings.fromMap({
        'categories': {
          'c3': 'complaint\u001f1\u001f1\u001f7\u001fشكوى\u001fComplaint\u001f',
          'c4': 'broken',
          'c2': {'labelAr': 'ب', 'kind': 'general', 'anon': true, 'order': 5, 'on': false},
          'c1': {'labelAr': 'أ', 'kind': 'complaint', 'anon': true, 'order': 9, 'subtypes': ['ok|x|', 'BAD|x|', 5]},
          'c99': {'labelAr': 'x'},
        }
      });
      // Any well-formed id is a category since PR #19 (stable random ids).
      expect(s.categories.map((c) => c.slot), ['c99', 'c2', 'c3', 'c1']);
      expect(s.visible.map((c) => c.slot), ['c99', 'c3', 'c1']);
      expect(s.bySlot('c3')!.allowsAnonymous, isTrue);
      expect(s.bySlot('c2')!.allowsAnonymous, isFalse, reason: 'general never anonymous');
      expect(s.bySlot('c2')!.encode(), 'general\u001f0\u001f0\u001f5\u001fب\u001f\u001f');
      expect(s.bySlot('c1')!.subtypes.map((x) => x.key), ['ok']);
      expect(ContactSettings.fromMap(s.toMap()).toMap(), s.toMap());
      expect(newSubtypeKey(['type1', 'type2']), 'type3');
    });

    test('inbox boxes and open status', () {
      expect(inboxBoxOf({'category': 'c3', 'anonymous': true}), 'anonymous');
      expect(inboxBoxOf({'category': 'c2'}), 'c2');
      expect(inboxBoxOf({'name': 'legacy'}), 'c1');
      expect(messageIsOpen({'status': 'new'}), isTrue);
      expect(messageIsOpen({'status': 'contacted'}), isTrue);
      expect(messageIsOpen({}), isTrue);
      for (final s in ['handled', 'confirmed', 'declined']) {
        expect(messageIsOpen({'status': s}), isFalse);
      }
    });

    test('anonymous payload stores no identity at all', () {
      final v = validateContactForm(ContactFormInput(
          name: 'Mina', phone: '01012345678', email: 'm@x.org', message: 'A complaint', category: d.bySlot('c3'), anonymous: true));
      expect(v.isValid, isTrue);
      expect(v.payload, {'category': 'c3', 'kind': 'complaint', 'anonymous': true, 'message': 'A complaint'});
      // Anonymous is ignored where the category does not allow it.
      final g = validateContactForm(ContactFormInput(name: '', message: 'Hello there', category: d.bySlot('c1'), anonymous: true));
      expect(g.errors.keys, containsAll([ContactField.name, ContactField.contact]));
    });

    test('bookings need a phone, an occasion, a date from today, a time, and deceasedName for condolence', () {
      final c2 = d.bySlot('c2');
      var v = validateContactForm(ContactFormInput(
          name: 'Mina', email: 'm@x.org', message: 'Hall please', category: c2, preferredDate: '2026-10-01', today: '2026-11-01'));
      expect(v.errors[ContactField.phone], ContactError.phoneRequired);
      expect(v.errors[ContactField.subtype], ContactError.subtypeRequired);
      expect(v.errors[ContactField.date], ContactError.dateInvalid);
      expect(v.errors[ContactField.time], ContactError.timeInvalid);
      v = validateContactForm(ContactFormInput(
          name: 'Mina',
          phone: '01012345678',
          message: 'Hall please',
          category: c2,
          bookingType: 'condolence',
          preferredDate: '2026-11-01',
          preferredTime: '18:00',
          deceasedName: 'Girgis Hanna',
          today: '2026-11-01'));
      expect(v.payload, {
        'category': 'c2',
        'kind': 'booking',
        'name': 'Mina',
        'phone': '01012345678',
        'email': '',
        'message': 'Hall please',
        'bookingType': 'condolence',
        'preferredDate': '2026-11-01',
        'preferredTime': '18:00',
        'deceasedName': 'Girgis Hanna',
      });
      expect(isValidIsoDate('2027-02-30'), isFalse);
      // Legacy callers (no category) keep the original payload shape.
      expect(validateContactForm(const ContactFormInput(name: 'Mina', phone: '01012345678', message: 'Hello there')).payload,
          {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello there'});
    });
  });

  group('public pages', () {
    testWidgets('a category page lists its visible items with cards; hidden or missing is unavailable, unknown route is 404', (tester) async {
      final (router, _) = await _pump(tester, '/section/youth-trips');
      expect(find.byKey(const Key('category-youth-trips')), findsOneWidget);
      expect(find.text('Youth trips'), findsWidgets);
      expect(find.text('Trips intro'), findsOneWidget);
      expect(find.byKey(const Key('entry-e1')), findsOneWidget);
      expect(find.text('A day by the sea'), findsOneWidget);
      expect(find.text('Register'), findsOneWidget);
      expect(find.text('Hidden trip'), findsNothing);
      expect(tester.takeException(), isNull);
      router.go('/section/hidden-cat');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('categoryUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);
      router.go('/section/nope');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('categoryUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);
      expect(find.text('This page is not available'), findsOneWidget);
      router.go('/no-such-route');
      await tester.pumpAndSettle();
      expect(find.byType(NotFoundPage), findsOneWidget);
      expect(find.text('Page not found'), findsOneWidget);
      // An empty category says so.
      router.go('/section/library');
      await tester.pumpAndSettle();
      expect(find.text('Nothing in this section yet'), findsOneWidget);
    });

    testWidgets('a custom page renders its blocks and donation info (display only); hidden or missing is unavailable, unknown route is 404', (tester) async {
      final (router, _) = await _pump(tester, '/page/donate');
      expect(find.byKey(const Key('page-donate')), findsOneWidget);
      expect(find.text('Building donations'), findsWidgets);
      expect(find.text('The new building'), findsOneWidget);
      expect(find.text('Every gift helps.'), findsOneWidget);
      expect(find.byKey(const Key('donationBlock')), findsOneWidget);
      expect(find.text('CIB 1000200030004'), findsOneWidget);
      expect(find.text('church@instapay'), findsOneWidget);
      expect(find.text('For information only: no payment is made on this site.'), findsOneWidget);
      expect(find.text('No link'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Contact us'));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/contact');
      router.go('/page/draft');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);
      router.go('/page/does-not-exist');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);
      expect(find.text('This page is not available'), findsOneWidget);
      router.go('/no-such-route');
      await tester.pumpAndSettle();
      expect(find.byType(NotFoundPage), findsOneWidget);
      expect(find.text('Page not found'), findsOneWidget);
    });

    testWidgets('menu: categories with showInNav under services, pages switched into the menu', (tester) async {
      await _pump(tester, '/');
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      final drawer = find.byType(Drawer);
      expect(find.descendant(of: drawer, matching: find.text('Youth trips')), findsOneWidget);
      expect(find.descendant(of: drawer, matching: find.text('Library')), findsNothing, reason: 'showInNav off');
      expect(find.descendant(of: drawer, matching: find.text('Hidden')), findsNothing);
      expect(find.descendant(of: drawer, matching: find.text('Building donations')), findsOneWidget);
    });

    testWidgets('menu hides empty category with showInNav: true, while direct route renders EmptyState', (tester) async {
      const emptyCat = CustomCategory(
        id: 'k-empty',
        slug: 'empty-cat',
        nameAr: 'قسم فارغ',
        nameEn: 'Empty Section',
        order: 5,
        showInNav: true,
      );
      final repo = _ControlledPagesRepo(
        Stream.value(_pages),
        cats: [..._cats, emptyCat],
        entries: _entries,
      );
      final (router, _) = await _pump(tester, '/', repo: repo);
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      final drawer = find.byType(Drawer);
      expect(find.descendant(of: drawer, matching: find.text('Youth trips')), findsOneWidget);
      expect(find.descendant(of: drawer, matching: find.text('Empty Section')), findsNothing,
          reason: 'empty category is hidden from menu');

      router.go('/section/empty-cat');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('category-empty-cat')), findsOneWidget);
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text('Nothing in this section yet'), findsOneWidget);
    });

    testWidgets('section switches: custom sections / pages off → not available and out of the menu', (tester) async {
      final (router, _) = await _pump(tester, '/section/youth-trips',
          repo: _Repo({Sections.customSections: false, Sections.customPages: false}));
      expect(find.byType(SectionUnavailable), findsOneWidget);
      router.go('/page/donate');
      await tester.pumpAndSettle();
      expect(find.byType(SectionUnavailable), findsOneWidget);
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(find.text('Youth trips'), findsNothing);
      expect(find.text('Building donations'), findsNothing);
    });

    testWidgets('EntryCard gates internal links via resolvePublicLink, omits empty action row, and keeps external links',
        (tester) async {
      final expiredPage = CustomPage(
        id: 'p-expired',
        slug: 'expired-page',
        titleAr: 'منتهية',
        titleEn: 'Expired Page',
        endsAt: CairoTime.at(2026, 10, 1).toUtc(),
      );
      final futurePage = CustomPage(
        id: 'p-future',
        slug: 'future-page',
        titleAr: 'قادمة',
        titleEn: 'Future Page',
        startsAt: CairoTime.at(2026, 12, 1).toUtc(),
      );
      const testEntries = [
        CategoryEntry(
          id: 'e-valid-page',
          categoryId: 'k1',
          titleAr: 'صفحة متاحة',
          titleEn: 'Valid page entry',
          externalUrl: '/page/donate',
          externalLabelEn: 'Live Page',
          order: 1,
        ),
        CategoryEntry(
          id: 'e-valid-section',
          categoryId: 'k1',
          titleAr: 'قسم متاح',
          titleEn: 'Valid section entry',
          externalUrl: '/section/youth-trips',
          externalLabelEn: 'Live Section',
          order: 2,
        ),
        CategoryEntry(
          id: 'e-valid-alias',
          categoryId: 'k1',
          titleAr: 'رابط بديل',
          titleEn: 'Valid alias entry',
          externalUrl: '/priests',
          externalLabelEn: 'Priests Alias',
          order: 3,
        ),
        CategoryEntry(
          id: 'e-external',
          categoryId: 'k1',
          titleAr: 'رابط خارجي',
          titleEn: 'External entry',
          externalUrl: 'https://example.org',
          externalLabelEn: 'External Site',
          order: 4,
        ),
        CategoryEntry(
          id: 'e-dead-disabled',
          categoryId: 'k1',
          titleAr: 'نشاط معطل',
          titleEn: 'Disabled route entry',
          externalUrl: '/activities',
          externalLabelEn: 'Disabled Activities',
          order: 5,
        ),
        CategoryEntry(
          id: 'e-dead-hidden-page',
          categoryId: 'k1',
          titleAr: 'صفحة مخفية',
          titleEn: 'Hidden page entry',
          externalUrl: '/page/draft',
          externalLabelEn: 'Hidden Page',
          order: 6,
        ),
        CategoryEntry(
          id: 'e-dead-expired-page',
          categoryId: 'k1',
          titleAr: 'صفحة منتهية',
          titleEn: 'Expired page entry',
          externalUrl: '/page/expired-page',
          externalLabelEn: 'Expired Page',
          order: 7,
        ),
        CategoryEntry(
          id: 'e-dead-future-page',
          categoryId: 'k1',
          titleAr: 'صفحة قادمة',
          titleEn: 'Future page entry',
          externalUrl: '/page/future-page',
          externalLabelEn: 'Future Page',
          order: 8,
        ),
        CategoryEntry(
          id: 'e-dead-empty-cat',
          categoryId: 'k1',
          titleAr: 'قسم فارغ',
          titleEn: 'Empty section entry',
          externalUrl: '/section/library',
          externalLabelEn: 'Empty Section',
          order: 9,
        ),
        CategoryEntry(
          id: 'e-dead-with-phone',
          categoryId: 'k1',
          titleAr: 'هاتف فقط',
          titleEn: 'Dead link with phone',
          contactPhone: '01012345678',
          externalUrl: '/page/draft',
          externalLabelEn: 'Dead With Phone',
          order: 10,
        ),
      ];
      final repo = _ControlledPagesRepoWithSections(
        Stream.value([..._pages, expiredPage, futurePage]),
        entries: testEntries,
        sections: const {Sections.activities: false},
      );
      final (router, _) = await _pump(tester, '/section/youth-trips', size: const Size(800, 4000), repo: repo);

      // Valid internal links render with arrow_forward_rounded.
      for (final (id, label) in const [
        ('e-valid-page', 'Live Page'),
        ('e-valid-section', 'Live Section'),
        ('e-valid-alias', 'Priests Alias'),
      ]) {
        final card = find.byKey(Key('entry-$id'));
        expect(card, findsOneWidget);
        expect(find.descendant(of: card, matching: find.text(label)), findsOneWidget);
        expect(find.descendant(of: card, matching: find.byIcon(Icons.arrow_forward_rounded)), findsOneWidget);
      }

      // External link renders unaffected with open_in_new_rounded.
      final extCard = find.byKey(const Key('entry-e-external'));
      expect(find.descendant(of: extCard, matching: find.text('External Site')), findsOneWidget);
      expect(find.descendant(of: extCard, matching: find.byIcon(Icons.open_in_new_rounded)), findsOneWidget);

      // Dead internal links without phone hide the chip AND omit the action row (SizedBox + Wrap).
      for (final (id, label) in const [
        ('e-dead-disabled', 'Disabled Activities'),
        ('e-dead-hidden-page', 'Hidden Page'),
        ('e-dead-expired-page', 'Expired Page'),
        ('e-dead-future-page', 'Future Page'),
        ('e-dead-empty-cat', 'Empty Section'),
      ]) {
        final card = find.byKey(Key('entry-$id'));
        expect(card, findsOneWidget);
        expect(find.descendant(of: card, matching: find.text(label)), findsNothing);
        expect(find.descendant(of: card, matching: find.byType(Wrap)), findsNothing,
            reason: 'EntryCard $id should omit action-chip Wrap when no phone or valid link exists');
      }

      // Dead internal link with phone still shows Call + WhatsApp but hides the dead link chip.
      final phoneCard = find.byKey(const Key('entry-e-dead-with-phone'));
      expect(find.descendant(of: phoneCard, matching: find.byType(Wrap)), findsOneWidget);
      expect(find.descendant(of: phoneCard, matching: find.byIcon(Icons.call)), findsOneWidget);
      expect(find.descendant(of: phoneCard, matching: find.byIcon(Icons.chat_rounded)), findsOneWidget);
      expect(find.descendant(of: phoneCard, matching: find.text('Dead With Phone')), findsNothing);

      // Tapping a valid canonicalized alias link navigates to the canonical route.
      await tester.ensureVisible(find.text('Priests Alias'));
      await tester.tap(find.text('Priests Alias'));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/about');
    });

    testWidgets('EntryCard hides /page/ links when customPages is disabled while keeping external URLs', (tester) async {
      const testEntries = [
        CategoryEntry(
          id: 'e-page',
          categoryId: 'k1',
          titleAr: 'صفحة مخصصة',
          titleEn: 'Custom page entry',
          externalUrl: '/page/donate',
          externalLabelEn: 'Donate Page',
          order: 1,
        ),
        CategoryEntry(
          id: 'e-ext',
          categoryId: 'k1',
          titleAr: 'خارجي',
          titleEn: 'External entry',
          externalUrl: 'https://example.org',
          externalLabelEn: 'External Link',
          order: 2,
        ),
      ];
      final repo = _ControlledPagesRepoWithSections(
        Stream.value(_pages),
        entries: testEntries,
        sections: const {Sections.customPages: false},
      );
      await _pump(tester, '/section/youth-trips', size: const Size(800, 2000), repo: repo);

      final pageCard = find.byKey(const Key('entry-e-page'));
      expect(pageCard, findsOneWidget);
      expect(find.descendant(of: pageCard, matching: find.text('Donate Page')), findsNothing);
      expect(find.descendant(of: pageCard, matching: find.byType(Wrap)), findsNothing);

      final extCard = find.byKey(const Key('entry-e-ext'));
      expect(find.descendant(of: extCard, matching: find.text('External Link')), findsOneWidget);
      expect(find.descendant(of: extCard, matching: find.byIcon(Icons.open_in_new_rounded)), findsOneWidget);
    });

    testWidgets('contact form: choose a type; anonymous hides identity fields and says so', (tester) async {
      final (_, repo) = await _pump(tester, '/contact', size: const Size(420, 4000));
      expect(find.byKey(const Key('contactCategory')), findsOneWidget);
      expect(find.byKey(const Key('anonSwitch')), findsNothing, reason: 'general inquiry');
      await tester.tap(find.byKey(const Key('contactCategory')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Complaint').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('anonSwitch')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('anonHint')), findsOneWidget);
      expect(find.byKey(const Key('contactNameField')), findsNothing);
      expect(find.byKey(const Key('contactEmailField')), findsNothing);
      expect(find.textContaining('this message is sent without any personal details'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'The hall was cold');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(repo.sent.single, {'category': 'c3', 'kind': 'complaint', 'anonymous': true, 'message': 'The hall was cold'});
    });

    testWidgets('contact form: a hall booking asks for the occasion, a date and a mobile', (tester) async {
      final (_, repo) = await _pump(tester, '/contact', size: const Size(420, 4000));
      await tester.tap(find.byKey(const Key('contactCategory')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hall booking').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preferredDate')), findsOneWidget);
      expect(find.byKey(const ValueKey('subtype-wedding')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('contactNameField')), 'Mina');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'We would like the hall');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(repo.sent, isEmpty);
      expect(find.text('Choose the occasion'), findsOneWidget);
      expect(find.text('A mobile number is required for a booking request'), findsOneWidget);
      expect(find.text('Choose a valid date from today on'), findsOneWidget);
    });

    testWidgets('contact form date picker uses Cairo today consistently with submit validation', (tester) async {
      resetContactRateLimiterForTest();
      addTearDown(resetContactRateLimiterForTest);
      // 22:30 UTC on 2026-11-01 is 00:30 Cairo time on 2026-11-02.
      final (_, repo) = await _pump(
        tester,
        '/contact',
        size: const Size(420, 4000),
        now: DateTime.utc(2026, 11, 1, 22, 30),
      );
      await tester.tap(find.byKey(const Key('contactCategory')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hall booking').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);

      // Day 1 (yesterday in Cairo) is before firstDate (2026-11-02) and cannot be selected.
      await tester.tap(find.text('1').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('preferredDate'))).controller!.text,
        '2026-11-02',
      );

      await tester.tap(find.byKey(const Key('preferredTime')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('preferredTime'))).controller!.text,
        '00:30',
      );

      await tester.tap(find.byKey(const ValueKey('subtype-wedding')));
      await tester.enterText(find.byKey(const Key('contactNameField')), 'Mina');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'Booking on Cairo today');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      expect(repo.sent.single['preferredDate'], '2026-11-02');
      expect(repo.sent.single['preferredTime'], '00:30');
    });
  });

  group('admin', () {
    final msgs = [
      AdminDoc('m1', {'name': 'Legacy Sender', 'message': 'old style', 'status': 'new', 'phone': '01012345678'}),
      AdminDoc('m2', {
        'category': 'c2', 'kind': 'booking', 'name': 'Bride Family', 'message': 'Hall', 'status': 'new', //
        'phone': '01012345678', 'bookingType': 'wedding', 'preferredDate': '2027-02-14',
      }),
      AdminDoc('m3', {'category': 'c3', 'kind': 'complaint', 'anonymous': true, 'message': 'Anon complaint', 'status': 'new'}),
      AdminDoc('m4', {'category': 'c9', 'kind': 'general', 'name': 'Old Type', 'message': 'gone type', 'status': 'handled'}),
    ];

    testWidgets('inbox: a box per category, the anonymous box, booking status and notes', (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final b = _Backend(lists: {'contact_messages': msgs});
      await tester.pumpWidget(_admin(MessagesScreen(repo: b)));
      await tester.pumpAndSettle();
      for (final k in ['all', 'c1', 'c2', 'c3', 'c4', 'anonymous', 'other']) {
        expect(find.byKey(ValueKey('box-$k')), findsOneWidget, reason: k);
      }
      await tester.tap(find.byKey(const ValueKey('box-anonymous')));
      await tester.pumpAndSettle();
      expect(find.text('Anonymous sender'), findsOneWidget);
      expect(find.text('Legacy Sender'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('box-c1')));
      await tester.pumpAndSettle();
      expect(find.text('Legacy Sender'), findsOneWidget, reason: 'messages without a category are general inquiries');
      await tester.tap(find.byKey(const ValueKey('box-c2')));
      await tester.pumpAndSettle();
      expect(find.text('Wedding'), findsOneWidget);
      expect(find.text('📅 14 Feb 2027'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bookingStatus-m2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmed').last);
      await tester.pumpAndSettle();
      expect(b.updates.single.$2, 'm2');
      expect(b.updates.single.$3, {'status': 'confirmed'});
      await tester.tap(find.byKey(const ValueKey('notes-m2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('adminNotesField')), 'Called back');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(b.updates.last.$3, {'adminNotes': 'Called back'});
      await tester.tap(find.byKey(const ValueKey('box-other')));
      await tester.tap(find.byKey(const ValueKey('filter-all')));
      await tester.pumpAndSettle();
      expect(find.text('Old Type'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('contact types: defaults shown, edits saved to settings/contact', (tester) async {
      tester.view.physicalSize = const Size(900, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final b = _Backend();
      await tester.pumpWidget(_admin(ContactCategoriesScreen(repo: b)));
      await tester.pumpAndSettle();
      for (final s in ['c1', 'c2', 'c3', 'c4']) {
        expect(find.byKey(ValueKey('contactCat-$s')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('catAnon-c3')), findsOneWidget);
      expect(find.byKey(const ValueKey('catAnon-c1')), findsNothing);
      // Delete "Suggestion" (c4) first, then add a type: it gets a fresh
      // random id, never c4 again (PR #19), so c4's old messages are not
      // re-labelled.
      await tester.tap(find.byKey(const ValueKey('removeCat-c4')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addContactCat')));
      await tester.pumpAndSettle();
      final labelKeys = find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> && RegExp(r'^catLabelAr-c[0-9a-z]{10}-1$').hasMatch(k.value);
      });
      expect(labelKeys, findsOneWidget);
      final newId = (tester.widget(labelKeys).key! as ValueKey<String>).value.split('-')[1];
      expect(newId, isNot('c4'));
      expect(newId, isNot('c5'));
      await tester.enterText(labelKeys, 'شكر');
      await tester.pump();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      final cats = b.savedDocs['settings/contact']!['categories'] as Map;
      expect(cats.keys, ['c1', 'c2', 'c3', newId]);
      final saved = ContactSettings.fromMap({'categories': cats});
      expect(saved.bySlot(newId)!.labelAr, 'شكر');
      expect(saved.bySlot('c4'), isNull);
      expect(cats['c2'], 'booking\u001f1\u001f0\u001f20\u001fحجز قاعة\u001fHall booking\u001fwedding|فرح|Wedding\u001econdolence|عزاء|Condolence');
    });

    testWidgets(
        'P3-31: ContactCategoriesScreen shows UnsavedBar on edits, confirms deletion by name, cancel keeps it, 320px/200% clean',
        (tester) async {
      tester.view.physicalSize = const Size(320, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final locale in [const Locale('ar'), const Locale('en')]) {
        final b = _Backend();
        await tester.pumpWidget(
          _admin(ContactCategoriesScreen(key: ValueKey('cats-${locale.languageCode}'), repo: b), locale: locale),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // No UnsavedBar before edits.
        expect(find.byKey(const Key('unsaved-bar')), findsNothing);

        // Removing a type opens a confirmation naming it; cancelling preserves it cleanly.
        await tester.ensureVisible(find.byKey(const ValueKey('removeCat-c4')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('removeCat-c4')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining(locale.languageCode == 'ar' ? 'اقتراح' : 'Suggestion'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('contactCat-c4')), findsOneWidget);
        expect(find.byKey(const Key('unsaved-bar')), findsNothing);

        // Confirming removes the type and surfaces UnsavedBar.
        await tester.tap(find.byKey(const ValueKey('removeCat-c4')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('contactCat-c4')), findsNothing);
        expect(find.byKey(const Key('unsaved-bar')), findsOneWidget);
        expect(find.byKey(const Key('unsaved-bar-save')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'ContactCategoriesScreen 320px locale=${locale.languageCode}');

        // Saving through UnsavedBar writes settings/contact and clears dirty state.
        await tester.tap(find.byKey(const Key('unsaved-bar-save')));
        await tester.pumpAndSettle();
        expect(b.savedDocs.containsKey('settings/contact'), isTrue);
        expect(find.byKey(const Key('unsaved-bar')), findsNothing);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Ordinary field edit also surfaces UnsavedBar and S3 jargon never appears in Arabic.
        final c1Ar = find.byWidgetPredicate(
          (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('catLabelAr-c1-'),
        );
        await tester.enterText(c1Ar, 'استفسار عام محدث');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('unsaved-bar')), findsOneWidget);
        if (locale.languageCode == 'ar') {
          final allText = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
              .join(' ');
          for (final banned in ['Firebase', 'UID', 'App Check', 'Sentry', 'APK', 'HH:mm']) {
            expect(allText, isNot(contains(banned)));
          }
        }
      }
    });

    testWidgets(
        'P3-31: remote snapshot during remove confirmation removes by slot without RangeError',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      const c1 = ContactCategory(slot: 'c1', labelAr: 'استفسار', labelEn: 'Inquiry', order: 10);
      const c2 = ContactCategory(slot: 'c2', labelAr: 'اقتراح', labelEn: 'Suggestion', order: 20);
      final ctrl = StreamController<AdminDoc?>.broadcast();
      addTearDown(ctrl.close);
      final repo = _StreamContactBackend(ctrl.stream);

      await tester.pumpWidget(_admin(ContactCategoriesScreen(key: const Key('cats-remote-reorder'), repo: repo)));
      ctrl.add(AdminDoc('contact', ContactSettings(const [c1, c2]).toMap()));
      await tester.pumpAndSettle();

      // Open remove confirmation for c1 (index 0), then simulate remote reorder [c2, c1].
      await tester.tap(find.byKey(const ValueKey('removeCat-c1')));
      await tester.pumpAndSettle();
      ctrl.add(AdminDoc(
        'contact',
        ContactSettings([
          c2.copyWith(order: 10),
          c1.copyWith(order: 20),
        ]).toMap(),
      ));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('contactCat-c2'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('contactCat-c1'))).dy),
      );

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('contactCat-c1')), findsNothing);
      expect(find.byKey(const ValueKey('contactCat-c2')), findsOneWidget);

      // Second scenario: remote snapshot already deleted c1 leaving only 1 category [c2].
      final ctrl2 = StreamController<AdminDoc?>.broadcast();
      addTearDown(ctrl2.close);
      final repo2 = _StreamContactBackend(ctrl2.stream);

      await tester.pumpWidget(_admin(ContactCategoriesScreen(key: const Key('cats-remote-gone'), repo: repo2)));
      ctrl2.add(AdminDoc('contact', ContactSettings(const [c1, c2]).toMap()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('removeCat-c1')));
      await tester.pumpAndSettle();
      ctrl2.add(AdminDoc('contact', ContactSettings(const [c2]).toMap()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('contactCat-c2')), findsOneWidget);
    });

    testWidgets('deleting a custom category hides its items (confirm dialog), then soft-deletes it', (tester) async {
      final b = _Backend(lists: {
        'categories': [AdminDoc('k1', {'nameAr': 'رحلات', 'nameEn': 'Trips', 'slug': 'trips', 'order': 10})],
        'entries': [
          AdminDoc('e1', {'categoryId': 'k1', 'titleAr': 'أ'}),
          AdminDoc('e2', {'categoryId': 'k1', 'titleAr': 'ب', 'visible': false}),
          AdminDoc('e3', {'categoryId': 'k9', 'titleAr': 'ج'}),
        ],
      });
      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('categories')!)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin-collectionNote')), findsOneWidget);
      final deleteK1 = find.byKey(const ValueKey('delete-k1'));
      await tester.ensureVisible(deleteK1);
      await tester.pump();
      await tester.tap(deleteK1);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deleteCategoryDialog')), findsOneWidget);
      expect(find.textContaining('items are hidden from the site, never deleted'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(b.updates.map((u) => '${u.$1}/${u.$2}'), ['entries/e1', 'categories/k1']);
      expect(b.updates.first.$3, {'visible': false});
      expect(b.updates[1].$3['visible'], false);
      expect(b.updates[1].$3['deletedAt'], isA<DateTime>());
      expect(b.deletes, isEmpty);
    });

    testWidgets('deleting a custom category warns about linked section pages and unlinks them in one batchWrite',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final b = _Backend(lists: {
        'categories': [AdminDoc('k1', {'nameAr': 'رحلات', 'nameEn': 'Trips', 'slug': 'trips', 'order': 10})],
        'entries': [
          AdminDoc('e1', {'categoryId': 'k1', 'titleAr': 'أ'}),
          AdminDoc('e2', {'categoryId': 'k1', 'titleAr': 'ب', 'visible': false}),
        ],
        'pages': [
          AdminDoc('p1', {
            'titleAr': 'صفحة ١',
            'titleEn': 'Linked Page 1',
            'slug': 'linked-1',
            'placement': 'section',
            'categoryId': 'k1',
          }),
          AdminDoc('p2', {
            'titleAr': 'صفحة أخرى',
            'titleEn': 'Other Page',
            'slug': 'other',
            'placement': 'section',
            'categoryId': 'k9',
          }),
          AdminDoc('p3', {
            'titleAr': 'صفحة لينك',
            'titleEn': 'Link Page',
            'slug': 'link-only',
            'placement': 'link',
            'categoryId': 'k1',
          }),
          AdminDoc('p4', {
            'titleAr': 'محذوفة',
            'titleEn': 'Soft Deleted Page',
            'slug': 'soft-del',
            'placement': 'section',
            'categoryId': 'k1',
            'deletedAt': DateTime.utc(2026, 1, 1),
          }),
        ],
      });
      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('categories')!)));
      await tester.pumpAndSettle();
      final delBtn = find.byKey(const ValueKey('delete-k1'));
      await tester.ensureVisible(delBtn);
      await tester.tap(delBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deleteCategoryDialog')), findsOneWidget);
      expect(find.textContaining('1 linked page(s) will also be detached'), findsOneWidget);
      expect(find.byKey(const ValueKey('deleteCatPage-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('deleteCatPage-p2')), findsNothing);
      expect(find.byKey(const ValueKey('deleteCatPage-p3')), findsNothing);
      expect(find.byKey(const ValueKey('deleteCatPage-p4')), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(b.batchCalls.length, 1);
      final batch = b.batchCalls.single;
      expect(batch.updates[('entries', 'e1')], {'visible': false});
      expect(batch.updates[('pages', 'p1')], {'placement': 'link', 'categoryId': ''});
      expect(batch.updates.containsKey(('pages', 'p2')), isFalse);
      expect(batch.updates.containsKey(('pages', 'p3')), isFalse);
      expect(batch.updates[('categories', 'k1')]?['visible'], false);
      expect(batch.updates[('categories', 'k1')]?['deletedAt'], isA<DateTime>());
      expect(batch.deletes, isEmpty);
    });

    testWidgets('editors: category choice for items, link picker for notices', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Map<String, dynamic>? saved;
      await tester.pumpWidget(_admin(DocEditor(
        title: 'Notice',
        fields: collectionById('alerts')!.fields,
        def: collectionById('alerts'),
        popOnSave: false,
        onSave: (d) async => saved = d,
        linkTargets: const [('/page/donate', 'Building donations'), ('/contact', 'Contact us')],
      )));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تنويه');
      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('linkPick-link')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('linkTarget-/page/donate')));
      await tester.pumpAndSettle();
      final state = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(state.collect()['link'], '/page/donate');
      await state.save();
      await tester.pumpAndSettle();
      expect(saved?['link'], '/page/donate');

      await tester.pumpWidget(_admin(DocEditor(
        key: const ValueKey('entry'),
        title: 'Item',
        fields: collectionById('entries')!.fields,
        def: collectionById('entries'),
        popOnSave: false,
        onSave: (d) async {},
        data: const {'categoryId': 'deleted-one', 'titleAr': 'x'},
        dynamicChoices: const {
          'categories': [('k1', 'Youth trips'), ('k3', 'Library')]
        },
      )));
      await tester.pumpAndSettle();
      expect(find.text('(deleted or no section)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('field-categoryId')));
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsWidgets);
    });

    testWidgets('page editor shows only the fields of each block type', (tester) async {
      tester.view.physicalSize = const Size(900, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_admin(DocEditor(
        title: 'Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {},
        data: const {
          'slug': 'donate',
          'titleAr': 'تبرع',
          'blocks': [
            'heading\u001fع\u001f\u001f\u001f\u001f\u001f',
            {'type': 'donation', 'textAr': '', 'textEn': '', 'url': '', 'account': 'CIB', 'instapay': '', 'wallet': ''},
          ],
        },
        takenSlugs: const {'donate-2'},
      )));
      await tester.pumpAndSettle();
      // Two rows: heading has no account / url fields, donation has them (no url).
      expect(find.byKey(const ValueKey('field-account')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-url')), findsNothing);
      final state = tester.state<DocEditorState>(find.byType(DocEditor));
      // Every row is stored as one string of the 7 fields (firestore.rules validPageBlock).
      expect(state.collect()['blocks'], [
        'heading\u001fع\u001f\u001f\u001f\u001f\u001f',
        'donation\u001f\u001f\u001f\u001fCIB\u001f\u001f',
      ]);
      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-slug')), 'donate-2');
      await tester.pump();
      expect(find.text('This address is already used'), findsOneWidget);
    });
  });

  group('PR 3D (P1-14..P1-18)', () {
    test('P1-14: slugFromTitle generates valid, unique slugs from Arabic, empty, and long titles', () {
      final first = slugFromTitle('تبرعات المبنى الجديد', taken: const {});
      expect(isValidSlug(first), isTrue, reason: first);
      expect(first, isNotEmpty);

      final second = slugFromTitle('تبرعات المبنى الجديد', taken: {first});
      expect(isValidSlug(second), isTrue);
      expect(second, isNot(first));
      expect(second, endsWith('-2'));

      final blank = slugFromTitle('   ', taken: const {});
      expect(blank, 'page');
      expect(isValidSlug(blank), isTrue);

      final symbols = slugFromTitle('؟؟؟ *** !!!', taken: {'page', 'page-2'});
      expect(symbols, 'page-3');
      expect(isValidSlug(symbols), isTrue);

      final longBase = slugFromTitle('أ' * 120, taken: const {});
      expect(isValidSlug(longBase), isTrue);
      final longDup = slugFromTitle('أ' * 120, taken: {longBase});
      expect(isValidSlug(longDup), isTrue);
      expect(longDup, isNot(longBase));
    });

    testWidgets('P1-14: DocEditor auto-generates slug for new pages, hides under Advanced, preserves saved slugs',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_admin(DocEditor(
        title: 'New Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {},
        takenSlugs: {'tbraat'},
      )));
      await tester.pumpAndSettle();

      // Slug is tucked inside collapsed Advanced group, unseen by default.
      expect(find.byKey(const ValueKey('groupCard-advanced')), findsOneWidget);
      final slugFinder = find.byKey(const ValueKey('field-slug'));
      expect(slugFinder.hitTestable(), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تبرعات');
      await tester.pump();
      final newState = tester.state<DocEditorState>(find.byType(DocEditor));
      final generated = newState.collect()['slug'] as String;
      expect(isValidSlug(generated), isTrue);
      expect(generated, isNot('tbraat'));

      // Existing saved page: editing titleAr never alters its existing slug.
      await tester.pumpWidget(_admin(DocEditor(
        key: const ValueKey('saved-page'),
        title: 'Edit Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {},
        data: const {'slug': 'existing-slug', 'titleAr': 'قديم'},
      )));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'عنوان مختلف تماما');
      await tester.pump();
      final editState = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(editState.collect()['slug'], 'existing-slug');
    });

    testWidgets('P1-14: saving with an invalid or taken slug auto-expands Advanced group', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_admin(DocEditor(
        title: 'Edit Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {},
        data: const {'slug': 'Invalid Slug!', 'titleAr': 'عنوان'},
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-slug')).hitTestable(), findsNothing);

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('error-summary-slug')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-slug')).hitTestable(), findsOneWidget);
    });

    test('P1-15: donationPageTemplate has empty financial fields, no personal data, and passes validateDocument', () {
      final tpl = donationPageTemplate();
      final blocks = [
        for (final raw in tpl['blocks']! as List) PageBlock.fromStored(raw)!,
      ];
      final donation = blocks.singleWhere((b) => b.type == BlockTypes.donation);
      expect(donation.account, isEmpty);
      expect(donation.instapay, isEmpty);
      expect(donation.wallet, isEmpty);
      expect(tpl.toString(), isNot(contains(RegExp(r'01[0-2,5]\d{8}'))));

      final slug = slugFromTitle(tpl['titleAr']! as String, taken: const {});
      final filled = {
        ...tpl,
        'slug': slug,
        'blocks': [
          for (final b in blocks)
            b.type == BlockTypes.donation
                ? const PageBlock(type: BlockTypes.donation, account: 'CIB 123456').encode()
                : b.encode(),
        ],
      };
      expect(validateDocument(collectionById('pages'), filled), isNull);
    });

    testWidgets('P1-15: adding a page from CollectionListScreen offers donation template and saves in <= 5 steps',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _Backend();
      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('pages')!)));
      await tester.pumpAndSettle();

      // Step 1: tap Add (+)
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addPageDialog')), findsOneWidget);
      expect(find.byKey(const Key('addPage-donation')), findsOneWidget);

      // Step 2: choose Donations template
      await tester.tap(find.byKey(const Key('addPage-donation')));
      await tester.pumpAndSettle();

      final state = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(state.dirty, isFalse, reason: 'initial auto-slug sync must not falsely dirty template');
      expect(isValidSlug(state.collect()['slug'] as String), isTrue);

      // Step 3: fill account field
      await tester.enterText(find.byKey(const ValueKey('field-account')), 'NBE 999888');
      await tester.pump();

      // Step 4: tap Save
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      // splitSavePayload writes base fields then `blocks` on its own write (2 writes).
      expect(b.saves.length, 2);
      expect(b.saves.every((s) => s.$1 == 'pages'), isTrue);
      final merged = {for (final s in b.saves) ...s.$3};
      expect(isValidSlug(merged['slug'] as String), isTrue);
      final savedBlocks = [for (final raw in merged['blocks'] as List) PageBlock.fromStored(raw)!];
      expect(savedBlocks.any((bl) => bl.type == BlockTypes.donation && bl.account == 'NBE 999888'), isTrue);
    });

    testWidgets('P1-16 & P1-17: empty sections prompt opens editor; populated sections nest items and unassigned card',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final emptyBackend = _Backend();
      await tester.pumpWidget(_admin(CollectionListScreen(repo: emptyBackend, def: collectionById('categories')!)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('emptyCategories')), findsOneWidget);
      expect(find.byKey(const Key('addFirstSectionBtn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('addFirstSectionBtn')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Populated sections + entries + orphan entry
      final popBackend = _Backend(lists: {
        'categories': [
          AdminDoc('k1', {'nameAr': 'رحلات', 'nameEn': 'Trips', 'slug': 'trips', 'order': 10}),
          AdminDoc('k2', {'nameAr': 'مكتبة', 'nameEn': 'Library', 'slug': 'library', 'order': 20}),
        ],
        'entries': [
          AdminDoc('e1', {'categoryId': 'k1', 'titleAr': 'الإسكندرية', 'titleEn': 'Alex'}),
          AdminDoc('e9', {'categoryId': 'deleted', 'titleAr': 'يتيمة', 'titleEn': 'Orphan'}),
        ],
      });
      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('populated-categories'),
        child: _admin(CollectionListScreen(repo: popBackend, def: collectionById('categories')!)),
      ));
      await tester.pumpAndSettle();

      final k1Tile = find.byKey(const ValueKey('k1'));
      final k2Tile = find.byKey(const ValueKey('k2'));
      expect(k1Tile, findsOneWidget);
      expect(k2Tile, findsOneWidget);
      expect(find.descendant(of: k1Tile, matching: find.byKey(const ValueKey('entry-e1'))), findsOneWidget);
      expect(find.descendant(of: k2Tile, matching: find.text('No items in this section yet')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('unassignedItemsCard')), matching: find.byKey(const ValueKey('entry-e9'))),
          findsOneWidget);

      // Tap "+ Add item" inside k2 -> choose "Quick card" pre-selects categoryId == 'k2'
      await tester.tap(find.byKey(const ValueKey('addEntryIn-k2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('addQuickCard-k2')));
      await tester.pumpAndSettle();
      final entryEditor = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(entryEditor.collect()['categoryId'], 'k2');
    });

    testWidgets('P1-17: section/page hints and strings do not point to other screens', (tester) async {
      registerAdminStrings();
      late String delAr, delEn;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(builder: (c) {
          delAr = c.tr('catDeleteConfirm', {'n': 'س', 'c': '١'});
          return const SizedBox.shrink();
        }),
      ));
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(builder: (c) {
          delEn = c.tr('catDeleteConfirm', {'n': 'X', 'c': '1'});
          return const SizedBox.shrink();
        }),
      ));

      final catDef = collectionById('categories')!;
      final pageDef = collectionById('pages')!;
      final checkStrings = [
        catDef.noteAr,
        catDef.noteEn,
        pageDef.noteAr,
        pageDef.noteEn,
        for (final f in [...catDef.fields, ...pageDef.fields]) ...[f.hintAr, f.hintEn],
        delAr,
        delEn,
        ...adminStrings['emptySectionsPrompt']!,
        ...adminStrings['addFirstSection']!,
      ];
      for (final s in checkStrings) {
        expect(s, isNot(contains('الأقسام والصفحة الرئيسية')));
        expect(s, isNot(contains('عناوين الصفحات')));
        expect(s, isNot(contains('عناصر الأقسام')));
        expect(s, isNot(contains('Section items')));
        expect(s, isNot(contains('Sections & home page')));
      }
    });

    test('P1-18: CustomPage placement backward compatibility, sectionPages, and featuredPages', () {
      final legacyNav = CustomPage.fromMap('p1', {'slug': 'a', 'titleAr': 'أ', 'showInNav': true});
      expect(legacyNav.placement, PagePlacements.nav);
      expect(legacyNav.inNav, isTrue);

      final legacyLink = CustomPage.fromMap('p2', {'slug': 'b', 'titleAr': 'ب'});
      expect(legacyLink.placement, PagePlacements.link);
      expect(legacyLink.inNav, isFalse);

      final badPlacement = CustomPage.fromMap('p3', {'slug': 'c', 'titleAr': 'ج', 'placement': 'unknown', 'showInNav': true});
      expect(badPlacement.placement, PagePlacements.nav);

      final inSec = CustomPage.fromMap('p4', {
        'slug': 'd',
        'titleAr': 'د',
        'placement': 'section',
        'categoryId': 'k1',
        'featured': true,
      });
      final hidden = CustomPage.fromMap('p5', {
        'slug': 'e',
        'titleAr': 'هـ',
        'placement': 'section',
        'categoryId': 'k1',
        'featured': true,
        'visible': false,
      });

      expect(inSec.effectivePlacement, PagePlacements.section);
      expect(inSec.categoryId, 'k1');
      expect(sectionPages('k1', [legacyNav, inSec, hidden]).map((p) => p.id), ['p4']);
      expect(sectionPages('k2', [legacyNav, inSec, hidden]), isEmpty);
      expect(featuredPages([legacyNav, inSec, hidden]).map((p) => p.id), ['p4']);
    });

    test('featuredPages sorting: order first, then updatedAt newest-first, then null updatedAt last, ties keep original index', () {
      final p1 = CustomPage.fromMap('p1', {
        'slug': 'p1',
        'titleAr': 'Page 1',
        'featured': true,
        'order': 10,
        'updatedAt': '2026-11-10T10:00:00Z',
      });
      final p2 = CustomPage.fromMap('p2', {
        'slug': 'p2',
        'titleAr': 'Page 2',
        'featured': true,
        'order': 0,
        'updatedAt': '2026-11-05T10:00:00Z',
      });
      final p3 = CustomPage.fromMap('p3', {
        'slug': 'p3',
        'titleAr': 'Page 3',
        'featured': true,
        'order': 0,
        'updatedAt': DateTime(2026, 11, 15, 10, 0),
      });
      final p4 = CustomPage.fromMap('p4', {
        'slug': 'p4',
        'titleAr': 'Page 4',
        'featured': true,
        'order': 0,
      });
      final p5 = CustomPage.fromMap('p5', {
        'slug': 'p5',
        'titleAr': 'Page 5',
        'featured': true,
        'order': 0,
      });

      // p3 (order 0, 2026-11-15) > p2 (order 0, 2026-11-05) > p4 (order 0, null) > p5 (order 0, null) > p1 (order 10)
      final sorted = featuredPages([p1, p4, p2, p5, p3]);
      expect(sorted.map((p) => p.id), ['p3', 'p2', 'p4', 'p5', 'p1']);
    });

    test('isCategoryNonEmpty and publicNonEmptyCategories filter empty categories and non-section pages', () {
      const catWithEntry = CustomCategory(id: 'c1', slug: 'c1', nameAr: 'قسم 1', order: 10);
      const catWithSectionPage = CustomCategory(id: 'c2', slug: 'c2', nameAr: 'قسم 2', order: 20);
      const catEmpty = CustomCategory(id: 'c3', slug: 'c3', nameAr: 'قسم فارغ', order: 30);
      const catWithHiddenEntry = CustomCategory(id: 'c4', slug: 'c4', nameAr: 'قسم 4', order: 40);
      const catWithNonSectionPage = CustomCategory(id: 'c5', slug: 'c5', nameAr: 'قسم 5', order: 50);

      final entries = [
        CategoryEntry.fromMap('e1', {'categoryId': 'c1', 'titleAr': 'عنصر 1', 'visible': true}),
        CategoryEntry.fromMap('e2', {'categoryId': 'c4', 'titleAr': 'عنصر مخفي', 'visible': false}),
      ];

      final pages = [
        CustomPage.fromMap('p1', {
          'slug': 'page-sec',
          'titleAr': 'صفحة قسم',
          'categoryId': 'c2',
          'placement': 'section',
          'visible': true,
        }),
        CustomPage.fromMap('p2', {
          'slug': 'page-sec-hidden',
          'titleAr': 'صفحة قسم مخفية',
          'categoryId': 'c3',
          'placement': 'section',
          'visible': false,
        }),
        CustomPage.fromMap('p3', {
          'slug': 'page-link',
          'titleAr': 'صفحة رابط',
          'categoryId': 'c5',
          'placement': 'link',
          'visible': true,
        }),
        CustomPage.fromMap('p4', {
          'slug': 'page-nav',
          'titleAr': 'صفحة قائمة',
          'categoryId': 'c5',
          'placement': 'nav',
          'visible': true,
        }),
      ];

      expect(isCategoryNonEmpty(catWithEntry, entries, pages), isTrue);
      expect(isCategoryNonEmpty(catWithSectionPage, entries, pages), isTrue);
      expect(isCategoryNonEmpty(catEmpty, entries, pages), isFalse);
      expect(isCategoryNonEmpty(catWithHiddenEntry, entries, pages), isFalse);
      expect(isCategoryNonEmpty(catWithNonSectionPage, entries, pages), isFalse);

      final result = publicNonEmptyCategories(
        [catWithEntry, catWithSectionPage, catEmpty, catWithHiddenEntry, catWithNonSectionPage],
        entries,
        pages,
      );
      expect(result.map((c) => c.id), ['c1', 'c2']);
    });

    testWidgets('P1-18: DocEditor syncs nav showInNav and requires categoryId for section placement', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(_admin(DocEditor(
        title: 'Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async => saved = d,
        data: const {'slug': 'p', 'titleAr': 'صفحة', 'showInNav': true},
        dynamicChoices: const {
          'categories': [('k1', 'Youth trips')],
        },
      )));
      await tester.pumpAndSettle();

      // Legacy showInNav: true promotes placement to nav.
      final state = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(state.collect()['placement'], PagePlacements.nav);
      expect(state.collect()['showInNav'], isTrue);
      expect(find.byKey(const ValueKey('field-categoryId')), findsNothing);

      // Switch to link -> showInNav becomes false
      await tester.tap(find.byKey(const ValueKey('field-placement')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Link only').last);
      await tester.pumpAndSettle();
      expect(state.collect()['showInNav'], isFalse);

      // Switch to section -> categoryId appears and is required before save succeeds
      await tester.tap(find.byKey(const ValueKey('field-placement')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inside a section').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-categoryId')), findsOneWidget);

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNull, reason: 'section placement requires categoryId');

      await tester.tap(find.byKey(const ValueKey('field-categoryId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Youth trips').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('field-featured')));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved?['placement'], PagePlacements.section);
      expect(saved?['categoryId'], 'k1');
      expect(saved?['featured'], isTrue);
      expect(saved?['showInNav'], isFalse);
    });

    testWidgets('P1-18: section-placed & featured pages appear on CategoryPage/HomePage and hide when customPages is off',
        (tester) async {
      final (router, _) = await _pump(tester, '/section/youth-trips', size: const Size(320, 3000));
      expect(find.byKey(const Key('sectionPage-trips-faq')), findsOneWidget);
      expect(find.text('Trips guide'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.descendant(
        of: find.byKey(const Key('sectionPage-trips-faq')),
        matching: find.text('Learn more'),
      ));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/page/trips-faq');

      // Featured card renders on HomePage
      router.go('/');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-featuredPages')), findsOneWidget);
      expect(find.byKey(const Key('featuredPage-trips-faq')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Feature switch off hides both section cards and featured home cards
      final (routerOff, _) = await _pump(
        tester,
        '/section/youth-trips',
        size: const Size(320, 3000),
        repo: _Repo({Sections.customPages: false}),
      );
      expect(find.byKey(const Key('sectionPage-trips-faq')), findsNothing);
      routerOff.go('/');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('featuredPage-trips-faq')), findsNothing);
    });

    testWidgets('PR #77 review fixes: persisted partial save locks auto-slug; categories loading/error/filter/unconfirmed; category page loading/error',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // 1. doc_editor: partial chunked save sets _persisted = true; editing titleAr
      // before retry must not mutate the persisted slug.
      var saveCalls = 0;
      await tester.pumpWidget(_admin(DocEditor(
        title: 'New Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {
          saveCalls++;
          if (saveCalls == 2) throw StateError('blocks write failed');
        },
        newDefaults: const {
          'titleAr': 'عنوان أول',
          'blocks': ['paragraph\u001fنص\u001f\u001f\u001f\u001f\u001f'],
        },
      )));
      await tester.pumpAndSettle();
      final docState = tester.state<DocEditorState>(find.byType(DocEditor));
      final initialSlug = docState.collect()['slug'] as String;
      expect(isValidSlug(initialSlug), isTrue);

      await docState.save();
      await tester.pumpAndSettle();
      expect(saveCalls, 2);

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'عنوان مختلف تماما');
      await tester.pump();
      expect(docState.collect()['slug'], initialSlug);

      // 2. collection_list: entries stream loading & error states
      final entriesCtrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(entriesCtrl.close);
      final loadingBackend = _StreamEntriesBackend(
        cats: [AdminDoc('k1', {'nameAr': 'رحلات', 'nameEn': 'Trips', 'slug': 'trips', 'order': 10})],
        entriesStream: entriesCtrl.stream,
      );
      await tester.pumpWidget(_admin(CollectionListScreen(repo: loadingBackend, def: collectionById('categories')!)));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const Key('emptyCategories')), findsNothing);

      entriesCtrl.addError('entries load boom');
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(CollectionListScreen),
          matching: find.text(adminStrings['adminErrGeneric']![1]),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('entries load boom'), findsNothing);

      // 3. collection_list: Unconfirmed filter chip shown for entries.hasSample &
      // filter-hidden entries render noMatches instead of sectionEmptyItems.
      final filterBackend = _Backend(lists: {
        'categories': [
          AdminDoc('k1', {'nameAr': 'رحلات', 'nameEn': 'Trips', 'slug': 'trips', 'order': 10}),
          AdminDoc('k2', {'nameAr': 'مكتبة', 'nameEn': 'Library', 'slug': 'library', 'order': 20}),
        ],
        'entries': [
          AdminDoc('e1', {'categoryId': 'k1', 'titleAr': 'الإسكندرية', 'titleEn': 'Alex', 'sample': false}),
          AdminDoc('e2', {'categoryId': 'k2', 'titleAr': 'كتاب', 'titleEn': 'Book', 'sample': true}),
        ],
      });
      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('cat-filters'),
        child: _admin(CollectionListScreen(repo: filterBackend, def: collectionById('categories')!)),
      ));
      await tester.pumpAndSettle();

      // Search for k1's title ("Trips") which does not match entry e1 ("Alex").
      await tester.enterText(find.byKey(const Key('admin-search')), 'Trips');
      await tester.pump();
      final k1Tile = find.byKey(const ValueKey('k1'));
      expect(k1Tile, findsOneWidget);
      expect(find.descendant(of: k1Tile, matching: find.text('No matching items')), findsOneWidget);
      expect(find.descendant(of: k1Tile, matching: find.text('No items in this section yet')), findsNothing);

      await tester.enterText(find.byKey(const Key('admin-search')), '');
      await tester.pump();

      // Unconfirmed chip must appear and filter down to k2 + e2.
      final unconfirmedChip = find.widgetWithText(ChoiceChip, 'Unconfirmed');
      expect(unconfirmedChip, findsOneWidget);
      await tester.tap(unconfirmedChip);
      await tester.pump();
      expect(find.byKey(const ValueKey('k1')), findsNothing);
      expect(find.byKey(const ValueKey('k2')), findsOneWidget);
      expect(find.byKey(const ValueKey('entry-e2')), findsOneWidget);

      // 4. CategoryPage: loading & error states for customPagesProvider
      final pagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl.close);
      final customPagesRepo = _ControlledPagesRepo(pagesCtrl.stream, entries: const []);
      await _pump(tester, '/section/youth-trips', repo: customPagesRepo, settle: false);
      await tester.pump();
      expect(find.text('No content in this section yet'), findsNothing);
      expect(find.byType(SkeletonList), findsOneWidget);

      pagesCtrl.addError(StateError('pages boom'));
      await tester.pump();
      expect(find.byType(ErrorState), findsOneWidget);
      expect(find.text('No content in this section yet'), findsNothing);
    });

    testWidgets('PR #77 review fix: CategoryPage keeps loaded entries visible when customPagesProvider errors',
        (tester) async {
      final pagesCtrl2 = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl2.close);
      final mixedRepo = _ControlledPagesRepo(pagesCtrl2.stream, entries: _entries);
      await _pump(tester, '/section/youth-trips', repo: mixedRepo, settle: false);
      await tester.pump();
      expect(find.byKey(const Key('entry-e1')), findsOneWidget);
      pagesCtrl2.addError(StateError('pages boom 2'));
      await tester.pump();
      expect(find.byKey(const Key('entry-e1')), findsOneWidget);
      expect(find.byType(ErrorState), findsOneWidget);
    });

    test('UX fix: CustomPage with stored categoryId and link/nav placement never appears in sectionPages', () {
      final pageMatchingExisting = CustomPage.fromMap('p-link-1', {
        'slug': 'link-1',
        'titleAr': 'رابط',
        'placement': PagePlacements.link,
        'categoryId': 'k1',
      });
      final pageMatchingDeleted = CustomPage.fromMap('p-link-2', {
        'slug': 'link-2',
        'titleAr': 'رابط مع قسم محذوف',
        'placement': PagePlacements.link,
        'categoryId': 'deleted-category-999',
      });
      final pageNavWithCategory = CustomPage.fromMap('p-nav-1', {
        'slug': 'nav-1',
        'titleAr': 'قائمة',
        'placement': PagePlacements.nav,
        'categoryId': 'k1',
      });

      expect(sectionPages('k1', [pageMatchingExisting, pageMatchingDeleted, pageNavWithCategory]), isEmpty);
      expect(sectionPages('deleted-category-999', [pageMatchingExisting, pageMatchingDeleted, pageNavWithCategory]), isEmpty);
    });

    testWidgets('UX fix: DocEditor preserves categoryId when switching to link, and re-selects it when switching back to section', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(_admin(DocEditor(
        title: 'Edit Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async => saved = d,
        data: const {
          'slug': 'trips-page',
          'titleAr': 'صفحة رحلات',
          'placement': 'section',
          'categoryId': 'k1',
        },
        dynamicChoices: const {
          'categories': [('k1', 'Youth trips'), ('k2', 'Library')],
        },
      )));
      await tester.pumpAndSettle();

      final state = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(state.collect()['categoryId'], 'k1');

      // Switch placement to 'link'
      await tester.tap(find.byKey(const ValueKey('field-placement')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Link only').last);
      await tester.pumpAndSettle();

      // categoryId field is hidden in UI
      expect(find.byKey(const ValueKey('field-categoryId')), findsNothing);

      // Save -> payload preserves categoryId: 'k1'
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved?['placement'], PagePlacements.link);
      expect(state.collect()['categoryId'], 'k1');

      // Switch placement back to 'section' -> categoryId appears and is still 'k1'
      await tester.tap(find.byKey(const ValueKey('field-placement')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inside a section').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-categoryId')), findsOneWidget);
      expect(state.collect()['categoryId'], 'k1');

      // Reopen editor with saved data where placement is 'link' and categoryId is 'k1'
      await tester.pumpWidget(_admin(DocEditor(
        key: const ValueKey('reopened-doc-editor'),
        title: 'Reopened Page',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {},
        data: const {
          'slug': 'trips-page',
          'titleAr': 'صفحة رحلات',
          'placement': 'link',
          'categoryId': 'k1',
        },
        dynamicChoices: const {
          'categories': [('k1', 'Youth trips'), ('k2', 'Library')],
        },
      )));
      await tester.pumpAndSettle();

      final reopenedState = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(reopenedState.collect()['categoryId'], 'k1');
      await tester.tap(find.byKey(const ValueKey('field-placement')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inside a section').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-categoryId')), findsOneWidget);
      expect(reopenedState.collect()['categoryId'], 'k1');
    });

    testWidgets('UX fix: HomePage featured pages placement under SectionTitle and Reveal transitions to opacity 1 when customPagesProvider loads', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl.close);
      final asyncRepo = _ControlledPagesRepo(pagesCtrl.stream, entries: const []);

      await _pump(tester, '/', size: const Size(1200, 3000), repo: asyncRepo, settle: true);

      // Initially custom pages are not loaded, so featured pages are hidden (SizedBox.shrink)
      expect(find.byKey(const Key('featuredPage-featured-guide')), findsNothing);
      expect(find.byKey(const ValueKey('home-patrons')), findsOneWidget);

      // Now emit pages with a featured page
      pagesCtrl.add([
        const CustomPage(
          id: 'p-feat',
          slug: 'featured-guide',
          titleAr: 'دليل مميز',
          titleEn: 'Featured guide',
          featured: true,
        ),
      ]);
      await tester.pump();
      await tester.pumpAndSettle();

      // Featured pages block is now present
      expect(find.byKey(const Key('featuredPage-featured-guide')), findsOneWidget);
      expect(find.text('Featured pages'), findsOneWidget);

      // Verify placement order: featuredPages comes BEFORE patrons / discovery
      final featuredTop = tester.getTopLeft(find.byKey(const ValueKey('home-featuredPages'))).dy;
      final patronsTop = tester.getTopLeft(find.byKey(const ValueKey('home-patrons'))).dy;
      expect(featuredTop, lessThan(patronsTop));

      // Verify Reveal completed and unwrapped directly to child (no Opacity/FadeTransition wrapper)
      final reveal = find.ancestor(of: find.byKey(const ValueKey('home-featuredPages')), matching: find.byType(Reveal));
      expect(reveal, findsOneWidget);
      expect(find.descendant(of: reveal, matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: reveal, matching: find.byType(FadeTransition)), findsNothing);
    });

    testWidgets('UX fix: CustomPageCard renders CardCover when image is present and media is on, hides when off or image null', (tester) async {
      const pageWithImage = CustomPage(
        id: 'p-img',
        slug: 'img-page',
        titleAr: 'صفحة بصورة',
        titleEn: 'Image page',
        image: MediaImage.url('https://example.com/pic.webp'),
      );
      const pageNoImage = CustomPage(
        id: 'p-no-img',
        slug: 'no-img-page',
        titleAr: 'صفحة بلا صورة',
        titleEn: 'No image page',
      );

      // Media ON: pageWithImage has CardCover, pageNoImage has no CardCover
      await tester.pumpWidget(ProviderScope(
        overrides: [
          featuresProvider.overrideWithValue(FeatureSettings.fromMap(const {
            'sections': {Sections.media: true},
          })),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  CustomPageCard(page: pageWithImage),
                  CustomPageCard(page: pageNoImage),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cardCover')), findsOneWidget);

      // Media OFF: CardCover is not rendered
      await tester.pumpWidget(ProviderScope(
        overrides: [
          featuresProvider.overrideWithValue(FeatureSettings.fromMap(const {
            'sections': {Sections.media: false},
          })),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: CustomPageCard(page: pageWithImage),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cardCover')), findsNothing);
    });

    testWidgets('UX fix: CustomPageView constrains hero and blocks to maxWidth 700 on 1280px width, heading fontSize >= 24', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pagesWithHero = [
        const CustomPage(
          id: 'p-wide',
          slug: 'wide-page',
          titleAr: 'صفحة مقال',
          titleEn: 'Article page',
          image: MediaImage.url('https://example.com/hero.webp'),
          blocks: [
            PageBlock(type: BlockTypes.heading, textAr: 'عنوان رئيسي', textEn: 'Main heading'),
            PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة أولى', textEn: 'First paragraph'),
          ],
        ),
      ];
      final repo = _ControlledPagesRepo(Stream.value(pagesWithHero), entries: const []);

      await _pump(tester, '/page/wide-page', size: const Size(1280, 800), repo: repo);
      await tester.pumpAndSettle();

      final constrainedFinder = find.byWidgetPredicate((w) => w is ConstrainedBox && w.constraints.maxWidth == 700);
      expect(constrainedFinder, findsOneWidget);

      final heroFinder = find.byKey(const Key('pageHero'));
      expect(heroFinder, findsOneWidget);
      expect(tester.getSize(heroFinder).width, lessThanOrEqualTo(700));

      final headingText = tester.widget<Text>(find.text('Main heading'));
      expect(headingText.style?.fontSize, greaterThanOrEqualTo(24));
    });

    testWidgets('UX fix: DocEditor collapsible blocks only mounts one expanded block at a time, supports add/switch/error auto-expand', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_admin(DocEditor(
        title: 'Blocks Test',
        fields: collectionById('pages')!.fields,
        def: collectionById('pages'),
        popOnSave: false,
        onSave: (d) async {},
        data: const {
          'slug': 'test-blocks',
          'titleAr': 'تجربة الفقرات',
          'blocks': [
            'heading\u001fع1\u001fH1\u001f\u001f\u001f\u001f',
            'paragraph\u001fف2\u001fP2\u001f\u001f\u001f\u001f',
            'link\u001f\u001f\u001fnot-a-valid-url\u001f\u001f\u001f',
          ],
        },
      )));
      await tester.pumpAndSettle();

      // Only 1 row expanded at a time: initially row 0 is expanded
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
      expect(find.text('ع1'), findsOneWidget);
      // Collapsed rows show summaries (formatted with '· ' prefix)
      expect(find.text('· ف2'), findsOneWidget);
      expect(find.text('· not-a-valid-url'), findsOneWidget);

      // Tap on row 1 (paragraph) summary to expand it
      await tester.tap(find.text('· ف2'));
      await tester.pumpAndSettle();

      // Now row 1 is expanded, still only 1 DropdownButtonFormField mounted
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);

      // Tap Add block (+)
      await tester.tap(find.widgetWithText(OutlinedButton, 'Add block (3/20)'));
      await tester.pumpAndSettle();

      // New row (row 3) is automatically expanded
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);

      // Switch back to row 0
      await tester.tap(find.text('· ع1'));
      await tester.pumpAndSettle();

      // Try saving -> invalid block error summary appears because collapsed block 3 has invalid url
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);

      // Tap the error link for block 3 -> auto expands row 2 (which is currently collapsed)
      final errorLink = find.textContaining('(3)');
      expect(errorLink, findsWidgets);
      await tester.tap(errorLink.first);
      await tester.pumpAndSettle();
      // DropdownButtonFormField is mounted for block 3
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    });

    testWidgets('UX fix: DocEditor collapsed block rows wrap action buttons and do not overflow at 320px with 200% text scale', (tester) async {
      tester.view.physicalSize = const Size(320, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 1000),
            textScaler: TextScaler.linear(2.0),
          ),
          child: _admin(DocEditor(
            title: 'Narrow Blocks',
            fields: collectionById('pages')!.fields,
            def: collectionById('pages'),
            popOnSave: false,
            onSave: (d) async {},
            data: const {
              'slug': 'narrow-blocks',
              'titleAr': 'فقرات شاشة ضيقة',
              'blocks': [
                'headingعنوان طويل للفقرة الأولى في شاشة ضيقةH1',
                'paragraphنص تجريبي طويل جدًا للفقرة الثانية للتأكد من عدم وجود أي تجاوز للشاشةP2',
              ],
            },
          )),
        ),
      );
      await tester.pumpAndSettle();

      // Row 0 is expanded by default; row 1 is collapsed.
      expect(find.text('2.'), findsOneWidget);
      // Collapsed row 1 action buttons (moveUp, moveDown, remove, expandBlock) are present without overflow errors.
      expect(tester.takeException(), isNull);

      // Tap on row 1 to expand it, which collapses row 0.
      await tester.ensureVisible(find.text('2.'));
      await tester.tap(find.text('2.'));
      await tester.pumpAndSettle();

      // Now row 0 is collapsed.
      expect(find.text('1.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Single featured page renders centered with ConstrainedBox(maxWidth: 560); multiple use ResponsiveGrid', (tester) async {
      final pagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl.close);
      final asyncRepo = _ControlledPagesRepo(pagesCtrl.stream, entries: const []);

      await _pump(tester, '/', size: const Size(1280, 800), repo: asyncRepo, settle: true);

      final p1 = CustomPage(
        id: 'p1',
        slug: 'page-one',
        titleAr: 'صفحة أولى',
        titleEn: 'Page One',
        placement: PagePlacements.section,
        categoryId: 'k1',
        featured: true,
        visible: true,
        updatedAt: DateTime(2026, 11, 10, 10, 0),
      );

      // Emit single featured page
      pagesCtrl.add([p1]);
      await tester.pump();
      await tester.pumpAndSettle();

      // On 1280x800, scroll down to bring featured pages into viewport
      final featuredFinder = find.byKey(const ValueKey('home-featuredPages'));
      await tester.scrollUntilVisible(
        featuredFinder,
        400,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();

      expect(featuredFinder, findsOneWidget);
      final singleCardFinder = find.byKey(Key('featuredPage-${p1.slug}'));
      expect(singleCardFinder, findsOneWidget);

      // Should not be in ResponsiveGrid
      expect(find.descendant(of: featuredFinder, matching: find.byType(ResponsiveGrid)), findsNothing);

      // Card is inside Center and ConstrainedBox with maxWidth == 560
      final constrainedBoxFinder = find.ancestor(of: singleCardFinder, matching: find.byType(ConstrainedBox)).first;
      expect(tester.widget<ConstrainedBox>(constrainedBoxFinder).constraints.maxWidth, 560);
      expect(find.ancestor(of: singleCardFinder, matching: find.byType(Center)), findsWidgets);

      // Now emit 2 featured pages
      final p2 = CustomPage(
        id: 'p2',
        slug: 'page-two',
        titleAr: 'صفحة ثانية',
        titleEn: 'Page Two',
        placement: PagePlacements.section,
        categoryId: 'k1',
        featured: true,
        visible: true,
        updatedAt: DateTime(2026, 11, 12, 10, 0),
      );
      pagesCtrl.add([p1, p2]);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.descendant(of: featuredFinder, matching: find.byType(ResponsiveGrid)), findsOneWidget);
      expect(find.byKey(Key('featuredPage-${p1.slug}')), findsOneWidget);
      expect(find.byKey(Key('featuredPage-${p2.slug}')), findsOneWidget);
    });

    testWidgets('Reveal viewportLead (+20) reveals item when top <= screen + 20', (tester) async {
      tester.view.physicalSize = const Size(800, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // Item placed at top = 810 (below 800px viewport, but within +20 lead of 820)
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(height: 810),
                  Reveal(
                    key: ValueKey('reveal-near'),
                    child: SizedBox(width: 200, height: 100),
                  ),
                  SizedBox(height: 500),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final nearState = tester.state(find.byKey(const ValueKey('reveal-near')));
      expect((nearState as dynamic).viewportLead, 20.0);
      expect((nearState as dynamic).visibleInViewport, isTrue);

      // Now verify that if top is at 830 (beyond screen + 20 = 820), it is not visible
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(height: 830),
                  Reveal(
                    key: ValueKey('reveal-far'),
                    child: SizedBox(width: 200, height: 100),
                  ),
                  SizedBox(height: 500),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final farState = tester.state(find.byKey(const ValueKey('reveal-far')));
      expect((farState as dynamic).visibleInViewport, isFalse);
    });

    testWidgets('CustomPageCard renders CardCover/FittedCover when image map is present on narrow 320px Home and /section/<slug> with zero overflow', (tester) async {
      const coverPage = CustomPage(
        id: 'p-cover',
        slug: 'cover-page',
        titleAr: 'صفحة بغلاف',
        titleEn: 'Page with cover',
        subtitleAr: 'وصف الغلاف',
        subtitleEn: 'Cover description',
        placement: PagePlacements.section,
        categoryId: 'k1',
        featured: true,
        visible: true,
        image: MediaImage(
          source: MediaSource.url,
          url: 'https://example.org/cover.jpg',
          alt: 'غلاف',
        ),
      );

      final customRepo = _ControlledPagesRepo(
        Stream.value([coverPage]),
        entries: const [],
        cats: const [
          CustomCategory(id: 'k1', slug: 'youth-trips', nameAr: 'رحلات الشباب', nameEn: 'Youth trips', visible: true),
        ],
      );

      // 1. Narrow 320px on Home: featured page card renders CardCover/FittedCover with zero layout overflow
      final (homeRouter, _) = await _pump(tester, '/', size: const Size(320, 3000), repo: customRepo);
      expect(find.byKey(const Key('featuredPage-cover-page')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('featuredPage-cover-page')),
          matching: find.byKey(const Key('cardCover')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 2. Narrow 320px on /section/<slug>: section page card renders CardCover/FittedCover with zero layout overflow
      homeRouter.go('/section/youth-trips');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sectionPage-cover-page')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('sectionPage-cover-page')),
          matching: find.byKey(const Key('cardCover')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Checklist 13 & 14 E2E: empty category hidden from menu and renders EmptyState + admin chip; linking section page shows it and clears chip; unlinking/hiding reverts to empty', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var currentPages = <CustomPage>[];
      final pagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl.close);

      Stream<List<CustomPage>> pagesStream() async* {
        yield currentPages;
        yield* pagesCtrl.stream;
      }

      const testCat = CustomCategory(
        id: 'cat-special',
        slug: 'special-activities',
        nameAr: 'أنشطة خاصة',
        nameEn: 'Special activities',
        visible: true,
      );

      final repo = _ControlledPagesRepo(
        pagesStream(),
        entries: const [],
        cats: const [testCat],
      );

      const linkedPage = CustomPage(
        id: 'page-camp',
        slug: 'summer-camp',
        titleAr: 'معسكر الصيف',
        titleEn: 'Summer camp',
        placement: PagePlacements.section,
        categoryId: 'cat-special',
        visible: true,
      );

      const hiddenPage = CustomPage(
        id: 'page-camp',
        slug: 'summer-camp',
        titleAr: 'معسكر الصيف',
        titleEn: 'Summer camp',
        placement: PagePlacements.section,
        categoryId: 'cat-special',
        visible: false,
      );

      // ==========================================
      // PART A: PUBLIC PORTAL BEHAVIOR (/section/<slug> & public menu)
      // ==========================================

      // A.1 Newly created empty category:
      // Menu hides category
      expect(publicNonEmptyCategories([testCat], const [], const []).any((c) => c.id == 'cat-special'), isFalse);
      // /section/<slug> renders EmptyState
      await _pump(tester, '/section/special-activities', size: const Size(800, 1400), repo: repo);
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.byType(CustomPageCard), findsNothing);

      // A.2 Linking a visible page with placement: 'section':
      // Menu shows category
      expect(publicNonEmptyCategories([testCat], const [], [linkedPage]).any((c) => c.id == 'cat-special'), isTrue);
      // /section/<slug> displays page card
      currentPages = [linkedPage];
      pagesCtrl.add(currentPages);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sectionPage-summer-camp')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);

      // A.3 Unlinking or hiding/deleting the page:
      // Menu hides category again
      expect(publicNonEmptyCategories([testCat], const [], [hiddenPage]).any((c) => c.id == 'cat-special'), isFalse);
      // /section/<slug> renders EmptyState again
      currentPages = [hiddenPage];
      pagesCtrl.add(currentPages);
      await tester.pumpAndSettle();
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.byType(CustomPageCard), findsNothing);

      // ==========================================
      // PART B: ADMIN COLLECTION LIST BEHAVIOR (chip appearance & disappearance)
      // ==========================================

      // B.1 Empty category -> shows chip
      final adminRepoEmpty = _Backend(lists: {
        'categories': [
          AdminDoc('cat-special', {
            'nameAr': 'أنشطة خاصة',
            'nameEn': 'Special activities',
            'slug': 'special-activities',
            'order': 10,
            'visible': true,
          }),
        ],
        'entries': const [],
        'pages': const [],
      });
      await tester.pumpWidget(_admin(CollectionListScreen(repo: adminRepoEmpty, def: collectionById('categories')!), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      final catCardEmpty = find.byKey(const ValueKey('cat-special'));
      expect(catCardEmpty, findsOneWidget);
      expect(find.descendant(of: catCardEmpty, matching: find.text('فارغ، غير ظاهر للزوار')), findsOneWidget);

      // B.2 Linking visible section page -> chip disappears
      final adminRepoLinked = _Backend(lists: {
        'categories': [
          AdminDoc('cat-special', {
            'nameAr': 'أنشطة خاصة',
            'nameEn': 'Special activities',
            'slug': 'special-activities',
            'order': 10,
            'visible': true,
          }),
        ],
        'entries': const [],
        'pages': [
          AdminDoc('page-camp', {
            'categoryId': 'cat-special',
            'titleAr': 'معسكر الصيف',
            'titleEn': 'Summer camp',
            'slug': 'summer-camp',
            'placement': 'section',
            'visible': true,
          }),
        ],
      });
      await tester.pumpWidget(_admin(CollectionListScreen(repo: adminRepoLinked, def: collectionById('categories')!), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      final catCardLinked = find.byKey(const ValueKey('cat-special'));
      expect(find.descendant(of: catCardLinked, matching: find.text('فارغ، غير ظاهر للزوار')), findsNothing);
      expect(find.descendant(of: catCardLinked, matching: find.byKey(const Key('sectionPageRow-page-camp'))), findsOneWidget);

      // B.3 Page hidden -> chip reappears
      final adminRepoHidden = _Backend(lists: {
        'categories': [
          AdminDoc('cat-special', {
            'nameAr': 'أنشطة خاصة',
            'nameEn': 'Special activities',
            'slug': 'special-activities',
            'order': 10,
            'visible': true,
          }),
        ],
        'entries': const [],
        'pages': [
          AdminDoc('page-camp', {
            'categoryId': 'cat-special',
            'titleAr': 'معسكر الصيف',
            'titleEn': 'Summer camp',
            'slug': 'summer-camp',
            'placement': 'section',
            'visible': false,
          }),
        ],
      });
      await tester.pumpWidget(_admin(CollectionListScreen(repo: adminRepoHidden, def: collectionById('categories')!), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      final catCardReverted = find.byKey(const ValueKey('cat-special'));
      expect(find.descendant(of: catCardReverted, matching: find.text('فارغ، غير ظاهر للزوار')), findsOneWidget);
    });
  });

  group('Phase 4 PR2: BuiltInSections', () {
    test('collectTakenSlugs includes hidden and locally pending-delete docs, trims whitespace, excludes self and non-pending soft-deletes', () {
      final docs = [
        AdminDoc('p-self', {'slug': 'self-slug'}),
        AdminDoc('p-hidden', {'slug': 'hidden-slug', 'visible': false}),
        AdminDoc('p-pending', {'slug': 'pending-slug', 'deletedAt': DateTime.utc(2026, 11, 19)}),
        AdminDoc('p-soft', {'slug': 'old-deleted', 'deletedAt': DateTime.utc(2026, 11, 18)}),
        AdminDoc('p-ws', {'slug': '  trimmed-slug  '}),
        AdminDoc('p-blank', {'slug': '   '}),
      ];
      expect(
        collectTakenSlugs(
          docs,
          excludeId: 'p-self',
          isPendingDelete: (id) => id == 'p-pending',
        ),
        {'hidden-slug', 'pending-slug', 'trimmed-slug'},
      );
    });

    testWidgets(
        'CollectionListScreen(categories) enforces takenSlugs from live pages stream even if subsequent pages read fails, blocks hidden slugs, shows slugTaken in error summary, and resets cache on repo change',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final locale in [const Locale('en'), const Locale('ar')]) {
        final pages = [
          AdminDoc('p-act-1', {
            'slug': 'choir-guide',
            'titleAr': 'دليل الكورال',
            'placement': 'section',
            'categoryId': BuiltInSections.activities,
            'visible': true,
          }),
          AdminDoc('p-hidden', {
            'slug': 'new-building-donations',
            'titleAr': 'مبنى الكنيسة الجديد',
            'placement': 'link',
            'visible': false,
          }),
        ];
        final b = _FailSubsequentPagesReadBackend(lists: {
          'categories': const [],
          'entries': const [],
          'pages': pages,
        });

        await tester.pumpWidget(KeyedSubtree(
          key: ValueKey('taken-slugs-${locale.languageCode}'),
          child: _admin(CollectionListScreen(repo: b, def: collectionById('categories')!), locale: locale),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sectionPageRow-p-act-1')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('field-slug')), 'new-building-donations');
        await tester.pump();
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(b.saves, isEmpty);
        final summaryEntry = find.byKey(const ValueKey('error-summary-slug'));
        expect(summaryEntry, findsOneWidget);
        final expectedSlugTaken =
            locale.languageCode == 'ar' ? 'هذا الرابط مستخدم بالفعل' : 'This address is already used';
        expect(
          find.descendant(of: summaryEntry, matching: find.textContaining(expectedSlugTaken)),
          findsOneWidget,
        );

        // Restoring own slug allows saving without self-conflict.
        await tester.enterText(find.byKey(const ValueKey('field-slug')), 'choir-guide');
        await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'دليل الكورال المحدّث');
        await tester.pump();
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(b.saves, hasLength(1));
        expect(b.saves.single.$1, 'pages');
        expect(b.saves.single.$2, 'p-act-1');
        expect(b.saves.single.$3['titleAr'], 'دليل الكورال المحدّث');

        // Re-pump with the same widget key and a fresh repo without p-hidden;
        // didUpdateWidget must clear _lastPages so the previously hidden slug is now free.
        final b2 = _Backend(lists: {
          'categories': const [],
          'entries': const [],
          'pages': [pages.first],
        });
        await tester.pumpWidget(KeyedSubtree(
          key: ValueKey('taken-slugs-${locale.languageCode}'),
          child: _admin(CollectionListScreen(repo: b2, def: collectionById('categories')!), locale: locale),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sectionPageRow-p-act-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('field-slug')), 'new-building-donations');
        await tester.pump();
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(b2.saves, hasLength(1));
        expect(b2.saves.single.$3['slug'], 'new-building-donations');
        expect(tester.takeException(), isNull);
      }
    });

    test('BuiltInSections canonical keys, lookups, sectionPages, and isCategoryNonEmpty', () {
      expect(BuiltInSections.all.map((b) => b.id), [
        'builtin_schedule',
        'builtin_meetings',
        'builtin_activities',
        'builtin_services',
        'builtin_about',
        'builtin_contact',
      ]);
      expect(BuiltInSections.byId(BuiltInSections.meetings)?.slug, 'church-education');
      expect(BuiltInSections.byId('builtin_education'), isNull);
      expect(BuiltInSections.byId('k1'), isNull);
      expect(BuiltInSections.isBuiltIn('builtin_activities'), isTrue);
      expect(BuiltInSections.isBuiltIn('k1'), isFalse);
      expect(BuiltInSections.pathFor('builtin_activities'), '/church-activities');
      expect(BuiltInSections.pathFor('unknown'), isNull);

      expect(BuiltInSections.idForPageKey('schedule'), BuiltInSections.schedule);
      expect(BuiltInSections.idForPageKey('education'), BuiltInSections.meetings);
      expect(BuiltInSections.idForPageKey('meetings'), BuiltInSections.meetings);
      expect(BuiltInSections.idForPageKey('activities'), BuiltInSections.activities);
      expect(BuiltInSections.idForPageKey('activities'), BuiltInSections.activities);
      expect(BuiltInSections.idForPageKey('services'), BuiltInSections.services);
      expect(BuiltInSections.idForPageKey('about'), BuiltInSections.about);
      expect(BuiltInSections.idForPageKey('contact'), BuiltInSections.contact);
      expect(BuiltInSections.idForPageKey('ask'), isNull);
      expect(BuiltInSections.idForPageKey('notifications'), isNull);

      final actCat = BuiltInSections.byId(BuiltInSections.activities)!;
      const visibleLinked = CustomPage(
        id: 'p-act',
        slug: 'summer-camp',
        titleAr: 'معسكر',
        titleEn: 'Camp',
        placement: PagePlacements.section,
        categoryId: BuiltInSections.activities,
        visible: true,
      );
      const hiddenLinked = CustomPage(
        id: 'p-act-hidden',
        slug: 'hidden-camp',
        titleAr: 'مخفي',
        placement: PagePlacements.section,
        categoryId: BuiltInSections.activities,
        visible: false,
      );
      const linkOnly = CustomPage(
        id: 'p-act-link',
        slug: 'link-camp',
        titleAr: 'رابط',
        placement: PagePlacements.link,
        categoryId: BuiltInSections.activities,
        visible: true,
      );

      expect(sectionPages(BuiltInSections.activities, [visibleLinked, hiddenLinked, linkOnly]).map((p) => p.id), ['p-act']);
      expect(isCategoryNonEmpty(actCat, const [], [visibleLinked, hiddenLinked, linkOnly]), isTrue);
      expect(isCategoryNonEmpty(actCat, const [], [hiddenLinked, linkOnly]), isFalse);
      expect(isCategoryNonEmpty(actCat, const [], const []), isFalse);

      expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, [visibleLinked, hiddenLinked, linkOnly]), isTrue);
      expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, [hiddenLinked, linkOnly]), isFalse);
      expect(BuiltInSections.isNonEmpty(BuiltInSections.activities, const []), isFalse);
      expect(BuiltInSections.isNonEmpty('k1', _pages), isFalse);

      // Backward compatibility: custom category IDs behave identically
      const customCat = CustomCategory(id: 'k1', slug: 'youth-trips', nameAr: 'رحلات');
      expect(sectionPages('k1', _pages).map((p) => p.id), ['p3']);
      expect(isCategoryNonEmpty(customCat, const [], _pages), isTrue);
    });

    testWidgets('DocEditor(pages) offers all 7 built-in sections + custom categories; DocEditor(entries) offers only custom categories',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _Backend(lists: {
        'categories': [
          AdminDoc('k1', {'nameAr': 'رحلات الشباب', 'nameEn': 'Youth trips', 'slug': 'youth-trips', 'order': 10}),
        ],
        'pages': const [],
        'entries': const [],
      });

      // 1. Pages editor offers all 7 built-in sections + custom category
      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('pages')!)));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addPage-blank')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'نادي الكنيسة');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('field-placement')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inside a section').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('field-categoryId')));
      await tester.pumpAndSettle();

      for (final sec in BuiltInSections.all) {
        expect(find.text(sec.nameEn), findsWidgets, reason: 'Expected ${sec.id} in pages category dropdown');
      }
      expect(find.text('Youth trips'), findsWidgets);

      await tester.tap(find.text('Activities & choirs').last);
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(b.saves, isNotEmpty);
      final savedPage = b.saves.first.$3;
      expect(savedPage['placement'], PagePlacements.section);
      expect(savedPage['categoryId'], BuiltInSections.activities);
      expect(b.watchedDocs.where((p) => p.contains('builtin_')), isEmpty);
      expect(b.updates.where((u) => u.$1 == 'categories' && u.$2.startsWith('builtin_')), isEmpty);
      expect(b.deletes.where((d) => d.$1 == 'categories' && d.$2.startsWith('builtin_')), isEmpty);

      // 2. Entries editor only offers custom categories (never built-in sections)
      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('entries-list-check'),
        child: _admin(CollectionListScreen(repo: b, def: collectionById('entries')!)),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('field-categoryId')));
      await tester.pumpAndSettle();
      expect(find.text('Youth trips'), findsWidgets);
      for (final sec in BuiltInSections.all) {
        expect(find.text(sec.nameEn), findsNothing, reason: 'Entries must not offer ${sec.id}');
      }
    });

    testWidgets('Built-in section pages render linked CustomPageCards, hide when customPages is off, and suppress EmptyState when empty',
        (tester) async {
      final builtInPages = [
        for (final sec in BuiltInSections.all)
          CustomPage(
            id: 'page-${sec.id}',
            slug: 'extra-${sec.slug}',
            titleAr: 'صفحة ${sec.nameAr}',
            titleEn: 'Extra ${sec.nameEn}',
            subtitleAr: 'وصف مختصر',
            subtitleEn: 'Short subtitle',
            placement: PagePlacements.section,
            categoryId: sec.id,
            visible: true,
          ),
      ];

      final repoAll = _BuiltInSectionRepo(
        pagesList: builtInPages,
        sections: const {Sections.meetings: true},
      );

      final (router, _) = await _pump(tester, '/church-activities', size: const Size(420, 3000), repo: repoAll);
      await tester.scrollUntilVisible(
        find.byKey(const Key('sectionPage-extra-church-activities')),
        400,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.byKey(const Key('sectionPage-extra-church-activities')), findsOneWidget);
      expect(find.text('Extra Activities & choirs'), findsOneWidget);

      for (final sec in BuiltInSections.all) {
        router.go('/${sec.slug}');
        await tester.pumpAndSettle();
        final secCard = find.byKey(Key('sectionPage-extra-${sec.slug}'));
        await tester.scrollUntilVisible(secCard, 400, scrollable: find.byType(Scrollable).last);
        expect(secCard, findsOneWidget, reason: '/${sec.slug}');
        expect(tester.takeException(), isNull, reason: '/${sec.slug}');
      }

      // When customPages switch is off, CustomPageCards disappear
      await _pump(
        tester,
        '/church-activities',
        size: const Size(420, 3000),
        repo: _BuiltInSectionRepo(pagesList: builtInPages, sections: const {Sections.customPages: false}),
      );
      expect(find.byKey(const Key('sectionPage-extra-church-activities')), findsNothing);

      // Empty primary collection + visible linked page => shows CustomPageCard and suppresses EmptyState
      final emptyActRepo = _BuiltInSectionRepo(
        pagesList: builtInPages,
        activitiesList: const [],
        sections: const {Sections.meetings: true},
      );
      await _pump(tester, '/church-activities', size: const Size(420, 3000), repo: emptyActRepo);
      expect(find.byKey(const Key('sectionPage-extra-church-activities')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);

      // Empty primary collection + hidden/unlinked page => EmptyState renders
      final hiddenActRepo = _BuiltInSectionRepo(
        pagesList: const [
          CustomPage(
            id: 'page-hidden',
            slug: 'extra-church-activities',
            titleAr: 'مخفي',
            placement: PagePlacements.section,
            categoryId: BuiltInSections.activities,
            visible: false,
          ),
        ],
        activitiesList: const [],
        sections: const {Sections.meetings: true},
      );
      await _pump(tester, '/church-activities', size: const Size(420, 3000), repo: hiddenActRepo);
      expect(find.byKey(const Key('sectionPage-extra-church-activities')), findsNothing);
      expect(find.byType(EmptyState), findsOneWidget);

      // Responsive layout check at 320, 400, 1400 px in RTL Arabic and LTR English
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          await _pump(
            tester,
            '/church-activities',
            size: Size(width, 3000),
            repo: emptyActRepo,
            locale: locale,
          );
          expect(find.byKey(const Key('sectionPage-extra-church-activities')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'width=$width locale=${locale.languageCode}');
        }
      }
    });

    testWidgets('Admin CollectionListScreen(categories) shows built-in section tiles with linked pages, toggle, and edit (no delete)',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _Backend(lists: {
        'categories': const [],
        'entries': const [],
        'pages': [
          AdminDoc('p-act-1', {
            'slug': 'choir-guide',
            'titleAr': 'دليل الكورال',
            'titleEn': 'Choir guide',
            'placement': 'section',
            'categoryId': BuiltInSections.activities,
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('categories')!), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('emptyCategories')), findsNothing);
      final actTile = find.byKey(const ValueKey(BuiltInSections.activities));
      expect(actTile, findsOneWidget);
      expect(find.descendant(of: actTile, matching: find.text('قسم أساسي')), findsOneWidget);
      expect(find.descendant(of: actTile, matching: find.byKey(const Key('sectionPageRow-p-act-1'))), findsOneWidget);
      expect(find.descendant(of: actTile, matching: find.text('صفحة')), findsOneWidget);
      expect(find.descendant(of: actTile, matching: find.byKey(const ValueKey('openItem-${BuiltInSections.activities}'))), findsOneWidget);

      // No delete, category visibility, or addEntryIn controls on built-in section
      expect(find.byKey(const ValueKey('delete-${BuiltInSections.activities}')), findsNothing);
      expect(find.byKey(const ValueKey('visibility-${BuiltInSections.activities}')), findsNothing);
      expect(find.byKey(const ValueKey('addEntryIn-${BuiltInSections.activities}')), findsNothing);

      // Toggle page visibility
      await tester.tap(find.byKey(const ValueKey('visibilitySectionPage-p-act-1')));
      await tester.pumpAndSettle();
      expect(b.updates.single.$1, 'pages');
      expect(b.updates.single.$2, 'p-act-1');
      expect(b.updates.single.$3, {'visible': false});

      // Tap page row opens DocEditor with built-in section pre-selected
      await tester.tap(find.byKey(const Key('sectionPageRow-p-act-1')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      final editorState = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(editorState.collect()['categoryId'], BuiltInSections.activities);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Editing linked page from CollectionListScreen(categories) enforces takenSlugs against existing pages',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _Backend(lists: {
        'categories': const [],
        'entries': const [],
        'pages': [
          AdminDoc('p-act-1', {
            'slug': 'choir-guide',
            'titleAr': 'دليل الكورال',
            'titleEn': 'Choir guide',
            'placement': 'section',
            'categoryId': BuiltInSections.activities,
            'visible': true,
          }),
          AdminDoc('p-other', {
            'slug': 'existing-slug',
            'titleAr': 'صفحة موجودة',
            'titleEn': 'Existing page',
            'placement': 'link',
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('categories')!)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('sectionPageRow-p-act-1')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();

      // Duplicate slug from another page is rejected.
      await tester.enterText(find.byKey(const ValueKey('field-slug')), 'existing-slug');
      await tester.pump();
      expect(find.text('This address is already used'), findsOneWidget);

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(b.saves, isEmpty);

      // Unique slug saves cleanly.
      await tester.enterText(find.byKey(const ValueKey('field-slug')), 'unique-choir-slug');
      await tester.pump();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(b.saves, hasLength(1));
      expect(b.saves.single.$1, 'pages');
      expect(b.saves.single.$2, 'p-act-1');
      expect(b.saves.single.$3['slug'], 'unique-choir-slug');
      expect(tester.takeException(), isNull);
    });

    testWidgets('CollectionListScreen(categories) counts built-in tiles, searches by slug, and fits 320px English',
        (tester) async {
      tester.view.physicalSize = const Size(320, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _Backend(lists: {
        'categories': const [],
        'entries': const [],
        'pages': [
          AdminDoc('p-act-1', {
            'slug': 'choir-guide',
            'titleAr': 'دليل الكورال',
            'titleEn': 'Choir guide',
            'placement': 'section',
            'categoryId': BuiltInSections.activities,
            'visible': true,
          }),
          AdminDoc('p-mtg-1', {
            'slug': 'meetings-guide',
            'titleAr': 'دليل الاجتماعات',
            'titleEn': 'Meetings guide',
            'placement': 'section',
            'categoryId': BuiltInSections.meetings,
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('categories')!)));
      await tester.pumpAndSettle();

      expect(find.textContaining('2 of 2'), findsOneWidget);
      expect(find.byKey(const ValueKey(BuiltInSections.activities)), findsOneWidget);
      expect(find.byKey(const ValueKey(BuiltInSections.meetings)), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Search by built-in section slug matches only that built-in tile.
      await tester.enterText(find.byKey(const Key('admin-search')), 'church-activities');
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey(BuiltInSections.activities)), findsOneWidget);
      expect(find.byKey(const ValueKey(BuiltInSections.meetings)), findsNothing);
      expect(find.textContaining('1 of 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('BuiltInSectionPages shows ErrorState with retry, and AsyncSection avoids EmptyState flash while loading pages',
        (tester) async {
      // 1. While customPagesProvider is still loading on an empty built-in section, AsyncSection shows skeleton, not EmptyState.
      final loadingCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(loadingCtrl.close);
      await _pump(
        tester,
        '/church-activities',
        size: const Size(420, 3000),
        settle: false,
        repo: _BuiltInSectionRepo(
          pagesStream: loadingCtrl.stream,
          activitiesList: const [],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);

      loadingCtrl.add(const [
        CustomPage(
          id: 'p-act',
          slug: 'act-guide',
          titleAr: 'دليل الأنشطة',
          titleEn: 'Activities guide',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.activities,
          visible: true,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sectionPage-act-guide')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);

      // 2. customPagesProvider error without value renders ErrorState in BuiltInSectionPages; retry recovers.
      var failPages = true;
      final errorRepo = _BuiltInSectionRepo(
        activitiesList: const [],
        pagesProviderOverride: () => failPages
            ? Stream<List<CustomPage>>.error(Exception('network error'))
            : Stream.value(const [
                CustomPage(
                  id: 'p-act',
                  slug: 'act-guide',
                  titleAr: 'دليل الأنشطة',
                  titleEn: 'Activities guide',
                  placement: PagePlacements.section,
                  categoryId: BuiltInSections.activities,
                  visible: true,
                ),
              ]),
      );
      await _pump(tester, '/church-activities', size: const Size(420, 3000), repo: errorRepo);
      expect(find.byType(ErrorState), findsOneWidget);

      failPages = false;
      await tester.tap(find.descendant(of: find.byType(ErrorState), matching: find.byIcon(Icons.refresh)));
      await tester.pumpAndSettle();
      expect(find.byType(ErrorState), findsNothing);
      expect(find.byKey(const Key('sectionPage-act-guide')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Empty AboutPage, PublicServicesPage, and MassSchedulePage suppress EmptyState and orphaned headings with linked pages',
        (tester) async {
      const pages = [
        CustomPage(
          id: 'p-about',
          slug: 'about-guide',
          titleAr: 'عن الكنيسة',
          titleEn: 'About guide',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.about,
          visible: true,
        ),
        CustomPage(
          id: 'p-services',
          slug: 'services-guide',
          titleAr: 'دليل الخدمات',
          titleEn: 'Services guide',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.services,
          visible: true,
        ),
        CustomPage(
          id: 'p-schedule',
          slug: 'schedule-guide',
          titleAr: 'دليل القداسات',
          titleEn: 'Schedule guide',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.schedule,
          visible: true,
        ),
      ];

      // 1. Empty AboutPage: no EmptyState and no orphaned sub-section headings.
      await _pump(
        tester,
        '/about',
        size: const Size(420, 3000),
        repo: _BuiltInSectionRepo(
          pagesList: pages,
          milestonesList: const [],
          saintsList: const [],
          priestsList: const [],
        ),
      );
      expect(find.byKey(const Key('sectionPage-about-guide')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.byKey(const ValueKey('about-milestones')), findsNothing);
      expect(find.text('Patron saints'), findsNothing);
      expect(find.text('Our priests'), findsNothing);

      // 2. Partially populated AboutPage: serving priest appears without orphaned milestones/saints headings.
      await _pump(
        tester,
        '/about',
        size: const Size(420, 3000),
        repo: _BuiltInSectionRepo(
          pagesList: pages,
          milestonesList: const [],
          saintsList: const [],
          priestsList: const [
            Priest(id: 'pr1', name: 'أبونا يوحنا', nameEn: 'Fr. John'),
          ],
        ),
      );
      expect(find.byKey(const ValueKey('aboutCard-pr1')), findsOneWidget);
      expect(find.text('Our priests'), findsOneWidget);
      expect(find.byKey(const Key('sectionPage-about-guide')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.byKey(const ValueKey('about-milestones')), findsNothing);
      expect(find.text('Patron saints'), findsNothing);

      // 3. Empty PublicServicesPage: no orphaned facilities heading and no EmptyState.
      await _pump(
        tester,
        '/public-services',
        size: const Size(420, 3000),
        repo: _BuiltInSectionRepo(
          pagesList: pages,
          facilitiesList: const [],
          sections: const {Sections.meetings: true},
        ),
      );
      expect(find.byKey(const Key('sectionPage-services-guide')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.text('Facilities & services'), findsNothing);

      // 4. Empty MassSchedulePage: no EmptyState and no empty NextMassCard/schedule headings.
      await _pump(
        tester,
        '/mass-schedule',
        size: const Size(420, 3000),
        repo: _BuiltInSectionRepo(
          pagesList: pages,
          liturgiesList: const [],
          seasonsList: const [],
        ),
      );
      expect(find.byKey(const Key('sectionPage-schedule-guide')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.text('Regular schedule'), findsNothing);
      expect(find.byKey(const Key('scheduleModeToggle')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MassSchedulePage waits on customPages loading without flashing NextMassCard or EmptyState',
        (tester) async {
      final loadingCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(loadingCtrl.close);
      await _pump(
        tester,
        '/mass-schedule',
        size: const Size(420, 3000),
        settle: false,
        repo: _BuiltInSectionRepo(
          pagesStream: loadingCtrl.stream,
          liturgiesList: const [],
          seasonsList: const [],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.byType(NextMassCard), findsNothing);
      expect(find.text('No upcoming liturgies this week'), findsNothing);
      expect(find.byKey(const Key('scheduleModeToggle')), findsNothing);

      loadingCtrl.add(const [
        CustomPage(
          id: 'p-schedule',
          slug: 'schedule-guide',
          titleAr: 'دليل القداسات',
          titleEn: 'Schedule guide',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.schedule,
          visible: true,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sectionPage-schedule-guide')), findsOneWidget);
      expect(find.byType(SkeletonList), findsNothing);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.byType(NextMassCard), findsNothing);
      expect(find.byKey(const Key('scheduleModeToggle')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MassSchedulePage renders NextMassCard and EmptyState once empty customPages resolves',
        (tester) async {
      final emptyCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(emptyCtrl.close);
      await _pump(
        tester,
        '/mass-schedule',
        size: const Size(420, 3000),
        settle: false,
        repo: _BuiltInSectionRepo(
          pagesStream: emptyCtrl.stream,
          liturgiesList: const [],
          seasonsList: const [],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(find.byType(NextMassCard), findsNothing);
      expect(find.byType(EmptyState), findsNothing);

      emptyCtrl.add(const []);
      await tester.pumpAndSettle();
      expect(find.byType(SkeletonList), findsNothing);
      expect(find.byType(NextMassCard), findsOneWidget);
      expect(find.text('No upcoming liturgies this week'), findsOneWidget);
      expect(find.byKey(const Key('scheduleModeToggle')), findsOneWidget);
      expect(find.byType(EmptyState), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AboutPage waits on customPages loading without flashing Priests EmptyState', (tester) async {
      final loadingCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(loadingCtrl.close);
      await _pump(
        tester,
        '/about',
        size: const Size(420, 3000),
        settle: false,
        repo: _BuiltInSectionRepo(
          pagesStream: loadingCtrl.stream,
          priestsList: const [],
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.scrollUntilVisible(find.byType(SkeletonList), 400, scrollable: find.byType(Scrollable).last);
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.text('Our priests'), findsNothing);

      loadingCtrl.add(const [
        CustomPage(
          id: 'p-about',
          slug: 'about-guide',
          titleAr: 'عن الكنيسة',
          titleEn: 'About guide',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.about,
          visible: true,
        ),
      ]);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('sectionPage-about-guide')),
        400,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.byKey(const Key('sectionPage-about-guide')), findsOneWidget);
      expect(find.byType(SkeletonList), findsNothing);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.text('Our priests'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AboutPage renders Priests EmptyState once empty customPages resolves', (tester) async {
      final emptyCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(emptyCtrl.close);
      await _pump(
        tester,
        '/about',
        size: const Size(420, 3000),
        settle: false,
        repo: _BuiltInSectionRepo(
          pagesStream: emptyCtrl.stream,
          priestsList: const [],
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.scrollUntilVisible(find.byType(SkeletonList), 400, scrollable: find.byType(Scrollable).last);
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.text('Our priests'), findsNothing);

      emptyCtrl.add(const []);
      await tester.pumpAndSettle();
      expect(find.byType(SkeletonList), findsNothing);
      expect(find.text('Our priests'), findsOneWidget);
      expect(find.byType(EmptyState), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AsyncSection with SectionTitle preserves header on error and unlinked loading, suppresses on linked loading',
        (tester) async {
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      const linkedAboutPage = CustomPage(
        id: 'p-about',
        slug: 'about-guide',
        titleAr: 'عن الكنيسة',
        titleEn: 'About guide',
        placement: PagePlacements.section,
        categoryId: BuiltInSections.about,
        visible: true,
      );

      Widget harness(
        String id, {
        required Stream<List<String>> itemsStream,
        required _BuiltInSectionRepo repo,
        bool scoped = true,
      }) =>
          ProviderScope(
            key: ValueKey(id),
            overrides: [
              repositoryProvider.overrideWithValue(repo),
              localeProvider.overrideWith(_English.new),
              _asyncSectionTestProvider.overrideWith((_) => itemsStream),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Scaffold(
                body: PageBody(
                  header: scoped
                      ? const CustomizablePageHeader(pageKey: CustomizablePages.about, title: 'About')
                      : const PageHeader(title: 'Plain'),
                  children: [
                    AsyncSection<List<String>>(
                      provider: _asyncSectionTestProvider,
                      retry: _asyncSectionTestProvider,
                      header: const SectionTitle('Test Heading', key: Key('async-header')),
                      isEmpty: (d) => d.isEmpty,
                      builder: (_, items) => Column(children: [for (final s in items) Text(s)]),
                    ),
                  ],
                ),
              ),
            ),
          );

      // (a1) Provider error without linked pages preserves header + ErrorState.
      await tester.pumpWidget(harness(
        'err-unlinked',
        itemsStream: Stream<List<String>>.error(Exception('boom')),
        repo: _BuiltInSectionRepo(pagesList: const []),
        scoped: false,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('async-header')), findsOneWidget);
      expect(find.byType(ErrorState), findsOneWidget);

      // (a2) Provider error with linked pages STILL preserves header + ErrorState.
      await tester.pumpWidget(harness(
        'err-linked',
        itemsStream: Stream<List<String>>.error(Exception('boom')),
        repo: _BuiltInSectionRepo(pagesList: const [linkedAboutPage]),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('async-header')), findsOneWidget);
      expect(find.byType(ErrorState), findsOneWidget);

      // (b) Loading with no linked pages preserves header + SkeletonList.
      final unlinkedCtrl = StreamController<List<String>>.broadcast();
      addTearDown(unlinkedCtrl.close);
      await tester.pumpWidget(harness(
        'load-unscoped',
        itemsStream: unlinkedCtrl.stream,
        repo: _BuiltInSectionRepo(pagesList: const []),
        scoped: false,
      ));
      await tester.pump();
      expect(find.byKey(const Key('async-header')), findsOneWidget);
      expect(find.byType(SkeletonList), findsOneWidget);

      await tester.pumpWidget(harness(
        'load-scoped-empty-pages',
        itemsStream: unlinkedCtrl.stream,
        repo: _BuiltInSectionRepo(pagesList: const []),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('async-header')), findsOneWidget);
      expect(find.byType(SkeletonList), findsOneWidget);

      // (c) Loading with a linked custom page suppresses header so empty sub-section never flashes a heading.
      final linkedCtrl = StreamController<List<String>>.broadcast();
      addTearDown(linkedCtrl.close);
      await tester.pumpWidget(harness(
        'load-linked',
        itemsStream: linkedCtrl.stream,
        repo: _BuiltInSectionRepo(pagesList: const [linkedAboutPage]),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('async-header')), findsNothing);
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 4 PR3: Preview & Duplicate', () {
    test('copies content, prefixes titles without double prefix, resets visible/featured to false, preserves placement/categoryId/order, strips metadata', () {
      final heading = const PageBlock(type: BlockTypes.heading, textAr: 'العنوان', textEn: 'Heading').encode();
      final donation = const PageBlock(type: BlockTypes.donation, account: 'CIB 123', textAr: 'ملاحظات').encode();
      final sourceBlocks = <dynamic>[heading, donation];
      final source = <String, dynamic>{
        'titleAr': 'دليل الكورال',
        'titleEn': 'Choir Guide',
        'subtitleAr': 'مقدمة',
        'subtitleEn': 'Intro',
        'slug': 'choir-guide',
        'blocks': sourceBlocks,
        'placement': PagePlacements.section,
        'categoryId': BuiltInSections.activities,
        'showInNav': false,
        'featured': true,
        'visible': true,
        'order': 20,
        'updatedAt': DateTime.utc(2026, 11, 19),
        'updatedBy': 'admin@example.org',
        'deletedAt': DateTime.utc(2026, 11, 19),
      };

      final res = buildDuplicatePageDefaults(source, takenSlugs: const {});
      final d = res.defaults;
      expect(res.droppedOwnedImage, isFalse);
      expect(d['titleAr'], 'نسخة من دليل الكورال');
      expect(d['titleEn'], 'Copy of Choir Guide');
      expect(d['subtitleAr'], 'مقدمة');
      expect(d['subtitleEn'], 'Intro');
      expect(d['slug'], 'choir-guide-copy');
      expect(d['blocks'], [heading, donation]);
      (d['blocks'] as List).add('extra');
      expect(sourceBlocks.length, 2);
      expect(d['placement'], PagePlacements.section);
      expect(d['categoryId'], BuiltInSections.activities);
      expect(d['showInNav'], isFalse);
      expect(d['featured'], isFalse);
      expect(d['visible'], isFalse);
      expect(d['order'], 20);
      expect(d.containsKey('updatedAt'), isFalse);
      expect(d.containsKey('updatedBy'), isFalse);
      expect(d.containsKey('deletedAt'), isFalse);

      // Already-prefixed page must not double-prefix; empty EN title stays empty; long titles clamp to 200.
      final alreadyPrefixed = buildDuplicatePageDefaults({
        'titleAr': 'نسخة من دليل الكورال',
        'titleEn': 'Copy of Choir Guide',
        'slug': 'choir-guide-copy',
        'showInNav': true,
      }, takenSlugs: const {'choir-guide-copy'});
      expect(alreadyPrefixed.defaults['titleAr'], 'نسخة من دليل الكورال');
      expect(alreadyPrefixed.defaults['titleEn'], 'Copy of Choir Guide');
      expect(alreadyPrefixed.defaults['placement'], PagePlacements.nav);
      expect(alreadyPrefixed.defaults['showInNav'], isTrue);

      final blankEn = buildDuplicatePageDefaults({'titleAr': 'صفحة', 'titleEn': '', 'slug': 'page-1'}, takenSlugs: const {});
      expect(blankEn.defaults['titleEn'], '');

      final long200 = 'أ' * 200;
      final long200En = 'A' * 200;
      final clamped = buildDuplicatePageDefaults({'titleAr': long200, 'titleEn': long200En, 'slug': 'long'}, takenSlugs: const {});
      expect((clamped.defaults['titleAr'] as String).length, 200);
      expect((clamped.defaults['titleAr'] as String).startsWith('نسخة من '), isTrue);
      expect((clamped.defaults['titleEn'] as String).length, 200);
      expect((clamped.defaults['titleEn'] as String).startsWith('Copy of '), isTrue);
    });

    test('generates unique valid slugs across collisions, -copy-copy avoidance, 60-char boundary hyphens, and blank/invalid source slugs', () {
      final col2 = buildDuplicatePageDefaults(
        {'titleAr': 'دليل الكورال', 'slug': 'choir-guide'},
        takenSlugs: const {'choir-guide', 'choir-guide-copy'},
      );
      expect(col2.defaults['slug'], 'choir-guide-copy-2');

      final noCopyCopy = buildDuplicatePageDefaults(
        {'titleAr': 'نسخة من دليل الكورال', 'slug': 'choir-guide-copy'},
        takenSlugs: const {'choir-guide', 'choir-guide-copy'},
      );
      expect(noCopyCopy.defaults['slug'], 'choir-guide-copy-2');

      final next3 = buildDuplicatePageDefaults(
        {'titleAr': 'نسخة من دليل الكورال', 'slug': 'choir-guide-copy-2'},
        takenSlugs: const {'choir-guide', 'choir-guide-copy', 'choir-guide-copy-2'},
      );
      expect(next3.defaults['slug'], 'choir-guide-copy-3');

      final slug60 = 'a' * 60;
      final res60 = buildDuplicatePageDefaults({'titleAr': 'طويل', 'slug': slug60}, takenSlugs: {slug60});
      final s60 = res60.defaults['slug'] as String;
      expect(isValidSlug(s60), isTrue);
      expect(s60.length, lessThanOrEqualTo(slugMaxLength));
      expect(s60.endsWith('-copy'), isTrue);
      expect(s60 == slug60, isFalse);

      final boundarySlug = '${'a' * 54}-bbbbb';
      expect(boundarySlug.length, 60);
      final resBoundary = buildDuplicatePageDefaults(
        {'titleAr': 'حد', 'slug': boundarySlug},
        takenSlugs: {boundarySlug},
      );
      expect(resBoundary.defaults['slug'], '${'a' * 54}-copy');
      expect(isValidSlug(resBoundary.defaults['slug'] as String), isTrue);

      final invalidSlug = buildDuplicatePageDefaults(
        {'titleAr': 'حجز رحلة', 'slug': 'INVALID SLUG!'},
        takenSlugs: const {'hgz-rhlh', 'nskh-mn-hgz-rhlh'},
      );
      final fallback = invalidSlug.defaults['slug'] as String;
      expect(isValidSlug(fallback), isTrue);
      expect(const {'hgz-rhlh', 'nskh-mn-hgz-rhlh'}.contains(fallback), isFalse);
    });

    test('copies external url cover image safely and drops owned inline/storage or invalid cover images', () {
      final ext = buildDuplicatePageDefaults({
        'titleAr': 'صورة خارجية',
        'slug': 'ext-img',
        'image': {'source': MediaSource.url, 'url': 'https://example.com/a.jpg', 'alt': 'Cover'},
      }, takenSlugs: const {});
      expect(ext.droppedOwnedImage, isFalse);
      expect(ext.defaults['image'], {'source': MediaSource.url, 'url': 'https://example.com/a.jpg', 'alt': 'Cover'});

      final inline = buildDuplicatePageDefaults({
        'titleAr': 'صورة مرفوعة',
        'slug': 'inline-img',
        'image': {'source': MediaSource.inline, 'mediaId': 'abc123', 'alt': 'Cover'},
      }, takenSlugs: const {});
      expect(inline.droppedOwnedImage, isTrue);
      expect(inline.defaults['image'], isNull);

      final storage = buildDuplicatePageDefaults({
        'titleAr': 'صورة تخزين',
        'slug': 'storage-img',
        'image': {'source': MediaSource.storage, 'url': 'https://example.com/a.jpg', 'mediaId': 'abc123'},
      }, takenSlugs: const {});
      expect(storage.droppedOwnedImage, isTrue);
      expect(storage.defaults['image'], isNull);

      final bad = buildDuplicatePageDefaults({
        'titleAr': 'رابط فاسد',
        'slug': 'bad-img',
        'image': {'source': MediaSource.url, 'url': 'javascript:alert(1)'},
      }, takenSlugs: const {});
      expect(bad.droppedOwnedImage, isFalse);
      expect(bad.defaults['image'], isNull);

      final none = buildDuplicatePageDefaults({'titleAr': 'بلا صورة', 'slug': 'no-img'}, takenSlugs: const {});
      expect(none.droppedOwnedImage, isFalse);
      expect(none.defaults['image'], isNull);
    });

    test('pageDataHasDonationBlock detects encoded and map donation blocks at any position', () {
      final encodedDonation = const PageBlock(type: BlockTypes.donation, instapay: 'church@ip').encode();
      final encodedParagraph = const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة').encode();
      expect(
        (
          nullData: pageDataHasDonationBlock(null),
          emptyBlocks: pageDataHasDonationBlock(const {'slug': 'normal', 'blocks': []}),
          noDonation: pageDataHasDonationBlock({'slug': 'normal', 'blocks': [encodedParagraph]}),
          nestedEncoded: pageDataHasDonationBlock({'slug': 'mixed', 'blocks': [encodedParagraph, encodedDonation]}),
          mapForm: pageDataHasDonationBlock({
            'slug': 'map',
            'blocks': [const PageBlock(type: BlockTypes.donation, wallet: '01012345678').toMap()],
          }),
        ),
        (
          nullData: false,
          emptyBlocks: false,
          noDonation: false,
          nestedEncoded: true,
          mapForm: true,
        ),
      );
    });

    test('buildDuplicatePageDefaults strips donation blocks when stripDonationBlocks is true and preserves them for owners',
        () {
      final paragraph = const PageBlock(type: BlockTypes.paragraph, textAr: 'مقدمة').encode();
      final donation = const PageBlock(type: BlockTypes.donation, instapay: 'church@ip').encode();
      final source = {
        'titleAr': 'دعم المبنى',
        'slug': 'building-support',
        'blocks': [paragraph, donation],
      };

      final nonOwnerCopy = buildDuplicatePageDefaults(
        source,
        takenSlugs: const {'building-support'},
        stripDonationBlocks: true,
      );
      final ownerCopy = buildDuplicatePageDefaults(
        source,
        takenSlugs: const {'building-support'},
        stripDonationBlocks: false,
      );

      expect(
        {
          'nonOwnerDropped': nonOwnerCopy.droppedDonationBlocks,
          'nonOwnerBlocks': nonOwnerCopy.defaults['blocks'],
          'ownerDropped': ownerCopy.droppedDonationBlocks,
          'ownerBlocksCount': (ownerCopy.defaults['blocks'] as List).length,
        },
        {
          'nonOwnerDropped': true,
          'nonOwnerBlocks': [paragraph],
          'ownerDropped': false,
          'ownerBlocksCount': 2,
        },
      );
    });

    testWidgets('PageBlockView delegates button and link taps to onLinkTap when provided without navigating', (tester) async {
      final tapped = <String>[];
      await tester.pumpWidget(_admin(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageBlockView(
              block: const PageBlock(type: BlockTypes.button, textEn: 'Mass times', url: '/mass-schedule'),
              onLinkTap: tapped.add,
            ),
            PageBlockView(
              block: const PageBlock(type: BlockTypes.link, textEn: 'External link', url: 'https://example.com'),
              onLinkTap: tapped.add,
            ),
          ],
        ),
      ));
      await tester.tap(find.text('Mass times'));
      await tester.tap(find.text('External link'));
      await tester.pump();
      expect(tapped, ['/mass-schedule', 'https://example.com']);
    });

    testWidgets(
      'DocEditor shows Preview action only for pages, previews unsaved edits & pending hero bytes, clears pending bytes when switching to url or removing cover, blocks links safely, and preserves dirty state',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pngBytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        );
        final media = _FakePreviewMediaRepo(loadBytes: pngBytes);
        final catsDef = collectionById('categories')!;
        final pagesDef = collectionById('pages')!;

        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'Cat',
            fields: catsDef.fields,
            def: catsDef,
            onSave: (_) async {},
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-preview')), findsNothing);
        expect(find.byKey(const Key('editor-preview-top')), findsNothing);

        final saves = <Map<String, dynamic>>[];
        await tester.pumpWidget(_admin(
          locale: const Locale('ar'),
          DocEditor(
            key: const ValueKey('pages-editor'),
            title: 'تعديل — الصفحات المخصصة',
            fields: pagesDef.fields,
            def: pagesDef,
            docId: 'p1',
            data: const {
              'titleAr': 'صفحة أصلية',
              'titleEn': 'Original Page',
              'slug': 'orig-page',
              'visible': true,
            },
            media: media,
            pickImage: () async => Uint8List.fromList([1, 2, 3, 4]),
            prepareImage: (_) async => EncodedImage(pngBytes, 'image/png', 1, 1),
            onSave: (d) async => saves.add(d),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-preview')), findsOneWidget);
        expect(find.byKey(const Key('editor-preview-top')), findsOneWidget);

        await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'عنوان تجريبي غير محفوظ');
        await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'إضافة فقرة (0/20)'));
        await tester.tap(find.widgetWithText(OutlinedButton, 'إضافة فقرة (0/20)'));
        await tester.pumpAndSettle();

        final typeDropdown = find.ancestor(
          of: find.text('نوع الفقرة'),
          matching: find.byType(DropdownButtonFormField<String>),
        );
        await tester.ensureVisible(typeDropdown);
        await tester.tap(typeDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('زر').last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const ValueKey('field-textAr')), 'جدول القداسات');
        await tester.enterText(find.byKey(const ValueKey('field-url')), '/mass-schedule');

        await tester.ensureVisible(find.byKey(const Key('imageUploadBtn')));
        await tester.tap(find.byKey(const Key('imageUploadBtn')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('editor-preview')));
        await tester.tap(find.byKey(const Key('editor-preview')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('preview-unsaved-banner')), findsOneWidget);
        expect(find.text('معاينة غير محفوظة'), findsOneWidget);
        expect(find.text('عنوان تجريبي غير محفوظ'), findsOneWidget);
        expect(find.byKey(const Key('pagePreviewPendingHero')), findsOneWidget);

        // Toggle preview language to English, then tap the button block: SnackBar stays in admin Arabic.
        await tester.tap(find.byKey(const Key('preview-lang-toggle')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('جدول القداسات'));
        await tester.tap(find.text('جدول القداسات'));
        await tester.pumpAndSettle();
        expect(find.text('الرابط غير مفعّل في المعاينة: /mass-schedule'), findsOneWidget);
        expect(find.byKey(const Key('preview-unsaved-banner')), findsOneWidget);

        // Close preview -> editor retains unsaved title and dirty state with 0 writes/uploads.
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(find.byKey(const ValueKey('field-titleAr'))).controller?.text,
          'عنوان تجريبي غير محفوظ',
        );
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
        expect(saves, isEmpty);
        expect(media.uploads, isEmpty);

        // Switch cover image via URL dialog -> pending bytes cleared, pageHero rendered.
        await tester.ensureVisible(find.byKey(const Key('imageUrlBtn')));
        await tester.tap(find.byKey(const Key('imageUrlBtn')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://example.com/new.jpg');
        await tester.tap(find.byKey(const Key('imageUrlOk')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('editor-preview')));
        await tester.tap(find.byKey(const Key('editor-preview')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pagePreviewPendingHero')), findsNothing);
        expect(find.byKey(const Key('pageHero')), findsOneWidget);

        // Close and remove cover image -> neither pending nor saved hero rendered.
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('imageRemoveBtn')));
        await tester.tap(find.byKey(const Key('imageRemoveBtn')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('editor-preview')));
        await tester.tap(find.byKey(const Key('editor-preview')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pagePreviewPendingHero')), findsNothing);
        expect(find.byKey(const Key('pageHero')), findsNothing);
      },
    );

    testWidgets(
      'PagePreviewScreen loads saved inline mediaId hero images via MediaRepository, respects englishEnabled toggle + Directionality, hidden badge, empty note, and fits 320/400/1400 px at 200% text scale',
      (tester) async {
        registerAdminStrings();
        final pngBytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        );
        final media = _FakePreviewMediaRepo(loadBytes: pngBytes);
        const hiddenInlinePage = CustomPage(
          id: 'p-inline',
          slug: 'inline-preview',
          titleAr: 'عنوان عربي',
          titleEn: 'English Title',
          visible: false,
          image: MediaImage(source: MediaSource.inline, mediaId: 'hero1', alt: 'Alt'),
        );

        await tester.pumpWidget(_admin(
          locale: const Locale('ar'),
          PagePreviewScreen(page: hiddenInlinePage, media: media, englishEnabled: true),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(media.loadedIds, contains('hero1'));
        expect(find.byKey(const Key('pageHero')), findsOneWidget);
        expect(find.byKey(const Key('preview-hidden-badge')), findsOneWidget);
        expect(find.byKey(const Key('preview-empty-content')), findsOneWidget);
        expect(find.text('معاينة غير محفوظة'), findsOneWidget);
        expect(Directionality.of(tester.element(find.text('عنوان عربي'))), TextDirection.rtl);

        await tester.tap(find.byKey(const Key('preview-lang-toggle')));
        await tester.pumpAndSettle();
        expect(find.text('معاينة غير محفوظة'), findsOneWidget);
        expect(Directionality.of(tester.element(find.text('English Title'))), TextDirection.ltr);

        // englishEnabled: false hides switcher and forces Arabic RTL even when admin locale is EN.
        await tester.pumpWidget(_admin(
          locale: const Locale('en'),
          PagePreviewScreen(
            page: const CustomPage(
              id: 'p-ar-only',
              slug: 'ar-only',
              titleAr: 'عنوان عربي فقط',
              titleEn: 'Should Not Show',
              visible: false,
            ),
            englishEnabled: false,
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview-lang-toggle')), findsNothing);
        expect(find.text('Preview — not saved'), findsOneWidget);
        expect(find.text('عنوان عربي فقط'), findsOneWidget);
        expect(find.text('Should Not Show'), findsNothing);
        expect(Directionality.of(tester.element(find.text('عنوان عربي فقط'))), TextDirection.rtl);

        // Responsive check across 320px @ 200% scale, 400px, and 1400px in AR and EN.
        final pagesDef = collectionById('pages')!;
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          for (final spec in [
            (size: const Size(320, 800), scale: 2.0),
            (size: const Size(400, 900), scale: 1.0),
            (size: const Size(1400, 900), scale: 1.0),
          ]) {
            tester.view.physicalSize = spec.size;
            tester.view.devicePixelRatio = 1;
            await tester.pumpWidget(MediaQuery(
              data: MediaQueryData(size: spec.size, textScaler: TextScaler.linear(spec.scale)),
              child: _admin(
                locale: locale,
                PagePreviewScreen(page: hiddenInlinePage, media: media, englishEnabled: true),
              ),
            ));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'PagePreviewScreen ${locale.languageCode} ${spec.size}');

            await tester.pumpWidget(MediaQuery(
              data: MediaQueryData(size: spec.size, textScaler: TextScaler.linear(spec.scale)),
              child: _admin(
                locale: locale,
                DocEditor(
                  title: 'Pages',
                  fields: pagesDef.fields,
                  def: pagesDef,
                  docId: 'p1',
                  data: const {'titleAr': 'عنوان', 'slug': 'slug-1', 'visible': true},
                  onSave: (_) async {},
                ),
              ),
            ));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'DocEditor ${locale.languageCode} ${spec.size}');
          }
        }
        addTearDown(tester.view.reset);
      },
    );

    testWidgets(
      'CollectionListScreen(pages) duplicates a page into a hidden unsaved draft with unique slug, preserves saveable new-doc state, handles pending-delete slugs & uploaded vs url images safely',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final encodedParagraph =
            const PageBlock(type: BlockTypes.paragraph, textAr: 'نص التبرع', textEn: 'Donation note').encode();
        final b = _ReactivePagesBackend(
          lists: {
            'categories': const [],
            'pages': [
              AdminDoc('p1', {
                'titleAr': 'صفحة تبرعات',
                'titleEn': 'Donations Page',
                'slug': 'donations-2026',
                'visible': true,
                'featured': true,
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.about,
                'image': {'source': MediaSource.inline, 'mediaId': 'm1'},
                'blocks': [encodedParagraph],
              }),
              AdminDoc('p2-pending', {
                'titleAr': 'صفحة معلقة',
                'slug': 'donations-2026-copy',
                'visible': true,
              }),
              AdminDoc('p3-url', {
                'titleAr': 'صفحة برابط صورة',
                'titleEn': 'URL Image Page',
                'slug': 'url-cover-page',
                'visible': true,
                'image': {'source': MediaSource.url, 'url': 'https://example.com/cover.jpg', 'alt': 'Cover'},
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(
          _admin(CollectionListScreen(repo: b, def: collectionById('pages')!), locale: const Locale('ar')),
        );
        await tester.pumpAndSettle();

        // Soft-delete p2-pending so it sits in _pendingDelete with an active undo timer & SnackBar.
        await tester.ensureVisible(find.byKey(const ValueKey('delete-p2-pending')));
        await tester.tap(find.byKey(const ValueKey('delete-p2-pending')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('p2-pending')), findsNothing);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.byType(SnackBarAction), findsOneWidget);

        // Duplicate p1 -> opens hidden unsaved draft without writing yet; avoids pending-delete slug.
        // Owned-image warning is shown as a dismissible in-editor notice so the Undo SnackBar stays intact.
        await tester.ensureVisible(find.byKey(const ValueKey('duplicate-p1')));
        await tester.tap(find.byKey(const ValueKey('duplicate-p1')));
        await tester.pumpAndSettle();

        expect(b.saves, isEmpty);
        expect(find.byKey(const Key('editor-initial-notice')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('editor-initial-notice')),
            matching: find.text('تم نسخ الصفحة بدون صورة الغلاف المرفوعة، ويمكنك رفع صورة جديدة إذا أردت.'),
          ),
          findsOneWidget,
        );
        expect(find.byType(DocEditor), findsOneWidget);
        expect(find.textContaining(adminStrings['duplicate']![0]), findsWidgets);

        final state = tester.state<DocEditorState>(find.byType(DocEditor));
        final collected = state.collect();
        expect(collected['titleAr'], 'نسخة من صفحة تبرعات');
        expect(collected['slug'], 'donations-2026-copy-2');
        expect(collected['visible'], isFalse);
        expect(collected['featured'], isFalse);
        expect(collected['categoryId'], BuiltInSections.about);
        expect(collected['image'], isNull);

        // Save immediately with zero further edits -> creates a new doc in 'pages'
        // (splitSavePayload sends base fields first with id==null, then blocks to 'new-1').
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        final firstCreate = b.saves.where((s) => s.$2 == null).toList();
        expect(firstCreate, hasLength(1));
        expect(firstCreate.single.$1, 'pages');
        expect(firstCreate.single.$3['slug'], 'donations-2026-copy-2');
        expect(firstCreate.single.$3['image'], isNull);
        expect(firstCreate.single.$3['visible'], isFalse);
        expect(firstCreate.single.$3['featured'], isFalse);
        expect(firstCreate.single.$3['categoryId'], BuiltInSections.about);
        expect(firstCreate.single.$3['titleAr'], 'نسخة من صفحة تبرعات');
        expect(b.saves.any((s) => s.$1 == 'pages' && s.$2 == 'new-1' && (s.$3['blocks'] as List?)?.single == encodedParagraph), isTrue);
        final savesAfterFirst = b.saves.length;

        // Duplicating p1 again after save computes the next free slug (-copy-3) from live pages,
        // allows dismissing the notice banner, and cancelling leaves b.saves unchanged AND
        // keeps the pending-delete Undo SnackBar active on CollectionListScreen.
        await tester.ensureVisible(find.byKey(const ValueKey('duplicate-p1')));
        await tester.tap(find.byKey(const ValueKey('duplicate-p1')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
        expect(tester.state<DocEditorState>(find.byType(DocEditor)).collect()['slug'], 'donations-2026-copy-3');
        await tester.tap(find.byKey(const Key('editor-initial-notice-dismiss')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-initial-notice')), findsNothing);
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsNothing);
        expect(b.saves, hasLength(savesAfterFirst));

        // Undo SnackBar from p2-pending is still intact and functional after closing DocEditor.
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.byType(SnackBarAction), findsOneWidget);
        await tester.tap(find.byType(SnackBarAction));
        await tester.pumpAndSettle();
        expect(b.updates.any((u) => u.$1 == 'pages' && u.$2 == 'p2-pending' && u.$3['deletedAt'] == null), isTrue);
        expect(find.byKey(const ValueKey('p2-pending')), findsOneWidget);

        // Duplicating a page with an external url cover image preserves it without dropped-image notice.
        await tester.ensureVisible(find.byKey(const ValueKey('duplicate-p3-url')));
        await tester.tap(find.byKey(const ValueKey('duplicate-p3-url')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
        expect(find.byKey(const Key('editor-initial-notice')), findsNothing);
        expect(find.text(adminStrings['duplicateDroppedImage']![0]), findsNothing);
        final urlState = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(
          urlState.collect()['image'],
          {'source': MediaSource.url, 'url': 'https://example.com/cover.jpg', 'alt': 'Cover'},
        );
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        final allCreates = b.saves.where((s) => s.$2 == null).toList();
        expect(allCreates, hasLength(2));
        expect(
          allCreates.last.$3['image'],
          {'source': MediaSource.url, 'url': 'https://example.com/cover.jpg', 'alt': 'Cover'},
        );

        // Dispose screen cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'CollectionListScreen(categories) duplicates a section page from built-in and custom section tiles using live takenSlugs and passes 320/400/1400 px & 48x48 tap-target accessibility',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final b = _ReactivePagesBackend(
          lists: {
            'categories': [
              AdminDoc('c1', {
                'nameAr': 'الشباب',
                'nameEn': 'Youth',
                'slug': 'youth',
                'visible': true,
                'order': 10,
              }),
            ],
            'entries': const [],
            'pages': [
              AdminDoc('p-builtin', {
                'titleAr': 'دليل الكورال',
                'titleEn': 'Choir Guide',
                'slug': 'choir-guide',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.activities,
                'visible': true,
              }),
              AdminDoc('p-custom', {
                'titleAr': 'نسخة دليل الكورال',
                'titleEn': 'Choir Guide Copy',
                'slug': 'choir-guide-copy',
                'placement': PagePlacements.section,
                'categoryId': 'c1',
                'visible': true,
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('categories')!)));
        await tester.pumpAndSettle();

        // Duplicate from built-in section tile -> avoids both choir-guide and choir-guide-copy.
        await tester.ensureVisible(find.byKey(const ValueKey('duplicateSectionPage-p-builtin')));
        await tester.tap(find.byKey(const ValueKey('duplicateSectionPage-p-builtin')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);

        final builtInState = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(builtInState.collect()['slug'], 'choir-guide-copy-2');
        expect(builtInState.collect()['categoryId'], BuiltInSections.activities);
        expect(builtInState.collect()['placement'], PagePlacements.section);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(b.saves, hasLength(1));
        expect(b.saves.single.$1, 'pages');
        expect(b.saves.single.$2, isNull);
        expect(b.saves.single.$3['slug'], 'choir-guide-copy-2');
        expect(b.saves.single.$3['categoryId'], BuiltInSections.activities);

        // Duplicate from custom section tile -> preserves c1 and avoids the newly saved choir-guide-copy-2.
        await tester.ensureVisible(find.byKey(const ValueKey('duplicateSectionPage-p-custom')));
        await tester.tap(find.byKey(const ValueKey('duplicateSectionPage-p-custom')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
        final customState = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(customState.collect()['categoryId'], 'c1');
        expect(customState.collect()['slug'], 'choir-guide-copy-3');
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();

        // Responsive 320px @ 200% text scale, 400px, and 1400px in AR and EN + 48x48 tap targets.
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          for (final spec in [
            (size: const Size(320, 800), scale: 2.0),
            (size: const Size(400, 900), scale: 1.0),
            (size: const Size(1400, 900), scale: 1.0),
          ]) {
            tester.view.physicalSize = spec.size;
            tester.view.devicePixelRatio = 1;

            await tester.pumpWidget(
              KeyedSubtree(
                key: ValueKey('pages-dup-${locale.languageCode}-${spec.size.width}'),
                child: MediaQuery(
                  data: MediaQueryData(size: spec.size, textScaler: TextScaler.linear(spec.scale)),
                  child: _admin(CollectionListScreen(repo: b, def: collectionById('pages')!), locale: locale),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final pagesScroll = find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first;
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('duplicate-p-builtin')),
              300,
              scrollable: pagesScroll,
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'pages ${locale.languageCode} ${spec.size}');

            await tester.pumpWidget(
              KeyedSubtree(
                key: ValueKey('cats-dup-${locale.languageCode}-${spec.size.width}'),
                child: MediaQuery(
                  data: MediaQueryData(size: spec.size, textScaler: TextScaler.linear(spec.scale)),
                  child: _admin(CollectionListScreen(repo: b, def: collectionById('categories')!), locale: locale),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final catsScroll = find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first;

            for (final keyId in [
              'duplicateSectionPage-p-custom',
              'visibilitySectionPage-p-custom',
              'duplicateSectionPage-p-builtin',
              'visibilitySectionPage-p-builtin',
            ]) {
              await tester.scrollUntilVisible(
                find.byKey(ValueKey(keyId)),
                300,
                scrollable: catsScroll,
              );
              await tester.pumpAndSettle();
              final size = tester.getSize(find.byKey(ValueKey(keyId)));
              expect(size.width, greaterThanOrEqualTo(48), reason: '$keyId width ${locale.languageCode} ${spec.size}');
              expect(size.height, greaterThanOrEqualTo(48), reason: '$keyId height ${locale.languageCode} ${spec.size}');
            }
            expect(tester.takeException(), isNull, reason: 'categories ${locale.languageCode} ${spec.size}');
          }
        }
      },
    );

    testWidgets(
      'CollectionListScreen double-tap guard prevents stacking duplicate DocEditor routes across delayed reads',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final b = _ReactivePagesBackend(
          readDelay: const Duration(milliseconds: 80),
          lists: {
            'categories': const [],
            'pages': [
              AdminDoc('p1', {
                'titleAr': 'صفحة تبرعات',
                'slug': 'donations-2026',
                'visible': true,
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(_admin(CollectionListScreen(repo: b, def: collectionById('pages')!)));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        // Two rapid taps on duplicate-p1 while _read('pages') is in flight push only one DocEditor.
        await tester.tap(find.byKey(const ValueKey('duplicate-p1')));
        await tester.pump(const Duration(milliseconds: 10));
        await tester.tap(find.byKey(const ValueKey('duplicate-p1')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(find.byType(DocEditor), findsOneWidget);
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsNothing);

        // Sequential duplicate after closing still works.
        await tester.tap(find.byKey(const ValueKey('duplicate-p1')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
      },
    );

    testWidgets(
      'CollectionListScreen Duplicate opens DocEditor with defaults only and executes zero backend writes until Save is pressed',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final b = _ReactivePagesBackend(
          lists: {
            'categories': const [],
            'pages': [
              AdminDoc('orig', {
                'titleAr': 'صفحة أصلية',
                'titleEn': 'Original Page',
                'slug': 'orig-slug',
                'visible': true,
                'featured': true,
                'placement': PagePlacements.link,
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(
          _admin(CollectionListScreen(repo: b, def: collectionById('pages')!), locale: const Locale('ar')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('duplicate-orig')));
        await tester.pumpAndSettle();

        final editor = tester.widget<DocEditor>(find.byType(DocEditor));
        expect(editor.data, isNull);
        expect(editor.docId, isNull);
        expect(editor.newDefaults['titleAr'], 'نسخة من صفحة أصلية');
        expect(editor.newDefaults['slug'], 'orig-slug-copy');
        expect(editor.newDefaults['visible'], isFalse);
        expect(editor.newDefaults['featured'], isFalse);
        expect(b.saves, isEmpty);
        expect(b.updates, isEmpty);
        expect(b.deletes, isEmpty);
        expect(b.savedDocs, isEmpty);

        // Editing fields and opening preview still performs zero backend writes.
        await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'نسخة معدلة قبل الحفظ');
        await tester.pump();
        await tester.tap(find.byKey(const Key('editor-preview-top')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview-unsaved-banner')), findsOneWidget);
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();

        expect(b.saves, isEmpty);
        expect(b.updates, isEmpty);
        expect(b.deletes, isEmpty);
        expect(b.savedDocs, isEmpty);

        // Only pressing Save persists the new document.
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(b.saves, hasLength(1));
        expect(b.saves.single.$1, 'pages');
        expect(b.saves.single.$2, isNull);
        expect(b.saves.single.$3['titleAr'], 'نسخة معدلة قبل الحفظ');
        expect(b.saves.single.$3['visible'], isFalse);
      },
    );

    testWidgets(
      'PagePreviewScreen link notice uses a preview-local ScaffoldMessenger and keeps CollectionListScreen pending-delete Undo intact',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final buttonBlock = const PageBlock(
          type: BlockTypes.button,
          textAr: 'مواعيد القداسات',
          textEn: 'Mass times',
          url: '/mass-schedule',
        ).encode();
        final b = _ReactivePagesBackend(
          lists: {
            'categories': const [],
            'pages': [
              AdminDoc('p-a', {
                'titleAr': 'صفحة أ',
                'titleEn': 'Page A',
                'slug': 'page-a',
                'visible': true,
                'placement': PagePlacements.link,
                'blocks': [buttonBlock],
              }),
              AdminDoc('p-b', {
                'titleAr': 'صفحة ب',
                'slug': 'page-b',
                'visible': true,
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(
          _admin(CollectionListScreen(repo: b, def: collectionById('pages')!), locale: const Locale('ar')),
        );
        await tester.pumpAndSettle();

        // 1. Delete page B -> Undo SnackBar active with 10s timer.
        await tester.ensureVisible(find.byKey(const ValueKey('delete-p-b')));
        await tester.tap(find.byKey(const ValueKey('delete-p-b')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('p-b')), findsNothing);
        expect(find.byType(SnackBarAction), findsOneWidget);

        // 2. Duplicate page A -> open Preview -> tap block button within 10s.
        await tester.ensureVisible(find.byKey(const ValueKey('duplicate-p-a')));
        await tester.tap(find.byKey(const ValueKey('duplicate-p-a')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('editor-preview-top')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('مواعيد القداسات'));
        await tester.tap(find.text('مواعيد القداسات'));
        await tester.pumpAndSettle();
        expect(find.text('الرابط غير مفعّل في المعاينة: /mass-schedule'), findsOneWidget);

        // 3. Close preview and duplicate editor -> page B's Undo SnackBar must still work.
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();

        expect(find.byType(SnackBarAction), findsOneWidget);
        await tester.tap(find.byType(SnackBarAction));
        await tester.pumpAndSettle();
        expect(b.updates.any((u) => u.$1 == 'pages' && u.$2 == 'p-b' && u.$3['deletedAt'] == null), isTrue);
        expect(find.byKey(const ValueKey('p-b')), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'CollectionListScreen computes duplicate slug after async editor reads so concurrent page updates do not fail Save',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final categoriesGate = Completer<List<AdminDoc>>();
        final b = _ReactivePagesBackend(
          categoriesFuture: categoriesGate.future,
          lists: {
            'categories': const [],
            'pages': [
              AdminDoc('orig', {
                'titleAr': 'صفحة أصلية',
                'slug': 'orig-slug',
                'visible': true,
                'placement': PagePlacements.link,
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(
          _admin(CollectionListScreen(repo: b, def: collectionById('pages')!), locale: const Locale('ar')),
        );
        await tester.pumpAndSettle();

        // Tap duplicate -> _openEditorBody suspends on _read('categories').
        await tester.tap(find.byKey(const ValueKey('duplicate-orig')));
        await tester.pump();

        // Another admin/session takes 'orig-slug-copy' while categories read is still pending.
        b.pushExternalPage('concurrent', {
          'titleAr': 'صفحة متزامنة',
          'slug': 'orig-slug-copy',
          'visible': true,
        });
        await tester.pump();

        categoriesGate.complete(const []);
        await tester.pump(const Duration(milliseconds: 10));
        await tester.pumpAndSettle();

        expect(find.byType(DocEditor), findsOneWidget);
        final state = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(state.collect()['slug'], 'orig-slug-copy-2');

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(b.saves, hasLength(1));
        expect(b.saves.single.$3['slug'], 'orig-slug-copy-2');
      },
    );
  });

  group('Phase 4 PR4A: public list block', () {
    testWidgets('PageBlockView renders bullet list in Arabic RTL with excluded bullet semantics', (tester) async {
      final block = PageBlock.list(
        items: const [
          (ar: 'تجربة أولى', en: 'First'),
          (ar: 'تجربة ثانية', en: 'Second'),
        ],
        style: ListStyles.bullet,
      );
      await tester.pumpWidget(_admin(PageBlockView(block: block), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(Directionality.of(tester.element(find.text('تجربة أولى'))), TextDirection.rtl);
      expect(find.text('•'), findsNWidgets(2));
      expect(find.ancestor(of: find.text('•'), matching: find.byType(ExcludeSemantics)), findsNWidgets(2));
      expect(find.text('تجربة أولى'), findsOneWidget);
      expect(find.text('تجربة ثانية'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PageBlockView renders numbered list with Arabic-Indic digits in AR RTL and ASCII digits in EN LTR',
        (tester) async {
      final block = PageBlock.list(
        items: const [
          (ar: 'تجربة أ', en: 'First'),
          (ar: 'تجربة ب', en: 'Second'),
          (ar: 'تجربة ج', en: 'Third'),
        ],
        style: ListStyles.numbered,
      );

      await tester.pumpWidget(_admin(PageBlockView(block: block), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      expect(Directionality.of(tester.element(find.text('تجربة أ'))), TextDirection.rtl);
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('3.'), findsOneWidget);
      expect(find.text('١.'), findsNothing);
      expect(find.text('تجربة أ'), findsOneWidget);
      expect(find.text('تجربة ب'), findsOneWidget);
      expect(find.text('تجربة ج'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(_admin(PageBlockView(block: block), locale: const Locale('en')));
      await tester.pumpAndSettle();
      expect(Directionality.of(tester.element(find.text('First'))), TextDirection.ltr);
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('3.'), findsOneWidget);
      expect(find.text('١.'), findsNothing);
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Third'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PageBlockView falls back to Arabic text when English item text is empty', (tester) async {
      final block = PageBlock.list(
        items: const [
          (ar: 'تجربة بند أول', en: 'First item'),
          (ar: 'تجربة بند ثانٍ بلا ترجمة', en: ''),
          (ar: 'تجربة بند ثالث', en: 'Third item'),
        ],
        style: ListStyles.numbered,
      );
      await tester.pumpWidget(_admin(PageBlockView(block: block), locale: const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('3.'), findsOneWidget);
      expect(find.text('First item'), findsOneWidget);
      expect(find.text('تجربة بند ثانٍ بلا ترجمة'), findsOneWidget);
      expect(find.text('Third item'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty list block and unknown block type render SizedBox.shrink cleanly in PageBlockView and CustomPageView',
        (tester) async {
      await tester.pumpWidget(_admin(
        Column(
          children: [
            PageBlockView(block: PageBlock.list(items: const [])),
            const PageBlockView(block: PageBlock(type: BlockTypes.list, textAr: ' \u001e  ', textEn: 'Ignored')),
            const PageBlockView(block: PageBlock(type: 'future_type', textAr: 'تجربة')),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      final views = find.byType(PageBlockView);
      expect(views, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(views.at(i)), Size.zero);
        final shrink = tester.widget<SizedBox>(
          find.descendant(of: views.at(i), matching: find.byType(SizedBox)).first,
        );
        expect(shrink.width, 0);
        expect(shrink.height, 0);
      }
      expect(find.text('تجربة'), findsNothing);
      expect(tester.takeException(), isNull);

      final page = CustomPage(
        id: 'p-empty-unknown',
        slug: 'mixed-empty',
        titleAr: 'تجربة صفحة مختلطة',
        titleEn: 'Test mixed page',
        blocks: [
          PageBlock.list(items: const []),
          const PageBlock(type: BlockTypes.list, textAr: ' \u001e '),
          const PageBlock(type: 'future_type', textAr: 'تجربة نوع مستقبلي'),
          const PageBlock(type: BlockTypes.paragraph, textAr: 'تجربة فقرة ظاهرة', textEn: 'Test visible paragraph'),
        ],
      );
      final repo = _ControlledPagesRepo(Stream.value([page]), entries: const []);
      await _pump(tester, '/page/mixed-empty', repo: repo);
      expect(find.byType(CustomPageView), findsOneWidget);
      expect(find.text('Test visible paragraph'), findsOneWidget);
      expect(find.text('تجربة نوع مستقبلي'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'CustomPageView with 20-item numbered list and long wrapping text renders cleanly at 320/400/1400 px with 200% text scale in AR RTL and EN LTR',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final items = <PageListItem>[
          for (var i = 1; i <= 20; i++)
            (
              ar: 'تجربة البند رقم $i مع نص عربي طويل يلتف على عدة أسطر للتحقق من عدم وجود أي تجاوز عند التكبير',
              en: 'Test list item $i with long wrapping English copy that spans multiple lines to verify zero overflow at 200% scale',
            ),
        ];
        final page = CustomPage(
          id: 'p-list-resp',
          slug: 'list-responsive',
          titleAr: 'تجربة قائمة طويلة',
          titleEn: 'Test long list',
          blocks: [
            PageBlock.list(items: items, style: ListStyles.numbered),
          ],
        );

        for (final width in [320.0, 400.0, 1400.0]) {
          for (final locale in [const Locale('ar'), const Locale('en')]) {
            final repo = _ControlledPagesRepo(Stream.value([page]), entries: const []);
            await _pump(
              tester,
              '/page/list-responsive',
              size: Size(width, 1200),
              repo: repo,
              locale: locale,
            );
            expect(find.byType(CustomPageView), findsOneWidget, reason: 'width=$width locale=${locale.languageCode}');
            expect(
              MediaQuery.textScalerOf(tester.element(find.byType(CustomPageView))).scale(10),
              20.0,
              reason: 'width=$width locale=${locale.languageCode}',
            );
            expect(tester.takeException(), isNull, reason: 'width=$width locale=${locale.languageCode}');

            if (locale.languageCode == 'ar') {
              expect(find.text('1.'), findsOneWidget);
              expect(find.text('20.'), findsOneWidget);
              for (final item in items) {
                expect(find.text(item.ar), findsOneWidget, reason: 'width=$width ar item missing');
              }
            } else {
              expect(find.text('1.'), findsOneWidget);
              expect(find.text('20.'), findsOneWidget);
              for (final item in items) {
                expect(find.text(item.en), findsOneWidget, reason: 'width=$width en item missing');
              }
            }
          }
        }
      },
    );
  });

  group('Phase 4 PR4A: admin list block editor', () {
    testWidgets(
      'DocEditor supports list block creation, style toggle, 20-item cap, reorder, remove, dirty/reset, and exact encoded save',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 2200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pagesDef = collectionById('pages')!;
        Map<String, dynamic>? saved;
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'صفحة قائمة تجربة',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            data: const {'titleAr': 'تجربة صفحة قائمة', 'slug': 'test-list-page', 'visible': true},
            onSave: (d) async => saved = d,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        final state = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(state.dirty, isFalse);

        // Add a new block and switch its type to `list`.
        await tester.ensureVisible(find.text('إضافة فقرة (0/20)'));
        await tester.tap(find.text('إضافة فقرة (0/20)'));
        await tester.pumpAndSettle();
        expect(state.dirty, isTrue);

        await tester.ensureVisible(find.byType(DropdownButtonFormField<String>).first);
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('قائمة').last);
        await tester.pumpAndSettle();

        expect(find.byType(ListBlockEditor), findsOneWidget);
        expect(find.byKey(const Key('listItemAr-0-0')), findsOneWidget);
        expect(find.byKey(const Key('listItemEn-0-0')), findsOneWidget);

        // Switch style bullet -> numbered.
        await tester.tap(find.byKey(const Key('listStyle-0-numbered')));
        await tester.pumpAndSettle();

        // Add up to 20 items -> add button disables at 20.
        for (var i = 1; i < listBlockMaxItems; i++) {
          final addBtn = find.byKey(const Key('addListItem-0'));
          await tester.ensureVisible(addBtn);
          await tester.pumpAndSettle();
          await tester.tap(addBtn);
          await tester.pumpAndSettle();
        }
        expect(find.byKey(const Key('listItemAr-0-19')), findsOneWidget);
        final addBtnAtMax = tester.widget<OutlinedButton>(find.byKey(const Key('addListItem-0')));
        expect(addBtnAtMax.onPressed, isNull);

        // Remove items back down to 2.
        for (var k = listBlockMaxItems - 1; k >= 2; k--) {
          final rm = find.byKey(Key('listItemRemove-0-$k'));
          await tester.ensureVisible(rm);
          await tester.pumpAndSettle();
          await tester.tap(rm);
          await tester.pumpAndSettle();
        }
        expect(find.byKey(const Key('listItemAr-0-2')), findsNothing);

        // Edit AR & EN on both items, then reorder (move item 1 up).
        await tester.enterText(find.byKey(const Key('listItemAr-0-0')), 'تجربة أول');
        await tester.enterText(find.byKey(const Key('listItemEn-0-0')), 'First');
        await tester.enterText(find.byKey(const Key('listItemAr-0-1')), 'تجربة ثانٍ');
        await tester.enterText(find.byKey(const Key('listItemEn-0-1')), 'Second');
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('listItemUp-0-1')));
        await tester.tap(find.byKey(const Key('listItemUp-0-1')));
        await tester.pumpAndSettle();

        // Verify UnsavedBar shows and discard resets cleanly.
        expect(find.text('توجد تعديلات غير محفوظة'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('تجاهل'));
        await tester.pumpAndSettle();
        expect(state.dirty, isFalse);
        expect(find.byType(ListBlockEditor), findsNothing);

        // Re-create a 2-item numbered list block and save.
        await tester.ensureVisible(find.text('إضافة فقرة (0/20)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('إضافة فقرة (0/20)'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('قائمة').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('listStyle-0-numbered')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('addListItem-0')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('addListItem-0')));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('listItemAr-0-0')), 'تجربة بند ١');
        await tester.enterText(find.byKey(const Key('listItemEn-0-0')), 'Item one');
        await tester.enterText(find.byKey(const Key('listItemAr-0-1')), 'تجربة بند ٢');
        await tester.enterText(find.byKey(const Key('listItemEn-0-1')), 'Item two');
        await tester.pumpAndSettle();

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        final expected = PageBlock.list(
          items: const [(ar: 'تجربة بند ١', en: 'Item one'), (ar: 'تجربة بند ٢', en: 'Item two')],
          style: ListStyles.numbered,
        ).encode();
        expect(saved, isNotNull);
        expect(saved!['blocks'], [expected]);
      },
    );

    testWidgets(
      'collapsed invalid list block shows editor-error-summary, tapping expands & focuses item, and fixing unblocks save',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pagesDef = collectionById('pages')!;
        final invalidListBlock = const PageBlock(
          type: BlockTypes.list,
          textAr: 'تجربة بند سليم\u001e   ',
          textEn: 'Valid\u001eNeeds AR',
          account: ListStyles.bullet,
        ).encode();

        Map<String, dynamic>? saved;
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'تحقق القائمة',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            data: {
              'titleAr': 'تجربة صفحة تحقق',
              'slug': 'test-list-validation',
              'visible': true,
              'blocks': [
                const PageBlock(type: BlockTypes.paragraph, textAr: 'تجربة فقرة أولى').encode(),
                invalidListBlock,
              ],
            },
            onSave: (d) async => saved = d,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Block 0 is expanded initially; block 1 (list) is collapsed.
        expect(find.byKey(const Key('listItemAr-1-1')), findsNothing);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, isNull);
        expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
        final summaryEntry = find.byKey(const ValueKey('error-summary-blocks-1-list-1-ar-blockListItemRequired'));
        expect(summaryEntry, findsOneWidget);

        // Tap the summary item -> expands block 1 and focuses listItemAr-1-1.
        await tester.tap(summaryEntry);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('listItemAr-1-1')), findsOneWidget);
        final fieldWidget = tester.widget<TextField>(find.byKey(const Key('listItemAr-1-1')));
        expect(fieldWidget.focusNode?.hasFocus, isTrue);

        // Fix the empty Arabic item -> error summary clears and save succeeds.
        await tester.enterText(find.byKey(const Key('listItemAr-1-1')), 'تجربة بند ثانٍ');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-error-summary')), findsNothing);

        // Removing all items triggers blockListEmpty and blocks save.
        await tester.tap(find.byKey(const Key('listItemRemove-1-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('listItemRemove-1-0')));
        await tester.pumpAndSettle();
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(saved, isNull);
        expect(find.byKey(const Key('error-summary-blocks-1-list-block-ar-blockListEmpty')), findsOneWidget);
        expect(find.text('يجب أن تحتوي القائمة على عنصر واحد على الأقل.'), findsOneWidget);

        // Add back 2 valid items -> error summary clears and save succeeds.
        await tester.ensureVisible(find.byKey(const Key('addListItem-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('addListItem-1')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('listItemAr-1-0')), 'تجربة بند سليم');
        await tester.enterText(find.byKey(const Key('listItemEn-1-0')), 'Valid');
        await tester.ensureVisible(find.byKey(const Key('addListItem-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('addListItem-1')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('listItemAr-1-1')), 'تجربة بند ثانٍ');
        await tester.enterText(find.byKey(const Key('listItemEn-1-1')), 'Needs AR');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-error-summary')), findsNothing);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(saved, isNotNull);
        final blocks = saved!['blocks'] as List;
        final decoded = PageBlock.fromStored(blocks[1]);
        expect(decoded?.listItems, const [
          (ar: 'تجربة بند سليم', en: 'Valid'),
          (ar: 'تجربة بند ثانٍ', en: 'Needs AR'),
        ]);
      },
    );

    testWidgets(
      'englishEnabled: false hides English item inputs and preserves paired EN translations across edits, reorders, and deletions',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pagesDef = collectionById('pages')!;
        final bilingualList = PageBlock.list(
          items: const [
            (ar: 'تجربة أ', en: 'Alpha'),
            (ar: 'تجربة ب', en: 'Beta'),
            (ar: 'تجربة ج', en: 'Gamma'),
          ],
          style: ListStyles.bullet,
        ).encode();

        Map<String, dynamic>? saved;
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'عربي فقط',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            englishEnabled: false,
            data: {
              'titleAr': 'تجربة صفحة عربي',
              'slug': 'test-ar-only-list',
              'visible': true,
              'blocks': [bilingualList],
            },
            onSave: (d) async => saved = d,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('listItemAr-0-0')), findsOneWidget);
        expect(find.byKey(const Key('listItemEn-0-0')), findsNothing);

        // Edit item 0 AR, move item 0 down (swap Alpha & Beta), then remove Beta (now index 0).
        await tester.enterText(find.byKey(const Key('listItemAr-0-0')), 'تجربة أ معدّلة');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('listItemDown-0-0')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('listItemRemove-0-0')));
        await tester.pumpAndSettle();

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        final decoded = PageBlock.fromStored((saved!['blocks'] as List).single);
        expect(decoded?.listItems, const [
          (ar: 'تجربة أ معدّلة', en: 'Alpha'),
          (ar: 'تجربة ج', en: 'Gamma'),
        ]);
      },
    );

    testWidgets(
      'PagePreviewScreen renders unsaved list block edits and preserves dirty state with 0 saves',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pagesDef = collectionById('pages')!;
        var saveCount = 0;
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'معاينة قائمة',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: true,
            data: {
              'titleAr': 'تجربة صفحة معاينة',
              'titleEn': 'Test preview page',
              'slug': 'test-list-preview',
              'visible': true,
              'blocks': [
                PageBlock.list(
                  items: const [(ar: 'تجربة قديمة', en: 'Old item')],
                  style: ListStyles.bullet,
                ).encode(),
              ],
            },
            onSave: (_) async => saveCount++,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('listStyle-0-numbered')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('listItemAr-0-0')), 'تجربة معاينة محدثة');
        await tester.enterText(find.byKey(const Key('listItemEn-0-0')), 'Updated preview item');
        await tester.tap(find.byKey(const Key('addListItem-0')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('listItemAr-0-1')), 'تجربة معاينة ثانية');
        await tester.enterText(find.byKey(const Key('listItemEn-0-1')), 'Second preview item');
        await tester.pumpAndSettle();

        final editorState = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(editorState.dirty, isTrue);

        await tester.ensureVisible(find.byKey(const Key('editor-preview')));
        await tester.tap(find.byKey(const Key('editor-preview')));
        await tester.pumpAndSettle();

        expect(find.byType(PagePreviewScreen), findsOneWidget);
        expect(find.text('تجربة معاينة محدثة'), findsOneWidget);
        expect(find.text('تجربة معاينة ثانية'), findsOneWidget);
        expect(find.text('1.'), findsOneWidget);
        expect(find.text('2.'), findsOneWidget);
        expect(saveCount, 0);

        // Toggle preview language to English and verify EN items + ASCII numbers.
        await tester.tap(find.byKey(const Key('preview-lang-toggle')));
        await tester.pumpAndSettle();
        expect(find.text('Updated preview item'), findsOneWidget);
        expect(find.text('Second preview item'), findsOneWidget);
        expect(find.text('1.'), findsOneWidget);
        expect(find.text('2.'), findsOneWidget);

        // Close preview -> dirty state & UnsavedBar remain intact with 0 saves.
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
        expect(editorState.dirty, isTrue);
        expect(find.text('توجد تعديلات غير محفوظة'), findsOneWidget);
        expect(saveCount, 0);
      },
    );

    testWidgets(
      'Duplicate preserves list blocks in buildDuplicatePageDefaults and CollectionListScreen unsaved draft',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(900, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final encodedList = PageBlock.list(
          items: const [(ar: 'تجربة شرط ١', en: 'Rule 1'), (ar: 'تجربة شرط ٢', en: 'Rule 2')],
          style: ListStyles.numbered,
        ).encode();

        final dupDefaults = buildDuplicatePageDefaults(
          {
            'titleAr': 'تجربة أصل',
            'titleEn': 'Test origin',
            'slug': 'test-origin',
            'visible': true,
            'featured': true,
            'blocks': [encodedList],
          },
          takenSlugs: const {'test-origin'},
        );
        expect(dupDefaults.defaults['blocks'], [encodedList]);
        expect(dupDefaults.defaults['visible'], isFalse);
        expect(dupDefaults.defaults['featured'], isFalse);

        final b = _ReactivePagesBackend(
          lists: {
            'categories': const [],
            'pages': [
              AdminDoc('p-list', {
                'titleAr': 'تجربة صفحة بقائمة',
                'titleEn': 'Test List Page',
                'slug': 'test-list-dup',
                'visible': true,
                'blocks': [encodedList],
              }),
            ],
          },
        );
        addTearDown(b.dispose);

        await tester.pumpWidget(
          _admin(CollectionListScreen(repo: b, def: collectionById('pages')!), locale: const Locale('ar')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const ValueKey('duplicate-p-list')));
        await tester.tap(find.byKey(const ValueKey('duplicate-p-list')));
        await tester.pumpAndSettle();

        expect(b.saves, isEmpty);
        expect(find.byType(DocEditor), findsOneWidget);
        expect(find.byType(ListBlockEditor), findsOneWidget);
        expect(find.text('تجربة شرط ١'), findsOneWidget);
        expect(find.text('تجربة شرط ٢'), findsOneWidget);
        final state = tester.state<DocEditorState>(find.byType(DocEditor));
        expect(state.collect()['blocks'], [encodedList]);
        expect(state.collect()['visible'], isFalse);
      },
    );

    testWidgets(
      'ListBlockEditor renders with zero overflow at 320px width and 200% text scale in AR RTL and EN LTR',
      (tester) async {
        registerAdminStrings();
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pagesDef = collectionById('pages')!;
        final longList = PageBlock.list(
          items: const [
            (
              ar: 'تجربة بند طويل جداً يلتف على عدة أسطر للتحقق من عدم وجود تجاوز عند التكبير ٢٠٠٪',
              en: 'Test long wrapping English list item spanning multiple lines at 200 percent text scale',
            ),
            (
              ar: 'تجربة بند ثانٍ طويل للتحقق من أزرار التحريك والإزالة',
              en: 'Test second wrapping item to check move and remove buttons',
            ),
          ],
          style: ListStyles.numbered,
        ).encode();

        for (final locale in [const Locale('ar'), const Locale('en')]) {
          tester.view.physicalSize = const Size(320, 1600);
          await tester.pumpWidget(MediaQuery(
            data: const MediaQueryData(size: Size(320, 1600), textScaler: TextScaler.linear(2.0)),
            child: _admin(
              DocEditor(
                key: ValueKey('list-320-${locale.languageCode}'),
                title: 'Pages',
                fields: pagesDef.fields,
                def: pagesDef,
                popOnSave: false,
                data: {
                  'titleAr': 'تجربة ضيق',
                  'slug': 'test-narrow-list',
                  'visible': true,
                  'blocks': [longList],
                },
                onSave: (_) async {},
              ),
              locale: locale,
            ),
          ));
          await tester.pumpAndSettle();
          expect(find.byType(ListBlockEditor), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'overflow at 320px/200% locale=${locale.languageCode}');
        }
      },
    );
  });

  group('Phase 4 PR4B: public details block', () {
    testWidgets('collapsed by default, toggles on tap, and updates Semantics expanded state', (tester) async {
      final semHandle = tester.ensureSemantics();
      try {
        final block = PageBlock.details(
          summaryAr: 'هل يوجد حجز مسبق؟',
          bodyAr: 'نعم، الحجز من مكتب الكنيسة يومياً.',
          summaryEn: 'Is advance booking required?',
          bodyEn: 'Yes, register daily at the church office.',
        );
        await tester.pumpWidget(_admin(
          SingleChildScrollView(child: PageBlockView(block: block)),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        expect(find.text('Is advance booking required?'), findsOneWidget);
        expect(find.text('Yes, register daily at the church office.'), findsNothing);

        final semFinder = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.button == true && w.properties.expanded != null,
        );
        expect(semFinder, findsOneWidget);
        expect(
          tester.getSemantics(semFinder).getSemanticsData().flagsCollection.isExpanded,
          Tristate.isFalse,
        );

        await tester.tap(find.text('Is advance booking required?'));
        await tester.pumpAndSettle();
        expect(find.text('Yes, register daily at the church office.'), findsOneWidget);
        expect(
          tester.getSemantics(semFinder).getSemanticsData().flagsCollection.isExpanded,
          Tristate.isTrue,
        );

        await tester.tap(find.text('Is advance booking required?'));
        await tester.pumpAndSettle();
        expect(find.text('Yes, register daily at the church office.'), findsNothing);
        expect(
          tester.getSemantics(semFinder).getSemanticsData().flagsCollection.isExpanded,
          Tristate.isFalse,
        );
      } finally {
        semHandle.dispose();
      }
    });

    testWidgets(
      'block-level language fallback: EN UI shows EN only when BOTH summaryEn & bodyEn are present; partial EN falls back to AR for BOTH fields',
      (tester) async {
        // 1. Arabic UI shows Arabic even when full English exists.
        final fullBilingual = PageBlock.details(
          summaryAr: 'ملخص عربي كامل',
          bodyAr: 'تفاصيل عربية كاملة',
          summaryEn: 'Full English summary',
          bodyEn: 'Full English body',
        );
        await tester.pumpWidget(_admin(
          PageBlockView(key: const ValueKey('ar-full'), block: fullBilingual),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();
        expect(Directionality.of(tester.element(find.text('ملخص عربي كامل'))), TextDirection.rtl);
        expect(find.text('Full English summary'), findsNothing);
        await tester.tap(find.text('ملخص عربي كامل'));
        await tester.pumpAndSettle();
        expect(find.text('تفاصيل عربية كاملة'), findsOneWidget);
        expect(find.text('Full English body'), findsNothing);

        // 2. Full English under English UI uses LTR and shows English.
        await tester.pumpWidget(_admin(
          PageBlockView(key: const ValueKey('en-full'), block: fullBilingual),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();
        expect(Directionality.of(tester.element(find.text('Full English summary'))), TextDirection.ltr);
        await tester.tap(find.text('Full English summary'));
        await tester.pumpAndSettle();
        expect(find.text('Full English body'), findsOneWidget);

        // 3. English UI with summaryEn-only -> renders BOTH summary and body in Arabic (no mixed card).
        final summaryEnOnly = PageBlock.details(
          summaryAr: 'ملخص عربي فقط',
          bodyAr: 'جسم عربي للملخص الجزئي',
          summaryEn: 'English summary only',
          bodyEn: '',
        );
        await tester.pumpWidget(_admin(
          PageBlockView(key: const ValueKey('en-summary-only'), block: summaryEnOnly),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();
        expect(find.text('ملخص عربي فقط'), findsOneWidget);
        expect(find.text('English summary only'), findsNothing);
        await tester.tap(find.text('ملخص عربي فقط'));
        await tester.pumpAndSettle();
        expect(find.text('جسم عربي للملخص الجزئي'), findsOneWidget);

        // 4. English UI with bodyEn-only -> renders BOTH summary and body in Arabic (no mixed card).
        final bodyEnOnly = PageBlock.details(
          summaryAr: 'ملخص عربي لجسم إنجليزي',
          bodyAr: 'جسم عربي كامل',
          summaryEn: '',
          bodyEn: 'English body only',
        );
        await tester.pumpWidget(_admin(
          PageBlockView(key: const ValueKey('en-body-only'), block: bodyEnOnly),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();
        expect(find.text('ملخص عربي لجسم إنجليزي'), findsOneWidget);
        await tester.tap(find.text('ملخص عربي لجسم إنجليزي'));
        await tester.pumpAndSettle();
        expect(find.text('جسم عربي كامل'), findsOneWidget);
        expect(find.text('English body only'), findsNothing);
      },
    );

    testWidgets('empty or incomplete details block renders SizedBox.shrink cleanly in PageBlockView and CustomPageView',
        (tester) async {
      await tester.pumpWidget(_admin(
        Column(children: [
          PageBlockView(block: PageBlock.details(summaryAr: '', bodyAr: '')),
          PageBlockView(block: PageBlock.details(summaryAr: 'بدون جسم', bodyAr: '')),
          PageBlockView(block: PageBlock.details(summaryAr: '', bodyAr: 'بدون ملخص')),
        ]),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(InkWell), findsNothing);
      expect(find.byType(SizedBox), findsWidgets);

      final repo = _BuiltInSectionRepo(
        pagesList: [
          CustomPage(
            id: 'p-details-empty',
            slug: 'details-empty',
            titleAr: 'صفحة',
            titleEn: 'Page',
            blocks: [
              const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة ظاهرة', textEn: 'Visible paragraph'),
              PageBlock.details(summaryAr: 'ناقص', bodyAr: ''),
              PageBlock.details(
                summaryAr: 'عنوان ظاهر',
                bodyAr: 'محتوى ظاهر',
                summaryEn: 'Visible summary',
                bodyEn: 'Visible body',
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            localeProvider.overrideWith(() => _English()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const CustomPageView(slug: 'details-empty'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Visible paragraph'), findsOneWidget);
      expect(find.text('Visible summary'), findsOneWidget);
      expect(find.text('ناقص'), findsNothing);
    });

    testWidgets('renders cleanly with zero overflow at 320, 400, and 1400 px x 200% text scale in AR RTL and EN LTR',
        (tester) async {
      final block = PageBlock.details(
        summaryAr: 'عنوان طويل للتفاصيل القابلة للطي للتحقق من عدم وجود أي تداخل نصي على الشاشات الصغيرة',
        bodyAr:
            'فقرة تفاصيل طويلة باللغة العربية تشمل عدة أسطر للتأكد من التفاف النص بشكل سليم على عرض ٣٢٠ بكسل.\nالسطر الثاني من التفاصيل.',
        summaryEn: 'Long collapsible details summary to verify wrapping across narrow and wide viewports',
        bodyEn: 'Detailed English explanation spanning multiple words and a second line.\nSecond paragraph line.',
      );
      for (final locale in const [Locale('ar'), Locale('en')]) {
        final expectedSummary = locale.languageCode == 'ar' ? block.details.summaryAr : block.details.summaryEn;
        final expectedBody = locale.languageCode == 'ar' ? block.details.bodyAr : block.details.bodyEn;
        for (final width in const [320.0, 400.0, 1400.0]) {
          tester.view.physicalSize = Size(width, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Builder(
                builder: (ctx) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: PageBlockView(
                        key: ValueKey('resp-${locale.languageCode}-$width'),
                        block: block,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${locale.languageCode} $width collapsed');
          await tester.tap(find.text(expectedSummary));
          await tester.pumpAndSettle();
          expect(find.text(expectedBody), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '${locale.languageCode} $width expanded');
        }
      }
    });
  });

  group('Phase 4 PR4B: admin details block editor', () {
    testWidgets(
      'DocEditor supports creating details block, editing AR/EN summary & body, dirty/discard reset, and exact encoded save',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'Edit page',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            data: const {'slug': 'details-page', 'titleAr': 'صفحة التفاصيل'},
            onSave: (d) async => saved = d,
          ),
        ));
        await tester.pumpAndSettle();

        final addBtn = find.text('Add block (0/20)');
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        final typeDropdown = find.byType(DropdownButtonFormField<String>).last;
        await tester.ensureVisible(typeDropdown);
        await tester.tap(typeDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text(adminStrings['opt_details']![1]).last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('detailsSummaryAr-0')), 'ملخص مبدئي');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

        // Discard resets dirty state cleanly.
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
        expect(find.byKey(const Key('detailsSummaryAr-0')), findsNothing);

        // Re-add a details block, fill AR + EN, and save.
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(DropdownButtonFormField<String>).last);
        await tester.tap(find.byType(DropdownButtonFormField<String>).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text(adminStrings['opt_details']![1]).last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('detailsSummaryAr-0')), 'شروط الاشتراك');
        await tester.enterText(find.byKey(const Key('detailsSummaryEn-0')), 'Registration terms');
        await tester.enterText(find.byKey(const Key('detailsBodyAr-0')), 'إحضار صورة البطاقة.');
        await tester.enterText(find.byKey(const Key('detailsBodyEn-0')), 'Bring a copy of your ID.');
        await tester.pumpAndSettle();

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        final blocks = (saved!['blocks'] as List).cast<String>();
        expect(blocks, hasLength(1));
        final expected = PageBlock.details(
          summaryAr: 'شروط الاشتراك',
          bodyAr: 'إحضار صورة البطاقة.',
          summaryEn: 'Registration terms',
          bodyEn: 'Bring a copy of your ID.',
        ).encode();
        expect(blocks.first, expected);
      },
    );

    testWidgets(
      'collapsed details block with empty summary auto-expands & focuses summary on save and banner tap (Arabic label)',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'Edit page',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            data: {
              'slug': 'details-err-summary',
              'titleAr': 'صفحة',
              'blocks': [
                const PageBlock(type: BlockTypes.paragraph, textAr: 'تمهيد').toMap(),
                PageBlock.details(summaryAr: '', bodyAr: 'محتوى موجود').toMap(),
              ],
            },
            onSave: (d) async => saved = d,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Row 1 starts collapsed.
        expect(find.byKey(const Key('detailsSummaryAr-1')), findsNothing);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, isNull);
        final summaryBanner = find.byKey(const Key('editor-error-summary'));
        expect(summaryBanner, findsOneWidget);
        expect(
          find.descendant(
            of: summaryBanner,
            matching: find.text('فقرة 2 (تفاصيل) — العنوان الظاهر (عربي)'),
          ),
          findsOneWidget,
        );

        // Save immediately auto-expanded row 1 and focused detailsSummaryAr-1.
        final summaryFieldFinder = find.byKey(const Key('detailsSummaryAr-1'));
        expect(summaryFieldFinder, findsOneWidget);
        expect(tester.widget<TextField>(summaryFieldFinder).focusNode?.hasFocus, isTrue);

        // Collapse row 1 again by expanding row 0, then tap the banner link -> re-expands & focuses.
        await tester.ensureVisible(find.textContaining('تمهيد').first);
        await tester.tap(find.textContaining('تمهيد').first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detailsSummaryAr-1')), findsNothing);

        final errorEntry = find.descendant(of: summaryBanner, matching: find.byType(InkWell)).first;
        await tester.ensureVisible(errorEntry);
        await tester.tap(errorEntry);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detailsSummaryAr-1')), findsOneWidget);
        expect(tester.widget<TextField>(find.byKey(const Key('detailsSummaryAr-1'))).focusNode?.hasFocus, isTrue);
      },
    );

    testWidgets(
      'collapsed details block with empty body auto-expands & focuses body on save and banner tap, and fixing unblocks save',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'Edit page',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            data: {
              'slug': 'details-err-body',
              'titleAr': 'صفحة',
              'blocks': [
                const PageBlock(type: BlockTypes.paragraph, textAr: 'تمهيد').toMap(),
                PageBlock.details(summaryAr: 'ملخص موجود', bodyAr: '').toMap(),
              ],
            },
            onSave: (d) async => saved = d,
          ),
        ));
        await tester.pumpAndSettle();

        // Row 1 starts collapsed: body input not yet visible.
        expect(find.byKey(const Key('detailsBodyAr-1')), findsNothing);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(saved, isNull);
        final summary = find.byKey(const Key('editor-error-summary'));
        expect(summary, findsOneWidget);
        expect(
          find.descendant(
            of: summary,
            matching: find.text('Block 2 (Details) — Details (Arabic)'),
          ),
          findsOneWidget,
        );

        // Save immediately auto-expanded row 1 and focused exact offending field (detailsBodyAr-1).
        final bodyFieldFinder = find.byKey(const Key('detailsBodyAr-1'));
        expect(bodyFieldFinder, findsOneWidget);
        expect(tester.widget<TextField>(bodyFieldFinder).focusNode?.hasFocus, isTrue);

        // Collapse row 1 again by expanding row 0, then tap the banner link -> re-expands & focuses.
        await tester.ensureVisible(find.textContaining('تمهيد').first);
        await tester.tap(find.textContaining('تمهيد').first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detailsBodyAr-1')), findsNothing);

        final errorEntry = find.descendant(of: summary, matching: find.byType(InkWell)).first;
        await tester.ensureVisible(errorEntry);
        await tester.tap(errorEntry);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detailsBodyAr-1')), findsOneWidget);
        expect(tester.widget<TextField>(find.byKey(const Key('detailsBodyAr-1'))).focusNode?.hasFocus, isTrue);

        await tester.enterText(find.byKey(const Key('detailsBodyAr-1')), 'نص التفاصيل بعد الإصلاح');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-error-summary')), findsNothing);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(saved, isNotNull);
        final parsed = PageBlock.fromStored((saved!['blocks'] as List)[1])!;
        expect(parsed.details.bodyAr, 'نص التفاصيل بعد الإصلاح');
      },
    );

    testWidgets(
      'englishEnabled: false hides EN inputs and preserves stored initialSummaryEn/initialBodyEn on save',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(_admin(
          DocEditor(
            title: 'Edit page',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            englishEnabled: false,
            data: {
              'slug': 'details-ar-only',
              'titleAr': 'صفحة',
              'titleEn': 'Page',
              'blocks': [
                PageBlock.details(
                  summaryAr: 'ملخص قديم',
                  bodyAr: 'نص قديم',
                  summaryEn: 'Stored EN summary',
                  bodyEn: 'Stored EN body',
                ).toMap(),
              ],
            },
            onSave: (d) async => saved = d,
          ),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('detailsSummaryAr-0')), findsOneWidget);
        expect(find.byKey(const Key('detailsBodyAr-0')), findsOneWidget);
        expect(find.byKey(const Key('detailsSummaryEn-0')), findsNothing);
        expect(find.byKey(const Key('detailsBodyEn-0')), findsNothing);

        await tester.enterText(find.byKey(const Key('detailsSummaryAr-0')), 'ملخص محدث');
        await tester.enterText(find.byKey(const Key('detailsBodyAr-0')), 'نص محدث');
        await tester.pumpAndSettle();

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        final parsed = PageBlock.fromStored((saved!['blocks'] as List).first)!;
        expect(parsed.details.summaryAr, 'ملخص محدث');
        expect(parsed.details.bodyAr, 'نص محدث');
        expect(parsed.details.summaryEn, 'Stored EN summary');
        expect(parsed.details.bodyEn, 'Stored EN body');
      },
    );

    testWidgets(
      'PagePreviewScreen renders unsaved details block edits collapsed->expanded and preserves dirty state with 0 saves',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var saves = 0;
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: DocEditor(
                title: 'Edit page',
                fields: pagesDef.fields,
                def: pagesDef,
                data: {
                  'slug': 'details-preview',
                  'titleAr': 'معاينة',
                  'titleEn': 'Preview',
                  'blocks': [
                    PageBlock.details(
                      summaryAr: 'ملخص المعاينة',
                      bodyAr: 'تفاصيل المعاينة بالعربية',
                      summaryEn: 'Preview summary',
                      bodyEn: 'Preview body in English',
                    ).toMap(),
                  ],
                },
                onSave: (_) async => saves++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('detailsSummaryEn-0')), 'Updated preview summary');
        await tester.enterText(find.byKey(const Key('detailsBodyEn-0')), 'Updated preview body');
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
        await tester.tap(find.byKey(const Key('editor-preview-top')));
        await tester.pumpAndSettle();

        expect(find.byType(PagePreviewScreen), findsOneWidget);
        expect(find.text('Updated preview summary'), findsOneWidget);
        expect(find.text('Updated preview body'), findsNothing);
        await tester.tap(find.text('Updated preview summary'));
        await tester.pumpAndSettle();
        expect(find.text('Updated preview body'), findsOneWidget);
        expect(saves, 0);

        Navigator.of(tester.element(find.byType(PagePreviewScreen))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
        expect(saves, 0);
      },
    );

    testWidgets(
      'Duplicate preserves details blocks in buildDuplicatePageDefaults and CollectionListScreen unsaved draft',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final encodedDetails = PageBlock.details(
          summaryAr: 'سؤال مكرر',
          bodyAr: 'إجابة مكررة',
          summaryEn: 'Duplicated question',
          bodyEn: 'Duplicated answer',
        ).encode();
        final dup = buildDuplicatePageDefaults(
          {
            'slug': 'faq-orig',
            'titleAr': 'الأسئلة',
            'titleEn': 'FAQ',
            'blocks': [encodedDetails],
          },
          takenSlugs: {'faq-orig'},
        );
        expect(dup.defaults['blocks'], [encodedDetails]);

        final backend = _Backend(
          lists: {
            'pages': [
              AdminDoc('p1', {
                'slug': 'faq-orig',
                'titleAr': 'الأسئلة',
                'titleEn': 'FAQ',
                'blocks': [encodedDetails],
              }),
            ],
          },
        );
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(
          ProviderScope(
            child: _admin(
              CollectionListScreen(repo: backend, def: pagesDef),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dupBtn = find.byKey(const ValueKey('duplicate-p1'));
        await tester.ensureVisible(dupBtn);
        await tester.tap(dupBtn);
        await tester.pumpAndSettle();
        expect(find.byType(DocEditor), findsOneWidget);
        expect(find.byKey(const Key('detailsSummaryAr-0')), findsOneWidget);
        expect(find.text('سؤال مكرر'), findsOneWidget);
        expect(find.text('Duplicated question'), findsOneWidget);
        expect(backend.saves, isEmpty);
      },
    );

    testWidgets(
      'DetailsBlockEditor in DocEditor renders at 320 px x 200% text scale in AR RTL and EN LTR with zero overflow',
      (tester) async {
        registerAdminStrings();
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = const Size(320, 1800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Builder(
                builder: (ctx) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: Scaffold(
                    body: DocEditor(
                      key: ValueKey('doc-320-${locale.languageCode}'),
                      title: 'Edit',
                      fields: pagesDef.fields,
                      def: pagesDef,
                      popOnSave: false,
                      data: {
                        'slug': 'details-320',
                        'titleAr': 'صفحة',
                        'blocks': [
                          PageBlock.details(
                            summaryAr: 'ملخص',
                            bodyAr: 'تفاصيل',
                            summaryEn: 'Summary',
                            bodyEn: 'Body',
                          ).toMap(),
                        ],
                      },
                      onSave: (_) async {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('detailsSummaryAr-0')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '${locale.languageCode} 320px x 200%');
        }
      },
    );

    testWidgets(
      'P5D-1: collapsed and expanded block rows support moveUp, moveDown, and remove with correct expanded tracking',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
        await tester.pumpWidget(
          _admin(
            DocEditor(
              title: 'Edit',
              fields: pagesDef.fields,
              def: pagesDef,
              popOnSave: false,
              data: {
                'slug': 'reorder-test',
                'titleAr': 'صفحة ترتيب',
                'blocks': const [
                  {'type': BlockTypes.heading, 'textAr': 'عنوان أول', 'textEn': 'H1'},
                  {'type': BlockTypes.paragraph, 'textAr': 'فقرة ثانية', 'textEn': 'P2'},
                  {'type': BlockTypes.paragraph, 'textAr': 'فقرة ثالثة', 'textEn': 'P3'},
                ],
              },
              onSave: (data) async => saved = data,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final blocksBox = find
            .ancestor(of: find.byIcon(Icons.arrow_upward).first, matching: find.byType(InputDecorator))
            .first;

        // Initially row 0 is expanded; rows 1 and 2 are collapsed.
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_more)), findsNWidgets(2));
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_less)), findsOneWidget);

        // Move collapsed row 2 (P3) up -> swaps with collapsed row 1 (P2); row 0 stays expanded.
        final moveUpAll = find.descendant(of: blocksBox, matching: find.byIcon(Icons.arrow_upward));
        expect(moveUpAll, findsNWidgets(3));
        await tester.ensureVisible(moveUpAll.at(2));
        await tester.tap(moveUpAll.at(2));
        await tester.pumpAndSettle();

        // Move expanded row 0 (H1) down -> swaps with row 1 (P3) and follows expansion to index 1.
        final moveDownAll = find.descendant(of: blocksBox, matching: find.byIcon(Icons.arrow_downward));
        await tester.ensureVisible(moveDownAll.at(0));
        await tester.tap(moveDownAll.at(0));
        await tester.pumpAndSettle();
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_more)), findsNWidgets(2));
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_less)), findsOneWidget);

        // Move collapsed row 0 (P3) down onto expanded row 1 (H1) -> expanded tracks to index 0; P3 moves to index 1.
        await tester.ensureVisible(find.descendant(of: blocksBox, matching: find.byIcon(Icons.arrow_downward)).at(0));
        await tester.tap(find.descendant(of: blocksBox, matching: find.byIcon(Icons.arrow_downward)).at(0));
        await tester.pumpAndSettle();
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_less)), findsOneWidget);

        // Move expanded row 0 (H1) back down -> order is [P3 (idx 0, collapsed), H1 (idx 1, expanded), P2 (idx 2, collapsed)].
        await tester.ensureVisible(find.descendant(of: blocksBox, matching: find.byIcon(Icons.arrow_downward)).at(0));
        await tester.tap(find.descendant(of: blocksBox, matching: find.byIcon(Icons.arrow_downward)).at(0));
        await tester.pumpAndSettle();

        // Remove collapsed row 0 (P3) before expanded row 1 (H1) -> expanded decrements from 1 to 0.
        final deletes3 = find.descendant(of: blocksBox, matching: find.byIcon(Icons.delete_outline));
        expect(deletes3, findsNWidgets(3));
        await tester.ensureVisible(deletes3.at(0));
        await tester.tap(deletes3.at(0));
        await tester.pumpAndSettle();
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_less)), findsOneWidget);
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_more)), findsOneWidget);

        // Order is now [H1 (idx 0, expanded), P2 (idx 1, collapsed)]. Remove expanded row 0 (H1) -> collapsed row P2 stays collapsed.
        final deletes2 = find.descendant(of: blocksBox, matching: find.byIcon(Icons.delete_outline));
        expect(deletes2, findsNWidgets(2));
        await tester.ensureVisible(deletes2.at(0));
        await tester.tap(deletes2.at(0));
        await tester.pumpAndSettle();

        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_more)), findsOneWidget);
        expect(find.descendant(of: blocksBox, matching: find.byIcon(Icons.expand_less)), findsNothing);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        final blocks = (saved!['blocks'] as List).map((b) => PageBlock.fromStored(b)?.textAr).toList();
        expect(blocks, ['فقرة ثانية']);
      },
    );
  });

  group('#152: custom page internal links, tappable cards, and 404 vs unavailable', () {
    test('isPageBlockVisible hides disabled/missing/hidden internal links and keeps external links', () {
      const fAllOn = FeatureSettings.defaults;
      final fScheduleOff = FeatureSettings.fromMap({
        'sections': {Sections.schedule: false},
      });
      final pages = publicPages(_pages);
      final cats = publicCategories(_cats);

      expect(isInternalAppLink('/mass-schedule'), isTrue);
      expect(isInternalAppLink(' //evil.com '), isFalse);
      expect(isInternalAppLink('https://example.org'), isFalse);

      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.button, textEn: 'Mass', url: '/mass-schedule'),
          features: fAllOn,
          pages: pages,
          categories: cats,
        ),
        isTrue,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.button, textEn: 'Mass', url: '/mass-schedule'),
          features: fScheduleOff,
          pages: pages,
          categories: cats,
        ),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.link, textEn: 'Draft', url: '/page/draft?lang=en#top'),
          features: fAllOn,
          pages: pages,
          categories: cats,
        ),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.button, textEn: 'Missing page', url: '/page/missing'),
          features: fAllOn,
          pages: pages,
          categories: cats,
        ),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.link, textEn: 'Hidden sec', url: '/section/hidden-cat'),
          features: fAllOn,
          pages: pages,
          categories: cats,
        ),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.button, textEn: 'Youth', url: '/section/youth-trips/'),
          features: fAllOn,
          pages: pages,
          categories: cats,
        ),
        isTrue,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.link, textEn: 'External', url: 'https://example.org'),
          features: fScheduleOff,
          pages: pages,
          categories: cats,
        ),
        isTrue,
      );
    });

    testWidgets('CustomPageView hides button/link blocks whose internal target is disabled, hidden, or missing',
        (tester) async {
      final linkPage = const CustomPage(
        id: 'p-links',
        slug: 'links-check',
        titleAr: 'صفحة روابط',
        titleEn: 'Links check',
        blocks: [
          PageBlock(type: BlockTypes.button, textEn: 'Open schedule', url: '/mass-schedule'),
          PageBlock(type: BlockTypes.link, textEn: 'Open contact', url: '/contact'),
          PageBlock(type: BlockTypes.button, textEn: 'Hidden page', url: '/page/draft'),
          PageBlock(type: BlockTypes.link, textEn: 'Missing page', url: '/page/unknown'),
          PageBlock(type: BlockTypes.button, textEn: 'Hidden section', url: '/section/hidden-cat'),
          PageBlock(type: BlockTypes.link, textEn: 'Visible section', url: '/section/youth-trips'),
          PageBlock(type: BlockTypes.link, textEn: 'External link', url: 'https://example.org'),
        ],
      );
      final repo = _ControlledPagesRepo(
        Stream.value([..._pages, linkPage]),
        entries: _entries,
        cats: _cats,
      );
      // With schedule off, /mass-schedule is hidden, while /contact, /section/youth-trips, and external stay.
      final repoWithScheduleOff = _ControlledPagesRepoWithSections(
        Stream.value([..._pages, linkPage]),
        entries: _entries,
        cats: _cats,
        sections: const {Sections.schedule: false},
      );
      await _pump(tester, '/page/links-check', repo: repoWithScheduleOff);
      expect(find.text('Open schedule'), findsNothing);
      expect(find.text('Hidden page'), findsNothing);
      expect(find.text('Missing page'), findsNothing);
      expect(find.text('Hidden section'), findsNothing);
      expect(find.text('Open contact'), findsOneWidget);
      expect(find.text('Visible section'), findsOneWidget);
      expect(find.text('External link'), findsOneWidget);
      expect(repo.pages, isNotNull); // keep _ControlledPagesRepo exercised
    });

    testWidgets('CustomPageCard is tappable across the whole card (including cover), keeps semantics, and uses RTL-aware arrow_forward_rounded',
        (tester) async {
      const linkedPage = CustomPage(
        id: 'p-card',
        slug: 'card-target',
        titleAr: 'صفحة البطاقة',
        titleEn: 'Card Target Page',
        subtitleAr: 'وصف فرعي',
        subtitleEn: 'Card subtitle',
        image: MediaImage.url('https://example.com/card.webp'),
        placement: PagePlacements.section,
        categoryId: 'k1',
      );
      final repo = _ControlledPagesRepo(
        Stream.value([..._pages, linkedPage]),
        entries: _entries,
        cats: _cats,
      );
      final semHandle = tester.ensureSemantics();
      try {
        final (router, _) = await _pump(tester, '/section/youth-trips', repo: repo);
        final cardFinder = find.byKey(const Key('sectionPage-card-target'));
        expect(cardFinder, findsOneWidget);

        // Uses in-app RTL-aware arrow_forward_rounded, not open_in_new_rounded.
        expect(
          find.descendant(of: cardFinder, matching: find.byIcon(Icons.arrow_forward_rounded)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: cardFinder, matching: find.byIcon(Icons.open_in_new_rounded)),
          findsNothing,
        );
        expect(Icons.arrow_forward_rounded.matchTextDirection, isTrue);

        // Cover does NOT hijack tap to zoom.
        expect(find.descendant(of: cardFinder, matching: find.byKey(const Key('itemImageTap'))), findsNothing);

        // Semantics label on the action chip is preserved.
        expect(find.bySemanticsLabel('Learn more — Card Target Page'), findsOneWidget);

        // Tapping the card title/body navigates to the custom page.
        await tester.tap(find.descendant(of: cardFinder, matching: find.text('Card subtitle')));
        await tester.pumpAndSettle();
        expect(router.routerDelegate.currentConfiguration.uri.path, '/page/card-target');

        // Navigate back to the section and tap the cover image directly -> still navigates to the custom page.
        router.go('/section/youth-trips');
        await tester.pumpAndSettle();
        final coverFinder = find.descendant(
          of: find.byKey(const Key('sectionPage-card-target')),
          matching: find.byKey(const Key('cardCover')),
        );
        expect(coverFinder, findsOneWidget);
        await tester.tap(coverFinder);
        await tester.pumpAndSettle();
        expect(router.routerDelegate.currentConfiguration.uri.path, '/page/card-target');
      } finally {
        semHandle.dispose();
      }
    });

    testWidgets('missing or hidden slug shows ContentUnavailable after load, unknown route shows NotFoundPage, section off shows SectionUnavailable',
        (tester) async {
      final (router, _) = await _pump(tester, '/page/does-not-exist');
      expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);
      expect(find.text('This page is not available'), findsOneWidget);

      router.go('/page/draft');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);

      router.go('/section/does-not-exist');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('categoryUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);

      router.go('/section/hidden-cat');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('categoryUnavailable')), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);

      router.go('/no-such-route');
      await tester.pumpAndSettle();
      expect(find.byType(NotFoundPage), findsOneWidget);
      expect(find.text('Page not found'), findsOneWidget);

      // Arabic RTL copy check for missing page/category vs unknown route.
      final (arRouter, _) = await _pump(tester, '/page/does-not-exist', locale: const Locale('ar'));
      expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
      expect(find.text('هذه الصفحة غير متاحة حاليًا'), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);

      arRouter.go('/section/does-not-exist');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('categoryUnavailable')), findsOneWidget);
      expect(find.text('هذه الصفحة غير متاحة حاليًا'), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);

      arRouter.go('/no-such-route');
      await tester.pumpAndSettle();
      expect(find.byType(NotFoundPage), findsOneWidget);
      expect(find.text('الصفحة غير موجودة'), findsOneWidget);

      // Switched-off section keeps SectionUnavailable even for existing pages.
      await _pump(
        tester,
        '/page/donate',
        repo: _Repo({Sections.customPages: false}),
      );
      expect(find.byType(SectionUnavailable), findsOneWidget);
      expect(find.byType(NotFoundPage), findsNothing);
    });

    testWidgets('share button appears on custom pages and copies canonical URL with title semantic label',
        (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await _pump(tester, '/page/donate', size: const Size(320, 1200), locale: const Locale('en'));
      final pageShare = find.byKey(const Key('pageShare'));
      expect(pageShare, findsOneWidget);
      expect(find.bySemanticsLabel('Share link — Building donations'), findsOneWidget);
      await tester.ensureVisible(pageShare);
      await tester.tap(pageShare);
      await tester.pump();
      expect(copied, ['$kCanonicalOrigin/page/donate?lang=en']);
      expect(find.text('Link copied'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pump(tester, '/page/does-not-exist');
      expect(find.byKey(const Key('pageShare')), findsNothing);
    });

    testWidgets('share button appears on custom sections and copies canonical URL with title semantic label',
        (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await _pump(tester, '/section/youth-trips', size: const Size(320, 1200), locale: const Locale('ar'));
      final categoryShare = find.byKey(const Key('categoryShare'));
      expect(categoryShare, findsOneWidget);
      expect(find.bySemanticsLabel('مشاركة الرابط — رحلات الشباب'), findsOneWidget);
      await tester.ensureVisible(categoryShare);
      await tester.tap(categoryShare);
      await tester.pump();
      expect(copied, ['$kCanonicalOrigin/section/youth-trips']);
      expect(find.text('تم نسخ الرابط'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pump(tester, '/section/does-not-exist');
      expect(find.byKey(const Key('categoryShare')), findsNothing);
    });
  });

  group('CustomContentIndex', () {
    test('builds public pages, grouped entries, non-empty categories, and O(1) slug sets in one pass', () {
      final now = DateTime.utc(2026, 12, 5, 10, 0);
      final categories = [
        const CustomCategory(id: 'c2', slug: 'sec-b', nameAr: 'ب', order: 2),
        const CustomCategory(id: 'c1', slug: 'sec-a', nameAr: 'أ', order: 1),
        const CustomCategory(id: 'c-dup', slug: 'sec-a', nameAr: 'مكرر', order: 3),
        const CustomCategory(id: 'c-empty', slug: 'sec-empty', nameAr: 'فارغ', order: 0),
        const CustomCategory(id: 'c-hidden', slug: 'sec-hidden', nameAr: 'مخفي', visible: false),
      ];
      final entries = [
        CategoryEntry(id: 'e2', categoryId: 'c1', titleAr: 'ثاني', order: 2),
        CategoryEntry(id: 'e1', categoryId: 'c1', titleAr: 'أول', order: 1),
        CategoryEntry(id: 'e-tie', categoryId: 'c1', titleAr: 'أول مكرر', order: 1),
        CategoryEntry(id: 'e-hidden', categoryId: 'c-empty', titleAr: 'مخفي', visible: false),
        CategoryEntry(id: 'e-future', categoryId: 'c-empty', titleAr: 'مستقبلي', startsAt: DateTime.utc(2026, 12, 6)),
      ];
      final pages = [
        CustomPage(
          id: 'p-sec',
          slug: 'sec-page',
          titleAr: 'صفحة قسم',
          placement: PagePlacements.section,
          categoryId: 'c2',
          order: 2,
        ),
        CustomPage(
          id: 'p-link',
          slug: 'link-page',
          titleAr: 'صفحة رابط',
          placement: PagePlacements.link,
          order: 1,
        ),
        CustomPage(
          id: 'p-expired',
          slug: 'expired-page',
          titleAr: 'منتهية',
          placement: PagePlacements.section,
          categoryId: 'c-empty',
          endsAt: DateTime.utc(2026, 12, 4),
        ),
      ];

      final index = CustomContentIndex.build(
        categories: categories,
        entries: entries,
        pages: pages,
        now: now,
      );

      expect(index.pages.map((p) => p.id).toList(), publicPages(pages, now: now).map((p) => p.id).toList());
      expect(index.publicPageSlugs, {'link-page', 'sec-page'});
      expect(
        index.nonEmptyCategories.map((c) => c.id).toList(),
        publicNonEmptyCategories(categories, entries, pages, now: now).map((c) => c.id).toList(),
      );
      expect(index.nonEmptyCategories.map((c) => c.id).toList(), ['c1', 'c2']);
      expect(index.publicCategorySlugs, {'sec-a', 'sec-b'});
      expect(index.entriesFor('c1').map((e) => e.id).toList(), ['e1', 'e-tie', 'e2']);
      expect(index.entriesFor('c2'), isEmpty);
      expect(index.sectionPagesFor('c2').map((p) => p.id).toList(), ['p-sec']);
      expect(index.hasContent('c1'), isTrue);
      expect(index.hasContent('c2'), isTrue);
      expect(index.hasContent('c-empty'), isFalse);

      // O(1) slug-set lookups in isPageBlockVisible match Iterable lookups.
      final f = FeatureSettings.defaults;
      for (final url in const [
        '/page/link-page',
        '/page/expired-page',
        '/page/missing',
        '/section/sec-a',
        '/section/sec-empty',
        '/section/missing',
        'https://example.com',
      ]) {
        final block = PageBlock(type: BlockTypes.link, textAr: 'رابط', url: url);
        expect(
          isPageBlockVisible(
            block,
            features: f,
            pageSlugs: index.publicPageSlugs,
            categorySlugs: index.publicCategorySlugs,
          ),
          isPageBlockVisible(
            block,
            features: f,
            pages: index.pages,
            categories: index.nonEmptyCategories,
          ),
          reason: 'url=$url',
        );
      }
    });
  });

  group('Admin CollectionListScreen(categories) customPages gating', () {
    testWidgets('_chooseAddInSection disables addFullPage when Sections.customPages is off and enables it when on',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final cats = [
        AdminDoc('cat-1', {
          'nameAr': 'قسم الشباب',
          'nameEn': 'Youth section',
          'slug': 'youth-section',
          'order': 1,
          'visible': true,
        }),
      ];

      // 1) customPages OFF (Arabic)
      final offBackend = _Backend(
        lists: {'categories': cats, 'entries': const [], 'pages': const []},
        docs: {
          'settings/features': {
            'sections': {Sections.customPages: false},
          },
        },
      );
      await tester.pumpWidget(
        _admin(CollectionListScreen(repo: offBackend, def: collectionById('categories')!), locale: const Locale('ar')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('addEntryIn-cat-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addSectionChoiceDialog-cat-1')), findsOneWidget);

      final addPageOpt = tester.widget<SimpleDialogOption>(find.byKey(const ValueKey('addFullPage-cat-1')));
      expect(addPageOpt.onPressed, isNull);
      expect(find.text('قسم الصفحات المخصصة متوقف حاليًا — فعّله من إعدادات الأقسام لإضافة صفحات كاملة'), findsOneWidget);

      // Tapping disabled addFullPage does not close dialog or open editor.
      await tester.tap(find.byKey(const ValueKey('addFullPage-cat-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addSectionChoiceDialog-cat-1')), findsOneWidget);
      expect(find.byType(DocEditor), findsNothing);

      // addQuickCard remains active and opens entries editor with categoryId.
      await tester.tap(find.byKey(const ValueKey('addQuickCard-cat-1')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      expect(tester.state<DocEditorState>(find.byType(DocEditor)).collect()['categoryId'], 'cat-1');

      // 2) customPages ON (English)
      final onBackend = _Backend(
        lists: {'categories': cats, 'entries': const [], 'pages': const []},
        docs: {
          'settings/features': {
            'sections': {Sections.customPages: true},
          },
        },
      );
      await tester.pumpWidget(
        KeyedSubtree(
          key: const ValueKey('custom-pages-on-dialog'),
          child: _admin(
            CollectionListScreen(repo: onBackend, def: collectionById('categories')!),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('addEntryIn-cat-1')));
      await tester.pumpAndSettle();
      final enabledOpt = tester.widget<SimpleDialogOption>(find.byKey(const ValueKey('addFullPage-cat-1')));
      expect(enabledOpt.onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('addFullPage-cat-1')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      final pageCollect = tester.state<DocEditorState>(find.byType(DocEditor)).collect();
      expect(pageCollect['placement'], PagePlacements.section);
      expect(pageCollect['categoryId'], 'cat-1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('_chooseAddInSection blocks opening editor if Sections.customPages is disabled while dialog is open',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _LiveFeaturesBackend(
        initialFeaturesDoc: {
          'sections': {Sections.customPages: true},
        },
        lists: {
          'categories': [
            AdminDoc('cat-1', {
              'nameAr': 'قسم الشباب',
              'nameEn': 'Youth section',
              'slug': 'youth-section',
              'order': 1,
              'visible': true,
            }),
          ],
          'entries': const [],
          'pages': const [],
        },
      );
      addTearDown(b.dispose);

      await tester.pumpWidget(
        _admin(CollectionListScreen(repo: b, def: collectionById('categories')!), locale: const Locale('en')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('addEntryIn-cat-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addSectionChoiceDialog-cat-1')), findsOneWidget);
      final opt = tester.widget<SimpleDialogOption>(find.byKey(const ValueKey('addFullPage-cat-1')));
      expect(opt.onPressed, isNotNull);

      // Disable customPages while the dialog is open.
      b.emitFeatures({
        'sections': {Sections.customPages: false},
      });
      await tester.pump();

      // Selecting the existing full-page option closes the dialog without opening the editor.
      await tester.tap(find.byKey(const ValueKey('addFullPage-cat-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addSectionChoiceDialog-cat-1')), findsNothing);
      expect(find.byType(DocEditor), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('full-page creation stays disabled until first settings/features snapshot arrives and on stream error',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _LiveFeaturesBackend(
        emitInitial: false,
        lists: {
          'categories': [
            AdminDoc('cat-1', {
              'nameAr': 'قسم الشباب',
              'nameEn': 'Youth section',
              'slug': 'youth-section',
              'order': 1,
              'visible': true,
            }),
          ],
          'entries': const [],
          'pages': [
            AdminDoc('p-builtin', {
              'categoryId': BuiltInSections.activities,
              'titleAr': 'صفحة نشاط',
              'titleEn': 'Activity page',
              'slug': 'activity-page',
              'placement': PagePlacements.section,
              'visible': true,
            }),
          ],
        },
      );
      addTearDown(b.dispose);

      await tester.pumpWidget(
        _admin(CollectionListScreen(repo: b, def: collectionById('categories')!), locale: const Locale('en')),
      );
      await tester.pumpAndSettle();

      // Before first snapshot: built-in tile is rendered, addPageIn is hidden, and dialog's addFullPage is disabled.
      expect(find.byKey(const ValueKey(BuiltInSections.activities)), findsOneWidget);
      expect(find.byKey(const ValueKey('addPageIn-${BuiltInSections.activities}')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('addEntryIn-cat-1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SimpleDialogOption>(find.byKey(const ValueKey('addFullPage-cat-1'))).onPressed,
        isNull,
      );
      Navigator.of(tester.element(find.byKey(const ValueKey('addSectionChoiceDialog-cat-1')))).pop();
      await tester.pumpAndSettle();

      // Stream error keeps full-page creation safely disabled.
      b.emitFeaturesError(StateError('features unavailable'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addPageIn-${BuiltInSections.activities}')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('addEntryIn-cat-1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SimpleDialogOption>(find.byKey(const ValueKey('addFullPage-cat-1'))).onPressed,
        isNull,
      );
      Navigator.of(tester.element(find.byKey(const ValueKey('addSectionChoiceDialog-cat-1')))).pop();
      await tester.pumpAndSettle();

      // First real snapshot (even null/default where customPages defaults to true) enables both controls.
      b.emitFeatures(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addPageIn-${BuiltInSections.activities}')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('addEntryIn-cat-1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SimpleDialogOption>(find.byKey(const ValueKey('addFullPage-cat-1'))).onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'emptyHiddenFromVisitors, _sectionPageRow customPagesOffTag, and _builtInCategoryTile addPageIn react live to Sections.customPages',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final b = _LiveFeaturesBackend(
        initialFeaturesDoc: {
          'sections': {Sections.customPages: false},
        },
        lists: {
          'categories': [
            AdminDoc('cat-page-only', {
              'nameAr': 'قسم صفحات فقط',
              'nameEn': 'Page-only section',
              'slug': 'page-only',
              'order': 1,
              'visible': true,
            }),
            AdminDoc('cat-mixed', {
              'nameAr': 'قسم مختلط',
              'nameEn': 'Mixed section',
              'slug': 'mixed-section',
              'order': 2,
              'visible': true,
            }),
          ],
          'entries': [
            AdminDoc('e-mixed', {
              'categoryId': 'cat-mixed',
              'titleAr': 'بطاقة سريعة',
              'titleEn': 'Quick card',
              'visible': true,
            }),
          ],
          'pages': [
            AdminDoc('p-live', {
              'categoryId': 'cat-page-only',
              'titleAr': 'صفحة ظاهرة',
              'titleEn': 'Visible page',
              'slug': 'visible-page',
              'placement': PagePlacements.section,
              'visible': true,
            }),
            AdminDoc('p-hidden', {
              'categoryId': 'cat-page-only',
              'titleAr': 'صفحة مخفية',
              'titleEn': 'Hidden page',
              'slug': 'hidden-page',
              'placement': PagePlacements.section,
              'visible': false,
            }),
            AdminDoc('p-mixed', {
              'categoryId': 'cat-mixed',
              'titleAr': 'صفحة مختلطة',
              'titleEn': 'Mixed page',
              'slug': 'mixed-page',
              'placement': PagePlacements.section,
              'visible': true,
            }),
            AdminDoc('p-builtin', {
              'categoryId': BuiltInSections.activities,
              'titleAr': 'صفحة نشاط',
              'titleEn': 'Activity page',
              'slug': 'activity-page',
              'placement': PagePlacements.section,
              'visible': true,
            }),
          ],
        },
      );
      addTearDown(b.dispose);

      await tester.pumpWidget(
        _admin(CollectionListScreen(repo: b, def: collectionById('categories')!), locale: const Locale('ar')),
      );
      await tester.pumpAndSettle();

      // Page-only category is empty/hidden from visitors when customPages is off.
      final pageOnlyCard = find.byKey(const ValueKey('cat-page-only'));
      expect(find.descendant(of: pageOnlyCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsOneWidget);

      // Mixed category (has a visible quick-card entry) stays non-empty.
      final mixedCard = find.byKey(const ValueKey('cat-mixed'));
      expect(find.descendant(of: mixedCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsNothing);

      // Visible section page row shows customPagesOffTag (not visibleTag) and muted title color.
      final liveRow = find.byKey(const Key('sectionPageRow-p-live'));
      expect(find.descendant(of: liveRow, matching: find.text('الصفحات المخصصة متوقفة')), findsOneWidget);
      expect(find.descendant(of: liveRow, matching: find.text('ظاهر')), findsNothing);

      // Individually hidden section page shows hidden + customPagesOffTag (not visibleTag) and keeps toggle.
      final hiddenRow = find.byKey(const Key('sectionPageRow-p-hidden'));
      expect(find.descendant(of: hiddenRow, matching: find.text('مخفي')), findsOneWidget);
      expect(find.descendant(of: hiddenRow, matching: find.text('الصفحات المخصصة متوقفة')), findsOneWidget);
      expect(find.descendant(of: hiddenRow, matching: find.text('ظاهر')), findsNothing);
      expect(find.byKey(const ValueKey('visibilitySectionPage-p-hidden')), findsOneWidget);

      // Built-in section omits addPageIn and addEntryIn when customPages is off.
      expect(find.byKey(const ValueKey('addPageIn-${BuiltInSections.activities}')), findsNothing);
      expect(find.byKey(const ValueKey('addEntryIn-${BuiltInSections.activities}')), findsNothing);

      // Per-page visibility toggle still works while customPages is off.
      await tester.tap(find.byKey(const ValueKey('visibilitySectionPage-p-hidden')));
      await tester.pumpAndSettle();
      expect(b.updates.last.$1, 'pages');
      expect(b.updates.last.$2, 'p-hidden');
      expect(b.updates.last.$3, {'visible': true});

      // Tapping section page row still opens DocEditor while customPages is off.
      await tester.tap(liveRow);
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Live update: enable Sections.customPages -> badges, emptyCatIds, and addPageIn flip immediately.
      b.emitFeatures({
        'sections': {Sections.customPages: true},
      });
      await tester.pumpAndSettle();

      expect(find.descendant(of: pageOnlyCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsNothing);
      expect(find.descendant(of: liveRow, matching: find.text('ظاهر')), findsOneWidget);
      expect(find.descendant(of: liveRow, matching: find.text('الصفحات المخصصة متوقفة')), findsNothing);

      final addPageBtn = find.byKey(const ValueKey('addPageIn-${BuiltInSections.activities}'));
      expect(addPageBtn, findsOneWidget);
      expect(find.byKey(const ValueKey('addEntryIn-${BuiltInSections.activities}')), findsNothing);

      await tester.ensureVisible(addPageBtn);
      await tester.tap(addPageBtn);
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      final builtInPageCollect = tester.state<DocEditorState>(find.byType(DocEditor)).collect();
      expect(builtInPageCollect['placement'], PagePlacements.section);
      expect(builtInPageCollect['categoryId'], BuiltInSections.activities);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'customPages gating UI fits 320/400/1400 px in RTL (ar) and LTR (en) at 200% text scale with >=48x48 tap targets',
        (tester) async {
      addTearDown(tester.view.reset);

      final lists = {
        'categories': [
          AdminDoc('cat-1', {
            'nameAr': 'قسم الأنشطة الخاصة',
            'nameEn': 'Special activities',
            'slug': 'special-activities',
            'order': 1,
            'visible': true,
          }),
        ],
        'entries': const <AdminDoc>[],
        'pages': [
          AdminDoc('p-cat', {
            'categoryId': 'cat-1',
            'titleAr': 'صفحة القسم',
            'titleEn': 'Section page',
            'slug': 'section-page',
            'placement': PagePlacements.section,
            'visible': true,
          }),
          AdminDoc('p-builtin', {
            'categoryId': BuiltInSections.activities,
            'titleAr': 'دليل الكورال',
            'titleEn': 'Choir guide',
            'slug': 'choir-guide',
            'placement': PagePlacements.section,
            'visible': true,
          }),
        ],
      };

      for (final locale in [const Locale('ar'), const Locale('en')]) {
        for (final size in [const Size(320, 800), const Size(400, 900), const Size(1400, 900)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;

          // 1) customPages ON: verify addPageIn-<id> tap target >= 48x48 and no overflow at 200% scale.
          final onBackend = _Backend(
            lists: lists,
            docs: {
              'settings/features': {
                'sections': {Sections.customPages: true},
              },
            },
          );
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey('cp-on-${locale.languageCode}-${size.width}'),
              child: MediaQuery(
                data: MediaQueryData(size: size, textScaler: const TextScaler.linear(2.0)),
                child: _admin(
                  CollectionListScreen(repo: onBackend, def: collectionById('categories')!),
                  locale: locale,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final onScroll = find
              .descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable))
              .first;
          final addPageFinder = find.byKey(const ValueKey('addPageIn-${BuiltInSections.activities}'));
          await tester.scrollUntilVisible(addPageFinder, 300, scrollable: onScroll);
          await tester.pumpAndSettle();
          final btnSize = tester.getSize(addPageFinder);
          expect(btnSize.width, greaterThanOrEqualTo(48), reason: 'addPageIn width ${locale.languageCode} $size');
          expect(btnSize.height, greaterThanOrEqualTo(48), reason: 'addPageIn height ${locale.languageCode} $size');
          expect(tester.takeException(), isNull, reason: 'customPages on ${locale.languageCode} $size');

          // 2) customPages OFF: verify badges + disabled dialog option >= 48 height and no overflow at 200% scale.
          final offBackend = _Backend(
            lists: lists,
            docs: {
              'settings/features': {
                'sections': {Sections.customPages: false},
              },
            },
          );
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey('cp-off-${locale.languageCode}-${size.width}'),
              child: MediaQuery(
                data: MediaQueryData(size: size, textScaler: const TextScaler.linear(2.0)),
                child: _admin(
                  CollectionListScreen(repo: offBackend, def: collectionById('categories')!),
                  locale: locale,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final offScroll = find
              .descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable))
              .first;
          final addEntryFinder = find.byKey(const ValueKey('addEntryIn-cat-1'));
          await tester.scrollUntilVisible(addEntryFinder, 300, scrollable: offScroll);
          await tester.pumpAndSettle();
          await tester.tap(addEntryFinder);
          await tester.pumpAndSettle();

          final disabledOptFinder = find.byKey(const ValueKey('addFullPage-cat-1'));
          expect(disabledOptFinder, findsOneWidget);
          final optSize = tester.getSize(disabledOptFinder);
          expect(optSize.height, greaterThanOrEqualTo(48),
              reason: 'addFullPage option height ${locale.languageCode} $size');
          expect(tester.takeException(), isNull, reason: 'customPages off dialog ${locale.languageCode} $size');
        }
      }
    });
  });
}

final _asyncSectionTestProvider = StreamProvider<List<String>>((_) => const Stream.empty());

class _BuiltInSectionRepo extends _Repo {
  final List<CustomPage> pagesList;
  final Stream<List<CustomPage>>? pagesStream;
  final Stream<List<CustomPage>> Function()? pagesProviderOverride;
  final List<Activity>? activitiesList;
  final List<Facility>? facilitiesList;
  final List<Milestone>? milestonesList;
  final List<Saint>? saintsList;
  final List<Priest>? priestsList;
  final List<Liturgy>? liturgiesList;
  final List<Season>? seasonsList;
  _BuiltInSectionRepo({
    this.pagesList = const [],
    this.pagesStream,
    this.pagesProviderOverride,
    this.activitiesList,
    this.facilitiesList,
    this.milestonesList,
    this.saintsList,
    this.priestsList,
    this.liturgiesList,
    this.seasonsList,
    Map<String, bool> sections = const {},
  }) : super(sections);

  @override
  Stream<List<CustomPage>> pages() =>
      pagesProviderOverride?.call() ?? pagesStream ?? Stream.value(pagesList);
  @override
  Stream<List<Milestone>> milestones() => milestonesList == null ? super.milestones() : Stream.value(milestonesList!);
  @override
  Stream<List<Saint>> saints() => saintsList == null ? super.saints() : Stream.value(saintsList!);
  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'activities' when activitiesList != null => Stream.value(activitiesList! as List<T>),
        'facilities' when facilitiesList != null => Stream.value(facilitiesList! as List<T>),
        'priests' when priestsList != null => Stream.value(priestsList! as List<T>),
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };
  @override
  Stream<List<Liturgy>> liturgies() => liturgiesList == null ? super.liturgies() : Stream.value(liturgiesList!);
  @override
  Stream<List<Season>> seasons() => seasonsList == null ? super.seasons() : Stream.value(seasonsList!);
}

class _StreamEntriesBackend extends _Backend {
  final Stream<List<AdminDoc>> entriesStream;
  _StreamEntriesBackend({required List<AdminDoc> cats, required this.entriesStream})
      : super(lists: {'categories': cats});

  @override
  Stream<List<AdminDoc>> watch(String collection) =>
      collection == 'entries' ? entriesStream : super.watch(collection);
}

class _StreamContactBackend extends _Backend {
  final Stream<AdminDoc?> contactStream;
  _StreamContactBackend(this.contactStream);

  @override
  Stream<AdminDoc?> watchDoc(String path) => path == 'settings/contact' ? contactStream : super.watchDoc(path);
}

class _ControlledPagesRepo extends _Repo {
  final Stream<List<CustomPage>> _pagesStream;
  final List<CategoryEntry> _customEntries;
  final List<CustomCategory>? _customCats;
  _ControlledPagesRepo(this._pagesStream, {required List<CategoryEntry> entries, List<CustomCategory>? cats})
      : _customEntries = entries,
        _customCats = cats;

  @override
  Stream<List<CustomCategory>> categories() => Stream.value(_customCats ?? _cats);

  @override
  Stream<List<CategoryEntry>> entries() => Stream.value(_customEntries);

  @override
  Stream<List<CustomPage>> pages() => _pagesStream;
}

class _ControlledPagesRepoWithSections extends _ControlledPagesRepo {
  final Map<String, bool> sections;
  _ControlledPagesRepoWithSections(
    super.pagesStream, {
    required super.entries,
    super.cats,
    required this.sections,
  });

  @override
  Stream<FeatureSettings> features() => Stream.value(FeatureSettings.fromMap({'sections': sections}));
}

class _FailSubsequentPagesReadBackend extends _Backend {
  int _pagesWatchCount = 0;
  _FailSubsequentPagesReadBackend({super.lists});

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    if (collection == 'pages') {
      _pagesWatchCount++;
      if (_pagesWatchCount >= 2) {
        return Stream<List<AdminDoc>>.error(StateError('timeout'));
      }
    }
    return super.watch(collection);
  }
}

class _FakePreviewMediaRepo implements MediaRepository {
  final Uint8List? loadBytes;
  final List<String> loadedIds = [];
  final List<EncodedImage> uploads = [];

  _FakePreviewMediaRepo({this.loadBytes});

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async {
    loadedIds.add(mediaId);
    return loadBytes;
  }

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    uploads.add(img);
    return MediaImage(source: MediaSource.inline, mediaId: 'uploaded-${uploads.length}', alt: alt, w: img.w, h: img.h);
  }

  @override
  Future<void> delete(String mediaId) async {}
  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async =>
      (deleted: <String>{}, skippedReferenced: <String>{});
  @override
  Future<bool> canAddRef(String mediaId, String? docPath) async => true;
  @override
  Future<void> addRef(String mediaId, String docPath) async {}
  @override
  Future<int?> removeRef(String mediaId, String docPath) async => null;
  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async => false;
  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async => <String>{};
  @override
  Future<void> setRefs(String mediaId, List<String> refs) async {}
  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async =>
      const (items: <MediaListItem>[], nextCursor: null, hasMore: false);
}

class _ReactivePagesBackend extends _Backend {
  final _pagesCtrl = StreamController<List<AdminDoc>>.broadcast();
  final Duration? readDelay;
  final Future<List<AdminDoc>>? categoriesFuture;

  _ReactivePagesBackend({super.lists, this.readDelay, this.categoriesFuture});

  List<AdminDoc> get _pages => _lists['pages'] ?? const [];

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    if (collection == 'categories' && categoriesFuture != null) {
      return Stream.fromFuture(categoriesFuture!);
    }
    if (collection == 'pages') {
      return (() async* {
        if (readDelay != null) await Future<void>.delayed(readDelay!);
        yield List<AdminDoc>.of(_pages);
        yield* _pagesCtrl.stream;
      })();
    }
    return super.watch(collection);
  }

  void pushExternalPage(String id, Map<String, dynamic> data) => _upsertPage(id, data);

  void _upsertPage(String id, Map<String, dynamic> patch) {
    final list = List<AdminDoc>.of(_pages);
    final idx = list.indexWhere((d) => d.id == id);
    if (idx >= 0) {
      list[idx] = AdminDoc(id, {...list[idx].data, ...patch});
    } else {
      list.add(AdminDoc(id, {...patch}));
    }
    _lists['pages'] = list;
    _pagesCtrl.add(List<AdminDoc>.of(list));
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    final savedId = await super.save(collection, id, data);
    if (collection == 'pages') _upsertPage(savedId, data);
    return savedId;
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await super.update(collection, id, data);
    if (collection == 'pages') _upsertPage(id, data);
  }

  Future<void> dispose() => _pagesCtrl.close();
}

class _LiveFeaturesBackend extends _Backend {
  final _featuresCtrl = StreamController<AdminDoc?>.broadcast();
  Map<String, dynamic>? _currentFeatures;
  final bool emitInitial;

  _LiveFeaturesBackend({super.lists, Map<String, dynamic>? initialFeaturesDoc, this.emitInitial = true})
      : _currentFeatures = initialFeaturesDoc;

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    if (path == 'settings/features') {
      watchedDocs.add(path);
      if (!emitInitial) return _featuresCtrl.stream;
      return (() async* {
        yield _currentFeatures == null ? null : AdminDoc('features', _currentFeatures!);
        yield* _featuresCtrl.stream;
      })();
    }
    return super.watchDoc(path);
  }

  void emitFeatures(Map<String, dynamic>? data) {
    _currentFeatures = data;
    _featuresCtrl.add(data == null ? null : AdminDoc('features', data));
  }

  void emitFeaturesError(Object error) {
    _featuresCtrl.addError(error);
  }

  Future<void> dispose() => _featuresCtrl.close();
}

