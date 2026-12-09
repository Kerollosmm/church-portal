import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FormPumpConfig {
  final Locale locale;
  final Size size;
  final bool disableAnimations;
  final ScrollController? scrollController;

  const _FormPumpConfig({
    this.locale = const Locale('ar'),
    this.size = const Size(400, 1200),
    this.disableAnimations = false,
    this.scrollController,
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
        repositoryProvider.overrideWithValue(SeedRepository(_seed())),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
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

  expect(find.text('الاسم من 2 إلى 80 حرفًا'), findsOneWidget);
  expect(find.byKey(const Key('contactMethodError')), findsOneWidget);
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
  expect(find.text('الرسالة من 5 إلى 1000 حرف'), findsOneWidget);
  expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
  expect(find.descendant(of: form, matching: find.byIcon(Icons.error_outline)), findsNothing);
  expect(tester.widget<TextField>(fields.at(1)).decoration?.errorText, isNull);

  await tester.enterText(fields.at(0), 'مينا');
  await tester.pump();
  expect(find.text('الاسم من 2 إلى 80 حرفًا'), findsNothing);
  expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
  expect(find.text('الرسالة من 5 إلى 1000 حرف'), findsOneWidget);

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
  await tester.pump();
  expect(find.text('رقم مصري غير صحيح (مثال: 01012345678)'), findsNothing);
  expect(find.text('بريد إلكتروني غير صحيح'), findsOneWidget);

  await tester.enterText(fields.at(2), 'mina@example.com');
  await tester.pump();
  expect(find.text('بريد إلكتروني غير صحيح'), findsNothing);

  await tester.enterText(fields.at(3), 'أريد الاستفسار عن موعد القداس');
  await tester.pump();
  expect(find.text('الرسالة من 5 إلى 1000 حرف'), findsNothing);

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

  expect(find.widgetWithText(TextField, labels['name']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['phone']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['email']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['emailOpt']!), findsNothing);
  expect(find.byKey(const Key('contactMethodHint')), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['message']!), findsOneWidget);

  await tester.tap(find.byKey(const Key('contactCategory')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(labels['hallBooking']!).last);
  await tester.pumpAndSettle();

  expect(find.text(labels['occasion']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['preferredDate']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['name']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['phoneReq']!), findsOneWidget);
  expect(find.widgetWithText(TextField, labels['emailOpt']!), findsOneWidget);
  expect(find.byKey(const Key('contactMethodHint')), findsNothing);
  expect(find.widgetWithText(TextField, labels['message']!), findsOneWidget);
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

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerInlineErrorClearingTests();
  _registerScrollRecoveryTests();
  _registerLabelParityTests();
  _registerResponsiveLayoutTests();
}
