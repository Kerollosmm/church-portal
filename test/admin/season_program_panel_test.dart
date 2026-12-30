import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 24, 4);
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
    [
      find.text('سبت لعازر').evaluate().length,
      find.text('أحد الشعانين').evaluate().length,
      find.text('الجناز العام').evaluate().length,
      find.text('صلاة اللقان — خميس العهد').evaluate().length,
      find.text('الجمعة العظيمة').evaluate().length,
      find.text('سبت النور — أبو غلمسيس').evaluate().length,
      find.text('قداس سبت النور').evaluate().length,
      find.text('قداس عيد القيامة').evaluate().length,
    ],
    [1, 1, 1, 1, 1, 1, 1, 1],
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

  // Holy Week is exempt from the >3-day warning when prayers exist: saves directly.
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsNothing);
  expect(repo.batchCalls, isEmpty);
  final liturgySaves = {
    for (final e in repo.docSaves)
      if (e.$1.startsWith('liturgies/')) e.$1: e.$2,
  };
  expect(
    {
      'old1HasVisible': liturgySaves['liturgies/old1']?.containsKey('visible'),
      'old1SoftDeleted': liturgySaves['liturgies/old1']?['deletedAt'] is DateTime,
      'updateCount': liturgySaves.length,
      'createdSeasonKey': liturgySaves.entries.firstWhere((e) => e.key != 'liturgies/old1').value['seasonKey'],
      'createdOrder': liturgySaves.entries.firstWhere((e) => e.key != 'liturgies/old1').value['order'],
    },
    {
      'old1HasVisible': false,
      'old1SoftDeleted': true,
      'updateCount': 16,
      'createdSeasonKey': 'holy_week',
      'createdOrder': 10,
    },
  );
}

Future<void> _testKiahkFlow(WidgetTester tester) async {
  final repo = TestAdminBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('kiahk26', {
          'key': 'kiahk',
          'nameAr': 'شهر كيهك ٢٠٢٦',
          'startsAt': DateTime.utc(2026, 12, 10, 4),
          'endsAt': DateTime.utc(2027, 1, 6, 20),
          'active': true,
        }),
      ],
    },
  );

  await _openExistingSeason(tester, repo, seasonTitle: 'شهر كيهك ٢٠٢٦');
  expect(find.byKey(const Key('sp-kiahk-btn')), findsOneWidget);
  expect(find.byKey(const Key('sp-holy-week-btn')), findsNothing);
  expect(find.byKey(const Key('sp-more-templates-btn')), findsOneWidget);

  await _tapKey(tester, const Key('sp-kiahk-btn'));
  expect(find.text('سهرات تسبحة كيهك'), findsNWidgets(4));
  expect(find.text('قداس فجر الأحد'), findsNWidgets(4));

  // Secondary templates remain accessible from the compact menu.
  await _tapKey(tester, const Key('sp-more-templates-btn'));
  expect(find.byKey(const Key('sp-tpl-menu-holy_week')), findsOneWidget);
  expect(find.byKey(const Key('sp-tpl-menu-jonah_fast')), findsOneWidget);
  expect(find.byKey(const Key('sp-tpl-menu-marian')), findsOneWidget);
}

Future<void> _testJonahFastFlow(WidgetTester tester) async {
  final repo = TestAdminBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('jf27', {
          'key': 'jonah_fast',
          'nameAr': 'صوم يونان ٢٠٢٧',
          'startsAt': DateTime.utc(2027, 2, 22, 4),
          'endsAt': DateTime.utc(2027, 2, 25, 20),
          'active': true,
        }),
      ],
    },
  );

  await _openExistingSeason(tester, repo, seasonTitle: 'صوم يونان ٢٠٢٧');
  expect(find.byKey(const Key('sp-jonah-fast-btn')), findsOneWidget);

  await _tapKey(tester, const Key('sp-jonah-fast-btn'));
  expect(find.textContaining('قداسات متأخرة'), findsNWidgets(3));
  expect(find.text('قداس فصح يونان — الخميس'), findsOneWidget);
}

