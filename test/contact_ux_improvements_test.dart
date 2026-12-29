import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/contact_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_form_fields.dart';
import 'package:church_portal/ui/pages/contact_info_column.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/widgets/highlight_target.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestContactRepo extends SeedRepository with ContactSubmitService {
  final List<Map<String, dynamic>> submitted = [];
  final ChurchSettings? overrideSettings;
  final FeatureSettings? overrideFeatures;
  bool shouldFail = false;
  Completer<void>? queuedCommit;

  _TestContactRepo(super.seed, {this.overrideSettings, this.overrideFeatures});

  @override
  Stream<ChurchSettings> settings() => Stream.value(overrideSettings ?? seed.settings);

  @override
  Stream<FeatureSettings> features() => Stream.value(overrideFeatures ?? seed.features);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    if (shouldFail) throw StateError('network error');
    submitted.add(Map<String, dynamic>.from(payload));
    if (queuedCommit != null) {
      return ContactSubmitResult.queuedOffline(
        msgId: 'queued-${submitted.length}',
        pendingCommit: queuedCommit!.future,
      );
    }
    return ContactSubmitResult.sent;
  }
}

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<_TestContactRepo> _pumpContactPage(
  WidgetTester tester, {
  required Size size,
  Locale locale = const Locale('ar'),
  String? highlightId,
  String? initialCategory,
  String? initialSubtype,
  ChurchSettings? settings,
  FeatureSettings? features,
  ContactSettings? contactSettings,
  DateTime? now,
  List<Season>? seasons,
  bool shouldFail = false,
}) async {
  final seed = _loadSeed();
  final repo = _TestContactRepo(seed, overrideSettings: settings, overrideFeatures: features)..shouldFail = shouldFail;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        if (features != null) featuresProvider.overrideWithValue(features),
        if (contactSettings != null) contactSettingsProvider.overrideWith((_) => Stream.value(contactSettings)),
        if (seasons != null) seasonsProvider.overrideWith((_) => Stream.value(seasons)),
        nowProvider.overrideWith((_) => Stream.value(now ?? CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: ContactPage(
            highlightId: highlightId,
            initialCategory: initialCategory,
            initialSubtype: initialSubtype,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetContactRateLimiterForTest();
  });

  group('Desktop (>= 900px) integrated map layout', () {
    testWidgets('co-locates ChurchMap inside ContactInfoColumn beneath Follow Us with no detached bottom map',
        (tester) async {
      await _pumpContactPage(tester, size: const Size(1366, 1600));

      expect(find.byKey(const Key('contactMobileJumpStrip')), findsNothing);
      final mapFinder = find.byType(ChurchMap);
      expect(mapFinder, findsOneWidget);

      // ChurchMap must be a descendant of ContactInfoColumn on desktop.
      expect(
        find.descendant(of: find.byType(ContactInfoColumn), matching: mapFinder),
        findsOneWidget,
      );
      final mapWidget = tester.widget<ChurchMap>(mapFinder);
      expect(mapWidget.height, inInclusiveRange(240, 260));

      // Follow Us card sits above ChurchMap inside ContactInfoColumn.
      final socialHeader = find.descendant(of: find.byType(ContactInfoColumn), matching: find.text('تابعنا'));
      expect(socialHeader, findsOneWidget);
      expect(tester.getTopLeft(socialHeader).dy, lessThan(tester.getTopLeft(mapFinder).dy));
    });

    testWidgets('co-locates ChurchMap beneath Address when socials are hidden on desktop', (tester) async {
      final seed = _loadSeed();
      final noSocialSettings = ChurchSettings(
        nameAr: seed.settings.nameAr,
        nameEn: seed.settings.nameEn,
        addressAr: seed.settings.addressAr,
        addressEn: seed.settings.addressEn,
        transportAr: seed.settings.transportAr,
        transportEn: seed.settings.transportEn,
        phones: seed.settings.phones,
        lat: seed.settings.lat,
        lng: seed.settings.lng,
      );
      await _pumpContactPage(tester, size: const Size(1366, 1600), settings: noSocialSettings);

      final mapFinder = find.byType(ChurchMap);
      expect(find.descendant(of: find.byType(ContactInfoColumn), matching: mapFinder), findsOneWidget);
      final addressHeader = find.descendant(of: find.byType(ContactInfoColumn), matching: find.text('العنوان'));
      expect(tester.getTopLeft(addressHeader).dy, lessThan(tester.getTopLeft(mapFinder).dy));
    });
  });

  group('Mobile (< 900px) form-first ordering & compact jump strip', () {
    testWidgets('renders jump strip -> ContactForm -> ContactInfoColumn -> ChurchMap with >= 48x48dp targets',
        (tester) async {
      await _pumpContactPage(tester, size: const Size(390, 2400), highlightId: 'contact');

      final jumpStrip = find.byKey(const Key('contactMobileJumpStrip'));
      final form = find.byType(ContactForm);
      final info = find.byType(ContactInfoColumn);
      final map = find.byType(ChurchMap);

      expect(jumpStrip, findsOneWidget);
      expect(form, findsOneWidget);
      expect(info, findsOneWidget);
      expect(map, findsOneWidget);
      expect(find.descendant(of: info, matching: map), findsNothing);

      // Vertical order: jumpStrip < form < info < map
      expect(tester.getTopLeft(jumpStrip).dy, lessThan(tester.getTopLeft(form).dy));
      expect(tester.getTopLeft(form).dy, lessThan(tester.getTopLeft(info).dy));
      expect(tester.getTopLeft(info).dy, lessThan(tester.getTopLeft(map).dy));

      // All jump actions meet >= 48x48dp touch targets.
      for (final key in const [
        Key('contactJumpPhones'),
        Key('contactJumpAddress'),
        Key('contactJumpMap'),
      ]) {
        final btn = find.byKey(key);
        expect(btn, findsOneWidget);
        final size = tester.getSize(btn);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }

      // HighlightTarget still highlights parish info when highlightId == 'contact'.
      final ht = tester.widget<HighlightTarget>(find.byType(HighlightTarget));
      expect(ht.highlighted, isTrue);
    });

    testWidgets('tapping jump strip actions scrolls smoothly to parish info and map', (tester) async {
      await _pumpContactPage(tester, size: const Size(390, 700));

      final mapJump = find.byKey(const Key('contactJumpMap'));
      expect(mapJump, findsOneWidget);
      await tester.tap(mapJump);
      await tester.pumpAndSettle();

      // After tapping Map jump button, ChurchMap is scrolled into view.
      final mapTop = tester.getTopLeft(find.byType(ChurchMap)).dy;
      expect(mapTop, lessThan(700));
    });
  });

  group('1-tap intent ChoiceChips & Coptic liturgical booking guardrails', () {
    testWidgets('renders 1-tap ChoiceChips (>= 48x48dp), supports deep-links, and resets subtype/errors on switch',
        (tester) async {
      await _pumpContactPage(
        tester,
        size: const Size(420, 2200),
        initialCategory: 'c2',
        initialSubtype: 'condolence',
      );

      // No DropdownButtonFormField for contactCategory.
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.byKey(const Key('contactCategory')), findsOneWidget);

      // Deep-link preselected c2 (Hall booking) + condolence.
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c2'))).selected, isTrue);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence'))).selected, isTrue);

      // Every intent chip meets >= 48x48dp touch target.
      for (final slot in const ['c1', 'c2', 'c3', 'c4']) {
        final chip = find.byKey(ValueKey('category-$slot'));
        expect(chip, findsOneWidget);
        final sz = tester.getSize(chip);
        expect(sz.width, greaterThanOrEqualTo(48));
        expect(sz.height, greaterThanOrEqualTo(48));
      }

      // Trigger validation errors, then switch category -> errors and subtype reset.
      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('category-c1')));
      await tester.tap(find.byKey(const ValueKey('category-c1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactValidationSummary')), findsNothing);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c1'))).selected, isTrue);

      await tester.ensureVisible(find.byKey(const ValueKey('category-c2')));
      await tester.tap(find.byKey(const ValueKey('category-c2')));
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c2'))).selected, isTrue);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence'))).selected, isFalse);
    });

    testWidgets('wedding lockout hides weddings during fasts while condolence (عزاء) remains selectable',
        (tester) async {
      final features = FeatureSettings.defaults.copyWith(weddingBookingOff: true);
      await _pumpContactPage(
        tester,
        size: const Size(420, 2200),
        features: features,
        initialCategory: 'c2',
      );

      expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
      final condolenceChip = find.byKey(const ValueKey('subtype-condolence'));
      expect(condolenceChip, findsOneWidget);
      expect(tester.widget<ChoiceChip>(condolenceChip).selected, isTrue);
      expect(find.text('عزاء'), findsOneWidget);
    });
  });

  group('Bordered warm parchment confirmation receipt card', () {
    testWidgets('shows structured booking receipt (category, occasion, Cairo date/time) and resets cleanly',
        (tester) async {
      final repo = await _pumpContactPage(
        tester,
        size: const Size(420, 2400),
        initialCategory: 'c2',
        initialSubtype: 'condolence',
        now: CairoTime.at(2026, 11, 1, 10 * 60).toUtc(),
      );

      // Pick date & time via pickers.
      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      final okDate = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
      await tester.tap(find.text(okDate));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredTime')));
      await tester.pumpAndSettle();
      final okTime = MaterialLocalizations.of(tester.element(find.byType(TimePickerDialog))).okButtonLabel;
      await tester.tap(find.text(okTime));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('deceasedName')), 'المرحوم الأستاذ جرجس');
      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا عادل');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'طلب حجز قاعة عزاء للمساء');
      await tester.pump();

      final consent = find.byType(CheckboxListTile);
      await tester.ensureVisible(consent);
      await tester.tap(consent);
      await tester.pump();

      final sendBtn = find.byKey(const Key('contactSendButton'));
      await tester.ensureVisible(sendBtn);
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();

      expect(repo.submitted, hasLength(1));
      final receipt = find.byKey(const Key('contactConfirmationReceipt'));
      expect(receipt, findsOneWidget);
      expect(find.descendant(of: receipt, matching: find.text('تم استلام طلب الحجز')), findsOneWidget);
      expect(find.descendant(of: receipt, matching: find.text('حجز قاعة')), findsOneWidget);
      expect(find.descendant(of: receipt, matching: find.text('عزاء')), findsOneWidget);

      // Form fields remain mounted and cleared immediately beneath the receipt.
      expect(find.byKey(const Key('contactNameField')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('contactNameField'))).controller?.text, isEmpty);
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c1'))).selected, isTrue);

      // Reset button meets >= 48x48dp and dismisses the receipt while keeping the clean form.
      final sendAnother = find.byKey(const Key('contactSendAnotherButton'));
      expect(sendAnother, findsOneWidget);
      final btnSize = tester.getSize(sendAnother);
      expect(btnSize.height, greaterThanOrEqualTo(48));

      await tester.tap(sendAnother);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing);
      expect(find.byKey(const Key('contactNameField')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('contactNameField'))).controller?.text, isEmpty);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c1'))).selected, isTrue);
    });

    testWidgets('shows anonymous confirmation receipt without personal/category details', (tester) async {
      final repo = await _pumpContactPage(tester, size: const Size(420, 2200), initialCategory: 'c3');

      await tester.tap(find.byKey(const Key('anonSwitch')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('contactMessageField')), 'رسالة سرية للمتابعة الرعوية');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();

      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(repo.submitted, hasLength(1));
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
      expect(find.text('تم استلام رسالتك بسرية'), findsOneWidget);
      expect(
        find.text('تم إرسال رسالتك دون ذكر الاسم. شكرًا لك؛ لن نتمكن من الرد عليك لعدم حفظ بيانات تواصل.'),
        findsOneWidget,
      );
    });

    testWidgets('error state preserves draft and shows ContactStatusBanner instead of receipt', (tester) async {
      await _pumpContactPage(tester, size: const Size(420, 2200), shouldFail: true);

      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا محفوظ');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'رسالة تفشل مؤقتًا');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();

      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing);
      expect(find.byType(ContactStatusBanner), findsOneWidget);
      expect(find.text('مينا محفوظ'), findsOneWidget);
      expect(find.text('رسالة تفشل مؤقتًا'), findsOneWidget);
    });

    testWidgets('formats booking receipt time via time_format.dart in Arabic and English locales', (tester) async {
      final seed = _loadSeed();
      final repo = _TestContactRepo(seed);
      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final locale = ValueNotifier<Locale>(const Locale('ar'));
      addTearDown(locale.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 18 * 60 + 30).toUtc())),
          ],
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (context, loc, _) => MaterialApp(
              locale: loc,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: const Scaffold(
                body: ContactPage(initialCategory: 'c2', initialSubtype: 'condolence'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      final okDate = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
      await tester.tap(find.text(okDate));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredTime')));
      await tester.pumpAndSettle();
      final okTime = MaterialLocalizations.of(tester.element(find.byType(TimePickerDialog))).okButtonLabel;
      await tester.tap(find.text(okTime));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('deceasedName')), 'المرحوم الأستاذ جرجس');
      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا عادل');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'طلب حجز قاعة عزاء للمساء');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();

      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      final receipt = find.byKey(const Key('contactConfirmationReceipt'));
      expect(receipt, findsOneWidget);
      expect(
        find.descendant(of: receipt, matching: find.text('1 نوفمبر 2026 · ${posterIsolateBidi('06:30 م')}')),
        findsOneWidget,
      );
      expect(find.descendant(of: receipt, matching: find.textContaining('18:30')), findsNothing);

      // Toggle locale to English: receipt updates to localized Latin time (06:30 PM).
      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: receipt, matching: find.text('1 Nov 2026 · ${posterIsolateBidi('06:30 PM')}')),
        findsOneWidget,
      );
      expect(find.descendant(of: receipt, matching: find.textContaining('18:30')), findsNothing);
    });

    testWidgets('dismisses previous receipt and clears sent queue notice when initialCategory changes',
        (tester) async {
      final seed = _loadSeed();
      final repo = _TestContactRepo(seed);
      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final initialCat = ValueNotifier<String?>(null);
      addTearDown(initialCat.dispose);
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: Scaffold(
                  body: ValueListenableBuilder<String?>(
                    valueListenable: initialCat,
                    builder: (context, cat, _) => ContactPage(initialCategory: cat),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا عادل');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'استفسار عن مواعيد القداسات');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.sent);

      // Explicit new deep-link selection dismisses the previous receipt and clears the completed queue notice.
      initialCat.value = 'c2';
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing);
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.idle);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c2'))).selected, isTrue);
    });

    testWidgets('classifies queued inquiry receipt from submitted metadata even if category later becomes booking',
        (tester) async {
      final seed = _loadSeed();
      final commit = Completer<void>();
      final repo = _TestContactRepo(seed)..queuedCommit = commit;
      final settingsCtl = StreamController<ContactSettings>.broadcast();
      addTearDown(settingsCtl.close);

      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            contactSettingsProvider.overrideWith((_) => settingsCtl.stream),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
          ],
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: ContactPage()),
          ),
        ),
      );
      settingsCtl.add(ContactSettings.defaults);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا عادل');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'استفسار عام أثناء انقطاع الإنترنت');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing);

      // Admin changes slot c1 from inquiry to booking before the queued write is acknowledged.
      final updatedCategories = [
        for (final c in ContactSettings.defaults.categories)
          if (c.slot == 'c1')
            ContactCategory(
              slot: c.slot,
              labelAr: c.labelAr,
              labelEn: c.labelEn,
              on: c.on,
              kind: ContactKinds.booking,
              anonymous: c.anonymous,
              order: c.order,
            )
          else
            c,
      ];
      settingsCtl.add(ContactSettings(updatedCategories));
      await tester.pump();

      commit.complete();
      await tester.pumpAndSettle();

      final receipt = find.byKey(const Key('contactConfirmationReceipt'));
      expect(receipt, findsOneWidget);
      expect(find.descendant(of: receipt, matching: find.text('تم استلام رسالتك بنجاح')), findsOneWidget);
      expect(find.descendant(of: receipt, matching: find.text('تم استلام طلب الحجز')), findsNothing);
    });

    testWidgets('dismisses stale receipt when user taps a different category chip on the mounted form',
        (tester) async {
      final seed = _loadSeed();
      final repo = _TestContactRepo(seed);
      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(
                locale: Locale('ar'),
                supportedLocales: [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: Scaffold(body: ContactPage()),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا عادل');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'استفسار عن مواعيد القداسات');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.sent);

      // Tapping a different category chip directly on the mounted form dismisses the stale receipt.
      await tester.tap(find.byKey(const ValueKey('category-c2')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing);
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.idle);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('category-c2'))).selected, isTrue);
    });

    testWidgets('dismisses stale receipt when visitor edits text fields, booking date/time, or consent without errors',
        (tester) async {
      final seed = _loadSeed();
      Future<void> pumpAndSubmit(WidgetTester t) async {
        resetContactRateLimiterForTest();
        final repo = _TestContactRepo(seed);
        t.view.physicalSize = const Size(420, 2400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              repositoryProvider.overrideWithValue(repo),
              nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
            ],
            child: const MaterialApp(
              locale: Locale('ar'),
              supportedLocales: [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Scaffold(body: ContactPage()),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const Key('contactNameField')), 'مينا عادل');
        await t.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
        await t.enterText(find.byKey(const Key('contactMessageField')), 'رسالة أولى');
        await t.tap(find.byType(CheckboxListTile));
        await t.pump();
        await t.tap(find.byKey(const Key('contactSendButton')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
      }

      for (final (label, key) in const [
        ('name', Key('contactNameField')),
        ('phone', Key('contactPhoneField')),
        ('email', Key('contactEmailField')),
        ('message', Key('contactMessageField')),
      ]) {
        await pumpAndSubmit(tester);
        await tester.enterText(find.byKey(key), 'تعديل جديد');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing, reason: 'edit $label');
      }

      await pumpAndSubmit(tester);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing, reason: 'toggle consent');

      // Condolence deceased name + booking date & time pickers also dismiss the stale receipt
      // (when a booking category is the active/default visible slot after _clearFormFields).
      final bookingOnlySettings = ContactSettings([
        ContactSettings.defaults.categories.firstWhere((c) => c.slot == 'c2'),
      ]);
      Future<void> pumpCondolenceAndSubmit(WidgetTester t) async {
        resetContactRateLimiterForTest();
        final repo = _TestContactRepo(seed);
        t.view.physicalSize = const Size(420, 2400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              repositoryProvider.overrideWithValue(repo),
              contactSettingsProvider.overrideWith((_) => Stream.value(bookingOnlySettings)),
              nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 4, 8, 12 * 60).toUtc())),
            ],
            child: const MaterialApp(
              locale: Locale('en'),
              supportedLocales: [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Scaffold(body: ContactPage(initialCategory: 'c2', initialSubtype: 'condolence')),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const Key('contactNameField')), 'Mina');
        await t.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
        await t.enterText(find.byKey(const Key('contactMessageField')), 'Prayer request');
        await t.enterText(find.byKey(const Key('deceasedName')), 'Nabil');
        await t.tap(find.byKey(const Key('preferredDate')));
        await t.pumpAndSettle();
        await t.tap(find.text('OK'));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('preferredTime')));
        await t.pumpAndSettle();
        await t.tap(find.text('OK'));
        await t.pumpAndSettle();
        await t.tap(find.byType(CheckboxListTile));
        await t.pump();
        await t.tap(find.byKey(const Key('contactSendButton')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
      }

      await pumpCondolenceAndSubmit(tester);
      await tester.ensureVisible(find.byKey(const Key('deceasedName')));
      await tester.enterText(find.byKey(const Key('deceasedName')), 'Edited');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing, reason: 'edit deceasedName');

      await pumpCondolenceAndSubmit(tester);
      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing, reason: 'pick date');

      await pumpCondolenceAndSubmit(tester);
      await tester.tap(find.byKey(const Key('preferredTime')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsNothing, reason: 'pick time');
    });

    testWidgets('omits contactJumpSocial on mobile when socials section is enabled without social URLs (#48)',
        (tester) async {
      final seed = _loadSeed();
      final emptySocialSettings = ChurchSettings(
        nameAr: seed.settings.nameAr,
        nameEn: seed.settings.nameEn,
        addressAr: seed.settings.addressAr,
        addressEn: seed.settings.addressEn,
        phones: seed.settings.phones,
      );
      const socialsOnlyFeatures = FeatureSettings(sections: {
        Sections.contactInfo: false,
        Sections.socials: true,
        Sections.contactForm: true,
      });
      await _pumpContactPage(
        tester,
        size: const Size(390, 2000),
        settings: emptySocialSettings,
        features: socialsOnlyFeatures,
      );
      expect(find.byKey(const Key('contactJumpSocial')), findsNothing);
      expect(find.byKey(const Key('contactMobileJumpStrip')), findsNothing);

      final withFacebookSettings = ChurchSettings(
        nameAr: seed.settings.nameAr,
        nameEn: seed.settings.nameEn,
        addressAr: seed.settings.addressAr,
        addressEn: seed.settings.addressEn,
        phones: seed.settings.phones,
        facebook: 'https://facebook.com/church',
      );
      await _pumpContactPage(
        tester,
        size: const Size(390, 2000),
        settings: withFacebookSettings,
        features: socialsOnlyFeatures,
      );
      expect(find.byKey(const Key('contactJumpSocial')), findsOneWidget);
    });
  });
}
