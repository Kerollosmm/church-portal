import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingRepo extends SeedRepository with ContactSubmitService {
  final List<Map<String, dynamic>> submitted = [];
  _RecordingRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    submitted.add(Map<String, dynamic>.from(payload));
    return ContactSubmitResult.sent;
  }
}

class _FormPumpConfig {
  final Locale locale;
  final Size size;
  final bool disableAnimations;
  final ScrollController? scrollController;
  final bool weddingBookingOff;
  final ContentRepository? repo;

  const _FormPumpConfig({
    this.locale = const Locale('ar'),
    this.size = const Size(400, 1200),
    this.disableAnimations = false,
    this.scrollController,
    this.weddingBookingOff = false,
    this.repo,
  });
}

const _arLabels = <String, String>{
  'name': 'الاسم *',
  'phone': 'رقم الموبايل',
  'phoneReq': 'رقم الموبايل *',
  'email': 'البريد الإلكتروني',
  'emailOpt': 'البريد الإلكتروني (اختياري)',
  'message': 'رسالتك *',
  'hallBooking': 'حجز قاعة',
  'occasion': 'نوع المناسبة *',
  'preferredDate': 'التاريخ المفضل *',
  'summary': 'يرجى مراجعة الحقول المطلوبة أعلاه',
};

const _enLabels = <String, String>{
  'name': 'Name *',
  'phone': 'Mobile number',
  'phoneReq': 'Mobile number *',
  'email': 'Email',
  'emailOpt': 'Email (optional)',
  'message': 'Your message *',
  'hallBooking': 'Hall booking',
  'occasion': 'Occasion *',
  'preferredDate': 'Preferred date *',
  'summary': 'Please review the required fields above',
};

const _responsiveCases = <(double, Locale)>[
  (320, Locale('ar')),
  (320, Locale('en')),
  (400, Locale('ar')),
  (400, Locale('en')),
  (1400, Locale('ar')),
  (1400, Locale('en')),
];

SeedData _seed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<void> _pumpContactForm(
  WidgetTester tester, [
  _FormPumpConfig config = const _FormPumpConfig(),
]) async {
  tester.view.physicalSize = config.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(config.repo ?? SeedRepository(_seed())),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
        if (config.weddingBookingOff)
          featuresProvider.overrideWithValue(const FeatureSettings(weddingBookingOff: true)),
      ],
      child: MaterialApp(
        locale: config.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: config.disableAnimations),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: config.scrollController,
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: ContactForm(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _verifyInitialAndBasicClearing(WidgetTester tester, Finder fields) async {
  final form = find.byType(ContactForm);
  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();

  expect(find.text('اكتب اسمك'), findsOneWidget);
  expect(find.byKey(const Key('contactMethodError')), findsOneWidget);
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
  expect(find.text('اكتب رسالتك'), findsOneWidget);
  expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
  expect(find.descendant(of: form, matching: find.byIcon(Icons.error_outline)), findsNothing);
  expect(tester.widget<TextField>(fields.at(1)).decoration?.errorText, isNull);

  await tester.enterText(fields.at(0), 'مينا');
  await tester.pump();
  expect(find.text('اكتب اسمك'), findsNothing);
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
  expect(find.text('اكتب رسالتك'), findsOneWidget);

  await tester.enterText(fields.at(1), '010');
  await tester.pump();
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsNothing);
}

Future<void> _verifyInvalidAndSharedContactClearing(WidgetTester tester, Finder fields) async {
  await tester.enterText(fields.at(2), 'not-an-email');
  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();
  expect(find.text('رقم مصري غير صحيح (مثال: 01012345678)'), findsOneWidget);
  expect(find.text('بريد إلكتروني غير صحيح'), findsOneWidget);

  await tester.enterText(fields.at(1), '01012345678');
  await tester.pumpAndSettle();
  expect(find.text('رقم مصري غير صحيح (مثال: 01012345678)'), findsNothing);
  expect(find.text('بريد إلكتروني غير صحيح'), findsOneWidget);

  await tester.enterText(fields.at(2), 'mina@example.com');
  await tester.pump();
  expect(find.text('بريد إلكتروني غير صحيح'), findsNothing);

  await tester.enterText(fields.at(3), 'أريد الاستفسار عن موعد القداس');
  await tester.pumpAndSettle();
  expect(find.text('اكتب رسالتك'), findsNothing);

  await tester.enterText(fields.at(1), '');
  await tester.enterText(fields.at(2), '');
  await tester.tap(find.byType(CheckboxListTile));
  await tester.pump();
  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
  expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);

  await tester.enterText(fields.at(2), 'a@b.co');
  await tester.pump();
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsNothing);
  expect(find.byKey(const Key('contactValidationSummary')), findsNothing);
}

Future<double> _scrollToBottomAndSubmit(WidgetTester tester, ScrollController controller) async {
  controller.jumpTo(controller.position.maxScrollExtent);
  await tester.pumpAndSettle();
  final beforeOffset = controller.offset;
  expect(beforeOffset, greaterThan(0));
  await tester.tap(find.byKey(const Key('contactSendButton')));
  return beforeOffset;
}

