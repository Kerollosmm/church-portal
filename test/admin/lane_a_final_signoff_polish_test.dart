import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

TextEditingController _fieldCtrl(WidgetTester tester, String fieldKey) =>
    tester.widget<EditableText>(find.descendant(of: find.byKey(ValueKey(fieldKey)), matching: find.byType(EditableText))).controller;

void _testLiveBadgeDefaultDeduplication() {
  final now = CairoTime.at(2026, 12, 19, 19 * 60);
  final liveDefault = FeatureSettings.fromMap({'liveEnabled': true, 'liveUrl': 'https://youtube.com/live/x'}).today;
  final liveBoth = FeatureSettings.fromMap({'liveEnabled': true, 'liveUrl': 'https://youtube.com/live/x', 'liveBadgeHideOnHome': false}).today;
  expect(
    {
      'homeBanner': liveDefault.liveBannerOn(now, '/'),
      'subBanner': liveDefault.liveBannerOn(now, '/mass-schedule'),
      'homeDefault': liveDefault.liveBadgeOn(now, '/'),
      'subDefault': liveDefault.liveBadgeOn(now, '/mass-schedule'),
      'homeOptIn': liveBoth.liveBadgeOn(now, '/'),
      'subOptIn': liveBoth.liveBadgeOn(now, '/mass-schedule'),
    },
    {'homeBanner': true, 'subBanner': false, 'homeDefault': false, 'subDefault': true, 'homeOptIn': true, 'subOptIn': true},
  );
}

Future<void> _testDeleteLinkedFullPageInCategories(WidgetTester tester, double width) async {
  _setViewport(tester, Size(width, 2200));
  final repo = TestAdminBackend(initialCollections: {
    'categories': [AdminDoc('cat1', {'nameAr': 'قسم الشباب', 'slug': 'youth', 'visible': true, 'order': 10})],
    'entries': [],
    'pages': [
      AdminDoc('pg1', {'titleAr': 'صفحة المؤتمر', 'slug': 'conf', 'placement': 'section', 'categoryId': 'cat1', 'visible': true, 'order': 10}),
    ],
  });
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: CollectionListScreen(repo: repo, def: collectionById('categories')!)),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('deleteSectionPage-pg1'));
  expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
  await _tapKey(tester, const ValueKey('confirm-ok'));

  await _tapKey(tester, const ValueKey('filter-deleted'));
  expect(
    {
      'softDeleted': repo.collections['pages']!.single.data['deletedAt'] != null,
      'inTrash': find.text('صفحة المؤتمر').evaluate().length,
      'noError': tester.takeException() == null,
    },
    {'softDeleted': true, 'inTrash': 1, 'noError': true},
  );
}

Future<void> _testHiddenUnlinkedFullPageDiscoverableAfterParentDelete(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2200));
  final repo = TestAdminBackend(initialCollections: {
    'categories': [AdminDoc('cat1', {'nameAr': 'قسم مؤقت', 'slug': 'temp', 'visible': true, 'order': 10})],
    'entries': [],
    'pages': [
      AdminDoc('pg-hidden', {'titleAr': 'صفحة مخفية مرتبطة', 'slug': 'hidden-pg', 'placement': 'section', 'categoryId': 'cat1', 'visible': false, 'order': 10}),
    ],
  });
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: CollectionListScreen(repo: repo, def: collectionById('categories')!)),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('delete-cat1'));
  await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
  await tester.pumpAndSettle();

  expect(
    {
      'unassignedCard': find.byKey(const Key('unassignedItemsCard')).evaluate().length,
      'pageRow': find.byKey(const Key('sectionPageRow-pg-hidden')).evaluate().length,
      'deleteBtn': find.byKey(const ValueKey('deleteSectionPage-pg-hidden')).evaluate().length,
    },
    {'unassignedCard': 1, 'pageRow': 1, 'deleteBtn': 1},
  );

  await _tapKey(tester, const ValueKey('deleteSectionPage-pg-hidden'));
  await _tapKey(tester, const ValueKey('confirm-ok'));
  expect(repo.collections['pages']!.single.data['deletedAt'], isNotNull);
}

Future<void> _testSeasonTypeErrorClearsImmediately(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2000));
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(title: def.labelAr, fields: def.fields, def: def, popOnSave: false, onSave: (_) async {}),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(find.text('يرجى اختيار نوع الموسم'), findsOneWidget);

  await _tapKey(tester, const ValueKey('field-key'));
  await tester.tap(find.textContaining('القيامة').last);
  await tester.pumpAndSettle();
  expect(find.text('يرجى اختيار نوع الموسم'), findsNothing);
}

