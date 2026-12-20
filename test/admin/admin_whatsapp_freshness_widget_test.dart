import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_program_panel.dart';
import 'package:church_portal/ui/admin/whatsapp_share_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? copiedClipboard;
  final launchedUrls = <String>[];

  setUp(() {
    copiedClipboard = null;
    launchedUrls.clear();
    debugLaunchAdminWhatsAppUrl = (url) async {
      launchedUrls.add(url);
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboard = (call.arguments as Map)['text'] as String?;
          return null;
        }
        return null;
      },
    );
  });

  tearDown(() {
    debugLaunchAdminWhatsAppUrl = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  testWidgets('CollectionListScreen renders undated, fresh, and >30d stale stamps and shares WhatsApp ?src=wa via sheet',
      (tester) async {
    final nowUtc = CairoTime.at(2026, 12, 9, 12 * 60).toUtc();
    final freshUtc = CairoTime.at(2026, 12, 1, 10 * 60).toUtc();
    final staleUtc = CairoTime.at(2026, 10, 15, 10 * 60).toUtc();

    final alertsDef = adminCollections.firstWhere((c) => c.name == 'alerts');
    final repo = TestAdminBackend(
      initialCollections: {
        'alerts': [
          const AdminDoc('a_undated', {'titleAr': 'تنبيه قديم', 'bodyAr': 'بدون تاريخ', 'active': true}),
          AdminDoc('a_fresh', {
            'titleAr': 'تنبيه جديد',
            'bodyAr': 'تفاصيل التنبيه الجديد',
            'link': '/mass-schedule',
            'active': true,
            'updatedAt': freshUtc,
            'updatedBy': 'servant@church.org',
          }),
          AdminDoc('a_stale', {
            'titleAr': 'تنبيه منسي',
            'bodyAr': 'مر عليه أكثر من شهر',
            'active': true,
            'updatedAt': staleUtc,
            'updatedBy': 'old@church.org',
          }),
        ],
      },
    );

    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(
          repo: repo,
          def: alertsDef,
          now: () => nowUtc,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('section-freshness-alerts')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('stamp-a_undated')), matching: find.text('غير مؤرخ')),
        findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stamp-a_undated')),
        matching: find.byKey(const ValueKey('stale-stamp-badge')),
      ),
      findsNothing,
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stamp-a_fresh')),
        matching: find.byKey(const ValueKey('stale-stamp-badge')),
      ),
      findsNothing,
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stamp-a_stale')),
        matching: find.byKey(const ValueKey('stale-stamp-badge')),
      ),
      findsOneWidget,
    );

    final copyBtn = find.byKey(const ValueKey('copy-wa-a_fresh'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    final sheetCopyBtn = find.byKey(const Key('wa-sheet-copy-btn'));
    await tester.ensureVisible(sheetCopyBtn);
    await tester.tap(sheetCopyBtn);
    await tester.pump();

    expect(copiedClipboard, contains('تنبيه جديد'));
    expect(copiedClipboard, contains('تفاصيل التنبيه الجديد'));
    expect(copiedClipboard, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));
    expect(find.text('تم نسخ رسالة الواتساب'), findsOneWidget);
  });

  testWidgets('CollectionListScreen shows WhatsApp share for seasons when schedule enabled and hides when disabled',
      (tester) async {
    final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
    final seasonDoc = AdminDoc('s1', {
      'key': 'st_mary_fast',
      'nameAr': 'نهضة السيدة العذراء',
      'nameEn': "St. Mary's Revival",
      'startsAt': CairoTime.at(2027, 8, 7).toUtc(),
      'endsAt': CairoTime.at(2027, 8, 21).toUtc(),
      'speakerAr': 'القمص بولا',
      'topicAr': 'حياة الصلاة',
      'active': true,
    });

    final enabledRepo = TestAdminBackend(initialCollections: {'seasons': [seasonDoc]});
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: enabledRepo, def: seasonsDef),
      ),
    );
    await tester.pumpAndSettle();

    final shareBtn = find.byKey(const ValueKey('copy-wa-s1'));
    expect(shareBtn, findsOneWidget);
    await tester.ensureVisible(shareBtn);
    await tester.tap(shareBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    final preview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(preview, contains('نهضة السيدة العذراء'));
    expect(preview, contains('المتكلم: القمص بولا'));
    expect(preview, contains('الموضوع: حياة الصلاة'));
    expect(preview, contains('/mass-schedule?src=wa'));

    final disabledRepo = TestAdminBackend(
      initialCollections: {'seasons': [seasonDoc]},
      initialDocs: {
        'settings/features': {
          'sections': {Sections.schedule: false},
        },
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: disabledRepo, def: seasonsDef),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('copy-wa-s1')), findsNothing);
  });

  testWidgets('CollectionListScreen hides WhatsApp copy button when section is disabled', (tester) async {
    final liturgiesDef = adminCollections.firstWhere((c) => c.name == 'liturgies');
    final repo = TestAdminBackend(
      initialCollections: {
        'liturgies': [
          const AdminDoc('l1', {
            'nameAr': 'القداس الأول',
            'type': 'mass',
            'weekday': 5,
            'start': '07:00',
            'end': '09:00',
          }),
        ],
      },
      initialDocs: {
        'settings/features': {
          'sections': {Sections.schedule: false},
        },
      },
    );

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: repo, def: liturgiesDef),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('copy-wa-l1')), findsNothing);
  });

  testWidgets('DocEditor renders freshness stamp and WhatsApp share button for existing alert and season',
      (tester) async {
    final alertsDef = adminCollections.firstWhere((c) => c.name == 'alerts');
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          title: 'تنبيه',
          fields: alertsDef.fields,
          def: alertsDef,
          docId: 'a1',
          data: const {'titleAr': 'خبر', 'bodyAr': 'تفاصيل الخبر', 'active': true},
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('editor-freshness-stamp')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-copy-whatsapp')), findsOneWidget);

    final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          key: const ValueKey('doc-editor-season-enabled'),
          title: 'موسم',
          fields: seasonsDef.fields,
          def: seasonsDef,
          docId: 's1',
          data: {
            'key': 'st_mary_fast',
            'nameAr': 'نهضة العذراء',
            'nameEn': "St. Mary's Revival",
            'startsAt': CairoTime.at(2027, 8, 7).toUtc(),
            'endsAt': CairoTime.at(2027, 8, 21).toUtc(),
            'active': true,
          },
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final waBtn = find.byKey(const ValueKey('editor-copy-whatsapp'));
    expect(waBtn, findsOneWidget);
    await tester.ensureVisible(waBtn);
    await tester.tap(waBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('wa-sheet-lang-en')));
    await tester.pumpAndSettle();
    final enPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(enPreview, contains("St. Mary's Revival"));
    expect(enPreview, contains('/mass-schedule?lang=en&src=wa'));

    await tester.tap(find.byKey(const Key('wa-sheet-open-btn')));
    await tester.pumpAndSettle();
    expect(launchedUrls, hasLength(1));
    expect(launchedUrls.single, startsWith('https://wa.me/?text='));
    expect(Uri.parse(launchedUrls.single).queryParameters['text'], contains("St. Mary's Revival"));

    // Disabled schedule section hides the WhatsApp control in DocEditor for seasons
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          key: const ValueKey('doc-editor-season-disabled'),
          title: 'موسم',
          fields: seasonsDef.fields,
          def: seasonsDef,
          docId: 's1',
          features: const FeatureSettings(sections: {Sections.schedule: false}),
          data: const {'key': 'st_mary_fast', 'nameAr': 'نهضة العذراء', 'active': true},
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('editor-copy-whatsapp')), findsNothing);
  });

  testWidgets('SeasonProgramPanel disables sp-share-wa-btn when empty, hidden, or busy and opens multi-day share sheet',
      (tester) async {
    final now = CairoTime.at(2027, 8, 7, 10 * 60);
    await tester.binding.setSurfaceSize(const Size(360, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // Empty items -> disabled
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: SingleChildScrollView(
            child: SeasonProgramPanel(
              seasonKey: 'st_mary_fast',
              startsAt: CairoTime.at(2027, 8, 7),
              endsAt: CairoTime.at(2027, 8, 21),
              now: now,
              items: const [],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var shareBtn = tester.widget<OutlinedButton>(find.byKey(const Key('sp-share-wa-btn')));
    expect(shareBtn.onPressed, isNull);

    // Only hidden items -> disabled
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: SingleChildScrollView(
            child: SeasonProgramPanel(
              seasonKey: 'st_mary_fast',
              startsAt: CairoTime.at(2027, 8, 7),
              endsAt: CairoTime.at(2027, 8, 21),
              now: now,
              items: [
                SeasonPrayerDraft(uid: 'h1', nameAr: 'مخفي', date: CairoTime.at(2027, 8, 7), visible: false),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    shareBtn = tester.widget<OutlinedButton>(find.byKey(const Key('sp-share-wa-btn')));
    expect(shareBtn.onPressed, isNull);

    // Visible items + busy -> disabled
    final longItems = [
      for (var i = 0; i < 15; i++)
        SeasonPrayerDraft(
          uid: 'r_$i',
          nameAr: 'صلاة نهضة السيدة العذراء مريم — اليوم ${i + 1}',
          date: CairoTime.at(2027, 8, 7 + i),
          start: '18:30',
          end: '21:00',
          placeAr: 'الكنيسة الكبرى بالعصافرة قبلي',
          speakerAr: 'القمص بولا كاهن الكنيسة',
          topicAr: 'تأملات روحية عميقة في فضائل السيدة العذراء وحياة الصلاة والتوبة اليومية',
          order: (i + 1) * 10,
        ),
    ];

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: SingleChildScrollView(
            child: SeasonProgramPanel(
              seasonKey: 'st_mary_fast',
              startsAt: CairoTime.at(2027, 8, 7),
              endsAt: CairoTime.at(2027, 8, 21),
              now: now,
              busy: true,
              items: longItems,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    shareBtn = tester.widget<OutlinedButton>(find.byKey(const Key('sp-share-wa-btn')));
    expect(shareBtn.onPressed, isNull);

    // Visible items + not busy -> enabled, opens sheet with length warning + fallback copy, then narrows to Today
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: SingleChildScrollView(
            child: SeasonProgramPanel(
              seasonKey: 'st_mary_fast',
              startsAt: CairoTime.at(2027, 8, 7),
              endsAt: CairoTime.at(2027, 8, 21),
              now: now,
              items: longItems,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final shareFinder = find.byKey(const Key('sp-share-wa-btn'));
    expect(tester.getSize(shareFinder).height, greaterThanOrEqualTo(48));
    await tester.tap(shareFinder);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-length-warning')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('wa-sheet-open-btn'))).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(find.byKey(const Key('wa-sheet-copy-btn'))).height, greaterThanOrEqualTo(48));

    // Tapping Open in WhatsApp while over limit falls back to clipboard copy instead of truncating
    final openBtn = find.byKey(const Key('wa-sheet-open-btn'));
    await tester.ensureVisible(openBtn);
    await tester.tap(openBtn);
    await tester.pump();
    expect(launchedUrls, isEmpty);
    expect(copiedClipboard, contains('اليوم 15'));

    // Narrowing to Today clears the warning and launches wa.me directly
    final todayChip = find.byKey(const Key('wa-sheet-scope-1'));
    await tester.ensureVisible(todayChip);
    await tester.tap(todayChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wa-sheet-length-warning')), findsNothing);

    await tester.ensureVisible(openBtn);
    await tester.tap(openBtn);
    await tester.pump();
    expect(launchedUrls, hasLength(1));
    expect(Uri.parse(launchedUrls.single).queryParameters['text'], contains('اليوم 1'));
    expect(Uri.parse(launchedUrls.single).queryParameters['text'], isNot(contains('اليوم 2')));
    expect(tester.takeException(), isNull);
  });
}
