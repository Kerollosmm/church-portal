import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _CountingBackend extends TestAdminBackend {
  final List<String> watchedCollections = [];
  final List<String> watchedDocs = [];
  int openMessageWatches = 0;

  _CountingBackend({super.initialCollections, super.initialDocs});

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    watchedCollections.add(collection);
    return super.watch(collection);
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    watchedDocs.add(path);
    return super.watchDoc(path);
  }

  @override
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) {
    openMessageWatches++;
    return super.watchOpenMessages(limit: limit);
  }
}

void _setViewport(WidgetTester tester, Size size, {double textScale = 1.0}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

final _fixedNow = DateTime.utc(2026, 11, 14, 12, 0);

_CountingBackend _activeBadgesBackend({int unreadCount = 3}) => _CountingBackend(
      initialDocs: {
        'settings/features': {
          'liveEnabled': true,
          'liveUrl': 'https://youtube.com/live/church',
          'liveEndsAt': _fixedNow.add(const Duration(hours: 2)),
          'bannerEnabled': true,
          'bannerAr': 'قداس العيد غدًا السابعة صباحًا',
          'bannerEn': 'Feast liturgy tomorrow at 7 AM',
        },
      },
      initialCollections: {
        'alerts': [
          AdminDoc('a-active-1', {'titleAr': 'تنويه ١', 'visible': true, 'active': true}),
          AdminDoc('a-active-2', {
            'titleAr': 'تنويه ٢',
            'visible': true,
            'active': true,
            'startsAt': _fixedNow.subtract(const Duration(hours: 1)),
            'endsAt': _fixedNow.add(const Duration(hours: 3)),
          }),
          AdminDoc('a-hidden', {'titleAr': 'مخفي', 'visible': false, 'active': true}),
          AdminDoc('a-inactive', {'titleAr': 'موقوف', 'visible': true, 'active': false}),
          AdminDoc('a-future', {
            'titleAr': 'مستقبلي',
            'visible': true,
            'active': true,
            'startsAt': _fixedNow.add(const Duration(hours: 1)),
          }),
          AdminDoc('a-expired', {
            'titleAr': 'منتهي',
            'visible': true,
            'active': true,
            'endsAt': _fixedNow.subtract(const Duration(minutes: 1)),
          }),
          AdminDoc('a-deleted', {
            'titleAr': 'محذوف',
            'visible': true,
            'active': true,
            'deletedAt': _fixedNow,
          }),
        ],
        'contact_messages': [
          for (var i = 0; i < unreadCount; i++) AdminDoc('m$i', {'status': 'new', 'message': 'msg $i'}),
          AdminDoc('m-done', {'status': 'done', 'message': 'closed'}),
          AdminDoc('m-deleted', {'status': 'new', 'message': 'trashed', 'deletedAt': _fixedNow}),
        ],
      },
    );

Future<void> _verifyTouchTargetsAndWrap(WidgetTester tester, Locale locale) async {
  _setViewport(tester, const Size(390, 900), textScale: 2.0);
  final repo = _activeBadgesBackend(unreadCount: 12);
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}, now: () => _fixedNow),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  const keys = [
    'task-live',
    'task-alerts',
    'task-banner',
    'task-schedules',
    'task-announcement',
    'task-inbox',
    'task-service',
    'task-priest',
    'task-donations',
  ];
  final undersized = <String>[];
  for (final k in keys) {
    final size = tester.getSize(find.byKey(ValueKey(k)));
    if (size.width < 48 || size.height < 48) undersized.add('$k:${size.width}x${size.height}');
  }
  expect(
    {'undersized': undersized, 'hasWrap': find.byKey(const ValueKey('quick-tasks')).evaluate().length, 'err': tester.takeException()},
    {'undersized': <String>[], 'hasWrap': 1, 'err': null},
  );
}

Future<void> _verifyActiveBadgesAndZeroNewListeners(WidgetTester tester, Locale locale) async {
  _setViewport(tester, const Size(1366, 900));
  final repo = _activeBadgesBackend(unreadCount: 4);
  final opened = <String>[];
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(repo: repo, role: AdminRoles.editor, onOpen: opened.add, now: () => _fixedNow),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  final expectedLive = locale.languageCode == 'ar' ? 'مباشر' : 'Live';
  final expectedBanner = locale.languageCode == 'ar' ? 'مفعّل' : 'On';
  for (final k in const ['task-live', 'task-alerts', 'task-banner', 'task-inbox']) {
    final finder = find.byKey(ValueKey(k));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }
  expect(
    {
      'liveText': find.descendant(of: find.byKey(const ValueKey('task-live-badge')), matching: find.text(expectedLive)).evaluate().length,
      'alertsText': find.descendant(of: find.byKey(const ValueKey('task-alerts-badge')), matching: find.text('2')).evaluate().length,
      'bannerText': find.descendant(of: find.byKey(const ValueKey('task-banner-badge')), matching: find.text(expectedBanner)).evaluate().length,
      'inboxText': find.descendant(of: find.byKey(const ValueKey('task-inbox-badge')), matching: find.text('4')).evaluate().length,
      'donationsHidden': find.byKey(const ValueKey('task-donations')).evaluate().isEmpty,
      'opened': opened,
      'mutations': repo.docSaves.length + repo.savedDocs.length + repo.updates.length + repo.deletedIds.length,
      'docListeners': repo.watchedDocs,
      'openMsgListeners': repo.openMessageWatches,
      'colListeners': repo.watchedCollections.length,
    },
    {
      'liveText': 1,
      'alertsText': 1,
      'bannerText': 1,
      'inboxText': 1,
      'donationsHidden': true,
      'opened': ['today', 'alerts', 'banner', 'messages'],
      'mutations': 0,
      'docListeners': ['settings/features'],
      'openMsgListeners': 1,
      'colListeners': adminCollections.map((c) => c.name).toSet().length + 1,
    },
  );
}

