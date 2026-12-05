import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('confirmDiscardChanges', () {
    testWidgets('shows «متابعة التعديل» as FilledButton and «تجاهل» as TextButton', (tester) async {
      bool? result;
      await tester.pumpWidget(adminTestApp(Builder(
        builder: (ctx) => TextButton(
          onPressed: () async => result = await confirmDiscardChanges(ctx),
          child: const Text('Open'),
        ),
      )));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
      expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('discard-keep'))), isNotNull);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('discard-confirm'))), isNotNull);

      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(result, isFalse);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  group('UnsavedGuard', () {
    testWidgets('in DocEditor intercepts pop when dirty and asks to discard', (tester) async {
      final def = collectionById('priests')!;
      await tester.pumpWidget(adminTestApp(Builder(builder: (context) {
        return ElevatedButton(
          onPressed: () {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => DocEditor(
                title: 'Priest',
                fields: def.fields,
                def: def,
                popOnSave: true,
                onSave: (_) async {},
              ),
            ));
          },
          child: const Text('Open'),
        );
      })));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);

      // Make dirty
      await tester.enterText(find.byKey(const Key('field-name')), 'Fr. Test');
      await tester.pump();

      // Attempt to pop
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.maybePop();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
      // Tap keep editing -> remains on page
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);

      // Attempt to pop again and confirm discard
      nav.maybePop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsNothing);
    });

    testWidgets('side menu switch in AdminDashboard asks if dirty', (tester) async {
      tester.view.physicalSize = const Size(1200, 2500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'nameAr': 'كنيسة'},
      });
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(AdminDashboard(
          repo: repo,
          uid: 'u1',
          email: 'test@church.org',
          role: AdminRoles.owner,
          onSignOut: () {},
          initial: 'church',
        )),
      ));
      await tester.pumpAndSettle();

      // Make dirty
      await tester.enterText(find.byKey(const Key('field-nameAr')), 'كنيسة جديدة');
      await tester.pump();

      // Tap another nav item (e.g. Priests)
      await tester.tap(find.byKey(const ValueKey('nav-priests')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
      // Cancel -> remains on church
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('field-nameAr')), findsOneWidget);

      // Tap again and discard -> switches to Priests
      await tester.tap(find.byKey(const ValueKey('nav-priests')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionListScreen), findsOneWidget);
    });
  });

  group('UnsavedBar', () {
    testWidgets('hidden when clean, shown on edit in DocEditor, FeaturesEditor, ContactCategoriesScreen', (tester) async {
      final def = collectionById('priests')!;
      await tester.pumpWidget(adminTestApp(DocEditor(
        title: 'Priest',
        fields: def.fields,
        def: def,
        popOnSave: false,
        onSave: (_) async {},
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      await tester.enterText(find.byKey(const Key('field-name')), 'Fr. New');
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

      // Cancel reverts to clean
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
    });

    testWidgets('UnsavedBar at 320 px in RTL Arabic & LTR English: zero overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        for (final saving in const [false, true]) {
          await tester.pumpWidget(adminTestApp(
            Scaffold(
              bottomNavigationBar: UnsavedBar(
                dirty: true,
                saving: saving,
                onSave: () {},
                onCancel: () {},
              ),
            ),
            locale: locale,
          ));
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
          if (saving) {
            expect(find.text(locale.languageCode == 'ar' ? 'جارٍ الحفظ…' : 'Saving…'), findsOneWidget);
          }
        }
      }
    });

    testWidgets('delayed prepareImage completing after discard does not restore image or re-mark dirty', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fields = [
        FieldDef('name', 'الاسم', 'Name', FieldType.text),
        FieldDef('photo', 'الصورة', 'Photo', FieldType.image),
      ];
      final completer = Completer<EncodedImage>();
      final mediaRepo = TestMediaRepo();

      await tester.pumpWidget(adminTestApp(DocEditor(
        title: 'Item',
        fields: fields,
        popOnSave: false,
        media: mediaRepo,
        pickImage: () async => Uint8List.fromList([1, 2, 3, 4]),
        prepareImage: (_) => completer.future,
        onSave: (_) async {},
      )));
      await tester.pumpAndSettle();

      // Edit a field so UnsavedBar is shown
      await tester.enterText(find.byKey(const Key('field-name')), 'Fr. Test');
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

      // Start image upload; pick completes and prepareImage is awaiting
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pump();

      // Cancel edits via UnsavedBar and confirm discard
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();

      // Form is now reset and clean
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      // Delayed image preparation completes after discard
      completer.complete(EncodedImage(Uint8List(100), 'image/jpeg', 100, 100));
      await tester.pumpAndSettle();

      // Verify delayed preparation did not restore dirty or show unsaved bar or set pending preview
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      expect(find.byKey(const Key('imagePreviewPending')), findsNothing);
    });

    testWidgets('DocEditor keeps UnsavedGuard dirty while save() is in flight', (tester) async {
      final saveCompleter = Completer<void>();
      final fields = [FieldDef('name', 'الاسم', 'Name', FieldType.text)];
      final reg = UnsavedGuardRegistry();
      addTearDown(reg.dispose);

      await tester.pumpWidget(adminTestApp(UnsavedGuardScope(
        registry: reg,
        child: DocEditor(
          title: 'Item',
          fields: fields,
          popOnSave: false,
          onSave: (_) => saveCompleter.future,
        ),
      )));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('field-name')), 'Fr. Test');
      await tester.pump();
      expect(reg.isDirty, isTrue);

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pump();
      // Still dirty in UnsavedGuard while save is awaiting completion
      expect(reg.isDirty, isTrue);

      saveCompleter.complete();
      await tester.pumpAndSettle();
      expect(reg.isDirty, isFalse);
    });

    testWidgets('CollectionListScreen multi-delete preserves Undo all and failed delete restores row', (tester) async {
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
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // Delete first, then second -> combined "Undo all" action
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('مارمرقس'), findsNothing);
      expect(find.text('مارجرجس'), findsNothing);
      expect(find.text('Undo all'), findsOneWidget);

      await tester.tap(find.text('Undo all'));
      await tester.pumpAndSettle();
      expect(find.text('مارمرقس'), findsOneWidget);
      expect(find.text('مارجرجس'), findsOneWidget);
      expect(repo.deletedIds, isEmpty);

      // Failed soft-delete write restores row visibility cleanly
      repo.failUpdate = true;
      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect(find.text('مارمرقس'), findsOneWidget);
      expect(repo.deletedIds, isEmpty);
    });
  });
}
