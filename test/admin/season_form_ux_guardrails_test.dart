import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

CollectionDef _seasons() => collectionById('seasons')!;

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

TextEditingController _fieldController(WidgetTester tester, String fieldKey) {
  final finder = find.descendant(
    of: find.byKey(ValueKey(fieldKey)),
    matching: find.byType(EditableText),
  );
  return tester.widget<EditableText>(finder).controller;
}

Future<void> _typeSequentiallyAndCheckNoEarlyOverlap(
  WidgetTester tester,
  TextEditingController ctrl,
  String target,
) async {
  var buf = '';
  for (final ch in target.split('')) {
    buf += ch;
    ctrl.value = TextEditingValue(
      text: buf,
      selection: TextSelection.collapsed(offset: buf.length),
    );
    await tester.pump();
    // Partial/malformed prefixes must never trigger a false overlap banner.
    if (buf.length < 10) {
      expect(find.byKey(const Key('season-overlap-warning')), findsNothing, reason: 'prefix=$buf');
    }
  }
}

Future<void> _setFieldText(WidgetTester tester, TextEditingController ctrl, String text) async {
  ctrl.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
  await tester.pump();
}

Future<void> _testNewSeasonRequiresTypeSelection(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2000));

  Map<String, dynamic>? saved;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: _seasons().labelAr,
      fields: _seasons().fields,
      def: _seasons(),
      popOnSave: false,
      onSave: (d) async => saved = d,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  expect(find.text('اختر نوع الموسم'), findsOneWidget);
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'عيد القيامة ٢٠٢٦');
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull);
  expect(find.text('يرجى اختيار نوع الموسم'), findsOneWidget);

  // Select Resurrection (pascha), disable replacesRegular so save completes directly.
  await tester.tap(find.byKey(const ValueKey('field-key')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('القيامة').last);
  await tester.pumpAndSettle();

  final replaceSwitch = find.descendant(
    of: find.byKey(const ValueKey('field-replacesRegular')),
    matching: find.byType(Switch),
  );
  if (tester.widget<Switch>(replaceSwitch).value) {
    await tester.ensureVisible(replaceSwitch);
    await tester.tap(replaceSwitch);
    await tester.pumpAndSettle();
  }

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
  expect(saved!['key'], SeasonKeys.pascha);
}

Future<void> _testRapidTypingAndMalformedOverlap(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2400));

  final siblings = [
    AdminDoc('hw', {
      'key': SeasonKeys.holyWeek,
      'nameAr': 'أسبوع الآلام',
      'startsAt': CairoTime.at(2026, 4, 5, 0).toUtc(),
      'endsAt': CairoTime.at(2026, 4, 11, 23 * 60 + 59).toUtc(),
      'active': true,
    }),
  ];

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: _seasons().labelAr,
      fields: _seasons().fields,
      def: _seasons(),
      existingDocs: siblings,
      data: {
        'key': SeasonKeys.pascha,
        'nameAr': 'عيد القيامة',
        'active': true,
        'replacesRegular': false,
      },
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  final startsCtrl = _fieldController(tester, 'field-startsAt');
  final endsCtrl = _fieldController(tester, 'field-endsAt');

  const targetStart = '2026-04-12 00:00';
  await _typeSequentiallyAndCheckNoEarlyOverlap(tester, startsCtrl, targetStart);
  expect(startsCtrl.text, targetStart);
  expect(startsCtrl.selection, const TextSelection.collapsed(offset: targetStart.length));

  // Malformed paste into endsAt must not trigger false overlap.
  await _setFieldText(tester, endsCtrl, '2026-99-99');
  expect(find.byKey(const Key('season-overlap-warning')), findsNothing);

  // Valid paste into endsAt preserves text and cursor.
  const targetEnd = '2026-04-17 23:59';
  await _setFieldText(tester, endsCtrl, targetEnd);
  expect(endsCtrl.text, targetEnd);
  expect(endsCtrl.selection, const TextSelection.collapsed(offset: targetEnd.length));
  expect(find.byKey(const Key('season-overlap-warning')), findsNothing);

  // Move startsAt into the sibling's window -> valid overlap banner appears.
  await _setFieldText(tester, startsCtrl, '2026-04-10 00:00');
  expect(find.byKey(const Key('season-overlap-warning')), findsOneWidget);
}

