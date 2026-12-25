import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/push.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

const _viewportLocales = <(double, Locale)>[
  (320.0, Locale('ar')),
  (320.0, Locale('en')),
  (400.0, Locale('ar')),
  (400.0, Locale('en')),
  (1400.0, Locale('ar')),
  (1400.0, Locale('en')),
];

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });
  setUp(() => AdminEnvGuard.debugOverride = true);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('admin_strings.dart Arabic slots', () {
    testWidgets(
      'notification English labels, message languages, and admin account ID have Arabic copy',
      _testAdminStringsSlots,
    );
  });

  group('NotificationsAdminSection._typeEditor englishEnabled gating', () {
    testWidgets(
      'hides English template inputs when englishEnabled is false and preserves stored English values on save',
      _testNotificationsHidesEnglishAndPreservesOnSave,
    );
    testWidgets(
      'reveals English template inputs when englishEnabled is false and an English placeholder error exists',
      _testNotificationsRevealsEnglishOnPlaceholderError,
    );
  });

  group('ContactCategoriesScreen englishEnabled gating', () {
    testWidgets(
      'hides catLabelEn and subEn when englishEnabled is false and preserves labelEn values on save',
      _testContactCategoriesHidesEnglishAndPreservesOnSave,
    );
  });

  group('SeasonPresetScreen englishEnabled gating', () {
    testWidgets(
      'hides _pdfLabelEn when englishEnabled is false and preserves attachmentLabelEn during apply',
      _testSeasonPresetHidesPdfLabelEnAndPreservesOnApply,
    );
  });

  group('MessagesScreen & AdminsScreen localized Arabic/English rendering', () {
    testWidgets(
      'MessagesScreen formats preferredDate, createdAt, deletedAt, and language chips across 320/400/1400 px',
      _testMessagesScreenLocalized,
    );
    testWidgets(
      'AdminsScreen displays localized account ID label in cards and add dialog across 320/400/1400 px',
      _testAdminsScreenLocalized,
    );
  });
}

Future<BuildContext> _pumpLocaleContext(WidgetTester tester, Locale locale) async {
  late BuildContext captured;
  await tester.pumpWidget(
    adminTestApp(
      Builder(builder: (c) {
        captured = c;
        return const SizedBox.shrink();
      }),
      locale: locale,
    ),
  );
  return captured;
}

Future<void> _testAdminStringsSlots(WidgetTester tester) async {
  const expectedAr = <String, String>{
    'nm_titleEnLabel': 'العنوان (إنجليزي)',
    'nm_bodyEnLabel': 'نص الإشعار (إنجليزي)',
    'nm_tplTitleEn': 'العنوان (إنجليزي)',
    'nm_tplBodyEn': 'النص (إنجليزي)',
    'msgLangAr': 'العربية',
    'msgLangEn': 'الإنجليزية',
    'adminAccountId': 'معرّف الحساب',
  };
  const expectedEn = <String, String>{
    'nm_titleEnLabel': 'Title (English)',
    'nm_bodyEnLabel': 'Message (English)',
    'nm_tplTitleEn': 'Title (English)',
    'nm_tplBodyEn': 'Text (English)',
    'msgLangAr': 'Arabic',
    'msgLangEn': 'English',
    'adminAccountId': 'Account ID',
  };

  final arCtx = await _pumpLocaleContext(tester, const Locale('ar'));
  expect({for (final k in expectedAr.keys) k: arCtx.tr(k)}, expectedAr);

  final enCtx = await _pumpLocaleContext(tester, const Locale('en'));
  expect({for (final k in expectedEn.keys) k: enCtx.tr(k)}, expectedEn);
}

