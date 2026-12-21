import 'package:church_portal/domain/assistant_settings.dart';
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

    test('round-trips persona + inline FAQs and strips embedded newlines', () {
      const faqs = [
        AssistantFaq(question: 'مواعيد القداس الإلهي', answer: 'يومياً من ٧:٠٠ إلى ٩:٠٠ صباحاً.'),
        AssistantFaq(question: 'عنوان الكنيسة\nالفرعي', answer: 'نهاية شارع ٤٥\nالعصافرة قبلي'),
      ];
      final packed = formatAssistantInstructions(persona: 'كن لطيفًا ومختصرًا.', faqs: faqs);
      final parsed = parseAssistantInstructions(packed);
      expect(parsed.persona, 'كن لطيفًا ومختصرًا.');
      expect(parsed.faqs, const [
        AssistantFaq(question: 'مواعيد القداس الإلهي', answer: 'يومياً من ٧:٠٠ إلى ٩:٠٠ صباحاً.'),
        AssistantFaq(question: 'عنوان الكنيسة الفرعي', answer: 'نهاية شارع ٤٥ العصافرة قبلي'),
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
        AssistantFaq(question: 'سؤال أول', answer: 'سطر أول سطر تكميلي'),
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
}