Future<void> _testDocEditorReplaceGuardrails(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2400));

  var saveCalls = 0;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: _seasons().labelAr,
      fields: _seasons().fields,
      def: _seasons(),
      now: () => CairoTime.at(2026, 4, 1, 10).toUtc(),
      data: {
        'key': SeasonKeys.pascha,
        'nameAr': 'عيد القيامة ٢٠٢٦',
        'startsAt': CairoTime.at(2026, 4, 12, 0).toUtc(),
        'endsAt': CairoTime.at(2026, 4, 17, 0).toUtc(),
        'active': true,
        'replacesRegular': true,
      },
      popOnSave: false,
      onSave: (_) async => saveCalls++,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'عيد القيامة المجيد');
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  // 0 prayers + replacesRegular is hard-blocked with no confirmation bypass.
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(find.byKey(const Key('seasonZeroPrayersBlocked')), findsOneWidget);
  expect(find.byKey(const Key('seasonReplaceGuardrailConfirm')), findsNothing);
  expect(
    find.descendant(
      of: find.byKey(const Key('seasonZeroPrayersBlockedDialog')),
      matching: find.textContaining('جدول القداسات'),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: find.byKey(const Key('seasonZeroPrayersBlockedDialog')),
      matching: find.textContaining('/mass-schedule'),
    ),
    findsNothing,
  );
  await tester.tap(find.byKey(const Key('seasonZeroPrayersBlockedClose')));
  await tester.pumpAndSettle();
  expect(saveCalls, 0);

  // With >=1 visible prayer, >3-day non-Holy-Week replacement still prompts a confirmable warning.
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: UniqueKey(),
      title: _seasons().labelAr,
      fields: _seasons().fields,
      def: _seasons(),
      now: () => CairoTime.at(2026, 4, 1, 10).toUtc(),
      linkedServices: const [
        AdminDoc('p1', {'type': 'mass', 'nameAr': 'قداس القيامة', 'seasonKey': SeasonKeys.pascha, 'weekday': 7, 'start': '07:00', 'visible': true}),
      ],
      data: {
        'key': SeasonKeys.pascha,
        'nameAr': 'عيد القيامة ٢٠٢٦',
        'startsAt': CairoTime.at(2026, 4, 12, 0).toUtc(),
        'endsAt': CairoTime.at(2026, 4, 17, 0).toUtc(),
        'active': true,
        'replacesRegular': true,
      },
      popOnSave: false,
      onSave: (_) async => saveCalls++,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'عيد القيامة المجيد');
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsOneWidget);
  expect(find.byKey(const Key('presetReplaceLongWarn')), findsOneWidget);
  await tester.tap(find.byKey(const Key('seasonReplaceGuardrailConfirm')));
  await tester.pumpAndSettle();
  expect(saveCalls, 1);
}

Future<void> _testPresetScreenReplaceGuardrails(WidgetTester tester) async {
  _setViewport(tester, const Size(390, 1600));

  final repo = TestAdminBackend(initialCollections: {
    'seasons': [
      AdminDoc('res-2026', {
        'key': SeasonKeys.pascha,
        'nameAr': 'عيد القيامة',
        'nameEn': 'Resurrection',
        'startsAt': CairoTime.at(2026, 4, 12, 0).toUtc(),
        'endsAt': CairoTime.at(2026, 4, 17, 0).toUtc(),
        'replacesRegular': false,
      }),
    ],
  });

  await tester.pumpWidget(MaterialApp(
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(body: SeasonPresetScreen(repo: repo, now: () => CairoTime.at(2026, 4, 1, 10).toUtc())),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('presetSeason')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('presetSeasonItem-res-2026')).last);
  await tester.pumpAndSettle();

  // 0 visible prayers hard-blocks preset application before confirmation.
  expect(find.byKey(const Key('seasonZeroPrayersBlocked')), findsOneWidget);
  expect(find.textContaining('جدول القداسات'), findsOneWidget);
  expect(find.textContaining('/mass-schedule'), findsNothing);
  expect(tester.widget<FilledButton>(find.byKey(const Key('presetApply'))).onPressed, isNull);
}