Future<TestAdminBackend> _pumpNotificationEditor(
  WidgetTester tester,
  String notifyRow, {
  List<String> pushTypes = const ['verse_daily'],
  TestAdminBackend? repo,
}) async {
  repo ??= TestAdminBackend(
    initialDocs: {
      'settings/features': {
        'englishEnabled': false,
        'push': true,
        'pushTypes': pushTypes,
        'notifyTypes': [notifyRow],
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
  return repo;
}

Future<void> _testNotificationsHidesEnglishAndPreservesOnSave(WidgetTester tester) async {
  final existingRow = [
    NotifyType.verse_daily.name,
    '07:30',
    '0',
    'آية اليوم المخصّصة',
    'Custom English Verse Title',
    '{verse}',
    'Custom EN body {verse}',
  ].join('\u001f');

  final repo = await _pumpNotificationEditor(
    tester,
    existingRow,
    pushTypes: const ['verse_daily', 'announcements'],
  );

  // Arabic template inputs visible; English template inputs hidden.
  expect(find.widgetWithText(TextField, 'العنوان (عربي)'), findsOneWidget);
  expect(find.widgetWithText(TextField, 'النص (عربي)'), findsOneWidget);
  expect(
    [
      find.widgetWithText(TextField, 'العنوان (إنجليزي)'),
      find.widgetWithText(TextField, 'النص (إنجليزي)'),
      find.text('Title (English)'),
      find.text('Text (English)'),
    ].map((f) => f.evaluate().length),
    everyElement(0),
  );

  // Edit Arabic title and save -> stored English title/body remain intact.
  await tester.enterText(find.widgetWithText(TextField, 'العنوان (عربي)'), 'آية اليوم الجديدة');
  await tester.pump();
  await tester.tap(find.text('حفظ الإعدادات'));
  await tester.pumpAndSettle();

  final savedFeatures = repo.docs['settings/features']!;
  final savedRows = (savedFeatures['notifyTypes'] as List).cast<String>();
  final verseRow = savedRows.firstWhere((r) => r.startsWith('verse_daily\u001f'));
  final parts = verseRow.split('\u001f');
  expect(
    [parts[3], parts[4], parts[6]],
    ['آية اليوم الجديدة', 'Custom English Verse Title', 'Custom EN body {verse}'],
  );
}

Future<void> _testNotificationsRevealsEnglishOnPlaceholderError(WidgetTester tester) async {
  final badRow = [
    NotifyType.verse_daily.name,
    '07:30',
    '0',
    'آية اليوم',
    'Verse {unknown_ph}',
    '{verse}',
    '{verse}',
  ].join('\u001f');

  final repo = StreamingDocBackend(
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
  addTearDown(repo.dispose);
  await _pumpNotificationEditor(tester, badRow, repo: repo);

  final titleEnField = find.widgetWithText(TextField, 'العنوان (إنجليزي)');
  final bodyEnField = find.widgetWithText(TextField, 'النص (إنجليزي)');
  expect(titleEnField, findsOneWidget);
  expect(bodyEnField, findsOneWidget);
  expect(find.textContaining('{unknown_ph}'), findsWidgets);

  // Deleting the bad placeholder or typing an incomplete one must NOT unmount
  // the English fields mid-edit.
  await tester.enterText(titleEnField, 'Verse {nam');
  await tester.pump();
  expect(titleEnField, findsOneWidget);
  expect(bodyEnField, findsOneWidget);

  // A valid English title keeps the fields mounted, with their text and focus.
  await tester.enterText(titleEnField, 'Daily Verse {verse}');
  await tester.pump();
  expect(titleEnField, findsOneWidget);
  expect(bodyEnField, findsOneWidget);
  expect(tester.widget<TextField>(titleEnField).controller?.text, 'Daily Verse {verse}');
  expect(tester.widget<TextField>(bodyEnField).controller?.text, '{verse}');
  final editable = tester.widget<EditableText>(
    find.descendant(of: titleEnField, matching: find.byType(EditableText)),
  );
  expect(editable.focusNode.hasFocus, isTrue);

  // Save persists the corrected title. Visibility stays latched until the
  // stored document is loaded back into the form.
  await tester.tap(find.text('حفظ الإعدادات'));
  await tester.pumpAndSettle();

  final savedRows = (repo.docs['settings/features']!['notifyTypes'] as List).cast<String>();
  final verseRow = savedRows.firstWhere((r) => r.startsWith('verse_daily\u001f'));
  expect(verseRow.split('\u001f')[4], 'Daily Verse {verse}');
  expect(titleEnField, findsOneWidget);
  expect(bodyEnField, findsOneWidget);

  repo.emitDoc('settings/features', {
    'englishEnabled': false,
    'push': true,
    'pushTypes': ['verse_daily'],
    'notifyTypes': [verseRow],
    'updatedAt': DateTime.utc(2026, 12, 9, 23, 40),
  });
  await tester.pumpAndSettle();

  expect(find.widgetWithText(TextField, 'العنوان (عربي)'), findsOneWidget);
  expect(titleEnField, findsNothing);
  expect(bodyEnField, findsNothing);
}

Future<void> _testContactCategoriesHidesEnglishAndPreservesOnSave(WidgetTester tester) async {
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
  expect(find.byKey(const ValueKey('subAr-c1-s1-1')), findsOneWidget);
  expect(
    [
      find.byKey(const ValueKey('catLabelEn-c1-1')),
      find.byKey(const ValueKey('subEn-c1-s1-1')),
    ].map((f) => f.evaluate().length),
    everyElement(0),
  );

  // Update Arabic category and subtype labels, then save.
  await tester.enterText(find.byKey(const ValueKey('catLabelAr-c1-1')), 'حجز قاعة ومناسبة');
  await tester.enterText(find.byKey(const ValueKey('subAr-c1-s1-1')), 'حفل خطوبة');
  await tester.pump();

  await tester.tap(find.text('حفظ'));
  await tester.pumpAndSettle();

  final cat = ContactSettings.fromMap(repo.docs['settings/contact']).categories.single;
  final sub = cat.subtypes.single;
  expect(
    [cat.labelAr, cat.labelEn, sub.labelAr, sub.labelEn],
    ['حجز قاعة ومناسبة', 'Event Booking', 'حفل خطوبة', 'Engagement'],
  );
}

TestAdminBackend _seasonPresetRepo() {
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
  return TestAdminBackend(
    initialDocs: {
      'settings/features': {'englishEnabled': false},
      'seasons/s-holy': Map<String, dynamic>.of(seasonDoc),
    },
    initialCollections: {
      'seasons': [AdminDoc('s-holy', Map<String, dynamic>.of(seasonDoc))],
      'liturgies': [
        AdminDoc('hw1', {
          'type': 'mass',
          'nameAr': 'أحد الشعانين',
          'seasonKey': 'holy_week',
          'date': DateTime.utc(2026, 4, 5, 5),
          'start': '07:00',
          'visible': true,
        }),
      ],
    },
  );
}

Future<void> _uncheckIfChecked(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  if (tester.widget<CheckboxListTile>(finder).value == true) {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }
}

Future<void> _testSeasonPresetHidesPdfLabelEnAndPreservesOnApply(WidgetTester tester) async {
  final now = DateTime.utc(2026, 4, 1, 10);
  final repo = _seasonPresetRepo();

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
  await _uncheckIfChecked(tester, const Key('presetOpt-live'));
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
}

TestAdminBackend _messagesRepo(DateTime created, DateTime deleted) {
  return TestAdminBackend(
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
}

Future<void> _verifyMessagesViewport(
  WidgetTester tester,
  TestAdminBackend repo,
  DateTime created,
  double width,
  Locale locale,
) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: locale));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: 'MessagesScreen width=$width locale=$locale');

  final isAr = locale.languageCode == 'ar';
  expect(find.text(formatDateTime(created, arabic: isAr)), findsOneWidget);
  expect(find.text('📅 ${formatLooseDate('2026-06-18', arabic: isAr)}'), findsOneWidget);
  expect(
    [
      find.text(isAr ? 'العربية' : 'Arabic').evaluate().length,
      find.text('(ar)').evaluate().length,
      find.text('📅 2026-06-18').evaluate().length,
    ],
    [1, 0, 0],
  );
}

Future<void> _testMessagesScreenLocalized(WidgetTester tester) async {
  final created = DateTime.utc(2026, 5, 14, 15, 30); // 18:30 Cairo
  final deleted = DateTime.utc(2026, 5, 15, 7, 15); // 10:15 Cairo
  final repo = _messagesRepo(created, deleted);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  for (final (width, locale) in _viewportLocales) {
    await _verifyMessagesViewport(tester, repo, created, width, locale);
  }

  // Verify trashed message shows localized deletedAt and English language chip.
  await tester.binding.setSurfaceSize(const Size(1000, 900));
  await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('المحذوفات'));
  await tester.pumpAndSettle();
  expect(find.textContaining(formatDateTime(deleted, arabic: true)), findsOneWidget);
  expect(find.text('الإنجليزية'), findsOneWidget);
  expect(find.text('(en)'), findsNothing);
}

