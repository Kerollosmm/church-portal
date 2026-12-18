import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/screen_header.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeMedia implements MediaRepository {
  @override
  String get source => MediaSource.inline;
  @override
  Future<Uint8List?> load(String mediaId) async => _tinyPng;
  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) => throw UnimplementedError();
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

Widget _publicApp(
  Widget child, {
  Map<String, dynamic> seed = const {},
  List<dynamic> extraOverrides = const [],
}) =>
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(seed))),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings(sections: {Sections.media: true}))),
        mediaRepositoryProvider.overrideWithValue(_FakeMedia()),
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 22, 6 * 60))),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: child),
      ),
    );

void _setViewport(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Item 1 & 2: Shared admin max-width & header + Add button', () {
    testWidgets('CollectionListScreen centers content at kAdminMaxWidth and places + Add in header', (tester) async {
      _setViewport(tester, 1366, 900);
      final repo = TestAdminBackend(initialCollections: {
        'activities': const [
          AdminDoc('a1', {'titleAr': 'نشاط الكشافة', 'visible': true, 'order': 1}),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('activities')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
      final addBtn = find.byKey(const ValueKey('admin-add-activities'));
      expect(addBtn, findsOneWidget);
      final maxWidthRect = tester.getRect(find.byType(CustomScrollView).first);
      expect(maxWidthRect.width, lessThanOrEqualTo(kAdminMaxWidth + 1));
      expect(maxWidthRect.left, greaterThan(100));

      // In RTL, title is on the right and + Add button is on the left (end).
      final headerRect = tester.getRect(find.byType(AdminScreenHeader).first);
      final addRect = tester.getRect(addBtn);
      expect(addRect.left, lessThan(headerRect.center.dx));
    });

    testWidgets('AdminsScreen & ContactCategoriesScreen use centered max-width and header add button', (tester) async {
      _setViewport(tester, 1366, 900);
      final repo = TestAdminBackend(initialCollections: {
        'admins': const [
          AdminDoc('own', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'own'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byKey(const ValueKey('admin-add-admin')), findsOneWidget);
      final adminsListRect = tester.getRect(find.byType(ListView).first);
      expect(adminsListRect.width, lessThanOrEqualTo(kAdminMaxWidth + 1));
      expect(adminsListRect.left, greaterThan(100));

      await tester.pumpWidget(adminTestApp(
        ContactCategoriesScreen(repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final contactListRect = tester.getRect(find.byType(ListView).first);
      expect(contactListRect.width, lessThanOrEqualTo(kAdminMaxWidth + 1));
      expect(contactListRect.left, greaterThan(100));
    });

    testWidgets('AdminScreenHeader + Add button renders cleanly on 390px mobile without overflow', (tester) async {
      _setViewport(tester, 390, 844);
      final repo = TestAdminBackend(initialCollections: {
        'alerts': const [
          AdminDoc('n1', {'titleAr': 'تنويه هام', 'bodyAr': 'تفاصيل التنويه', 'visible': true}),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('alerts')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('admin-add-alerts')), findsOneWidget);
    });
  });

  group('Item 3: Wide public cards & centered notifications', () {
    testWidgets('/notifications centers content in ~max-w-2xl container on 1366px desktop', (tester) async {
      _setViewport(tester, 1366, 900);
      await tester.pumpWidget(_publicApp(const NotificationsPage()));
      await tester.pumpAndSettle();

      final body = tester.widget<PageBody>(find.byType(PageBody).first);
      expect(body.maxContentWidth, 720);
      final contentRect = tester.getRect(
        find.descendant(of: find.byType(PageBody), matching: find.byType(Column)).first,
      );
      expect(contentRect.width, lessThanOrEqualTo(720));
      expect(contentRect.left, greaterThan(200));
    });

    testWidgets('NextMassCard lays out side-by-side on desktop and stacks on 390px mobile', (tester) async {
      const lit = Liturgy(
        id: 'm1',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Mass',
        weekday: 7,
        start: '07:00',
        end: '09:30',
        placeAr: 'الكنيسة الكبرى',
      );
      final overrides = [
        liturgiesProvider.overrideWithValue(const AsyncData([lit])),
        seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
        settingsProvider.overrideWithValue(
          const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
        ),
      ];

      _setViewport(tester, 1366, 900);
      await tester.pumpWidget(_publicApp(
        const Center(child: SizedBox(width: 900, child: NextMassCard())),
        extraOverrides: overrides,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nextMassWideRow')), findsOneWidget);

      _setViewport(tester, 390, 844);
      await tester.pumpWidget(_publicApp(
        const Center(child: SizedBox(width: 358, child: NextMassCard())),
        extraOverrides: overrides,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nextMassWideRow')), findsNothing);
    });
  });

  group('Item 4 & 5: Portrait FittedCover without blur & shared ItemDetailPage template', () {
    testWidgets('DetailCover & ItemDetailPage render portrait cover cleanly, inline actions, and bio card', (tester) async {
      _setViewport(tester, 1366, 900);
      const saint = Saint(
        id: 'st-1',
        nameAr: 'الشهيد مارمينا',
        nameEn: 'St. Mina',
        feastCopticAr: '١٥ هاتور',
        bioAr: 'سيرة القديس بالتفصيل الكامل.',
        image: MediaImage(source: MediaSource.inline, mediaId: 'img-st1'),
      );

      await tester.pumpWidget(_publicApp(
        const ItemDetailPage(kind: DetailKind.saint, id: 'st-1'),
        extraOverrides: [
          saintsProvider.overrideWithValue(const AsyncData([saint])),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
        ],
      ));
      await tester.pumpAndSettle();

      // Item 4: No blurred ImageFiltered backdrop; single BoxFit.cover with portrait alignment.
      expect(find.byType(ImageFiltered), findsNothing);
      final mediaViews = tester.widgetList<MediaImageView>(find.byType(MediaImageView));
      expect(mediaViews, hasLength(1));
      expect(mediaViews.single.fit, BoxFit.cover);
      expect(mediaViews.single.alignment, kPortraitAlignment);

      // Item 5a: Compact top facts card contains inline share action on desktop.
      final facts = find.byKey(const Key('detailFacts'));
      final share = find.byKey(const Key('detailShare'));
      expect(facts, findsOneWidget);
      expect(find.descendant(of: facts, matching: share), findsOneWidget);
      expect(share, findsOneWidget);

      // Item 5b: Bio text sits inside soft-white detailBioCard.
      final bioCard = find.byKey(const Key('detailBioCard'));
      expect(bioCard, findsOneWidget);
      expect(find.descendant(of: bioCard, matching: find.text('سيرة القديس بالتفصيل الكامل.')), findsOneWidget);
    });
  });

  group('Item 6: Desktop 2-3 column grids vs 1-column mobile', () {
    testWidgets('/church-education renders ResponsiveGrid on desktop and 1-column list on mobile', (tester) async {
      final meetings = [
        for (var i = 1; i <= 4; i++)
          Meeting(
            id: 'mt-$i',
            nameAr: 'اجتماع $i',
            nameEn: 'Meeting $i',
            stage: 'youth',
            weekday: 5,
            start: '18:00',
          ),
      ];
      final overrides = [
        meetingsProvider.overrideWithValue(AsyncData(meetings)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
      ];

      _setViewport(tester, 1366, 900);
      await tester.pumpWidget(_publicApp(const EducationPage(), extraOverrides: overrides));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('educationGrid-youthGraduates')), findsOneWidget);

      _setViewport(tester, 390, 844);
      await tester.pumpWidget(_publicApp(const EducationPage(), extraOverrides: overrides));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('educationGrid-youthGraduates')), findsNothing);
      expect(find.text('اجتماع 1'), findsOneWidget);
    });

    testWidgets('Admin meetings & liturgies render 2-3 col grid on desktop and 1 col on mobile', (tester) async {
      final repo = TestAdminBackend(initialCollections: {
        'meetings': [
          for (var i = 1; i <= 4; i++)
            AdminDoc('m$i', {'nameAr': 'اجتماع $i', 'stage': 'youth', 'weekday': 5, 'start': '18:00', 'visible': true}),
        ],
      });

      _setViewport(tester, 1366, 900);
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('meetings')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-grid-meetings')), findsOneWidget);

      _setViewport(tester, 390, 844);
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('meetings')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-grid-meetings')), findsNothing);
      expect(find.text('اجتماع 1'), findsOneWidget);
    });
  });
}