Future<void> _verifyScrollToFirstInvalid(WidgetTester tester) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await _pumpContactForm(
    tester,
    _FormPumpConfig(size: const Size(360, 420), scrollController: controller),
  );

  final beforeOffset = await _scrollToBottomAndSubmit(tester, controller);
  await tester.pumpAndSettle();

  expect(controller.offset, lessThan(beforeOffset));
  final summary = find.byKey(const Key('contactValidationSummary'));
  expect(summary, findsOneWidget);
  expect(
    find.ancestor(
      of: summary,
      matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true),
    ),
    findsOneWidget,
  );
  expect(find.descendant(of: find.byType(ContactForm), matching: find.byIcon(Icons.error_outline)), findsNothing);
}

Future<void> _verifyScrollToPhoneWithReducedMotion(WidgetTester tester) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await _pumpContactForm(
    tester,
    _FormPumpConfig(
      locale: const Locale('en'),
      size: const Size(360, 420),
      disableAnimations: true,
      scrollController: controller,
    ),
  );

  final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
  await tester.enterText(fields.at(0), 'Mina Adel');
  await tester.pump();

  final beforeOffset = await _scrollToBottomAndSubmit(tester, controller);
  await tester.pump();
  await tester.pump();

  expect(controller.offset, lessThan(beforeOffset));
  expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
  expect(find.text(_enLabels['summary']!), findsOneWidget);
}

Future<void> _verifyLabelParity(WidgetTester tester, Locale locale) async {
  final labels = locale.languageCode == 'ar' ? _arLabels : _enLabels;
  await _pumpContactForm(tester, _FormPumpConfig(locale: locale, size: const Size(420, 2000)));

  expect(find.text(labels['name']!), findsOneWidget);
  expect(find.text(labels['phone']!), findsOneWidget);
  expect(find.text(labels['email']!), findsOneWidget);
  expect(find.text(labels['emailOpt']!), findsNothing);
  expect(find.byKey(const Key('contactMethodHint')), findsOneWidget);
  expect(find.text(labels['message']!), findsOneWidget);
  for (final k in const ['contactNameField', 'contactPhoneField', 'contactEmailField', 'contactMessageField']) {
    expect(tester.widget<TextField>(find.byKey(Key(k))).decoration?.hintText, isNull);
  }

  await tester.tap(find.byKey(const Key('contactCategory')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(labels['hallBooking']!).last);
  await tester.pumpAndSettle();

  expect(find.text(labels['occasion']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['preferredDate']!), findsOneWidget);
  expect(find.text(labels['name']!), findsOneWidget);
  expect(find.text(labels['phoneReq']!), findsOneWidget);
  expect(find.text(labels['emailOpt']!), findsOneWidget);
  expect(find.byKey(const Key('contactMethodHint')), findsNothing);
  expect(find.text(labels['message']!), findsOneWidget);
  for (final k in const ['contactNameField', 'contactPhoneField', 'contactEmailField', 'contactMessageField']) {
    expect(tester.widget<TextField>(find.byKey(Key(k))).decoration?.hintText, isNull);
  }
}

Future<void> _verifyResponsiveLayout(WidgetTester tester, double width, Locale locale) async {
  final labels = locale.languageCode == 'ar' ? _arLabels : _enLabels;
  await _pumpContactForm(tester, _FormPumpConfig(locale: locale, size: Size(width, 2000)));

  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(find.byKey(const Key('contactMethodError')), findsOneWidget);
  expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
  expect(find.text(labels['summary']!), findsOneWidget);
}

void _registerInlineErrorClearingTests() {
  group('ContactForm inline error clearing', () {
    testWidgets('clears name, phone, email, message, and shared contact errors on edit', (tester) async {
      await _pumpContactForm(tester, const _FormPumpConfig(size: Size(400, 2000)));
      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await _verifyInitialAndBasicClearing(tester, fields);
      await _verifyInvalidAndSharedContactClearing(tester, fields);
    });
  });
}

void _registerScrollRecoveryTests() {
  group('ContactForm scroll recovery and validation summary', () {
    testWidgets('scrolls back to first invalid field and shows live-region summary', _verifyScrollToFirstInvalid);
    testWidgets(
      'scrolls to phone field on ContactField.contact error with disableAnimations',
      _verifyScrollToPhoneWithReducedMotion,
    );
  });
}

void _registerLabelParityTests() {
  group('ContactForm required and optional label parity', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets(
        'standard and booking categories align required markers and email labels (${locale.languageCode})',
        (tester) => _verifyLabelParity(tester, locale),
      );
    }
  });
}

void _registerResponsiveLayoutTests() {
  group('ContactForm responsive validation layout (320px, 400px, 1400px in RTL & LTR)', () {
    for (final (width, locale) in _responsiveCases) {
      testWidgets(
        'renders errors and summary without overflow at ${width.toInt()}px (${locale.languageCode})',
        (tester) => _verifyResponsiveLayout(tester, width, locale),
      );
    }
  });
}

