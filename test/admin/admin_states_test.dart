import 'dart:async';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:church_portal/core/l10n.dart' show ltrIsolate;
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter/services.dart' show PlatformException, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('AdminStateSwitch and written states (P1-09 & P1-10)', () {
    test('zero raw SwitchListTile across lib/ui/admin/', () {
      final adminDir = Directory('lib/ui/admin');
      final dartFiles = adminDir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        expect(
          content.contains('SwitchListTile'),
          isFalse,
          reason: '${file.path} still contains SwitchListTile, must use AdminStateSwitch',
        );
      }
    });

    testWidgets('AdminStateSwitch at 320 px x 200% text scale in RTL Arabic and LTR English', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      bool switchVal = true;
      // RTL Arabic
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AdminStateSwitch(
              value: switchVal,
              onLabel: 'مفعّل',
              offLabel: 'مقفول',
              title: const Text('الخدمة التفاعلية'),
              subtitle: const Text('وصف تفصيلي للخدمة'),
              onChanged: (v) => setState(() => switchVal = v),
            ),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('مفعّل'), findsOneWidget);
      expect(find.text('مقفول'), findsNothing);

      // Tap to toggle off
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(switchVal, isFalse);
      expect(find.text('مقفول'), findsOneWidget);
      expect(find.text('مفعّل'), findsNothing);

      // LTR English
      switchVal = true;
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AdminStateSwitch(
              value: switchVal,
              onLabel: 'Active',
              offLabel: 'Paused',
              title: const Text('Interactive Service'),
              onChanged: (v) => setState(() => switchVal = v),
            ),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Paused'), findsNothing);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(switchVal, isFalse);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Active'), findsNothing);
    });

    testWidgets('CollectionListScreen displays written status tags (ظاهر, مخفي, موقوف, منتهي, بيانات تجريبية)', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l1', {
            'type': 'mass',
            'nameAr': 'قداس الأحد',
            'visible': false,
            'sample': true,
            'active': true,
          }),
          AdminDoc('l2', {
            'type': 'mass',
            'nameAr': 'قداس الجمعة',
            'visible': true,
            'sample': false,
            'active': true,
          }),
          AdminDoc('l3', {
            'type': 'mass',
            'nameAr': 'قداس الأربعاء',
            'visible': false,
            'sample': false,
            'active': false,
          }),
          AdminDoc('l4', {
            'type': 'mass',
            'nameAr': 'قداس منتهي',
            'date': '2020-01-01',
            'visible': true,
          }),
        ],
        'alerts': [
          AdminDoc('a1', {
            'title': 'تنويه منتهي',
            'endsAt': '2020-01-01 12:00',
            'visible': true,
          }),
        ],
      });

      // 1. Liturgies collection
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      Finder inRow(String id, String text) => find.descendant(
            of: find.byKey(ValueKey(id)),
            matching: find.text(text),
          );

      // l1 has visible: false -> مخفي, sample: true -> بيانات تجريبية
      expect(inRow('l1', 'مخفي'), findsOneWidget);
      expect(inRow('l1', 'ظاهر'), findsNothing);
      expect(inRow('l1', 'بيانات تجريبية'), findsOneWidget);

      // l2 has visible: true -> ظاهر
      expect(inRow('l2', 'ظاهر'), findsOneWidget);
      expect(inRow('l2', 'مخفي'), findsNothing);
      expect(inRow('l2', 'بيانات تجريبية'), findsNothing);

      // l3 has active: false -> موقوف
      expect(inRow('l3', 'مخفي'), findsOneWidget);
      expect(inRow('l3', 'موقوف'), findsOneWidget);

      // l4 has past date -> منتهي (effective visibility is expired, not live)
      expect(inRow('l4', 'ظاهر'), findsNothing);
      expect(inRow('l4', 'منتهي'), findsOneWidget);

      // 2. Alerts collection with past endsAt -> منتهي
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('alerts')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(inRow('a1', 'منتهي'), findsOneWidget);
    });

    testWidgets('DocEditor liturgy replacesDay preview renders overridden regular masses with 12-hour Cairo times', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final liturgyDef = collectionById('liturgies')!;
      final existingDocs = [
        AdminDoc('reg1', {
          'type': 'mass',
          'nameAr': 'قداس باكر',
          'weekday': 5, // Friday
          'start': '07:00',
          'end': '09:00',
          'visible': true,
          'replacesDay': false,
        }),
      ];

      final initialValues = {
        'type': 'mass',
        'nameAr': 'قداس عيد الميلاد',
        'date': '2026-12-25', // Friday
        'start': '00:00',
        'end': '03:00',
        'visible': true,
        'replacesDay': false,
      };

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'قداس',
          fields: liturgyDef.fields,
          data: initialValues,
          existingDocs: existingDocs,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Initially replacesDay is false -> preview card is not present
      expect(find.byKey(const ValueKey('replacesDayPreview')), findsNothing);

      // Toggle replacesDay on
      await tester.tap(find.byKey(const ValueKey('field-replacesDay')));
      await tester.pumpAndSettle();

      // Preview card is now visible
      expect(find.byKey(const ValueKey('replacesDayPreview')), findsOneWidget);
      // Overridden regular mass is listed
      expect(find.textContaining('قداس باكر'), findsOneWidget);
      // Cairo 12-hour formatted time with Arabic period indicator
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('replacesDayPreview')),
          matching: find.textContaining('07:00 ص'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('DocEditor replacesDayPreview updates when date text field changes after _dirty is true', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final liturgyDef = collectionById('liturgies')!;
      final existingDocs = [
        AdminDoc('fri', {
          'type': 'mass',
          'nameAr': 'قداس الجمعة',
          'weekday': 5, // Friday
          'start': '07:00',
          'end': '09:00',
          'visible': true,
          'replacesDay': false,
        }),
        AdminDoc('sat', {
          'type': 'mass',
          'nameAr': 'قداس السبت',
          'weekday': 6, // Saturday
          'start': '08:00',
          'end': '10:00',
          'visible': true,
          'replacesDay': false,
        }),
      ];

      final initialValues = {
        'type': 'mass',
        'nameAr': 'قداس استثنائي',
        'date': '2026-11-06', // Friday
        'start': '07:00',
        'end': '09:00',
        'visible': true,
        'replacesDay': false,
      };

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'قداس',
          fields: liturgyDef.fields,
          data: initialValues,
          existingDocs: existingDocs,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Toggle replacesDay on -> marks _dirty = true and reveals preview
      await tester.tap(find.byKey(const ValueKey('field-replacesDay')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('replacesDayPreview')), findsOneWidget);
      expect(find.textContaining('قداس الجمعة'), findsOneWidget);
      expect(find.textContaining('قداس السبت'), findsNothing);

      // Now date controller changes to 2026-11-07 (Saturday) while _dirty is already true
      final dateField = find.byKey(const ValueKey('field-date'));
      tester.widget<TextFormField>(dateField).controller!.text = '2026-11-07';
      await tester.pumpAndSettle();

      // ListenableBuilder updates preview immediately: shows Saturday mass, not Friday mass
      expect(find.textContaining('قداس السبت'), findsOneWidget);
      expect(find.textContaining('قداس الجمعة'), findsNothing);

      // Change date to a weekday with no regular masses (e.g. 2026-11-09 Monday)
      tester.widget<TextFormField>(dateField).controller!.text = '2026-11-09';
      await tester.pumpAndSettle();
      expect(find.textContaining('قداس الجمعة'), findsNothing);
      expect(find.textContaining('قداس السبت'), findsNothing);
      expect(find.textContaining('لا توجد قداسات معتادة مسجلة'), findsOneWidget);
    });

    testWidgets('DocEditor replacesDayPreview omits regular masses when seasonal liturgy belongs to inactive season', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final liturgyDef = collectionById('liturgies')!;
      final existingDocs = [
        AdminDoc('fri', {
          'type': 'mass',
          'nameAr': 'قداس الجمعة',
          'weekday': 5,
          'start': '07:00',
          'end': '09:00',
          'visible': true,
          'replacesDay': false,
        }),
      ];

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'قداس',
          fields: liturgyDef.fields,
          data: {
            'type': 'mass',
            'nameAr': 'قداس موسمي',
            'date': '2026-11-06', // Friday
            'start': '07:00',
            'end': '09:00',
            'seasonKey': 'lent',
            'visible': true,
            'replacesDay': true,
          },
          existingDocs: existingDocs,
          seasons: const [
            Season(
              id: 's1',
              key: 'lent',
              nameAr: 'الصوم',
              nameEn: 'Lent',
              active: false,
            ),
          ],
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('replacesDayPreview')), findsOneWidget);
      expect(find.textContaining('قداس الجمعة'), findsNothing);
      expect(find.textContaining('لا توجد قداسات معتادة مسجلة'), findsOneWidget);
    });

    testWidgets('DocEditor replacesDayPreview explains when replacing liturgy is hidden and ignores soft-deleted masses',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final liturgyDef = collectionById('liturgies')!;
      final existingDocs = [
        AdminDoc('fri-active', {
          'type': 'mass',
          'nameAr': 'قداس الجمعة النشط',
          'weekday': 5,
          'start': '07:00',
          'end': '09:00',
          'visible': true,
          'replacesDay': false,
        }),
        AdminDoc('fri-deleted', {
          'type': 'mass',
          'nameAr': 'قداس الجمعة المحذوف',
          'weekday': 5,
          'start': '09:30',
          'end': '11:00',
          'visible': true,
          'replacesDay': false,
          'deletedAt': DateTime.utc(2026, 11, 5),
        }),
      ];

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'قداس',
          fields: liturgyDef.fields,
          data: {
            'type': 'mass',
            'nameAr': 'قداس مخفي',
            'date': '2026-11-06',
            'start': '07:00',
            'end': '09:00',
            'visible': false,
            'replacesDay': true,
          },
          existingDocs: existingDocs,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Hidden replacing liturgy shows dedicated explanation instead of empty-day copy.
      expect(find.byKey(const ValueKey('replacesDayPreview')), findsOneWidget);
      expect(find.textContaining('القداس مخفي حاليًا'), findsOneWidget);
      expect(find.textContaining('قداس الجمعة النشط'), findsNothing);

      // Toggle visible ON -> active mass shows, soft-deleted mass stays excluded.
      final listScrollable = find.byType(Scrollable).first;
      final visibleFinder = find.byKey(const ValueKey('field-visible'));
      await tester.scrollUntilVisible(visibleFinder, 200, scrollable: listScrollable);
      await tester.tap(visibleFinder);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('replacesDayPreview')), -200, scrollable: listScrollable);
      expect(find.textContaining('قداس الجمعة النشط'), findsOneWidget);
      expect(find.textContaining('قداس الجمعة المحذوف'), findsNothing);
    });

    testWidgets('AdminStateSwitch merges semantics, keeps single focus stop, and dims when disabled', (tester) async {
      final semHandle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(adminTestApp(
          Column(
            children: [
              AdminStateSwitch(
                key: const ValueKey('enabled-sw'),
                value: true,
                onLabel: 'Shown',
                offLabel: 'Hidden',
                title: const Text('Visible on site'),
                subtitle: const Text('Controls public visibility'),
                onChanged: (_) {},
              ),
              const AdminStateSwitch(
                key: ValueKey('disabled-sw'),
                value: false,
                onLabel: 'Shown',
                offLabel: 'Hidden',
                title: Text('Locked setting'),
                subtitle: Text('Disabled hint'),
                onChanged: null,
              ),
            ],
          ),
        ));
        await tester.pumpAndSettle();

        // Single merged semantic node combines title and switch state
        final enabledFinder = find.byKey(const ValueKey('enabled-sw'));
        final sem = tester.getSemantics(find.descendant(of: enabledFinder, matching: find.byType(Switch)));
        expect(sem.label, contains('Visible on site'));
        expect(sem.flagsCollection.isToggled, Tristate.isTrue);

        // InkWell does not register an extra keyboard focus target
        final inkWell = tester.widget<InkWell>(find.descendant(of: enabledFinder, matching: find.byType(InkWell)));
        expect(inkWell.canRequestFocus, isFalse);
        expect(inkWell.excludeFromSemantics, isTrue);

        // Disabled branch dims title, subtitle, and badge with Theme.disabledColor
        final disabledFinder = find.byKey(const ValueKey('disabled-sw'));
        final disabledThemeColor = Theme.of(tester.element(disabledFinder)).disabledColor;
        final badgeText = tester.widget<Text>(find.descendant(of: disabledFinder, matching: find.text('Hidden')));
        expect(badgeText.style?.color, disabledThemeColor);
        final titleStyle = DefaultTextStyle.of(tester.element(find.text('Locked setting'))).style;
        expect(titleStyle.color, disabledThemeColor);
      } finally {
        semHandle.dispose();
      }
    });
  });

  group('PR 3C: P1-12 admin status & optional expiry', () {
    test('evaluateAdminAccess handles active, stopped, expired, and none', () {
      final now = DateTime.utc(2026, 11, 14, 12, 0);
      expect(evaluateAdminAccess(null, now).status, AdminAccountStatus.none);
      expect(evaluateAdminAccess(null, now).isAllowed, isFalse);

      final missingFlags = evaluateAdminAccess({'email': 'e@x.org', 'role': 'editor'}, now);
      expect(missingFlags.status, AdminAccountStatus.active);
      expect(missingFlags.role, AdminRoles.editor);
      expect(missingFlags.isAllowed, isTrue);

      final ownerActive = evaluateAdminAccess({'role': 'owner', 'active': true}, now);
      expect(ownerActive.status, AdminAccountStatus.active);
      expect(ownerActive.role, AdminRoles.owner);
      expect(ownerActive.isAllowed, isTrue);

      final stoppedWithFuture = evaluateAdminAccess({
        'role': 'editor',
        'active': false,
        'expiresAt': now.add(const Duration(days: 3)),
      }, now);
      expect(stoppedWithFuture.status, AdminAccountStatus.stopped);
      expect(stoppedWithFuture.isAllowed, isFalse);

      final futureExpiry = evaluateAdminAccess({
        'role': 'editor',
        'active': true,
        'expiresAt': now.add(const Duration(seconds: 1)),
      }, now);
      expect(futureExpiry.status, AdminAccountStatus.active);
      expect(futureExpiry.isAllowed, isTrue);

      final exactExpiry = evaluateAdminAccess({
        'role': 'editor',
        'active': true,
        'expiresAt': now,
      }, now);
      expect(exactExpiry.status, AdminAccountStatus.expired);
      expect(exactExpiry.isAllowed, isFalse);

      final pastExpiry = evaluateAdminAccess({
        'role': 'editor',
        'expiresAt': now.subtract(const Duration(minutes: 5)),
      }, now);
      expect(pastExpiry.status, AdminAccountStatus.expired);
      expect(pastExpiry.isAllowed, isFalse);
    });

    testWidgets('AdminsScreen displays active/stopped switches, confirms toggles, clears expiry, and fits 320px at 200%', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final ctrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(ctrl.close);

      final futureDate = DateTime.utc(2099, 5, 20, 20, 59, 59);
      final pastDate = DateTime.utc(2020, 1, 1, 21, 59, 59);
      final repo = ReactiveAdminBackend(
        controller: ctrl,
        initialCollections: {
          'admins': [
            AdminDoc('own', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
            AdminDoc('ed1', {
              'email': 'active@church.org',
              'role': 'editor',
              'active': true,
              'expiresAt': futureDate,
            }),
            AdminDoc('ed2', {
              'email': 'paused@church.org',
              'role': 'editor',
              'active': false,
              'expiresAt': pastDate,
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'own'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Zero layout overflow at 320 px x 200%
      expect(tester.takeException(), isNull);

      // Check cards in alphabetical order: active@ (ed1) -> owner@ (own) -> paused@ (ed2)
      final outerScroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byKey(const ValueKey('admin-active-ed1')), 200, scrollable: outerScroll);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('admin-active-ed1')), matching: find.text('نشط')),
        findsOneWidget,
      );

      // Self active status renders styled badge instead of disabled switch
      await tester.scrollUntilVisible(find.byKey(const ValueKey('admin-self-active-own')), 200, scrollable: outerScroll);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-self-active-own')), findsOneWidget);
      expect(find.text('حسابك (نشط)'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-active-own')), findsNothing);
      expect(find.byKey(const ValueKey('admin-expiry-own')), findsNothing);

      // ed2 (paused@) comes after own
      await tester.scrollUntilVisible(find.byKey(const ValueKey('admin-active-ed2')), 200, scrollable: outerScroll);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('admin-active-ed2')), matching: find.text('موقوف')),
        findsOneWidget,
      );

      // Scroll back up to ed1 and tap active switch
      await tester.scrollUntilVisible(find.byKey(const ValueKey('admin-active-ed1')), -200, scrollable: outerScroll);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('admin-active-ed1')), matching: find.byType(Switch)));
      await tester.pumpAndSettle();

      expect(find.textContaining('active@church.org'), findsWidgets);
      expect(find.text('إيقاف المشرف'), findsOneWidget);

      // Cancelling leaves active unchanged
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('admin-active-ed1')), matching: find.text('نشط')),
        findsOneWidget,
      );

      // Confirming pauses the admin
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('admin-active-ed1')), matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إيقاف المشرف'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('admin-active-ed1')), matching: find.text('موقوف')),
        findsOneWidget,
      );

      // Clearing ed1 expiry removes expiresAt without sending an 'active' field
      repo.updates.clear();
      await tester.ensureVisible(find.byKey(const ValueKey('admin-clear-expiry-ed1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('admin-clear-expiry-ed1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-clear-expiry-ed1')), findsNothing);
      expect(repo.updates, isNotEmpty);
      expect(repo.updates.last.data.containsKey('active'), isFalse);
      expect(repo.updates.last.data['expiresAt'], isNull);
    });

    testWidgets('AdminsScreen hides expiry picker for owners, allows clearing legacy owner expiry, and clears expiresAt on promotion', (tester) async {
      final ctrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(ctrl.close);

      final futureDate = DateTime.utc(2099, 5, 20, 20, 59, 59);
      final repo = ReactiveAdminBackend(
        controller: ctrl,
        initialCollections: {
          'admins': [
            AdminDoc('own', {'email': 'a-own@church.org', 'role': 'owner', 'active': true}),
            AdminDoc('own2', {'email': 'b-own2@church.org', 'role': 'owner', 'active': true}),
            AdminDoc('own3', {
              'email': 'c-legacy-owner@church.org',
              'role': 'owner',
              'active': true,
              'expiresAt': futureDate,
            }),
            AdminDoc('ed1', {
              'email': 'd-ed@church.org',
              'role': 'editor',
              'active': true,
              'expiresAt': futureDate,
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'own'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Another owner without expiresAt has no expiry chip
      expect(find.byKey(const ValueKey('admin-expiry-own2')), findsNothing);

      // Legacy owner with expiresAt disables setting expiry, but still allows clearing it
      final legacyChip = tester.widget<ActionChip>(find.byKey(const ValueKey('admin-expiry-own3')));
      expect(legacyChip.onPressed, isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('admin-clear-expiry-own3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('admin-clear-expiry-own3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-expiry-own3')), findsNothing);
      expect(repo.updates.last.data.containsKey('active'), isFalse);

      // Promoting an editor who has expiresAt to owner clears expiresAt cleanly
      repo.updates.clear();
      repo.setAdminCalls.clear();
      await tester.ensureVisible(find.text('محرر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('محرر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('مالك (يدير المشرفين)').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('d-ed@church.org'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.setAdminCalls.last.uid, 'ed1');
      expect(repo.setAdminCalls.last.role, 'owner');
      expect(repo.updates.any((u) => u.id == 'ed1' && u.data.containsKey('expiresAt') && u.data['expiresAt'] == null), isTrue);
    });

    testWidgets('AdminsScreen confirms role promote/demote with email and role, cancel writes nothing, and add dialog localizes Email label', (tester) async {
      final ctrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(ctrl.close);

      final repo = ReactiveAdminBackend(
        controller: ctrl,
        initialCollections: {
          'admins': [
            AdminDoc('own', {'email': 'a-own@church.org', 'role': 'owner', 'active': true}),
            AdminDoc('own2', {'email': 'b-own2@church.org', 'role': 'owner', 'active': true}),
            AdminDoc('ed1', {'email': 'c-ed@church.org', 'role': 'editor', 'active': true}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'own'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Add Admin dialog uses localized Email label in Arabic
      await tester.tap(find.byKey(const ValueKey('admin-add-admin')));
      await tester.pumpAndSettle();
      expect(find.text('البريد الإلكتروني *'), findsOneWidget);
      expect(find.text('Email *'), findsNothing);
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();

      // Promote ed1: cancel must not write and keeps editor role
      repo.setAdminCalls.clear();
      repo.updates.clear();
      await tester.ensureVisible(find.text('محرر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('محرر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('مالك (يدير المشرفين)').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('c-ed@church.org'), findsWidgets);
      expect(find.textContaining('مالك (يدير المشرفين)'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.setAdminCalls, isEmpty);
      expect(repo.updates, isEmpty);

      // Promote ed1: confirm writes new role
      await tester.tap(find.text('محرر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('مالك (يدير المشرفين)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.setAdminCalls.last.uid, 'ed1');
      expect(repo.setAdminCalls.last.role, 'owner');

      // Demote own2: cancel writes nothing, confirm writes editor
      repo.setAdminCalls.clear();
      await tester.ensureVisible(find.byKey(const ValueKey('admin-card-own2')));
      await tester.pumpAndSettle();
      final own2Dropdown = find.descendant(
        of: find.byKey(const ValueKey('admin-card-own2')),
        matching: find.byType(DropdownButton<String>),
      );
      await tester.tap(own2Dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('محرر').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('b-own2@church.org'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.setAdminCalls, isEmpty);

      await tester.tap(own2Dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('محرر').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.setAdminCalls.last.uid, 'own2');
      expect(repo.setAdminCalls.last.role, 'editor');
    });

    testWidgets('AdminCheckGate blocks stopped/expired admins, revokes live, handles stream errors, chunks >24d timers, and unlocks when expiry is extended', (tester) async {
      final repo = TestAdminBackend();
      var signedOut = 0;

      // 1. Stopped admin
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminCheckGate(
            repo: repo,
            uid: 'u1',
            email: 'stopped@church.org',
            loadAccess: () async => const AdminAccess(role: 'editor', status: AdminAccountStatus.stopped),
            accessChanges: const Stream.empty(),
            rememberMe: false,
            onSignOut: () => signedOut++,
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('تم إيقاف هذا الحساب مؤقتًا من مالك اللوحة.'), findsOneWidget);
      await tester.tap(find.text('تسجيل الخروج'));
      expect(signedOut, 1);

      // 2. Expired admin
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminCheckGate(
            repo: repo,
            uid: 'u2',
            email: 'exp@church.org',
            loadAccess: () async => AdminAccess(
              role: 'editor',
              status: AdminAccountStatus.expired,
              expiresAt: DateTime.utc(2020, 1, 1),
            ),
            accessChanges: const Stream.empty(),
            rememberMe: false,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('انتهت صلاحية هذا الحساب المؤقت.'), findsOneWidget);

      // 3. Live revocation via accessChanges while dashboard is open; stream error preserves last live decision
      final liveCtrl = StreamController<AdminAccess>.broadcast();
      addTearDown(liveCtrl.close);
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminCheckGate(
            repo: repo,
            uid: 'u3',
            email: 'live@church.org',
            loadAccess: () async => const AdminAccess(role: 'editor', status: AdminAccountStatus.active),
            accessChanges: liveCtrl.stream,
            rememberMe: true, // keep idle timer off in this test
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      liveCtrl.add(const AdminAccess(role: 'editor', status: AdminAccountStatus.stopped));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.text('تم إيقاف هذا الحساب مؤقتًا من مالك اللوحة.'), findsOneWidget);

      // Stream error after live stopped decision must NOT revert to initial active loadAccess
      liveCtrl.addError(StateError('network blip'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.text('تم إيقاف هذا الحساب مؤقتًا من مالك اللوحة.'), findsOneWidget);

      // Stream error before any live decision shows retry error screen instead of stale initialData
      final errCtrl = StreamController<AdminAccess>.broadcast();
      addTearDown(errCtrl.close);
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminCheckGate(
            repo: repo,
            uid: 'u3-err',
            email: 'err@church.org',
            loadAccess: () async => const AdminAccess(role: 'editor', status: AdminAccountStatus.active),
            accessChanges: errCtrl.stream,
            rememberMe: true,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      errCtrl.addError(StateError('stream denied'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.text('إعادة المحاولة'), findsOneWidget);

      // 4. Expiry timer locks open dashboard once expiresAt elapses, and unlocks when extended
      final timerCtrl = StreamController<AdminAccess>.broadcast();
      addTearDown(timerCtrl.close);
      final soon = DateTime.now().toUtc().add(const Duration(seconds: 5));
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminCheckGate(
            repo: repo,
            uid: 'u4',
            email: 'timer@church.org',
            loadAccess: () async => AdminAccess(role: 'editor', status: AdminAccountStatus.active, expiresAt: soon),
            accessChanges: timerCtrl.stream,
            rememberMe: true,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.textContaining('انتهت صلاحية هذا الحساب المؤقت.'), findsOneWidget);

      // Extending expiresAt to a later timestamp unlocks immediately
      final extended = DateTime.now().toUtc().add(const Duration(hours: 2));
      timerCtrl.add(AdminAccess(role: 'editor', status: AdminAccountStatus.active, expiresAt: extended));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      // 5. >30-day expiresAt does NOT prematurely lock at 25 days, and locks after full 30 days
      final monthAhead = DateTime.now().toUtc().add(const Duration(days: 30));
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminCheckGate(
            repo: repo,
            uid: 'u5',
            email: 'month@church.org',
            loadAccess: () async => AdminAccess(role: 'editor', status: AdminAccountStatus.active, expiresAt: monthAhead),
            accessChanges: const Stream.empty(),
            rememberMe: true,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      await tester.pump(const Duration(days: 25));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      await tester.pump(const Duration(days: 6));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.textContaining('انتهت صلاحية هذا الحساب المؤقت.'), findsOneWidget);
    });
  });

  group('AdminCheckGate denied-access account code copy', () {
    testWidgets(
      'shows BiDi-isolated account code, >=48x48 copy button across denied states, and hides when uid is blank',
      _testGateDeniedAccountCodeVisibility,
    );
    testWidgets(
      'copies raw uid on tap with localized SnackBar and shows selectable fallback on clipboard error',
      _testGateDeniedClipboardSuccessAndFallback,
    );
    testWidgets(
      'renders denied-access card without overflow at 320px width and 200% text scale in Arabic RTL and English LTR',
      _testGateDenied320px200Scale,
    );
  });
}

Future<void> _pumpDeniedGate(
  WidgetTester tester, {
  required AdminAccess access,
  required String uid,
  required Locale locale,
}) async {
  await tester.pumpWidget(ProviderScope(
    child: adminTestApp(
      AdminCheckGate(
        repo: TestAdminBackend(),
        uid: uid,
        email: 'servant@church.org',
        loadAccess: () async => access,
        accessChanges: const Stream.empty(),
        rememberMe: false,
        onSignOut: () {},
      ),
      locale: locale,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _testGateDeniedAccountCodeVisibility(WidgetTester tester) async {
  const uid = 'servant-uid-42XYZ';
  final cases = [
    (const AdminAccess(role: null, status: AdminAccountStatus.none), true),
    (const AdminAccess(role: 'editor', status: AdminAccountStatus.stopped), false),
    (AdminAccess(role: 'editor', status: AdminAccountStatus.expired, expiresAt: DateTime.utc(2020, 1, 1)), false),
  ];

  for (final isAr in [true, false]) {
    final locale = Locale(isAr ? 'ar' : 'en');
    final copyLabel = isAr ? 'نسخ كود حسابي' : 'Copy my account code';
    for (final (access, expectHint) in cases) {
      await _pumpDeniedGate(tester, access: access, uid: uid, locale: locale);
      final codeText = tester.widget<SelectableText>(find.byKey(const ValueKey('admin-gate-account-code'))).data;
      final btnSize = tester.getSize(find.byKey(const ValueKey('admin-gate-copy-code')));
      expect(
        {
          'code': codeText,
          'copyLabel': find.text(copyLabel).evaluate().length,
          'hintVisible': find.byKey(const ValueKey('admin-gate-not-admin-hint')).evaluate().isNotEmpty,
          'minTarget': btnSize.width >= 48 && btnSize.height >= 48,
        },
        {
          'code': ltrIsolate(uid),
          'copyLabel': 1,
          'hintVisible': expectHint,
          'minTarget': true,
        },
      );
    }
  }

  await _pumpDeniedGate(
    tester,
    access: const AdminAccess(role: null, status: AdminAccountStatus.none),
    uid: '   ',
    locale: const Locale('ar'),
  );
  expect(
    {
      'box': find.byKey(const ValueKey('admin-gate-account-code-box')).evaluate().length,
      'copy': find.byKey(const ValueKey('admin-gate-copy-code')).evaluate().length,
      'hint': find.byKey(const ValueKey('admin-gate-not-admin-hint')).evaluate().length,
    },
    {'box': 0, 'copy': 0, 'hint': 0},
  );
}

Future<void> _testGateDeniedClipboardSuccessAndFallback(WidgetTester tester) async {
  const uid = 'srv-raw-uid-99';
  String? copiedText;
  var shouldFail = false;

  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      if (shouldFail) throw PlatformException(code: 'clipboard_denied');
      copiedText = (call.arguments as Map)['text'] as String?;
      return null;
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

  for (final isAr in [true, false]) {
    final locale = Locale(isAr ? 'ar' : 'en');
    await _pumpDeniedGate(
      tester,
      access: const AdminAccess(role: null, status: AdminAccountStatus.none),
      uid: uid,
      locale: locale,
    );

    shouldFail = false;
    copiedText = null;
    await tester.tap(find.byKey(const ValueKey('admin-gate-copy-code')));
    await tester.pumpAndSettle();
    expect(
      {
        'copied': copiedText,
        'snack': find.text(isAr ? 'تم نسخ كود حسابك' : 'Account code copied').evaluate().length,
      },
      {'copied': uid, 'snack': 1},
    );

    shouldFail = true;
    await tester.tap(find.byKey(const ValueKey('admin-gate-copy-code')));
    await tester.pumpAndSettle();
    final fallbackText = tester.widget<SelectableText>(
      find.descendant(of: find.byType(SnackBar), matching: find.byType(SelectableText)),
    ).data;
    expect(
      fallbackText,
      allOf(
        contains(isAr ? 'تعذّر النسخ تلقائيًا' : 'Could not copy automatically'),
        contains(ltrIsolate(uid)),
      ),
    );
  }
}

Future<void> _testGateDenied320px200Scale(WidgetTester tester) async {
  AdminEnvGuard.debugOverride = true;
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(() {
    AdminEnvGuard.debugOverride = null;
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });

  const uid = 'servantUidExample1234567890ABCD';
  for (final locale in const [Locale('ar'), Locale('en')]) {
    await _pumpDeniedGate(
      tester,
      access: const AdminAccess(role: null, status: AdminAccountStatus.none),
      uid: uid,
      locale: locale,
    );
    final btnSize = tester.getSize(find.byKey(const ValueKey('admin-gate-copy-code')));
    expect(
      {
        'exception': tester.takeException(),
        'codeVisible': find.byKey(const ValueKey('admin-gate-account-code')).evaluate().length,
        'minTarget': btnSize.width >= 48 && btnSize.height >= 48,
      },
      {'exception': null, 'codeVisible': 1, 'minTarget': true},
    );
  }
}
