import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _revStart = DateTime.utc(2027, 6, 1, 16);
final _revEnd = DateTime.utc(2027, 6, 10, 19);
final _now = DateTime.utc(2027, 4, 20, 10);

Future<void> _openExistingSeason(
  WidgetTester tester,
  TestAdminBackend repo, {
  required String seasonTitle,
  Size size = const Size(1366, 2800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _now)),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.text(seasonTitle).first);
  await tester.pumpAndSettle();
}

TestAdminBackend _holyWeekRepo({bool withInitialPrayer = false}) => TestAdminBackend(
  initialCollections: {
    'seasons': [
      AdminDoc('hw27', {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام ٢٠٢٧',
        'startsAt': _start,
        'endsAt': _end,
        'active': true,
      }),
    ],
    if (withInitialPrayer)
      'liturgies': [
        AdminDoc('old1', {
          'type': 'vespers',
          'nameAr': 'بصخة تمهيدية',
          'date': DateTime.utc(2027, 4, 24),
          'start': '18:00',
          'seasonKey': 'holy_week',
          'order': 10,
          'visible': true,
        }),
      ],
  },
);

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _testHolyWeekFlow(WidgetTester tester) async {
  final repo = _holyWeekRepo(withInitialPrayer: true);
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');

  expect(find.byKey(const Key('season-program-panel')), findsOneWidget);
  expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);

  await _tapKey(tester, const Key('sp-del-0'));
  expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);

  await _tapKey(tester, const Key('sp-holy-week-btn'));
  expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
  expect(
    [find.text('أحد الشعانين').evaluate().length, find.text('الجمعة العظيمة').evaluate().length, find.text('سبت النور').evaluate().length],
    [1, 1, 1],
  );

  await _tapKey(tester, const Key('sp-holy-week-btn'));
  expect(find.byKey(const Key('sp-apply-mode-dialog')), findsOneWidget);
  expect(
    [find.text('إضافة إلى الصلوات الحالية').evaluate().length, find.text('استبدال الصلوات الحالية').evaluate().length],
    [1, 1],
  );
  await _tapKey(tester, const Key('sp-mode-replace'));
  await _tapKey(tester, const Key('sp-up-1'));

  await _tapKey(tester, const Key('ws-visitor-preview'));
  expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
  Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('editor-save'));
  final allUpdates = {for (final b in repo.batchCalls) ...b.updates};
  final allDeletes = [for (final b in repo.batchCalls) ...b.deletes];
  final createdDocs = allUpdates.entries.where((e) => e.key.$2 != 'old1').toList();
  expect(
    {
      'hardDeletes': allDeletes,
      'softDeleted': allUpdates[('liturgies', 'old1')]?['deletedAt'] is DateTime,
      'createdCount': createdDocs.length,
      'seasonKey': createdDocs.first.value['seasonKey'],
      'order': createdDocs.first.value['order'],
    },
    {
      'hardDeletes': const <(String, String)>[],
      'softDeleted': true,
      'createdCount': 10,
      'seasonKey': 'holy_week',
      'order': 10,
    },
  );
}

Future<void> _testRevivalFlow(WidgetTester tester) async {
  final repo = TestAdminBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('rev27', {
          'key': 'revival_moses',
          'nameAr': 'نهضة الأنبا موسى',
          'startsAt': _revStart,
          'endsAt': _revEnd,
          'active': true,
        }),
      ],
    },
  );

  await _openExistingSeason(tester, repo, seasonTitle: 'نهضة الأنبا موسى');
  expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);

  await _tapKey(tester, const Key('sp-revival-btn'));
  expect(find.byKey(const Key('sp-revival-dialog')), findsOneWidget);

  await tester.enterText(find.byKey(const Key('sp-rev-place')), 'الكنيسة الكبرى');
  await _tapKey(tester, const Key('sp-rev-submit'));
  expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
  expect(
    [find.text('صلاة النهضة — اليوم 1').evaluate().length, find.text('صلاة النهضة — اليوم 10').evaluate().length],
    [1, 1],
  );

  final speakerFinder = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-speaker-')).first;
  final topicFinder = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-topic-')).first;
  await tester.enterText(speakerFinder, 'القمص بولا');
  await tester.enterText(topicFinder, 'قوة التوبة');
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('editor-save'));
  expect(repo.batchCalls, hasLength(1));
  final updates = repo.batchCalls.single.updates;
  final day1 = updates.values.first;
  expect(
    {
      'count': updates.length,
      'speakerAr': day1['speakerAr'],
      'topicAr': day1['topicAr'],
      'start': day1['start'],
      'end': day1['end'],
      'placeAr': day1['placeAr'],
    },
    {
      'count': 10,
      'speakerAr': 'القمص بولا',
      'topicAr': 'قوة التوبة',
      'start': '18:30',
      'end': '21:00',
      'placeAr': 'الكنيسة الكبرى',
    },
  );
}