void _testRebaseSeasonDraftsUnit() {
  final drafts2027 = [
    SeasonPrayerDraft(uid: 'doc_a', docId: 'a', nameAr: 'أحد الشعانين', date: CairoTime.at(2027, 4, 25), order: 10),
    SeasonPrayerDraft(uid: 'doc_b', docId: 'b', nameAr: 'خميس العهد', date: CairoTime.at(2027, 4, 29), order: 20),
    SeasonPrayerDraft(uid: 'doc_c', docId: 'c', nameAr: 'الجمعة العظيمة', date: CairoTime.at(2027, 4, 30), order: 30),
  ];
  final res = rebaseSeasonDraftsToWindow(
    drafts2027,
    SeasonDateWindow(startsAt: CairoTime.at(2026, 12, 20), endsAt: CairoTime.at(2026, 12, 24)),
  );
  expect(
    {
      'rebased': res.rebased,
      'docIdsNull': res.items.every((d) => d.docId == null),
      'dates': [for (final d in res.items) '${CairoTime.calendarDate(d.date!).year}-${CairoTime.calendarDate(d.date!).month}-${CairoTime.calendarDate(d.date!).day}'],
    },
    {'rebased': true, 'docIdsNull': true, 'dates': ['2026-12-20', '2026-12-24', '2026-12-24']},
  );
}

Future<void> _testSeasonAutoTemplateUsesCurrentWindow(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 2600));
  final repo = TestAdminBackend(initialCollections: {
    'seasons': [],
    'liturgies': [
      AdminDoc('hw27-1', {'type': 'mass', 'nameAr': 'أحد الشعانين', 'date': CairoTime.at(2027, 4, 25).toUtc(), 'start': '07:00', 'seasonKey': SeasonKeys.holyWeek, 'order': 10, 'visible': true}),
      AdminDoc('hw27-2', {'type': 'praise', 'nameAr': 'الجمعة العظيمة', 'date': CairoTime.at(2027, 4, 30).toUtc(), 'start': '06:00', 'seasonKey': SeasonKeys.holyWeek, 'order': 20, 'visible': true}),
    ],
  });
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => CairoTime.at(2026, 12, 19, 12 * 60).toUtc())),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('admin-add-seasons'));
  await _tapKey(tester, const ValueKey('field-key'));
  await tester.tap(find.textContaining('أسبوع الآلام').last);
  await tester.pumpAndSettle();

  // Before dates are entered, auto-populated rows must not start with 2027 dates.
  expect(find.textContaining('2027-'), findsNothing);

  // Entering current startsAt/endsAt immediately snaps auto-populated rows to the season range.
  _fieldCtrl(tester, 'field-startsAt').text = '2026-12-20 00:00';
  _fieldCtrl(tester, 'field-endsAt').text = '2026-12-26 23:59';
  await tester.pumpAndSettle();
  expect(
    {'startRow': find.text('2026-12-20').evaluate().length, 'endRow': find.text('2026-12-25').evaluate().length, 'no2027': find.textContaining('2027-').evaluate().length},
    {'startRow': 1, 'endRow': 1, 'no2027': 0},
  );
}

void _testSwitchLabelsUnambiguous() {
  expect(
    {
      'onAr': adminStrings['switch_enabled']?.first,
      'offAr': adminStrings['switch_disabled']?.first,
      'routeDisabledAr': adminStrings['pageRouteDisabled']?.first,
    },
    {'onAr': 'مفعّل', 'offAr': 'غير مفعّل', 'routeDisabledAr': 'غير مفعّل'},
  );
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Lane-A final sign-off polish', () {
    test('1. Live broadcast badge hides by default across routes and honors opt-in toggle', _testLiveBadgeDefaultDeduplication);
    for (final width in [390.0, 1366.0]) {
      testWidgets('2a. Linked full page has direct Delete to Trash at ${width.toInt()}px RTL', (t) => _testDeleteLinkedFullPageInCategories(t, width));
    }
    testWidgets('2b. Hidden/unlinked full page stays discoverable and deletable after parent section delete', _testHiddenUnlinkedFullPageDiscoverableAfterParentDelete);
    testWidgets('3. Season type validation error clears immediately on dropdown selection', _testSeasonTypeErrorClearsImmediately);
    test('4a. rebaseSeasonDraftsToWindow rebases out-of-range 2027 drafts into season window', _testRebaseSeasonDraftsUnit);
    testWidgets('4b. Season auto-populated template uses current startsAt/endsAt instead of 2027', _testSeasonAutoTemplateUsesCurrentWindow);
    test('5. Switch labels use unambiguous Arabic ON/OFF wording', _testSwitchLabelsUnambiguous);
  });
}
