// Phase 10 PR-1b (ADR-140): the season form shows the weekday-shifted fast
// fields only on an ADDITIVE season, and their long Arabic headings wrap at
// 320 px RTL instead of being clipped like a floating InputDecorator label.
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

CollectionDef _seasons() => collectionById('seasons')!;

FieldDef _field(String key) => _seasons().fields.firstWhere((f) => f.key == key);

Widget _seasonEditor({required bool replacesRegular}) => adminTestApp(
      DocEditor(
        title: _seasons().labelAr,
        fields: _seasons().fields,
        def: _seasons(),
        data: {
          'key': 'great_lent',
          'nameAr': 'الصوم الكبير',
          'replacesRegular': replacesRegular,
        },
        popOnSave: false,
        onSave: (_) async {},
      ),
      locale: const Locale('ar'),
    );

void _assertHeadingWraps(WidgetTester tester, FieldDef f) {
  final finder = find.byKey(ValueKey('heading-${f.key}'));
  expect(finder, findsOneWidget, reason: f.key);
  expect(Directionality.of(tester.element(finder)), TextDirection.rtl, reason: f.key);

  final text = tester.widget<Text>(finder);
  expect(text.data, f.labelAr, reason: f.key);
  expect(text.overflow, isNot(TextOverflow.ellipsis), reason: f.key);
  expect(text.maxLines, isNull, reason: f.key);

  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(paragraph.didExceedMaxLines, isFalse, reason: f.key);
  expect(paragraph.size.width, lessThanOrEqualTo(320), reason: f.key);
  // The long label needs more than one line at 320 px: it wraps, not clips.
  expect(paragraph.size.height, greaterThan(paragraph.preferredLineHeight), reason: f.key);
}

Future<void> _testPreservesStoredFieldsOnToggle(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  Map<String, dynamic>? saved;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: _seasons().labelAr,
      fields: _seasons().fields,
      def: _seasons(),
      linkedServices: const [
        AdminDoc('l1', {'type': 'mass', 'nameAr': 'قداس الصوم', 'seasonKey': 'great_lent', 'weekday': 3, 'start': '13:00', 'visible': true}),
      ],
      data: {
        'key': 'great_lent',
        'nameAr': 'الصوم الكبير',
        'replacesRegular': false,
        'replaceWeekdays': [1, 2, 3, 4, 5],
        'replaceDates': ['2027-04-07'],
      },
      popOnSave: false,
      onSave: (m) async => saved = m,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  final toggle = find.descendant(
    of: find.byKey(const ValueKey('field-replacesRegular')),
    matching: find.byType(Switch),
  );
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('heading-replaceWeekdays')), findsNothing);
  expect(find.byKey(const ValueKey('heading-replaceDates')), findsNothing);

  await tester.tap(find.text('حفظ').first);
  await tester.pumpAndSettle();

  expect(saved, isNotNull);
  expect(saved!['replacesRegular'], isTrue);
  expect(saved!.containsKey('replaceWeekdays'), isFalse);
  expect(saved!.containsKey('replaceDates'), isFalse);
}