Future<void> _selectHallBooking(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('contactCategory')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _verifyBlurValidationAndHelperTexts(WidgetTester tester) async {
  await _pumpContactForm(tester, const _FormPumpConfig(size: Size(400, 2000)));
  final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));

  expect(find.text('مثال: 01012345678 أو رقم أرضي (يقبل \u2066\u200E+\u200E20\u2069)'), findsOneWidget);
  expect(find.text('على الأقل 5 أحرف'), findsOneWidget);

  // Blur name with 1 character -> nameTooShort only, no premature message/contact errors.
  await tester.enterText(fields.at(0), 'أ');
  await tester.tap(fields.at(1));
  await tester.pump();
  expect(find.text('الاسم قصير جدًا (على الأقل حرفان)'), findsOneWidget);
  expect(find.text('اكتب رسالتك'), findsNothing);
  expect(find.byKey(const Key('contactMethodError')), findsNothing);

  // Blur empty optional phone and empty optional email -> no format errors.
  await tester.tap(fields.at(2));
  await tester.pump();
  expect(tester.widget<TextField>(fields.at(1)).decoration?.errorText, isNull);

  await tester.tap(fields.at(3));
  await tester.pump();
  expect(tester.widget<TextField>(fields.at(2)).decoration?.errorText, isNull);

  // Blur invalid phone -> Arabic-Indic example error; blur short message -> messageTooShort.
  await tester.enterText(fields.at(1), '0131234567');
  await tester.enterText(fields.at(3), 'أهلا');
  await tester.tap(fields.at(0));
  await tester.pump();
  expect(find.text('رقم مصري غير صحيح (مثال: 01012345678)'), findsOneWidget);
  expect(find.text('الرسالة قصيرة جدًا (على الأقل 5 أحرف)'), findsOneWidget);
}

Future<void> _verifySingleSubtypeAutoSelection(WidgetTester tester) async {
  final repo = _RecordingRepo(_seed());
  await _pumpContactForm(
    tester,
    _FormPumpConfig(size: const Size(400, 2000), weddingBookingOff: true, repo: repo),
  );
  await _selectHallBooking(tester, _arLabels['hallBooking']!);

  expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
  final condolenceChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence')));
  expect(condolenceChip.selected, isTrue);

  // Fill required booking fields without tapping the subtype chip; blur empty phone first to verify required check.
  final nameField = find.byKey(const Key('contactNameField'));
  final phoneField = find.byKey(const Key('contactPhoneField'));
  final msgField = find.byKey(const Key('contactMessageField'));
  await tester.tap(phoneField);
  await tester.tap(nameField);
  await tester.pump();
  expect(find.text('رقم الموبايل مطلوب لطلب الحجز'), findsOneWidget);

  await tester.enterText(find.byKey(const Key('deceasedName')), 'جرجس حنا');
  await tester.enterText(nameField, 'مينا جرجس');
  await tester.enterText(phoneField, '\u200E+20 010\u20131234\u20145678\u200F');
  await tester.enterText(msgField, 'طلب حجز قاعة عزاء يوم الأحد');
  await tester.tap(find.byKey(const Key('preferredDate')));
  await tester.pumpAndSettle();
  final okLabel = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
  await tester.tap(find.text(okLabel));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('preferredTime')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(okLabel));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byType(CheckboxListTile));
  await tester.tap(find.byType(CheckboxListTile));
  await tester.pump();
  await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();

  expect(repo.submitted, hasLength(1));
  expect(repo.submitted.single['bookingType'], 'condolence');
  expect(repo.submitted.single['phone'], '01012345678');
}

Future<void> _verifyMultipleSubtypesRequireExplicitTap(WidgetTester tester) async {
  await _pumpContactForm(tester, const _FormPumpConfig(size: Size(400, 2000)));
  await _selectHallBooking(tester, _arLabels['hallBooking']!);

  final weddingChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-wedding')));
  final condolenceChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-condolence')));
  expect(weddingChip.selected, isFalse);
  expect(condolenceChip.selected, isFalse);

  await tester.tap(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();
  expect(find.text('اختر نوع المناسبة'), findsOneWidget);
}

void _registerBlurAndAutoSubtypeTests() {
  group('ContactForm on-blur validation and single-subtype auto-selection', () {
    testWidgets('validates on blur without premature errors and shows helper texts', _verifyBlurValidationAndHelperTexts);
    testWidgets('auto-selects sole remaining subtype under weddingBookingOff and submits', _verifySingleSubtypeAutoSelection);
    testWidgets('requires explicit subtype tap when two or more subtypes exist', _verifyMultipleSubtypesRequireExplicitTap);
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerInlineErrorClearingTests();
  _registerScrollRecoveryTests();
  _registerLabelParityTests();
  _registerResponsiveLayoutTests();
  _registerBlurAndAutoSubtypeTests();
}
