import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/push.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('admin_strings.dart Arabic slots', () {
    testWidgets('notification English labels, message languages, and admin account ID have Arabic copy',
        (tester) async {
      late BuildContext arCtx;
      await tester.pumpWidget(
        adminTestApp(
          Builder(builder: (c) {
            arCtx = c;
            return const SizedBox.shrink();
          }),
          locale: const Locale('ar'),
        ),
      );
      expect(arCtx.tr('nm_titleEnLabel'), 'العنوان (إنجليزي)');
      expect(arCtx.tr('nm_bodyEnLabel'), 'نص الإشعار (إنجليزي)');
      expect(arCtx.tr('nm_tplTitleEn'), 'العنوان (إنجليزي)');
      expect(arCtx.tr('nm_tplBodyEn'), 'النص (إنجليزي)');
      expect(arCtx.tr('msgLangAr'), 'العربية');
      expect(arCtx.tr('msgLangEn'), 'الإنجليزية');
      expect(arCtx.tr('adminAccountId'), 'معرّف الحساب');

      late BuildContext enCtx;
      await tester.pumpWidget(
        adminTestApp(
          Builder(builder: (c) {
            enCtx = c;
            return const SizedBox.shrink();
          }),
          locale: const Locale('en'),
        ),
      );
      expect(enCtx.tr('nm_titleEnLabel'), 'Title (English)');
      expect(enCtx.tr('nm_bodyEnLabel'), 'Message (English)');
      expect(enCtx.tr('nm_tplTitleEn'), 'Title (English)');
      expect(enCtx.tr('nm_tplBodyEn'), 'Text (English)');
      expect(enCtx.tr('msgLangAr'), 'Arabic');
      expect(enCtx.tr('msgLangEn'), 'English');
      expect(enCtx.tr('adminAccountId'), 'Account ID');
    });
  });

  group('NotificationsAdminSection._typeEditor englishEnabled gating', () {
    testWidgets('hides English template inputs when englishEnabled is false and preserves stored English values on save',
        (tester) async {
      final existingRow = [
        NotifyType.verse_daily.name,
        '07:30',
        '0',
        'آية اليوم المخصّصة',
        'Custom English Verse Title',
        '{verse}',
        'Custom EN body {verse}',
      ].join('\u001f');

      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {
            'englishEnabled': false,
            'push': true,
            'pushTypes': ['verse_daily', 'announcements'],
            'notifyTypes': [existingRow],
          },
          'settings/notifications': {'schedule': <Map<String, dynamic>>[]},
        },
      );

      await tester.binding.setSurfaceSize(const Size(1000, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: NotificationsAdminSection(repo: repo)),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final tile = find.byKey(const ValueKey('customize-verse_daily'));
      await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      // Arabic template inputs visible; English template inputs hidden.
      expect(find.widgetWithText(TextField, 'العنوان (عربي)'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'النص (عربي)'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'العنوان (إنجليزي)'), findsNothing);
      expect(find.widgetWithText(TextField, 'النص (إنجليزي)'), findsNothing);
      expect(find.text('Title (English)'), findsNothing);
      expect(find.text('Text (English)'), findsNothing);

      // Edit Arabic title and save -> stored English title/body remain intact.
      await tester.enterText(find.widgetWithText(TextField, 'العنوان (عربي)'), 'آية اليوم الجديدة');
      await tester.pump();
      await tester.tap(find.text('حفظ الإعدادات'));
      await tester.pumpAndSettle();

      final savedFeatures = repo.docs['settings/features']!;
      final savedRows = (savedFeatures['notifyTypes'] as List).cast<String>();
      final verseRow = savedRows.firstWhere((r) => r.startsWith('verse_daily\u001f'));
      final parts = verseRow.split('\u001f');
      expect(parts[3], 'آية اليوم الجديدة');
      expect(parts[4], 'Custom English Verse Title');
      expect(parts[6], 'Custom EN body {verse}');
    });

    testWidgets('reveals English template inputs when englishEnabled is false and an English placeholder error exists',
        (tester) async {
      final badRow = [
        NotifyType.verse_daily.name,
        '07:30',
        '0',
        'آية اليوم',
        'Verse {unknown_ph}',
        '{verse}',
        '{verse}',
      ].join('\u001f');

      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {
            'englishEnabled': false,
            'push': true,
            'pushTypes': ['verse_daily'],
            'notifyTypes': [badRow],
          },
          'settings/notifications': {'schedule': <Map<String, dynamic>>[]},
        },
      );

      await tester.binding.setSurfaceSize(const Size(1000, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: NotificationsAdminSection(repo: repo)),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final tile = find.byKey(const ValueKey('customize-verse_daily'));
      await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'العنوان (إنجليزي)'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'النص (إنجليزي)'), findsOneWidget);
      expect(find.textContaining('{unknown_ph}'), findsWidgets);
    });
  });

  group('ContactCategoriesScreen englishEnabled gating', () {
    testWidgets('hides catLabelEn and subEn when englishEnabled is false and preserves labelEn values on save',
        (tester) async {
      final initialCats = ContactSettings([
        const ContactCategory(
          slot: 'c1',
          labelAr: 'حجز مناسبة',
          labelEn: 'Event Booking',
          kind: ContactKinds.booking,
          order: 10,
          subtypes: [ContactSubtype('s1', 'خطوبة', 'Engagement')],
        ),
      ]);
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {'englishEnabled': false},
          'settings/contact': initialCats.toMap(),
        },
      );

      await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('catLabelAr-c1-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('catLabelEn-c1-1')), findsNothing);
      expect(find.byKey(const ValueKey('subAr-c1-s1-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('subEn-c1-s1-1')), findsNothing);

      // Update Arabic category and subtype labels, then save.
      await tester.enterText(find.byKey(const ValueKey('catLabelAr-c1-1')), 'حجز قاعة ومناسبة');
      await tester.enterText(find.byKey(const ValueKey('subAr-c1-s1-1')), 'حفل خطوبة');
      await tester.pump();

      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();

      final saved = ContactSettings.fromMap(repo.docs['settings/contact']);
      expect(saved.categories.single.labelAr, 'حجز قاعة ومناسبة');
      expect(saved.categories.single.labelEn, 'Event Booking');
      expect(saved.categories.single.subtypes.single.labelAr, 'حفل خطوبة');
      expect(saved.categories.single.subtypes.single.labelEn, 'Engagement');
    });
  });

  group('SeasonPresetScreen englishEnabled gating', () {
    testWidgets('hides _pdfLabelEn when englishEnabled is false and preserves attachmentLabelEn during apply',
        (tester) async {
      final now = DateTime.utc(2026, 4, 1, 10);
      final seasonDoc = <String, dynamic>{
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'nameEn': 'Holy Week',
        'startsAt': DateTime.utc(2026, 4, 5),
        'endsAt': DateTime.utc(2026, 4, 12),
        'active': false,
        'attachmentUrl': 'https://example.org/holy-week.pdf',
        'attachmentLabelAr': 'جدول أسبوع الآلام',
        'attachmentLabelEn': 'Holy Week Programme PDF',
      };
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {'englishEnabled': false},
          'seasons/s-holy': Map<String, dynamic>.of(seasonDoc),
        },
        initialCollections: {
          'seasons': [AdminDoc('s-holy', Map<String, dynamic>.of(seasonDoc))],
          'liturgies': const [],
        },
      );

      await tester.binding.setSurfaceSize(const Size(1000, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: SeasonPresetScreen(repo: repo, now: () => now)),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      // Pick the season from the dropdown.
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('presetSeasonItem-s-holy')).last);
      await tester.pumpAndSettle();

      // Uncheck live option (requires URL) and enable PDF option to inspect PDF inputs.
      final liveCheck = find.byKey(const Key('presetOpt-live'));
      if (tester.widget<CheckboxListTile>(liveCheck).value == true) {
        await tester.tap(liveCheck);
        await tester.pumpAndSettle();
      }
      final pdfCheck = find.byKey(const Key('presetOpt-pdf'));
      await tester.scrollUntilVisible(pdfCheck, 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(pdfCheck);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('presetPdfUrl')), findsOneWidget);
      expect(find.byKey(const Key('presetPdfLabelEn')), findsNothing);
      expect(find.text('اسم الملف بالإنجليزي (اختياري)'), findsNothing);

      // Apply preset and confirm dialog.
      final applyBtn = find.byKey(const Key('presetApply'));
      await tester.scrollUntilVisible(applyBtn, 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();

      final savedSeason = repo.docs['seasons/s-holy']!;
      expect(savedSeason['attachmentLabelEn'], 'Holy Week Programme PDF');
    });
  });

  group('MessagesScreen & AdminsScreen localized Arabic/English rendering', () {
    testWidgets('MessagesScreen formats preferredDate, createdAt, deletedAt, and language chips across 320/400/1400 px',
        (tester) async {
      final created = DateTime.utc(2026, 5, 14, 15, 30); // 18:30 Cairo
      final deleted = DateTime.utc(2026, 5, 15, 7, 15); // 10:15 Cairo
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/contact': ContactSettings([
            const ContactCategory(
              slot: 'c1',
              labelAr: 'حجز مناسبة',
              labelEn: 'Event Booking',
              kind: ContactKinds.booking,
              order: 10,
              subtypes: [ContactSubtype('s1', 'خطوبة', 'Engagement')],
            ),
          ]).toMap(),
        },
        initialCollections: {
          'contact_messages': [
            AdminDoc('m1', {
              'name': 'مينا جرجس',
              'category': 'c1',
              'kind': ContactKinds.booking,
              'bookingType': 's1',
              'preferredDate': '2026-06-18',
              'message': 'أود الاستفسار عن حجز القاعة',
              'phone': '01234567890',
              'lang': 'ar',
              'status': 'new',
              'createdAt': created,
            }),
            AdminDoc('m2', {
              'name': 'John Doe',
              'category': 'c1',
              'kind': ContactKinds.general,
              'message': 'English inquiry',
              'lang': 'en',
              'status': 'done',
              'createdAt': created,
              'deletedAt': deleted,
            }),
          ],
        },
      );

      for (final width in [320.0, 400.0, 1400.0]) {
        await tester.binding.setSurfaceSize(Size(width, 900));
        for (final locale in const [Locale('ar'), Locale('en')]) {
          await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: locale));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'MessagesScreen width=$width locale=$locale');

          final isAr = locale.languageCode == 'ar';
          expect(find.text(formatDateTime(created, arabic: isAr)), findsOneWidget);
          expect(find.text('📅 ${formatLooseDate('2026-06-18', arabic: isAr)}'), findsOneWidget);
          expect(find.text(isAr ? 'العربية' : 'Arabic'), findsOneWidget);
          expect(find.text('(ar)'), findsNothing);
          expect(find.text('📅 2026-06-18'), findsNothing);
        }
      }
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Verify trashed message shows localized deletedAt and English language chip.
      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('المحذوفات'));
      await tester.pumpAndSettle();
      expect(find.textContaining(formatDateTime(deleted, arabic: true)), findsOneWidget);
      expect(find.text('الإنجليزية'), findsOneWidget);
      expect(find.text('(en)'), findsNothing);
    });

    testWidgets('AdminsScreen displays localized account ID label in cards and add dialog across 320/400/1400 px',
        (tester) async {
      final repo = TestAdminBackend(
        initialCollections: {
          'admins': [
            AdminDoc('ownerUid123', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
            AdminDoc('k9x2m8p4', {'email': 'editor@church.org', 'role': 'editor', 'active': true}),
          ],
        },
      );

      for (final width in [320.0, 400.0, 1400.0]) {
        await tester.binding.setSurfaceSize(Size(width, 900));
        for (final locale in const [Locale('ar'), Locale('en')]) {
          await tester.pumpWidget(
            adminTestApp(AdminsScreen(repo: repo, selfUid: 'ownerUid123'), locale: locale),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'AdminsScreen width=$width locale=$locale');

          final isAr = locale.languageCode == 'ar';
          final expectedLabel = isAr ? 'معرّف الحساب: k9x2m8p4' : 'Account ID: k9x2m8p4';
          expect(find.widgetWithText(SelectableText, expectedLabel), findsOneWidget);
          expect(find.textContaining('UID:'), findsNothing);
        }
      }
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Open Add Admin dialog in Arabic and verify label + validation.
      await tester.pumpWidget(
        adminTestApp(AdminsScreen(repo: repo, selfUid: 'ownerUid123'), locale: const Locale('ar')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(find.text('معرّف الحساب *'), findsOneWidget);
      expect(find.text('UID *'), findsNothing);

      // Invalid UID fails validation via isValidAdminUid.
      await tester.enterText(find.widgetWithText(TextFormField, 'معرّف الحساب *'), 'bad uid with spaces!');
      await tester.tap(find.text('إضافة'));
      await tester.pumpAndSettle();
      expect(find.text('قيمة غير صحيحة'), findsOneWidget);
    });
  });
}
