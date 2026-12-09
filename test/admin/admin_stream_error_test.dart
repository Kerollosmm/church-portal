import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_stream_error.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _ErrorRetryBackend extends TestAdminBackend {
  final Stream<List<AdminDoc>>? Function(String collection)? onWatch;
  final Stream<List<AdminDoc>>? Function(String collection, int limit)? onWatchLatest;
  final Stream<List<AdminDoc>>? Function(String collection, int limit)? onWatchDeleted;
  final Stream<AdminDoc?>? Function(String path)? onWatchDoc;
  int getRevisionCalls = 0;

  _ErrorRetryBackend({
    super.initialCollections,
    super.initialDocs,
    this.onWatch,
    this.onWatchLatest,
    this.onWatchDeleted,
    this.onWatchDoc,
  });

  @override
  Stream<List<AdminDoc>> watch(String collection) => onWatch?.call(collection) ?? super.watch(collection);

  @override
  Stream<List<AdminDoc>> watchLatest(String collection, {int limit = 50}) =>
      onWatchLatest?.call(collection, limit) ?? super.watchLatest(collection, limit: limit);

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) =>
      onWatchDeleted?.call(collection, limit) ?? super.watchDeleted(collection, limit: limit);

  @override
  Stream<AdminDoc?> watchDoc(String path) => onWatchDoc?.call(path) ?? super.watchDoc(path);

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async {
    getRevisionCalls++;
    return super.getRevision(collection, docId);
  }
}

FirebaseException _permDenied() => FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
      message: 'PERMISSION_DENIED: Missing or insufficient permissions.',
    );

