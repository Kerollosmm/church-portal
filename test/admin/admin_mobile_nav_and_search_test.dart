import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:church_portal/config/app_config.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_nav_widgets.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => AdminEnvGuard.debugOverride = true);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('Admin mobile bottom bar & nav search helpers', () {
    test('adminMobileBottomDestinations returns top-4 daily items without ownerSettings', _testBottomDestinations);
    test('filterAdminDestinations supports Arabic normalization, English, and role isolation', _testFilterDestinations);
  });

  group('Admin mobile bottom bar widget behavior', () {
    testWidgets('shows 4-item bar with >=48x48 targets at 390px (AR/EN) and omits at 1366px', _testResponsiveVisibility);
    testWidgets('messages bottom-bar badge shows live unread count and hides when zero', _testUnreadBadgeLive);
    testWidgets('tapping bottom-bar items navigates, syncs ?section=, and handles non-top-4 sections', _testNavAndUrlSync);
    testWidgets('hides bottom bar while dirty (UnsavedBar only) or keyboard open, keeps UnsavedGuard', _testUnsavedAndKeyboard);
    testWidgets('renders mobile bottom bar and drawer search cleanly at 320px and 200% text', _testNarrowScaling);
  });

  group('Admin instant bilingual nav search widget behavior', () {
    testWidgets('desktop sidebar filters Arabic/English, hides empty groups, clears & resets', _testDesktopSearch);
    testWidgets('mobile drawer filters, closes on tap, clears transient query, enforces role lock', _testMobileDrawerSearch);
  });
}

void _testBottomDestinations() {
  for (final role in [AdminRoles.editor, AdminRoles.owner]) {
    final items = adminMobileBottomDestinations(role);
    expect(
      items.map((i) => i.dest.section).toList(),
      [AdminSection.overview, AdminSection.liturgies, AdminSection.alerts, AdminSection.messages],
    );
    expect(items.any((i) => i.dest.group == AdminGroup.ownerSettings), isFalse);
  }
}

void _testFilterDestinations() {
  final editor = adminDestinations(AdminRoles.editor);
  final owner = adminDestinations(AdminRoles.owner);

  expect(filterAdminDestinations(editor, 'الْقُدَّاسَات').map((d) => d.id), contains('liturgies'));
  expect(filterAdminDestinations(editor, 'اعلانات').map((d) => d.id), contains('app'));
  expect(filterAdminDestinations(editor, 'رسائل').map((d) => d.id), contains('messages'));
  expect(filterAdminDestinations(editor, 'مواسم').map((d) => d.id), ['seasons']);
  expect(filterAdminDestinations(editor, 'شفعاء').map((d) => d.id), ['saints']);
  expect(filterAdminDestinations(editor, 'liturgies').map((d) => d.id), ['liturgies']);
  expect(filterAdminDestinations(editor, 'messages').map((d) => d.id), ['messages']);
  expect(filterAdminDestinations(editor, 'تبرعات'), isEmpty);
  expect(filterAdminDestinations(editor, 'donations'), isEmpty);
  expect(filterAdminDestinations(editor, 'مشرفون'), isEmpty);
  expect(filterAdminDestinations(owner, 'تبرعات').map((d) => d.id), ['donations']);
  expect(filterAdminDestinations(owner, 'donations').map((d) => d.id), ['donations']);
}

Widget _dashApp(
  AdminBackend repo, {
  String role = AdminRoles.editor,
  Locale locale = const Locale('ar'),
  String initial = 'overview',
}) {
  return ProviderScope(
    child: adminTestApp(
      AdminDashboard(
        key: ValueKey('dash-$role-${locale.languageCode}-$initial'),
        repo: repo,
        uid: 'u1',
        email: 'servant@church.org',
        role: role,
        initial: initial,
        onSignOut: () {},
      ),
      locale: locale,
    ),
  );
}

