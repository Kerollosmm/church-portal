import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> lists;
  final Map<String, StreamController<List<AdminDoc>>> _controllers = {};
  final List<(String col, List<String> ids, int base)> reorders = [];
  final List<(String col, String id, Map<String, dynamic> data)> updates = [];

  _FakeBackend(this.lists);

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    final c = _controllers.putIfAbsent(collection, () => StreamController<List<AdminDoc>>.broadcast());
    return Stream.multi((sub) {
      sub.add(List<AdminDoc>.of(lists[collection] ?? const []));
      final listen = c.stream.listen(sub.add, onError: sub.addError, onDone: sub.close);
      sub.onCancel = listen.cancel;
    });
  }

  void emit(String collection) {
    final c = _controllers[collection];
    if (c != null && !c.isClosed) {
      c.add(List<AdminDoc>.of(lists[collection] ?? const []));
    }
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new-1';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {}

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    updates.add((collection, id, Map<String, dynamic>.from(data)));
    final list = lists[collection];
    if (list != null) {
      final idx = list.indexWhere((d) => d.id == id);
      if (idx >= 0) {
        list[idx] = AdminDoc(id, {...list[idx].data, ...data});
        emit(collection);
      }
    }
  }

  @override
  Future<void> delete(String collection, String id) async {}

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {
    reorders.add((collection, List<String>.of(ids), base));
  }

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}

  @override
  Future<void> removeAdmin(String uid) async {}

  Future<void> dispose() async {
    for (final c in _controllers.values) {
      await c.close();
    }
  }
}

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: child,
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Muse Bug 1: FieldType.dateTime time-picker cancel behavior', () {
    testWidgets('cancelling time picker preserves existing time on newly picked date, and warns when field was blank',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final def = collectionById('seasons')!;
      await tester.pumpWidget(_app(
        DocEditor(
          title: 'Season',
          fields: def.fields,
          def: def,
          popOnSave: false,
          data: {
            'key': 'nativity',
            'nameAr': 'صوم الميلاد',
            'startsAt': DateTime.utc(2026, 1, 1, 12, 30), // 14:30 Cairo
          },
          onSave: (_) async {},
        ),
      ));
      await tester.pumpAndSettle();

      // Case A: startsAt already has 2026-01-01 14:30. Pick a new date (day 15), then cancel time picker.
      await tester.tap(find.byKey(const ValueKey('pick-startsAt')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      final startsCtrl = tester.widget<TextFormField>(find.byKey(const ValueKey('field-startsAt'))).controller!;
      expect(startsCtrl.text, '2026-01-15 14:30');

      // Case B: endsAt is blank. Pick a date (day 20), then cancel time picker -> warns via SnackBar.
      await tester.tap(find.byKey(const ValueKey('pick-endsAt')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      final endsCtrl = tester.widget<TextFormField>(find.byKey(const ValueKey('field-endsAt'))).controller!;
      expect(endsCtrl.text, '');
      expect(find.text(adminStrings['dateTimeTimeCancelled']![1]), findsOneWidget);

      // Case C: date-only text ('2026-01-06') must NOT gain 00:00 when time picker is cancelled.
      await tester.enterText(find.byKey(const ValueKey('field-endsAt')), '2026-01-06');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pick-endsAt')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(endsCtrl.text, '2026-01-06');
    });
  });

  group('Muse Bug 2: _categoriesBody elevated-Undo FAB clearance', () {
    testWidgets('last category footer stays clear above elevated Undo FAB at 390px', (tester) async {
      tester.view.physicalSize = const Size(390, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final cats = [
        for (var i = 1; i <= 6; i++)
          AdminDoc('cat-$i', {
            'nameAr': 'قسم $i',
            'nameEn': 'Section $i',
            'slug': 'sec-$i',
            'order': i * 10,
            'visible': true,
          }),
      ];
      final backend = _FakeBackend({
        'categories': cats,
        'entries': [
          const AdminDoc('e1', {'categoryId': 'cat-1', 'titleAr': 'عنصر ١', 'titleEn': 'Item 1', 'visible': true}),
        ],
        'pages': [],
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(
        CollectionListScreen(
          def: collectionById('categories')!,
          repo: backend,
          showHeader: false,
        ),
      ));

      // Soft-delete e1 inside cat-1 to trigger Undo SnackBar + elevated FAB.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -250));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('deleteEntry-e1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('deleteEntry-e1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(adminStrings['undo']![1]), findsOneWidget);
      await tester.pump();

      // Scroll to the very bottom of the categories list.
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(FloatingActionButton), findsNothing);
      final snackRect = tester.getRect(find.byType(SnackBar));
      final lastDeleteBtn = find.byKey(const ValueKey('delete-cat-6'));
      expect(lastDeleteBtn, findsOneWidget);
      final btnRect = tester.getRect(lastDeleteBtn);
      expect(btnRect.bottom, lessThan(snackRect.top));
    });
  });

  group('Muse Bug 3: Priest sort order:null & cross-group drag guard', () {
    test('sortAdminDocs keeps serving priests with order:null before departed priests (order 1000+)', () {
      final def = collectionById('priests')!;
      final docs = [
        const AdminDoc('dep-1', {'nameAr': 'أبونا المتنيح', 'status': 'departed', 'order': 1000}),
        const AdminDoc('srv-null', {'nameAr': 'أبونا الجديد', 'status': 'serving'}),
        const AdminDoc('srv-1', {'nameAr': 'أبونا الأول', 'status': 'serving', 'order': 10}),
      ];
      final sorted = sortAdminDocs(def, docs);
      expect(sorted.map((d) => d.id).toList(), ['srv-1', 'srv-null', 'dep-1']);
    });

    testWidgets('onReorderItem blocks cross-status drag between serving and departed priests', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final backend = _FakeBackend({
        'priests': const [
          AdminDoc('srv-1', {'nameAr': 'أبونا ١', 'nameEn': 'Fr. 1', 'status': 'serving', 'order': 10, 'visible': true}),
          AdminDoc('srv-2', {'nameAr': 'أبونا ٢', 'nameEn': 'Fr. 2', 'status': 'serving', 'order': 20, 'visible': true}),
          AdminDoc('dep-1', {'nameAr': 'أبونا ٣', 'nameEn': 'Fr. 3', 'status': 'departed', 'order': 1000, 'visible': true}),
        ],
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(
        CollectionListScreen(
          def: collectionById('priests')!,
          repo: backend,
          showHeader: false,
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final list = tester.widget<ReorderableListView>(find.byType(ReorderableListView));
      // Attempt cross-group reorder: serving (index 0) -> departed (index 2).
      list.onReorderItem!(0, 2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(backend.reorders, isEmpty);
      expect(find.text(adminStrings['orderSaved']![1]), findsNothing);
    });
  });

  group('#158 survivors triage & fixes', () {
    test('featuresSaveWrites omits errorReporting when unchanged from stored doc (even when false)', () {
      const stored = {'errorReporting': false, 'heroShowAddress': false};
      final next = FeatureSettings.fromMap(stored).copyWith(heroShowAddress: true);
      final writes = featuresSaveWrites(next, stored);
      expect(writes.first.containsKey('errorReporting'), isFalse);
      expect(writes.first['heroShowAddress'], isTrue);
    });

    testWidgets('FeaturesEditor hides idle Save FAB when clean and shows only UnsavedBar when dirty', (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_app(
        FeaturesEditor(
          initial: const FeatureSettings(),
          exists: true,
          isOwner: false,
          onSave: (_) async {},
        ),
      ));
      await tester.pumpAndSettle();

      // Clean state: no idle FAB, UnsavedBar hidden.
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byKey(const Key('features-save-idle')), findsNothing);
      expect(find.byKey(const Key('features-save')), findsNothing);

      // Dirty state: FAB still absent, UnsavedBar shows the single Key('features-save') button.
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byKey(const Key('features-save')), findsOneWidget);
    });

    testWidgets('ContactCategoriesScreen uses only UnsavedBar without duplicate Save FAB', (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final backend = _FakeBackend({});
      addTearDown(backend.dispose);
      await tester.pumpWidget(_app(
        ContactCategoriesScreen(repo: backend),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    test('churchInfoDoc omits dead verse* fields and alerts active hint mentions both Active & Visible', () {
      final churchKeys = churchInfoDoc.fields.map((f) => f.key).toSet();
      expect(churchKeys.intersection({'verseAr', 'verseEn', 'verseRefAr', 'verseRef'}), isEmpty);
      final alertsDef = collectionById('alerts')!;
      final activeField = alertsDef.fields.firstWhere((f) => f.key == 'active');
      expect(activeField.hintEn, contains('Visible'));
      expect(activeField.hintAr, contains('ظاهر'));
    });
  });
}
