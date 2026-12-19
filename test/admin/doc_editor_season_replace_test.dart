// Phase 10 PR-1b (ADR-140): the season form shows the weekday-shifted fast
// fields only on an ADDITIVE season, and their long Arabic headings wrap at
// 320 px RTL instead of being clipped like a floating InputDecorator label.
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
  expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsOneWidget);
  expect(find.byKey(const Key('seasonZeroPrayersWarn')), findsOneWidget);
  await tester.tap(find.byKey(const Key('seasonReplaceGuardrailConfirm')));
  await tester.pumpAndSettle();

  expect(saved, isNotNull);
  expect(saved!['replacesRegular'], isTrue);
  expect(saved!.containsKey('replaceWeekdays'), isFalse);
  expect(saved!.containsKey('replaceDates'), isFalse);
}

void main() {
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
  });
}
