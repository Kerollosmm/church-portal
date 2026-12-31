import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/pages/not_found_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/custom_section_widgets.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'activities' => Stream.value(activitiesList as List<T>),
        'facilities' => Stream.value(facilitiesList as List<T>),
        'priests' => Stream.value(priestsList as List<T>),
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };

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

    test('isolatePhoneNumbersInText respects Arabic-Indic digit boundaries and does not match across newlines', () {
      const multiline = 'الرقم الأول 1234\n56789 ليس هاتفًا واحدًا، والرقم ٠١٢٣٤٥٦٧٨٩٠ هاتف.';
      final isolated = isolatePhoneNumbersInText(multiline, isRtl: true);
      expect(isolated, isNot(contains('\u20661234\n56789\u2069')));
      expect(isolated, contains('\u2066٠١٢٣٤٥٦٧٨٩٠\u2069'));
      // Long 16+ Arabic-Indic digit sequence should not partially match inside digit boundaries.
      const longDigits = 'رقم ١٢٣٤٥٦٧٨٩٠١٢٣٤٥٦٧٨';
      expect(isolatePhoneNumbersInText(longDigits, isRtl: true), longDigits);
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

    test('preserves H.G. and H.H. abbreviations verbatim with zero character loss', () {
      const historyEn =
          'A Coptic Orthodox church at the end of Street 45 in El-Asafra Qebly, part of the Montaza sector '
          'of the Alexandria diocese under H.G. Anba Pavly, Bishop of the Montaza sector, dedicated to Saints '
          'Maximus and Domadius and the Strong Saint Moses the Black. The parish has served since at least '
          '1980, when Fr Tadros Labib was ordained for it, and today it is one of Alexandria\'s largest churches, '
          'serving more than 12,000 families. On 30 June 2022 Anba Pavly ordained 200 deacons here, and on '
          '10 November 2022 H.H. Pope Tawadros II raised three of its priests to the rank of hegumen. On '
          '25 June 2025 the church received the Pope\'s first pastoral visit: he gave his weekly Wednesday '
          'sermon from the tent on the land next to the church and prayed Vespers with the clergy and congregation.';
      final parts = splitHistoryParagraphs(historyEn);
      expect(parts.length, inInclusiveRange(2, 3));
      expect(parts.join(' '), historyEn);
      expect(parts.any((p) => p.contains('H.G. Anba Pavly')), isTrue);
      expect(parts.any((p) => p.contains('H.H. Pope Tawadros II')), isTrue);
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

    testWidgets('social host matching ignores spoofed domains and query substrings', (tester) async {
      final repo = _PolishRepo(activitiesList: const [
        Activity(
          id: 'spoof-1',
          category: 'choir',
          titleAr: 'نشاط خارجي',
          titleEn: 'External Activity',
          descAr: 'وصف.',
          link: 'https://evilfacebook.com/page',
        ),
        Activity(
          id: 'spoof-2',
          category: 'choir',
          titleAr: 'نشاط آخر',
          titleEn: 'Another Activity',
          descAr: 'وصف.',
          link: 'https://example.com/?ref=facebook.com',
        ),
      ]);
      await tester.pumpWidget(_wrapApp(home: const ActivitiesPage(), repo: repo));
      await tester.pumpAndSettle();

      expect(find.text('صفحة الفيسبوك'), findsNothing);
      expect(find.text('افتح الصفحة'), findsNWidgets(2));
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
      // Without a detail page, compact pills render as non-interactive Containers (not disabled OutlinedButtons).
      expect(tester.widget(find.byKey(const ValueKey('compactFacility-nursery'))), isA<Container>());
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
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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
      final factsCard = find.byKey(const Key('detailFacts'));
      expect(factsCard, findsOneWidget);
      expect(find.descendant(of: factsCard, matching: find.byKey(const Key('detailShare'))), findsOneWidget);
      expect(find.byKey(const Key('singleGalleryPhoto')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('singleGalleryPhoto'))).width, lessThanOrEqualTo(480.0));
    });

    testWidgets('Milestone detail places Share action inline with single Year fact', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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
      final actions = find.descendant(of: factsCard, matching: find.byKey(const Key('detailActions')));
      expect(factsCard, findsOneWidget);
      expect(actions, findsOneWidget);
      final yearRect = tester.getRect(find.text('1995'));
      final actionsRect = tester.getRect(actions);
      // Year fact and Share action sit on the same horizontal row.
      expect(actionsRect.top, lessThan(yearRect.bottom));
      expect(yearRect.top, lessThan(actionsRect.bottom));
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

    testWidgets('retry evicts stalled ownedMediaId from MediaCache and reloads', (tester) async {
      final cache = MediaCache();
      var calls = 0;
      final stalled = Completer<Uint8List?>();
      final retryCompleter = Completer<Uint8List?>();
      Future<Uint8List?> loader(String id) {
        calls++;
        return calls == 1 ? stalled.future : retryCompleter.future;
      }

      await tester.pumpWidget(
        _wrapApp(
          home: SizedBox(
            width: 140,
            height: 140,
            child: MediaImageView(
              image: const MediaImage.inline('stalled-owned-id'),
              cache: cache,
              loader: loader,
              showRetryOnError: true,
              loadTimeout: const Duration(milliseconds: 50),
              placeholder: const Center(child: Icon(Icons.image_outlined)),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(calls, 1);

      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(const Key('imageRetryButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('imageRetryButton')));
      await tester.pump();
      expect(calls, 2);
    });

    testWidgets('inline MediaImageView without showRetryOnError retries on parent rebuild after null load',
        (tester) async {
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
      final cache = MediaCache();
      var calls = 0;
      var shouldFail = true;
      Future<Uint8List?> loader(String id) async {
        calls++;
        return shouldFail ? null : png;
      }

      late StateSetter rebuildParent;
      var parentTick = 0;
      await tester.pumpWidget(
        _wrapApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = setState;
              return SizedBox(
                width: 140,
                height: 140,
                child: Column(
                  children: [
                    Text('tick-$parentTick'),
                    Expanded(
                      child: MediaImageView(
                        image: const MediaImage.inline('inline-null-retry-id'),
                        cache: cache,
                        loader: loader,
                        placeholder: const Center(key: Key('inlinePlaceholder'), child: Icon(Icons.image_outlined)),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.byKey(const Key('inlinePlaceholder')), findsOneWidget);
      expect(find.byKey(const Key('itemImage')), findsNothing);
      expect(cache.contains('inline-null-retry-id'), isFalse);

      shouldFail = false;
      rebuildParent(() => parentTick++);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byKey(const Key('itemImage')), findsOneWidget);
      expect(cache.contains('inline-null-retry-id'), isTrue);
    });

    testWidgets('inline MediaImageView evicts undecodable bytes from MediaCache in _error and reloads on parent rebuild',
        (tester) async {
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
      final corruptBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 1, 2]);
      final cache = MediaCache();
      var calls = 0;
      var returnCorrupt = true;
      Future<Uint8List?> loader(String id) async {
        calls++;
        return returnCorrupt ? corruptBytes : png;
      }

      late StateSetter rebuildParent;
      var parentTick = 0;
      await tester.pumpWidget(
        _wrapApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = setState;
              return SizedBox(
                width: 140,
                height: 140,
                child: Column(
                  children: [
                    Text('tick-$parentTick'),
                    Expanded(
                      child: MediaImageView(
                        image: const MediaImage.inline('inline-corrupt-id'),
                        cache: cache,
                        loader: loader,
                        placeholder: const Center(key: Key('corruptPlaceholder'), child: Icon(Icons.image_outlined)),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      expect(calls, 1);
      expect(find.byKey(const Key('corruptPlaceholder')), findsOneWidget);
      expect(cache.contains('inline-corrupt-id'), isFalse);

      returnCorrupt = false;
      rebuildParent(() => parentTick++);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.byKey(const Key('itemImage')), findsOneWidget);
      expect(cache.contains('inline-corrupt-id'), isTrue);
    });

    testWidgets(
        'switching from an undecodable inline image to a pending replacement does not evict or fail the replacement',
        (tester) async {
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
      final corruptBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 1, 2]);
      final cache = MediaCache();
      final pendingB = Completer<Uint8List?>();
      var bCalls = 0;
      Future<Uint8List?> loader(String id) {
        if (id == 'inline-corrupt-a') return Future<Uint8List?>.value(corruptBytes);
        if (id == 'inline-pending-b') {
          bCalls++;
          return pendingB.future;
        }
        return Future<Uint8List?>.value(null);
      }

      late StateSetter updateParent;
      var currentId = 'inline-corrupt-a';
      var parentTick = 0;
      await tester.pumpWidget(
        _wrapApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateParent = setState;
              return SizedBox(
                width: 140,
                height: 140,
                child: Column(
                  children: [
                    Text('tick-$parentTick'),
                    Expanded(
                      child: MediaImageView(
                        image: MediaImage.inline(currentId),
                        cache: cache,
                        loader: loader,
                        placeholder: const Center(key: Key('switchPlaceholder'), child: Icon(Icons.image_outlined)),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      // Image A failed decode and was evicted from cache.
      expect(cache.contains('inline-corrupt-a'), isFalse);
      expect(find.byKey(const Key('switchPlaceholder')), findsOneWidget);

      // Switch to image B while B's loader remains pending.
      updateParent(() => currentId = 'inline-pending-b');
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();

      expect(bCalls, 1);
      expect(cache.contains('inline-pending-b'), isTrue);
      expect(find.byKey(const Key('switchPlaceholder')), findsOneWidget);

      // A subsequent parent rebuild while B is still pending must not treat B as failed or start a duplicate load.
      updateParent(() => parentTick++);
      await tester.pump();
      expect(bCalls, 1);
      expect(cache.contains('inline-pending-b'), isTrue);

      // Once B completes with valid bytes, it renders cleanly.
      pendingB.complete(png);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      expect(bCalls, 1);
      expect(find.byKey(const Key('itemImage')), findsOneWidget);
      expect(cache.contains('inline-pending-b'), isTrue);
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

  group('Katameros card slices & Daily Verse surface (Item 7)', () {
    testWidgets('Katameros with >= 2 items renders cleanly without borderRadius/Border assertion', (tester) async {
      CairoTime.ensureInitialized();
      final fixture = {
        'date': '2026-11-08',
        'coptic': '29/2/1743',
        'titleAr': 'تذكار الأعياد الثلاثة السيدية',
        'titleEn': 'Feast of the Three Major Feasts',
        'sections': [
          {
            'key': 'vespers',
            'titleAr': 'العشية',
            'titleEn': 'Vespers',
            'readings': [
              {
                'kind': 'psalm',
                'titleAr': 'المزمور',
                'titleEn': 'Psalm',
                'refAr': 'مزامير 144:5,7',
                'refEn': 'Psalms 144:5,7',
                'textAr': 'طأطئ يا رب سماواتك وانزل.',
                'textEn': 'Bow down Your heavens, O Lord, and come down.',
              },
              {
                'kind': 'gospel',
                'titleAr': 'الإنجيل',
                'titleEn': 'Gospel',
                'refAr': 'يوحنا 15:1-5',
                'refEn': 'John 15:1-5',
                'textAr': 'أنا الكرمة الحقيقية وأبي الكرام.',
                'textEn': 'I am the true vine, and My Father is the vinedresser.',
              },
            ],
          },
        ],
        'source': 'api.katameros.app',
        'bibleAr': 'Van Dyck',
        'bibleEn': 'refs-only',
      };
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(fixture),
      });

      await tester.pumpWidget(_wrapApp(home: const ReadingsPage(dateIso: '2026-11-08')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('readingsColumnCard')), findsOneWidget);
      expect(find.textContaining('طأطئ يا رب'), findsOneWidget);
      expect(find.textContaining('أنا الكرمة الحقيقية'), findsOneWidget);
    });
  });
}
