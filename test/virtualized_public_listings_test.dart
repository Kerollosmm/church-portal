import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/category_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/widgets/highlight_target.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _seed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

class _CountingScrollPosition extends ScrollPositionWithSingleContext {
  int listenerCount = 0;
  _CountingScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

class _CountingScrollController extends ScrollController {
  _CountingScrollPosition? lastPosition;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final pos = _CountingScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
    lastPosition = pos;
    return pos;
  }
}

Widget _app(Widget page, List<Override> overrides, Size size) => ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seed())),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
        ...overrides,
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        theme: buildTheme(const Locale('en')),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MediaQuery(
          data: MediaQueryData(size: size, disableAnimations: true),
          child: Scaffold(body: page),
        ),
      ),
    );

List<Activity> _manyActivities() => [
      for (var i = 0; i < 36; i++)
        Activity(id: 'act-$i', category: 'scouts', titleAr: 'نشاط $i', titleEn: 'Activity $i', descEn: 'Desc $i'),
    ];

List<Meeting> _manyMeetings() => [
      for (var i = 0; i < 36; i++)
        Meeting(id: 'm-$i', stage: 'youth', nameAr: 'اجتماع $i', nameEn: 'Meeting $i', weekday: 5, start: '18:00', order: i),
    ];

List<Facility> _manyFacilities() => [
      for (var i = 0; i < 36; i++)
        Facility(id: 'fac-$i', type: 'service', nameAr: 'مرفق $i', nameEn: 'Facility $i', descEn: 'Facility desc $i'),
    ];

const _testCat = CustomCategory(
  id: 'cat-v',
  slug: 'virt-cat',
  nameAr: 'قسم افتراضي',
  nameEn: 'Virtual Section',
  icon: 'star',
);

List<CategoryEntry> _manyEntries() => [
      for (var i = 0; i < 36; i++)
        CategoryEntry(id: 'e-$i', categoryId: _testCat.id, titleAr: 'عنصر $i', titleEn: 'Entry $i', descEn: 'Body $i'),
    ];

void _registerHighlightTargetTests() {
  group('HighlightTarget guarded scroll listeners', () {
    testWidgets('non-highlighted targets attach 0 ScrollPosition listeners at rest and while scrolling', (tester) async {
      final baseCtrl = _CountingScrollController();
      addTearDown(baseCtrl.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(const Locale('en')),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: baseCtrl,
            child: const Column(children: [SizedBox(height: 1200)]),
          ),
        ),
      ));
      await tester.pump();
      final baseline = baseCtrl.lastPosition!.listenerCount;

      final ctrl = _CountingScrollController();
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(const Locale('en')),
        home: Scaffold(
          body: SingleChildScrollView(
            key: const ValueKey('non-highlighted-scroll'),
            controller: ctrl,
            child: Column(children: [
              for (var i = 0; i < 20; i++)
                HighlightTarget(highlighted: false, child: SizedBox(height: 80, child: Text('Card $i'))),
            ]),
          ),
        ),
      ));
      await tester.pump();
      expect(ctrl.lastPosition!.listenerCount - baseline, 0);

      ctrl.jumpTo(400);
      await tester.pump();
      expect(ctrl.lastPosition!.listenerCount - baseline, 0);
    });

    testWidgets('highlighted target attaches listener, stops re-scrolling on manual scroll, and detaches after window', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ctrl = _CountingScrollController();
      addTearDown(ctrl.dispose);
      final topHeight = ValueNotifier<double>(100);
      addTearDown(topHeight.dispose);
      final active = ValueNotifier<bool>(true);
      addTearDown(active.dispose);

      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(const Locale('en')),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: ctrl,
            child: Column(children: [
              ValueListenableBuilder<double>(
                valueListenable: topHeight,
                builder: (_, h, _) => SizedBox(height: h, width: double.infinity),
              ),
              const SizedBox(height: 500),
              ValueListenableBuilder<bool>(
                valueListenable: active,
                builder: (_, isHi, _) => HighlightTarget(
                  highlighted: isHi,
                  child: const SizedBox(height: 80, width: double.infinity, child: Text('Target')),
                ),
              ),
              const SizedBox(height: 600),
            ]),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      final attachedCount = ctrl.lastPosition!.listenerCount;
      final scrolledInitial = ctrl.offset > 100;

      // Manual drag should suppress further re-scrolls when upper section expands.
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 120));
      await tester.pump();
      final afterManualDrag = ctrl.offset;
      topHeight.value = 600;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      final stayedPut = (ctrl.offset - afterManualDrag).abs() < 20;

      // After active window ends, listener is detached.
      await tester.pump(const Duration(seconds: 4));
      final detachedAfterWindow = ctrl.lastPosition!.listenerCount == attachedCount - 1;

      expect(
        {'scrolledInitial': scrolledInitial, 'stayedPut': stayedPut, 'detachedAfterWindow': detachedAfterWindow},
        {'scrolledInitial': true, 'stayedPut': true, 'detachedAfterWindow': true},
      );
    });
  });
}