Future<void> _testResponsiveVisibility(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = TestAdminBackend();

  tester.view.physicalSize = const Size(390, 844);
  for (final (locale, labels) in [
    (const Locale('ar'), ['نظرة عامة', 'القداسات', 'التنويهات', 'الرسائل']),
    (const Locale('en'), ['Overview', 'Liturgies', 'Notices', 'Messages']),
  ]) {
    await tester.pumpWidget(_dashApp(repo, locale: locale));
    await tester.pumpAndSettle();

    const barFinder = ValueKey('admin-mobile-bottom-bar');
    expect(find.byKey(barFinder), findsOneWidget);
    for (final label in labels) {
      expect(find.descendant(of: find.byKey(barFinder), matching: find.text(label)), findsOneWidget);
    }
    for (final id in ['overview', 'liturgies', 'alerts', 'messages']) {
      final size = tester.getSize(find.byKey(ValueKey('bottom-nav-$id')));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  }

  tester.view.physicalSize = const Size(1366, 900);
  await tester.pumpWidget(_dashApp(repo, locale: const Locale('ar')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsNothing);
}

Future<void> _testUnreadBadgeLive(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final streamCtrl = StreamController<List<AdminDoc>>.broadcast();
  addTearDown(streamCtrl.close);
  final repo = _LiveMessagesBackend(streamCtrl.stream);

  await tester.pumpWidget(_dashApp(repo, initial: 'liturgies'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('bottom-nav-messages-badge')), findsNothing);

  streamCtrl.add([
    AdminDoc('m1', {'status': 'new', 'message': 'first'}),
    AdminDoc('m2', {'status': 'new', 'message': 'second'}),
    AdminDoc('m3', {'status': 'done', 'message': 'closed'}),
  ]);
  await tester.pumpAndSettle();

  final badge = find.byKey(const ValueKey('bottom-nav-messages-badge'));
  expect(badge, findsOneWidget);
  expect(find.descendant(of: badge, matching: find.text('2')), findsOneWidget);

  streamCtrl.add([AdminDoc('m3', {'status': 'done', 'message': 'closed'})]);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('bottom-nav-messages-badge')), findsNothing);
}

void _expectBottomBarSelection(WidgetTester tester, {String? selectedId}) {
  for (final id in ['overview', 'liturgies', 'alerts', 'messages']) {
    final data = tester.getSemantics(find.byKey(ValueKey('bottom-nav-$id'))).getSemanticsData();
    expect(
      data.flagsCollection.isSelected,
      id == selectedId ? Tristate.isTrue : Tristate.isFalse,
      reason: 'bottom-nav-$id selected mismatch (expected $selectedId)',
    );
  }
}

GoRouter _buildAdminRouter(AdminBackend repo) => GoRouter(
  initialLocation: AppConfig.adminPath,
  routes: [
    GoRoute(
      path: AppConfig.adminPath,
      builder: (_, _) => AdminDashboard(
        repo: repo,
        uid: 'u1',
        email: 'servant@church.org',
        role: AdminRoles.editor,
        onSignOut: () {},
      ),
    ),
  ],
);

Future<void> _testNavAndUrlSync(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final router = _buildAdminRouter(TestAdminBackend());
  addTearDown(router.dispose);

  final semantics = tester.ensureSemantics();
  try {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
      ),
    ));
    await tester.pumpAndSettle();
    _expectBottomBarSelection(tester, selectedId: 'overview');

    await tester.tap(find.byKey(const ValueKey('bottom-nav-liturgies')));
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.queryParameters['section'], 'liturgies');
    expect(find.byType(CollectionListScreen), findsOneWidget);
    _expectBottomBarSelection(tester, selectedId: 'liturgies');

    await tester.tap(find.byKey(const ValueKey('bottom-nav-messages')));
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.queryParameters['section'], 'messages');
    expect(find.byType(MessagesScreen), findsOneWidget);
    _expectBottomBarSelection(tester, selectedId: 'messages');

    // Non-top-4 section via URL: bottom bar stays visible and exposes NO selected destination.
    router.go('${AppConfig.adminPath}?section=meetings');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsOneWidget);
    _expectBottomBarSelection(tester, selectedId: null);

    // 1-tap return to Overview from non-top-4 section restores Overview selected semantics.
    await tester.tap(find.byKey(const ValueKey('bottom-nav-overview')));
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.queryParameters['section'], isNull);
    expect(find.byType(OverviewScreen), findsOneWidget);
    _expectBottomBarSelection(tester, selectedId: 'overview');
  } finally {
    semantics.dispose();
  }
}

