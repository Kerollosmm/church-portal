import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _GuardedAdminTestBackend extends TestAdminBackend {
  final StreamController<List<AdminDoc>> adminsCtrl = StreamController<List<AdminDoc>>.broadcast();
  final List<String> removedUids = [];
  Completer<void>? gate;

  _GuardedAdminTestBackend(List<AdminDoc> admins)
      : super(initialCollections: {'admins': admins});

  @override
  Stream<List<AdminDoc>> watch(String collection) async* {
    if (collection == 'admins') {
      yield [
        for (final d in collections['admins'] ?? const <AdminDoc>[])
          AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
      ];
      yield* adminsCtrl.stream;
      return;
    }
    yield* super.watch(collection);
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    final g = gate;
    if (g != null && !g.isCompleted) await g.future;
    await super.update(collection, id, data);
  }

  @override
  Future<void> removeAdmin(String uid) async {
    removedUids.add(uid);
    collections['admins']?.removeWhere((d) => d.id == uid);
  }

  void emitAdmins(List<AdminDoc> admins) {
    collections['admins'] = admins;
    if (!adminsCtrl.isClosed) {
      adminsCtrl.add([
        for (final d in admins) AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
      ]);
    }
  }

  void dispose() => adminsCtrl.close();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(registerAdminStrings);

  group('AdminsScreen PR-24.4 hardening', () {
    testWidgets('_addDialog denies selfUid and duplicate UID in Arabic and English without writing', (tester) async {
      for (final isAr in [true, false]) {
        final repo = _GuardedAdminTestBackend([
          AdminDoc('owner-self', {'email': 'self@church.org', 'role': 'owner', 'active': true}),
          AdminDoc('editor-dup', {'email': 'dup@church.org', 'role': 'editor', 'active': true}),
        ]);
        addTearDown(repo.dispose);

        await tester.pumpWidget(adminTestApp(
          AdminsScreen(repo: repo, selfUid: 'owner-self'),
          locale: Locale(isAr ? 'ar' : 'en'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('admin-add-admin')));
        await tester.pumpAndSettle();

        final fields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        );
        final addLabel = isAr ? 'إضافة' : 'Add';
        final selfMsg = isAr
            ? 'لا يمكنك إضافة معرّف حسابك الحالي.'
            : 'You cannot add your own account ID.';
        final dupMsg = isAr
            ? 'هذا المعرّف موجود بالفعل ضمن المشرفين.'
            : 'This account ID is already in the admins list.';

        await tester.enterText(fields.at(0), 'owner-self');
        await tester.enterText(fields.at(1), 'new@church.org');
        await tester.tap(find.widgetWithText(FilledButton, addLabel));
        await tester.pumpAndSettle();
        expect(find.text(selfMsg), findsOneWidget);
        expect(repo.setAdminCalls, isEmpty);

        await tester.enterText(fields.at(0), 'editor-dup');
        await tester.tap(find.widgetWithText(FilledButton, addLabel));
        await tester.pumpAndSettle();
        expect(find.text(dupMsg), findsOneWidget);
        expect(repo.setAdminCalls, isEmpty);

        await tester.tap(find.text(isAr ? 'إلغاء' : 'Cancel'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('admin-clear-expiry is disabled while another dialog is open (dialogBusy)', (tester) async {
      tester.view.physicalSize = const Size(1100, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final futureExpiry = DateTime.now().toUtc().add(const Duration(days: 10));
      final repo = _GuardedAdminTestBackend([
        AdminDoc('owner-1', {'email': 'a@church.org', 'role': 'owner', 'active': true}),
        AdminDoc('ed-1', {'email': 'b@church.org', 'role': 'editor', 'active': true, 'expiresAt': futureExpiry}),
      ]);
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'owner-1'),
      ));
      await tester.pumpAndSettle();

      final clearBtnFinder = find.byKey(const ValueKey('admin-clear-expiry-ed-1'));
      expect(tester.widget<IconButton>(clearBtnFinder).onPressed, isNotNull);

      // Open Add Admin dialog -> dialogBusy becomes true.
      await tester.tap(find.byKey(const ValueKey('admin-add-admin')));
      await tester.pumpAndSettle();

      expect(tester.widget<IconButton>(clearBtnFinder).onPressed, isNull);
      await tester.tap(clearBtnFinder, warnIfMissed: false);
      await tester.pump();
      expect(repo.updates, isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(clearBtnFinder).onPressed, isNotNull);
    });

    testWidgets('last-owner lockout guard blocks demoting, pausing, and removing the last active non-expired owner',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pastExpiry = DateTime.now().toUtc().subtract(const Duration(days: 1));
      final repo = _GuardedAdminTestBackend([
        // Self owner is expired in the live backend -> owner-2 is the sole active non-expired owner.
        AdminDoc('owner-1', {'email': 'a@church.org', 'role': 'owner', 'active': true, 'expiresAt': pastExpiry}),
        AdminDoc('owner-2', {'email': 'b@church.org', 'role': 'owner', 'active': true}),
      ]);
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'owner-1'),
      ));
      await tester.pumpAndSettle();

      final owner2Card = find.byKey(const ValueKey('admin-card-owner-2'));

      // 1. Demote owner-2 -> blocked with LastOwnerException SnackBar.
      await tester.tap(find.descendant(of: owner2Card, matching: find.byType(DropdownButton<String>)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editor').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.setAdminCalls, isEmpty);
      expect(find.textContaining('Cannot remove, pause, or demote the last active owner.'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(owner2Card)).removeCurrentSnackBar();
      await tester.pump();

      // 2. Pause owner-2 -> blocked.
      await tester.tap(find.descendant(of: owner2Card, matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.updates, isEmpty);
      expect(find.textContaining('Cannot remove, pause, or demote the last active owner.'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(owner2Card)).removeCurrentSnackBar();
      await tester.pump();

      // 3. Remove owner-2 -> blocked.
      await tester.tap(find.descendant(of: owner2Card, matching: find.byIcon(Icons.person_remove_outlined)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.removedUids, isEmpty);
      expect(find.textContaining('Cannot remove, pause, or demote the last active owner.'), findsOneWidget);
    });

    test('wouldLeaveZeroActiveOwners handles stopped, expired, deletion, and active owners accurately', () {
      final now = DateTime.utc(2026, 12, 26, 12);
      final twoOwners = {
        'admins/o1': {'role': 'owner', 'active': true},
        'admins/o2': {'role': 'owner', 'active': true},
      };
      expect(
        wouldLeaveZeroActiveOwners(twoOwners, targetPath: 'admins/o2', delete: true, nowUtc: now),
        isFalse,
      );

      final oneActiveOneStopped = {
        'admins/o1': {'role': 'owner', 'active': false},
        'admins/o2': {'role': 'owner', 'active': true},
      };
      expect(
        wouldLeaveZeroActiveOwners(
          oneActiveOneStopped,
          targetPath: 'admins/o2',
          patch: {'role': 'editor'},
          nowUtc: now,
        ),
        isTrue,
      );
      expect(
        wouldLeaveZeroActiveOwners(
          oneActiveOneStopped,
          targetPath: 'admins/o2',
          patch: {'expiresAt': now.subtract(const Duration(seconds: 1))},
          nowUtc: now,
        ),
        isTrue,
      );
      expect(
        wouldLeaveZeroActiveOwners(
          oneActiveOneStopped,
          targetPath: 'admins/o2',
          patch: {'expiresAt': now.add(const Duration(days: 1))},
          nowUtc: now,
        ),
        isFalse,
      );
      // AdminBackend extension still dispatches cleanly without modifying AdminBackend.
      expect(isActiveOwnerDoc({'role': 'owner'}, now), isTrue);
      expect(isActiveOwnerDoc({'role': 'editor', 'active': true}, now), isFalse);
    });

    test('AdminBackendStatusExt.removeAdminGuarded refuses removing last owner on fake backend', () async {
      final repo = _GuardedAdminTestBackend([
        AdminDoc('o1', {'email': 'a@church.org', 'role': 'owner', 'active': true}),
      ]);
      addTearDown(repo.dispose);
      await expectLater(
        repo.removeAdminGuarded('o1', knownOwnerUids: {'o1'}),
        throwsA(isA<LastOwnerException>()),
      );
      expect(repo.removedUids, isEmpty);
    });

    testWidgets(
      'AdminsScreen and AddAdminDialog show plain-language servant copy guidance without Firebase Console or UID jargon',
      _testJargonFreeOwnerHelpCopy,
    );

    testWidgets(
      'AddAdminDialog strips BiDi isolation marks from manually copied account codes before validation and submit',
      _testAddAdminStripsBidiMarks,
    );
  });
}

Future<void> _testJargonFreeOwnerHelpCopy(WidgetTester tester) async {
  for (final isAr in [true, false]) {
    final repo = _GuardedAdminTestBackend([
      AdminDoc('owner-self', {'email': 'self@church.org', 'role': 'owner', 'active': true}),
    ]);
    addTearDown(repo.dispose);

    await tester.pumpWidget(adminTestApp(
      AdminsScreen(repo: repo, selfUid: 'owner-self'),
      locale: Locale(isAr ? 'ar' : 'en'),
    ));
    await tester.pumpAndSettle();

    final helpCopy = isAr ? adminStrings['adminsHelp']![0] : adminStrings['adminsHelp']![1];
    final uidHelp = isAr ? adminStrings['uidHelp']![0] : adminStrings['uidHelp']![1];
    final copyPhrase = isAr ? 'نسخ كود حسابي' : 'Copy my account code';
    final prereqPhrase = isAr ? 'المسؤول التقني' : 'technical administrator';

    expect(
      {
        'helpRendered': find.text(helpCopy).evaluate().length,
        'mentionsCopy': helpCopy.contains(copyPhrase) && uidHelp.contains(copyPhrase),
        'mentionsAccountCreationPrereq': helpCopy.contains(prereqPhrase) && uidHelp.contains(prereqPhrase),
        'noJargon': !RegExp(r'Firebase|الـUID|\bUID\b', caseSensitive: false).hasMatch('$helpCopy $uidHelp'),
        'keepsRoleAndSelfLimits': isAr
            ? helpCopy.contains('المحرر') && helpCopy.contains('المالك') && helpCopy.contains('حذف نفسك')
            : helpCopy.contains('Editors') && helpCopy.contains('owners') && helpCopy.contains('your own access'),
      },
      {
        'helpRendered': 1,
        'mentionsCopy': true,
        'mentionsAccountCreationPrereq': true,
        'noJargon': true,
        'keepsRoleAndSelfLimits': true,
      },
    );

    await tester.tap(find.byKey(const ValueKey('admin-add-admin')));
    await tester.pumpAndSettle();
    expect(find.text(uidHelp), findsOneWidget);

    await tester.tap(find.text(isAr ? 'إلغاء' : 'Cancel'));
    await tester.pumpAndSettle();
  }
}

Future<void> _testAddAdminStripsBidiMarks(WidgetTester tester) async {
  final repo = _GuardedAdminTestBackend([
    AdminDoc('owner-self', {'email': 'self@church.org', 'role': 'owner', 'active': true}),
  ]);
  addTearDown(repo.dispose);

  await tester.pumpWidget(adminTestApp(
    AdminsScreen(repo: repo, selfUid: 'owner-self'),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('admin-add-admin')));
  await tester.pumpAndSettle();

  final fields = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextFormField),
  );

  // Pasting own isolated UID still trips the self-UID guard.
  await tester.enterText(fields.at(0), ltrIsolate('owner-self'));
  await tester.enterText(fields.at(1), 'servant@church.org');
  await tester.tap(find.widgetWithText(FilledButton, 'Add'));
  await tester.pumpAndSettle();
  expect(
    {
      'selfError': find.text('You cannot add your own account ID.').evaluate().length,
      'callsAfterSelf': repo.setAdminCalls.length,
    },
    {'selfError': 1, 'callsAfterSelf': 0},
  );

  // Pasting a manually copied isolated UID strips U+2066/U+2069 and submits clean UID.
  await tester.enterText(fields.at(0), '  ${ltrIsolate('servant-uid-42')}  ');
  await tester.tap(find.widgetWithText(FilledButton, 'Add'));
  await tester.pumpAndSettle();
  expect(
    repo.setAdminCalls.map((c) => (c.uid, c.email, c.role)).toList(),
    [('servant-uid-42', 'servant@church.org', 'editor')],
  );
}
