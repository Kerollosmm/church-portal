import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/state/contact_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

const _legacyHiddenSettings = ContactSettings([
  ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General', on: true, order: 10),
  ContactCategory(
    slot: 'c2',
    labelAr: 'حجز قاعة',
    labelEn: 'Hall booking',
    kind: ContactKinds.booking,
    on: false,
    order: 20,
    subtypes: [
      ContactSubtype('wedding', 'فرح', 'Wedding'),
      ContactSubtype('condolence', 'عزاء', 'Condolence'),
    ],
  ),
]);

class _RecordingRepo extends SeedRepository with ContactSubmitService {
  final List<Map<String, dynamic>> submitted = [];
  _RecordingRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    submitted.add(Map<String, dynamic>.from(payload));
    return ContactSubmitResult.sent;
  }
}

class _ContactPumpOptions {
  const _ContactPumpOptions({
    this.now,
    this.locale = const Locale('ar'),
    this.size = const Size(390, 1200),
    this.initialSubtype,
  })  : seasons = const [],
        contactSettings = null;

  const _ContactPumpOptions.withSeasons(
    this.seasons, {
    this.now,
  })  : locale = const Locale('ar'),
        size = const Size(390, 1200),
        contactSettings = null,
        initialSubtype = null;

  const _ContactPumpOptions.withSettings(
    this.contactSettings, {
    this.now,
  })  : locale = const Locale('ar'),
        size = const Size(390, 1200),
        seasons = const [],
        initialSubtype = null;

  final DateTime? now;
  final Locale locale;
  final Size size;
  final List<Season> seasons;
  final ContactSettings? contactSettings;
  final String? initialSubtype;
}