FirebaseException _unavailable() => FirebaseException(
      plugin: 'cloud_firestore',
      code: 'unavailable',
      message: 'The service is currently unavailable.',
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('AdminStreamErrorView & all eight admin screens', () {
    testWidgets('CollectionListScreen primary stream shows Arabic error and recovers on retry', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var fail = true;
      final repo = _ErrorRetryBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('lit-1', {'titleAr': 'قداس الأحد', 'weekday': 7, 'start': '06:30', 'end': '08:30', 'visible': true}),
          ],
        },
        onWatch: (c) => c == 'liturgies' && fail ? Stream<List<AdminDoc>>.error(_permDenied()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('تعذّر تحميل البيانات'), findsOneWidget);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);
      expect(find.textContaining('PERMISSION_DENIED'), findsNothing);

      fail = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.byKey(const ValueKey('delete-lit-1')), findsOneWidget);
    });

    testWidgets('CollectionListScreen(categories) recovers when entries or pages stream fails', (tester) async {
      var failEntries = true;
      var failPages = false;
      final repo = _ErrorRetryBackend(
        initialCollections: {
          'categories': [
            AdminDoc('cat-1', {'nameAr': 'الرحلات', 'slug': 'trips', 'visible': true}),
          ],
          'entries': [
            AdminDoc('ent-1', {'categoryId': 'cat-1', 'titleAr': 'رحلة الدير', 'visible': true}),
          ],
          'pages': [],
        },
        onWatch: (c) {
          if (c == 'entries' && failEntries) return Stream<List<AdminDoc>>.error(_unavailable());
          if (c == 'pages' && failPages) return Stream<List<AdminDoc>>.error(_permDenied());
          return null;
        },
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[unavailable] تعذّر الاتصال بالخادم مؤقتًا'), findsOneWidget);

      failEntries = false;
      failPages = true;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);

      failPages = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.text('الرحلات'), findsOneWidget);
    });

    testWidgets('ChurchInfoScreen shows AdminStreamErrorView and recovers on retry', (tester) async {
      var fail = true;
      final repo = _ErrorRetryBackend(
        initialDocs: {
          'settings/church': {'nameAr': 'كنيسة القديسين مكسيموس ودوماديوس'},
        },
        onWatchDoc: (p) => p == 'settings/church' && fail ? Stream<AdminDoc?>.error(_permDenied()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: ChurchInfoScreen(repo: repo)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);

      fail = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.textContaining('كنيسة القديسين'), findsWidgets);
    });

    testWidgets('MessagesScreen recovers active feed via feed.retry() and deleted stream via _retryDeleted()', (tester) async {
      var failFeed = true;
      var failDeleted = true;
      final repo = _ErrorRetryBackend(
        initialCollections: {
          'contact_messages': [
            AdminDoc('msg-1', {
              'name': 'مينا',
              'message': 'سؤال عن مواعيد القداس',
              'handled': false,
              'createdAt': DateTime.utc(2026, 12, 1),
            }),
          ],
        },
        onWatchLatest: (c, _) => c == 'contact_messages' && failFeed ? Stream<List<AdminDoc>>.error(_permDenied()) : null,
        onWatchDeleted: (c, _) {
          if (c != 'contact_messages') return null;
          if (failDeleted) return Stream<List<AdminDoc>>.error(_unavailable());
          return Stream.value([
            AdminDoc('msg-del', {
              'name': 'رسالة محذوفة',
              'message': 'نص محذوف',
              'handled': true,
              'deletedAt': DateTime.utc(2026, 12, 5),
              'createdAt': DateTime.utc(2026, 12, 1),
            }),
          ]);
        },
      );

      await tester.pumpWidget(adminTestApp(
        MessagesScreen(repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);

      failFeed = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.text('مينا'), findsOneWidget);

      // Switch to Recently Deleted filter where _deletedStream fails first.
      await tester.tap(find.text('المحذوفات مؤخرًا'));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[unavailable] تعذّر الاتصال بالخادم مؤقتًا'), findsOneWidget);

      failDeleted = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.text('رسالة محذوفة'), findsOneWidget);
    });

    testWidgets('AdminsScreen shows AdminStreamErrorView and recovers on retry', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var fail = true;
      final repo = _ErrorRetryBackend(
        initialCollections: {
          'admins': [
            AdminDoc('uid-1', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
          ],
        },
        onWatch: (c) => c == 'admins' && fail ? Stream<List<AdminDoc>>.error(_permDenied()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'uid-1'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);

      fail = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.byKey(const ValueKey('admin-card-uid-1')), findsOneWidget);
    });

    testWidgets('SeasonPresetScreen shows AdminStreamErrorView on seasons or features error and recovers on retry', (tester) async {
      var failSeasons = true;
      var failFeatures = false;
      final repo = _ErrorRetryBackend(
        initialCollections: {'seasons': []},
        initialDocs: {'settings/features': {}},
        onWatch: (c) => c == 'seasons' && failSeasons ? Stream<List<AdminDoc>>.error(_permDenied()) : null,
        onWatchDoc: (p) => p == 'settings/features' && failFeatures ? Stream<AdminDoc?>.error(_unavailable()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: SeasonPresetScreen(repo: repo)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);

      failSeasons = false;
      failFeatures = true;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[unavailable] تعذّر الاتصال بالخادم مؤقتًا'), findsOneWidget);

      failFeatures = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.text('لا توجد مواسم بعد: أضف الموسم أولًا من «المواسم».'), findsOneWidget);
    });

    testWidgets('FeaturesScreen shows AdminStreamErrorView, reloads revision, and recovers on retry', (tester) async {
      var fail = true;
      final repo = _ErrorRetryBackend(
        initialDocs: {'settings/features': {'sections': {'about': true}}},
        onWatchDoc: (p) => p == 'settings/features' && fail ? Stream<AdminDoc?>.error(_permDenied()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: FeaturesScreen(repo: repo)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      final revBefore = repo.getRevisionCalls;

      fail = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(repo.getRevisionCalls, greaterThan(revBefore));
    });

    testWidgets('ContactCategoriesScreen shows AdminStreamErrorView and recovers on retry', (tester) async {
      var fail = true;
      final repo = _ErrorRetryBackend(
        initialDocs: {'settings/contact': {}},
        onWatchDoc: (p) => p == 'settings/contact' && fail ? Stream<AdminDoc?>.error(_unavailable()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        ContactCategoriesScreen(repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.text('[unavailable] تعذّر الاتصال بالخادم مؤقتًا'), findsOneWidget);

      fail = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
    });

    testWidgets('NotificationsAdminSection hides default-off toggles on features or notifications stream error and recovers', (tester) async {
      var failFeatures = true;
      var failNotifications = false;
      final repo = _ErrorRetryBackend(
        initialDocs: {
          'settings/features': {'push': true},
          'settings/notifications': {'schedule': []},
        },
        onWatchDoc: (p) {
          if (p == 'settings/features' && failFeatures) return Stream<AdminDoc?>.error(_permDenied());
          if (p == 'settings/notifications' && failNotifications) return Stream<AdminDoc?>.error(_unavailable());
          return null;
        },
      );

      await tester.pumpWidget(adminTestApp(
        NotificationsAdminSection(repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.byKey(const ValueKey('push-master-switch')), findsNothing);
      expect(find.text('[permission-denied] صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);

      // Features succeeds, notifications fails: still must not render or populate toggles.
      failFeatures = false;
      failNotifications = true;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      expect(find.byKey(const ValueKey('push-master-switch')), findsNothing);
      expect(find.text('[unavailable] تعذّر الاتصال بالخادم مؤقتًا'), findsOneWidget);

      // Both succeed on retry.
      failNotifications = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
      expect(find.byKey(const ValueKey('push-master-switch')), findsOneWidget);
    });

    testWidgets('AdvancedOwnerScreen system tab shows AdminStreamErrorView and recovers on retry', (tester) async {
      var fail = true;
      final repo = _ErrorRetryBackend(
        initialDocs: {'settings/features': {'errorReporting': true}},
        onWatchDoc: (p) => p == 'settings/features' && fail ? Stream<AdminDoc?>.error(_permDenied()) : null,
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: AdvancedOwnerScreen(repo: repo, onSendTestError: () async => true)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsOneWidget);
      fail = false;
      await tester.tap(find.byKey(const Key('adminStreamErrorRetry')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminStreamErrorView), findsNothing);
    });
  });

  group('AdminStreamErrorView layout, RTL/LTR, touch target & Sentry deduplication', () {
    testWidgets('renders cleanly across 320, 400, and 1400 px in RTL and LTR with >=48x48 retry button', (tester) async {
      addTearDown(tester.view.reset);
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;

          await tester.pumpWidget(adminTestApp(
            Scaffold(
              body: AdminStreamErrorView(
                error: _permDenied(),
                section: 'admin_test',
                source: 'test_stream',
                onRetry: () {},
              ),
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull, reason: 'No overflow at $width px ($locale)');
          final btnSize = tester.getSize(find.byKey(const Key('adminStreamErrorRetry')));
          expect(btnSize.width, greaterThanOrEqualTo(48));
          expect(btnSize.height, greaterThanOrEqualTo(48));
        }
      }
    });

    testWidgets('reports each distinct error once to ErrorReporting.capture without PII or rebuild duplicates', (tester) async {
      final captured = <({Object error, StackTrace? stack, Map<String, String> tags})>[];
      final prevSink = ErrorReporting.debugSink;
      ErrorReporting.debugSink = (err, st, tags) => captured.add((error: err, stack: st, tags: tags));
      addTearDown(() => ErrorReporting.debugSink = prevSink);

      final err1 = _permDenied();
      final err2 = _unavailable();

      Widget buildView(Object err, int tick) => adminTestApp(
            Scaffold(
              body: Column(
                children: [
                  Text('tick-$tick'),
                  Expanded(
                    child: AdminStreamErrorView(
                      error: err,
                      stackTrace: StackTrace.current,
                      section: 'admin_notifications',
                      source: 'features_stream',
                      onRetry: () {},
                    ),
                  ),
                ],
              ),
            ),
            locale: const Locale('ar'),
          );

      await tester.pumpWidget(buildView(err1, 1));
      await tester.pumpAndSettle();
      expect(captured, hasLength(1));
      expect(captured.single.error, same(err1));
      expect(captured.single.tags['section'], 'admin_notifications');
      expect(captured.single.tags['source'], 'features_stream');
      expect(captured.single.tags.values.join(' '), isNot(contains('@')));

      // Rebuilding with the same error instance must NOT fire a duplicate Sentry event.
      await tester.pumpWidget(buildView(err1, 2));
      await tester.pumpAndSettle();
      expect(captured, hasLength(1));

      // A new distinct error instance fires once.
      await tester.pumpWidget(buildView(err2, 3));
      await tester.pumpAndSettle();
      expect(captured, hasLength(2));
      expect(captured.last.error, same(err2));
    });
  });
}