Future<void> _testZeroPrayersHardBlockAndRecovery(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = TestAdminBackend(initialCollections: {
    'seasons': [
      AdminDoc('hw27', {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام ٢٠٢٧',
        'startsAt': DateTime.utc(2027, 4, 25, 4),
        'endsAt': DateTime.utc(2027, 5, 1, 20),
        'replacesRegular': true,
        'active': true,
      }),
    ],
    'liturgies': [
      // Hidden prayer does NOT satisfy the visible-prayer requirement.
      AdminDoc('hidden1', {
        'type': 'mass',
        'nameAr': 'قداس مخفي',
        'seasonKey': 'holy_week',
        'date': DateTime.utc(2027, 4, 25),
        'start': '07:00',
        'visible': false,
      }),
    ],
  });

  var saveCalls = 0;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: _seasons().labelAr,
      fields: _seasons().fields,
      def: _seasons(),
      repo: repo,
      docId: 'hw27',
      now: () => CairoTime.at(2027, 4, 20, 10).toUtc(),
      data: {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام ٢٠٢٧',
        'startsAt': DateTime.utc(2027, 4, 25, 4),
        'endsAt': DateTime.utc(2027, 5, 1, 20),
        'replacesRegular': true,
        'active': true,
      },
      popOnSave: false,
      onSave: (_) async => saveCalls++,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام المقدس');
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(find.byKey(const Key('seasonReplaceGuardrailConfirm')), findsNothing);
  expect(find.byKey(const Key('seasonZeroPrayersJumpProgram')), findsOneWidget);
  expect(find.byKey(const Key('seasonZeroPrayersApplyTemplate')), findsOneWidget);
  expect((saveCalls, repo.batchCalls.length), (0, 0));

  // Recovery: tapping 1-click template inside the blocking dialog populates Holy Week and unlocks save.
  await tester.tap(find.byKey(const Key('seasonZeroPrayersApplyTemplate')));
  await tester.pumpAndSettle();
  expect(find.text('الجناز العام'), findsOneWidget);

  final saveBtn = find.byKey(const ValueKey('unsaved-bar-save'));
  await tester.ensureVisible(saveBtn);
  await tester.tap(saveBtn);
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsNothing);
  expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsNothing);
  expect((repo.batchCalls.length, repo.docSaves.where((e) => e.$1.startsWith('liturgies/')).length, repo.docSaves.any((e) => e.$1 == 'seasons/hw27')), (0, 15, true));
}

Future<void> _pumpSeasonWorkspace(WidgetTester tester, TestAdminBackend repo, {List<AdminDoc> linked = const []}) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: _seasons().labelAr, fields: _seasons().fields, def: _seasons(), repo: repo, docId: 'hw26',
      linkedServices: linked, now: () => CairoTime.at(2026, 4, 1, 10).toUtc(),
      data: Map<String, dynamic>.from(repo.collections['seasons']!.single.data), popOnSave: false,
      onSave: (m) => repo.update('seasons', 'hw26', m),
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();
}

Map<String, dynamic> _hw26Draft() => {
      'key': 'holy_week', 'nameAr': 'مسودة أسبوع الآلام',
      'startsAt': CairoTime.at(2026, 4, 5).toUtc(), 'endsAt': CairoTime.at(2026, 4, 11, 23 * 60 + 59).toUtc(),
      'replacesRegular': true, 'active': false,
    };

Future<void> _testInactiveDraftSavesAndActivationBlocks(WidgetTester tester) async {
  final repo = TestAdminBackend(initialCollections: {'seasons': [AdminDoc('hw26', _hw26Draft())]});
  await _pumpSeasonWorkspace(tester, repo);

  // Inactive draft with 0 prayers + replacesRegular saves cleanly with zero public impact.
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'مسودة أسبوع الآلام ٢٠٢٦');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsNothing);
  expect(repo.updates, hasLength(1));
  expect(repo.collections['seasons']!.single.data['nameAr'], 'مسودة أسبوع الآلام ٢٠٢٦');
  expect(repo.docs.keys, isNot(contains('settings/features')));

  // Turning active ON with 0 visible prayers stays hard-blocked at activation only.
  final activeToggle = find.byKey(const ValueKey('field-active'));
  await tester.ensureVisible(activeToggle);
  await tester.tap(activeToggle);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
}

Future<void> _testDateAndBehaviorChangeWarnsWithoutDeleting(WidgetTester tester) async {
  final linked = [
    AdminDoc('p1', {'type': 'mass', 'nameAr': 'أحد الشعانين', 'seasonKey': 'holy_week', 'date': CairoTime.at(2026, 4, 5).toUtc(), 'start': '07:00', 'order': 10, 'visible': true}),
    AdminDoc('p2', {'type': 'mass', 'nameAr': 'قداس عيد القيامة', 'seasonKey': 'holy_week', 'date': CairoTime.at(2026, 4, 11).toUtc(), 'start': '19:00', 'order': 20, 'visible': true}),
  ];
  final repo = TestAdminBackend(initialCollections: {'seasons': [AdminDoc('hw26', _hw26Draft())], 'liturgies': linked});
  await _pumpSeasonWorkspace(tester, repo, linked: linked);
  expect(find.byKey(const Key('sp-out-of-range-warn')), findsNothing);

  // Narrow endsAt and toggle replacesRegular: warns non-destructively, never deletes prayers.
  await tester.enterText(find.byKey(const ValueKey('field-endsAt')), '2026-04-08 23:59');
  await tester.pumpAndSettle();
  final repSwitch = find.byKey(const ValueKey('field-replacesRegular'));
  await tester.ensureVisible(repSwitch);
  await tester.tap(repSwitch);
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('sp-out-of-range-warn')), findsOneWidget);
  expect(find.text('قداس عيد القيامة'), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(repo.batchCalls, isEmpty);
}

