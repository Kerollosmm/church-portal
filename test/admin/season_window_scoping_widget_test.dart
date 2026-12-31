import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart' show registerAdminStrings;
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _hw26Start = CairoTime.at(2026, 4, 4).toUtc();
final _hw26End = CairoTime.at(2026, 4, 12).toUtc();
final _hw27Start = CairoTime.at(2027, 4, 24).toUtc();
final _hw27End = CairoTime.at(2027, 5, 2).toUtc();
final _now27 = CairoTime.at(2027, 4, 24, 9 * 60).toUtc();

TestAdminBackend _multiYearHolyWeekRepo() => TestAdminBackend(
      initialCollections: {
        'seasons': [
          AdminDoc('hw26', {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام 2026',
            'startsAt': _hw26Start,
            'endsAt': _hw26End,
            'active': false,
          }),
          AdminDoc('hw27', {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام 2027',
            'startsAt': _hw27Start,
            'endsAt': _hw27End,
            'active': true,
          }),
        ],
        'liturgies': [
          AdminDoc('hw26_palm', {
            'type': 'mass',
            'nameAr': 'أحد الشعانين 2026',
            'date': CairoTime.at(2026, 4, 5).toUtc(),
            'start': '07:00',
            'end': '11:00',
            'seasonKey': 'holy_week',
            'order': 10,
            'visible': true,
          }),
          AdminDoc('hw26_fri', {
            'type': 'praise',
            'nameAr': 'الجمعة العظيمة 2026',
            'date': CairoTime.at(2026, 4, 10).toUtc(),
            'start': '06:00',
            'end': '18:00',
            'seasonKey': 'holy_week',
            'order': 20,
            'visible': true,
          }),
          AdminDoc('hw27_laz', {
            'type': 'mass',
            'nameAr': 'سبت لعازر 2027',
            'date': CairoTime.at(2027, 4, 24).toUtc(),
            'start': '07:00',
            'end': '10:00',
            'seasonKey': 'holy_week',
            'order': 10,
            'visible': true,
          }),
          AdminDoc('hw27_easter', {
            'type': 'mass',
            'nameAr': 'قداس عيد القيامة 2027',
            'date': CairoTime.at(2027, 5, 1).toUtc(),
            'start': '19:00',
            'end': '00:30',
            'seasonKey': 'holy_week',
            'order': 20,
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

Future<void> _testReplace2027Preserves2026Liturgies(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 2800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _multiYearHolyWeekRepo();
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _now27)),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.text('أسبوع الآلام 2027').first);
  await tester.pumpAndSettle();

  expect(find.text('سبت لعازر 2027'), findsOneWidget);
  expect(find.text('أحد الشعانين 2026'), findsNothing);
  expect(find.text('الجمعة العظيمة 2026'), findsNothing);

  await _tapKey(tester, const Key('sp-holy-week-btn'));
  await _tapKey(tester, const Key('sp-mode-replace'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  final liturgySaves = {
    for (final e in repo.docSaves)
      if (e.$1.startsWith('liturgies/')) e.$1: e.$2,
  };
  expect(
    {
      'hw26PalmTouched': liturgySaves.containsKey('liturgies/hw26_palm'),
      'hw26FriTouched': liturgySaves.containsKey('liturgies/hw26_fri'),
      'hw27LazSoftDeleted': liturgySaves['liturgies/hw27_laz']?['deletedAt'] is DateTime,
      'hw27EasterSoftDeleted': liturgySaves['liturgies/hw27_easter']?['deletedAt'] is DateTime,
    },
    {
      'hw26PalmTouched': false,
      'hw26FriTouched': false,
      'hw27LazSoftDeleted': true,
      'hw27EasterSoftDeleted': true,
    },
  );
}

Future<void> _testNew2028SeasonRebasesFromLatestPriorYearOnly(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 2800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _multiYearHolyWeekRepo();
  final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
  final linked = await repo.getActiveOnce('liturgies');

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      def: seasonsDef,
      title: 'موسم جديد',
      fields: seasonsDef.fields,
      newDefaults: {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام 2028',
        'startsAt': CairoTime.at(2028, 4, 8).toUtc(),
        'endsAt': CairoTime.at(2028, 4, 16).toUtc(),
        'active': false,
      },
      repo: repo,
      linkedServices: linked,
      now: () => CairoTime.at(2028, 4, 1, 9 * 60).toUtc(),
      onSave: (_) async {},
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  expect(find.text('سبت لعازر 2027'), findsOneWidget);
  expect(find.text('قداس عيد القيامة 2027'), findsOneWidget);
  expect(find.text('أحد الشعانين 2026'), findsNothing);
  expect(find.text('الجمعة العظيمة 2026'), findsNothing);
}

Future<void> _testCollectionListWhatsAppExcludesPriorYear(WidgetTester tester) async {
  final repo = _multiYearHolyWeekRepo();
  final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');

  await tester.pumpWidget(adminTestApp(
    CollectionListScreen(repo: repo, def: seasonsDef, now: () => _now27),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('copy-wa-hw27'));
  final fullPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
  expect(
    fullPreview,
    allOf(
      contains('سبت لعازر 2027'),
      contains('قداس عيد القيامة 2027'),
      isNot(contains('أحد الشعانين 2026')),
      isNot(contains('الجمعة العظيمة 2026')),
    ),
  );

  await _tapKey(tester, const Key('wa-sheet-scope-1'));
  final todayPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
  expect(
    todayPreview,
    allOf(
      contains('سبت لعازر 2027'),
      isNot(contains('قداس عيد القيامة 2027')),
      isNot(contains('أحد الشعانين 2026')),
    ),
  );
}

Future<void> _testDocEditorWhatsAppExcludesPriorYear(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 2800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _multiYearHolyWeekRepo();
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _now27)),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.text('أسبوع الآلام 2027').first);
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('sp-share-wa-btn'));
  final preview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
  expect(
    preview,
    allOf(
      contains('سبت لعازر 2027'),
      contains('قداس عيد القيامة 2027'),
      isNot(contains('أحد الشعانين 2026')),
      isNot(contains('الجمعة العظيمة 2026')),
    ),
  );
}

Future<void> _testExpandExistingSeasonWindowRefreshesProgramAndWhatsApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _multiYearHolyWeekRepo();
  repo.collections['liturgies']!.add(AdminDoc('hw27_may2', {
    'type': 'mass',
    'nameAr': 'قداس شم النسيم 2027',
    'date': CairoTime.at(2027, 5, 2).toUtc(),
    'start': '08:00',
    'end': '10:30',
    'seasonKey': 'holy_week',
    'order': 30,
    'visible': true,
  }));

  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _now27)),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.text('أسبوع الآلام 2027').first);
  await tester.pumpAndSettle();
  expect(find.text('قداس شم النسيم 2027'), findsNothing);

  // Stage an edit on Lazarus Saturday, then extend endsAt to May 3 so May 2 enters the window.
  await tester.ensureVisible(find.byKey(const Key('sp-name-doc_hw27_laz')));
  await tester.enterText(find.byKey(const Key('sp-name-doc_hw27_laz')), 'سبت لعازر معدّل');
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('field-endsAt')));
  await tester.enterText(find.byKey(const ValueKey('field-endsAt')), '2027-05-03 00:00');
  await tester.pumpAndSettle();

  expect(find.text('قداس شم النسيم 2027'), findsOneWidget);
  expect(find.text('سبت لعازر معدّل'), findsOneWidget);
  expect(find.text('أحد الشعانين 2026'), findsNothing);

  await _tapKey(tester, const Key('sp-share-wa-btn'));
  final preview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
  expect(
    preview,
    allOf(contains('قداس شم النسيم 2027'), contains('سبت لعازر معدّل'), isNot(contains('أحد الشعانين 2026'))),
  );
}