Future<void> _verifyInactiveAndCapBadges(WidgetTester tester) async {
  _setViewport(tester, const Size(900, 900));
  final inactiveRepo = _CountingBackend(
    initialDocs: {
      'settings/features': {
        'liveEnabled': true,
        'liveUrl': '',
        'bannerEnabled': true,
        'bannerAr': '',
        'bannerEn': '',
      },
    },
    initialCollections: {
      'alerts': [AdminDoc('a1', {'titleAr': 'موقوف', 'visible': true, 'active': false})],
      'contact_messages': [AdminDoc('m1', {'status': 'done', 'message': 'done'})],
    },
  );
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(repo: inactiveRepo, role: AdminRoles.editor, onOpen: (_) {}, now: () => _fixedNow),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  final hiddenCount = [
    'task-live-badge',
    'task-alerts-badge',
    'task-banner-badge',
    'task-inbox-badge',
  ].where((k) => find.byKey(ValueKey(k)).evaluate().isNotEmpty).length;

  final cappedRepo = _activeBadgesBackend(unreadCount: 62);
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(key: const ValueKey('capped'), repo: cappedRepo, role: AdminRoles.owner, onOpen: (_) {}, now: () => _fixedNow),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(
    {
      'hiddenCountWhenInactive': hiddenCount,
      'cappedInboxText': find.descendant(of: find.byKey(const ValueKey('task-inbox-badge')), matching: find.text('50+')).evaluate().length,
      'ownerDonationsVisible': find.byKey(const ValueKey('task-donations')).evaluate().length,
    },
    {
      'hiddenCountWhenInactive': 0,
      'cappedInboxText': 1,
      'ownerDonationsVisible': 1,
    },
  );
}

Future<void> _verifySharedFeedAndLiveExpiry(WidgetTester tester) async {
  _setViewport(tester, const Size(900, 900));
  var fakeNow = _fixedNow;
  final repo = _CountingBackend(
    initialDocs: {
      'settings/features': {
        'liveEnabled': true,
        'liveUrl': 'https://youtube.com/live/church',
        'liveEndsAt': fakeNow.add(const Duration(seconds: 30)),
      },
    },
    initialCollections: {
      'contact_messages': [
        for (var i = 0; i < 55; i++) AdminDoc('m$i', {'status': 'new', 'message': 'msg $i'}),
      ],
    },
  );
  final feed = MessagesFeed(repo);
  addTearDown(feed.dispose);

  await tester.pumpWidget(adminTestApp(
    MessagesFeedScope(
      feed: feed,
      child: OverviewScreen(repo: repo, role: AdminRoles.editor, onOpen: (_) {}, now: () => fakeNow),
    ),
    locale: const Locale('ar'),
  ));
  await tester.pump();
  await tester.pump();

  final liveBefore = find.byKey(const ValueKey('task-live-badge')).evaluate().length;
  final inboxBefore =
      find.descendant(of: find.byKey(const ValueKey('task-inbox-badge')), matching: find.text('50+')).evaluate().length;

  fakeNow = fakeNow.add(const Duration(seconds: 35));
  await tester.pump(const Duration(seconds: 35));

  expect(
    {
      'liveBefore': liveBefore,
      'liveAfter': find.byKey(const ValueKey('task-live-badge')).evaluate().length,
      'inboxBefore': inboxBefore,
      'openMsgListeners': repo.openMessageWatches,
    },
    {'liveBefore': 1, 'liveAfter': 0, 'inboxBefore': 1, 'openMsgListeners': 1},
  );
}

void main() {
  testWidgets('quick task buttons meet >=48x48 targets and wrap cleanly at 390px / 200% text (AR RTL)',
      (t) => _verifyTouchTargetsAndWrap(t, const Locale('ar')));
  testWidgets('quick task buttons meet >=48x48 targets and wrap cleanly at 390px / 200% text (EN LTR)',
      (t) => _verifyTouchTargetsAndWrap(t, const Locale('en')));
  testWidgets('read-only badges render from existing streams with zero writes or extra listeners (AR)',
      (t) => _verifyActiveBadgesAndZeroNewListeners(t, const Locale('ar')));
  testWidgets('read-only badges render from existing streams with zero writes or extra listeners (EN)',
      (t) => _verifyActiveBadgesAndZeroNewListeners(t, const Locale('en')));
  testWidgets('badges hide when inactive, cap inbox unread at 50+, and gate donations to owner',
      _verifyInactiveAndCapBadges);
  testWidgets('reuses shared MessagesFeedScope with 1 listener and clears live badge after liveEndsAt',
      _verifySharedFeedAndLiveExpiry);
}
