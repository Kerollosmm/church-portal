import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/assistant_model_io.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/widgets/assistant_gate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _StubModel implements AssistantModel {
  _StubModel({this.reply = 'At 7 AM.', this.error});
  final String reply;
  Object? error;
  int calls = 0;
  int refreshes = 0;

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async => refreshes++;

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    calls++;
    final e = error;
    if (e != null) throw e;
    return reply;
  }
}

class _ModelFallbackStub implements AssistantModel {
  _ModelFallbackStub(this.errorByModel);
  final Map<String, Object> errorByModel;
  final List<String> requestedModels = [];

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    requestedModels.add(model);
    final err = errorByModel[model];
    if (err != null) throw err;
    return 'Fallback reply.';
  }
}

class _EnabledChurchRepo extends SeedRepository {
  _EnabledChurchRepo(super.seed);
  @override
  Stream<ChurchSettings> settings() => Stream.value(
        const ChurchSettings(
          nameAr: 'كنيسة',
          nameEn: 'Church',
          addressAr: 'العصافرة',
          addressEn: 'El-Asafra',
          assistantEnabled: true,
        ),
      );
}

SeedData _loadSeed() => SeedData(
      jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>,
    );

class _PageOptions {
  const _PageOptions({
    this.online = true,
    this.locale = 'ar',
    this.size = const Size(400, 800),
    this.withWhatsApp = false,
    this.features,
    this.phones,
  });
  final bool online;
  final String locale;
  final Size size;
  final bool withWhatsApp;
  final FeatureSettings? features;
  final List<PhoneEntry>? phones;
}

class _ContactChurchRepo extends SeedRepository {
  _ContactChurchRepo(super.seed, {this.overridePhones});
  final List<PhoneEntry>? overridePhones;
  @override
  Stream<ChurchSettings> settings() => Stream.value(
        ChurchSettings(
          nameAr: seed.settings.nameAr,
          nameEn: seed.settings.nameEn,
          addressAr: seed.settings.addressAr,
          addressEn: seed.settings.addressEn,
          phones: overridePhones ?? seed.settings.phones,
          whatsapp: '201234567890',
        ),
      );
}

