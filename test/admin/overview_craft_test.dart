import 'dart:ui' show SemanticsAction, Tristate;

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

Future<void> _pumpOverview(
  WidgetTester tester, {
  required TestAdminBackend repo,
  required Size size,
  String role = AdminRoles.owner,
  Locale locale = const Locale('ar'),
  ValueChanged<String>? onOpen,
  Key? key,
}) async {
  _setViewport(tester, size);
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(
      key: key,
      repo: repo,
      role: role,
      onOpen: onOpen ?? (_) {},
      now: () => _fixedNow,
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();
}

Map<String, List<AdminDoc>> _overviewCollections() => {
      'alerts': [
        AdminDoc('a1', {
          'titleAr': 'تنويه مهم',
          'visible': true,
          'active': true,
          'updatedAt': DateTime.utc(2026, 11, 20, 11, 30),
          'updatedBy': 'servant@church.org',
        }),
      ],
      'priests': [
        AdminDoc('p1', {
          'name': 'القمص مكسيموس',
          'status': 'serving',
          'updatedAt': DateTime.utc(2026, 11, 20, 11, 0),
          'updatedBy': 'owner@church.org',
        }),
      ],
      'entries': [
        AdminDoc('e1', {
          'titleAr': 'عنصر مخصص',
          'categoryId': 'cat1',
          'updatedAt': DateTime.utc(2026, 11, 20, 10, 30),
          'updatedBy': 'editor@church.org',
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {
          'titleAr': 'قداس الجمعة',
          'weekday': 5,
          'time': '07:00',
          'updatedAt': DateTime.utc(2026, 11, 20, 10, 0),
          'updatedBy': 'servant@church.org',
        }),
      ],
      'contact_messages': [
        AdminDoc('m1', {'status': 'new', 'message': 'hello'}),
      ],
    };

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
      initialCollections: _overviewCollections(),
    );

Future<void> _verifyDesktopAndMobileConstraints(WidgetTester tester) async {
  final repo = _overviewBackend();
  await _pumpOverview(tester, repo: repo, size: const Size(1366, 900));

  final boxFinder = find.byKey(const ValueKey('overview-content-max-width'));
  expect(boxFinder, findsOneWidget);
  expect(tester.widget<ConstrainedBox>(boxFinder).constraints.maxWidth, 1040);

  final rect = tester.getRect(boxFinder);
  expect(rect.width, lessThanOrEqualTo(1040.0));
  // Centered horizontally inside 1366px viewport.
  expect((rect.center.dx - 1366 / 2).abs(), lessThan(2.0));
  expect(tester.takeException(), isNull);

  // Mobile 390px viewport fits cleanly without overflow.
  await _pumpOverview(
    tester,
    repo: repo,
    size: const Size(390, 844),
    key: const ValueKey('mobile-overview'),
  );

  final mobileRect = tester.getRect(find.byKey(const ValueKey('overview-content-max-width')));
  expect(mobileRect.width, lessThanOrEqualTo(390.0));
  expect(tester.takeException(), isNull);
}

Future<void> _verifyQuickTaskGrid(WidgetTester tester) async {
  final repo = _overviewBackend();

  // Desktop 1366px -> 3 columns: first 3 cards share the same Y top coordinate.
  await _pumpOverview(tester, repo: repo, size: const Size(1366, 900));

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
  await _pumpOverview(
    tester,
    repo: repo,
    size: const Size(600, 900),
    role: AdminRoles.editor,
    locale: const Locale('en'),
    key: const ValueKey('tablet-overview'),
  );

  final tLive = tester.getRect(find.byKey(const ValueKey('task-live')));
  final tAlerts = tester.getRect(find.byKey(const ValueKey('task-alerts')));
  final tBanner = tester.getRect(find.byKey(const ValueKey('task-banner')));
  expect(tLive.top, closeTo(tAlerts.top, 0.5));
  expect(tBanner.top, greaterThan(tLive.bottom));
  expect(find.byKey(const ValueKey('task-donations')), findsNothing);

  // Narrow mobile 390px -> 1 column: every card stacked vertically.
  await _pumpOverview(
    tester,
    repo: repo,
    size: const Size(390, 900),
    role: AdminRoles.editor,
    key: const ValueKey('mobile-grid-overview'),
  );

  final mLive = tester.getRect(find.byKey(const ValueKey('task-live')));
  final mAlerts = tester.getRect(find.byKey(const ValueKey('task-alerts')));
  expect(mAlerts.top, greaterThan(mLive.bottom));
  expect(tester.takeException(), isNull);
}

Future<void> _verifyRecentEditNavigation(WidgetTester tester) async {
  final repo = _overviewBackend();
  final opened = <String>[];

  await _pumpOverview(
    tester,
    repo: repo,
    size: const Size(900, 1200),
    role: AdminRoles.editor,
    onOpen: opened.add,
  );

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

    expect(tester.getSize(rowFinder).height, greaterThanOrEqualTo(48), reason: '$rowKey height');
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
}

Future<void> _verifyQuickTaskSemantics(WidgetTester tester) async {
  final handle = tester.ensureSemantics();
  try {
    final opened = <String>[];
    await _pumpOverview(
      tester,
      repo: _overviewBackend(),
      size: const Size(1366, 900),
      locale: const Locale('en'),
      onOpen: opened.add,
    );

    // Badged quick-task card preserves button role, enabled state, tap action, label, and badge.
    final alertsFinder = find.byKey(const ValueKey('task-alerts'));
    final alertsData = tester.getSemantics(alertsFinder).getSemanticsData();
    expect(alertsData.flagsCollection.isButton, isTrue);
    expect(alertsData.flagsCollection.isEnabled, Tristate.isTrue);
    expect(alertsData.hasAction(SemanticsAction.tap), isTrue);
    expect(alertsData.label, contains('+ Urgent alert'));
    expect(alertsData.label, contains('1 active'));
    expect(find.byKey(const ValueKey('task-alerts-badge')), findsOneWidget);
    await tester.tap(alertsFinder);
    await tester.pump();
    expect(opened.last, 'alerts');

    // Unbadged quick-task card preserves button role, enabled state, tap action, and label.
    final schedulesFinder = find.byKey(const ValueKey('task-schedules'));
    final schedulesData = tester.getSemantics(schedulesFinder).getSemanticsData();
    expect(schedulesData.flagsCollection.isButton, isTrue);
    expect(schedulesData.flagsCollection.isEnabled, Tristate.isTrue);
    expect(schedulesData.hasAction(SemanticsAction.tap), isTrue);
    expect(schedulesData.label, 'Edit schedules');
    await tester.tap(schedulesFinder);
    await tester.pump();
    expect(opened.last, 'liturgies');
    expect(tester.takeException(), isNull);
  } finally {
    handle.dispose();
  }
}

void main() {
  group('OverviewScreen craft & layout', () {
    testWidgets(
      'constrains desktop content to maxWidth 1040 centered and scrolls cleanly at 390px',
      _verifyDesktopAndMobileConstraints,
    );
    testWidgets(
      'quick-task grid adapts across 1, 2, and 3 columns with uniform cards and role gating',
      _verifyQuickTaskGrid,
    );
    testWidgets(
      'quick-task cards expose button semantics for badged and unbadged actions',
      _verifyQuickTaskSemantics,
    );
    testWidgets(
      'recent edit rows show directional chevron, >=48dp height, and navigate on tap',
      _verifyRecentEditNavigation,
    );
  });
}
