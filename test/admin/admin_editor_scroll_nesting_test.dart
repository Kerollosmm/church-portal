import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_section_card.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/screen_header.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

TestAdminBackend _makeRepo() => TestAdminBackend(
      initialDocs: {
        'settings/features': {
          ...FeatureSettings.defaults.toMap(),
          'englishEnabled': true,
          'bannerEnabled': true,
          'bannerAr': 'إعلان تجريبي للتمرير على شاشة سطح المكتب',
          'bannerEn': 'Sample banner announcement for desktop scroll testing',
          'bannerLink': '/mass-schedule',
          'updatedAt': DateTime.utc(2026, 11, 1),
          'updatedBy': 'owner@church.org',
        },
        'settings/church': {
          'nameAr': 'كنيسة القديسين مكسيموس ودوماديوس',
          'heroImageUrl': '',
        },
        'settings/notifications': {
          'enabled': true,
          'updatedAt': DateTime.utc(2026, 11, 1),
        },
      },
    );

Future<void> _sendWheelScroll(WidgetTester tester, Offset position, double dy) async {
  final pointer = TestPointer(1, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(pointer.hover(position));
  await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
  await tester.pumpAndSettle();
}

Future<void> _verifySideMarginScroll(
  WidgetTester tester, {
  required ScrollableState scrollable,
  double y = 450,
}) async {
  expect(scrollable.position.maxScrollExtent, greaterThan(0),
      reason: 'Screen must have scrollable vertical overflow to verify scrolling');
  expect(scrollable.position.pixels, 0);

  // 1. Left side margin (x=40) drag gesture.
  await tester.dragFrom(Offset(40, y), const Offset(0, -60));
  await tester.pumpAndSettle();
  final afterDrag = scrollable.position.pixels;
  expect(afterDrag, greaterThan(0), reason: 'Drag at left side margin x=40 should scroll');

  // 2. Left side margin (x=40) mouse-wheel PointerScrollEvent.
  await _sendWheelScroll(tester, Offset(40, y), 50);
  final afterLeftWheel = scrollable.position.pixels;
  expect(afterLeftWheel, greaterThan(afterDrag),
      reason: 'Mouse wheel at left side margin x=40 should scroll');

  // 3. Right side margin (x=1320) mouse-wheel PointerScrollEvent.
  await _sendWheelScroll(tester, Offset(1320, y), 50);
  final afterRightWheel = scrollable.position.pixels;
  expect(afterRightWheel, greaterThan(afterLeftWheel),
      reason: 'Mouse wheel at right side margin x=1320 should scroll');
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Admin editor scaffolds: desktop 1366px side-margin scroll & centered columns', () {
    testWidgets('DocEditor spans 1366px, centers column at <= 760px, and scrolls from x=40 & x=1320',
        (tester) async {
      _setViewport(tester, 1366, 900);
      final def = collectionById('meetings')!;

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            key: ValueKey('doc-editor-${locale.languageCode}'),
            title: 'تعديل اجتماع',
            def: def,
            fields: def.fields,
            englishEnabled: true,
            data: const {
              'titleAr': 'اجتماع الشباب',
              'titleEn': 'Youth Meeting',
              'descAr': 'وصف تفصيلي للاجتماع الأسبوعي',
              'descEn': 'Detailed description for the weekly meeting',
              'visible': true,
            },
            onSave: (_) async {},
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        final scrollFinder = find.byType(SingleChildScrollView).first;
        expect(tester.getRect(scrollFinder).width, closeTo(1366, 1));

        final innerColumnRect = tester.getRect(
          find.descendant(of: scrollFinder, matching: find.byType(Column)).first,
        );
        expect(innerColumnRect.width, lessThanOrEqualTo(760));
        expect(innerColumnRect.left, greaterThan(250));

        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: scrollFinder, matching: find.byType(Scrollable)).first,
        );
        await _verifySideMarginScroll(tester, scrollable: scrollable);
      }
    });

    testWidgets('FeaturesEditor (FeaturesEditorScaffold NestedScrollView) scrolls from x=40 & x=1320',
        (tester) async {
      _setViewport(tester, 1366, 900);
      final repo = _makeRepo();

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(adminTestApp(
          FeaturesScreen(
            key: ValueKey('features-screen-${locale.languageCode}'),
            repo: repo,
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        final nestedFinder = find.byType(NestedScrollView).first;
        expect(tester.getRect(nestedFinder).width, closeTo(1366, 1));

        final headerRect = tester.getRect(find.byType(AdminScreenHeader).first);
        expect(headerRect.width, lessThanOrEqualTo(820));
        expect(headerRect.left, greaterThan(200));

        final tabBarRect = tester.getRect(find.byType(TabBar).first);
        expect(tabBarRect.width, lessThanOrEqualTo(820 + 1));
        expect(tabBarRect.left, greaterThan(200));

        final cardRect = tester.getRect(find.byType(AdminSectionCard).first);
        expect(cardRect.width, lessThanOrEqualTo(820));
        expect(cardRect.left, greaterThan(200));

        final tabSingleChild = find
            .descendant(
              of: find.byType(TabBarView).first,
              matching: find.byType(SingleChildScrollView),
            )
            .first;
        expect(tester.getRect(tabSingleChild).width, closeTo(1366, 1));
        final tabScroll = tester.state<ScrollableState>(
          find.descendant(of: tabSingleChild, matching: find.byType(Scrollable)).first,
        );
        final nestedOuterScroll = tester.state<ScrollableState>(
          find.descendant(of: nestedFinder, matching: find.byType(Scrollable)).first,
        );

        // NestedScrollView coordinates outer header scroll + inner tab scroll.
        double totalPixels() => nestedOuterScroll.position.pixels + tabScroll.position.pixels;
        expect(totalPixels(), 0);

        await tester.dragFrom(const Offset(40, 450), const Offset(0, -200));
        await tester.pumpAndSettle();
        final afterDrag = totalPixels();
        expect(afterDrag, greaterThan(0));

        await _sendWheelScroll(tester, const Offset(40, 450), 120);
        final afterLeftWheel = totalPixels();
        expect(afterLeftWheel, greaterThan(afterDrag));

        await _sendWheelScroll(tester, const Offset(1320, 450), 120);
        expect(totalPixels(), greaterThan(afterLeftWheel));
      }
    });

    testWidgets('BannerEditor (FeaturesEditorScaffold ListView) spans 1366px and scrolls from x=40 & x=1320',
        (tester) async {
      // BannerEditor has a single card; at 1366x600 it reliably overflows vertically while preserving 1366px desktop width.
      _setViewport(tester, 1366, 600);
      final repo = _makeRepo();

      await tester.pumpWidget(adminTestApp(
        BannerScreen(repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final listFinder = find.byType(ListView).first;
      expect(tester.getRect(listFinder).width, closeTo(1366, 1));

      final cardRect = tester.getRect(find.byType(AdminSectionCard).first);
      expect(cardRect.width, lessThanOrEqualTo(820));
      expect(cardRect.left, greaterThan(200));

      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: listFinder, matching: find.byType(Scrollable)).first,
      );
      await _verifySideMarginScroll(tester, scrollable: scrollable, y: 300);
    });

    testWidgets('AppearanceEditor (FeaturesEditorScaffold ListView) spans 1366px and scrolls from x=40 & x=1320',
        (tester) async {
      _setViewport(tester, 1366, 900);
      final repo = _makeRepo();

      await tester.pumpWidget(adminTestApp(
        AppearanceScreen(repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final listFinder = find.byType(ListView).first;
      expect(tester.getRect(listFinder).width, closeTo(1366, 1));

      final cardRect = tester.getRect(find.byType(AdminSectionCard).first);
      expect(cardRect.width, lessThanOrEqualTo(820));
      expect(cardRect.left, greaterThan(200));

      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: listFinder, matching: find.byType(Scrollable)).first,
      );
      await _verifySideMarginScroll(tester, scrollable: scrollable);
    });

    testWidgets('NotificationsAdminSection spans 1366px, centers column at <= 760px, and scrolls from x=40 & x=1320',
        (tester) async {
      _setViewport(tester, 1366, 900);
      final repo = _makeRepo();

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(adminTestApp(
          NotificationsAdminSection(
            key: ValueKey('notif-admin-${locale.languageCode}'),
            repo: repo,
            role: 'owner',
            showTechnical: true,
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        final scrollFinder = find.byKey(const ValueKey('notifications-admin-list'));
        expect(tester.getRect(scrollFinder).width, closeTo(1366, 1));

        final innerColumnRect = tester.getRect(
          find.descendant(of: scrollFinder, matching: find.byType(Column)).first,
        );
        expect(innerColumnRect.width, lessThanOrEqualTo(760));
        expect(innerColumnRect.left, greaterThan(250));

        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: scrollFinder, matching: find.byType(Scrollable)).first,
        );
        await _verifySideMarginScroll(tester, scrollable: scrollable);
      }
    });

    testWidgets('AdvancedOwnerScreen system tab spans 1366px, centers cards at <= 760px, and scrolls from x=40 & x=1320',
        (tester) async {
      _setViewport(tester, 1366, 900);
      final repo = _makeRepo();

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(adminTestApp(
          AdvancedOwnerScreen(
            key: ValueKey('adv-owner-${locale.languageCode}'),
            repo: repo,
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        final listFinder = find.byType(ListView).first;
        expect(tester.getRect(listFinder).width, closeTo(1366, 1));

        final cardRect = tester.getRect(find.byType(AdminSectionCard).first);
        expect(cardRect.width, lessThanOrEqualTo(760));
        expect(cardRect.left, greaterThan(250));

        final nestedOuterScroll = tester.state<ScrollableState>(
          find.descendant(of: find.byType(NestedScrollView).first, matching: find.byType(Scrollable)).first,
        );
        final listScroll = tester.state<ScrollableState>(
          find.descendant(of: listFinder, matching: find.byType(Scrollable)).first,
        );

        double totalPixels() => nestedOuterScroll.position.pixels + listScroll.position.pixels;
        expect(totalPixels(), 0);

        await tester.dragFrom(const Offset(40, 450), const Offset(0, -200));
        await tester.pumpAndSettle();
        final afterDrag = totalPixels();
        expect(afterDrag, greaterThan(0));

        await _sendWheelScroll(tester, const Offset(40, 450), 120);
        final afterLeftWheel = totalPixels();
        expect(afterLeftWheel, greaterThan(afterDrag));

        await _sendWheelScroll(tester, const Offset(1320, 450), 120);
        expect(totalPixels(), greaterThan(afterLeftWheel));
      }
    });
  });

  group('Admin editor scaffolds: 390px mobile Arabic RTL has no horizontal overflow', () {
    testWidgets('All four admin editor scaffolds render cleanly at 390x844 Arabic RTL', (tester) async {
      _setViewport(tester, 390, 844);
      final repo = _makeRepo();
      final def = collectionById('meetings')!;

      final screens = <Widget>[
        DocEditor(
          title: 'تعديل اجتماع',
          def: def,
          fields: def.fields,
          data: const {'titleAr': 'اجتماع الشباب', 'visible': true},
          onSave: (_) async {},
        ),
        FeaturesScreen(repo: repo),
        BannerScreen(repo: repo),
        AppearanceScreen(repo: repo),
        NotificationsAdminSection(repo: repo, role: 'owner', showTechnical: true),
        AdvancedOwnerScreen(repo: repo),
      ];

      for (final screen in screens) {
        await tester.pumpWidget(adminTestApp(screen, locale: const Locale('ar')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