TestAdminBackend _adminsRepo() {
  return TestAdminBackend(
    initialCollections: {
      'admins': [
        AdminDoc('ownerUid123', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
        AdminDoc('k9x2m8p4', {'email': 'editor@church.org', 'role': 'editor', 'active': true}),
      ],
    },
  );
}

Future<void> _verifyAdminsViewport(
  WidgetTester tester,
  TestAdminBackend repo,
  double width,
  Locale locale,
) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  await tester.pumpWidget(
    adminTestApp(AdminsScreen(repo: repo, selfUid: 'ownerUid123'), locale: locale),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: 'AdminsScreen width=$width locale=$locale');

  final isAr = locale.languageCode == 'ar';
  final expectedLabel = isAr
      ? 'معرّف الحساب: ${ltrIsolate('k9x2m8p4')}'
      : 'Account ID: ${ltrIsolate('k9x2m8p4')}';
  expect(find.widgetWithText(SelectableText, expectedLabel), findsOneWidget);
  expect(find.textContaining('UID:'), findsNothing);
}

Future<void> _testAdminsScreenLocalized(WidgetTester tester) async {
  final repo = _adminsRepo();
  addTearDown(() => tester.binding.setSurfaceSize(null));

  for (final (width, locale) in _viewportLocales) {
    await _verifyAdminsViewport(tester, repo, width, locale);
  }

  // Open Add Admin dialog in Arabic and verify label + validation.
  await tester.binding.setSurfaceSize(const Size(1000, 900));
  await tester.pumpWidget(
    adminTestApp(AdminsScreen(repo: repo, selfUid: 'ownerUid123'), locale: const Locale('ar')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('admin-add-admin')));
  await tester.pumpAndSettle();

  expect(find.text('معرّف الحساب *'), findsOneWidget);
  expect(find.text('UID *'), findsNothing);

  // Invalid UID fails validation via isValidAdminUid.
  await tester.enterText(find.widgetWithText(TextFormField, 'معرّف الحساب *'), 'bad uid with spaces!');
  await tester.tap(find.text('إضافة'));
  await tester.pumpAndSettle();
  expect(find.text('قيمة غير صحيحة'), findsOneWidget);
}
