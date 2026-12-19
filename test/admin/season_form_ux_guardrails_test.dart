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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Season form UX fixes and shared guardrails', () {
    testWidgets('new season starts unselected with Arabic prompt and blocks save until season type is chosen', (tester) async {
      tester.view.physicalSize = const Size(1366, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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

      await tester.tap(find.byKey(const Key('editor-save')));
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

      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!['key'], SeasonKeys.pascha);
    });

    testWidgets('rapid sequential typing and pasting into startsAt/endsAt preserves text, cursor, and hides false overlap', (tester) async {
      tester.view.physicalSize = const Size(1366, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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

      final startsField = find.descendant(
        of: find.byKey(const ValueKey('field-startsAt')),
        matching: find.byType(EditableText),
      );
      final endsField = find.descendant(
        of: find.byKey(const ValueKey('field-endsAt')),
        matching: find.byType(EditableText),
      );
      final startsCtrl = tester.widget<EditableText>(startsField).controller;
      final endsCtrl = tester.widget<EditableText>(endsField).controller;

      // Rapid sequential character-by-character typing into startsAt.
      const targetStart = '2026-04-12 00:00';
      var buf = '';
      for (final ch in targetStart.split('')) {
        buf += ch;
        startsCtrl.value = TextEditingValue(
          text: buf,
          selection: TextSelection.collapsed(offset: buf.length),
        );
        await tester.pump();
        // Partial/malformed prefixes must never trigger a false overlap banner.
        if (buf.length < 10) {
          expect(find.byKey(const Key('season-overlap-warning')), findsNothing, reason: 'prefix=$buf');
        }
      }
      expect(startsCtrl.text, targetStart);
      expect(startsCtrl.selection, const TextSelection.collapsed(offset: targetStart.length));

      // Malformed paste into endsAt must not trigger false overlap.
      endsCtrl.value = const TextEditingValue(
        text: '2026-99-99',
        selection: TextSelection.collapsed(offset: 10),
      );
      await tester.pump();
      expect(find.byKey(const Key('season-overlap-warning')), findsNothing);

      // Valid paste into endsAt preserves text and cursor.
      const targetEnd = '2026-04-17 23:59';
      endsCtrl.value = const TextEditingValue(
        text: targetEnd,
        selection: TextSelection.collapsed(offset: targetEnd.length),
      );
      await tester.pump();
      expect(endsCtrl.text, targetEnd);
      expect(endsCtrl.selection, const TextSelection.collapsed(offset: targetEnd.length));
      expect(find.byKey(const Key('season-overlap-warning')), findsNothing);

      // Move startsAt into the sibling's window -> valid overlap banner appears.
      startsCtrl.value = const TextEditingValue(
        text: '2026-04-10 00:00',
        selection: TextSelection.collapsed(offset: 16),
      );
      await tester.pump();
      expect(find.byKey(const Key('season-overlap-warning')), findsOneWidget);
    });

    testWidgets('DocEditor shows both 0-prayer and >3-day red confirmation warnings for 5-day Resurrection season', (tester) async {
      tester.view.physicalSize = const Size(1366, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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

      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsOneWidget);
      expect(find.byKey(const Key('seasonZeroPrayersWarn')), findsOneWidget);
      expect(find.byKey(const Key('presetReplaceLongWarn')), findsOneWidget);
      expect(find.textContaining('/mass-schedule'), findsOneWidget);

      // Cancel aborts save.
      await tester.tap(find.byKey(const Key('seasonReplaceGuardrailCancel')));
      await tester.pumpAndSettle();
      expect(saveCalls, 0);

      // Confirm persists save.
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('seasonReplaceGuardrailConfirm')));
      await tester.pumpAndSettle();
      expect(saveCalls, 1);
    });

    testWidgets('SeasonPresetScreen shows both 0-prayer and >3-day red confirmation warnings for 5-day Resurrection preset', (tester) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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

      await tester.ensureVisible(find.byKey(const Key('presetApply')));
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('presetApplyDialog')), findsOneWidget);
      expect(find.byKey(const Key('seasonZeroPrayersWarn')), findsOneWidget);
      expect(find.byKey(const Key('presetReplaceLongWarn')), findsOneWidget);
      expect(find.textContaining('/mass-schedule'), findsOneWidget);
    });
  });
}