Future<GoRouter> _pumpAssistantPage(
  WidgetTester tester,
  _StubModel model, {
  _PageOptions options = const _PageOptions(),
}) async {
  tester.view.physicalSize = options.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: '/ask',
    routes: [
      GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
      GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT_DEST'))),
    ],
  );
  addTearDown(router.dispose);
  final seed = _loadSeed();
  final repo = (options.withWhatsApp || options.phones != null)
      ? _ContactChurchRepo(seed, overridePhones: options.phones)
      : SeedRepository(seed);
  await tester.pumpWidget(ProviderScope(
    key: ValueKey('ask-fail-${options.locale}-${options.size.width}-${options.online}-${identityHashCode(model)}'),
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      if (options.features != null) featuresStreamProvider.overrideWithValue(AsyncData(options.features!)),
      assistantVisibleProvider.overrideWithValue(true),
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
      connectivityProvider.overrideWithValue(AsyncData(options.online)),
      assistantModelProvider.overrideWithValue(model),
      assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
    ],
    child: MaterialApp.router(
      locale: Locale(options.locale),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();
  return router;
}

Future<void> _submitQuestion(WidgetTester tester, String question, {String tooltip = 'إرسال'}) async {
  await tester.enterText(find.byKey(const Key('askInput')), question);
  await tester.pump();
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerClassificationTests();
  _registerRetryTests();
  _registerWorkerStructuredErrorTests();
  _registerAndroidGatingTests();
  _registerOfflineWidgetTests();
  _registerFailureRenderingTests();
}

void _registerClassificationTests() {
  group('AssistantFailureKind classification', () {
    test('classifies offline, overloaded, timeout, throttled, unconfigured, and generic errors', () {
      final cases = <(Object, AssistantFailureKind)>[
        (const SocketException('Failed host lookup'), AssistantFailureKind.offline),
        (Exception('Client is offline'), AssistantFailureKind.offline),
        (Exception('Failed to fetch'), AssistantFailureKind.offline),
        (Exception('Gemini Developer API is overloaded. Please try again later.'), AssistantFailureKind.overloaded),
        (Exception('503 Service Unavailable'), AssistantFailureKind.overloaded),
        (Exception('429 RESOURCE_EXHAUSTED'), AssistantFailureKind.overloaded),
        (TimeoutException('Future not completed', const Duration(seconds: 44, microseconds: 403000)), AssistantFailureKind.timeout),
        (Exception('Request timed out'), AssistantFailureKind.timeout),
        (Exception('[app-check/throttled] AppCheck: Requests throttled due to previous 403 error.'), AssistantFailureKind.throttled),
        (Exception('403 Forbidden'), AssistantFailureKind.throttled),
        (StateError('ASSISTANT_WORKER_URL is not set'), AssistantFailureKind.unconfigured),
        (Exception('assistant worker 503 unconfigured'), AssistantFailureKind.unconfigured),
        (
          Exception('[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.'),
          AssistantFailureKind.unconfigured,
        ),
        (
          Exception('[firebase_auth/operation-not-allowed] Anonymous sign-in is disabled.'),
          AssistantFailureKind.unconfigured,
        ),
        (Exception('unexpected error'), AssistantFailureKind.generic),
      ];
      for (final (err, expected) in cases) {
        expect(classifyAssistantFailure(err), expected, reason: '$err');
      }
      expect(
        (
          isAnonymousAuthDisabledError(Exception('[firebase_auth/admin-restricted-operation] restricted')),
          isAnonymousAuthDisabledError(Exception('[firebase_auth/operation-not-allowed] disabled')),
          isAnonymousAuthDisabledError(StateError('ASSISTANT_WORKER_URL is not set')),
        ),
        (true, true, false),
      );
    });

    test('retryable flag suppresses retry only for throttled and unconfigured', () {
      final expected = {
        AssistantFailureKind.offline: true,
        AssistantFailureKind.overloaded: true,
        AssistantFailureKind.timeout: true,
        AssistantFailureKind.throttled: false,
        AssistantFailureKind.unconfigured: false,
        AssistantFailureKind.generic: true,
      };
      for (final entry in expected.entries) {
        expect(entry.key.retryable, entry.value, reason: '${entry.key}');
      }
    });
  });
}

void _registerRetryTests() {
  group('isRetryableAssistantError and retry/backoff rules', () {
    test('rejects throttled, 403, forbidden, and unconfigured; allows transient App Check and 503', () {
      final nonRetryable = <Object>[
        Exception('[app-check/throttled] AppCheck: Requests throttled due to previous 403 error.'),
        Exception('Requests throttled'),
        Exception('403 Forbidden'),
        Exception('403 App Check token is invalid'),
        StateError('ASSISTANT_WORKER_URL is not set'),
        Exception('assistant worker 503 unconfigured'),
        Exception('[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.'),
        Exception('[firebase_auth/operation-not-allowed] Anonymous sign-in is disabled.'),
      ];
      for (final err in nonRetryable) {
        expect(isRetryableAssistantError(err), isFalse, reason: '$err');
      }
      final retryable = <Object>[
        Exception('Firebase App Check token is invalid.'),
        Exception('503 Gemini Developer API is overloaded'),
        TimeoutException('45 s', const Duration(seconds: 44, microseconds: 403000)),
      ];
      for (final err in retryable) {
        expect(isRetryableAssistantError(err), isTrue, reason: '$err');
      }
    });

    test('throttled and 403 errors never retry or call refreshToken()', () async {
      for (final err in [
        Exception('[app-check/throttled] AppCheck: Requests throttled due to previous 403 error.'),
        Exception('403 Forbidden'),
      ]) {
        final model = _StubModel(error: err);
        final conv = AssistantConversation(model, defaultModel: 'd', retryDelay: Duration.zero);
        final reply = await conv.ask(
          'متى القداس؟',
          settings: AssistantSettings.defaults,
          instruction: 'INSTR',
          historyKey: 'k',
          now: DateTime(2026, 12, 12, 12),
        );
        expect(
          (reply.outcome, reply.failureKind, model.calls, model.refreshes),
          (AssistantOutcome.error, AssistantFailureKind.throttled, 1, 0),
          reason: '$err',
        );
      }
    });

    test('admin-restricted-operation and operation-not-allowed trigger zero retries and zero backoff waits', () async {
      final authErrors = [
        Exception('[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.'),
        Exception('[firebase_auth/operation-not-allowed] Anonymous sign-in is disabled.'),
      ];
      for (final err in authErrors) {
        final delays = <Duration>[];
        final model = _StubModel(error: err);
        final conv = AssistantConversation(
          model,
          defaultModel: 'd',
          retryDelay: const Duration(milliseconds: 700),
          wait: (d) async => delays.add(d),
        );
        final reply = await conv.ask(
          'متى القداس؟',
          settings: AssistantSettings.defaults,
          instruction: 'INSTR',
          historyKey: 'k',
          now: DateTime(2026, 12, 15, 12),
        );
        expect(
          (reply.outcome, reply.failureKind, model.calls, delays.length, model.refreshes),
          (AssistantOutcome.error, AssistantFailureKind.unconfigured, 1, 0, 0),
          reason: '$err',
        );
      }
    });

    test('transient 503 retries once with 2x backoff and returns overloaded when both fail', () async {
      final delays = <Duration>[];
      final model = _StubModel(error: Exception('503 Gemini Developer API is overloaded'));
      final conv = AssistantConversation(
        model,
        defaultModel: 'd',
        retryDelay: const Duration(milliseconds: 50),
        wait: (d) async => delays.add(d),
      );
      final reply = await conv.ask(
        'متى القداس؟',
        settings: AssistantSettings.defaults,
        instruction: 'INSTR',
        historyKey: 'k',
        now: DateTime(2026, 12, 12, 12),
      );
      expect(
        (reply.outcome, reply.failureKind, model.calls, delays.length, delays.firstOrNull),
        (AssistantOutcome.error, AssistantFailureKind.overloaded, 2, 1, const Duration(milliseconds: 100)),
      );
    });
  });
}

void _registerWorkerStructuredErrorTests() {
  group('Worker structured error fallback, retry, and timeout handling (ADR-214)', () {
    test('404 model_not_found and 400 bad_model fall back once to defaultModel and cache failed model', () async {
      for (final err in const [
        AssistantWorkerException(404, 'model_not_found'),
        AssistantWorkerException(400, 'bad_model'),
      ]) {
        final stub = _ModelFallbackStub({'gemini-retired': err});
        final conv = AssistantConversation(stub, defaultModel: 'gemini-default', retryDelay: Duration.zero);
        final settings = AssistantSettings.fromMap({'model': 'gemini-retired'});
        final first = await conv.ask(
          'When is mass?',
          settings: settings,
          instruction: '',
          historyKey: 'k',
          now: DateTime(2026, 12, 16, 10, 0),
        );
        final second = await conv.ask(
          'Any evening prayers?',
          settings: settings,
          instruction: '',
          historyKey: 'k',
          now: DateTime(2026, 12, 16, 10, 2),
        );
        expect(
          (isModelUnavailableError(err, 'gemini-retired'), first.outcome, second.outcome),
          (true, AssistantOutcome.answer, AssistantOutcome.answer),
          reason: '$err',
        );
        expect(stub.requestedModels, ['gemini-retired', 'gemini-default', 'gemini-default'], reason: '$err');
      }
    });

    test('400 invalid_argument, 403 forbidden, and terminal 404 model_not_found trigger zero retries', () async {
      const terminalErrors = [
        AssistantWorkerException(400, 'invalid_argument'),
        AssistantWorkerException(403, 'forbidden'),
        AssistantWorkerException(404, 'model_not_found'),
      ];
      for (final err in terminalErrors) {
        final model = _StubModel(error: err);
        final conv = AssistantConversation(model, defaultModel: 'gemini-default', retryDelay: Duration.zero);
        final reply = await conv.ask(
          'When is mass?',
          settings: AssistantSettings.defaults,
          instruction: '',
          historyKey: 'k',
          now: DateTime(2026, 12, 16, 10, 0),
        );
        expect(
          (isRetryableAssistantError(err), reply.outcome, model.calls),
          (false, AssistantOutcome.error, 1),
          reason: '$err',
        );
      }
    });

    test('504 timeout classifies as timeout, sets AssistantFailure.isTimeout, and suppresses when backgrounded', () async {
      const err = AssistantWorkerException(504, 'timeout');
      final reported = <AssistantFailure>[];
      final model = _StubModel(error: err);
      final conv = AssistantConversation(
        model,
        defaultModel: 'gemini-default',
        retryDelay: Duration.zero,
        isBackgrounded: () => true,
        onError: (failure, _) => reported.add(failure),
      );
      final reply = await conv.ask(
        'When is mass?',
        settings: AssistantSettings.defaults,
        instruction: '',
        historyKey: 'k',
        now: DateTime(2026, 12, 16, 10, 0),
      );
      expect(
        (
          isTimeoutAssistantError(err),
          classifyAssistantFailure(err),
          AssistantFailure.from(err, const []).isTimeout,
          reply.failureKind,
          model.calls,
          reported.length,
        ),
        (true, AssistantFailureKind.timeout, true, AssistantFailureKind.timeout, 1, 0),
      );
    });
  });
}

void _registerAndroidGatingTests() {
  group('Android /ask visibility gating', () {
    test('isAssistantAvailableForPlatform hides /ask on non-web when workerUrl is empty', () {
      const cases = <(bool, bool, String, bool)>[
        (false, true, '', false),
        (false, true, '   ', false),
        (false, true, 'https://worker.example/assistant', true),
        (false, false, 'https://worker.example/assistant', false),
        (true, true, '', true),
        (true, false, '', false),
      ];
      for (final (isWeb, appCheckActive, workerUrl, expected) in cases) {
        final actual = isAssistantAvailableForPlatform(
          AssistantPlatformConfig(
            isWeb: isWeb,
            appCheckActive: appCheckActive,
            workerUrl: workerUrl,
          ),
        );
        expect(actual, expected, reason: 'isWeb=$isWeb appCheck=$appCheckActive worker="$workerUrl"');
      }
    });

    testWidgets('unconfigured native build hides /ask and renders AssistantUnavailablePage', (tester) async {
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(_EnabledChurchRepo(_loadSeed())),
        firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: AssistantGate(builder: (_) => const Text('LOADED'))),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        (container.read(assistantVisibleProvider), find.byType(AssistantUnavailablePage).evaluate().length, find.text('LOADED').evaluate().length),
        (false, 1, 0),
      );
    });
  });
}