Future<void> _testRtlLayout(WidgetTester tester, double width) async {
  final repo = _holyWeekRepo();
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧', size: Size(width, 2600));
  await _tapKey(tester, const Key('sp-holy-week-btn'));

  expect(Directionality.of(tester.element(find.byKey(const Key('season-program-panel')))), TextDirection.rtl);
  expect(find.text('أحد الشعانين'), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _selectSeasonKey(WidgetTester tester, String labelFragment) async {
  await _tapKey(tester, const ValueKey('field-key'));
  await tester.tap(find.textContaining(labelFragment).last);
  await tester.pumpAndSettle();
}

Future<void> _testMoveAndKeepSeasonKey(WidgetTester tester, {required bool move}) async {
  final repo = _holyWeekRepo(withInitialPrayer: true);
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');

  await tester.enterText(find.byKey(const ValueKey('sp-name-doc_old1')), 'بصخة معدلة');
  await tester.pumpAndSettle();
  await _selectSeasonKey(tester, 'كيهك');
  await _tapKey(tester, const Key('editor-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  await _tapKey(tester, Key(move ? 'seasonKeyChange-move' : 'seasonKeyChange-keep'));

  final old1Updates = [for (final b in repo.batchCalls) if (b.updates.containsKey(('liturgies', 'old1'))) b.updates[('liturgies', 'old1')]!];
  final merged = {for (final u in old1Updates) ...u};
  expect(
    {'nameAr': merged['nameAr'], 'hasMovedKey': merged['seasonKey'] == 'kiahk'},
    {'nameAr': 'بصخة معدلة', 'hasMovedKey': move},
  );
}

Future<void> _testEmbeddedCancelReset(WidgetTester tester) async {
  final repo = _holyWeekRepo(withInitialPrayer: true);
  final key = GlobalKey<DocEditorState>();
  tester.view.physicalSize = const Size(1366, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final def = adminCollections.firstWhere((c) => c.name == 'seasons');
  await tester.pumpWidget(adminTestApp(
    Scaffold(
      body: DocEditor(
        key: key,
        title: 'أسبوع الآلام ٢٠٢٧',
        fields: def.fields,
        def: def,
        docId: 'hw27',
        data: repo.collections['seasons']!.single.data,
        linkedServices: repo.collections['liturgies']!,
        repo: repo,
        popOnSave: false,
        now: () => _now,
        onSave: (_) async {},
      ),
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('sp-add-btn'));
  expect((key.currentState!.dirty, find.text('2').evaluate().isNotEmpty), (true, true));
  await tester.tap(find.text('إلغاء').first);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('discard-confirm')));
  await tester.pumpAndSettle();
  expect((key.currentState!.dirty, find.byKey(const Key('sp-del-1')).evaluate().isEmpty), (false, true));
}

Future<void> _testPreviewPreservesReplacesDay(WidgetTester tester) async {
  final repo = TestAdminBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hw27', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام ٢٠٢٧',
          'startsAt': _start,
          'endsAt': _end,
          'active': true,
          'replacesRegular': false,
        }),
      ],
      'liturgies': [
        AdminDoc('reg1', {
          'type': 'mass',
          'nameAr': 'قداس الأحد المعتاد',
          'weekday': 7,
          'start': '07:00',
          'order': 10,
          'visible': true,
        }),
        AdminDoc('sp1', {
          'type': 'vespers',
          'nameAr': 'بصخة الشعانين',
          'date': CairoTime.at(2027, 4, 25),
          'start': '18:00',
          'seasonKey': 'holy_week',
          'replacesDay': true,
          'order': 10,
          'visible': true,
        }),
      ],
    },
  );
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');
  await _tapKey(tester, const Key('ws-visitor-preview'));
  expect((find.text('بصخة الشعانين').evaluate().isNotEmpty, find.text('قداس الأحد المعتاد').evaluate().isEmpty), (true, true));
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Inline Seasonal Program Manager widget flows', () {
    testWidgets('1-Click Holy Week generator, append-vs-replace guard, inline CRUD/reorder, preview, and batched save', _testHolyWeekFlow);
    testWidgets('Bulk Revival generator creates 10 daily rows with inline speaker & topic fields', _testRevivalFlow);
    testWidgets('Move-services save path persists edited program prayers', (t) => _testMoveAndKeepSeasonKey(t, move: true));
    testWidgets('Keep-services save path preserves existing prayer seasonKey', (t) => _testMoveAndKeepSeasonKey(t, move: false));
    testWidgets('Embedded Cancel restores program baseline and clears dirty state', _testEmbeddedCancelReset);
    testWidgets('Additive-season visitor preview preserves replacesDay metadata', _testPreviewPreservesReplacesDay);
    for (final width in [390.0, 1366.0]) {
      testWidgets('Arabic RTL layout renders populated schedule cleanly at ${width.toInt()}px with zero overflow', (t) => _testRtlLayout(t, width));
    }
  });
}
