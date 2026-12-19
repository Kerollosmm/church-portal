import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Inline Seasonal Program Manager widget flows', () {
    testWidgets('1-Click Holy Week generator, append-vs-replace guard, inline CRUD/reorder, preview, and batched save', (tester) async {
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

      await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام ٢٠٢٧');

      // Initially shows 1 linked prayer and no 0-prayer guardrail.
      expect(find.byKey(const Key('season-program-panel')), findsOneWidget);
      expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
      expect(find.text('1'), findsWidgets);

      // Delete the single prayer -> 0-prayer guardrail appears immediately!
      await tester.ensureVisible(find.byKey(const Key('sp-del-0')));
      await tester.tap(find.byKey(const Key('sp-del-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);

      // 1-Click Holy Week template -> populates 10 rows, hides 0-prayer guardrail.
      await tester.ensureVisible(find.byKey(const Key('sp-holy-week-btn')));
      await tester.tap(find.byKey(const Key('sp-holy-week-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
      expect(find.text('أحد الشعانين'), findsOneWidget);
      expect(find.text('الجمعة العظيمة'), findsOneWidget);
      expect(find.text('سبت النور'), findsOneWidget);

      // Trigger Holy Week again while prayers exist -> append-vs-replace guard appears.
      await tester.ensureVisible(find.byKey(const Key('sp-holy-week-btn')));
      await tester.tap(find.byKey(const Key('sp-holy-week-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sp-apply-mode-dialog')), findsOneWidget);
      expect(find.text('إضافة إلى الصلوات الحالية'), findsOneWidget);
      expect(find.text('استبدال الصلوات الحالية'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sp-mode-replace')));
      await tester.pumpAndSettle();

      // Reorder row 1 up to row 0.
      await tester.ensureVisible(find.byKey(const Key('sp-up-1')));
      await tester.tap(find.byKey(const Key('sp-up-1')));
      await tester.pumpAndSettle();

      // Visitor preview reflects live staged prayers.
      await tester.ensureVisible(find.byKey(const Key('ws-visitor-preview')));
      await tester.tap(find.byKey(const Key('ws-visitor-preview')));
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
      await tester.pumpAndSettle();

      // Save -> commits deletions + creations via batchWrite with zero orphans.
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(repo.batchCalls, hasLength(1));
      final batch = repo.batchCalls.single;
      expect(batch.deletes, [('liturgies', 'old1')]);
      expect(batch.updates.length, 10);
      expect(batch.updates.values.first['seasonKey'], 'holy_week');
      expect(batch.updates.values.first['order'], 10);
    });

    testWidgets('Bulk Revival generator creates 10 daily rows with inline speaker & topic fields', (tester) async {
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

      // 0-prayer guardrail visible initially.
      expect(find.byKey(const Key('sp-zero-guardrail')), findsOneWidget);

      // Open Bulk Revival dialog and generate 10 days.
      await tester.ensureVisible(find.byKey(const Key('sp-revival-btn')));
      await tester.tap(find.byKey(const Key('sp-revival-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sp-revival-dialog')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('sp-rev-place')), 'الكنيسة الكبرى');
      await tester.tap(find.byKey(const Key('sp-rev-submit')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sp-zero-guardrail')), findsNothing);
      expect(find.text('صلاة النهضة — اليوم 1'), findsOneWidget);
      expect(find.text('صلاة النهضة — اليوم 10'), findsOneWidget);

      // Type speaker/priest and sermon topic inline on day 1.
      final speakerFinder = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-speaker-')).first;
      final topicFinder = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('sp-topic-')).first;
      await tester.enterText(speakerFinder, 'القمص بولا');
      await tester.enterText(topicFinder, 'قوة التوبة');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('editor-save')));
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(repo.batchCalls, hasLength(1));
      final updates = repo.batchCalls.single.updates;
      expect(updates.length, 10);
      final day1 = updates.values.first;
      expect(day1['speakerAr'], 'القمص بولا');
      expect(day1['topicAr'], 'قوة التوبة');
      expect(day1['start'], '18:30');
      expect(day1['end'], '21:00');
      expect(day1['placeAr'], 'الكنيسة الكبرى');
    });

    for (final width in [390.0, 1366.0]) {
      testWidgets('Arabic RTL layout renders populated schedule cleanly at ${width.toInt()}px with zero overflow', (tester) async {
        final repo = TestAdminBackend(
          initialCollections: {
            'seasons': [
              AdminDoc('hw27', {
                'key': 'holy_week',
                'nameAr': 'أسبوع الآلام',
                'startsAt': _start,
                'endsAt': _end,
                'active': true,
              }),
            ],
          },
        );
        await _openExistingSeason(tester, repo, seasonTitle: 'أسبوع الآلام', size: Size(width, 2600));
        await tester.ensureVisible(find.byKey(const Key('sp-holy-week-btn')));
        await tester.tap(find.byKey(const Key('sp-holy-week-btn')));
        await tester.pumpAndSettle();

        expect(Directionality.of(tester.element(find.byKey(const Key('season-program-panel')))), TextDirection.rtl);
        expect(find.text('أحد الشعانين'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
