import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/assistant_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

FieldDef _assistantField(String key) => assistantSettingsDoc.fields.firstWhere((f) => f.key == key);

GoRouter _buildAssistantRouter(TestAdminBackend repo, UnsavedGuardRegistry registry) => GoRouter(
      initialLocation: '/admin',
      routes: [
        GoRoute(
          path: '/admin',
          builder: (_, _) => UnsavedGuardScope(
            registry: registry,
            child: Scaffold(body: AssistantAdminScreen(repo: repo, isOwner: true, appCheckActive: true)),
          ),
        ),
        GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: Text('ASK_ROUTE'))),
      ],
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('ADR-217 assistant field & cross-field validators', () {
    test('rejects retired Gemini 1.x/2.x models while accepting blank and non-retired models', () {
      final f = _assistantField('model');
      final results = {
        for (final m in ['', 'gemini-3.1-flash-lite', 'gemini-10-flash', 'gemini-1.5-flash', 'gemini-2.0-flash', 'gemma-3'])
          m: validateFieldValue(f, m),
      };
      expect(results, {
        '': null,
        'gemini-3.1-flash-lite': null,
        'gemini-10-flash': null,
        'gemini-1.5-flash': 'retiredAssistantModel',
        'gemini-2.0-flash': 'retiredAssistantModel',
        'gemma-3': 'invalid',
      });
    });

    test('validates dotted lowercase sourceDomains in sync with firestore.rules', () {
      final f = _assistantField('sourceDomains');
      final accepted = [
        '',
        'st-takla.org',
        'st-takla.org, copticchurch.net',
        'st-takla.org copticchurch.net',
        'a.b',
      ];
      final rejected = [
        'sttakla',
        'st-takla.org, copticchurch',
        '-a.com',
        'a-.com',
        'a..b.com',
        '.',
        'St-Takla.org',
        'https://st-takla.org',
        'st-takla.org/path',
        'a.com,,b.com',
        'a.com,',
      ];
      expect([for (final v in accepted) validateFieldValue(f, v)], everyElement(isNull));
      expect([for (final v in rejected) validateFieldValue(f, v)], everyElement('invalidSourceDomains'));
      expect(isValidSourceDomains('st-takla.org, copticchurch.net'), isTrue);
    });

    test('enforces max 3 non-empty lines on suggestionsAr and suggestionsEn', () {
      final ar = _assistantField('suggestionsAr');
      final en = _assistantField('suggestionsEn');
      const threeWithBlanks = 'سؤال ١\n\nسؤال ٢\n  \nسؤال ٣\n';
      const fourLines = 'Q1\nQ2\nQ3\nQ4';
      expect({
        'count3': countNonEmptyLines(threeWithBlanks),
        'count4': countNonEmptyLines(fourLines),
        'ar3': validateFieldValue(ar, threeWithBlanks),
        'ar4': validateFieldValue(ar, fourLines),
        'en4': validateFieldValue(en, fourLines),
      }, {
        'count3': 3,
        'count4': 4,
        'ar3': null,
        'ar4': 'tooManyLines',
        'en4': 'tooManyLines',
      });
    });

    test('enforces perDaySeason > perDay (default 3) unless checkOwnerQuotas is false', () {
      expect({
        'equal': validateDocument(null, {'perDay': 6, 'perDaySeason': 6}),
        'below': validateDocument(null, {'perDay': 6, 'perDaySeason': 4}),
        'defaultDailyFail': validateDocument(null, {'perDay': null, 'perDaySeason': 3}),
        'defaultDailyOk': validateDocument(null, {'perDay': null, 'perDaySeason': 4}),
        'nullSeasonOk': validateDocument(null, {'perDay': 6, 'perDaySeason': null}),
        'editorLegacyBypass': validateDocument(null, {'perDay': 6, 'perDaySeason': 6}, checkOwnerQuotas: false),
      }, {
        'equal': 'assistantSeasonQuotaMustExceedDaily',
        'below': 'assistantSeasonQuotaMustExceedDaily',
        'defaultDailyFail': 'assistantSeasonQuotaMustExceedDaily',
        'defaultDailyOk': null,
        'nullSeasonOk': null,
        'editorLegacyBypass': null,
      });
    });
  });

  group('ADR-217 DocEditor validation, legacy editor safety & English fallback replies', () {
    testWidgets('non-owner editor can save copy edits on a legacy doc with invalid owner quotas/model', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {
            'model': 'gemini-2.0-flash',
            'sourceDomains': 'sttakla',
            'perDay': 6,
            'perDaySeason': 6,
            'welcomeAr': 'ترحيب قديم',
          },
          docId: 'assistant',
          popOnSave: false,
          isOwner: false,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-welcomeAr')), 'ترحيب محدث');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(saved, {'welcomeAr': 'ترحيب محدث'});
    });

    testWidgets('owner sees live 4/3 counter and inline errors for retired model, dotless domain, and quotas',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {'perDay': 6, 'perDaySeason': 6},
          docId: 'assistant',
          popOnSave: false,
          isOwner: true,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('field-suggestionsAr')),
        'سؤال ١\nسؤال ٢\nسؤال ٣\nسؤال ٤',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('group-assistantTechnical')));
      await tester.tap(find.byKey(const ValueKey('group-assistantTechnical')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-model')), 'gemini-2.0-flash');
      await tester.enterText(find.byKey(const ValueKey('field-sourceDomains')), 'st-takla.org, copticchurch');
      await tester.enterText(find.byKey(const ValueKey('field-perDaySeason')), '6');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      final modelError = tester.state<FormFieldState<String>>(find.byKey(const ValueKey('field-model'))).errorText;
      final domainsError =
          tester.state<FormFieldState<String>>(find.byKey(const ValueKey('field-sourceDomains'))).errorText;
      final quotaError =
          tester.state<FormFieldState<String>>(find.byKey(const ValueKey('field-perDaySeason'))).errorText;

      expect({
        'saved': saved,
        'counter4of3': find.text('4/3').evaluate().isNotEmpty,
        'retiredModelErr': modelError,
        'domainsErr': domainsError?.contains('أسماء نطاقات كاملة') ?? false,
        'quotaErr': quotaError?.contains('حد المواسم الاستثنائية') ?? false,
      }, {
        'saved': null,
        'counter4of3': true,
        'retiredModelErr': 'هذا النموذج متوقف؛ اتركه فارغًا لاستخدام النموذج الافتراضي gemini-3.1-flash-lite',
        'domainsErr': true,
        'quotaErr': true,
      });
    });

    testWidgets('refusalEn and faithReplyEn stay visible and editable when englishEnabled is false', (tester) async {
      tester.view.physicalSize = const Size(1280, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'المساعد الذكي',
          fields: assistantSettingsDoc.fields,
          data: const {'welcomeEn': 'Keep me', 'refusalEn': 'Old refusal', 'faithReplyEn': 'Old faith'},
          docId: 'assistant',
          popOnSave: false,
          englishEnabled: false,
          isOwner: false,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.tap(find.byKey(const ValueKey('group-assistantStyle')));
      await tester.pumpAndSettle();

      expect({
        'welcomeEnHidden': find.byKey(const ValueKey('field-welcomeEn')).evaluate().isEmpty,
        'suggestionsEnHidden': find.byKey(const ValueKey('field-suggestionsEn')).evaluate().isEmpty,
        'refusalEnShown': find.byKey(const ValueKey('field-refusalEn')).evaluate().isNotEmpty,
        'faithReplyEnShown': find.byKey(const ValueKey('field-faithReplyEn')).evaluate().isNotEmpty,
      }, {
        'welcomeEnHidden': true,
        'suggestionsEnHidden': true,
        'refusalEnShown': true,
        'faithReplyEnShown': true,
      });

      await tester.enterText(find.byKey(const ValueKey('field-refusalEn')), 'Updated English refusal');
      await tester.enterText(find.byKey(const ValueKey('field-faithReplyEn')), 'Updated English faith reply');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(saved, {
        'refusalEn': 'Updated English refusal',
        'faithReplyEn': 'Updated English faith reply',
      });
    });
  });

  group('ADR-217 3-gate readiness header & /ask verification button', () {
    testWidgets('shows App Check inactive gate, hidden status, and working >=48dp /ask button', (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': false, 'sections': {'assistant': true}},
        'settings/assistant': {'welcomeAr': 'أهلًا بك'},
      });

      var openedAsk = false;
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AssistantAdminScreen(
            repo: repo,
            isOwner: true,
            appCheckActive: false,
            onOpenAsk: () => openedAsk = true,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final btnFinder = find.byKey(const Key('assistantOpenAskButton'));
      final btnSize = tester.getSize(btnFinder);
      await tester.tap(btnFinder);
      await tester.pumpAndSettle();

      expect({
        'statusText': (tester.widget<Text>(find.byKey(const Key('assistantReadinessStatus')))).data,
        'appCheckGate': find.byKey(const Key('assistantAppCheckGate')).evaluate().isNotEmpty,
        'openedAsk': openedAsk,
        'touchTargetOk': btnSize.height >= 48 && btnSize.width >= 48,
      }, {
        'statusText': 'غير ظاهر للزوار حاليًا — حماية الطلبات غير مفعّلة',
        'appCheckGate': true,
        'openedAsk': true,
        'touchTargetOk': true,
      });
    });

    testWidgets('shows live status when all 3 gates are active (EN)', (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': true, 'sections': {'assistant': true}},
        'settings/assistant': {'welcomeAr': 'أهلًا بك'},
      });

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: AssistantAdminScreen(repo: repo, isOwner: true, appCheckActive: true)),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect({
        'status': (tester.widget<Text>(find.byKey(const Key('assistantReadinessStatus')))).data,
        'badge': find.descendant(of: find.byKey(const Key('assistantAppCheckBadge')), matching: find.text('Active')).evaluate().isNotEmpty,
      }, {
        'status': 'Visible to visitors now — all three gates are active',
        'badge': true,
      });
    });

    testWidgets('Open "Ask the church" prompts before discarding unsaved edits and keeps draft on cancel',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': false, 'sections': {'assistant': true}},
        'settings/assistant': {'welcomeAr': 'ترحيب قديم'},
      });
      final registry = UnsavedGuardRegistry();
      final router = _buildAssistantRouter(repo, registry);
      addTearDown(registry.dispose);
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-welcomeAr')), 'مسودة لم تُحفظ');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistantOpenAskButton')));
      await tester.pumpAndSettle();

      final promptShown = find.byKey(const ValueKey('discard-keep')).evaluate().isNotEmpty;
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();

      final draftKept =
          tester.widget<TextFormField>(find.byKey(const ValueKey('field-welcomeAr'))).controller?.text;
      final stayedOnAdmin = find.text('ASK_ROUTE').evaluate().isEmpty;

      await tester.tap(find.byKey(const Key('assistantOpenAskButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();

      expect({
        'promptShown': promptShown,
        'draftKept': draftKept,
        'stayedOnAdmin': stayedOnAdmin,
        'navigatedAfterDiscard': find.text('ASK_ROUTE').evaluate().isNotEmpty,
      }, {
        'promptShown': true,
        'draftKept': 'مسودة لم تُحفظ',
        'stayedOnAdmin': true,
        'navigatedAfterDiscard': true,
      });
    });

    testWidgets('renders cleanly across 320 / 400 / 1400 px in RTL and LTR with appCheckActive=false & englishEnabled=false',
        (tester) async {
      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'assistantEnabled': true},
        'settings/features': {'englishEnabled': false, 'sections': {'assistant': true}},
        'settings/assistant': {
          'welcomeAr': 'أهلًا بك في خدمة اسأل الكنيسة',
          'suggestionsAr': 'مواعيد القداسات؟\nعنوان الكنيسة؟',
          'refusalEn': 'Sorry, I can only answer church questions.',
          'faithReplyEn': 'Please consult a parish priest.',
        },
      });
      addTearDown(tester.view.reset);

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in [const Locale('ar'), const Locale('en')]) {
          tester.view.physicalSize = Size(width, 1200);
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(adminTestApp(
            Scaffold(
              key: ValueKey('p185b-$width-${locale.languageCode}'),
              body: AssistantAdminScreen(repo: repo, isOwner: true, appCheckActive: false),
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow at ${width}px (${locale.languageCode})');
        }
      }
    });
  });
}