SeedData _seed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<_RecordingRepo> _pumpContactForm(
  WidgetTester tester, [
  _ContactPumpOptions options = const _ContactPumpOptions(),
]) async {
  final repo = _RecordingRepo(_seed());
  final now = options.now ?? CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
  tester.view.physicalSize = options.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        nowProvider.overrideWith((ref) => Stream.value(now)),
        seasonsProvider.overrideWith((ref) => Stream.value(options.seasons)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        if (options.contactSettings != null)
          contactSettingsProvider.overrideWith((ref) => Stream.value(options.contactSettings!)),
      ],
      child: MaterialApp(
        locale: options.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ContactForm(
                initialCategory: 'c2',
                initialSubtype: options.initialSubtype,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _pickDayFromDialog(WidgetTester tester, String dayLabel, String okLabel) async {
  await tester.tap(find.byKey(const Key('preferredDate')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(dayLabel));
  await tester.pumpAndSettle();
  await tester.tap(find.text(okLabel));
  await tester.pumpAndSettle();
}

void _registerContactAutoHideTests() {
  testWidgets('hides wedding during active marian fasting season while keeping condolence visible and auto-selected',
      (tester) async {
    final nonFastingNow = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
    final activeMarian = Season(
      id: 'marian-2026',
      key: SeasonKeys.marian,
      nameAr: 'صوم السيدة العذراء',
      nameEn: 'St. Mary\'s Fast',
      startsAt: CairoTime.at(2026, 10, 1).toUtc(),
      endsAt: CairoTime.at(2026, 10, 15).toUtc(),
      active: true,
    );

    await _pumpContactForm(tester, _ContactPumpOptions.withSeasons([activeMarian], now: nonFastingNow));

    expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
    final condolenceChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence')));
    expect(condolenceChip.selected, isTrue);
    expect(find.byKey(const Key('deceasedName')), findsOneWidget);
    expect(find.byKey(const Key('weddingDatePolicyNote')), findsNothing);
  });

  testWidgets('auto-hides wedding on St. Mary\'s Fast calendar day even without active season or manual flag',
      (tester) async {
    final stMaryFastNow = CairoTime.at(2026, 8, 10, 12 * 60).toUtc(); // Mon Aug 10 (Mesra 4)
    await _pumpContactForm(tester, _ContactPumpOptions(now: stMaryFastNow));

    expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
    final condolenceChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence')));
    expect(condolenceChip.selected, isTrue);
  });

  testWidgets('future enabled fasting season blocks wedding date inside its window while leaving today open',
      (tester) async {
    final nowThu = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
    final futureFast = Season(
      id: 'future-fast-2026',
      key: SeasonKeys.marian,
      nameAr: 'صوم خاص قادم',
      nameEn: 'Upcoming Special Fast',
      startsAt: CairoTime.at(2026, 10, 11).toUtc(), // Sun Oct 11
      endsAt: CairoTime.at(2026, 10, 15, 23 * 60 + 59).toUtc(), // Thu Oct 15
      active: true,
    );

    await _pumpContactForm(tester, _ContactPumpOptions.withSeasons([futureFast], now: nowThu));

    // Today is outside the future fast, so wedding stays selectable.
    expect(find.byKey(const ValueKey('subtype-wedding')), findsOneWidget);

    // Pick Mon Oct 12 under condolence, then switch to wedding -> must show future season block error.
    await tester.tap(find.byKey(const ValueKey('subtype-condolence')));
    await tester.pumpAndSettle();
    await _pickDayFromDialog(tester, '12', 'حسنًا');
    expect(tester.widget<TextField>(find.byKey(const Key('preferredDate'))).controller?.text, '2026-10-12');

    await tester.tap(find.byKey(const ValueKey('subtype-wedding')));
    await tester.pumpAndSettle();

    final dateField = tester.widget<TextField>(find.byKey(const Key('preferredDate')));
    expect(dateField.decoration?.errorText, contains('صوم خاص قادم'));
    expect(tester.takeException(), isNull);
  });
}

void _registerDatePickerTests() {
  testWidgets('date picker opens cleanly on a Wednesday for wedding, disables Wed/Fri, and allows all dates for condolence',
      (tester) async {
    final wednesday = CairoTime.at(2026, 10, 7, 12 * 60).toUtc(); // Wed Oct 7, 2026 (non-season weekly fast)
    await _pumpContactForm(
      tester,
      _ContactPumpOptions(
        now: wednesday,
        locale: const Locale('en'),
        initialSubtype: ContactSettings.weddingSubtype,
      ),
    );

    expect(find.byKey(const Key('weddingDatePolicyNote')), findsOneWidget);

    // Opening date picker on a Wednesday must not throw assertion error; initialDate snaps to Thu Oct 8.
    await tester.tap(find.byKey(const Key('preferredDate')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Tapping Friday Oct 9 (forbidden) does not select it; confirming OK selects snapped Thu Oct 8.
    await tester.tap(find.text('9'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('preferredDate'))).controller?.text, '2026-10-08');

    // Switch to condolence: Friday Oct 9 IS selectable.
    await tester.tap(find.byKey(const ValueKey('subtype-condolence')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weddingDatePolicyNote')), findsNothing);

    await _pickDayFromDialog(tester, '9', 'OK');
    expect(tester.widget<TextField>(find.byKey(const Key('preferredDate'))).controller?.text, '2026-10-09');
  });
}

Future<void> _verifyCondolenceToWeddingSwitch(WidgetTester tester, Locale locale) async {
  resetContactRateLimiterForTest();
  final isAr = locale.languageCode == 'ar';
  final okLabel = isAr ? 'حسنًا' : 'OK';
  final thuOct8 = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();

  final repo = await _pumpContactForm(
    tester,
    _ContactPumpOptions(
      now: thuOct8,
      locale: locale,
      size: const Size(390, 1600),
      initialSubtype: ContactSettings.condolenceSubtype,
    ),
  );

  // Pick Friday Oct 9 under condolence.
  await _pickDayFromDialog(tester, '9', okLabel);
  expect(tester.widget<TextField>(find.byKey(const Key('preferredDate'))).controller?.text, '2026-10-09');

  // Switch to wedding -> immediate localized liturgical error naming Wednesday/Friday weekly fast.
  await tester.tap(find.byKey(const ValueKey('subtype-wedding')));
  await tester.pumpAndSettle();

  final dateField = tester.widget<TextField>(find.byKey(const Key('preferredDate')));
  expect(
    dateField.decoration?.errorText,
    contains(isAr ? 'صوم الأربعاء والجمعة' : 'Wednesday/Friday weekly fast'),
  );

  // Fill remaining valid fields and try to submit -> must remain blocked.
  await tester.tap(find.byKey(const Key('preferredTime')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(okLabel));
  await tester.pumpAndSettle();

  final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
  await tester.enterText(fields.at(2), 'مينا جرجس');
  await tester.enterText(fields.at(3), '01012345678');
  await tester.enterText(fields.at(5), 'طلب حجز قاعة للفرح');
  await tester.pumpAndSettle();

  final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(Checkbox));
  await tester.ensureVisible(consent);
  await tester.tap(consent);
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();

  expect(repo.submitted, isEmpty);
  expect(tester.takeException(), isNull);
}

void _registerSubtypeSwitchTests() {
  testWidgets('switching from condolence (with Friday date) to wedding immediately shows localized error and blocks submit',
      (tester) async {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      await _verifyCondolenceToWeddingSwitch(tester, locale);
    }
  });
}

void _registerContactVisibilityAndLayoutTests() {
  testWidgets('preserves hall-booking visibility on /contact even when legacy stored c2 has on == false', (tester) async {
    await _pumpContactForm(
      tester,
      _ContactPumpOptions.withSettings(_legacyHiddenSettings, now: CairoTime.at(2026, 10, 8, 12 * 60).toUtc()),
    );
    expect(find.byKey(const ValueKey('subtype-condolence')), findsOneWidget);
  });

  testWidgets('/contact wedding policy note and error wrap cleanly at 390px and 1366px in AR RTL and EN LTR',
      (tester) async {
    for (final (width, locale) in const [
      (390.0, Locale('ar')),
      (1366.0, Locale('ar')),
      (390.0, Locale('en')),
      (1366.0, Locale('en')),
    ]) {
      await _pumpContactForm(
        tester,
        _ContactPumpOptions(
          now: CairoTime.at(2026, 10, 8, 12 * 60).toUtc(),
          locale: locale,
          size: Size(width, 1400),
          initialSubtype: ContactSettings.weddingSubtype,
        ),
      );
      expect(find.byKey(const Key('weddingDatePolicyNote')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'width=$width locale=${locale.languageCode}');
    }
  });
}

void _registerAdminLockTests() {
  testWidgets('locks catOn-c2 ON with bilingual protection subtitle when multiple categories are visible',
      (tester) async {
    for (final (width, locale) in const [
      (390.0, Locale('ar')),
      (1366.0, Locale('ar')),
      (390.0, Locale('en')),
      (1366.0, Locale('en')),
    ]) {
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final langIdx = locale.languageCode == 'ar' ? 0 : 1;
      final repo = TestAdminBackend(initialDocs: {'settings/contact': ContactSettings.defaults.toMap()});
      await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: locale));
      await tester.pumpAndSettle();

      final c2Switch = tester.widget<Switch>(
        find.descendant(of: find.byKey(const ValueKey('catOn-c2')), matching: find.byType(Switch)),
      );
      expect(c2Switch.value, isTrue);
      expect(c2Switch.onChanged, isNull);
      expect(find.text(adminStrings['protectedCategoryVisibilityLocked']![langIdx]), findsOneWidget);

      // Non-protected c1 can still be toggled off.
      final c1Switch = tester.widget<Switch>(
        find.descendant(of: find.byKey(const ValueKey('catOn-c1')), matching: find.byType(Switch)),
      );
      expect(c1Switch.onChanged, isNotNull);
      expect(tester.takeException(), isNull, reason: 'admin width=$width locale=${locale.languageCode}');
    }
  });
}

void _registerAdminLegacyRecoveryTests() {
  testWidgets('blocks saving legacy hidden protected category and allows switching it back ON', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final repo = TestAdminBackend(initialDocs: {'settings/contact': _legacyHiddenSettings.toMap()});
    await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: const Locale('en')));
    await tester.pumpAndSettle();

    // Make another edit so Save button appears while c2 is still off.
    await tester.enterText(find.byKey(const ValueKey('catLabelAr-c1-1')), 'استفسار');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('unsaved-bar-save')));
    await tester.pumpAndSettle();

    // Save is blocked with snackbar and repo doc still has old c1 label.
    expect(find.text(adminStrings['protectedCategoryVisibilityLocked']![1]), findsWidgets);
    expect(ContactSettings.fromMap(repo.docs['settings/contact']).bySlot('c1')!.labelAr, 'استفسار عام');

    // Legacy hidden c2 switch CAN be toggled back ON.
    final c2SwitchFinder = find.descendant(of: find.byKey(const ValueKey('catOn-c2')), matching: find.byType(Switch));
    expect(tester.widget<Switch>(c2SwitchFinder).onChanged, isNotNull);
    await tester.ensureVisible(c2SwitchFinder);
    await tester.tap(c2SwitchFinder);
    await tester.pumpAndSettle();

    // Once ON, it locks ON and save succeeds.
    expect(tester.widget<Switch>(c2SwitchFinder).value, isTrue);
    expect(tester.widget<Switch>(c2SwitchFinder).onChanged, isNull);

    await tester.tap(find.byKey(const Key('unsaved-bar-save')));
    await tester.pumpAndSettle();
    expect(ContactSettings.fromMap(repo.docs['settings/contact']).bySlot('c2')!.on, isTrue);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('/contact unified liturgical booking policy', () {
    _registerContactAutoHideTests();
    _registerDatePickerTests();
    _registerSubtypeSwitchTests();
    _registerContactVisibilityAndLayoutTests();
  });

  group('/admin ContactCategoriesScreen condolence visibility protection', () {
    _registerAdminLockTests();
    _registerAdminLegacyRecoveryTests();
  });
}
