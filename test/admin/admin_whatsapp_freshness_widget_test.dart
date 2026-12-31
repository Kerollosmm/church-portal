import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_whatsapp.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart' show registerAdminStrings;
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/season_program_panel.dart';
import 'package:church_portal/ui/admin/whatsapp_share_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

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
      return true;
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
    debugAdminWhatsAppIsWeb = null;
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
    // Confirmation renders visibly inside admin-wa-share-sheet (not behind it in a parent SnackBar).
    expect(
      find.descendant(
        of: find.byKey(const Key('admin-wa-share-sheet')),
        matching: find.byKey(const Key('wa-sheet-feedback')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('wa-sheet-feedback')),
        matching: find.text('تم نسخ رسالة الواتساب'),
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('CollectionListScreen shows WhatsApp share for seasons when schedule enabled and hides when disabled',
      (tester) async {
    final nowUtc = CairoTime.at(2027, 8, 7, 10 * 60).toUtc();
    final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
    final seasonDoc = AdminDoc('s1', {
      'key': 'st_mary_fast',
      'nameAr': 'نهضة السيدة العذراء',
      'nameEn': "St. Mary's Revival",
      'summaryAr': 'برنامج النهضة السنوية',
      'startsAt': CairoTime.at(2027, 8, 7).toUtc(),
      'endsAt': CairoTime.at(2027, 8, 21).toUtc(),
      'speakerAr': 'القمص بولا',
      'topicAr': 'حياة الصلاة',
      'active': true,
    });
    final emptySeasonDoc = AdminDoc('s_empty', {
      'key': 'apostles_fast',
      'nameAr': 'صوم الرسل',
      'startsAt': CairoTime.at(2027, 6, 1).toUtc(),
      'endsAt': CairoTime.at(2027, 7, 12).toUtc(),
      'active': true,
    });
    final linkedLiturgies = [
      AdminDoc('l_today', {
        'seasonKey': 'st_mary_fast',
        'nameAr': 'قداس اليوم الأول',
        'date': CairoTime.at(2027, 8, 7).toUtc(),
        'start': '07:00',
        'end': '09:00',
        'placeAr': 'الكنيسة الكبرى',
        'order': 10,
      }),
      AdminDoc('l_later', {
        'seasonKey': 'st_mary_fast',
        'nameAr': 'عشية اليوم الرابع',
        'date': CairoTime.at(2027, 8, 10).toUtc(),
        'start': '18:30',
        'end': '20:30',
        'order': 20,
      }),
      AdminDoc('l_deleted', {
        'seasonKey': 'st_mary_fast',
        'nameAr': 'قداس محذوف',
        'date': CairoTime.at(2027, 8, 7).toUtc(),
        'start': '08:00',
        'deletedAt': CairoTime.at(2027, 8, 1).toUtc(),
        'order': 5,
      }),
      AdminDoc('l_other', {
        'seasonKey': 'other_season',
        'nameAr': 'قداس موسم آخر',
        'date': CairoTime.at(2027, 8, 7).toUtc(),
        'start': '08:00',
        'order': 1,
      }),
    ];

    final enabledRepo = TestAdminBackend(
      initialCollections: {
        'seasons': [seasonDoc, emptySeasonDoc],
        'liturgies': linkedLiturgies,
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: enabledRepo, def: seasonsDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    final shareBtn = find.byKey(const ValueKey('copy-wa-s1'));
    expect(shareBtn, findsOneWidget);
    await tester.ensureVisible(shareBtn);
    await tester.tap(shareBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-all')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-1')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-3')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-7')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsNothing);

    final preview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(preview, contains('نهضة السيدة العذراء'));
    expect(preview, contains('برنامج النهضة السنوية'));
    expect(preview, contains('المتكلم: القمص بولا'));
    expect(preview, contains('الموضوع: حياة الصلاة'));
    expect(preview, contains('قداس اليوم الأول'));
    expect(preview, contains('عشية اليوم الرابع'));
    expect(preview, isNot(contains('قداس محذوف')));
    expect(preview, isNot(contains('قداس موسم آخر')));
    expect(preview, contains('/mass-schedule?src=wa'));

    await tester.tap(find.byKey(const Key('wa-sheet-scope-1')));
    await tester.pumpAndSettle();
    final todayPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(todayPreview, contains('قداس اليوم الأول'));
    expect(todayPreview, isNot(contains('عشية اليوم الرابع')));

    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    // Season with no linked prayers opens gracefully with header, link, and empty-window notice
    final emptyShareBtn = find.byKey(const ValueKey('copy-wa-s_empty'));
    await tester.ensureVisible(emptyShareBtn);
    await tester.tap(emptyShareBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsOneWidget);
    final emptyPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(emptyPreview, contains('صوم الرسل'));
    expect(emptyPreview, contains('/mass-schedule?src=wa'));

    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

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
        CollectionListScreen(repo: disabledRepo, def: seasonsDef, now: () => nowUtc),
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

    final nowUtc = CairoTime.at(2027, 8, 7, 10 * 60).toUtc();
    final linkedServices = [
      AdminDoc('l_today', {
        'seasonKey': 'st_mary_fast',
        'nameAr': 'قداس اليوم الأول',
        'date': CairoTime.at(2027, 8, 7).toUtc(),
        'start': '07:00',
        'end': '09:00',
        'order': 10,
      }),
      AdminDoc('l_later', {
        'seasonKey': 'st_mary_fast',
        'nameAr': 'عشية اليوم الرابع',
        'date': CairoTime.at(2027, 8, 10).toUtc(),
        'start': '18:30',
        'end': '20:30',
        'order': 20,
      }),
      AdminDoc('l_deleted', {
        'seasonKey': 'st_mary_fast',
        'nameAr': 'قداس محذوف',
        'date': CairoTime.at(2027, 8, 7).toUtc(),
        'start': '08:00',
        'deletedAt': CairoTime.at(2027, 8, 1).toUtc(),
        'order': 5,
      }),
    ];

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
          now: () => nowUtc,
          linkedServices: linkedServices,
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
    expect(find.byKey(const Key('wa-sheet-scope-all')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-1')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-3')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-scope-7')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsNothing);

    final arPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(arPreview, contains('نهضة العذراء'));
    expect(arPreview, contains('قداس اليوم الأول'));
    expect(arPreview, contains('عشية اليوم الرابع'));
    expect(arPreview, isNot(contains('قداس محذوف')));

    await tester.tap(find.byKey(const Key('wa-sheet-scope-1')));
    await tester.pumpAndSettle();
    final todayPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(todayPreview, contains('قداس اليوم الأول'));
    expect(todayPreview, isNot(contains('عشية اليوم الرابع')));

    await tester.tap(find.byKey(const Key('wa-sheet-lang-en')));
    await tester.pumpAndSettle();
    final enPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(enPreview, contains("St. Mary's Revival"));
    expect(enPreview, contains('قداس اليوم الأول'));
    expect(enPreview, contains('/mass-schedule?lang=en&src=wa'));

    await tester.tap(find.byKey(const Key('wa-sheet-open-btn')));
    await tester.pumpAndSettle();
    expect(launchedUrls, hasLength(1));
    expect(launchedUrls.single, startsWith('https://wa.me/?text='));
    expect(Uri.parse(launchedUrls.single).queryParameters['text'], contains("St. Mary's Revival"));

    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    // Season with no linked prayers falls back gracefully with header, link, and empty-window notice
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          key: const ValueKey('doc-editor-season-empty'),
          title: 'موسم',
          fields: seasonsDef.fields,
          def: seasonsDef,
          docId: 's_empty',
          now: () => nowUtc,
          data: {
            'key': 'apostles_fast',
            'nameAr': 'صوم الرسل',
            'startsAt': CairoTime.at(2027, 6, 1).toUtc(),
            'endsAt': CairoTime.at(2027, 7, 12).toUtc(),
            'active': true,
          },
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final emptyWaBtn = find.byKey(const ValueKey('editor-copy-whatsapp'));
    await tester.ensureVisible(emptyWaBtn);
    await tester.tap(emptyWaBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsOneWidget);
    final emptyPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(emptyPreview, contains('صوم الرسل'));
    expect(emptyPreview, contains('/mass-schedule?src=wa'));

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
              endsAt: CairoTime.at(2027, 8, 22),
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
              endsAt: CairoTime.at(2027, 8, 22),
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
              endsAt: CairoTime.at(2027, 8, 22),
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
              endsAt: CairoTime.at(2027, 8, 22),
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

  testWidgets('AdminWhatsAppShareSheet renders in-sheet launch-blocked and clipboard-failure selectable fallbacks',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var failClipboard = false;
    var clipboardAttempts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardAttempts++;
          if (failClipboard) {
            throw PlatformException(code: 'CLIPBOARD_DENIED', message: 'denied');
          }
          copiedClipboard = (call.arguments as Map)['text'] as String?;
          return null;
        }
        return null;
      },
    );

    debugLaunchAdminWhatsAppUrl = (url) async {
      launchedUrls.add(url);
      return false;
    };

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                key: const Key('open-sheet-btn'),
                onPressed: () => showAdminWhatsAppShareSheet(
                  ctx,
                  features: FeatureSettings.defaults,
                  item: const AdminShareItem(
                    collection: 'alerts',
                    data: {'titleAr': 'خبر عاجل', 'bodyAr': 'موعد القداس الجديد', 'active': true},
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-sheet-btn')));
    await tester.pumpAndSettle();

    // Blocked launch -> auto-copies to clipboard and renders inline feedback inside sheet
    await tester.tap(find.byKey(const Key('wa-sheet-open-btn')));
    await tester.pumpAndSettle();

    expect(launchedUrls, hasLength(1));
    expect(copiedClipboard, contains('خبر عاجل'));
    expect(
      find.descendant(
        of: find.byKey(const Key('admin-wa-share-sheet')),
        matching: find.byKey(const Key('wa-sheet-feedback')),
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);

    // Editing text clears the inline feedback
    await tester.enterText(find.byKey(const Key('wa-sheet-preview')), 'خبر عاجل معدل');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wa-sheet-feedback')), findsNothing);

    // Blocked launch + clipboard failure -> renders selectable manual-copy fallback inside sheet
    failClipboard = true;
    await tester.tap(find.byKey(const Key('wa-sheet-open-btn')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const Key('admin-wa-share-sheet')),
        matching: find.byKey(const Key('wa-sheet-manual-copy-text')),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<SelectableText>(find.byKey(const Key('wa-sheet-manual-copy-text'))).data,
      'خبر عاجل معدل',
    );
    expect(find.byType(SnackBar), findsNothing);

    // Direct Copy failure -> attempts clipboard write and renders selectable manual-copy fallback inside sheet
    clipboardAttempts = 0;
    await tester.tap(find.byKey(const Key('wa-sheet-copy-btn')));
    await tester.pumpAndSettle();
    expect(clipboardAttempts, 1);
    expect(find.byKey(const Key('wa-sheet-manual-copy-text')), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('AdminWhatsAppShareSheet provides web clipboard and manual-copy fallback even when launch returns true',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    debugAdminWhatsAppIsWeb = true;
    var failClipboard = false;
    var clipboardAttempts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardAttempts++;
          if (failClipboard) {
            throw PlatformException(code: 'CLIPBOARD_DENIED', message: 'denied');
          }
          copiedClipboard = (call.arguments as Map)['text'] as String?;
          return null;
        }
        return null;
      },
    );

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                key: const Key('open-sheet-btn'),
                onPressed: () => showAdminWhatsAppShareSheet(
                  ctx,
                  features: FeatureSettings.defaults,
                  item: const AdminShareItem(
                    collection: 'alerts',
                    data: {'titleAr': 'خبر ويب', 'bodyAr': 'تفاصيل الخبر', 'active': true},
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-sheet-btn')));
    await tester.pumpAndSettle();

    // On web, launcher returns true (cannot detect blocked popup) -> still copies and shows inline notice
    await tester.tap(find.byKey(const Key('wa-sheet-open-btn')));
    await tester.pumpAndSettle();

    expect(launchedUrls, hasLength(1));
    expect(clipboardAttempts, 1);
    expect(copiedClipboard, contains('خبر ويب'));
    expect(
      find.descendant(
        of: find.byKey(const Key('admin-wa-share-sheet')),
        matching: find.byKey(const Key('wa-sheet-feedback')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('wa-sheet-manual-copy-text')), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    // On web when clipboard is denied -> shows inline manual-copy SelectableText fallback
    failClipboard = true;
    clipboardAttempts = 0;
    await tester.tap(find.byKey(const Key('wa-sheet-open-btn')));
    await tester.pumpAndSettle();

    expect(clipboardAttempts, 1);
    expect(
      find.descendant(
        of: find.byKey(const Key('admin-wa-share-sheet')),
        matching: find.byKey(const Key('wa-sheet-manual-copy-text')),
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('AdminWhatsAppShareSheet hides English chip when englishEnabled is false and guards manual edits',
      (tester) async {
    final now = CairoTime.at(2027, 8, 7, 10 * 60);
    final items = [
      SeasonPrayerDraft(uid: 'd1', nameAr: 'قداس اليوم الأول', date: CairoTime.at(2027, 8, 7), start: '08:00'),
      SeasonPrayerDraft(uid: 'd2', nameAr: 'قداس اليوم الثاني', date: CairoTime.at(2027, 8, 8), start: '08:00'),
    ];

    // 1. englishEnabled == false hides wa-sheet-lang-en and locks preview to Arabic RTL
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('en'),
        Scaffold(
          body: AdminWhatsAppShareSheet(
            features: FeatureSettings.defaults.copyWith(englishEnabled: false),
            initialArabic: false,
            item: const AdminShareItem(
              collection: 'alerts',
              data: {'titleAr': 'تنبيه عربي', 'titleEn': 'English Alert', 'active': true},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('wa-sheet-lang-en')), findsNothing);
    final previewField = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview')));
    expect(previewField.textDirection, TextDirection.rtl);
    expect(previewField.controller!.text, contains('تنبيه عربي'));

    // 2. Manual edits trigger inline overwrite confirmation on language & scope switch
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(
          body: AdminWhatsAppShareSheet(
            features: FeatureSettings.defaults.copyWith(englishEnabled: true),
            seasonHeader: SeasonWhatsAppHeader(
              nameAr: 'نهضة العذراء',
              nameEn: "St. Mary's Revival",
              startsAt: CairoTime.at(2027, 8, 7),
              endsAt: CairoTime.at(2027, 8, 21),
            ),
            seasonItems: items,
            now: now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Edit preview text manually
    await tester.enterText(find.byKey(const Key('wa-sheet-preview')), 'تعديل يدوي خاص بالخادم');
    await tester.pumpAndSettle();

    // Tapping English chip must NOT erase manual edits immediately
    await tester.tap(find.byKey(const Key('wa-sheet-lang-en')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wa-sheet-overwrite-confirm')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text,
      'تعديل يدوي خاص بالخادم',
    );

    // Cancel keeps manual edits
    await tester.tap(find.byKey(const Key('wa-sheet-overwrite-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wa-sheet-overwrite-confirm')), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text,
      'تعديل يدوي خاص بالخادم',
    );

    // Tapping Today scope chip shows inline confirmation; confirming replaces edits
    await tester.tap(find.byKey(const Key('wa-sheet-scope-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wa-sheet-overwrite-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('wa-sheet-overwrite-apply')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('wa-sheet-overwrite-confirm')), findsNothing);
    final updated = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(updated, contains('قداس اليوم الأول'));
    expect(updated, isNot(contains('قداس اليوم الثاني')));
  });

  testWidgets('DocEditor and CollectionList pass unsaved, hidden/inactive, and Cairo-expired warnings and enforce busy lock',
      (tester) async {
    final nowCairo = CairoTime.at(2026, 12, 20, 12 * 60);
    final expiredEnd = CairoTime.at(2026, 12, 19, 10 * 60).toUtc();
    final alertsDef = adminCollections.firstWhere((c) => c.name == 'alerts');

    // 1. CollectionList: hidden/inactive + expired alert passes non-blocking warnings
    final repo = TestAdminBackend(
      initialCollections: {
        'alerts': [
          AdminDoc('a_warn', {
            'titleAr': 'تنبيه منتهي ومخفي',
            'bodyAr': 'تفاصيل قديمة',
            'active': false,
            'endsAt': expiredEnd,
          }),
        ],
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(
          repo: repo,
          def: alertsDef,
          now: () => nowCairo.toUtc(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final colWaBtn = find.byKey(const ValueKey('copy-wa-a_warn'));
    expect(tester.getSize(colWaBtn).height, greaterThanOrEqualTo(48));
    expect(find.descendant(of: colWaBtn, matching: find.text('مشاركة على واتساب')), findsOneWidget);
    await tester.ensureVisible(colWaBtn);
    await tester.tap(colWaBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('wa-sheet-warnings')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-sheet-warning-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-sheet-warning-1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    // 2. DocEditor: unsaved + inactive + expired alert warnings, plus disabled while saving (actionLocked)
    final saveCompleter = Completer<void>();
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          title: 'تنبيه',
          fields: alertsDef.fields,
          def: alertsDef,
          docId: 'a_warn',
          now: () => nowCairo.toUtc(),
          data: {
            'titleAr': 'تنبيه منتهي',
            'bodyAr': 'نص',
            'active': false,
            'endsAt': expiredEnd,
          },
          onSave: (_) => saveCompleter.future,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Make editor dirty (unsaved)
    final titleField = find.byKey(const ValueKey('field-titleAr'));
    await tester.enterText(titleField, 'تنبيه معدل غير محفوظ');
    await tester.pumpAndSettle();

    final editorWaBtn = find.byKey(const Key('editor-copy-whatsapp'));
    await tester.ensureVisible(editorWaBtn);
    await tester.tap(editorWaBtn);
    await tester.pumpAndSettle();

    // Should have 3 warnings: unsaved, hidden/inactive, expired
    expect(find.byKey(const ValueKey('wa-sheet-warning-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-sheet-warning-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-sheet-warning-2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    // Trigger save (in-flight) -> editor-copy-whatsapp must be disabled while actionLocked
    final saveBtn = find.byKey(const ValueKey('unsaved-bar-save'));
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pump();

    final waTextBtn = tester.widget<TextButton>(
      find.descendant(of: editorWaBtn, matching: find.byType(TextButton)),
    );
    expect(waTextBtn.onPressed, isNull);

    saveCompleter.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('DocEditor warns that a new unedited document has never been saved when sharing on WhatsApp',
      (tester) async {
    final liturgiesDef = adminCollections.firstWhere((c) => c.name == 'liturgies');

    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          title: 'قداس جديد',
          fields: liturgiesDef.fields,
          def: liturgiesDef,
          newDefaults: liturgiesDef.newDefaults,
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editorWaBtn = find.byKey(const Key('editor-copy-whatsapp'));
    expect(editorWaBtn, findsOneWidget);
    await tester.ensureVisible(editorWaBtn);
    await tester.tap(editorWaBtn);
    await tester.pumpAndSettle();

    // Even before any edits (_dirty == false), !_persisted must emit the unsaved warning
    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-sheet-warning-0')), findsOneWidget);
  });

  testWidgets('NotificationsAdmin opens AdminWhatsAppShareSheet for scheduled push with warnings', (tester) async {
    final row = ScheduledNotification(
      id: 'p1',
      atUtc: DateTime.utc(2026, 1, 1, 8, 0), // expired (>24h ago)
      targets: 'all',
      titleAr: 'إشعار قداس خاص',
      titleEn: 'Special Liturgy Notice',
      bodyAr: 'تفاصيل القداس الخاص غداً',
      bodyEn: 'Special liturgy details tomorrow',
      link: '/mass-schedule',
    );
    final repo = TestAdminBackend(
      initialDocs: {
        'settings/features': {
          'englishEnabled': true,
          'sections': {Sections.schedule: false},
        },
        'settings/notifications': {
          'enabled': true,
          'schedule': [row.toRow()],
          'status': {
            'p1': {'state': 'error'},
          },
        },
      },
    );

    await tester.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        Scaffold(body: NotificationsAdminSection(repo: repo, role: 'owner')),
      ),
    );
    await tester.pumpAndSettle();

    final shareBtn = find.byKey(const ValueKey('copy-wa-p1'));
    expect(shareBtn, findsOneWidget);
    expect(tester.getSize(shareBtn).height, greaterThanOrEqualTo(48));
    await tester.ensureVisible(shareBtn);
    await tester.tap(shareBtn);
    await tester.pumpAndSettle();

    // Opens AdminWhatsAppShareSheet instead of raw clipboard copy
    expect(copiedClipboard, isNull);
    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    // Warnings for failed push + disabled target route
    expect(find.byKey(const ValueKey('wa-sheet-warning-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-sheet-warning-1')), findsOneWidget);

    final arPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(arPreview, contains('إشعار قداس خاص'));

    await tester.tap(find.byKey(const Key('wa-sheet-lang-en')));
    await tester.pumpAndSettle();
    final enPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(enPreview, contains('Special Liturgy Notice'));
  });

  testWidgets(
      'CollectionListScreen season WhatsApp share surfaces liturgy read error with retry instead of empty sheet',
      (tester) async {
    final nowUtc = CairoTime.at(2027, 8, 7, 10 * 60).toUtc();
    final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
    final repo = _FlakyLiturgiesBackend(
      initialCollections: {
        'seasons': [_sampleSeasonDoc()],
        'liturgies': [_sampleSeasonLiturgy()],
      },
      liturgiesRead: () => Future.error(Exception('network-down')),
    );

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: repo, def: seasonsDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('copy-wa-s1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsNothing);
    expect(find.byKey(const Key('season-wa-load-error')), findsOneWidget);
    expect(find.textContaining('تعذّر تحميل البيانات'), findsOneWidget);

    repo.liturgiesRead = null;
    final retryAction = find.byType(SnackBarAction);
    expect(retryAction, findsOneWidget);
    await tester.tap(retryAction);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsOneWidget);
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsNothing);
    final preview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(preview, contains('قداس اليوم الأول'));
  });

  testWidgets(
      'CollectionListScreen season WhatsApp share surfaces liturgy read timeout with retry instead of empty sheet',
      (tester) async {
    final nowUtc = CairoTime.at(2027, 8, 7, 10 * 60).toUtc();
    final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
    final stuck = Completer<List<AdminDoc>>();
    final repo = _FlakyLiturgiesBackend(
      initialCollections: {
        'seasons': [_sampleSeasonDoc()],
        'liturgies': [_sampleSeasonLiturgy()],
      },
      liturgiesRead: () => stuck.future,
    );

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: repo, def: seasonsDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('copy-wa-s1')));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin-wa-share-sheet')), findsNothing);
    expect(find.byKey(const Key('season-wa-load-error')), findsOneWidget);
    expect(find.byType(SnackBarAction), findsOneWidget);
  });

  testWidgets('DocEditor hides CopyWhatsAppButton on unpersisted page/category drafts and shows it after save',
      (tester) async {
    final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
    final catsDef = adminCollections.firstWhere((c) => c.name == 'categories');
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          key: const ValueKey('new-page-editor'),
          title: 'صفحة جديدة',
          fields: pagesDef.fields,
          def: pagesDef,
          newDefaults: pagesDef.newDefaults,
          popOnSave: false,
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'برنامج أسبوع الآلام');
    await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
    await tester.tap(find.byKey(const ValueKey('group-advanced')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('field-slug')), 'holy-week-program');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);

    final saveBtn = find.byKey(const ValueKey('unsaved-bar-save'));
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsOneWidget);

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          key: const ValueKey('new-cat-editor'),
          title: 'قسم جديد',
          fields: catsDef.fields,
          def: catsDef,
          newDefaults: catsDef.newDefaults,
          popOnSave: false,
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'اجتماع الشباب');
    final catAdv = find.byKey(const ValueKey('group-advanced'));
    if (catAdv.evaluate().isNotEmpty) {
      await tester.ensureVisible(catAdv);
      await tester.tap(catAdv);
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const ValueKey('field-slug')), 'youth-meeting');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);
  });

  testWidgets('DocEditor preserves waWarnUnsaved on persisted page title edit and hides share on invalid slug',
      (tester) async {
    final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
    final nowUtc = CairoTime.at(2026, 12, 15, 12 * 60).toUtc();
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          title: 'صفحة مخصصة',
          fields: pagesDef.fields,
          def: pagesDef,
          docId: 'p1',
          now: () => nowUtc,
          data: const {'titleAr': 'نهضة العذراء', 'slug': 'st-mary-revival', 'visible': true},
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'نهضة العذراء المعدلة');
    await tester.pumpAndSettle();

    final waBtn = find.byKey(const Key('editor-copy-whatsapp'));
    expect(waBtn, findsOneWidget);
    await tester.ensureVisible(waBtn);
    await tester.tap(waBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('wa-sheet-warning-0')), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('wa-sheet-copy-btn'))).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
    await tester.tap(find.byKey(const ValueKey('group-advanced')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('field-slug')), 'INVALID SLUG');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);
  });

  testWidgets('CollectionListScreen hides CopyWhatsAppButton on scheduled, expired, invalid-slug pages and empty categories',
      (tester) async {
    final nowUtc = CairoTime.at(2026, 12, 15, 12 * 60).toUtc();
    final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
    final catsDef = adminCollections.firstWhere((c) => c.name == 'categories');
    await tester.binding.setSurfaceSize(const Size(1280, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final pagesRepo = TestAdminBackend(
      initialCollections: {
        'pages': [
          AdminDoc('p_live', {
            'titleAr': 'صفحة مباشرة',
            'slug': 'live-page',
            'visible': true,
            'startsAt': CairoTime.at(2026, 12, 10).toUtc(),
            'endsAt': CairoTime.at(2026, 12, 20).toUtc(),
          }),
          AdminDoc('p_sched', {
            'titleAr': 'صفحة مجدولة',
            'slug': 'future-page',
            'visible': true,
            'startsAt': CairoTime.at(2026, 12, 25).toUtc(),
          }),
          AdminDoc('p_exp', {
            'titleAr': 'صفحة منتهية',
            'slug': 'expired-page',
            'visible': true,
            'endsAt': CairoTime.at(2026, 12, 10).toUtc(),
          }),
          const AdminDoc('p_bad', {'titleAr': 'رابط غير صالح', 'slug': 'Bad Slug', 'visible': true}),
        ],
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: pagesRepo, def: pagesDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('copy-wa-p_live')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-wa-p_sched')), findsNothing);
    expect(find.byKey(const ValueKey('copy-wa-p_exp')), findsNothing);
    expect(find.byKey(const ValueKey('copy-wa-p_bad')), findsNothing);

    final catsRepo = TestAdminBackend(
      initialCollections: {
        'categories': [
          const AdminDoc('c_live', {'nameAr': 'قسم به محتوى', 'slug': 'active-section', 'visible': true}),
          const AdminDoc('c_empty', {'nameAr': 'قسم فارغ', 'slug': 'empty-section', 'visible': true}),
          const AdminDoc('c_bad', {'nameAr': 'قسم برابط خاطئ', 'slug': 'Bad Section', 'visible': true}),
        ],
        'entries': [
          const AdminDoc('e1', {'categoryId': 'c_live', 'titleAr': 'عنصر ظاهر', 'visible': true}),
          const AdminDoc('e2', {'categoryId': 'c_bad', 'titleAr': 'عنصر آخر', 'visible': true}),
        ],
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: catsRepo, def: catsDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('copy-wa-c_live')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-wa-c_empty')), findsNothing);
    expect(find.byKey(const ValueKey('copy-wa-c_bad')), findsNothing);
  });

  testWidgets('AdminWhatsAppShareSheet renders new Arabic/English warnings and disables actions when blockSharing is true',
      (tester) async {
    registerAdminStrings();
    final nowCairo = CairoTime.at(2026, 12, 15, 12 * 60);
    final futureStart = CairoTime.at(2026, 12, 20, 8 * 60).toUtc();

    Future<void> pumpSheet({required Locale locale, required bool blockSharing, required bool emptyCategory}) async {
      await tester.pumpWidget(
        adminTestApp(
          locale: locale,
          Scaffold(
            body: Builder(
              builder: (ctx) {
                final warnings = emptyCategory
                    ? adminDocShareWarnings(ctx, (
                        collection: 'categories',
                        data: const {'nameAr': 'قسم فارغ', 'slug': 'empty-sec', 'visible': true},
                        features: FeatureSettings.defaults,
                        nowCairo: nowCairo,
                        unsaved: false,
                        isHiddenOverride: null,
                        categoryHasContent: false,
                      ))
                    : adminDocShareWarnings(ctx, (
                        collection: 'pages',
                        data: {'titleAr': 'صفحة مجدولة', 'slug': 'Bad Slug', 'visible': true, 'startsAt': futureStart},
                        features: FeatureSettings.defaults,
                        nowCairo: nowCairo,
                        unsaved: false,
                        isHiddenOverride: null,
                        categoryHasContent: null,
                      ));
                return AdminWhatsAppShareSheet(
                  features: FeatureSettings.defaults,
                  item: const AdminShareItem(collection: 'alerts', data: {'titleAr': 'معاينة', 'active': true}),
                  options: AdminWhatsAppShareOptions(warnings: warnings, blockSharing: blockSharing),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpSheet(locale: const Locale('ar'), blockSharing: true, emptyCategory: false);
    expect(find.textContaining('رابط الصفحة أو القسم غير صالح'), findsOneWidget);
    expect(find.textContaining('مجدولة لموعد لاحق'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('wa-sheet-copy-btn'))).onPressed, isNull);
    expect(tester.widget<FilledButton>(find.byKey(const Key('wa-sheet-open-btn'))).onPressed, isNull);

    await pumpSheet(locale: const Locale('en'), blockSharing: false, emptyCategory: true);
    expect(find.textContaining('currently empty with no visible items'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('wa-sheet-copy-btn'))).onPressed, isNotNull);
    expect(tester.widget<FilledButton>(find.byKey(const Key('wa-sheet-open-btn'))).onPressed, isNotNull);
  });

  testWidgets('DocEditor refreshes page CopyWhatsAppButton when startsAt and endsAt boundaries pass', (tester) async {
    final pagesDef = adminCollections.firstWhere((c) => c.name == 'pages');
    var nowCairo = CairoTime.at(2026, 12, 15, 12 * 60);
    final startsAt = nowCairo.add(const Duration(minutes: 1)).toUtc();
    final endsAt = nowCairo.add(const Duration(minutes: 2)).toUtc();

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          title: 'تعديل صفحة',
          fields: pagesDef.fields,
          def: pagesDef,
          docId: 'p_timer',
          data: {
            'titleAr': 'صفحة مجدولة',
            'slug': 'timed-page',
            'visible': true,
            'startsAt': startsAt,
            'endsAt': endsAt,
          },
          features: FeatureSettings.defaults,
          now: () => nowCairo,
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);

    nowCairo = nowCairo.add(const Duration(minutes: 1, seconds: 2));
    await tester.pump(const Duration(minutes: 1, seconds: 2));
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsOneWidget);

    nowCairo = nowCairo.add(const Duration(minutes: 1, seconds: 2));
    await tester.pump(const Duration(minutes: 1, seconds: 2));
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);
  });

  testWidgets('CollectionListScreen keeps category CopyWhatsAppButton when child snapshot is capped', (tester) async {
    final nowUtc = CairoTime.at(2026, 12, 15, 12 * 60).toUtc();
    final catsDef = adminCollections.firstWhere((c) => c.name == 'categories');
    await tester.binding.setSurfaceSize(const Size(1280, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final cappedRepo = TestAdminBackend(
      initialCollections: {
        'categories': const [
          AdminDoc('c_uncertain', {'nameAr': 'قسم خارج النافذة', 'slug': 'window-sec', 'visible': true}),
        ],
        'pages': [
          for (var i = 0; i < 200; i++)
            AdminDoc('p_$i', {'titleAr': 'صفحة $i', 'slug': 'page-$i', 'visible': true, 'placement': 'nav'}),
        ],
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: cappedRepo, def: catsDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('collection-load-more')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-wa-c_uncertain')), findsOneWidget);
  });

  testWidgets('DocEditor gates category CopyWhatsAppButton on categoryHasContentById from CollectionListScreen',
      (tester) async {
    final nowUtc = CairoTime.at(2026, 12, 15, 12 * 60).toUtc();
    final catsDef = adminCollections.firstWhere((c) => c.name == 'categories');
    await tester.binding.setSurfaceSize(const Size(1280, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final catsRepo = TestAdminBackend(
      initialCollections: const {
        'categories': [
          AdminDoc('c_live', {'nameAr': 'قسم عامر', 'slug': 'live-sec', 'visible': true}),
          AdminDoc('c_empty', {'nameAr': 'قسم خالي', 'slug': 'empty-sec', 'visible': true}),
        ],
        'entries': [
          AdminDoc('e1', {'categoryId': 'c_live', 'titleAr': 'عنصر', 'visible': true}),
        ],
      },
    );
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: catsRepo, def: catsDef, now: () => nowUtc),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('قسم خالي'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsNothing);

    Navigator.of(tester.element(find.byType(DocEditor))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('قسم عامر'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-copy-whatsapp')), findsOneWidget);
  });

  testWidgets('CollectionListScreen seasons WhatsApp share anchors non-UTC now on Cairo calendar day',
      (tester) async {
    final est = tz.Location(
      'America/Fixed_EST',
      [tz.minTime],
      [0],
      [const tz.TimeZone(Duration(hours: -5), isDst: false, abbreviation: 'EST')],
    );
    // 2027-01-06 17:30 EST (isUtc == false) == 2027-01-07 00:30 Africa/Cairo (EET).
    final nonUtcAcrossCairoMidnight = tz.TZDateTime(est, 2027, 1, 6, 17, 30);
    final seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
    await tester.binding.setSurfaceSize(const Size(1280, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(
          repo: _nativityRolloverRepo(),
          def: seasonsDef,
          now: () => nonUtcAcrossCairoMidnight,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final shareBtn = find.byKey(const ValueKey('copy-wa-s_nativity'));
    await tester.ensureVisible(shareBtn);
    await tester.tap(shareBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('wa-sheet-scope-1')));
    await tester.pumpAndSettle();
    final todayPreview = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
    expect(todayPreview, allOf(contains('قداس عيد الميلاد'), isNot(contains('قداس برمون الميلاد'))));
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsNothing);

    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    final oldOnlyBtn = find.byKey(const ValueKey('copy-wa-s_paramoun_only'));
    await tester.ensureVisible(oldOnlyBtn);
    await tester.tap(oldOnlyBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('wa-sheet-scope-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wa-sheet-empty-window')), findsOneWidget);
  });
}

AdminDoc _sampleSeasonDoc() => AdminDoc('s1', {
      'key': 'st_mary_fast',
      'nameAr': 'نهضة السيدة العذراء',
      'startsAt': CairoTime.at(2027, 8, 7).toUtc(),
      'endsAt': CairoTime.at(2027, 8, 21).toUtc(),
      'active': true,
    });

AdminDoc _sampleSeasonLiturgy() => AdminDoc('l_today', {
      'seasonKey': 'st_mary_fast',
      'nameAr': 'قداس اليوم الأول',
      'date': CairoTime.at(2027, 8, 7).toUtc(),
      'start': '07:00',
      'end': '09:00',
      'order': 10,
    });

TestAdminBackend _nativityRolloverRepo() => TestAdminBackend(
      initialCollections: {
        'seasons': [
          AdminDoc('s_nativity', {
            'key': 'nativity_2027',
            'nameAr': 'عيد الميلاد المجيد',
            'startsAt': CairoTime.at(2027, 1, 6).toUtc(),
            'endsAt': CairoTime.at(2027, 1, 9).toUtc(),
            'active': true,
          }),
          AdminDoc('s_paramoun_only', {
            'key': 'paramoun_only',
            'nameAr': 'برمون فقط',
            'startsAt': CairoTime.at(2027, 1, 6).toUtc(),
            'endsAt': CairoTime.at(2027, 1, 9).toUtc(),
            'active': true,
          }),
        ],
        'liturgies': [
          AdminDoc('l_jan6', {
            'seasonKey': 'nativity_2027',
            'nameAr': 'قداس برمون الميلاد',
            'date': CairoTime.at(2027, 1, 6).toUtc(),
            'start': '07:00',
            'order': 1,
          }),
          AdminDoc('l_jan7', {
            'seasonKey': 'nativity_2027',
            'nameAr': 'قداس عيد الميلاد',
            'date': CairoTime.at(2027, 1, 7).toUtc(),
            'start': '08:00',
            'order': 2,
          }),
          AdminDoc('l_old_only', {
            'seasonKey': 'paramoun_only',
            'nameAr': 'قداس الأمس فقط',
            'date': CairoTime.at(2027, 1, 6).toUtc(),
            'start': '07:00',
            'order': 1,
          }),
        ],
      },
    );

class _FlakyLiturgiesBackend extends TestAdminBackend {
  Future<List<AdminDoc>> Function()? liturgiesRead;

  _FlakyLiturgiesBackend({
    super.initialCollections,
    this.liturgiesRead,
  });

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) {
    if (collection == 'liturgies' && liturgiesRead != null) {
      return liturgiesRead!();
    }
    return super.getActiveOnce(collection);
  }
}
