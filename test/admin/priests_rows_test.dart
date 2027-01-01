import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR 3F: P2-20, P2-22, P2-24 — priests merge, row actions & top-of-form layout', () {
    testWidgets('P2-20: serving/departed filter chips, defaulted add, isolated reorder ranges, & legacy dest',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'priests': [
          AdminDoc('s1', {'name': 'أبونا مينا', 'rank': 'priest', 'order': 10, 'visible': true}), // missing=serving
          AdminDoc('s2', {'name': 'أبونا بشوي', 'rank': 'priest', 'status': 'serving', 'order': 20, 'visible': true}),
          AdminDoc('d1', {'name': 'أبونا مرقس', 'rank': 'hegumen', 'status': 'departed', 'order': 1010, 'visible': true}),
          AdminDoc('d2', {'name': 'أبونا بولس', 'rank': 'priest', 'status': 'departed', 'order': 1020, 'visible': true}),
        ],
      });
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Default 'all' shows all 4, and blocks moving across groups.
      expect(find.text('أبونا مينا'), findsOneWidget);
      expect(find.text('أبونا مرقس'), findsOneWidget);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('moveDown-s2'))).onPressed, isNull);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('moveUp-d1'))).onPressed, isNull);

      // Reordering s2 up in 'all' view only sends serving IDs with base 0.
      await tester.tap(find.byKey(const ValueKey('moveUp-s2')));
      await tester.pumpAndSettle();
      expect(repo.reorderCalls.last.collection, 'priests');
      expect(repo.reorderCalls.last.ids, ['s2', 's1']);
      expect(repo.reorderCalls.last.base, 0);

      // Serving filter shows only serving priests.
      await tester.tap(find.byKey(const ValueKey('priestFilter-serving')));
      await tester.pumpAndSettle();
      expect(find.text('أبونا مينا'), findsOneWidget);
      expect(find.text('أبونا بشوي'), findsOneWidget);
      expect(find.text('أبونا مرقس'), findsNothing);

      // Departed filter shows only departed priests, reorders with base 1000 only departed IDs.
      await tester.tap(find.byKey(const ValueKey('priestFilter-departed')));
      await tester.pumpAndSettle();
      expect(find.text('أبونا مينا'), findsNothing);
      expect(find.text('أبونا مرقس'), findsOneWidget);
      expect(find.text('أبونا بولس'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('moveDown-d1')));
      await tester.pumpAndSettle();
      expect(repo.reorderCalls.last.collection, 'priests');
      expect(repo.reorderCalls.last.ids, ['d2', 'd1']);
      expect(repo.reorderCalls.last.base, 1000);

      // Adding under departed filter defaults status to 'departed' on save.
      await tester.tap(find.byKey(const ValueKey('admin-add-priests')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-name')), 'أبونا يوسف');
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(repo.savedDocs.last.data['status'], 'departed');

      // Deep linking legacy 'departedPriests' destination normalizes to 'priests'.
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u-ed',
            email: 'editor@church.org',
            role: AdminRoles.editor,
            onSignOut: () {},
            initial: 'departedPriests',
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('priestFilter-departed')), findsOneWidget);
    });

    testWidgets('P2-22: row tap opens editor, openItem uses external-link icon, delete is separated & named',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا مينا', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
        'categories': [
          AdminDoc('cat1', {'nameAr': 'قسم الشباب', 'slug': 'youth', 'visible': true, 'order': 10}),
        ],
        'entries': [
          AdminDoc('e1', {'categoryId': 'cat1', 'titleAr': 'اجتماع الخدام', 'visible': true, 'order': 10}),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // openItem-<id> uses open_in_new_rounded and has a clear Arabic label/tooltip.
      final openBtn = find.byKey(const ValueKey('openItem-p1'));
      expect(openBtn, findsOneWidget);
      expect(find.descendant(of: openBtn, matching: find.byIcon(Icons.open_in_new_rounded)), findsOneWidget);
      expect(find.descendant(of: openBtn, matching: find.text('عرض بالموقع')), findsOneWidget);

      // Delete has visible text label and sits in bottom row, vertically below visibility eye icon.
      final visFinder = find.byKey(const ValueKey('visibility-p1'));
      final delFinder = find.byKey(const ValueKey('delete-p1'));
      expect(find.descendant(of: delFinder, matching: find.text('حذف')), findsOneWidget);
      expect(tester.getTopLeft(delFinder).dy, greaterThan(tester.getBottomLeft(visFinder).dy));

      // Tapping the row opens DocEditor.
      await tester.tap(find.text('أبونا مينا'));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Categories & sub-entries also separate delete from visibility, and category uses open_in_new_rounded.
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      final visEntry = find.byKey(const ValueKey('visibilityEntry-e1'));
      final delEntry = find.byKey(const ValueKey('deleteEntry-e1'));
      final openCat = find.byKey(const ValueKey('openItem-cat1'));
      expect(find.descendant(of: openCat, matching: find.byIcon(Icons.open_in_new_rounded)), findsOneWidget);
      expect(find.descendant(of: delEntry, matching: find.text('حذف')), findsOneWidget);
      expect(tester.getTopLeft(delEntry).dy, greaterThanOrEqualTo(tester.getBottomLeft(visEntry).dy));
    });

    testWidgets('row visibility eye shows spinner, ignores rapid double-tap, and completes cleanly on all 4 row builders',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا تادرس', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
        'categories': [
          AdminDoc('shared-id', {'nameAr': 'قسم الشباب', 'slug': 'youth', 'visible': true, 'order': 10}),
        ],
        'entries': [
          AdminDoc('shared-id', {'categoryId': 'shared-id', 'titleAr': 'اجتماع الخدام', 'visible': true, 'order': 10}),
        ],
        'pages': [
          AdminDoc('sp1', {
            'titleAr': 'صفحة القسم',
            'slug': 'sec-page',
            'placement': 'section',
            'categoryId': 'shared-id',
            'visible': true,
          }),
        ],
      });
      addTearDown(repo.dispose);

      // 1) Standard _tile on priests
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final p1Completer = repo.hold('priests', 'p1');
      final p1Btn = find.byKey(const ValueKey('visibility-p1'));
      await tester.tap(p1Btn);
      await tester.pump();

      expect(find.descendant(of: p1Btn, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
      expect(tester.widget<IconButton>(p1Btn).onPressed, isNull);
      expect(tester.widget<IconButton>(p1Btn).tooltip, 'جارٍ الحفظ…');
      await tester.tap(p1Btn, warnIfMissed: false);
      await tester.pump();
      expect(repo.updates.where((u) => u.collection == 'priests' && u.id == 'p1'), hasLength(1));
      expect(find.byType(DocEditor), findsNothing);

      p1Completer.complete();
      await tester.pumpAndSettle();
      expect(p1Btn, findsOneWidget);
      expect(find.descendant(of: p1Btn, matching: find.byType(CircularProgressIndicator)), findsNothing);
      expect(find.descendant(of: p1Btn, matching: find.byIcon(Icons.visibility_off_outlined)), findsOneWidget);
      expect(tester.widget<IconButton>(p1Btn).tooltip, 'إظهار في الموقع');
      expect(find.text('أصبح العنصر مخفيًا'), findsOneWidget);

      // 2) Categories screen: _categoryTile, _sectionPageRow, and _entryRow sharing 'shared-id'
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final catCompleter = repo.hold('categories', 'shared-id');
      final entryCompleter = repo.hold('entries', 'shared-id');
      final pageCompleter = repo.hold('pages', 'sp1');

      final catBtn = find.byKey(const ValueKey('visibility-shared-id'));
      final entryBtn = find.byKey(const ValueKey('visibilityEntry-shared-id'));
      final pageBtn = find.byKey(const ValueKey('visibilitySectionPage-sp1'));

      // Tap category eye -> locked with spinner, while entry & page with same/different IDs stay interactive.
      await tester.tap(catBtn);
      await tester.pump();
      expect(find.descendant(of: catBtn, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
      expect(tester.widget<IconButton>(catBtn).onPressed, isNull);
      expect(tester.widget<IconButton>(entryBtn).onPressed, isNotNull);
      expect(tester.widget<IconButton>(pageBtn).onPressed, isNotNull);

      await tester.tap(entryBtn);
      await tester.tap(pageBtn);
      await tester.pump();
      expect(find.descendant(of: entryBtn, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
      expect(find.descendant(of: pageBtn, matching: find.byType(CircularProgressIndicator)), findsOneWidget);

      catCompleter.complete();
      entryCompleter.complete();
      pageCompleter.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.descendant(of: catBtn, matching: find.byIcon(Icons.visibility_off_outlined)), findsOneWidget);
      expect(find.descendant(of: entryBtn, matching: find.byIcon(Icons.visibility_off_outlined)), findsOneWidget);
      expect(find.descendant(of: pageBtn, matching: find.byIcon(Icons.visibility_off_outlined)), findsOneWidget);
    });

    testWidgets('row visibility eye rolls back visual state and shows error SnackBar when update fails',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا بولس', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final c = repo.hold('priests', 'p1');
      final btn = find.byKey(const ValueKey('visibility-p1'));
      await tester.tap(btn);
      await tester.pump();
      expect(find.descendant(of: btn, matching: find.byType(CircularProgressIndicator)), findsOneWidget);

      c.completeError(FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Denied',
      ));
      await tester.pumpAndSettle();

      // Reverted to visible: true
      expect(find.descendant(of: btn, matching: find.byType(CircularProgressIndicator)), findsNothing);
      expect(find.descendant(of: btn, matching: find.byIcon(Icons.visibility_outlined)), findsOneWidget);
      expect(tester.widget<IconButton>(btn).onPressed, isNotNull);
      expect(tester.widget<IconButton>(btn).tooltip, 'إخفاء من الموقع');
      expect(find.text('ظاهر'), findsOneWidget);
      expect(find.textContaining('صلاحيات غير كافية لتنفيذ هذه العملية'), findsOneWidget);
      expect(find.textContaining('[permission-denied]'), findsNothing);
    });

    testWidgets('filtered-out visibility toggle clears _optimisticVisible on stream update and sub-row swaps ignore old epoch',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // 1. Filter to Visible, hide 'p1' so it disappears from visible list, then externally stream visible: true.
      final repo = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا فلان', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
        'categories': [
          AdminDoc('cat1', {'nameAr': 'قسم ١', 'slug': 'sec1', 'visible': true, 'order': 10}),
        ],
        'entries': [
          AdminDoc('shared-sub', {'categoryId': 'cat1', 'titleAr': 'عنصر مشترك', 'visible': true, 'order': 10}),
        ],
        'pages': [
          AdminDoc('shared-sub', {'categoryId': 'cat1', 'titleAr': 'صفحة مشتركة', 'slug': 'shared-sub', 'visible': true, 'order': 10}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Switch filter to Visible ('الظاهر').
      await tester.tap(find.text('الظاهر'));
      await tester.pumpAndSettle();

      final hideCompleter = repo.hold('priests', 'p1');
      await tester.tap(find.byKey(const ValueKey('visibility-p1')));
      await tester.pump();

      // Verify tap-absorption GestureDetector excludes semantics while button is disabled.
      final p1Gesture = tester.widget<GestureDetector>(
        find.ancestor(of: find.byKey(const ValueKey('visibility-p1')), matching: find.byType(GestureDetector)).first,
      );
      expect(p1Gesture.excludeFromSemantics, isTrue);

      hideCompleter.complete();
      await tester.pumpAndSettle();
      // Under ListFilter.visible, p1 is filtered out of built rows.
      expect(find.byKey(const ValueKey('visibility-p1')), findsNothing);

      // Simulate another admin restoring visible: true via external update while ListFilter.visible is still active.
      await repo.update('priests', 'p1', {'visible': true});
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('visibility-p1')), findsOneWidget);
      expect(find.text('ظاهر'), findsOneWidget);
      expect(find.text('مخفي'), findsNothing);

      // Let the previous 2 s SnackBar expire before checking step 2's SnackBar absence.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      // 2. Categories sub-row (targetDef != null) in-flight when collection swaps on SAME repo -> ignored cleanly.
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final entryHold = repo.hold('entries', 'shared-sub');
      await tester.tap(find.byKey(const ValueKey('visibilityEntry-shared-sub')));
      await tester.pump();

      // Swap widget.def on SAME repo before entryHold completes!
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('pages')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      entryHold.complete();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('newer visibility snapshot with omitted intermediate state releases optimistic override',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا فلان', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Hide completes without delivering the intermediate `visible: false` snapshot first;
      // then a newer authoritative `visible: true` snapshot arrives from another admin.
      repo.emitOnUpdate = false;
      await tester.tap(find.byKey(const ValueKey('visibility-p1')));
      await tester.pumpAndSettle();

      expect(find.text('مخفي'), findsOneWidget);
      expect(find.text('ظاهر'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('visibility-p1')),
          matching: find.byIcon(Icons.visibility_off_outlined),
        ),
        findsOneWidget,
      );

      repo.collections['priests']![0].data['visible'] = true;
      repo.emitSnapshot('priests');
      await tester.pumpAndSettle();

      expect(find.text('ظاهر'), findsOneWidget);
      expect(find.text('مخفي'), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('visibility-p1')), matching: find.byIcon(Icons.visibility_outlined)), findsOneWidget);
    });

    testWidgets(
        'stale snapshot delivered before Hide completes but built afterward does not clear optimistic Hide',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا فلان', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final hideHold = repo.hold('priests', 'p1');
      repo.emitOnUpdate = false;
      await tester.tap(find.byKey(const ValueKey('visibility-p1')));
      await tester.pump();

      // Deliver a stale `visible: true` snapshot at t=0, flush microtasks before completing Hide at t=1ms,
      // and then pump a frame at t=5ms so the frame builds after Hide has already settled.
      repo.emitSnapshot('priests');
      Timer(const Duration(milliseconds: 1), hideHold.complete);
      await tester.pump(const Duration(milliseconds: 5));
      await tester.pumpAndSettle();

      expect(find.text('مخفي'), findsOneWidget);
      expect(find.text('ظاهر'), findsNothing);

      // A genuinely newer snapshot delivered after Hide settled clears the optimistic override.
      repo.collections['priests']![0].data['visible'] = true;
      repo.emitSnapshot('priests');
      await tester.pumpAndSettle();

      expect(find.text('ظاهر'), findsOneWidget);
      expect(find.text('مخفي'), findsNothing);
    });

    testWidgets(
        'unrelated collection snapshot does not clear pending page optimistic visibility on categories screen',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'categories': [
          AdminDoc('cat1', {'nameAr': 'قسم ١', 'slug': 'sec1', 'visible': true, 'order': 10}),
        ],
        'entries': [
          AdminDoc('e1', {'categoryId': 'cat1', 'titleAr': 'عنصر ١', 'visible': true, 'order': 10}),
        ],
        'pages': [
          AdminDoc('sp1', {
            'placement': 'section',
            'categoryId': 'cat1',
            'titleAr': 'صفحة ١',
            'slug': 'sp1',
            'visible': true,
            'order': 10,
          }),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Toggle section page sp1 offline of snapshot delivery so _settledAtStreamSeq['pages:sp1'] stays stamped.
      repo.emitOnUpdate = false;
      final spBtn = find.byKey(const ValueKey('visibilitySectionPage-sp1'));
      await tester.tap(spBtn);
      await tester.pumpAndSettle();
      expect(find.descendant(of: spBtn, matching: find.byIcon(Icons.visibility_off_outlined)), findsOneWidget);

      // Unrelated snapshot on entries must NOT clear the pending pages:sp1 override.
      repo.collections['entries']![0].data['titleAr'] = 'عنصر ١ محدث';
      repo.emitSnapshot('entries');
      await tester.pumpAndSettle();
      expect(find.text('عنصر ١ محدث'), findsOneWidget);
      expect(find.descendant(of: spBtn, matching: find.byIcon(Icons.visibility_off_outlined)), findsOneWidget);

      // A newer snapshot on pages itself DOES release the override to the authoritative value.
      repo.collections['pages']![0].data['visible'] = true;
      repo.emitSnapshot('pages');
      await tester.pumpAndSettle();
      expect(find.descendant(of: spBtn, matching: find.byIcon(Icons.visibility_outlined)), findsOneWidget);
    });

    testWidgets(
        'rapid taps on row visibility eye at 320px / 200% keep >=48x48 hit target, write once, and never open DocEditor',
        variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}),
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final repo = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا فلان', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final btn = find.byKey(const ValueKey('visibility-p1'));
      await tester.scrollUntilVisible(btn, 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(btn);
      await tester.pumpAndSettle();
      final idleSize = tester.getSize(btn);
      final idleTopLeft = tester.getTopLeft(btn);
      expect(idleSize.width, greaterThanOrEqualTo(48));
      expect(idleSize.height, greaterThanOrEqualTo(48));

      // Tap near outer edge while enabled, then rapid taps while saving must not open DocEditor.
      final outerCorner = idleTopLeft + const Offset(2, 2);
      final c = repo.hold('priests', 'p1');
      await tester.tapAt(outerCorner); // Tap 1 near edge of enabled 48x48 target
      expect(repo.updates.where((u) => u.collection == 'priests' && u.id == 'p1'), hasLength(1));
      await tester.tap(btn); // Tap 2 before rebuild: ignored by _togglingVisibility
      await tester.pump();

      final savingSize = tester.getSize(btn);
      final savingTopLeft = tester.getTopLeft(btn);
      expect(savingSize.width, greaterThanOrEqualTo(48));
      expect(savingSize.height, greaterThanOrEqualTo(48));
      expect((savingTopLeft - idleTopLeft).distance, lessThanOrEqualTo(0.1));
      expect(find.descendant(of: btn, matching: find.byType(CircularProgressIndicator)), findsOneWidget);

      await tester.tap(btn, warnIfMissed: false); // Tap 3 while saving
      await tester.tapAt(outerCorner); // Tap 4 on outer 48x48 rim while saving
      // Trailing space directly beneath eye button is outside ListTile InkWell and never opens DocEditor.
      await tester.tapAt(tester.getRect(btn).bottomCenter + const Offset(0, 6));
      await tester.pump();
      expect(find.byType(DocEditor), findsNothing);

      // Start another tap while saving, finish the backend write BEFORE pointerUp, then release.
      final heldTap = await tester.startGesture(tester.getCenter(btn));
      await tester.pump();
      c.complete();
      await tester.pumpAndSettle();
      await heldTap.up();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DocEditor), findsNothing);
      expect(repo.updates.where((u) => u.collection == 'priests' && u.id == 'p1'), hasLength(1));

      // Tapping the row body (title) still opens DocEditor normally.
      await tester.tap(find.text('أبونا فلان'));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
    });

    testWidgets(
        'desktop visibility eye: 5 rapid taps during write toggle once, taps 0.6s apart toggle separately, and never open DocEditor',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = ControlledUpdateBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l1', {'type': 'mass', 'nameAr': 'قداس الأحد', 'weekday': 7, 'start': '07:00', 'visible': true}),
        ],
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final btn = find.byKey(const ValueKey('visibility-l1'));
      final rect = tester.getRect(btn);

      // 5 rapid taps while write is in flight -> exactly 1 write, 0 DocEditor opens.
      final firstWrite = repo.hold('liturgies', 'l1');
      for (var i = 0; i < 5; i++) {
        await tester.tapAt(i.isEven ? rect.center : rect.topLeft + const Offset(2, 2));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(repo.updates.where((u) => u.collection == 'liturgies' && u.id == 'l1'), hasLength(1));
      expect(find.byType(DocEditor), findsNothing);

      // Finish first write, wait 600ms, then tap again (separate intentional toggle) -> 2nd write, still 0 DocEditor.
      firstWrite.complete();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      final secondWrite = repo.hold('liturgies', 'l1');
      await tester.tap(btn);
      await tester.pump();
      // Tap rim and trailing edge directly beneath eye while second write settles -> still never opens DocEditor.
      await tester.tapAt(rect.bottomRight - const Offset(1, 1));
      await tester.tapAt(rect.bottomCenter + const Offset(0, 4));
      secondWrite.complete();
      await tester.pumpAndSettle();

      final visUpdates = repo.updates.where((u) => u.collection == 'liturgies' && u.id == 'l1').toList();
      expect(visUpdates, hasLength(2));
      expect(visUpdates[0].data['visible'], isFalse);
      expect(visUpdates[1].data['visible'], isTrue);
      expect(find.byType(DocEditor), findsNothing);
    });

    testWidgets('row visibility in-flight completion after dispose or repo swap does not throw', (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo1 = ControlledUpdateBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'name': 'أبونا يوحنا', 'rank': 'priest', 'status': 'serving', 'visible': true}),
          AdminDoc('p2', {'name': 'أبونا متى', 'rank': 'priest', 'status': 'serving', 'visible': true}),
        ],
      });
      final repo2 = ControlledUpdateBackend(initialCollections: {
        'saints': [
          AdminDoc('p1', {'nameAr': 'مارمرقس', 'visible': true, 'order': 10}),
        ],
      });
      addTearDown(repo1.dispose);
      addTearDown(repo2.dispose);

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo1, def: collectionById('priests')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final c1 = repo1.hold('priests', 'p1');
      final c2 = repo1.hold('priests', 'p2');
      await tester.tap(find.byKey(const ValueKey('visibility-p1')));
      await tester.tap(find.byKey(const ValueKey('visibility-p2')));
      await tester.pump();

      // Swap repo & collection while writes are in flight
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo2, def: collectionById('saints')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Complete and fail old repo writes -> no setState after swap, saints p1 unaffected
      c1.complete();
      c2.completeError(StateError('late error'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('visibility-p1')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('visibility-p1')), matching: find.byIcon(Icons.visibility_outlined)), findsOneWidget);

      // Unmount completely during in-flight write
      final c3 = repo2.hold('saints', 'p1');
      await tester.tap(find.byKey(const ValueKey('visibility-p1')));
      await tester.pump();
      await tester.pumpWidget(adminTestApp(const SizedBox.shrink(), locale: const Locale('ar')));
      c3.completeError(StateError('after dispose'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('blockSnippetSummary: extracts and formats preview snippet per BlockType', () {
      // 1. Image
      // Caption present -> returns truncated caption
      expect(blockSnippetSummary(type: BlockTypes.image, textAr: 'صورة تجربة'), 'صورة تجربة');
      expect(blockSnippetSummary(type: BlockTypes.image, textEn: 'Test image'), 'Test image');
      // Caption empty, url present -> returns null (suppressed)
      expect(blockSnippetSummary(type: BlockTypes.image, url: 'https://example.com/a.jpg'), isNull);
      // Caption empty, url empty -> returns '' (empty)
      expect(blockSnippetSummary(type: BlockTypes.image), '');

      // 2. Button and Link: textAr / textEn first, then url
      expect(blockSnippetSummary(type: BlockTypes.button, textAr: 'زر تجربة', url: '/home'), 'زر تجربة');
      expect(blockSnippetSummary(type: BlockTypes.button, url: '/contact'), '/contact');
      expect(blockSnippetSummary(type: BlockTypes.button), '');

      expect(blockSnippetSummary(type: BlockTypes.link, textEn: 'Link label', url: 'https://example.com'), 'Link label');
      expect(blockSnippetSummary(type: BlockTypes.link, url: 'https://example.com'), 'https://example.com');
      expect(blockSnippetSummary(type: BlockTypes.link), '');

      // 3. Heading and Paragraph: textAr / textEn only
      expect(blockSnippetSummary(type: BlockTypes.heading, textAr: 'عنوان رئيسي'), 'عنوان رئيسي');
      expect(blockSnippetSummary(type: BlockTypes.heading, url: 'https://ignored.com'), '');

      expect(blockSnippetSummary(type: BlockTypes.paragraph, textEn: 'Paragraph body'), 'Paragraph body');
      expect(blockSnippetSummary(type: BlockTypes.paragraph), '');

      // 4. Donation: textAr, textEn, account, instapay, wallet
      expect(blockSnippetSummary(type: BlockTypes.donation, textAr: 'ملاحظات التبرع'), 'ملاحظات التبرع');
      expect(blockSnippetSummary(type: BlockTypes.donation, account: '123456789'), '123456789');
      expect(blockSnippetSummary(type: BlockTypes.donation, instapay: 'user@instapay'), 'user@instapay');
      expect(blockSnippetSummary(type: BlockTypes.donation, wallet: '01012345678'), '01012345678');
      expect(blockSnippetSummary(type: BlockTypes.donation), '');

      // 5. Whitespace collapsing and 40-character truncation
      const multiLine = '   السطر الأول \n\n  السطر    الثاني \t  ';
      expect(blockSnippetSummary(type: BlockTypes.paragraph, textAr: multiLine), 'السطر الأول السطر الثاني');

      const longText = 'هذا نص طويل جداً جداً جداً جداً جداً جداً جداً جداً يتعدى أربعين حرفاً بالتأكيد';
      final truncated = blockSnippetSummary(type: BlockTypes.paragraph, textAr: longText);
      expect(truncated, isNotNull);
      expect(truncated!.endsWith('…'), isTrue);
      expect(truncated.substring(0, 40), longText.substring(0, 40));

      // 6. List: empty -> '', 1 item -> clipped first item, >1 items -> (+N) AR & EN
      expect(blockSnippetSummary(type: BlockTypes.list), '');
      expect(blockSnippetSummary(type: BlockTypes.list, textAr: '   \u001e  '), '');
      expect(
        blockSnippetSummary(type: BlockTypes.list, textAr: 'تجربة عنصر واحد'),
        'تجربة عنصر واحد',
      );
      expect(
        blockSnippetSummary(
          type: BlockTypes.list,
          textAr: 'تجربة أول\u001eتجربة ثانٍ\u001eتجربة ثالث',
          isAr: true,
        ),
        'تجربة أول (+2)',
      );
      expect(
        blockSnippetSummary(
          type: BlockTypes.list,
          textAr: 'تجربة أول\u001eتجربة ثانٍ\u001eتجربة ثالث',
          isAr: false,
        ),
        'تجربة أول (+2)',
      );
      final longListSnippet = blockSnippetSummary(
        type: BlockTypes.list,
        textAr: '$longText\u001eتجربة ثانٍ',
        isAr: true,
      );
      expect(longListSnippet, '${longText.substring(0, 40)}… (+1)');
    });

    testWidgets('CollectionListScreen displays "فارغ، غير ظاهر للزوار" chip for categories without visible entries or visible section pages', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('cat-empty', {
            'nameAr': 'قسم فارغ',
            'nameEn': 'Empty Section',
            'slug': 'empty-cat',
            'order': 10,
            'visible': true,
          }),
          AdminDoc('cat-with-entry', {
            'nameAr': 'قسم فيه عناصر',
            'nameEn': 'With Entries',
            'slug': 'with-entries',
            'order': 20,
            'visible': true,
          }),
          AdminDoc('cat-with-page', {
            'nameAr': 'قسم فيه صفحة',
            'nameEn': 'With Section Page',
            'slug': 'with-page',
            'order': 30,
            'visible': true,
          }),
        ],
        'entries': [
          AdminDoc('e1', {
            'categoryId': 'cat-with-entry',
            'titleAr': 'عنصر 1',
            'visible': true,
          }),
        ],
        'pages': [
          AdminDoc('p1', {
            'categoryId': 'cat-with-page',
            'titleAr': 'صفحة قسم',
            'slug': 'page-sec',
            'placement': 'section',
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // "فارغ، غير ظاهر للزوار" tag appears on cat-empty, but NOT on cat-with-entry or cat-with-page
      expect(find.text('فارغ، غير ظاهر للزوار'), findsOneWidget);
      final emptyCard = find.byKey(const ValueKey('cat-empty'));
      expect(find.descendant(of: emptyCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsOneWidget);

      final entryCard = find.byKey(const ValueKey('cat-with-entry'));
      expect(find.descendant(of: entryCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsNothing);

      final pageCard = find.byKey(const ValueKey('cat-with-page'));
      expect(find.descendant(of: pageCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsNothing);
    });

    testWidgets('CollectionListScreen(categories) unifies category emptiness and displays linked section pages', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('cat-church', {
            'nameAr': 'كنيسه',
            'nameEn': 'Church',
            'slug': 'church',
            'order': 10,
            'visible': true,
          }),
          AdminDoc('cat-hidden-page', {
            'nameAr': 'قسم صفحة مخفية',
            'nameEn': 'Section Hidden Page',
            'slug': 'hidden-page-cat',
            'order': 20,
            'visible': true,
          }),
          AdminDoc('cat-empty', {
            'nameAr': 'قسم فارغ تماما',
            'nameEn': 'Empty Section',
            'slug': 'empty-cat',
            'order': 30,
            'visible': true,
          }),
        ],
        'entries': [],
        'pages': [
          AdminDoc('p-donations', {
            'categoryId': 'cat-church',
            'titleAr': 'التبرعات',
            'titleEn': 'Donations',
            'slug': 'donations',
            'placement': 'section',
            'visible': true,
          }),
          AdminDoc('p-hidden', {
            'categoryId': 'cat-hidden-page',
            'titleAr': 'صفحة خاصة',
            'titleEn': 'Private Page',
            'slug': 'private',
            'placement': 'section',
            'visible': false,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('categories')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final churchCard = find.byKey(const ValueKey('cat-church'));
      final hiddenPageCard = find.byKey(const ValueKey('cat-hidden-page'));
      final emptyCard = find.byKey(const ValueKey('cat-empty'));

      // 1. cat-church with 0 entries and 1 visible placement == 'section' page ("التبرعات"):
      // renders "التبرعات" row inside "كنيسه"
      expect(find.descendant(of: churchCard, matching: find.byKey(const Key('sectionPageRow-p-donations'))), findsOneWidget);
      expect(find.descendant(of: churchCard, matching: find.text('التبرعات')), findsOneWidget);
      expect(find.descendant(of: churchCard, matching: find.text('صفحة')), findsOneWidget);
      // hides "لا توجد عناصر في هذا القسم بعد"
      expect(find.descendant(of: churchCard, matching: find.text('لا توجد عناصر في هذا القسم بعد')), findsNothing);
      // hides "فارغ، غير ظاهر للزوار" chip
      expect(find.descendant(of: churchCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsNothing);

      // 2. cat-hidden-page with 0 entries and 1 hidden (visible: false) placement == 'section' page:
      // still shows the page row in Admin
      expect(find.descendant(of: hiddenPageCard, matching: find.byKey(const Key('sectionPageRow-p-hidden'))), findsOneWidget);
      expect(find.descendant(of: hiddenPageCard, matching: find.text('صفحة خاصة')), findsOneWidget);
      // hides sectionEmptyItems
      expect(find.descendant(of: hiddenPageCard, matching: find.text('لا توجد عناصر في هذا القسم بعد')), findsNothing);
      // STILL shows "فارغ، غير ظاهر للزوار" chip (matching isCategoryNonEmpty!)
      expect(find.descendant(of: hiddenPageCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsOneWidget);

      // 3. cat-empty with 0 entries and 0 section pages:
      // shows both "فارغ، غير ظاهر للزوار" and sectionEmptyItems
      expect(find.descendant(of: emptyCard, matching: find.text('فارغ، غير ظاهر للزوار')), findsOneWidget);
      expect(find.descendant(of: emptyCard, matching: find.text('لا توجد عناصر في هذا القسم بعد')), findsOneWidget);
    });

    testWidgets('AdminLoginPage uses emailLabel from l10n in Arabic and English', (tester) async {
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminLoginForm(
            onSignIn: (email, password, {rememberMe = false}) async {},
            onResetPassword: (_) async => true,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.text('البريد الإلكتروني'), findsOneWidget);

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminLoginForm(
            onSignIn: (email, password, {rememberMe = false}) async {},
            onResetPassword: (_) async => true,
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Email'), findsOneWidget);
    });

    testWidgets('P2-24: phone & photo open at top; advanced card validates while closed & renders cleanly at 320px/200%',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // 1. Facilities: phone field is visible immediately without tapping any ExpansionTile.
      final facDef = collectionById('facilities')!;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
            key: const ValueKey('fac-new'),
            title: 'Facility',
            fields: facDef.fields,
            def: facDef,
            popOnSave: false,
            onSave: (_) async {}),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-phone')), findsOneWidget);
      expect(find.byKey(const Key('imageUploadBtn')), findsOneWidget);

      // 2. Priests: photo, name, rank are top fields above groupCard-advanced; Arabic title is "خيارات متقدمة".
      final priestDef = collectionById('priests')!;
      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('priest-layout'),
          title: 'Priest',
          fields: priestDef.fields,
          def: priestDef,
          popOnSave: false,
          data: const {'name': 'أبونا مينا', 'rank': 'priest', 'status': 'serving'},
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final photoY = tester.getTopLeft(find.byKey(const Key('imageUploadBtn'))).dy;
      final nameY = tester.getTopLeft(find.byKey(const ValueKey('field-name'))).dy;
      final rankY = tester.getTopLeft(find.byKey(const ValueKey('field-rank'))).dy;
      final advCardY = tester.getTopLeft(find.byKey(const ValueKey('groupCard-advanced'))).dy;
      expect(photoY, lessThan(nameY));
      expect(nameY, lessThan(rankY));
      expect(rankY, lessThan(advCardY));
      expect(find.descendant(of: find.byKey(const ValueKey('groupCard-advanced')), matching: find.text('خيارات متقدمة')),
          findsOneWidget);

      // Put invalid input into advanced field while closed -> save shows error summary; tapping summary opens the card.
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('priest-bad-adv'),
          title: 'Priest',
          fields: priestDef.fields,
          def: priestDef,
          popOnSave: false,
          data: const {'name': 'أبونا مينا', 'rank': 'priest', 'status': 'serving', 'order': 'bad'},
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-order')).hitTestable(), findsNothing);
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('error-summary-order')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-order')).hitTestable(), findsOneWidget);

      // Valid values under closed advanced card still save without needing to expand it.
      saved = null;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('priest-valid-adv'),
          title: 'Priest',
          fields: priestDef.fields,
          def: priestDef,
          popOnSave: false,
          data: const {'name': 'أبونا مينا', 'rank': 'priest', 'status': 'serving', 'nameEn': 'Fr. Mina', 'order': 15},
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('groupCard-advanced')), matching: find.text('Advanced options')),
          findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('field-contactPhone')), '01012345678');
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, {'contactPhone': '01012345678'});

      // 3. Narrow 320px at 200% text in both RTL & LTR without overflow.
      tester.view.physicalSize = const Size(320, 6000);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        await tester.pumpWidget(adminTestApp(
          DocEditor(
              key: ValueKey('priest-320-${locale.languageCode}'),
              title: 'Priest',
              fields: priestDef.fields,
              def: priestDef,
              popOnSave: false,
              onSave: (_) async {}),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'locale=${locale.languageCode}');
      }
    });
  });
}
