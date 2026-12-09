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

SeedData _seed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<void> _pumpContactForm(
  WidgetTester tester, {
  Locale locale = const Locale('ar'),
  Size size = const Size(400, 1200),
  bool disableAnimations = false,
  ScrollController? scrollController,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seed())),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scrollController,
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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('ContactForm inline error clearing', () {
    testWidgets('clears name, phone, email, message, and shared contact errors on edit', (tester) async {
      await _pumpContactForm(tester, locale: const Locale('ar'), size: const Size(400, 2000));

      final form = find.byType(ContactForm);
      final fields = find.descendant(of: form, matching: find.byType(TextField));
      // 0: name, 1: phone, 2: email, 3: message
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      // Validation errors appear and summary is visible (without Icons.error_outline).
      expect(find.text('الاسم من 2 إلى 80 حرفًا'), findsOneWidget);
      expect(find.byKey(const Key('contactMethodError')), findsOneWidget);
      expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
      expect(find.text('الرسالة من 5 إلى 1000 حرف'), findsOneWidget);
      expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
      expect(find.descendant(of: form, matching: find.byIcon(Icons.error_outline)), findsNothing);

      // Shared contact error is NOT bound to _phone's InputDecoration.errorText.
      expect(tester.widget<TextField>(fields.at(1)).decoration?.errorText, isNull);

      // Editing name clears only the name error.
      await tester.enterText(fields.at(0), 'مينا');
      await tester.pump();
      expect(find.text('الاسم من 2 إلى 80 حرفًا'), findsNothing);
      expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsOneWidget);
      expect(find.text('الرسالة من 5 إلى 1000 حرف'), findsOneWidget);

      // Editing phone clears the shared contact error.
      await tester.enterText(fields.at(1), '010');
      await tester.pump();
      expect(find.text('أدخل رقم الموبايل أو البريد الإلكتروني'), findsNothing);

      // Submit again with invalid phone and invalid email to test individual phone/email clearing.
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

      // Editing message clears the message error.
      await tester.enterText(fields.at(3), 'أريد الاستفسار عن موعد القداس');
      await tester.pump();
      expect(find.text('الرسالة من 5 إلى 1000 حرف'), findsNothing);

      // Clearing phone & email and submitting again produces shared contact error; editing email clears it.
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
    });
  });

  group('ContactForm scroll recovery and validation summary', () {
    testWidgets('scrolls back to first invalid field and shows live-region summary', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await _pumpContactForm(
        tester,
        locale: const Locale('ar'),
        size: const Size(360, 420),
        scrollController: controller,
      );

      // Scroll down to the send button so the name field is off-screen above.
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final beforeOffset = controller.offset;
      expect(beforeOffset, greaterThan(0));

      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      // Scroll recovery moved the viewport back toward the first invalid field (name).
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
    });

    testWidgets('scrolls to phone field on ContactField.contact error with disableAnimations', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await _pumpContactForm(
        tester,
        locale: const Locale('en'),
        size: const Size(360, 420),
        disableAnimations: true,
        scrollController: controller,
      );

      // Fill valid name so the first invalid field is ContactField.contact (mapped to phone).
      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await tester.enterText(fields.at(0), 'Mina Adel');
      await tester.pump();

      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final beforeOffset = controller.offset;
      expect(beforeOffset, greaterThan(0));

      await tester.tap(find.byKey(const Key('contactSendButton')));
      // With disableAnimations: true, Scrollable.ensureVisible completes immediately on post-frame.
      await tester.pump();
      await tester.pump();

      expect(controller.offset, lessThan(beforeOffset));
      expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
      expect(find.text('Please review the required fields above'), findsOneWidget);
    });
  });

  group('ContactForm required and optional label parity', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      final isAr = locale.languageCode == 'ar';
      testWidgets('standard and booking categories align required markers and email labels (${locale.languageCode})',
          (tester) async {
        await _pumpContactForm(tester, locale: locale, size: const Size(420, 2000));

        // Standard (General inquiry) category.
        expect(find.widgetWithText(TextField, isAr ? 'الاسم *' : 'Name *'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'رقم الموبايل' : 'Mobile number'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'البريد الإلكتروني' : 'Email'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'البريد الإلكتروني (اختياري)' : 'Email (optional)'), findsNothing);
        expect(find.byKey(const Key('contactMethodHint')), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'رسالتك *' : 'Your message *'), findsOneWidget);

        // Switch to Hall booking category.
        await tester.tap(find.byKey(const Key('contactCategory')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(isAr ? 'حجز قاعة' : 'Hall booking').last);
        await tester.pumpAndSettle();

        expect(find.text(isAr ? 'نوع المناسبة *' : 'Occasion *'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'التاريخ المفضل *' : 'Preferred date *'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'الاسم *' : 'Name *'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'رقم الموبايل *' : 'Mobile number *'), findsOneWidget);
        expect(find.widgetWithText(TextField, isAr ? 'البريد الإلكتروني (اختياري)' : 'Email (optional)'), findsOneWidget);
        expect(find.byKey(const Key('contactMethodHint')), findsNothing);
        expect(find.widgetWithText(TextField, isAr ? 'رسالتك *' : 'Your message *'), findsOneWidget);
      });
    }
  });

  group('ContactForm responsive validation layout (320px, 400px, 1400px in RTL & LTR)', () {
    for (final width in const [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('renders errors and summary without overflow at ${width.toInt()}px (${locale.languageCode})',
            (tester) async {
          await _pumpContactForm(tester, locale: locale, size: Size(width, 2000));

          await tester.tap(find.byKey(const Key('contactSendButton')));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('contactMethodError')), findsOneWidget);
          expect(find.byKey(const Key('contactValidationSummary')), findsOneWidget);
          expect(
            find.text(
              locale.languageCode == 'ar'
                  ? 'يرجى مراجعة الحقول المطلوبة أعلاه'
                  : 'Please review the required fields above',
            ),
            findsOneWidget,
          );
        });
      }
    }
  });
}
