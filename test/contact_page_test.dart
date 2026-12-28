import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingContactRepo extends SeedRepository with ContactSubmitService {
  final List<Map<String, dynamic>> submitted = [];

  _RecordingContactRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    submitted.add(Map<String, dynamic>.from(payload));
    return ContactSubmitResult.sent;
  }
}

SeedData _seed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<_RecordingContactRepo> _pumpForm(WidgetTester tester, {Locale locale = const Locale('ar')}) async {
  final repo = _RecordingContactRepo(_seed());
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: ContactForm(),
            ),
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

  group('ContactForm honeypot isolation', () {
    testWidgets('honeypot is outside AutofillGroup, excluded from focus/semantics, and skipped by Tab', (tester) async {
      await _pumpForm(tester);

      // Visible fields: name (0), phone (1), email (2), message (3).
      // Honeypot is wrapped in Offstage inside ExcludeSemantics & ExcludeFocus.
      final allFields = find.byType(TextField, skipOffstage: false);
      expect(allFields, findsNWidgets(5));

      final visibleFields = find.byType(TextField);
      expect(visibleFields, findsNWidgets(4));

      final honeypotFinder = allFields.at(4);
      final honeypotField = tester.widget<TextField>(honeypotFinder);
      expect(honeypotField.autofillHints, isNull);
      expect(honeypotField.focusNode?.canRequestFocus, isFalse);
      expect(honeypotField.focusNode?.skipTraversal, isTrue);

      // Must be outside AutofillGroup.
      expect(
        find.ancestor(of: honeypotFinder, matching: find.byType(AutofillGroup, skipOffstage: false)),
        findsNothing,
      );
      expect(
        find.ancestor(of: honeypotFinder, matching: find.byType(ExcludeFocus, skipOffstage: false)),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.ancestor(of: honeypotFinder, matching: find.byType(ExcludeSemantics, skipOffstage: false)),
        findsAtLeastNWidgets(1),
      );

      // Focus the message field (index 3) and press Tab: focus must move past
      // the honeypot to the consent checkbox, never to the honeypot.
      await tester.tap(visibleFields.at(3));
      await tester.pump();
      expect(honeypotField.focusNode?.hasFocus, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(honeypotField.focusNode?.hasFocus, isFalse);
    });

    testWidgets('submitting visible fields reaches repository and clears honeypot', (tester) async {
      final repo = await _pumpForm(tester);

      final visibleFields = find.byType(TextField);
      await tester.enterText(visibleFields.at(0), 'مينا جرجس');
      await tester.enterText(visibleFields.at(1), '01234567890');
      await tester.enterText(visibleFields.at(3), 'سؤال بخصوص مواعيد الخدمة');
      await tester.pump();

      final consentBox = find.byType(CheckboxListTile);
      await tester.ensureVisible(consentBox);
      await tester.tap(consentBox);
      await tester.pump();

      final sendBtn = find.byKey(const Key('contactSendButton'));
      await tester.ensureVisible(sendBtn);
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();

      expect(repo.submitted, hasLength(1));
      expect(repo.submitted.single['message'], 'سؤال بخصوص مواعيد الخدمة');

      final honeypotField = tester.widget<TextField>(find.byKey(const Key('contactHoneypot'), skipOffstage: false));
      expect(honeypotField.controller?.text, isEmpty);
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
    });
  });

  group('ContactForm preferredDate hint and direction (AR & EN)', () {
    testWidgets('shows localized Arabic hint in RTL when empty and switches to LTR when a date is picked',
        (tester) async {
      await _pumpForm(tester, locale: const Locale('ar'));

      await tester.tap(find.byKey(const ValueKey('category-c2')));
      await tester.pumpAndSettle();

      final dateFieldBefore = tester.widget<TextField>(find.byKey(const Key('preferredDate')));
      expect(dateFieldBefore.decoration?.hintText, 'اختر التاريخ');
      expect(dateFieldBefore.textDirection, isNull);

      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      final okLabel = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
      await tester.tap(find.text(okLabel));
      await tester.pumpAndSettle();

      final dateFieldAfter = tester.widget<TextField>(find.byKey(const Key('preferredDate')));
      expect(dateFieldAfter.controller?.text, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      expect(dateFieldAfter.textDirection, TextDirection.ltr);
    });

    testWidgets('keeps YYYY-MM-DD hint in English', (tester) async {
      await _pumpForm(tester, locale: const Locale('en'));

      await tester.tap(find.byKey(const ValueKey('category-c2')));
      await tester.pumpAndSettle();

      final dateField = tester.widget<TextField>(find.byKey(const Key('preferredDate')));
      expect(dateField.decoration?.hintText, 'YYYY-MM-DD');
      expect(dateField.textDirection, isNull);
    });
  });
}