void _registerOfflineWidgetTests() {
  group('AssistantPage offline pre-check', () {
    testWidgets('short-circuits when connectivityProvider is offline and navigates via /contact chip', (tester) async {
      final model = _StubModel(reply: 'Should never run');
      final router = await _pumpAssistantPage(tester, model, options: const _PageOptions(online: false));
      await _submitQuestion(tester, 'متى قداس الجمعة؟');

      expect(
        (model.calls, find.textContaining('لا يوجد اتصال بالإنترنت حاليًا').evaluate().length, find.byKey(const Key('askRetryButton')).evaluate().length),
        (0, 1, 1),
      );
      expect(find.byKey(const Key('askFailureContactChip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askFailureContactChip')));
      await tester.pumpAndSettle();
      expect(
        (router.routerDelegate.currentConfiguration.uri.path, find.text('CONTACT_DEST').evaluate().length),
        ('/contact', 1),
      );
    });
  });
}

void _registerFailureRenderingTests() {
  group('AssistantPage typed failure UI', () {
    testWidgets('renders tailored everyday-Arabic message, /contact chip, and retry rules for each failure kind',
        (tester) async {
      final cases = <(Object, String, bool)>[
        (Exception('Gemini Developer API is overloaded'), 'المساعد مشغول حاليًا بسبب كثرة الطلبات', true),
        (TimeoutException('45 s'), 'استغرق الرد وقتًا أطول من المعتاد', true),
        (Exception('[app-check/throttled] AppCheck: Requests throttled due to previous 403 error.'), 'الخدمة غير متاحة مؤقتًا', false),
        (StateError('ASSISTANT_WORKER_URL is not set'), 'المساعد غير مُفعَّل في هذا الإصدار', false),
        (Exception('unexpected boom'), 'حدث خطأ وتعذّر الرد حاليًا', true),
      ];
      for (final (err, expectedAr, expectRetry) in cases) {
        await _pumpAssistantPage(tester, _StubModel(error: err));
        await _submitQuestion(tester, 'متى القداس؟');

        expect(
          (
            find.textContaining(expectedAr).evaluate().length,
            find.byKey(const Key('askFailureContactChip')).evaluate().length,
            find.byKey(const Key('askRetryButton')).evaluate().length,
          ),
          (1, 1, expectRetry ? 1 : 0),
          reason: '$err',
        );
      }
    });

    testWidgets('renders failure bubble cleanly across 320, 400, and 1400 px in RTL and LTR', (tester) async {
      const viewports = <(Size, String, String)>[
        (Size(320, 720), 'ar', 'إرسال'),
        (Size(400, 800), 'ar', 'إرسال'),
        (Size(1400, 900), 'en', 'Send'),
      ];
      for (final (size, locale, sendTooltip) in viewports) {
        await _pumpAssistantPage(
          tester,
          _StubModel(error: Exception('503 overloaded')),
          options: _PageOptions(locale: locale, size: size),
        );
        await _submitQuestion(tester, 'When is mass?', tooltip: sendTooltip);

        expect(
          (
            tester.takeException(),
            find.byKey(const Key('askRetryButton')).evaluate().length,
            find.byKey(const Key('askFailureContactChip')).evaluate().length,
            find.byKey(const Key('askCopyButton_1')).evaluate().length,
            find.byKey(const Key('askWhatsAppShareButton_1')).evaluate().length,
          ),
          (null, 1, 1, 0, 0),
          reason: '$locale ${size.width}px',
        );
      }
    });

    testWidgets(
        'renders unconfigured auth notice with Contact, Call, WhatsApp and no Retry across 320, 400, and 1400 px',
        (tester) async {
      const viewports = <(Size, String, String, String, String)>[
        (
          Size(320, 720),
          'ar',
          'إرسال',
          '[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.',
          'المساعد غير مُفعَّل في هذا الإصدار',
        ),
        (
          Size(400, 800),
          'ar',
          'إرسال',
          '[firebase_auth/operation-not-allowed] Anonymous sign-in is disabled.',
          'المساعد غير مُفعَّل في هذا الإصدار',
        ),
        (
          Size(1400, 900),
          'en',
          'Send',
          '[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.',
          'The assistant is not configured in this build.',
        ),
      ];
      for (final (size, locale, sendTooltip, errorText, expectedCopy) in viewports) {
        await _pumpAssistantPage(
          tester,
          _StubModel(error: Exception(errorText)),
          options: _PageOptions(locale: locale, size: size, withWhatsApp: true),
        );
        await _submitQuestion(tester, 'When is mass?', tooltip: sendTooltip);

        expect(
          (
            tester.takeException(),
            find.textContaining(expectedCopy).evaluate().length,
            find.byKey(const Key('askRetryButton')).evaluate().length,
            find.byKey(const Key('askFailureContactChip')).evaluate().length,
            find.byKey(const Key('askFailureCallButton')).evaluate().length,
            find.byKey(const Key('askFailureWhatsAppButton')).evaluate().length,
          ),
          (null, 1, 0, 1, 1, 1),
          reason: '$locale ${size.width}px',
        );
      }
    });

    testWidgets('gates Call on Sections.contactInfo and WhatsApp on Sections.socials across error, quota, and safety bubbles',
        (tester) async {
      final outcomes = <(String, Object, bool)>[
        ('error', TimeoutException('45 s'), true),
        ('server_quota', const AssistantWorkerException(429, 'ip_cap_day'), false),
        ('safety_blocked', const AssistantWorkerException(422, 'safety_blocked'), false),
      ];
      final noContactInfo = FeatureSettings.fromMap({'sections': {'contactInfo': false}});
      final noSocials = FeatureSettings.fromMap({'sections': {'socials': false}});
      final noContactAll = FeatureSettings.fromMap({
        'sections': {'contactInfo': false, 'socials': false, 'contactForm': false},
      });

      for (final (label, err, expectRetry) in outcomes) {
        // contactInfo off -> Call hidden, WhatsApp & Contact shown.
        await _pumpAssistantPage(
          tester,
          _StubModel(error: err),
          options: _PageOptions(locale: 'en', withWhatsApp: true, features: noContactInfo),
        );
        await _submitQuestion(tester, 'When is mass?', tooltip: 'Send');
        expect(
          (
            find.byKey(const Key('askRetryButton')).evaluate().length,
            find.byKey(const Key('askFailureCallButton')).evaluate().length,
            find.byKey(const Key('askFailureWhatsAppButton')).evaluate().length,
            find.byKey(const Key('askFailureContactChip')).evaluate().length,
          ),
          (expectRetry ? 1 : 0, 0, 1, 1),
          reason: '$label with contactInfo=false',
        );

        // socials off -> WhatsApp hidden, Call & Contact shown.
        await _pumpAssistantPage(
          tester,
          _StubModel(error: err),
          options: _PageOptions(locale: 'en', withWhatsApp: true, features: noSocials),
        );
        await _submitQuestion(tester, 'When is mass?', tooltip: 'Send');
        expect(
          (
            find.byKey(const Key('askFailureCallButton')).evaluate().length,
            find.byKey(const Key('askFailureWhatsAppButton')).evaluate().length,
            find.byKey(const Key('askFailureContactChip')).evaluate().length,
          ),
          (1, 0, 1),
          reason: '$label with socials=false',
        );

        // All /contact sections off -> Call, WhatsApp, and Contact all hidden.
        await _pumpAssistantPage(
          tester,
          _StubModel(error: err),
          options: _PageOptions(locale: 'en', withWhatsApp: true, features: noContactAll),
        );
        await _submitQuestion(tester, 'When is mass?', tooltip: 'Send');
        expect(
          (
            find.byKey(const Key('askFailureCallButton')).evaluate().length,
            find.byKey(const Key('askFailureWhatsAppButton')).evaluate().length,
            find.byKey(const Key('askFailureContactChip')).evaluate().length,
          ),
          (0, 0, 0),
          reason: '$label with all contact sections off',
        );
      }

      // When contactInfo is enabled, Call uses the first non-empty phone number.
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      await _pumpAssistantPage(
        tester,
        _StubModel(error: TimeoutException('45 s')),
        options: const _PageOptions(
          locale: 'en',
          withWhatsApp: true,
          phones: [
            PhoneEntry(labelAr: 'فارغ', labelEn: 'Blank', number: '   '),
            PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '+2035368888'),
          ],
        ),
      );
      await _submitQuestion(tester, 'When is mass?', tooltip: 'Send');
      expect(find.byKey(const Key('askFailureCallButton')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askFailureCallButton')));
      await tester.pump();
      expect(launched, contains('tel:+2035368888'));
    });

    testWidgets('uses no-contact copy across all 6 failure kinds when /contact is disabled and updates on toggle',
        (tester) async {
      final noContactAll = FeatureSettings.fromMap({
        'sections': {'contactInfo': false, 'socials': false, 'contactForm': false},
      });
      final errs = <Object>[
        Exception('Gemini Developer API is overloaded'),
        TimeoutException('45 s'),
        Exception('[app-check/throttled] AppCheck: Requests throttled due to previous 403 error.'),
        StateError('ASSISTANT_WORKER_URL is not set'),
        Exception('unexpected boom'),
      ];
      for (final (locale, tooltip, online) in const [('ar', 'إرسال', false), ('en', 'Send', false)]) {
        await _pumpAssistantPage(
          tester,
          _StubModel(),
          options: _PageOptions(online: online, locale: locale, features: noContactAll, withWhatsApp: true),
        );
        await _submitQuestion(tester, 'When is mass?', tooltip: tooltip);
        expect(find.textContaining('تواصل'), findsNothing, reason: 'offline $locale');
        expect(find.textContaining('contact'), findsNothing, reason: 'offline $locale');
      }
      for (final (locale, tooltip) in const [('ar', 'إرسال'), ('en', 'Send')]) {
        for (final err in errs) {
          await _pumpAssistantPage(
            tester,
            _StubModel(error: err),
            options: _PageOptions(locale: locale, features: noContactAll, withWhatsApp: true),
          );
          await _submitQuestion(tester, 'When is mass?', tooltip: tooltip);
          expect(find.byKey(const Key('askFailureContactChip')), findsNothing, reason: '$err $locale');
          expect(find.byKey(const Key('askFailureCallButton')), findsNothing, reason: '$err $locale');
          expect(find.byKey(const Key('askFailureWhatsAppButton')), findsNothing, reason: '$err $locale');
          expect(find.textContaining('صفحة التواصل'), findsNothing, reason: '$err $locale');
          expect(find.textContaining('التواصل معنا'), findsNothing, reason: '$err $locale');
          expect(find.textContaining('contact page'), findsNothing, reason: '$err $locale');
          expect(find.textContaining('contact us'), findsNothing, reason: '$err $locale');
        }
      }

      // Live toggle from contact-enabled to contact-disabled updates an already-shown failure bubble.
      final featuresCtrl = StreamController<FeatureSettings>.broadcast();
      addTearDown(featuresCtrl.close);
      final seed = _loadSeed();
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(_EnabledChurchRepo(seed)),
          featuresStreamProvider.overrideWithStream((_) => featuresCtrl.stream),
          assistantVisibleProvider.overrideWithValue(true),
          firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
          connectivityProvider.overrideWithValue(const AsyncData(true)),
          assistantModelProvider.overrideWithValue(_StubModel(error: StateError('ASSISTANT_WORKER_URL is not set'))),
          assistantUsageStoreProvider.overrideWith((_) async => MemoryUsageStore()),
        ],
      );
      addTearDown(container.dispose);
      final router = GoRouter(
        initialLocation: '/ask',
        routes: [GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage()))],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            routerConfig: router,
          ),
        ),
      );
      featuresCtrl.add(FeatureSettings.defaults);
      await tester.pumpAndSettle();

      await _submitQuestion(tester, 'When is mass?', tooltip: 'Send');
      expect(find.textContaining('via the contact page'), findsOneWidget);

      featuresCtrl.add(noContactAll);
      await tester.pumpAndSettle();
      expect(find.textContaining('via the contact page'), findsNothing);
      expect(find.textContaining('The assistant is not configured in this build.'), findsOneWidget);
    });

    test('bounded overload fallback verifies requested model sequence, routes unavailable->default 503 to fallback, and skips Worker quota/billing codes', () async {
      final both = _ModelFallbackStub({
        'gemini-3.1-flash-lite': Exception('503 Gemini Developer API is overloaded'),
        'gemini-3.5-flash-lite': Exception('503 Gemini Developer API is overloaded'),
      });
      final conv = AssistantConversation(
        both,
        defaultModel: 'gemini-3.1-flash-lite',
        fallbackModel: 'gemini-3.5-flash-lite',
        retryDelay: Duration.zero,
      );
      final reply = await conv.ask(
        'متى القداس؟',
        settings: AssistantSettings.defaults,
        instruction: 'INSTR',
        historyKey: 'k',
        now: DateTime(2026, 12, 12, 12),
      );
      expect(reply.failureKind, AssistantFailureKind.overloaded);
      // Turn 1 tries primary -> fallback; outer 1x retry finds both in cooldown so tries primary once more.
      expect(both.requestedModels, ['gemini-3.1-flash-lite', 'gemini-3.5-flash-lite', 'gemini-3.1-flash-lite']);

      // Unavailable custom model falls back to defaultModel, whose 503 routes immediately to fallbackModel.
      final cascade = _ModelFallbackStub({
        'gemini-old-retired': Exception('gemini-old-retired is not found (404)'),
        'gemini-3.1-flash-lite': Exception('503 overloaded'),
      });
      final cascadeConv = AssistantConversation(
        cascade,
        defaultModel: 'gemini-3.1-flash-lite',
        fallbackModel: 'gemini-3.5-flash-lite',
        retryDelay: Duration.zero,
      );
      final cascadeReply = await cascadeConv.ask(
        'متى القداس؟',
        settings: const AssistantSettings(model: 'gemini-old-retired'),
        instruction: 'INSTR',
        historyKey: 'k',
        now: DateTime(2026, 12, 12, 12),
      );
      expect(cascadeReply.text, 'Fallback reply.');
      expect(cascade.requestedModels, ['gemini-old-retired', 'gemini-3.1-flash-lite', 'gemini-3.5-flash-lite']);

      for (final err in [
        const AssistantWorkerException(429, 'ip_cap_day'),
        const AssistantWorkerException(429, 'global_cap'),
        const AssistantWorkerException(429, 'upstream_rate_limit'),
        const AssistantWorkerException(502, 'upstream_billing'),
      ]) {
        final stub = _ModelFallbackStub({
          'gemini-3.1-flash-lite': err,
          'gemini-3.5-flash-lite': err,
        });
        final c = AssistantConversation(
          stub,
          defaultModel: 'gemini-3.1-flash-lite',
          fallbackModel: 'gemini-3.5-flash-lite',
          retryDelay: Duration.zero,
        );
        await c.ask(
          'متى القداس؟',
          settings: AssistantSettings.defaults,
          instruction: 'INSTR',
          historyKey: 'k',
          now: DateTime(2026, 12, 12, 12),
        );
        expect(stub.requestedModels, ['gemini-3.1-flash-lite'], reason: '${err.code} must not trigger model fallback');
      }

      // If fallback throws model_not_found (404), only fallback is marked bad; primary remains usable after cooldown.
      final fbMissing = _ModelFallbackStub({
        'gemini-3.1-flash-lite': Exception('503 overloaded'),
        'gemini-3.5-flash-lite': Exception('gemini-3.5-flash-lite is not found (404)'),
      });
      final fbMissingConv = AssistantConversation(
        fbMissing,
        defaultModel: 'gemini-3.1-flash-lite',
        fallbackModel: 'gemini-3.5-flash-lite',
        retryDelay: Duration.zero,
      );
      await fbMissingConv.ask(
        'متى القداس؟',
        settings: AssistantSettings.defaults,
        instruction: 'INSTR',
        historyKey: 'k',
        now: DateTime(2026, 12, 12, 12),
      );
      fbMissing.errorByModel.remove('gemini-3.1-flash-lite');
      final afterCooldown = await fbMissingConv.ask(
        'متى القداس؟',
        settings: AssistantSettings.defaults,
        instruction: 'INSTR',
        historyKey: 'k',
        now: DateTime(2026, 12, 12, 12, 6),
      );
      expect(afterCooldown.text, 'Fallback reply.');
      expect(fbMissing.requestedModels.last, 'gemini-3.1-flash-lite');
    });
  });
}
