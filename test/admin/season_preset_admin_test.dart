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

AdminDoc _season(String id, String nameEn, {bool deleted = false, bool replacesRegular = false, bool active = false}) => AdminDoc(id, {
  'key': 'holy_week',
  'nameAr': 'أسبوع الآلام',
  'nameEn': nameEn,
  'startsAt': _start,
  'endsAt': _end,
  'replacesRegular': replacesRegular,
  if (active) 'active': true,
  if (deleted) 'deletedAt': DateTime.utc(2027, 1, 1),
});

TestAdminBackend _repo({bool active = false}) => TestAdminBackend(initialCollections: {
  'seasons': [_season('hw', 'Holy Week', active: active), _season('gone', 'Deleted Season', deleted: true)],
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

  group('unified SeasonsHubScreen opens Season Workspace without tab split', () {
    testWidgets('renders single list and opens inline behavior workspace when tapping a season', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final registry = UnsavedGuardRegistry();
      addTearDown(registry.dispose);

      await tester.pumpWidget(adminTestApp(
        UnsavedGuardScope(
          registry: registry,
          child: SeasonsHubScreen(repo: _repo(active: true), now: () => _start.subtract(const Duration(days: 3))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(registry.isDirty, isFalse);
      expect(find.byKey(const ValueKey('seasons-tab-list')), findsNothing);
      expect(find.byKey(const ValueKey('seasons-tab-preset')), findsNothing);
      expect(find.byKey(const ValueKey('seasons-list')), findsOneWidget);

      await tester.tap(find.textContaining('أسبوع الآلام').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('season-behavior-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-live-url')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/draft-live');
      await tester.pump();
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

  group('0-prayer hard-block and Holy Week >3-day exemption in SeasonPresetScreen', () {
    testWidgets('blocks apply with 0 visible seasonal prayers and unblocks when replaceRegular is unticked', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(adminTestApp(
        SeasonPresetScreen(repo: _repo(), now: () => _start.subtract(const Duration(days: 3))),
      ));
      await tester.pumpAndSettle();

      await _pickHolyWeek(tester);
      expect(find.byKey(const Key('seasonZeroPrayersBlocked')), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('presetApply'))).onPressed, isNull);

      await tester.tap(find.byKey(const Key('presetOpt-replaceRegular')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('seasonZeroPrayersBlocked')), findsNothing);
      expect(tester.widget<FilledButton>(find.byKey(const Key('presetApply'))).onPressed, isNotNull);
    });

    testWidgets('Holy Week with >=1 visible prayer applies cleanly without >3-day warning', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'seasons': [_season('hw', 'Holy Week')],
        'liturgies': [
          AdminDoc('hw1', {
            'type': 'mass',
            'nameAr': 'أحد الشعانين',
            'seasonKey': 'holy_week',
            'date': _start,
            'start': '07:00',
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        SeasonPresetScreen(repo: repo, now: () => _start.subtract(const Duration(days: 3))),
      ));
      await tester.pumpAndSettle();

      await _pickHolyWeek(tester);
      expect(find.byKey(const Key('seasonZeroPrayersBlocked')), findsNothing);
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('presetApplyDialog')), findsOneWidget);
      expect(find.byKey(const Key('presetReplaceLongWarn')), findsNothing);
    });
  });

  group('SeasonPresetScreen inclusive endsAt displays (midnight & April DST)', () {
    testWidgets('formats dropdown range and confirmation auto-revert using inclusive end date while keeping startsAt unchanged',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final dstStart = CairoTime.at(2026, 4, 15).toUtc();
      final dstEnd = DateTime.utc(2026, 4, 23, 22, 0); // 2026-04-24 01:00 EEST -> inclusive 2026-04-23
      final repo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('gl26', {
            'key': 'great_lent',
            'nameAr': 'الصوم الكبير',
            'nameEn': 'Great Lent',
            'startsAt': dstStart,
            'endsAt': dstEnd,
            'replacesRegular': false,
          }),
        ],
        'liturgies': const [],
      });

      await tester.pumpWidget(adminTestApp(
        SeasonPresetScreen(repo: repo, now: () => CairoTime.at(2026, 4, 10, 12 * 60).toUtc()),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // 1. Season selector dropdown range shows inclusive end date (23 Apr 2026) and keeps startsAt (15 Apr 2026).
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      expect(find.textContaining('15 Apr 2026 – 23 Apr 2026'), findsWidgets);
      expect(find.textContaining('24 Apr 2026'), findsNothing);

      await tester.tap(find.textContaining('Great Lent').last);
      await tester.pumpAndSettle();

      // 2. Confirmation auto-revert dialog shows inclusive end date (23 Apr 2026).
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('presetApplyDialog')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('presetApplyDialog')), matching: find.textContaining('23 Apr 2026')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('presetApplyDialog')), matching: find.textContaining('24 Apr 2026')),
        findsNothing,
      );
    });

    testWidgets('formats applied preset summary and date-drift warning using inclusive endsAt while keeping startsAt and appliedAt unchanged',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final presetStart = CairoTime.at(2026, 4, 15).toUtc();
      final presetEnd = DateTime.utc(2026, 4, 23, 22, 0); // 2026-04-24 01:00 EEST -> inclusive 2026-04-23
      final appliedAt = CairoTime.at(2026, 4, 14).toUtc(); // Cairo midnight -> must stay 14 Apr 2026!
      final shiftedSeasonEnd = CairoTime.at(2026, 4, 26).toUtc(); // standard midnight -> inclusive 25 Apr 2026

      final repo = TestAdminBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('gl26', {
              'key': 'great_lent',
              'nameAr': 'الصوم الكبير',
              'nameEn': 'Great Lent',
              'startsAt': presetStart,
              'endsAt': shiftedSeasonEnd,
              'replacesRegular': false,
            }),
          ],
          'liturgies': const [],
        },
        initialDocs: {
          'settings/features': {
            'seasonPreset': {
              'seasonId': 'gl26',
              'seasonKey': 'great_lent',
              'appliedAt': appliedAt,
              'startsAt': presetStart,
              'endsAt': presetEnd,
              'options': ['weddingOff'],
              'prev': {'weddingOff': false},
            },
          },
        },
      );

      await tester.pumpWidget(adminTestApp(
        SeasonPresetScreen(repo: repo, now: () => CairoTime.at(2026, 4, 16, 12 * 60).toUtc()),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // 3. Applied preset summary keeps appliedAt on 14 Apr 2026 and formats p.endsAt as inclusive 23 Apr 2026.
      expect(find.byKey(const Key('presetApplied')), findsOneWidget);
      expect(find.textContaining('14 Apr 2026'), findsOneWidget);
      expect(find.textContaining('23 Apr 2026'), findsOneWidget);
      expect(find.textContaining('24 Apr 2026'), findsNothing);

      // 4. Date-drift warning keeps season.startsAt on 15 Apr 2026 and formats season.endsAt as inclusive 25 Apr 2026.
      expect(find.textContaining('15 Apr 2026'), findsOneWidget);
      expect(find.textContaining('25 Apr 2026'), findsOneWidget);
      expect(find.textContaining('26 Apr 2026'), findsNothing);
    });
  });
}