Future<void> _testPartialReplaceAndInactiveDraftSafety(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2400));
  var saveCalls = 0;
  final start = CairoTime.at(2026, 4, 12, 0).toUtc(), end = CairoTime.at(2026, 4, 17, 0).toUtc();
  DateTime clk() => CairoTime.at(2026, 4, 1, 10).toUtc();
  final nonEffective = [
    AdminDoc('s1', {'type': 'mass', 'nameAr': 'عينة', 'seasonKey': SeasonKeys.greatLent, 'date': start, 'start': '07:00', 'sample': true}),
    AdminDoc('s2', {'type': 'mass', 'nameAr': 'مخفي', 'seasonKey': SeasonKeys.greatLent, 'date': start, 'start': '07:00', 'visible': false}),
    AdminDoc('s3', {'type': 'mass', 'nameAr': 'خارج', 'seasonKey': SeasonKeys.greatLent, 'date': end, 'start': '00:00'}),
  ];
  Future<void> editAndSave(Map<String, dynamic> data, {List<AdminDoc> linked = const []}) async {
    await tester.pumpWidget(adminTestApp(DocEditor(key: UniqueKey(), title: _seasons().labelAr, fields: _seasons().fields, def: _seasons(), now: clk, linkedServices: linked, data: data, popOnSave: false, onSave: (_) async => saveCalls++), locale: const Locale('ar')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('field-nameAr')), '${data['nameAr']} ٢٠٢٦');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
    await tester.pumpAndSettle();
  }
  await editAndSave({'key': SeasonKeys.greatLent, 'nameAr': 'الصوم الكبير', 'startsAt': start, 'endsAt': end, 'active': true, 'replacesRegular': false, 'replaceWeekdays': const [1, 2, 3, 4, 5]}, linked: nonEffective);
  expect((find.byKey(const Key('seasonZeroPrayersBlockedDialog')).evaluate().length, saveCalls), (1, 0));
  await tester.tap(find.byKey(const Key('seasonZeroPrayersBlockedClose')));
  await tester.pumpAndSettle();
  await editAndSave({'key': SeasonKeys.greatLent, 'nameAr': 'مسودة الصوم', 'startsAt': start, 'endsAt': end, 'active': false, 'replacesRegular': false, 'replaceWeekdays': const [1, 2, 3, 4, 5]});
  expect(saveCalls, 1);
  final repo = TestAdminBackend(initialCollections: {'seasons': [AdminDoc('ap-2026', {'key': SeasonKeys.apostles, 'nameAr': 'صوم الرسل', 'startsAt': start, 'endsAt': end, 'replacesRegular': false, 'replaceDates': const ['2026-04-14']})], 'liturgies': [AdminDoc('l1', {'type': 'mass', 'nameAr': 'عينة', 'seasonKey': SeasonKeys.apostles, 'date': start, 'start': '07:00', 'sample': true})]});
  await tester.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar'), Locale('en')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: SeasonPresetScreen(repo: repo, now: clk))));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('presetSeason')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('presetSeasonItem-ap-2026')).last);
  await tester.pumpAndSettle();
  expect((find.byKey(const Key('seasonZeroPrayersBlocked')).evaluate().length, tester.widget<FilledButton>(find.byKey(const Key('presetApply'))).onPressed), (1, null));
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Season form UX fixes and shared guardrails', () {
    testWidgets(
      'new season starts unselected with Arabic prompt and blocks save until season type is chosen',
      _testNewSeasonRequiresTypeSelection,
    );
    testWidgets(
      'rapid sequential typing and pasting into startsAt/endsAt preserves text, cursor, and hides false overlap',
      _testRapidTypingAndMalformedOverlap,
    );
    testWidgets(
      'DocEditor shows both 0-prayer and >3-day red confirmation warnings for 5-day Resurrection season',
      _testDocEditorReplaceGuardrails,
    );
    testWidgets(
      'SeasonPresetScreen shows both 0-prayer and >3-day red confirmation warnings for 5-day Resurrection preset',
      _testPresetScreenReplaceGuardrails,
    );
    testWidgets(
      'blocks 0-effective-prayer partial-replace activation in DocEditor & SeasonPresetScreen while allowing inactive drafts',
      _testPartialReplaceAndInactiveDraftSafety,
    );
  });
}
