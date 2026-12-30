import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

final _fixedNow = DateTime.utc(2026, 11, 20, 12, 0);

TestAdminBackend _overviewBackend() => TestAdminBackend(
      initialDocs: {
        'settings/features': {
          'liveEnabled': true,
          'liveUrl': 'https://youtube.com/live/church',
          'liveEndsAt': _fixedNow.add(const Duration(hours: 2)),
          'bannerEnabled': true,
          'bannerAr': 'إعلان هام',
          'bannerEn': 'Important notice',
        },
      },
      initialCollections: {
        'alerts': [
          AdminDoc(
            'a1',
            {
              'titleAr': 'تنويه مهم',
              'visible': true,
              'active': true,
              'updatedAt': DateTime.utc(2026, 11, 20, 11, 30),
              'updatedBy': 'servant@church.org',
            },
          ),
        ],
        'priests': [
          AdminDoc(
            'p1',
            {
              'name': 'القمص مكسيموس',
              'status': 'serving',
              'updatedAt': DateTime.utc(2026, 11, 20, 11, 0),
              'updatedBy': 'owner@church.org',
            },
          ),
        ],
        'entries': [
          AdminDoc(
            'e1',
            {
              'titleAr': 'عنصر مخصص',
              'categoryId': 'cat1',
              'updatedAt': DateTime.utc(2026, 11, 20, 10, 30),
              'updatedBy': 'editor@church.org',
            },
          ),
        ],
        'liturgies': [
          AdminDoc(
            'l1',
            {
              'titleAr': 'قداس الجمعة',
              'weekday': 5,
              'time': '07:00',
              'updatedAt': DateTime.utc(2026, 11, 20, 10, 0),
              'updatedBy': 'servant@church.org',
            },
          ),
        ],
        'contact_messages': [
          AdminDoc('m1', {'status': 'new', 'message': 'hello'}),
        ],
      },
    );

void main() {
  group('OverviewScreen craft & layout', () {
    testWidgets('constrains desktop content to maxWidth 1040 centered and scrolls cleanly at 390px', (tester) async {
      _setViewport(tester, const Size(1366, 900));
      final repo = _overviewBackend();
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}, now: () => _fixedNow),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final boxFinder = find.byKey(const ValueKey('overview-content-max-width'));
      expect(boxFinder, findsOneWidget);
      final box = tester.widget<ConstrainedBox>(boxFinder);
      expect(box.constraints.maxWidth, 1040);

      final rect = tester.getRect(boxFinder);
      expect(rect.width, lessThanOrEqualTo(1040.0));
      // Centered horizontally inside 1366px viewport.
      expect((rect.center.dx - 1366 / 2).abs(), lessThan(2.0));
      expect(tester.takeException(), isNull);

      // Mobile 390px viewport fits cleanly without overflow.
      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          key: const ValueKey('mobile-overview'),
          repo: repo,
          role: AdminRoles.owner,
          onOpen: (_) {},
          now: () => _fixedNow,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final mobileRect = tester.getRect(find.byKey(const ValueKey('overview-content-max-width')));
      expect(mobileRect.width, lessThanOrEqualTo(390.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('quick-task grid adapts across 1, 2, and 3 columns with uniform cards and role gating', (tester) async {
      final repo = _overviewBackend();

      // Desktop 1366px -> 3 columns: first 3 cards share the same Y top coordinate.
      _setViewport(tester, const Size(1366, 900));
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}, now: () => _fixedNow),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final liveRect = tester.getRect(find.byKey(const ValueKey('task-live')));
      final alertsRect = tester.getRect(find.byKey(const ValueKey('task-alerts')));
      final bannerRect = tester.getRect(find.byKey(const ValueKey('task-banner')));
      final schedulesRect = tester.getRect(find.byKey(const ValueKey('task-schedules')));

      expect(liveRect.top, closeTo(alertsRect.top, 0.5));
      expect(liveRect.top, closeTo(bannerRect.top, 0.5));
      expect(schedulesRect.top, greaterThan(liveRect.bottom));
      expect(liveRect.width, closeTo(alertsRect.width, 1.0));
      expect(liveRect.height, closeTo(alertsRect.height, 0.5));
      expect(liveRect.height, greaterThanOrEqualTo(48));
      expect(find.byKey(const ValueKey('task-donations')), findsOneWidget);

      // Tablet 600px -> 2 columns: first 2 cards share Y top, 3rd card wraps to row 2.
      _setViewport(tester, const Size(600, 900));
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          key: const ValueKey('tablet-overview'),
          repo: repo,
          role: AdminRoles.editor,
          onOpen: (_) {},
          now: () => _fixedNow,
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      final tLive = tester.getRect(find.byKey(const ValueKey('task-live')));
      final tAlerts = tester.getRect(find.byKey(const ValueKey('task-alerts')));
      final tBanner = tester.getRect(find.byKey(const ValueKey('task-banner')));
      expect(tLive.top, closeTo(tAlerts.top, 0.5));
      expect(tBanner.top, greaterThan(tLive.bottom));
      expect(find.byKey(const ValueKey('task-donations')), findsNothing);

      // Narrow mobile 390px -> 1 column: every card stacked vertically.
      _setViewport(tester, const Size(390, 900));
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          key: const ValueKey('mobile-grid-overview'),
          repo: repo,
          role: AdminRoles.editor,
          onOpen: (_) {},
          now: () => _fixedNow,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final mLive = tester.getRect(find.byKey(const ValueKey('task-live')));
      final mAlerts = tester.getRect(find.byKey(const ValueKey('task-alerts')));
      expect(mAlerts.top, greaterThan(mLive.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('recent edit rows show directional chevron, >=48dp height, and navigate on tap', (tester) async {
      _setViewport(tester, const Size(900, 1200));
      final repo = _overviewBackend();
      final opened = <String>[];

      await tester.pumpWidget(adminTestApp(
        OverviewScreen(repo: repo, role: AdminRoles.editor, onOpen: opened.add, now: () => _fixedNow),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      const cases = [
        ('recent-edit-alerts-a1', 'alerts'),
        ('recent-edit-priests-p1', 'priests'),
        ('recent-edit-entries-e1', 'categories'),
        ('recent-edit-liturgies-l1', 'liturgies'),
      ];

      for (final (rowKey, expectedTarget) in cases) {
        final rowFinder = find.byKey(ValueKey(rowKey));
        expect(rowFinder, findsOneWidget, reason: rowKey);
        await tester.ensureVisible(rowFinder);
        await tester.pumpAndSettle();

        final size = tester.getSize(rowFinder);
        expect(size.height, greaterThanOrEqualTo(48), reason: '$rowKey height');
        expect(
          find.descendant(of: rowFinder, matching: find.byIcon(Icons.chevron_right)),
          findsOneWidget,
          reason: '$rowKey trailing chevron',
        );

        await tester.tap(rowFinder);
        await tester.pump();
        expect(opened.last, expectedTarget, reason: rowKey);
      }
      expect(tester.takeException(), isNull);
    });
  });
}
