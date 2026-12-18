import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/custom_section_widgets.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _PolishRepo extends SeedRepository {
  final List<Activity> activitiesList;
  final List<Facility> facilitiesList;
  final List<Priest> priestsList;
  final List<Milestone> milestonesList;

  _PolishRepo({
    this.activitiesList = const [],
    this.facilitiesList = const [],
    this.priestsList = const [],
    this.milestonesList = const [],
  }) : super(SeedData(const {}));

  @override
  Stream<List<Activity>> activities() => Stream.value(activitiesList);

  @override
  Stream<List<Facility>> facilities() => Stream.value(facilitiesList);

  @override
  Stream<List<Priest>> priests() => Stream.value(priestsList);

  @override
  Stream<List<Milestone>> milestones() => Stream.value(milestonesList);
}

Widget _wrapApp({
  required Widget home,
  Locale locale = const Locale('ar'),
  ContentRepository? repo,
}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => Scaffold(body: home)),
      GoRoute(path: '/search', builder: (_, _) => const Scaffold(body: SearchPage())),
      GoRoute(
        path: '/public-services/:id',
        builder: (_, st) => Scaffold(body: ItemDetailPage(kind: DetailKind.facility, id: st.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/church-activities/:id',
        builder: (_, st) => Scaffold(body: ItemDetailPage(kind: DetailKind.activity, id: st.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/about/priests/:id',
        builder: (_, st) => Scaffold(body: ItemDetailPage(kind: DetailKind.priest, id: st.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/about/milestones/:id',
        builder: (_, st) => Scaffold(body: ItemDetailPage(kind: DetailKind.milestone, id: st.pathParameters['id']!)),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo ?? _PolishRepo()),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
    ],
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      routerConfig: router,
    ),
  );
}

void main() {
  group('BiDi phone number isolation (Item 12)', () {
    test('isolatePhoneNumbersInText wraps embedded phone numbers in LRI/PDI in RTL only', () {
      const ar = 'للاستفسار اتصل على 035368888 أو +20 12 3456 7890 يوميًا.';
      final isolated = isolatePhoneNumbersInText(ar, isRtl: true);
      expect(isolated, contains('\u2066035368888\u2069'));
      expect(isolated, contains('\u2066+20 12 3456 7890\u2069'));
      // Idempotent when called twice.
      expect(isolatePhoneNumbersInText(isolated, isRtl: true), isolated);
      // Untouched in LTR.
      expect(isolatePhoneNumbersInText(ar, isRtl: false), ar);
    });
  });

  group('History paragraph splitting (Item 3)', () {
    test('splits long single-paragraph history into 2-3 balanced paragraphs', () {
      const longText =
          'بدأت الكنيسة كحلم في قلوب أبناء المنطقة منذ سنوات طويلة. '
          'وتأسس المبنى الأول بجهود الآباء الكهنة والشمامسة والشعب المحب. '
          'ومع نمو الخدمة أُضيفت قاعات لمدارس الأحد واجتماعات الشباب. '
          'كما امتدت الخدمة الاجتماعية لتشمل الحضانة والمكتبة ومكتب التوظيف. '
          'وتواصل الكنيسة رسالتها الروحية والاجتماعية لكل أبناء الحي حتى اليوم.';
      final parts = splitHistoryParagraphs(longText);
      expect(parts.length, inInclusiveRange(2, 3));
      expect(parts.join(' '), longText);
    });

    test('preserves explicit blank-line paragraphs', () {
      const authored = 'الفقرة الأولى.\n\nالفقرة الثانية.';
      expect(splitHistoryParagraphs(authored), ['الفقرة الأولى.', 'الفقرة الثانية.']);
    });
  });

  group('404 watermark (Item 2)', () {
    testWidgets('NotFoundPage renders faint 404 watermark behind larger icon', (tester) async {
      await tester.pumpWidget(_wrapApp(home: const NotFoundPage()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notFoundWatermark')), findsOneWidget);
      final icon = tester.widget<Icon>(find.byIcon(Icons.explore_off_rounded));
      expect(icon.size, greaterThanOrEqualTo(72));
    });
  });

  group('Single-item activity horizontal card (Item 4)', () {
    testWidgets('single activity in a category renders wide horizontal card on desktop', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _PolishRepo(activitiesList: const [
        Activity(
          id: 'solo-choir',
          category: 'choir',
          titleAr: 'كورال الكنيسة',
          titleEn: 'Church Choir',
          descAr: 'فريق التسبيح الأسبوعي.',
          link: 'https://www.facebook.com/churchchoir',
        ),
      ]);
      await tester.pumpWidget(_wrapApp(home: const ActivitiesPage(), repo: repo));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('activityWideCard-solo-choir')), findsOneWidget);
      expect(find.text('صفحة الفيسبوك'), findsOneWidget);
    });
  });

  group('Public Services polish (Item 13)', () {
    testWidgets('description-less minimal facilities move to Other facilities pill section', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _PolishRepo(facilitiesList: const [
        Facility(
          id: 'clinic',
          type: 'service',
          nameAr: 'العيادات',
          nameEn: 'Clinics',
          descAr: 'عيادات طبية متخصصة.',
          phone: '035368888',
        ),
        Facility(
          id: 'nursery',
          type: 'nursery',
          nameAr: 'الحضانة',
          nameEn: 'Nursery',
        ),
        Facility(
          id: 'employment',
          type: 'employment',
          nameAr: 'مكتب التوظيف',
          nameEn: 'Employment Office',
        ),
      ]);
      await tester.pumpWidget(_wrapApp(home: const PublicServicesPage(), repo: repo));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('otherFacilitiesHeading')), findsOneWidget);
      expect(find.byKey(const ValueKey('compactFacility-nursery')), findsOneWidget);
      expect(find.byKey(const ValueKey('compactFacility-employment')), findsOneWidget);
    });

    testWidgets('CustomPageCard constrains cover image to compact horizontal maxHeight', (tester) async {
      const page = CustomPage(
        id: 'donations',
        slug: 'donations',
        titleAr: 'التبرعات',
        titleEn: 'Donations',
        image: MediaImage.url('https://example.com/tall.jpg'),
      );
      await tester.pumpWidget(_wrapApp(home: const CustomPageCard(page: page)));
      await tester.pump();
      final cover = tester.widget<CardCover>(find.byType(CardCover));
      expect(cover.aspectRatio, closeTo(16 / 9, 0.01));
      expect(cover.maxHeight, 160);
    });
  });

  group('Detail pages polish (Items 5, 10, 11, 12)', () {
    testWidgets('Activity detail puts description in card and styles Facebook external link', (tester) async {
      final repo = _PolishRepo(activitiesList: const [
        Activity(
          id: 'youth-1',
          category: 'youth',
          titleAr: 'اجتماع الشباب',
          titleEn: 'Youth',
          descAr: 'اجتماع أسبوعي للشباب.',
          link: 'https://facebook.com/youthpage',
        ),
      ]);
      await tester.pumpWidget(
        _wrapApp(home: const ItemDetailPage(kind: DetailKind.activity, id: 'youth-1'), repo: repo),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('detailDescriptionCard')), findsOneWidget);
      expect(find.text('صفحة الفيسبوك'), findsOneWidget);
      expect(find.byIcon(Icons.facebook), findsOneWidget);
    });

    testWidgets('Priest detail uses cohesive header card and large single gallery photo', (tester) async {
      final repo = _PolishRepo(priestsList: const [
        Priest(
          id: 'fr-1',
          name: 'أبونا فلان',
          nameEn: 'Fr. Example',
          rank: 'hegumen',
          ordinationDate: '2000',
          details: ItemDetails(
            gallery: [MediaImage.url('https://example.com/single.jpg')],
          ),
        ),
      ]);
      await tester.pumpWidget(
        _wrapApp(home: const ItemDetailPage(kind: DetailKind.priest, id: 'fr-1'), repo: repo),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('priestHeroCard')), findsOneWidget);
      expect(find.byKey(const Key('singleGalleryPhoto')), findsOneWidget);
    });

    testWidgets('Milestone detail places Share action inline with single Year fact', (tester) async {
      final repo = _PolishRepo(milestonesList: const [
        Milestone(
          id: 'ms-1',
          year: 1995,
          titleAr: 'تدشين الكنيسة',
          titleEn: 'Consecration',
          descAr: 'يوم تاريخي.',
        ),
      ]);
      await tester.pumpWidget(
        _wrapApp(home: const ItemDetailPage(kind: DetailKind.milestone, id: 'ms-1'), repo: repo),
      );
      await tester.pumpAndSettle();

      final factsCard = find.byKey(const Key('detailFacts'));
      expect(factsCard, findsOneWidget);
      expect(find.descendant(of: factsCard, matching: find.byKey(const Key('detailActions'))), findsOneWidget);
    });

    testWidgets('Public service detail isolates RTL phone number in contact note and uses 2 cols for 2 extra fields',
        (tester) async {
      final repo = _PolishRepo(facilitiesList: const [
        Facility(
          id: 'fac-1',
          type: 'service',
          nameAr: 'خدمة العيادات',
          nameEn: 'Clinic Service',
          details: ItemDetails(
            contactNoteAr: 'للحجز اتصل على 035368888 صباحًا',
            extraFields: [
              CustomField(titleAr: 'الحجز', titleEn: 'Booking', valueAr: 'اتصل على 01234567890'),
              CustomField(titleAr: 'الموقع', titleEn: 'Location', valueAr: 'الدور الأرضي'),
            ],
          ),
        ),
      ]);
      await tester.pumpWidget(
        _wrapApp(home: const ItemDetailPage(kind: DetailKind.facility, id: 'fac-1'), repo: repo),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('\u2066035368888\u2069'), findsOneWidget);
      expect(find.textContaining('\u206601234567890\u2069'), findsOneWidget);
      final grid = tester.widget<ResponsiveGrid>(find.byType(ResponsiveGrid));
      expect(grid.maxColumns, 2);
    });
  });

  group('MediaImageView timeout fallback (Item 11)', () {
    testWidgets('transitions to error placeholder with retry when image load times out', (tester) async {
      final stalled = Completer<Uint8List?>();
      await tester.pumpWidget(
        _wrapApp(
          home: SizedBox(
            width: 140,
            height: 140,
            child: MediaImageView(
              image: const MediaImage.inline('stalled-id'),
              loader: (_) => stalled.future,
              showRetryOnError: true,
              loadTimeout: const Duration(milliseconds: 50),
              placeholder: const Center(child: Icon(Icons.image_outlined)),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('imageLoadError')), findsNothing);

      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(const Key('imageLoadError')), findsOneWidget);
      expect(find.byKey(const Key('imageRetryButton')), findsOneWidget);
    });
  });

  group('Search bar polish (Item 8)', () {
    testWidgets('SearchPage keeps non-floating labelText and wraps input in shadowed container', (tester) async {
      await tester.pumpWidget(_wrapApp(home: const SearchPage()));
      await tester.pump();
      final field = tester.widget<TextField>(find.byKey(const Key('site-search-field')));
      expect(field.decoration?.labelText, isNotNull);
      expect(field.decoration?.floatingLabelBehavior, FloatingLabelBehavior.never);
      expect(field.decoration?.hintText, isNotEmpty);
      expect(find.byKey(const Key('site-search-bar-container')), findsOneWidget);
    });
  });

  group('IntrinsicHeight safety (Item 1)', () {
    testWidgets('Pill with balanced: true lays out cleanly inside IntrinsicHeight', (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          home: const SizedBox(
            width: 320,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Pill(
                      'أسبوع الآلام المقدس (مواعيد الموسم)',
                      maxLines: null,
                      balanced: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(BalancedText), findsOneWidget);
    });
  });
}
