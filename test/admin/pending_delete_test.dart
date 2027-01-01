import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:firebase_core/firebase_core.dart';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('PendingDelete', () {
    test('schedule, undo within window, expiry and dispose', () async {
      final pd = PendingDelete(window: const Duration(milliseconds: 100));
      int commits = 0;
      pd.schedule('item1', () async => commits++);
      expect(pd.hasPending, isTrue);
      expect(pd.pendingIds, {'item1'});
      expect(pd.isPending('item1'), isTrue);

      // Undo removes and cancels commit
      expect(pd.undo('item1'), isTrue);
      expect(pd.hasPending, isFalse);
      expect(pd.pendingIds, isEmpty);
      expect(pd.isPending('item1'), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(commits, 0);

      // Expiry runs commit
      pd.schedule('item2', () async => commits++);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(commits, 1);
      expect(pd.hasPending, isFalse);

      // Dispose cancels local timers without committing
      pd.schedule('item4', () async => commits++);
      expect(pd.hasPending, isTrue);
      pd.dispose();
      expect(pd.hasPending, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(commits, 1);
    });

    test('holdCount ref-counts overlapping holds', () {
      fakeAsync((async) {
        final pd = PendingDelete(window: const Duration(milliseconds: 120));
        final committed = <String>[];
        _verifyRefCountAndStaleTokens(pd, async, committed);
        _verifyAnchorAndAdoptedTimers(pd, async, committed);
      });
    });

    testWidgets('_syncUndoBarAfterExpiry preserves newer SnackBar when slow soft-delete completes after undo expiry',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارجرجس', 'visible': true, 'order': 20}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Hold the soft-delete update write, then let the 10s anchor elapse while held.
      final updHold = repo.hold('saints', 's1');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      expect(find.text('تراجع'), findsOneWidget);

      // Advance past 10s anchor while write stays held; dismiss Undo bar and show newer SnackBar before completion.
      await tester.pump(const Duration(seconds: 10));
      final messenger = ScaffoldMessenger.of(tester.element(find.byType(Scaffold).last));
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('Newer non-undo note')));
      await tester.pumpAndSettle();
      expect(find.text('تراجع'), findsNothing);
      expect(find.text('Newer non-undo note'), findsOneWidget);

      updHold.complete();
      await tester.pumpAndSettle();
      expect(find.text('تراجع'), findsNothing);
      expect(find.text('Newer non-undo note'), findsOneWidget);
      expect(repo.deletedIds, isEmpty);
      messenger.hideCurrentSnackBar();
      await tester.pumpAndSettle();

      // Show a fresh informational visibility SnackBar; failed soft-delete surfaces error cleanly.
      await tester.tap(find.byKey(const ValueKey('visibility-s2')));
      await tester.pump();
      expect(find.text('أصبح العنصر مخفيًا'), findsOneWidget);

      final failHold = repo.hold('saints', 's2');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s2')));
      await tester.pump();
      expect(find.text('تراجع'), findsOneWidget);
      failHold.completeError(StateError('delete failed'));
      await tester.pumpAndSettle();
      expect(find.text('تراجع'), findsNothing);
      expect(find.textContaining('حدث خطأ غير متوقع — حاول مرة أخرى بعد قليل'), findsOneWidget);
      expect(find.textContaining('delete failed'), findsNothing);
      expect(find.text('مارجرجس'), findsOneWidget);
    });

    testWidgets('slow batch renewal aligns with backend deletedAt and deferred visibility error survives Undo refresh',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارجرجس', 'visible': true, 'order': 20}),
          AdminDoc('s3', {'nameAr': 'مارمينا', 'visible': true, 'order': 30}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Delete s1 at t=0, advance 2s, then delete s2 at t=2s while holding s1's renewal.
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      final s1Renew = repo.hold('saints', 's1');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s2')));
      await tester.pump();

      // Fail a visibility toggle on s3 while Undo bar is active -> deferred error survives bar refresh.
      final visFail = repo.hold('saints', 's3');
      await tester.tap(find.byKey(const ValueKey('visibility-s3')));
      await tester.pump();
      visFail.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Denied'));
      await tester.pump();

      // Complete s1's renewal at t=11s -> anchor deadline from t=2s (+10s) expires at t=12s (aligned with s2).
      await tester.pump(const Duration(seconds: 9));
      s1Renew.complete();
      await tester.pump();
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Advance past t=12s -> Undo closes, items remain in 30-day trash (0 hard deletes), and deferred error surfaces!
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('تراجع عن الكل'), findsNothing);
      expect(repo.deletedIds, isEmpty);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's1').data), isTrue);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's2').data), isTrue);
      expect(find.textContaining('صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);
      expect(find.textContaining('permission-denied'), findsNothing);
    });

    testWidgets('deferred visibility error flushes immediately when Undo closes even if restore write stalls',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارجرجس', 'visible': true, 'order': 20}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('تراجع'), findsOneWidget);

      final visFail = repo.hold('saints', 's2');
      await tester.tap(find.byKey(const ValueKey('visibility-s2')));
      await tester.pump();
      visFail.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Denied'));
      await tester.pump();
      expect(find.textContaining('صلاحيات غير كافية لتنفيذ هذه العملية'), findsNothing);

      final restoreHold = repo.hold('saints', 's1');
      await tester.tap(find.text('تراجع'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.textContaining('صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);
      expect(find.textContaining('permission-denied'), findsNothing);

      restoreHold.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('refreshing Undo bar preserves queued SnackBar and failed renewal shrinks cleanly to remaining item', (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // Delete s1 at t=0, then delete s2 at t=5s with s1's renewal held & failing so s1 leaves the
      // undo window at t=10s (calling _syncAfterExpiry) while s2 stays until t=15s.
      final repo = ControlledUpdateBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارجرجس', 'visible': true, 'order': 20}),
          AdminDoc('s3', {'nameAr': 'مارمينا', 'visible': true, 'order': 30}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));

      final s1Renew = repo.hold('saints', 's1');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      s1Renew.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Offline'));
      await tester.pump();

      final visFail = repo.hold('saints', 's3');
      await tester.tap(find.byKey(const ValueKey('visibility-s3')));
      await tester.pump();
      visFail.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'aborted', message: 'Aborted'));
      await tester.pump();

      final scaffoldCtx = tester.element(find.byType(Scaffold).last);
      ScaffoldMessenger.of(scaffoldCtx).showSnackBar(
        const SnackBar(content: Text('Queued external note'), duration: Duration(seconds: 2)),
      );
      await tester.pump();

      // Advance to t=10s so s1's undo window expires -> _syncAfterExpiry refreshes Undo
      // for s2 while preserving Queued external note and deferred visibility error.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Queued external note'), findsOneWidget);

      // After Queued external note (2s) and s2 expiry (t=15s), deferred aborted error surfaces
      // and both s1 & s2 stay in 30-day trash (0 hard deletes).
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(repo.deletedIds, isEmpty);
      expect(find.textContaining('تعارض في التعديل — حدّث الصفحة وحاول مرة أخرى'), findsOneWidget);
      expect(find.textContaining('aborted'), findsNothing);
    });

    testWidgets('CollectionListScreen multi-delete extends batch window so undoAll at 12s restores both items', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارجرجس', 'order': 20}),
        ],
      });
      final def = collectionById('saints')!;
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Delete s1 at t = 0
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      expect(find.text('مارمرقس'), findsNothing);

      // Advance 6s, then delete s2
      await tester.pump(const Duration(seconds: 6));
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s2')));
      await tester.pump();
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Advance 6s (t = 12s since s1 delete, 6s since s2 delete): neither committed yet!
      await tester.pump(const Duration(seconds: 6));
      expect(repo.deletedIds, isEmpty);
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Tap Undo all at t = 12s -> restores both items cleanly
      await tester.tap(find.text('تراجع عن الكل'));
      await tester.pumpAndSettle();
      expect(find.text('مارمرقس'), findsOneWidget);
      expect(find.text('مارجرجس'), findsOneWidget);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's1').data), isFalse);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's2').data), isFalse);

      // Wait another 12s -> neither hard-deleted
      await tester.pump(const Duration(seconds: 12));
      expect(repo.deletedIds, isEmpty);
    });

    testWidgets('CollectionListScreen 10s undo SnackBar, soft-delete immediately, undo restores row, expiry stays in 30d trash, lazy purge after 30d', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارجرجس', 'order': 20}),
        ],
      });
      final def = collectionById('saints')!;
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('مارمرقس'), findsOneWidget);

      // Delete s1: immediately marked with deletedAt, hidden from main list
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Immediately hidden and soft-deleted
      expect(find.text('مارمرقس'), findsNothing);
      expect(repo.deletedIds, isEmpty);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's1').data), isTrue);
      expect(find.text('تم نقل «مارمرقس» إلى المحذوفات مؤخرًا (يُحذف نهائيًا بعد 30 يومًا)'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsOneWidget);

      // Tap Undo -> restores row and clears deletedAt
      await tester.tap(find.byType(SnackBarAction));
      await tester.pump();
      expect(find.text('مارمرقس'), findsOneWidget);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's1').data), isFalse);
      expect(repo.deletedIds, isEmpty);

      // Delete s1 again and wait 10s -> does NOT hard-delete; moves to 30-day Recently Deleted trash
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      expect(find.text('مارمرقس'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, isEmpty);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's1').data), isTrue);

      // Delete s2 and unmount/dispose -> cancels local timers, doc remains soft-deleted
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      expect(repo.deletedIds, isEmpty);
      expect(isSoftDeleted(repo.collections['saints']!.firstWhere((d) => d.id == 's2').data), isTrue);

      // Unmount CollectionListScreen
      await tester.pumpWidget(adminTestApp(
        const SizedBox.shrink(),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, isEmpty);

      // Lazy purge at 15 seconds (or 29 days) does NOT purge yet
      await purgeExpiredSoftDeletes(
        repo,
        def,
        repo.collections['saints']!,
        clock: () => DateTime.now().toUtc().add(const Duration(days: 29)),
      );
      expect(repo.deletedIds, isEmpty);

      // Lazy purge after 30 days purges expired soft-deleted docs deterministically
      await purgeExpiredSoftDeletes(
        repo,
        def,
        repo.collections['saints']!,
        clock: () => DateTime.now().toUtc().add(const Duration(days: 30, seconds: 1)),
      );
      expect(repo.deletedIds, containsAll(['saints/s1', 'saints/s2']));
    });

    testWidgets('CollectionListScreen pending-delete item slug remains in takenSlugs for new docs', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'pages': [
          AdminDoc('p1', {'titleAr': 'عن الكنيسة', 'slug': 'about-church', 'visible': true}),
        ],
      });
      final def = collectionById('pages')!;
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('عن الكنيسة'), findsOneWidget);

      // Delete p1 (starts 10s undo window)
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('عن الكنيسة'), findsNothing);

      // Open editor for a new page
      await tester.tap(find.byKey(const ValueKey('admin-add-pages')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addPage-blank')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);

      // Expand «متقدم» and enter the slug of the pending-deleted page
      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('field-slug')), 'about-church');
      await tester.pump();

      // Should be rejected as already taken
      expect(find.text('هذا الرابط مستخدم بالفعل'), findsOneWidget);
    });

    testWidgets('SoftDeleteUndo in CollectionListScreen captures original repo and def and keeps item in trash after 10s', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo1 = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'order': 10}),
        ],
      });
      final repo2 = TestAdminBackend();
      final defSaints = collectionById('saints')!;
      final defPriests = collectionById('priests')!;

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo1, def: defSaints),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Delete s1
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();

      // Swap widget to repo2 / defPriests before 10s expires
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo2, def: defPriests),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      // s1 was soft-deleted on original repo1/saints and never hard-deleted or touched on repo2
      expect(repo1.updates.any((u) => u.collection == 'saints' && u.id == 's1' && u.data['deletedAt'] != null), isTrue);
      expect(repo2.updates, isEmpty);
      expect(repo1.deletedIds, isEmpty);
      expect(repo2.deletedIds, isEmpty);
    });

    test('purgeExpiredSoftDeletes purges docs at or past 30d, respects isLocalPending and purging set', () async {
      final now = DateTime.utc(2026, 11, 14, 12, 0, 0);
      final repo = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('fresh', {'nameAr': 'مارمرقس', 'deletedAt': now.subtract(const Duration(days: 29))}),
          AdminDoc('expired', {'nameAr': 'مارجرجس', 'deletedAt': now.subtract(const Duration(days: 30, seconds: 1))}),
          AdminDoc('boundary', {'nameAr': 'الأنبا موسى', 'deletedAt': now.subtract(const Duration(days: 30))}),
          AdminDoc('pending', {'nameAr': 'الأنبا أنطونيوس', 'deletedAt': now.subtract(const Duration(days: 31))}),
          AdminDoc('in_flight', {'nameAr': 'الأنبا بولا', 'deletedAt': now.subtract(const Duration(days: 32))}),
        ],
      });
      final def = collectionById('saints')!;
      final purging = <String>{'in_flight'};

      await purgeExpiredSoftDeletes(
        repo,
        def,
        repo.collections['saints']!,
        clock: () => now,
        isLocalPending: (id) => id == 'pending',
        purging: purging,
      );

      // 'expired' (30d + 1s) and 'boundary' (exactly 30d) were purged
      expect(repo.deletedIds, unorderedEquals(['saints/expired', 'saints/boundary']));
      expect(repo.collections['saints']!.map((d) => d.id), containsAll(['fresh', 'pending', 'in_flight']));
    });

    testWidgets('consecutive deletes refresh backend deletedAt so other admin screens do not early-purge extended items',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارجرجس', 'visible': true, 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارمرقس', 'visible': true, 'order': 20}),
        ],
      });
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      final t0 = repo.updates.firstWhere((u) => u.id == 's1').data['deletedAt'] as DateTime;

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s2')));
      await tester.pump();
      final s1Updates = repo.updates.where((u) => u.id == 's1' && u.data['deletedAt'] != null).toList();
      expect(s1Updates.length, greaterThanOrEqualTo(2));
      final t1 = s1Updates.last.data['deletedAt'] as DateTime;
      expect(t1.isAfter(t0), isTrue);
      expect(isExpiredSoftDelete({'deletedAt': t1}, t0.add(const Duration(seconds: 10))), isFalse);
    });

    testWidgets('held or failed prior deletedAt refresh protects before expiry and never falsely extends failed items',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // Part 1: Held prior renewal never blocks B's immediate Undo bar, protects s1 past t=10s
      // while held, and shrinks Undo bar when renewal fails after original deadline.
      final repo = ControlledUpdateBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارجرجس', 'visible': true, 'order': 10}),
          AdminDoc('s2', {'nameAr': 'مارمرقس', 'visible': true, 'order': 20}),
          AdminDoc('s3', {'nameAr': 'مارمينا', 'visible': true, 'order': 30}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Trigger an informational visibility SnackBar, then immediately delete s1:
      // Undo SnackBar must clear/preempt queued info SnackBars immediately.
      await tester.tap(find.byKey(const ValueKey('visibility-s3')));
      await tester.pump();
      expect(find.text('أصبح العنصر مخفيًا'), findsOneWidget);

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('تراجع'), findsOneWidget);
      expect(find.text('أصبح العنصر مخفيًا'), findsNothing);

      await tester.pump(const Duration(seconds: 8));

      final refreshHold = repo.hold('saints', 's1');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Undo action for s2 is shown immediately without waiting for s1's renewal.
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3)); // t = 11 s > original 10 s window, refresh still held!
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Failing after original expiry ends s1's undo window cleanly and updates the SnackBar from "undoAll" to "undo".
      refreshHold.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Offline'));
      await tester.pumpAndSettle();

      expect(repo.deletedIds, isEmpty);
      expect(find.text('تراجع عن الكل'), findsNothing);
      expect(find.text('تراجع'), findsOneWidget);

      // Part 2: Failing renewal BEFORE original expiry (s2 at t=0, s3 at t=2s) keeps s2
      // recoverable until t=10s, shows "تراجع عن الكل" while both remain recoverable,
      // and shrinks back to single-item "تراجع" once s2's 10s window expires at t=10s.
      await tester.pump(const Duration(seconds: 2));
      final s2Fail = repo.hold('saints', 's2');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-s3')));
      await tester.pump();
      s2Fail.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Offline'));
      await tester.pumpAndSettle();
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // +8.5 s from s3 delete -> s2 expires (> 10 s), and SnackBar shrinks to single "تراجع" for s3.
      await tester.pump(const Duration(seconds: 8, milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('تراجع عن الكل'), findsNothing);
      expect(find.text('تراجع'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('تراجع'), findsNothing);
      expect(repo.deletedIds, isEmpty);
    });

    test('overlapping holds keep newest extending anchor across out-of-order releases and undo cancels extendingHold timer', () {
      fakeAsync((async) {
        final pd = PendingDelete(window: const Duration(milliseconds: 120));
        final committed = <String>[];
        pd.schedule('a', () async => committed.add('a'));

        final h1 = pd.holdAll(['a']); // anchor fires at t = 120ms
        async.elapse(const Duration(milliseconds: 50));
        final h2 = pd.holdAll(['a']); // anchor fires at t = 170ms

        // Out-of-order: newer h2 finishes first, older h1 finishes second -> newer h2 (170ms) MUST win.
        unawaited(pd.releaseHold('a', extend: true, token: h2['a']));
        async.flushMicrotasks();
        unawaited(pd.releaseHold('a', extend: true, token: h1['a']));
        async.flushMicrotasks();

        // Cross older h1 deadline (t = 130ms): must NOT commit yet!
        async.elapse(const Duration(milliseconds: 80));
        expect(committed, isEmpty);

        // Cross newer h2 deadline (t = 175ms): commits cleanly.
        async.elapse(const Duration(milliseconds: 45));
        expect(committed, ['a']);

        // Undo while extendingHold is already stored cancels its anchor timer cleanly (zero pending timers).
        pd.schedule('b', () async => committed.add('b'));
        final b1 = pd.holdAll(['b']);
        final b2 = pd.holdAll(['b']);
        unawaited(pd.releaseHold('b', extend: true, token: b1['b']));
        async.flushMicrotasks();
        expect(pd.undo('b'), isTrue);
        expect(b2['b'], isNotNull);
        async.elapse(const Duration(milliseconds: 200));
        expect(committed, ['a']);
      });
    });

    testWidgets('3 rapid deletes on liturgies -> undoAll restores all 3 atomically with 0 Firestore delete writes', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l1', {'type': 'mass', 'nameAr': 'قداس أول', 'weekday': 7, 'start': '07:00', 'visible': true}),
          AdminDoc('l2', {'type': 'mass', 'nameAr': 'قداس ثاني', 'weekday': 7, 'start': '09:00', 'visible': true}),
          AdminDoc('l3', {'type': 'vespers', 'nameAr': 'عشية', 'weekday': 6, 'start': '18:00', 'visible': true}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Hold the 3rd delete write & prior renewal to simulate real Firestore network latency (~2s burst).
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l1')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('قداس أول'), findsNothing);
      expect(find.text('تراجع'), findsOneWidget);

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l2')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('قداس ثاني'), findsNothing);
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      final l3WriteHold = repo.hold('liturgies', 'l3');
      final l1RenewHold = repo.hold('liturgies', 'l1');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l3')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('عشية'), findsNothing);
      expect(find.textContaining('تم نقل 3 عناصر إلى المحذوفات مؤخرًا'), findsOneWidget);
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Tap "تراجع عن الكل" while l3's initial write & l1's renewal are still in flight!
      await tester.tap(find.text('تراجع عن الكل'));
      await tester.pump();

      // All 3 rows return immediately in UI, and bar NEVER falls back to single-item undo.
      expect(find.text('قداس أول'), findsOneWidget);
      expect(find.text('قداس ثاني'), findsOneWidget);
      expect(find.text('عشية'), findsOneWidget);
      expect(find.text('تراجع'), findsNothing);
      expect(find.text('تراجع عن الكل'), findsNothing);

      // Settle the in-flight writes -> restore writes clear deletedAt on all 3 and never re-open an Undo bar.
      l3WriteHold.complete();
      l1RenewHold.complete();
      await tester.pumpAndSettle();

      expect(find.text('تراجع'), findsNothing);
      expect(find.text('تراجع عن الكل'), findsNothing);
      for (final id in ['l1', 'l2', 'l3']) {
        final doc = repo.collections['liturgies']!.firstWhere((d) => d.id == id);
        expect(isSoftDeleted(doc.data), isFalse, reason: '$id should have deletedAt cleared');
      }
      expect(repo.deletedIds, isEmpty);

      // Wait well past the 10s grace window -> still ZERO Firestore delete writes.
      await tester.pump(const Duration(seconds: 15));
      expect(repo.deletedIds, isEmpty);
    });

    testWidgets('2 deletes on liturgies -> undoAll 8s after first delete restores both with 0 Firestore delete writes', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l1', {'type': 'mass', 'nameAr': 'قداس أول', 'weekday': 7, 'start': '07:00', 'visible': true}),
          AdminDoc('l2', {'type': 'mass', 'nameAr': 'قداس ثاني', 'weekday': 7, 'start': '09:00', 'visible': true}),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Delete l1 at t = 0s, then delete l2 at t = 2s.
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l1')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l2')));
      await tester.pump();
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Advance to t = 8s from first delete (6s after second delete): both still pending, 0 delete writes.
      await tester.pump(const Duration(seconds: 6));
      expect(repo.deletedIds, isEmpty);
      expect(find.text('تراجع عن الكل'), findsOneWidget);

      // Tap "تراجع عن الكل" at t = 8s -> restores both cleanly with 0 delete writes.
      await tester.tap(find.text('تراجع عن الكل'));
      await tester.pumpAndSettle();
      expect(find.text('قداس أول'), findsOneWidget);
      expect(find.text('قداس ثاني'), findsOneWidget);
      expect(isSoftDeleted(repo.collections['liturgies']!.firstWhere((d) => d.id == 'l1').data), isFalse);
      expect(isSoftDeleted(repo.collections['liturgies']!.firstWhere((d) => d.id == 'l2').data), isFalse);
      expect(repo.deletedIds, isEmpty);

      await tester.pump(const Duration(seconds: 15));
      expect(repo.deletedIds, isEmpty);
    });

    testWidgets('FAB stays >=48px above Undo SnackBar and ignores stray follow-up taps at vacated Undo spot (desktop & 342px)', (tester) async {
      for (final size in const [Size(1100, 800), Size(342, 700)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final repo = TestAdminBackend(initialCollections: {
          'liturgies': [
            for (var i = 1; i <= 8; i++)
              AdminDoc('l$i', {
                'type': 'mass',
                'nameAr': 'قداس $i',
                'weekday': 7,
                'start': '07:00',
                'visible': true,
              }),
          ],
        });

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(find.byType(FloatingActionButton), findsNothing);
        final addBtnFinder = find.byKey(const ValueKey('admin-add-liturgies'));
        expect(addBtnFinder, findsOneWidget, reason: 'width=${size.width}');
        final restingAddRect = tester.getRect(addBtnFinder);

        // Delete 2 items -> header add button stays at top, never overlapping bottom Undo SnackBar.
        await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l1')));
        await tester.pumpAndSettle();
        await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l2')));
        await tester.pumpAndSettle();

        // confirmDeleteTap calls ensureVisible, which can scroll the header off-screen at 342px;
        // scroll back to top so the header add button is visible alongside the active Undo SnackBar.
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
        );
        scrollable.position.jumpTo(0);
        await tester.pumpAndSettle();

        final snackRect = tester.getRect(find.byType(SnackBar));
        final actionRect = tester.getRect(find.byType(SnackBarAction));
        expect(addBtnFinder, findsOneWidget, reason: 'width=${size.width}');
        final addRect = tester.getRect(addBtnFinder);
        expect(addRect.overlaps(snackRect), isFalse, reason: 'width=${size.width}');
        expect(addRect.overlaps(actionRect), isFalse, reason: 'width=${size.width}');
        expect(snackRect.top - addRect.bottom, greaterThanOrEqualTo(48.0),
            reason: 'Header add button must stay >=48px away from Undo SnackBar at width=${size.width}');

        // Record exact Undo button tap spot, tap Undo, then tap that same spot twice right after close.
        final undoSpot = actionRect.center;
        await tester.tapAt(undoSpot);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(SnackBar), findsNothing);

        // Follow-up taps at +100ms and +350ms MUST NOT hit the add button or open an empty DocEditor!
        await tester.tapAt(undoSpot);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tapAt(undoSpot);
        await tester.pump();
        expect(find.byType(DocEditor), findsNothing,
            reason: 'Stray follow-up taps at vacated Undo spot must not open DocEditor (width=${size.width})');
        expect(addBtnFinder, findsOneWidget, reason: 'width=${size.width}');
        expect(tester.getRect(addBtnFinder).overlaps(actionRect), isFalse);
        expect((tester.getRect(addBtnFinder).bottom - restingAddRect.bottom).abs(), lessThanOrEqualTo(1.0));

        // Scroll to the bottom -> last card's Delete button is visible and clear.
        scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
        await tester.pumpAndSettle();
        final lastDeleteBtn = find.byKey(const ValueKey('delete-l8'));
        expect(lastDeleteBtn, findsOneWidget);
        expect(tester.getRect(lastDeleteBtn).bottom, lessThanOrEqualTo(size.height), reason: 'width=${size.width}');
      }
    });

    testWidgets('soft-delete writes deletedAt immediately with 0 repo.delete on 2s dispose/refresh; lazy purge runs only after 30 days', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l1', {'type': 'mass', 'nameAr': 'قداس الأحد', 'weekday': 7, 'start': '07:00', 'visible': true}),
        ],
      });
      final def = collectionById('liturgies')!;

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // t = 0s: soft-delete writes deletedAt via update, zero repo.delete calls.
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l1')));
      await tester.pump();
      expect(repo.deletedIds, isEmpty);
      expect(isSoftDeleted(repo.collections['liturgies']!.first.data), isTrue);

      // t = 2s: simulate page refresh (unmount/dispose + remount).
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(adminTestApp(const SizedBox.shrink(), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      // dispose() cancels local timers without flushing repo.delete.
      expect(repo.deletedIds, isEmpty);

      // Remount at t = 2s: item remains hidden from main list and still NOT hard-deleted.
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.text('قداس الأحد'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(repo.deletedIds, isEmpty);

      // Before 30 days (even 29 days), lazy purge does NOT hard-delete the doc.
      await purgeExpiredSoftDeletes(
        repo,
        def,
        repo.collections['liturgies']!,
        clock: () => DateTime.now().toUtc().add(const Duration(days: 29)),
      );
      expect(repo.deletedIds, isEmpty);

      // Once >= 30 days have elapsed since deletedAt, lazy purge hard-deletes the doc.
      await purgeExpiredSoftDeletes(
        repo,
        def,
        repo.collections['liturgies']!,
        clock: () => DateTime.now().toUtc().add(const Duration(days: 30, seconds: 1)),
      );
      expect(repo.deletedIds, ['liturgies/l1']);
    });

    testWidgets('_checkLazyPurge skips documents actively restoring during undo even if snapshot deletedAt expired', (tester) async {
      final repo = ControlledUpdateBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l1', {
            'type': 'mass',
            'nameAr': 'قداس الأحد',
            'weekday': 7,
            'start': '07:00',
            'end': '09:30',
            'visible': true,
          }),
        ],
      });
      addTearDown(repo.dispose);
      final def = collectionById('liturgies')!;

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Hold the soft-delete write so Undo must await it while _restoringIds is active.
      final holdSoft = repo.hold('liturgies', 'l1');
      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-l1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Trigger Undo while soft-delete write is still unacknowledged.
      await tester.tap(find.widgetWithText(SnackBarAction, 'تراجع'));
      await tester.pump();

      // Simulate a rebuild receiving an expired deletedAt snapshot (>30d old) while
      // _undoAllPending is still awaiting the in-flight write / restore.
      repo.collections['liturgies']!.first.data['deletedAt'] =
          DateTime.now().toUtc().subtract(const Duration(days: 31));
      repo.emitSnapshot('liturgies');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Must NOT hard-delete while restoring.
      expect(repo.deletedIds, isEmpty);
      expect(find.text('قداس الأحد'), findsOneWidget);

      // Hold the subsequent restore write as well and emit another expired snapshot.
      final holdRestore = repo.hold('liturgies', 'l1');
      holdSoft.complete();
      await tester.pump();
      repo.collections['liturgies']!.first.data['deletedAt'] =
          DateTime.now().toUtc().subtract(const Duration(days: 32));
      repo.emitSnapshot('liturgies');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(repo.deletedIds, isEmpty);

      // Complete restore and verify zero hard-deletes and item restored cleanly.
      holdRestore.complete();
      await tester.pumpAndSettle();
      expect(repo.deletedIds, isEmpty);
      expect(find.text('قداس الأحد'), findsOneWidget);
      expect(repo.collections['liturgies']!.first.data['deletedAt'], isNull);
    });

    testWidgets('CollectionListScreen confirms named delete: cancel leaves untouched, confirm soft-deletes with 10s undo',
        (tester) async {
      final repo = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
        ],
      });
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('delete-s1')));
      await tester.pumpAndSettle();

      // Dialog shows the item title and destructive confirmation action.
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('مارمرقس')), findsOneWidget);

      // Cancel closes the dialog with zero writes and zero Undo SnackBars.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.updates, isEmpty);
      expect(repo.deletedIds, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('مارمرقس'), findsOneWidget);

      // Tap delete again and confirm -> soft-deletes and shows 10s Undo SnackBar.
      await tester.tap(find.byKey(const ValueKey('delete-s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(isSoftDeleted(repo.collections['saints']!.single.data), isTrue);
      expect(repo.deletedIds, isEmpty);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('تراجع'), findsOneWidget);

      // Tapping Undo restores the item cleanly.
      await tester.tap(find.text('تراجع'));
      await tester.pumpAndSettle();
      expect(isSoftDeleted(repo.collections['saints']!.single.data), isFalse);
      expect(find.text('مارمرقس'), findsOneWidget);
    });

    testWidgets('CollectionListScreen custom-category sub-entry (_entryRow) requires named delete confirmation with 10s undo',
        (tester) async {
      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('cat1', {'nameAr': 'قسم الشباب', 'slug': 'youth', 'visible': true, 'order': 10}),
        ],
        'entries': [
          AdminDoc('e1', {'categoryId': 'cat1', 'titleAr': 'اجتماع الخدام', 'visible': true, 'order': 10}),
        ],
      });
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('deleteEntry-e1')));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('اجتماع الخدام')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.updates, isEmpty);
      expect(repo.deletedIds, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('اجتماع الخدام'), findsOneWidget);

      await confirmDeleteTap(tester, find.byKey(const ValueKey('deleteEntry-e1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(isSoftDeleted(repo.collections['entries']!.single.data), isTrue);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('تراجع'), findsOneWidget);

      await tester.tap(find.text('تراجع'));
      await tester.pumpAndSettle();
      expect(isSoftDeleted(repo.collections['entries']!.single.data), isFalse);
      expect(find.text('اجتماع الخدام'), findsOneWidget);
    });

    testWidgets('CollectionListScreen aborts delete if repository changes while confirmation dialog is open',
        (tester) async {
      final repo1 = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
        ],
      });
      final repo2 = TestAdminBackend(initialCollections: {
        'saints': [
          AdminDoc('s1', {'nameAr': 'مارجرجس', 'visible': true, 'order': 10}),
        ],
      });
      final def = collectionById('saints')!;

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo1, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('delete-s1')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Swap underlying repo while dialog is open, then confirm.
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo2, def: def),
        locale: const Locale('ar'),
      ));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo1.updates, isEmpty);
      expect(repo1.deletedIds, isEmpty);
      expect(repo2.updates, isEmpty);
      expect(repo2.deletedIds, isEmpty);
    });
  });

  group('#146 Recently Deleted trash & purge', () {
    test('resolveRestoreSlug detects collisions and proposes unique valid slugs', () {
      final ok = resolveRestoreSlug({'slug': 'donate', 'titleAr': 'التبرعات'}, takenSlugs: {'about'});
      expect(ok.collided, isFalse);
      expect(ok.proposedSlug, 'donate');

      final col = resolveRestoreSlug({'slug': 'donate', 'titleAr': 'التبرعات'}, takenSlugs: {'donate', 'donate-2'});
      expect(col.collided, isTrue);
      expect(col.originalSlug, 'donate');
      expect(col.proposedSlug, 'donate-3');

      final invalid = resolveRestoreSlug({'slug': 'INVALID!', 'titleAr': 'خدمة الشباب'}, takenSlugs: const {});
      expect(invalid.collided, isTrue);
      expect(isValidSlug(invalid.proposedSlug), isTrue);
    });

    testWidgets('CollectionListScreen trash filter restores pages (with slug collision check) and permanently deletes with media cleanup',
        (tester) async {
      final mediaRepo = TestMediaRepo()
        ..refs['m-keep'] = ['pages/p-colliding']
        ..refs['m-del'] = ['pages/p-clean'];
      final repo = MediaTestAdminBackend(mediaRepo, initialCollections: {
        'pages': [
          AdminDoc('p-live', {'titleAr': 'تبرعات حية', 'slug': 'donate', 'visible': true}),
          AdminDoc('p-colliding', {
            'titleAr': 'تبرعات قديمة',
            'slug': 'donate',
            'visible': true,
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 10)),
            'image': {'source': 'inline', 'mediaId': 'm-keep'},
          }),
          AdminDoc('p-clean', {
            'titleAr': 'صفحة نظيفة',
            'slug': 'clean-page',
            'visible': true,
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 5)),
            'image': {'source': 'inline', 'mediaId': 'm-del'},
          }),
        ],
      });

      for (final (locale, width) in [
        (const Locale('ar'), 320.0),
        (const Locale('en'), 400.0),
        (const Locale('ar'), 1400.0),
      ]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(repo: repo, def: collectionById('pages')!),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'list width=$width lang=${locale.languageCode}');
      }

      // Switch to Recently Deleted filter in Arabic
      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('trash-pages-p-colliding')), findsOneWidget);
      expect(find.byKey(const ValueKey('trash-pages-p-clean')), findsOneWidget);
      expect(find.textContaining('متبقي'), findsAtLeastNWidgets(2));

      // Restore p-colliding -> collision dialog proposes 'donate-2', confirm restores with new slug
      await tester.tap(find.byKey(const ValueKey('restore-pages-p-colliding')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('donate-2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      final restoredDoc = repo.collections['pages']!.firstWhere((d) => d.id == 'p-colliding');
      expect(isSoftDeleted(restoredDoc.data), isFalse);
      expect(restoredDoc.data['slug'], 'donate-2');
      expect(mediaRepo.deleted, isEmpty);

      // Permanently delete p-clean -> named confirmation -> hard deletes doc & inline media
      await tester.tap(find.byKey(const ValueKey('permDelete-pages-p-clean')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, ['pages/p-clean']);
      expect(mediaRepo.deleted, ['m-del']);
    });

    testWidgets('categories screen Recently Deleted shows both trashed categories and trashed entries with Restore',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('c-live', {'nameAr': 'الرحلات', 'slug': 'trips', 'visible': true, 'order': 10}),
          AdminDoc('c-del', {
            'nameAr': 'قسم محذوف',
            'slug': 'trips',
            'visible': false,
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 3)),
          }),
        ],
        'entries': [
          AdminDoc('e-del', {
            'categoryId': 'c-live',
            'titleAr': 'عنصر محذوف',
            'visible': true,
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 2)),
          }),
          AdminDoc('e-hidden', {
            'categoryId': 'c-del',
            'titleAr': 'عنصر مخفي مسبقًا',
            'visible': false,
          }),
        ],
        'pages': [],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('trash-categories-c-del')), findsOneWidget);
      expect(find.byKey(const ValueKey('trash-entries-e-del')), findsOneWidget);

      // Restore trashed entry directly (no slug collision)
      await tester.tap(find.byKey(const ValueKey('restore-entries-e-del')));
      await tester.pumpAndSettle();
      expect(isSoftDeleted(repo.collections['entries']!.firstWhere((d) => d.id == 'e-del').data), isFalse);

      // Restore trashed category -> slug 'trips' collides with c-live -> proposes 'trips-2'
      await tester.tap(find.byKey(const ValueKey('restore-categories-c-del')));
      await tester.pumpAndSettle();
      expect(find.textContaining('trips-2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      final restoredCat = repo.collections['categories']!.firstWhere((d) => d.id == 'c-del');
      expect(isSoftDeleted(restoredCat.data), isFalse);
      expect(restoredCat.data['slug'], 'trips-2');
      expect(restoredCat.data['visible'], isTrue);
      // Pre-hidden entry in c-del stays hidden (not blindly published).
      final hiddenEntry = repo.collections['entries']!.firstWhere((d) => d.id == 'e-hidden');
      expect(hiddenEntry.data['visible'], isFalse);
    });

    test('SoftDeleteUndo restoreFromTrash and permanentDeleteFromTrash rethrow without unhandled zone errors',
        () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(() async {
        final repo = TestAdminBackend()..failUpdate = true..failDelete = true;
        final undo = SoftDeleteUndo(isMounted: () => true, onChanged: () {});
        addTearDown(undo.dispose);

        await expectLater(
          undo.restoreFromTrash(repo: repo, collection: 'pages', id: 'p1'),
          throwsStateError,
        );
        await expectLater(
          undo.permanentDeleteFromTrash(repo: repo, collection: 'pages', id: 'p2', docData: const {}),
          throwsStateError,
        );
        await Future<void>.delayed(Duration.zero);
      }, (e, _) => zoneErrors.add(e));

      expect(zoneErrors, isEmpty);
    });

    testWidgets('_restoreFromTrash re-checks proposed slug after confirmation and re-prompts if claimed',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pagesCtrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(pagesCtrl.close);
      final repo = ReactiveAdminBackend(
        controller: pagesCtrl,
        initialCollections: {
          'pages': [
            AdminDoc('p-live', {'titleAr': 'تبرعات', 'slug': 'donate', 'visible': true, 'order': 10}),
            AdminDoc('p-del', {
              'titleAr': 'تبرعات قديمة',
              'slug': 'donate',
              'visible': false,
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 3)),
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('pages')!),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      // Open restore dialog -> proposes 'donate-2'
      await tester.tap(find.byKey(const ValueKey('restore-pages-p-del')));
      await tester.pumpAndSettle();
      expect(find.textContaining('donate-2'), findsOneWidget);

      // Another admin claims 'donate-2' while the dialog is waiting.
      repo.collections['pages']!.add(
        AdminDoc('p-new', {'titleAr': 'تبرعات ٢', 'slug': 'donate-2', 'visible': true, 'order': 20}),
      );
      pagesCtrl.add([
        for (final d in repo.collections['pages']!) AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
      ]);
      await tester.pumpAndSettle();

      // Confirming the stale 'donate-2' dialog must NOT write 'donate-2'; it re-prompts with 'donate-3'.
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.textContaining('donate-3'), findsOneWidget);
      expect(
        isSoftDeleted(repo.collections['pages']!.firstWhere((d) => d.id == 'p-del').data),
        isTrue,
      );

      // Confirm 'donate-3' -> writes 'donate-3' and preserves visible: false on regular pages.
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      final restored = repo.collections['pages']!.firstWhere((d) => d.id == 'p-del');
      expect(isSoftDeleted(restored.data), isFalse);
      expect(restored.data['slug'], 'donate-3');
      expect(restored.data['visible'], isFalse);
    });

    testWidgets('MessagesScreen Recently Deleted filter restores and permanently deletes across 320/400/1400 px RTL & LTR',
        (tester) async {
      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-live', {
            'name': 'Live Sender',
            'message': 'Live msg',
            'status': 'new',
            'createdAt': DateTime.utc(2026, 11, 20),
          }),
          AdminDoc('m-trashed-1', {
            'name': 'Trashed One',
            'message': 'Restore me',
            'status': 'new',
            'createdAt': DateTime.utc(2026, 11, 18),
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 4)),
          }),
          AdminDoc('m-trashed-2', {
            'name': 'Trashed Two',
            'message': 'Purge me',
            'status': 'handled',
            'createdAt': DateTime.utc(2026, 11, 17),
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 10)),
          }),
        ],
      });

      for (final (locale, width) in [
        (const Locale('ar'), 320.0),
        (const Locale('en'), 400.0),
        (const Locale('ar'), 1400.0),
      ]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('trash-msg-m-trashed-1')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'messages trash width=$width lang=${locale.languageCode}');
      }

      // Restore m-trashed-1
      await tester.tap(find.byKey(const ValueKey('restore-msg-m-trashed-1')));
      await tester.pumpAndSettle();
      expect(isSoftDeleted(repo.collections['contact_messages']!.firstWhere((d) => d.id == 'm-trashed-1').data), isFalse);

      // Permanently delete m-trashed-2
      await tester.tap(find.byKey(const ValueKey('permDelete-msg-m-trashed-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, ['contact_messages/m-trashed-2']);
    });

    testWidgets('AdminDashboard.initState does not subscribe to all 12 adminCollections on load', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final watched = <String>[];
      final repo = SilentOverviewBackend(
        initialCollections: {
          'saints': [AdminDoc('s1', {'nameAr': 'مارمرقس', 'order': 10})],
        },
        onWatchCollection: (col) {
          watched.add(col);
          return null;
        },
      );

      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u1',
            email: 'admin@church.org',
            role: AdminRoles.editor,
            onSignOut: () {},
            initial: 'saints',
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      // Opening 'saints' watches 'saints' (and contact_messages via MessagesFeed), NOT alerts/seasons/liturgies/etc.
      expect(watched, contains('saints'));
      expect(watched, isNot(contains('alerts')));
      expect(watched, isNot(contains('seasons')));
      expect(watched, isNot(contains('liturgies')));
      expect(watched, isNot(contains('meetings')));
      expect(watched, isNot(contains('pages')));
    });

    testWidgets('DocEditor rejects liturgies end == start across RTL/LTR and 320/400/1400 px', (tester) async {
      addTearDown(tester.view.reset);
      final litDef = collectionById('liturgies')!;
      const scenarios = [
        (width: 320.0, locale: Locale('ar'), msg: 'يجب أن يختلف وقت الانتهاء عن وقت البداية'),
        (width: 400.0, locale: Locale('en'), msg: 'The end time must differ from the start time'),
        (width: 1400.0, locale: Locale('ar'), msg: 'يجب أن يختلف وقت الانتهاء عن وقت البداية'),
      ];
      for (final s in scenarios) {
        tester.view.physicalSize = Size(s.width, 1600);
        tester.view.devicePixelRatio = 1;
        var saved = 0;
        await tester.pumpWidget(MaterialApp(
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: s.locale,
          home: Directionality(
            textDirection: s.locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
            child: Scaffold(
              body: DocEditor(
                key: ValueKey('lit-same-${s.width}-${s.locale.languageCode}'),
                title: litDef.labelAr,
                fields: litDef.fields,
                def: litDef,
                data: const {
                  'type': 'mass',
                  'nameAr': 'قداس الاثنين',
                  'weekday': 1,
                  'start': '07:00',
                  'end': '07:00',
                },
                onSave: (_) async {
                  saved++;
                },
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(saved, 0);
        final banner = find.byKey(const Key('editor-save-error'));
        expect(banner, findsOneWidget);
        expect(find.descendant(of: banner, matching: find.textContaining(s.msg)), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}

void _verifyRefCountAndStaleTokens(PendingDelete pd, FakeAsync async, List<String> committed) {
  // Overlapping holdAll / releaseHold ref-counts holds cleanly across concurrent renewals.
  pd.schedule('x', () async => committed.add('x'));
  async.elapse(const Duration(milliseconds: 80));
  pd.holdAll(['x']); // hold #1
  pd.holdAll(['x']); // hold #2
  async.elapse(const Duration(milliseconds: 60)); // original deadline passes while held
  expect(committed.contains('x'), isFalse);

  // First renewal finishes without extending -> x MUST stay held because hold #2 is still active.
  unawaited(pd.releaseHold('x', extend: false));
  async.flushMicrotasks();
  expect(committed.contains('x'), isFalse);

  // Second renewal releases without extending -> expiredWhileHeld triggers immediate commit.
  unawaited(pd.releaseHold('x', extend: false));
  async.flushMicrotasks();
  expect(committed, contains('x'));

  // Stale hold token acquired before undo must never release or commit a replacement entry.
  pd.schedule('y', () async => committed.add('y1'));
  final staleTokens = pd.holdAll(['y']);
  pd.undo('y');
  pd.schedule('y', () async => committed.add('y2'));
  final freshTokens = pd.holdAll(['y']);
  async.elapse(const Duration(milliseconds: 120)); // replacement expires while held by freshTokens
  unawaited(pd.releaseHold('y', extend: false, token: staleTokens['y']));
  async.flushMicrotasks();
  expect(committed.contains('y2'), isFalse);
  unawaited(pd.releaseHold('y', extend: false, token: freshTokens['y']));
  async.flushMicrotasks();
  expect(committed, contains('y2'));
}

void _verifyAnchorAndAdoptedTimers(PendingDelete pd, FakeAsync async, List<String> committed) {
  // Anchor timer aligns successful renewal expiry with hold acquisition (backend deletedAt + window),
  // and commits immediately if the anchor already elapsed during a slow renewal (window = 120ms).
  pd.schedule('z', () async => committed.add('z'));
  async.elapse(const Duration(milliseconds: 50));
  final zHold = pd.holdAll(['z']); // anchor deadline = +120ms from now (t+170ms)
  async.elapse(const Duration(milliseconds: 80)); // original t+120ms elapsed; anchor still has 40ms left
  unawaited(pd.releaseHold('z', extend: true, token: zHold['z']));
  async.flushMicrotasks();
  expect(committed.contains('z'), isFalse);
  async.elapse(const Duration(milliseconds: 35)); // 5ms before anchor deadline
  expect(committed.contains('z'), isFalse);
  async.elapse(const Duration(milliseconds: 10)); // crosses anchor deadline -> commits at backend deadline
  expect(committed, contains('z'));

  pd.schedule('w', () async => committed.add('w'));
  final wHold = pd.holdAll(['w']);
  async.elapse(const Duration(milliseconds: 130)); // slow RPC finishes AFTER 120ms anchor elapsed
  unawaited(pd.releaseHold('w', extend: true, token: wHold['w']));
  async.flushMicrotasks();
  expect(committed, contains('w'));

  _verifyAdoptedAnchorSurvivesFailedRenewal(pd, async, committed);
}

void _verifyAdoptedAnchorSurvivesFailedRenewal(PendingDelete pd, FakeAsync async, List<String> committed) {
  // (a) H1 succeeds -> adopts H1's 120ms anchor; H2 starts then fails BEFORE anchor expires -> commits at H1 anchor.
  pd.schedule('a', () async => committed.add('a'));
  final aHold1 = pd.holdAll(['a']);
  async.elapse(const Duration(milliseconds: 50));
  unawaited(pd.releaseHold('a', extend: true, token: aHold1['a'])); // ~70ms remaining
  async.flushMicrotasks();
  expect(committed.contains('a'), isFalse);
  final aHold2 = pd.holdAll(['a']);
  async.elapse(const Duration(milliseconds: 20)); // ~50ms remaining on H1 anchor
  unawaited(pd.releaseHold('a', extend: false, token: aHold2['a']));
  async.flushMicrotasks();
  expect(committed.contains('a'), isFalse);
  async.elapse(const Duration(milliseconds: 45)); // 5ms before H1 anchor deadline
  expect(committed.contains('a'), isFalse);
  async.elapse(const Duration(milliseconds: 10)); // crosses H1 anchor deadline
  expect(committed, contains('a'));

  // (b) H1 succeeds -> adopts H1's 120ms anchor; H2 spans PAST H1's anchor deadline then fails -> commits on release.
  pd.schedule('b', () async => committed.add('b'));
  final bHold1 = pd.holdAll(['b']);
  async.elapse(const Duration(milliseconds: 50));
  unawaited(pd.releaseHold('b', extend: true, token: bHold1['b'])); // ~70ms remaining
  async.flushMicrotasks();
  final bHold2 = pd.holdAll(['b']);
  async.elapse(const Duration(milliseconds: 90)); // H1 anchor expires while held by H2
  async.flushMicrotasks();
  expect(committed.contains('b'), isFalse);
  unawaited(pd.releaseHold('b', extend: false, token: bHold2['b']));
  async.flushMicrotasks();
  expect(committed, contains('b'));
}