Future<void> _testUnsavedAndKeyboard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = TestAdminBackend(initialDocs: {
    'settings/features': {'bannerAr': 'إعلان قديم', 'bannerEn': 'Old banner', 'bannerOn': true},
  });
  await tester.pumpWidget(_dashApp(repo, initial: 'banner'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsOneWidget);

  // Edit banner field -> UnsavedBar appears and mobile bottom bar hides.
  await tester.enterText(find.byType(TextFormField).first, 'إعلان محدث');
  await tester.pumpAndSettle();
  expect(find.byType(UnsavedBar), findsOneWidget);
  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
  expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsNothing);

  // Attempting to leave via drawer still triggers UnsavedGuard discard confirmation.
  tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('nav-liturgies')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-keep')));
  await tester.pumpAndSettle();
  tester.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

  // Discard changes -> UnsavedBar hides and mobile bottom bar returns.
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('discard-confirm')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsOneWidget);

  // Soft keyboard open -> mobile bottom bar hides.
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsNothing);
}

Future<void> _testDesktopSearch(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = TestAdminBackend();
  await tester.pumpWidget(_dashApp(repo, role: AdminRoles.owner, locale: const Locale('ar')));
  await tester.pumpAndSettle();

  final field = find.byKey(const ValueKey('nav-search-field'));
  expect(field, findsOneWidget);
  expect(find.byKey(const ValueKey('nav-search-clear')), findsNothing);

  // Arabic Alef-variant normalization: 'اعلانات' matches 'الإعلانات والإشعارات' (app).
  await tester.enterText(field, 'اعلانات');
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-app')), findsOneWidget);
  expect(find.byKey(const ValueKey('nav-group-announcements')), findsOneWidget);
  expect(find.byKey(const ValueKey('nav-group-schedule')), findsNothing);
  expect(find.byKey(const ValueKey('nav-liturgies')), findsNothing);

  // Clear button >= 48x48 restores all groups.
  final clearBtn = find.byKey(const ValueKey('nav-search-clear'));
  expect(tester.getSize(clearBtn).width, greaterThanOrEqualTo(48));
  expect(tester.getSize(clearBtn).height, greaterThanOrEqualTo(48));
  await tester.tap(clearBtn);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-group-schedule')), findsOneWidget);

  // English query works in Arabic UI too; owner sees donations.
  await tester.enterText(field, 'donations');
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-donations')), findsOneWidget);
  expect(find.byKey(const ValueKey('nav-group-ownerSettings')), findsOneWidget);

  // Non-matching query shows empty state with 1-tap reset button >= 48x48.
  await tester.enterText(field, 'zzzz-no-match');
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-search-empty')), findsOneWidget);
  final resetBtn = find.byKey(const ValueKey('nav-search-reset'));
  expect(tester.getSize(resetBtn).height, greaterThanOrEqualTo(48));
  await tester.tap(resetBtn);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-liturgies')), findsOneWidget);
}

Future<void> _testMobileDrawerSearch(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = TestAdminBackend();
  await tester.pumpWidget(_dashApp(repo, role: AdminRoles.editor, locale: const Locale('ar')));
  await tester.pumpAndSettle();

  tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
  await tester.pumpAndSettle();

  // Editor searching owner-only term 'تبرعات' gets empty state and zero ownerSettings items.
  await tester.enterText(find.byKey(const ValueKey('nav-search-field')), 'تبرعات');
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-search-empty')), findsOneWidget);
  expect(find.byKey(const ValueKey('nav-donations')), findsNothing);

  // Search 'شفعاء' -> tap matching section -> navigates & closes drawer.
  await tester.enterText(find.byKey(const ValueKey('nav-search-field')), 'شفعاء');
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-saints')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('nav-saints')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nav-search-field')), findsNothing);
  expect(find.byType(CollectionListScreen), findsOneWidget);

  // Reopen drawer -> transient search text is cleared.
  tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
  await tester.pumpAndSettle();
  final tf = tester.widget<TextField>(find.byKey(const ValueKey('nav-search-field')));
  expect(tf.controller!.text, isEmpty);
}

Future<void> _testNarrowScaling(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final repo = TestAdminBackend(initialCollections: {
    'contact_messages': [AdminDoc('m1', {'status': 'new', 'message': 'hi'})],
  });
  for (final locale in [const Locale('ar'), const Locale('en')]) {
    await tester.pumpWidget(_dashApp(repo, locale: locale));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-mobile-bottom-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-search-field')), findsOneWidget);
    expect(tester.takeException(), isNull);
  }
}

class _LiveMessagesBackend extends TestAdminBackend {
  final Stream<List<AdminDoc>> _messagesStream;
  _LiveMessagesBackend(this._messagesStream);

  @override
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) => _messagesStream;
}
