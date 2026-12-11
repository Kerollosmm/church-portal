// PR-11.5 Task 2: Phase 10 QA for the season preset screen — soft-deleted
// seasons stay out of the target dropdown (#290), an unapplied draft and its
// phase timer survive SeasonsHubScreen tab switches with UnsavedGuard
// tracking it (5cdeea5b), and replaceDates validation is skipped while a
// season replaces every regular service (c879a923).
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);

AdminDoc _season(String id, String nameEn, {bool deleted = false}) => AdminDoc(id, {
  'key': 'holy_week',
  'nameAr': 'أسبوع الآلام',
  'nameEn': nameEn,
  'startsAt': _start,
  'endsAt': _end,
  if (deleted) 'deletedAt': DateTime.utc(2027, 1, 1),
});

TestAdminBackend _repo() => TestAdminBackend(initialCollections: {
  'seasons': [_season('hw', 'Holy Week'), _season('gone', 'Deleted Season', deleted: true)],
  'liturgies': const [],
});

Future<void> _pickHolyWeek(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('presetSeason')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('Holy Week').last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('soft-deleted seasons in the preset dropdown (#290)', () {
    testWidgets('deleted season is excluded, live season is offered', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(adminTestApp(
        SeasonPresetScreen(repo: _repo(), now: () => _start.subtract(const Duration(days: 3))),
      ));
      await tester.pumpAndSettle();

      await _pickHolyWeek(tester);
      // Re-open: the menu now lists every target the admin may pick.
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('presetSeasonItem-gone')), findsNothing);
      expect(find.textContaining('Deleted Season'), findsNothing);
      // The closed field and the open menu both render the selected item.
      expect(find.byKey(const ValueKey('presetSeasonItem-hw')), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('draft survives hub tab switches (5cdeea5b)', () {
    testWidgets('season, option and live URL are kept and tracked dirty', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final registry = UnsavedGuardRegistry();
      addTearDown(registry.dispose);

      await tester.pumpWidget(adminTestApp(
        UnsavedGuardScope(
          registry: registry,
          child: SeasonsHubScreen(repo: _repo(), now: () => _start.subtract(const Duration(days: 3))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(registry.isDirty, isFalse);

      await tester.tap(find.byKey(const ValueKey('seasons-tab-preset')));
      await tester.pumpAndSettle();
      await _pickHolyWeek(tester);
      await tester.tap(find.byKey(const Key('presetOpt-live')));
      await tester.pumpAndSettle();
      const url = 'https://youtu.be/draft-live';
      await tester.enterText(find.byKey(const Key('presetLiveUrl')), url);
      await tester.pump();
      expect(registry.isDirty, isTrue);

      // Away to the seasons list and back: the draft must not be wiped.
      await tester.tap(find.byKey(const ValueKey('seasons-tab-list')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('seasons-tab-preset')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Holy Week'), findsWidgets);
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('presetOpt-live'))).value, isTrue);
      expect(tester.widget<TextField>(find.byKey(const Key('presetLiveUrl'))).controller?.text, url);
      expect(registry.isDirty, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('replaceDates validation guard (c879a923)', () {
    test('skipped when replacesRegular is true, enforced otherwise', () {
      final def = collectionById('seasons')!;
      final s = CairoTime.at(2027, 3, 8, 0).toUtc();
      final e = CairoTime.at(2027, 4, 23, 23 * 60 + 59).toUtc();
      Map<String, dynamic> doc(Object? replaces) => {
        'key': 'great_lent',
        'startsAt': s,
        'endsAt': e,
        'replaceDates': ['2027-03-07'], // one day before the window
        'replacesRegular': replaces,
      };

      expect(validateDocument(def, doc(true)), isNull);
      expect(validateDocument(def, doc(false)), 'seasonReplaceDateOutsideWindow');
      expect(validateDocument(def, doc(null)), 'seasonReplaceDateOutsideWindow');
    });
  });
}