Future<void> _testRekeyExistingSeasonCountsAndMovesInWindowServicesOnly(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _multiYearHolyWeekRepo();
  repo.collections['seasons']![1].data['replacesRegular'] = false;
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _now27)),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.text('أسبوع الآلام 2027').first);
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('field-key'));
  await tester.tap(find.textContaining('Apostles').last);
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  expect(find.textContaining('2 service(s) currently reference'), findsOneWidget);

  await _tapKey(tester, const Key('seasonKeyChange-move'));
  final liturgySaves = {
    for (final e in repo.docSaves)
      if (e.$1.startsWith('liturgies/')) e.$1: e.$2,
  };
  expect(
    liturgySaves,
    {
      'liturgies/hw27_laz': {'seasonKey': 'apostles'},
      'liturgies/hw27_easter': {'seasonKey': 'apostles'},
    },
  );
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('Multi-year season date-window scoping', () {
    testWidgets('replacing holy-week-2027 program emits zero soft-deletes for 2026 liturgies', _testReplace2027Preserves2026Liturgies);
    testWidgets('creating new holy-week-2028 rebases cleanly from 2027 without 2026 duplicates', _testNew2028SeasonRebasesFromLatestPriorYearOnly);
    testWidgets('Seasons list WhatsApp share excludes 2026 prayers in full and upcoming modes', _testCollectionListWhatsAppExcludesPriorYear);
    testWidgets('Season workspace WhatsApp share excludes 2026 prayers', _testDocEditorWhatsAppExcludesPriorYear);
    testWidgets('extending an existing season window refreshes program panel and WhatsApp share while preserving staged edits', _testExpandExistingSeasonWindowRefreshesProgramAndWhatsApp);
    testWidgets('rekeying an existing season counts and moves only in-window services', _testRekeyExistingSeasonCountsAndMovesInWindowServicesOnly);
  });
}