Future<void> _testTemplateRecoveryPreservesHiddenPrayerIdentity(WidgetTester tester) async {
  final hidden = AdminDoc('hidden1', {
    'type': 'mass', 'nameAr': 'صلاة مخفية', 'seasonKey': 'holy_week',
    'date': CairoTime.at(2026, 4, 5).toUtc(), 'start': '06:00', 'order': 10, 'visible': false,
  });
  final activeHw = {..._hw26Draft(), 'active': true};
  final repo = TestAdminBackend(initialCollections: {'seasons': [AdminDoc('hw26', activeHw)], 'liturgies': [hidden]});
  await _pumpSeasonWorkspace(tester, repo, linked: [hidden]);

  // 0 visible prayers (1 hidden) blocks save; 1-click template appends while preserving hidden1 docId/visible.
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام ٢٠٢٦');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);

  await tester.tap(find.byKey(const Key('seasonZeroPrayersApplyTemplate')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  expect(repo.batchCalls, isEmpty);
  final liturgySaves = repo.docSaves.where((e) => e.$1.startsWith('liturgies/')).toList();
  expect(liturgySaves, hasLength(15));
  expect(liturgySaves.where((e) => e.$2['nameAr'] == 'صلاة مخفية'), isEmpty);
  expect(repo.collections['liturgies']!.any((d) => d.id == 'hidden1' && d.data['visible'] == false), isTrue);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Phase 10 PR-1b: season weekday-shifted fast fields', () {
    testWidgets('a replacement season hides replaceWeekdays and replaceDates', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_seasonEditor(replacesRegular: true));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('heading-replaceWeekdays')), findsNothing);
      expect(find.byKey(const ValueKey('heading-replaceDates')), findsNothing);
      expect(find.text(_field('replaceWeekdays').hintAr), findsNothing);
      expect(find.text(_field('replaceDates').hintAr), findsNothing);
    });

    testWidgets('an additive season shows both fields with their hints', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_seasonEditor(replacesRegular: false));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('heading-replaceWeekdays')), findsOneWidget);
      expect(find.byKey(const ValueKey('heading-replaceDates')), findsOneWidget);
      expect(find.text(_field('replaceWeekdays').hintAr), findsOneWidget);
      expect(find.text(_field('replaceDates').hintAr), findsOneWidget);
    });

    testWidgets('320 px RTL Arabic wraps both headings without ellipsis or overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_seasonEditor(replacesRegular: false));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final f in [_field('replaceWeekdays'), _field('replaceDates')]) {
        _assertHeadingWraps(tester, f);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('toggling replacesRegular to true preserves stored replaceWeekdays and replaceDates',
        _testPreservesStoredFieldsOnToggle);

    testWidgets('0 visible seasonal prayers hard-blocks save with no bypass and recovers via 1-click template',
        _testZeroPrayersHardBlockAndRecovery);

    testWidgets('inactive draft with 0 prayers saves without public impact and blocks only at activation',
        _testInactiveDraftSavesAndActivationBlocks);

    testWidgets('narrowing season dates or toggling behavior shows warning without auto-deleting prayers',
        _testDateAndBehaviorChangeWarnsWithoutDeleting);

    testWidgets('1-click template recovery preserves existing hidden prayer docId without deletion',
        _testTemplateRecoveryPreservesHiddenPrayerIdentity);
  });
}
