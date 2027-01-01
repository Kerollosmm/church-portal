import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/assistant_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('ADR-199 pure-Dart inline FAQ codec', () {
    test('empty and legacy instructions without FAQ heading parse cleanly', () {
      expect(parseAssistantInstructions(''), (persona: '', faqs: const <AssistantFaq>[]));
      expect(
        parseAssistantInstructions('Be warm and concise.'),
        (persona: 'Be warm and concise.', faqs: const <AssistantFaq>[]),
      );
    });

    test('round-trips persona + inline FAQs preserving answer newlines while flattening question newlines', () {
      const faqs = [
        AssistantFaq(question: 'مواعيد القداس الإلهي', answer: 'يومياً من ٧:٠٠ إلى ٩:٠٠ صباحاً.'),
        AssistantFaq(question: 'عنوان الكنيسة\nالفرعي', answer: 'نهاية شارع ٤٥\nالعصافرة قبلي'),
      ];
      final packed = formatAssistantInstructions(persona: 'كن لطيفًا ومختصرًا.', faqs: faqs);
      final parsed = parseAssistantInstructions(packed);
      expect(parsed.persona, 'كن لطيفًا ومختصرًا.');
      expect(parsed.faqs, const [
        AssistantFaq(question: 'مواعيد القداس الإلهي', answer: 'يومياً من ٧:٠٠ إلى ٩:٠٠ صباحاً.'),
        AssistantFaq(question: 'عنوان الكنيسة الفرعي', answer: 'نهاية شارع ٤٥\nالعصافرة قبلي'),
      ]);
    });

    test('caps inline FAQs at AssistantLimits.maxFaqs (15)', () {
      final many = [
        for (var i = 0; i < 20; i++) AssistantFaq(question: 'Q$i', answer: 'A$i'),
      ];
      final packed = formatAssistantInstructions(persona: '', faqs: many);
      final parsed = parseAssistantInstructions(packed);
      expect(parsed.faqs, hasLength(AssistantLimits.maxFaqs));
      expect(parsed.faqs.last.question, 'Q14');
    });

    test('effectiveInstructions prepends defaultInstructions when only FAQs are set', () {
      final packed = formatAssistantInstructions(
        persona: '',
        faqs: const [AssistantFaq(question: 'مواعيد القداس', answer: '٧ صباحاً')],
      );
      final settings = AssistantSettings.fromMap({'instructions': packed});
      expect(settings.faqs, hasLength(1));
      expect(settings.effectiveInstructions, startsWith(AssistantSettings.defaultInstructions));
      expect(settings.effectiveInstructions, contains('مواعيد القداس'));
    });

    test('handles bare س: lines, continuation lines, and ignores stray ج: lines before first question', () {
      const raw = 'Persona\n\n## الأسئلة الشائعة\n'
          'ج: ignored before any question\n'
          'س: سؤال أول\n'
          'ج: سطر أول\n'
          'سطر تكميلي\n'
          '- س:   \n'
          '- س: سؤال ثاني\n'
          '  ج: إجابة ثانية\n';
      final parsed = parseAssistantInstructions(raw);
      expect(parsed.persona, 'Persona');
      expect(parsed.faqs, const [
        AssistantFaq(question: 'سؤال أول', answer: 'سطر أول\nسطر تكميلي'),
        AssistantFaq(question: 'سؤال ثاني', answer: 'إجابة ثانية'),
      ]);
    });
  });

  group('ADR-199 AssistantAdminScreen progressive disclosure & role isolation', () {
    const allowedEditorKeys = {
      'welcomeAr',
      'welcomeEn',
      'showSuggestions',
      'suggestionsAr',
      'suggestionsEn',
      'instructions',
      'topics',
      'refusalAr',
      'refusalEn',
      'faithReplyAr',
      'faithReplyEn',
      'mentionUnconfirmed',
    };

    testWidgets('editor sees Welcome + FAQs open, Style collapsed, NO technical card, and zero technical jargon',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': true, 'sections': {'assistant': true}},
        'settings/assistant': {
          'model': 'gemini-3.1-flash-lite',
          'perDay': 5,
          'welcomeAr': 'أهلًا بك في الكنيسة',
          'instructions': formatAssistantInstructions(
            persona: '',
            faqs: const [AssistantFaq(question: 'مواعيد القداس', answer: '٧ صباحاً')],
          ),
        },
      });

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: AssistantAdminScreen(repo: repo, isOwner: false)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Welcome & FAQs cards are rendered and expanded by default.
      expect(find.byKey(const ValueKey('groupCard-assistantWelcome')), findsOneWidget);
      expect(find.byKey(const ValueKey('groupCard-assistantFaqs')), findsOneWidget);
      expect(find.byKey(const ValueKey('groupCard-assistantStyle')), findsOneWidget);
      // Owner-only technical card is completely hidden from non-owner editors.
      expect(find.byKey(const ValueKey('groupCard-assistantTechnical')), findsNothing);
      // Existing FAQ row is visible right away.
      expect(find.byKey(const Key('faq-q-0')), findsOneWidget);
      expect(find.byKey(const Key('faq-a-0')), findsOneWidget);

      // Expand style group too and verify zero technical jargon anywhere in editor UI.
      await tester.ensureVisible(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.tap(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.pumpAndSettle();

      final jargon = RegExp(r'(Gemini|Firebase|AI Logic|regex|gemini-)', caseSensitive: false);
      for (final w in tester.widgetList<Text>(find.byType(Text))) {
        final text = w.data ?? '';
        expect(jargon.hasMatch(text), isFalse, reason: 'Editor saw technical jargon: "$text"');
      }
    });

    testWidgets('editor saves welcome + inline FAQ row with ONLY editor-allowed keys (no owner keys, no faqs key)',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {
            'model': 'gemini-3.1-flash-lite',
            'perDay': 4,
            'welcomeAr': 'ترحيب قديم',
          },
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (d) async => savedPayload = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Add a FAQ row and fill question + answer.
      await tester.ensureVisible(find.byKey(const Key('faq-add-row')));
      await tester.tap(find.byKey(const Key('faq-add-row')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('faq-q-0')), 'كيف أحجز قداس؟');
      await tester.enterText(find.byKey(const Key('faq-a-0')), 'من خلال صفحة التواصل في الموقع.');
      await tester.pumpAndSettle();

      // Save and inspect exact payload.
      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(savedPayload, isNotNull);
      expect(savedPayload!.containsKey('faqs'), isFalse);
      expect(savedPayload!.keys.every(allowedEditorKeys.contains), isTrue, reason: 'Payload: $savedPayload');
      expect(savedPayload!.keys.any(ownerOnlyAssistantRevisionKeys.contains), isFalse);
      expect(savedPayload!['instructions'], contains('كيف أحجز قداس؟'));
      expect(savedPayload!['instructions'], contains('من خلال صفحة التواصل في الموقع.'));
    });

    testWidgets('owner sees collapsed technical accordion, can expand it and save technical fields', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {'perDay': 3},
          docId: 'assistant',
          popOnSave: false,
          isOwner: true,
          onSave: (d) async => savedPayload = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('groupCard-assistantTechnical')), findsOneWidget);
      // Collapsed by default: exceptionalSeasons chips are not visible yet.
      expect(find.byKey(const ValueKey('choice-exceptionalSeasons-holy_week')), findsNothing);

      // Expand owner-only accordion.
      await tester.ensureVisible(find.byKey(const ValueKey('group-assistantTechnical')));
      await tester.tap(find.byKey(const ValueKey('group-assistantTechnical')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('choice-exceptionalSeasons-holy_week')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('choice-exceptionalSeasons-apostles')));
      await tester.tap(find.byKey(const ValueKey('choice-exceptionalSeasons-apostles')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(savedPayload, isNotNull);
      expect(savedPayload!['exceptionalSeasons'], contains('apostles'));
    });

    testWidgets('renders cleanly across 320 / 400 / 1400 px in RTL (ar) and LTR (en) with zero overflow',
        (tester) async {
      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': true, 'sections': {'assistant': true}},
        'settings/assistant': {
          'welcomeAr': 'سلام ونعمة! أهلاً بك في بوابة كنيستنا.',
          'welcomeEn': 'Peace and grace! Welcome to our church portal.',
          'showSuggestions': true,
          'suggestionsAr': 'ما هي مواعيد القداسات؟\nكيف أحجز موعداً؟',
          'instructions': formatAssistantInstructions(
            persona: '',
            faqs: const [
              AssistantFaq(question: 'مواعيد القداس الإلهي', answer: 'يقام القداس يومياً من ٧:٠٠ حتى ٩:٠٠ صباحاً.'),
              AssistantFaq(question: 'عنوان الكنيسة', answer: 'نهاية شارع ٤٥، العصافرة قبلي، الإسكندرية.'),
            ],
          ),
        },
      });

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          tester.view.physicalSize = Size(width, 1200);
          tester.view.devicePixelRatio = 1;

          await tester.pumpWidget(adminTestApp(
            Scaffold(
              key: ValueKey('resp-$width-${locale.languageCode}'),
              body: AssistantAdminScreen(repo: repo, isOwner: true),
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow/exception at ${width}px (${locale.languageCode})',
          );
        }
      }
      addTearDown(tester.view.reset);
    });
  });

  group('Solution A: FAQ budget meter, multiline answers, Arabic presets & starter templates', () {
    final jargonRe = RegExp(r'(Gemini|Firebase|AI Logic|regex|gemini-)', caseSensitive: false);
    final englishWordRe = RegExp(r'[A-Za-z]{3,}');

    test('tone presets are everyday Arabic with zero English prose/jargon while defaultInstructions stays unchanged', () {
      expect(assistantTonePresets, hasLength(3));
      expect(AssistantSettings.defaultInstructions, startsWith('You are the friendly information desk'));
      for (final preset in assistantTonePresets) {
        expect(preset.instructions.trim(), isNotEmpty);
        expect(englishWordRe.hasMatch(preset.instructions), isFalse, reason: 'English prose in ${preset.id}');
        expect(jargonRe.hasMatch(preset.instructions), isFalse, reason: 'Technical jargon in ${preset.id}');
      }
    });

    test('starter FAQ templates are valid everyday-Arabic Coptic parish templates within limits', () {
      expect(assistantStarterFaqTemplates.length, inInclusiveRange(3, 4));
      for (final t in assistantStarterFaqTemplates) {
        expect(t.question.trim(), isNotEmpty);
        expect(t.answer.trim(), isNotEmpty);
        expect(t.question.length, lessThanOrEqualTo(AssistantLimits.faqQuestionMax));
        expect(t.answer.length, lessThanOrEqualTo(AssistantLimits.faqAnswerMax));
        expect(englishWordRe.hasMatch('${t.question} ${t.answer}'), isFalse);
        expect(jargonRe.hasMatch('${t.question} ${t.answer}'), isFalse);
      }
    });

    testWidgets('empty state shows 1-tap Arabic starter templates, inserts row, marks dirty, and hides empty state',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {},
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (d) async => savedPayload = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('faq-empty-state')), findsOneWidget);
      expect(find.byKey(const Key('faq-starter-0')), findsOneWidget);
      expect(find.byKey(const Key('faq-add-row')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('faq-starter-0')));
      await tester.tap(find.byKey(const Key('faq-starter-0')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('faq-empty-state')), findsNothing);
      final qText = tester.widget<EditableText>(
        find.descendant(of: find.byKey(const Key('faq-q-0')), matching: find.byType(EditableText)),
      );
      final aText = tester.widget<EditableText>(
        find.descendant(of: find.byKey(const Key('faq-a-0')), matching: find.byType(EditableText)),
      );
      expect(qText.controller.text, assistantStarterFaqTemplates.first.question);
      expect(aText.controller.text, assistantStarterFaqTemplates.first.answer);

      // Verify multiline config on faq-a-0.
      final aField = tester.widget<TextField>(
        find.descendant(of: find.byKey(const Key('faq-a-0')), matching: find.byType(TextField)),
      );
      expect(aField.minLines, 2);
      expect(aField.maxLines, 5);
      expect(aField.keyboardType, TextInputType.multiline);
      expect(aField.maxLength, AssistantLimits.faqAnswerMax);

      // Enter a multiline answer and verify lossless packing with no top-level faqs key.
      await tester.enterText(find.byKey(const Key('faq-a-0')), 'السطر الأول\nالسطر الثاني');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(savedPayload, isNotNull);
      expect(savedPayload!.containsKey('faqs'), isFalse);
      expect(savedPayload!['instructions'], contains('  ج: السطر الأول\n    السطر الثاني'));
      expect(parseAssistantInstructions('${savedPayload!['instructions']}').faqs.single.answer, 'السطر الأول\nالسطر الثاني');
    });

    testWidgets('multiline FAQ answer updates live budget meter and survives DocEditor reload', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {},
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (d) async => savedPayload = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('faq-add-row')));
      await tester.tap(find.byKey(const Key('faq-add-row')));
      await tester.pumpAndSettle();

      const q = 'خطوات الحجز';
      const multiA = '- افتح صفحة التواصل\n- اختر القاعة والموعد\n- أرسل الطلب';
      await tester.enterText(find.byKey(const Key('faq-q-0')), q);
      await tester.enterText(find.byKey(const Key('faq-a-0')), multiA);
      await tester.pumpAndSettle();

      final expectedLen = formatAssistantInstructions(
        persona: '',
        faqs: const [AssistantFaq(question: q, answer: multiA)],
      ).length;
      final meter = tester.widget<Text>(find.byKey(const Key('assistant-budget-count-assistantFaqs'))).data ?? '';
      expect(meter, contains(formatWesternBidi('$expectedLen / 4000')));

      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      // Reload a fresh DocEditor with the saved Firestore payload and verify multiline text is intact.
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('reloaded-editor'),
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: savedPayload!,
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final reloadedAnswer = tester.widget<EditableText>(
        find.descendant(of: find.byKey(const Key('faq-a-0')), matching: find.byType(EditableText)),
      );
      expect(reloadedAnswer.controller.text, multiA);
    });

    testWidgets('live combined budget updates across FAQ edits, tone presets, and row deletes with BiDi numerals',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {},
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Expand style group so both budget meters are visible.
      await tester.ensureVisible(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.tap(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('assistant-budget-assistantFaqs')), findsOneWidget);
      expect(find.byKey(const Key('assistant-budget-assistantStyle')), findsOneWidget);

      String countFor(String group) =>
          tester.widget<Text>(find.byKey(Key('assistant-budget-count-$group'))).data ?? '';

      expect(countFor('assistantFaqs'), contains(formatWesternBidi('0 / 4000')));
      expect(countFor('assistantStyle'), contains(formatWesternBidi('0 / 4000')));

      // Tap Arabic tone preset chip and verify both meters update to exact packed length.
      final preset = assistantTonePresets.first;
      await tester.ensureVisible(find.byKey(ValueKey('tone-preset-${preset.id}')));
      await tester.tap(find.byKey(ValueKey('tone-preset-${preset.id}')));
      await tester.pumpAndSettle();

      final expectedAfterPreset = formatAssistantInstructions(persona: preset.instructions, faqs: const []).length;
      expect(countFor('assistantFaqs'), contains(formatWesternBidi('$expectedAfterPreset / 4000')));
      expect(countFor('assistantStyle'), contains(formatWesternBidi('$expectedAfterPreset / 4000')));

      // Insert a starter FAQ and verify combined packed length updates on both cards.
      await tester.ensureVisible(find.byKey(const Key('faq-starter-0')));
      await tester.tap(find.byKey(const Key('faq-starter-0')));
      await tester.pumpAndSettle();

      final starter = assistantStarterFaqTemplates.first;
      final expectedAfterStarter = formatAssistantInstructions(
        persona: preset.instructions,
        faqs: [starter],
      ).length;
      expect(countFor('assistantFaqs'), contains(formatWesternBidi('$expectedAfterStarter / 4000')));
      expect(countFor('assistantStyle'), contains(formatWesternBidi('$expectedAfterStarter / 4000')));

      // Remove FAQ row and verify meter returns to preset-only length.
      await tester.ensureVisible(find.byKey(const Key('faq-remove-0')));
      await tester.tap(find.byKey(const Key('faq-remove-0')));
      await tester.pumpAndSettle();

      expect(countFor('assistantFaqs'), contains(formatWesternBidi('$expectedAfterPreset / 4000')));
      expect(countFor('assistantStyle'), contains(formatWesternBidi('$expectedAfterPreset / 4000')));
    });

    testWidgets('shows approaching and over-4000 live budget warning while Save still blocks overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      final nearCapPersona = 'أ' * 3450;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: {'instructions': nearCapPersona},
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (d) async => savedPayload = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Approaching limit (>= 85%, <= 4000): warning hint shown on FAQ card.
      expect(find.byKey(const Key('assistant-budget-warning-assistantFaqs')), findsOneWidget);

      // Push combined length over 4,000 by updating instructions + adding a starter FAQ.
      await tester.ensureVisible(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.tap(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.pumpAndSettle();
      final longPersona = 'أ' * 3950;
      await tester.enterText(find.byKey(const ValueKey('field-instructions')), longPersona);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('faq-starter-0')));
      await tester.tap(find.byKey(const Key('faq-starter-0')));
      await tester.pumpAndSettle();

      final overLen = formatAssistantInstructions(
        persona: longPersona,
        faqs: [assistantStarterFaqTemplates.first],
      ).length;
      final excess = overLen - AssistantLimits.instructionsMax;
      expect(excess, greaterThan(0));

      final warnText =
          tester.widget<Text>(find.byKey(const Key('assistant-budget-warning-assistantFaqs'))).data ?? '';
      expect(warnText, contains(formatWesternBidi('$excess')));

      // Save must still reject overflow with assistantInstructionsTooLong.
      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(savedPayload, isNull);
    });

    testWidgets('scrolls top save-error banner into view when saving over 4,000 characters while scrolled down',
        (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: {'instructions': 'أ' * 3950},
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (d) async => savedPayload = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Add a starter FAQ so packed instructions exceed 4,000 characters.
      await tester.ensureVisible(find.byKey(const Key('faq-starter-0')));
      await tester.tap(find.byKey(const Key('faq-starter-0')));
      await tester.pumpAndSettle();

      // Scroll far down so the top of the editor is off-screen.
      final scrollView = find.byType(SingleChildScrollView).first;
      final scrollableState = tester.state<ScrollableState>(
        find.descendant(of: scrollView, matching: find.byType(Scrollable)).first,
      );
      scrollableState.position.jumpTo(scrollableState.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(scrollableState.position.pixels, greaterThan(0));

      // Attempt to save: must block save, show editor-save-error, and scroll back to top (offset 0).
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(savedPayload, isNull);
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(scrollableState.position.pixels, 0);
    });

    testWidgets('empty FAQ starter state renders cleanly across 320 / 400 / 1400 px in RTL with zero overflow',
        (tester) async {
      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': false, 'sections': {'assistant': true}},
        'settings/assistant': const {},
      });

      for (final width in [320.0, 400.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 1400);
        tester.view.devicePixelRatio = 1;

        await tester.pumpWidget(adminTestApp(
          Scaffold(
            key: ValueKey('empty-resp-$width'),
            body: AssistantAdminScreen(repo: repo, isOwner: false),
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('faq-empty-state')), findsOneWidget);
        expect(find.byKey(const Key('assistant-budget-assistantFaqs')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'Overflow at ${width}px RTL empty state');
      }
      addTearDown(tester.view.reset);
    });
  });
}