bool _intersectsViewport(WidgetTester tester, Finder target) {
  final viewport = tester.getRect(find.byType(Scrollable).first);
  final bounds = tester.getRect(target);
  return viewport.overlaps(bounds);
}

void _registerAboutTests() {
  group('/about lazy virtualization and jump chips', () {
    testWidgets('uses SliverList on normal visit and mounts Priests on demand when tapping jump chip', (tester) async {
      const size = Size(400, 600);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final longHistory = List.filled(80, 'Long parish history paragraph.').join('\n\n');
      final overrides = [
        settingsProvider.overrideWithStream((_) => Stream.value(
              ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'ع', addressEn: 'A', historyEn: longHistory),
            )),
        milestonesProvider.overrideWith((_) => Stream.value(const <Milestone>[])),
        saintsProvider.overrideWith((_) => Stream.value(const <Saint>[])),
        priestsProvider.overrideWith((_) => Stream.value(const [Priest(id: 'p1', name: 'أبونا بطرس', nameEn: 'Fr. Peter')])),
      ];
      await tester.pumpWidget(_app(const AboutPage(), overrides, size));
      await tester.pumpAndSettle();

      final hasSliverList = find.byType(SliverList).evaluate().isNotEmpty;
      final priestUnmountedInitially = find.text('Fr. Peter').evaluate().isEmpty;

      await tester.tap(find.byKey(const Key('aboutJump-priests')));
      await tester.pumpAndSettle();
      final priest = find.text('Fr. Peter');
      final priestMountedAfterJump = priest.evaluate().isNotEmpty;
      final priestInViewport = priestMountedAfterJump && _intersectsViewport(tester, priest);

      expect(
        {
          'hasSliverList': hasSliverList,
          'priestUnmountedInitially': priestUnmountedInitially,
          'priestMountedAfterJump': priestMountedAfterJump,
          'priestInViewport': priestInViewport,
        },
        {
          'hasSliverList': true,
          'priestUnmountedInitially': true,
          'priestMountedAfterJump': true,
          'priestInViewport': true,
        },
      );
    });
  });
}