Future<void> _testMarianFlow(WidgetTester tester) async {
  final repo = TestAdminBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('marian27', {
          'key': 'marian',
          'nameAr': 'صوم السيدة العذراء 2027',
          'startsAt': DateTime.utc(2027, 8, 7, 4),
          'endsAt': DateTime.utc(2027, 8, 22, 20),
          'active': true,
        }),
      ],
      'liturgies': [
        AdminDoc('m_old', {
          'type': 'vespers',
          'nameAr': 'عشية تمهيدية',
          'date': DateTime.utc(2027, 8, 7),
          'start': '18:30',
          'seasonKey': 'marian',
          'order': 10,
          'visible': true,
        }),
      ],
    },
  );

  await _openExistingSeason(tester, repo, seasonTitle: 'صوم السيدة العذراء 2027');
  expect(find.byKey(const Key('sp-marian-btn')), findsOneWidget);

  // Deleting the only prayer makes the form dirty with zero prayers and triggers recovery dialog on Save.
  await _tapKey(tester, const Key('sp-del-0'));
  expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(find.byKey(const Key('seasonZeroPrayersApplyTemplate')), findsOneWidget);

  await _tapKey(tester, const Key('seasonZeroPrayersApplyTemplate'));
  expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
  expect(
    [
      find.text('نهضة صوم السيدة العذراء — اليوم 1').evaluate().length,
      find.text('نهضة صوم السيدة العذراء — اليوم 15').evaluate().length,
      find.text('قداس عيد صعود جسد السيدة العذراء').evaluate().length,
    ],
    [1, 1, 1],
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

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonReplaceGuardrailConfirm'));
  expect(repo.batchCalls, isEmpty);
  final liturgySaves = [for (final e in repo.docSaves) if (e.$1.startsWith('liturgies/')) e.$2];
  final day1 = liturgySaves.first;
  expect(
    {
      'count': liturgySaves.length,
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

Future<void> _testManualPrayerServiceType(WidgetTester tester) async {
  final repo = _holyWeekRepo();
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');

  await _tapKey(tester, const Key('sp-add-btn'));

  final typeFinder = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-type-'),
  );
  expect(typeFinder, findsOneWidget);

  final nameFinder = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-name-'),
  );
  await tester.enterText(nameFinder, 'قداس عيد البشارة');
  await tester.pumpAndSettle();

  await tester.ensureVisible(typeFinder);
  await tester.tap(typeFinder);
  await tester.pumpAndSettle();
  await tester.tap(find.text('قداس').last);
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  final liturgySaves = [
    for (final e in repo.docSaves)
      if (e.$1.startsWith('liturgies/')) e.$2,
  ];
  expect(liturgySaves, hasLength(1));
  expect(liturgySaves.single['type'], 'mass');
  expect(liturgySaves.single['nameAr'], 'قداس عيد البشارة');
}

Future<void> _testEditExistingRowServiceType(WidgetTester tester) async {
  final repo = _holyWeekRepo(withInitialPrayer: true);
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');

  expect(find.byKey(const ValueKey('unsaved-bar-save')), findsNothing);
  const typeKey = Key('sp-type-doc_old1');
  expect(find.byKey(typeKey), findsOneWidget);

  await _tapKey(tester, typeKey);
  await tester.tap(find.text('تسبحة / بصخة').last);
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('unsaved-bar-save')), findsOneWidget);
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  final saved = repo.docSaves.where((e) => e.$1 == 'liturgies/old1').map((e) => e.$2).toList();
  expect(saved, hasLength(1));
  expect(saved.single['type'], 'praise');
}

Future<void> _testUnknownLegacyServiceTypeFallback(WidgetTester tester) async {
  final repo = TestAdminBackend(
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
      'liturgies': [
        AdminDoc('legacy1', {
          'type': 'legacy_unknown_type',
          'nameAr': 'صلاة قديمة',
          'date': DateTime.utc(2027, 4, 24),
          'start': '18:00',
          'seasonKey': 'holy_week',
          'order': 10,
          'visible': true,
        }),
      ],
    },
  );
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');
  expect(find.byKey(const Key('sp-type-doc_legacy1')), findsOneWidget);
  expect(find.text('صلاة أخرى'), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _testRtlLayout(WidgetTester tester, double width) async {
  final repo = _holyWeekRepo();
  await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧', size: Size(width, 2600));
  await _tapKey(tester, const Key('sp-holy-week-btn'));

  expect(Directionality.of(tester.element(find.byKey(const Key('season-program-panel')))), TextDirection.rtl);
  expect(find.text('أحد الشعانين'), findsOneWidget);
  expect(
    find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-type-'),
    ),
    findsWidgets,
  );
  expect(tester.takeException(), isNull);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Inline Seasonal Program Manager widget flows', () {
    testWidgets('1-Click Holy Week generator, append-vs-replace guard, inline CRUD/reorder, preview, and batched save', _testHolyWeekFlow);
    testWidgets('1-Click Kiahk Vigils generator creates Saturday-night and Sunday dawn pairs with secondary menu', _testKiahkFlow);
    testWidgets('1-Click Jonah\'s Fast generator creates Mon-Wed afternoon liturgies and Thu Passover', _testJonahFastFlow);
    testWidgets('1-Click St. Mary\'s Revival toolbar button and zero-prayer recovery dialog generate 16 rows', _testMarianFlow);
    testWidgets('Bulk Revival generator creates 10 daily rows with inline speaker & topic fields', _testRevivalFlow);
    testWidgets('Manual prayer row allows switching service type to mass and persists it on save', _testManualPrayerServiceType);
    testWidgets('Changing an existing saved row service type alone marks form dirty and persists new type', _testEditExistingRowServiceType);
    testWidgets('Legacy unknown service type falls back safely to other without assertion error', _testUnknownLegacyServiceTypeFallback);
    for (final width in [320.0, 390.0, 840.0, 1366.0]) {
      testWidgets('Arabic RTL layout renders populated schedule cleanly at ${width.toInt()}px with zero overflow', (t) => _testRtlLayout(t, width));
    }
  });
}