Future<void> _expectVirtualizedList(
  WidgetTester tester, {
  required Widget page,
  required List<Override> overrides,
  required Size size,
  required Finder head,
  required Finder tail,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_app(page, overrides, size));
  await tester.pumpAndSettle();

  expect(head, findsOneWidget);
  expect(tail, findsNothing);

  await tester.scrollUntilVisible(tail, 500, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  expect(tail, findsOneWidget);
}

void _registerListingVirtualizationTests() {
  group('Public listing routes virtualize below-the-fold cards', () {
    testWidgets('/activities defers tail cards until scrolled', (tester) async {
      await _expectVirtualizedList(
        tester,
        page: const ActivitiesPage(),
        overrides: [activitiesProvider.overrideWith((_) => Stream.value(_manyActivities()))],
        size: const Size(1200, 700),
        head: find.text('Activity 0'),
        tail: find.text('Activity 35'),
      );
    });

    testWidgets('/church-education desktop defers tail cards and preserves educationGrid key', (tester) async {
      await _expectVirtualizedList(
        tester,
        page: const EducationPage(),
        overrides: [meetingsProvider.overrideWith((_) => Stream.value(_manyMeetings()))],
        size: const Size(1200, 700),
        head: find.text('Meeting 0'),
        tail: find.text('Meeting 35'),
      );
      expect(find.byKey(const Key('educationGrid-youthGraduates')), findsOneWidget);
    });

    testWidgets('/church-education mobile defers tail timeline rows', (tester) async {
      await _expectVirtualizedList(
        tester,
        page: const EducationPage(),
        overrides: [meetingsProvider.overrideWith((_) => Stream.value(_manyMeetings()))],
        size: const Size(390, 600),
        head: find.text('Meeting 0'),
        tail: find.text('Meeting 35'),
      );
      expect(find.byKey(const Key('educationGrid-youthGraduates')), findsNothing);
    });

    testWidgets('/services defers tail facility cards', (tester) async {
      await _expectVirtualizedList(
        tester,
        page: const PublicServicesPage(),
        overrides: [facilitiesProvider.overrideWith((_) => Stream.value(_manyFacilities()))],
        size: const Size(1200, 700),
        head: find.text('Facility 0'),
        tail: find.text('Facility 35'),
      );
    });

    testWidgets('/section/:slug defers tail entry cards', (tester) async {
      await _expectVirtualizedList(
        tester,
        page: const CategoryPage(slug: 'virt-cat'),
        overrides: [
          rawCategoriesProvider.overrideWith((_) => Stream.value(const [_testCat])),
          entriesProvider.overrideWith((_) => Stream.value(_manyEntries())),
          customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
        ],
        size: const Size(1200, 700),
        head: find.byKey(const Key('entry-e-0')),
        tail: find.byKey(const Key('entry-e-35')),
      );
    });

    testWidgets('#20 PageBody does not re-invoke sliverBuilder on scroll when width is unchanged', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var sliverBuilds = 0;
      await tester.pumpWidget(
        _app(
          PageBody(
            sliverBuilder: (context, maxWidth) {
              sliverBuilds++;
              return [
                SliverList.builder(
                  itemCount: 40,
                  itemBuilder: (_, i) => SizedBox(height: 60, child: Text('Row $i')),
                ),
              ];
            },
          ),
          const [],
          const Size(900, 600),
        ),
      );
      await tester.pumpAndSettle();
      final buildsBeforeScroll = sliverBuilds;

      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pumpAndSettle();

      expect(sliverBuilds, buildsBeforeScroll);
    });

    testWidgets('#22 SliverResponsiveGrid honors WrapAlignment.end and spaceBetween on natural rows', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<List<Rect>> pumpGrid(WrapAlignment alignment) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(const Locale('en')),
            home: Directionality(
              textDirection: TextDirection.ltr,
              child: Scaffold(
                body: CustomScrollView(
                  slivers: [
                    SliverResponsiveGrid(
                      itemCount: 2,
                      maxWidth: 1000,
                      minItemWidth: 280,
                      maxColumns: 3,
                      spacing: 16,
                      equalRowHeights: false,
                      alignment: alignment,
                      itemBuilder: (_, i) => SizedBox(key: ValueKey('grid-item-$alignment-$i'), height: 80),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        return [
          tester.getRect(find.byKey(ValueKey('grid-item-$alignment-0'))),
          tester.getRect(find.byKey(ValueKey('grid-item-$alignment-1'))),
        ];
      }

      final endRects = await pumpGrid(WrapAlignment.end);
      expect(endRects[1].right, closeTo(1000.0, 0.5));
      expect(endRects[0].left, greaterThan(100.0));

      final betweenRects = await pumpGrid(WrapAlignment.spaceBetween);
      expect(betweenRects[0].left, closeTo(0.0, 0.5));
      expect(betweenRects[1].right, closeTo(1000.0, 0.5));
      expect(betweenRects[1].left - betweenRects[0].right, greaterThan(200.0));

      final aroundRects = await pumpGrid(WrapAlignment.spaceAround);
      expect(aroundRects[0].left, greaterThan(50.0));
      expect(aroundRects[1].left - aroundRects[0].right, closeTo(aroundRects[0].left * 2, 1.0));

      final evenlyRects = await pumpGrid(WrapAlignment.spaceEvenly);
      expect(evenlyRects[0].left, closeTo(evenlyRects[1].left - evenlyRects[0].right, 1.0));
    });

    testWidgets('#42 CategoryPage wraps entry and subpage cards in keyed Reveal widgets', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          const CategoryPage(slug: 'virt-cat'),
          [
            rawCategoriesProvider.overrideWith((_) => Stream.value(const [_testCat])),
            entriesProvider.overrideWith((_) => Stream.value(_manyEntries().take(2).toList())),
            customPagesProvider.overrideWithValue(
              AsyncData([
                CustomPage(
                  id: 'cp-1',
                  slug: 'sub-page',
                  titleAr: 'صفحة فرعية',
                  titleEn: 'Sub Page',
                  placement: PagePlacements.section,
                  categoryId: _testCat.id,
                  order: 1,
                  blocks: const [PageBlock(type: 'text', textEn: 'Sub page body')],
                ),
              ]),
            ),
          ],
          const Size(1200, 700),
        ),
      );
      await tester.pumpAndSettle();

      final entryReveal = find.ancestor(
        of: find.byKey(const Key('entry-e-0')),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Reveal' && w.key != null),
      );
      expect(entryReveal, findsOneWidget);

      final pageReveal = find.ancestor(
        of: find.text('Sub Page'),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Reveal' && w.key != null),
      );
      expect(pageReveal, findsOneWidget);
    });
  });
}

Future<void> _expectHighlightMountsTarget(
  WidgetTester tester, {
  required Widget page,
  required List<Override> overrides,
  required Finder target,
  Size size = const Size(1000, 600),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_app(page, overrides, size));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(seconds: 4));
  expect(target, findsOneWidget);
  expect(find.byKey(const Key('highlighted-target')), findsOneWidget);
  expect(_intersectsViewport(tester, target), isTrue);
}

void _registerHighlightDeepLinkTests() {
  group('?highlight=<id> deep links mount and scroll to tail target on all five routes', () {
    testWidgets('/about?highlight=p-tail', (tester) async {
      final longHistory = List.filled(60, 'Long parish history paragraph.').join('\n\n');
      await _expectHighlightMountsTarget(
        tester,
        page: const AboutPage(highlightId: 'p-tail'),
        overrides: [
          settingsProvider.overrideWithStream((_) => Stream.value(
                ChurchSettings(nameAr: 'ك', nameEn: 'C', addressAr: 'ع', addressEn: 'A', historyEn: longHistory),
              )),
          milestonesProvider.overrideWith((_) => Stream.value(const <Milestone>[])),
          saintsProvider.overrideWith((_) => Stream.value(const <Saint>[])),
          priestsProvider.overrideWith((_) => Stream.value(const [Priest(id: 'p-tail', name: 'أبونا', nameEn: 'Fr. Tail')])),
        ],
        target: find.text('Fr. Tail'),
        size: const Size(400, 600),
      );
    });

    testWidgets('/activities?highlight=act-35', (tester) async {
      await _expectHighlightMountsTarget(
        tester,
        page: const ActivitiesPage(highlightId: 'act-35'),
        overrides: [activitiesProvider.overrideWith((_) => Stream.value(_manyActivities()))],
        target: find.text('Activity 35'),
      );
    });

    testWidgets('/church-education?highlight=m-35 on mobile', (tester) async {
      await _expectHighlightMountsTarget(
        tester,
        page: const EducationPage(highlightId: 'm-35'),
        overrides: [meetingsProvider.overrideWith((_) => Stream.value(_manyMeetings()))],
        target: find.text('Meeting 35'),
        size: const Size(390, 600),
      );
    });

    testWidgets('/services?highlight=fac-35', (tester) async {
      await _expectHighlightMountsTarget(
        tester,
        page: const PublicServicesPage(highlightId: 'fac-35'),
        overrides: [facilitiesProvider.overrideWith((_) => Stream.value(_manyFacilities()))],
        target: find.text('Facility 35'),
      );
    });

    testWidgets('/section/virt-cat?highlight=e-35', (tester) async {
      await _expectHighlightMountsTarget(
        tester,
        page: const CategoryPage(slug: 'virt-cat', highlightId: 'e-35'),
        overrides: [
          rawCategoriesProvider.overrideWith((_) => Stream.value(const [_testCat])),
          entriesProvider.overrideWith((_) => Stream.value(_manyEntries())),
          customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
        ],
        target: find.byKey(const Key('entry-e-35')),
      );
    });
  });
}

void main() {
  _registerHighlightTargetTests();
  _registerAboutTests();
  _registerListingVirtualizationTests();
  _registerHighlightDeepLinkTests();
}
