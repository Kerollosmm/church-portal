import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/config/app_config.dart';
import 'package:church_portal/data/assistant_model_io.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/state/contact_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _AllowLocalHttpOverrides extends HttpOverrides {}

class _TestRepo extends SeedRepository {
  final AssistantSettings _assistant;
  final Stream<AssistantSettings>? assistantStream;
  final ChurchSettings? _churchOverride;
  _TestRepo(
    super.seed,
    this._assistant, {
    this.assistantStream,
    ChurchSettings? church,
  }) : _churchOverride = church;

  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) =>
      key == 'assistant'
          ? (assistantStream ?? Stream.value(_assistant)) as Stream<T>
          : super.watchGuardedDoc(key, docPath, fromMap, fallback: fallback);

  @override
  Stream<ChurchSettings> settings() => _churchOverride != null ? Stream.value(_churchOverride) : super.settings();
}

class _ScriptedModel implements AssistantModel, AssistantQuotaAware {
  final Future<String?> Function(List<AssistantTurn> history, String prompt) _handler;
  final List<({List<AssistantTurn> history, String prompt, String instruction})> calls = [];
  final ServerQuotaSnapshot? _quota;

  _ScriptedModel(this._handler, {ServerQuotaSnapshot? initialQuota}) : _quota = initialQuota;

  @override
  ServerQuotaSnapshot? get lastServerQuota => _quota;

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
  }) {
    calls.add((history: List.of(history), prompt: prompt, instruction: instruction));
    return _handler(history, prompt);
  }
}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

ChurchSettings _churchWithWhatsApp(SeedData seed) => ChurchSettings(
      nameAr: seed.settings.nameAr,
      nameEn: seed.settings.nameEn,
      addressAr: seed.settings.addressAr,
      addressEn: seed.settings.addressEn,
      phones: seed.settings.phones,
      whatsapp: '201234567890',
    );

Future<GoRouter> _pumpRouterApp(
  WidgetTester tester, {
  required AssistantModel model,
  MemoryUsageStore? usage,
  AssistantSettings? assistantSettings,
  Stream<AssistantSettings>? assistantSettingsStream,
  bool withWhatsApp = true,
  Locale locale = const Locale('en'),
  Stream<DateTime>? nowStream,
  FeatureSettings? features,
  List<Season>? seasons,
  ContactSettings? contactSettings,
}) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final seed = _loadSeed();
  final repo = _TestRepo(
    seed,
    assistantSettings ?? AssistantSettings.defaults,
    assistantStream: assistantSettingsStream,
    church: withWhatsApp ? _churchWithWhatsApp(seed) : null,
  );
  final router = GoRouter(
    initialLocation: '/ask',
    routes: [
      GoRoute(
        path: '/ask',
        builder: (_, _) => const Scaffold(body: AssistantPage()),
      ),
      GoRoute(
        path: '/contact',
        builder: (_, _) => const Scaffold(body: Center(child: Text('CONTACT_PAGE_MARKER'))),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      assistantVisibleProvider.overrideWithValue(true),
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
      assistantModelProvider.overrideWithValue(model),
      assistantUsageStoreProvider.overrideWith((_) async => usage ?? MemoryUsageStore()),
      if (nowStream != null) nowProvider.overrideWith((_) => nowStream),
      if (features != null) featuresStreamProvider.overrideWithStream((_) => Stream.value(features)),
      if (seasons != null) seasonsProvider.overrideWith((_) => Stream.value(seasons)),
      if (contactSettings != null) contactSettingsProvider.overrideWith((_) => Stream.value(contactSettings)),
    ],
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  group('WorkerAssistantModel quota header parsing and error mapping', () {
    test('parses X-Assistant-Quota-* headers on 200 and 429 responses', () async {
      await HttpOverrides.runZoned(
        () async {
          var mode = 'ok';
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(server.close);
          server.listen((req) async {
            await utf8.decoder.bind(req).join();
            if (mode == 'ok') {
              req.response
                ..statusCode = 200
                ..headers.set('content-type', 'application/json')
                ..headers.set('x-assistant-quota-remaining', '2')
                ..headers.set('x-assistant-quota-limit', '3')
                ..headers.set('x-assistant-quota-scope', 'ip_day')
                ..write(jsonEncode({'text': 'Friday liturgy is at 7:00 AM.'}));
            } else if (mode == 'ip_cap_day') {
              req.response
                ..statusCode = 429
                ..headers.set('content-type', 'application/json')
                ..headers.set('x-assistant-quota-remaining', '0')
                ..headers.set('x-assistant-quota-limit', '3')
                ..headers.set('x-assistant-quota-scope', 'ip_day')
                ..headers.set('retry-after', '3600')
                ..write(jsonEncode({'error': 'ip_cap_day'}));
            } else if (mode == 'upstream_billing') {
              req.response
                ..statusCode = 429
                ..headers.set('content-type', 'application/json')
                ..headers.set('x-assistant-quota-scope', 'upstream')
                ..write(jsonEncode({'error': 'upstream_billing'}));
            } else if (mode == 'safety_blocked') {
              req.response
                ..statusCode = 422
                ..headers.set('content-type', 'application/json')
                ..write(jsonEncode({'error': 'safety_blocked'}));
            }
            await req.response.close();
          });

          final model = WorkerAssistantModel(
            endpointUrl: 'http://${server.address.address}:${server.port}/assistant',
            tokenProvider: ({forceRefresh = false}) async => 'test-id-token',
          );
          final conv = AssistantConversation(model, defaultModel: 'gemini-3.1-flash-lite');

          // 1. HTTP 200 updates lastServerQuota.
          final ok = await conv.ask(
            'When is Friday mass?',
            settings: AssistantSettings.defaults,
            instruction: 'Church grounding',
            historyKey: 'k1',
            now: DateTime(2026, 12, 15, 10, 0),
          );
          expect(ok.outcome, AssistantOutcome.answer);
          expect(model.lastServerQuota?.remaining, 2);
          expect(model.lastServerQuota?.limit, 3);
          expect(model.lastServerQuota?.scope, ServerQuotaScope.ipDay);

          // 2. HTTP 429 ip_cap_day maps to serverRateLimitedDay with quota snapshot.
          mode = 'ip_cap_day';
          final dayCap = await conv.ask(
            'Another question?',
            settings: AssistantSettings.defaults,
            instruction: 'Church grounding',
            historyKey: 'k1',
            now: DateTime(2026, 12, 15, 10, 2),
          );
          expect(dayCap.outcome, AssistantOutcome.serverRateLimitedDay);
          expect(conv.lastServerQuota?.remaining, 0);
          expect(conv.lastServerQuota?.retryAfterSeconds, 3600);

          // 3. HTTP 429 upstream_billing maps to serverBusyOrQuota.
          mode = 'upstream_billing';
          final billing = await conv.ask(
            'Third question?',
            settings: AssistantSettings.defaults,
            instruction: 'Church grounding',
            historyKey: 'k1',
            now: DateTime(2026, 12, 15, 10, 4),
          );
          expect(billing.outcome, AssistantOutcome.serverBusyOrQuota);

          // 4. HTTP 422 safety_blocked maps to safetyBlocked.
          mode = 'safety_blocked';
          final safety = await conv.ask(
            'Fourth question?',
            settings: AssistantSettings.defaults,
            instruction: 'Church grounding',
            historyKey: 'k1',
            now: DateTime(2026, 12, 15, 10, 6),
          );
          expect(safety.outcome, AssistantOutcome.safetyBlocked);
        },
        createHttpClient: (ctx) => _AllowLocalHttpOverrides().createHttpClient(ctx),
      );
    });

    test('POST body includes model, history, and prompt while omitting instruction and parses error codes', () async {
      await HttpOverrides.runZoned(
        () async {
          final seenBodies = <Map<String, dynamic>>[];
          var nextStatus = 200;
          var nextBody = <String, dynamic>{'text': 'Reply'};
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(server.close);
          server.listen((req) async {
            final raw = await utf8.decoder.bind(req).join();
            seenBodies.add(jsonDecode(raw) as Map<String, dynamic>);
            req.response
              ..statusCode = nextStatus
              ..headers.set('content-type', 'application/json')
              ..headers.set('x-assistant-quota-remaining', '4')
              ..headers.set('x-assistant-quota-limit', '10')
              ..headers.set('x-assistant-quota-scope', 'device')
              ..write(jsonEncode(nextBody));
            await req.response.close();
          });

          final model = WorkerAssistantModel(
            endpointUrl: 'http://${server.address.address}:${server.port}/assistant',
            tokenProvider: ({forceRefresh = false}) async => 'tok',
          );

          final reply = await model.generate(
            model: ' gemini-2.5-flash ',
            instruction: 'SECRET_SERVER_GROUNDING',
            history: const [AssistantTurn(true, 'Hi'), AssistantTurn(false, 'Hello')],
            prompt: 'When is mass?',
          );
          expect(
            (
              reply,
              seenBodies.single['model'],
              seenBodies.single['prompt'],
              seenBodies.single.containsKey('instruction'),
              (seenBodies.single['history'] as List).length,
            ),
            ('Reply', 'gemini-2.5-flash', 'When is mass?', false, 2),
          );

          nextStatus = 404;
          nextBody = {'error': 'model_not_found'};
          AssistantWorkerException? notFoundErr;
          try {
            await model.generate(
              model: '   ',
              instruction: 'IGNORED',
              history: const [],
              prompt: 'Ping',
            );
          } on AssistantWorkerException catch (e) {
            notFoundErr = e;
          }
          expect(
            (
              seenBodies.last.containsKey('model'),
              notFoundErr?.statusCode,
              notFoundErr?.code,
              notFoundErr?.quota?.remaining,
              model.lastServerQuota?.limit,
            ),
            (false, 404, 'model_not_found', 4, 10),
          );
        },
        createHttpClient: (ctx) => _AllowLocalHttpOverrides().createHttpClient(ctx),
      );
    });

    test('warmUp latches admin-restricted-operation and operation-not-allowed with zero HTTP or repeat auth calls',
        () async {
      await HttpOverrides.runZoned(
        () async {
          var httpCalls = 0;
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(server.close);
          server.listen((req) async {
            httpCalls++;
            req.response.statusCode = 200;
            await req.response.close();
          });
          final endpoint = 'http://${server.address.address}:${server.port}/assistant';

          for (final msg in const [
            '[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.',
            '[firebase_auth/operation-not-allowed] Anonymous sign-in is disabled.',
          ]) {
            var authCalls = 0;
            final model = WorkerAssistantModel(
              endpointUrl: endpoint,
              tokenProvider: ({forceRefresh = false}) async {
                authCalls++;
                throw Exception(msg);
              },
            );
            await model.warmUp();
            await model.warmUp();
            await model.refreshToken();

            Object? genErr;
            try {
              await model.generate(model: 'm', instruction: '', history: const [], prompt: 'Hi');
            } catch (e) {
              genErr = e;
            }
            expect(
              (authCalls, httpCalls, model.latchedAuthError != null, isAnonymousAuthDisabledError(genErr!)),
              (1, 0, true, true),
              reason: msg,
            );
          }
        },
        createHttpClient: (ctx) => _AllowLocalHttpOverrides().createHttpClient(ctx),
      );
    });

    test('generate latches auth restriction on first send with zero HTTP connections and zero repeat auth calls',
        () async {
      await HttpOverrides.runZoned(
        () async {
          var httpCalls = 0;
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(server.close);
          server.listen((req) async {
            httpCalls++;
            req.response.statusCode = 200;
            await req.response.close();
          });

          var authCalls = 0;
          final model = WorkerAssistantModel(
            endpointUrl: 'http://${server.address.address}:${server.port}/assistant',
            tokenProvider: ({forceRefresh = false}) async {
              authCalls++;
              throw Exception('[firebase_auth/admin-restricted-operation] restricted');
            },
          );

          for (var i = 0; i < 2; i++) {
            await expectLater(
              model.generate(model: 'm', instruction: '', history: const [], prompt: 'Hi $i'),
              throwsA(predicate<Object>(isAnonymousAuthDisabledError)),
            );
          }
          expect((authCalls, httpCalls, model.latchedAuthError != null), (1, 0, true));
        },
        createHttpClient: (ctx) => _AllowLocalHttpOverrides().createHttpClient(ctx),
      );
    });
  });

  group('AssistantPage recovery cards, quota sync, and session persistence', () {
    testWidgets('in-place retry replaces failure card without duplicating the user bubble', (tester) async {
      var shouldFail = true;
      final retryCompleter = Completer<String?>();
      final model = _ScriptedModel((_, _) {
        if (shouldFail) return Future.error(TimeoutException('upstream timeout'));
        return retryCompleter.future;
      });

      await _pumpRouterApp(tester, model: model);

      await tester.enterText(find.byKey(const Key('askInput')), 'When is Friday mass?');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      // User bubble appears once; recovery card with Retry + Contact + Call + WhatsApp is shown.
      expect(find.widgetWithText(SelectableText, 'When is Friday mass?'), findsOneWidget);
      expect(find.byKey(const Key('askRetryButton')), findsOneWidget);
      expect(find.byKey(const Key('askFailureContactChip')), findsOneWidget);
      expect(find.byKey(const Key('askFailureCallButton')), findsOneWidget);
      expect(find.byKey(const Key('askFailureWhatsAppButton')), findsOneWidget);

      // Tap Retry: shows retrying status bubble and still only one user bubble.
      shouldFail = false;
      final callsBeforeRetry = model.calls.length;
      await tester.tap(find.byKey(const Key('askRetryButton')));
      await tester.pump();
      expect(find.widgetWithText(SelectableText, 'When is Friday mass?'), findsOneWidget);
      expect(find.byKey(const Key('askStatusBubble')), findsOneWidget);

      // Complete retry: failure card is replaced in-place with the reply; still only one user bubble.
      retryCompleter.complete('Friday mass is at 7:00 AM.');
      await tester.pumpAndSettle();

      expect(model.calls.length, callsBeforeRetry + 1);
      expect(find.widgetWithText(SelectableText, 'When is Friday mass?'), findsOneWidget);
      expect(find.byKey(const Key('askRetryButton')), findsNothing);
      expect(find.text('Friday mass is at 7:00 AM.'), findsOneWidget);
    });

    testWidgets('non-retryable server errors omit Retry while keeping direct church contact actions', (tester) async {
      final model = _ScriptedModel(
        (_, _) => Future.error(const AssistantWorkerException(422, 'safety_blocked')),
      );

      await _pumpRouterApp(tester, model: model);

      await tester.enterText(find.byKey(const Key('askInput')), 'Blocked question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('askRetryButton')), findsNothing);
      expect(find.byKey(const Key('askFailureContactChip')), findsOneWidget);
      expect(find.byKey(const Key('askFailureCallButton')), findsOneWidget);
      expect(find.byKey(const Key('askFailureWhatsAppButton')), findsOneWidget);
    });

    testWidgets('server quota remaining=0 reconciles caption and proactively gates composer', (tester) async {
      final model = _ScriptedModel(
        (_, _) => Future.error(
          const AssistantWorkerException(
            429,
            'ip_cap_day',
            ServerQuotaSnapshot(remaining: 0, limit: 3, scope: ServerQuotaScope.ipDay),
          ),
        ),
      );

      final router = await _pumpRouterApp(tester, model: model, usage: MemoryUsageStore());

      await tester.enterText(find.byKey(const Key('askInput')), 'Hello?');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      // Local usage is still 0, but reconciled server quota disables composer and shows banner.
      expect(find.byKey(const Key('askQuotaExhaustedBanner')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isFalse);
      expect(find.byKey(const Key('askRetryButton')), findsNothing);

      // Tapping Contact on the exhausted banner navigates to /contact.
      await tester.tap(find.byKey(const Key('askQuotaContactButton')));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/contact');
      expect(find.text('CONTACT_PAGE_MARKER'), findsOneWidget);
    });

    testWidgets('persists transcript, multi-turn history, and 1-min limiter across /ask -> /contact -> /ask',
        (tester) async {
      var callNum = 0;
      final model = _ScriptedModel((_, _) async {
        callNum++;
        return callNum == 1 ? 'First reply about Friday mass.' : 'Second reply with history.';
      });

      final router = await _pumpRouterApp(
        tester,
        model: model,
        assistantSettings: AssistantSettings.fromMap({'perDay': 5, 'perMinute': 1}),
      );

      await tester.enterText(find.byKey(const Key('askInput')), 'First question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(find.text('First reply about Friday mass.'), findsOneWidget);

      // Navigate away to /contact and back to /ask.
      router.go('/contact');
      await tester.pumpAndSettle();
      expect(find.text('CONTACT_PAGE_MARKER'), findsOneWidget);

      router.go('/ask');
      await tester.pumpAndSettle();

      // Transcript is preserved.
      expect(find.widgetWithText(SelectableText, 'First question'), findsOneWidget);
      expect(find.text('First reply about Friday mass.'), findsOneWidget);

      // Rolling 1-minute rate limit is still enforced across navigation.
      await tester.enterText(find.byKey(const Key('askInput')), 'Too fast follow-up');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(model.calls, hasLength(1));
      expect(find.textContaining('wait'), findsOneWidget);
    });

    testWidgets('completes an in-flight request when navigating away and back to /ask', (tester) async {
      final pending = Completer<String?>();
      final model = _ScriptedModel((_, _) => pending.future);

      final router = await _pumpRouterApp(tester, model: model);

      await tester.enterText(find.byKey(const Key('askInput')), 'In-flight question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pump();
      expect(find.byKey(const Key('askStatusBubble')), findsOneWidget);

      // Navigate away while request is still in-flight.
      router.go('/contact');
      await tester.pumpAndSettle();
      expect(find.text('CONTACT_PAGE_MARKER'), findsOneWidget);

      // Complete request while /ask is unmounted.
      pending.complete('Completed while away!');
      await tester.pumpAndSettle();

      // Return to /ask: reply is visible and busy indicator is gone.
      router.go('/ask');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SelectableText, 'In-flight question'), findsOneWidget);
      expect(find.text('Completed while away!'), findsOneWidget);
      expect(find.byKey(const Key('askStatusBubble')), findsNothing);
    });

    testWidgets('New conversation clears transcript and history while preserving daily and per-minute limits',
        (tester) async {
      var callNum = 0;
      final model = _ScriptedModel((_, _) async {
        callNum++;
        return callNum == 1 ? 'Reply one.' : 'Reply two.';
      });
      final usage = MemoryUsageStore();

      await _pumpRouterApp(
        tester,
        model: model,
        usage: usage,
        assistantSettings: AssistantSettings.fromMap({'perDay': 4, 'perMinute': 5}),
      );

      await tester.enterText(find.byKey(const Key('askInput')), 'Question one');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(find.text('Reply one.'), findsOneWidget);
      expect(usage.read().count, 1);

      // Tap New conversation.
      expect(find.byKey(const Key('askNewConversationButton')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askNewConversationButton')));
      await tester.pumpAndSettle();

      // Transcript is cleared, but daily quota count remains 1 (3 of 4 left).
      expect(find.text('Reply one.'), findsNothing);
      expect(usage.read().count, 1);
      expect(find.textContaining('3'), findsWidgets);

      // Next question is sent with empty multi-turn history.
      await tester.enterText(find.byKey(const Key('askInput')), 'Fresh question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(model.calls, hasLength(2));
      expect(model.calls.last.history, isEmpty);
      expect(usage.read().count, 2);
    });

    testWidgets(
        'warm-up auth restriction latches circuit breaker, shows unconfigured notice, and reports once to Sentry',
        (tester) async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (e, _, tags) => captured.add((e, Map.of(tags)));
      addTearDown(() => ErrorReporting.debugSink = null);

      var authCalls = 0;
      final model = WorkerAssistantModel(
        endpointUrl: 'http://127.0.0.1:9/assistant',
        tokenProvider: ({forceRefresh = false}) async {
          authCalls++;
          throw Exception('[firebase_auth/admin-restricted-operation] This operation is restricted to administrators only.');
        },
      );

      await _pumpRouterApp(tester, model: model);

      expect(
        (
          authCalls,
          captured.length,
          captured.single.$1 is AssistantFailure ? (captured.single.$1 as AssistantFailure).stableType : '',
          captured.single.$2['section'],
          find.textContaining('The assistant is not configured in this build.').evaluate().length,
          find.byKey(const Key('askRetryButton')).evaluate().length,
          find.byKey(const Key('askFailureContactChip')).evaluate().length,
          find.byKey(const Key('askFailureCallButton')).evaluate().length,
          find.byKey(const Key('askFailureWhatsAppButton')).evaluate().length,
        ),
        (1, 1, 'AssistantFailure(FirebaseAuthException)', 'assistant', 1, 0, 1, 1, 1),
      );

      // Subsequent sends short-circuit locally with zero auth calls and zero extra Sentry events.
      await tester.enterText(find.byKey(const Key('askInput')), 'When is Friday mass?');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(
        (authCalls, captured.length, find.byKey(const Key('askRetryButton')).evaluate().length),
        (1, 1, 0),
      );
    });

    testWidgets('send before warm-up completes latches circuit breaker and sends one redacted Sentry event',
        (tester) async {
      final captured = <Object>[];
      ErrorReporting.debugSink = (e, _, _) => captured.add(e);
      addTearDown(() => ErrorReporting.debugSink = null);

      final pendingAuth = Completer<String?>();
      var authCalls = 0;
      final model = WorkerAssistantModel(
        endpointUrl: 'http://127.0.0.1:9/assistant',
        tokenProvider: ({forceRefresh = false}) {
          authCalls++;
          return pendingAuth.future;
        },
      );

      await _pumpRouterApp(tester, model: model);

      // Submit a question before warm-up completes.
      await tester.enterText(find.byKey(const Key('askInput')), 'Private question about Friday liturgy');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pump();

      pendingAuth.completeError(Exception('[firebase_auth/operation-not-allowed] Anonymous sign-in is disabled.'));
      await tester.pumpAndSettle();
      final authCallsAfterFirst = authCalls;

      // Second send must short-circuit locally without calling tokenProvider again or re-reporting to Sentry.
      await tester.enterText(find.byKey(const Key('askInput')), 'Second question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      final reportText = captured.single.toString();
      expect(
        (
          authCalls == authCallsAfterFirst,
          captured.length,
          reportText.contains('Private question'),
          reportText.contains('AssistantFailure(FirebaseAuthException)'),
          find.byKey(const Key('askRetryButton')).evaluate().length,
          find.byKey(const Key('askFailureContactChip')).evaluate().length,
        ),
        (true, 1, false, true, 0, 2),
      );
    });

    test('computeEffectiveRemaining clears daily server locks and snapshots on next Cairo day', () {
      const zeroIpDay = ServerQuotaSnapshot(remaining: 0, limit: 3, scope: ServerQuotaScope.ipDay);
      const zeroDevice = ServerQuotaSnapshot(remaining: 0, limit: 10, scope: ServerQuotaScope.device);
      const zeroIpMinute = ServerQuotaSnapshot(
        remaining: 0,
        limit: 4,
        scope: ServerQuotaScope.ipMinute,
        retryAfterSeconds: 60,
      );

      // Same Cairo day: daily caps lock remaining to 0; ipMinute burst never locks.
      expect(
        computeEffectiveRemaining(
          localRemaining: 5,
          serverQuota: zeroIpDay,
          serverLimitOutcome: AssistantOutcome.serverRateLimitedDay,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261215',
        ),
        0,
      );
      expect(
        computeEffectiveRemaining(
          localRemaining: 5,
          serverQuota: null,
          serverLimitOutcome: AssistantOutcome.serverBusyOrQuota,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261215',
        ),
        0,
      );
      expect(
        computeEffectiveRemaining(
          localRemaining: 5,
          serverQuota: zeroDevice,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261215',
        ),
        0,
      );
      expect(
        computeEffectiveRemaining(
          localRemaining: 5,
          serverQuota: zeroIpMinute,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261215',
        ),
        5,
      );

      // Next Cairo day: yesterday's daily server locks and remaining=0 snapshots expire.
      expect(
        computeEffectiveRemaining(
          localRemaining: 10,
          serverQuota: zeroIpDay,
          serverLimitOutcome: AssistantOutcome.serverRateLimitedDay,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261216',
        ),
        10,
      );
      expect(
        computeEffectiveRemaining(
          localRemaining: 10,
          serverQuota: null,
          serverLimitOutcome: AssistantOutcome.serverBusyOrQuota,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261216',
        ),
        10,
      );
      expect(
        computeEffectiveRemaining(
          localRemaining: 10,
          serverQuota: zeroDevice,
          serverQuotaDay: '20261215',
          todayCairoDay: '20261216',
        ),
        10,
      );
    });

    testWidgets('transient upstream_rate_limit does not lock composer and remains retryable', (tester) async {
      var shouldRateLimit = true;
      final model = _ScriptedModel((_, _) async {
        if (shouldRateLimit) {
          throw const AssistantWorkerException(429, 'upstream_rate_limit');
        }
        return 'Friday liturgy is at 7:00 AM.';
      });

      await _pumpRouterApp(tester, model: model, usage: MemoryUsageStore());

      await tester.enterText(find.byKey(const Key('askInput')), 'When is Friday mass?');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      // Composer stays enabled, no quota-exhausted banner, and Retry button is available.
      expect(find.byKey(const Key('askQuotaExhaustedBanner')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isTrue);
      expect(find.byKey(const Key('askRetryButton')), findsOneWidget);

      // Retrying once burst clears succeeds in-place.
      shouldRateLimit = false;
      await tester.tap(find.byKey(const Key('askRetryButton')));
      await tester.pumpAndSettle();

      expect(find.text('Friday liturgy is at 7:00 AM.'), findsOneWidget);
      expect(find.byKey(const Key('askRetryButton')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isTrue);
    });

    testWidgets('transient ip_cap_minute does not lock composer and remains retryable', (tester) async {
      var shouldRateLimit = true;
      final model = _ScriptedModel((_, _) async {
        if (shouldRateLimit) {
          throw const AssistantWorkerException(
            429,
            'ip_cap_minute',
            ServerQuotaSnapshot(
              remaining: 0,
              limit: 4,
              scope: ServerQuotaScope.ipMinute,
              retryAfterSeconds: 60,
            ),
            60,
          );
        }
        return 'Sunday liturgy starts at 7:00 AM.';
      });

      await _pumpRouterApp(tester, model: model, usage: MemoryUsageStore());

      await tester.enterText(find.byKey(const Key('askInput')), 'When is Sunday mass?');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      // Burst per-minute rate limit must NOT lock the composer or show daily exhausted banner.
      expect(find.byKey(const Key('askQuotaExhaustedBanner')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isTrue);
      expect(find.byKey(const Key('askRetryButton')), findsOneWidget);

      shouldRateLimit = false;
      await tester.tap(find.byKey(const Key('askRetryButton')));
      await tester.pumpAndSettle();

      expect(find.text('Sunday liturgy starts at 7:00 AM.'), findsOneWidget);
      expect(find.byKey(const Key('askRetryButton')), findsNothing);
    });

    testWidgets('ip_cap_day lock clears after Cairo midnight while app stays open and survives Day 2 timeout',
        (tester) async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      // 2026-12-15 23:59 Cairo (UTC+2 in winter => 21:59Z)
      final day1Late = DateTime.utc(2026, 12, 15, 21, 59);
      // 2026-12-16 00:01 Cairo (UTC+2 in winter => 22:01Z)
      final day2Early = DateTime.utc(2026, 12, 15, 22, 1);

      var mode = 'ip_cap_day';
      final model = _ScriptedModel((_, _) async {
        if (mode == 'ip_cap_day') {
          throw const AssistantWorkerException(
            429,
            'ip_cap_day',
            ServerQuotaSnapshot(remaining: 0, limit: 3, scope: ServerQuotaScope.ipDay),
          );
        }
        if (mode == 'timeout') {
          throw TimeoutException('transient timeout');
        }
        return 'Next day answer works!';
      });

      await _pumpRouterApp(
        tester,
        model: model,
        usage: MemoryUsageStore(),
        nowStream: nowCtrl.stream,
      );
      nowCtrl.add(day1Late);
      await tester.pumpAndSettle();

      // Hit daily server quota lock on Cairo Day 1.
      await tester.enterText(find.byKey(const Key('askInput')), 'Day 1 question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('askQuotaExhaustedBanner')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isFalse);

      // Advance clock past Cairo midnight while /ask stays open.
      nowCtrl.add(day2Early);
      await tester.pumpAndSettle();

      // Exhausted banner clears and composer re-enables automatically.
      expect(find.byKey(const Key('askQuotaExhaustedBanner')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isTrue);

      // A transient timeout on Day 2 must NOT re-apply Day 1's remaining=0 snapshot.
      mode = 'timeout';
      await tester.enterText(find.byKey(const Key('askInput')), 'Day 2 question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('askQuotaExhaustedBanner')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isTrue);
      expect(find.byKey(const Key('askRetryButton')), findsOneWidget);

      // Retrying on Day 2 succeeds.
      mode = 'ok';
      await tester.tap(find.byKey(const Key('askRetryButton')));
      await tester.pumpAndSettle();

      expect(find.text('Next day answer works!'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('askInput'))).enabled, isTrue);
    });

    testWidgets('loads seasons one-shot when schedule is off and contactForm is on so fasting pauses weddings',
        (tester) async {
      final nonFastingNow = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
      final marian = Season(
        id: 'm-ask',
        key: SeasonKeys.marian,
        nameAr: 'صوم خاص',
        nameEn: 'Special Fast',
        startsAt: CairoTime.at(2026, 10, 1).toUtc(),
        endsAt: CairoTime.at(2026, 10, 15).toUtc(),
        active: true,
      );
      final scheduleOff = FeatureSettings.fromMap({
        'sections': {'schedule': false, 'contactForm': true},
      });
      final model = _ScriptedModel((_, _) async => 'Condolence bookings remain open.');

      await _pumpRouterApp(
        tester,
        model: model,
        usage: MemoryUsageStore(),
        nowStream: Stream.value(nonFastingNow),
        features: scheduleOff,
        seasons: [marian],
        contactSettings: ContactSettings.defaults,
      );

      await tester.enterText(find.byKey(const Key('askInput')), 'Can I book a wedding?');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      expect(model.calls, hasLength(1));
      final instr = model.calls.single.instruction;
      expect(instr, contains('Wedding (فرح) hall bookings are NOT accepted'));
      expect(instr, contains('occasions: Condolence (عزاء)'));
      expect(instr, isNot(contains('occasions: Wedding (فرح)')));
      // Schedule section stays hidden when Sections.schedule is off.
      expect(instr, isNot(contains('Current church season:')));
      expect(instr, isNot(contains('## Weekly liturgy schedule')));
    });

    testWidgets('wires AppConfig.geminiFallbackModel into AssistantSessionNotifier.conversation', (tester) async {
      final model = _ScriptedModel((_, _) async => 'OK');
      await _pumpRouterApp(tester, model: model, usage: MemoryUsageStore());
      final ctx = tester.element(find.byKey(const Key('askInput')));
      final container = ProviderScope.containerOf(ctx);
      final conv = container.read(assistantSessionProvider.notifier).conversation;
      expect(AppConfig.geminiFallbackModel, isNotEmpty);
      expect(conv.fallbackModel, AppConfig.geminiFallbackModel);
    });

    testWidgets('awaits async assistantSettingsProvider before precheck enforces parish maxChars limit',
        (tester) async {
      final settingsCtrl = StreamController<AssistantSettings>();
      addTearDown(settingsCtrl.close);
      final model = _ScriptedModel((_, _) async => 'Should not be called');

      await _pumpRouterApp(
        tester,
        model: model,
        usage: MemoryUsageStore(),
        assistantSettingsStream: settingsCtrl.stream,
      );

      // 60 chars is under default maxChars (500) but over the parish-configured 50-char limit.
      await tester.enterText(find.byKey(const Key('askInput')), 'a' * 60);
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pump();

      expect(model.calls, isEmpty);

      settingsCtrl.add(const AssistantSettings(rawMaxChars: 50));
      await tester.pumpAndSettle();

      expect(model.calls, isEmpty);
      expect(find.text('The question is too long (at most 50 characters).'), findsOneWidget);
      expect(find.byKey(const Key('askRetryButton')), findsNothing);
    });

    testWidgets('cold precheck keeps assistantSettingsProvider active if user navigates away before it emits',
        (tester) async {
      final settingsCtrl = StreamController<AssistantSettings>();
      addTearDown(settingsCtrl.close);
      final model = _ScriptedModel((_, _) async => 'Should not be called');

      final router = await _pumpRouterApp(
        tester,
        model: model,
        usage: MemoryUsageStore(),
        assistantSettingsStream: settingsCtrl.stream,
      );

      await tester.enterText(find.byKey(const Key('askInput')), 'a' * 60);
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pump();

      // Navigating away unmounts AssistantPage (pausing assistantSessionProvider too),
      // yet the container-owned subscription keeps assistantSettingsProvider unpaused.
      final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
      router.go('/contact');
      await tester.pumpAndSettle();
      final pausedWhileWaiting = settingsCtrl.isPaused;

      settingsCtrl.add(const AssistantSettings(rawMaxChars: 50));
      await tester.pumpAndSettle();
      final busyAfterEmit = container.read(assistantSessionProvider).busy;
      final pausedAfterCleanup = settingsCtrl.isPaused;

      router.go('/ask');
      await tester.pumpAndSettle();

      expect(
        (
          pausedWhileWaiting,
          busyAfterEmit,
          pausedAfterCleanup,
          model.calls.isEmpty,
          find.text('The question is too long (at most 50 characters).').evaluate().length,
        ),
        (false, false, true, true, 1),
      );
    });

    testWidgets('retried bubble preserves Retry button on client-side per-minute rate limit and succeeds after 1m',
        (tester) async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final t0 = DateTime.utc(2026, 12, 15, 10, 0);

      var failFirst = true;
      final model = _ScriptedModel((_, prompt) async {
        if (failFirst && prompt.contains('First question')) {
          throw const AssistantWorkerException(429, 'upstream_rate_limit');
        }
        return prompt.contains('First question') ? 'First answer recovered.' : 'Second answer ok.';
      });

      await _pumpRouterApp(
        tester,
        model: model,
        usage: MemoryUsageStore(),
        assistantSettings: const AssistantSettings(rawPerMinute: 1, rawPerDay: 10),
        nowStream: nowCtrl.stream,
      );
      nowCtrl.add(t0);
      await tester.pumpAndSettle();

      // First question fails transiently, leaving a retryable error bubble.
      await tester.enterText(find.byKey(const Key('askInput')), 'First question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askRetryButton')), findsOneWidget);

      // Second question succeeds and consumes the 1/min client rate limit at t0.
      await tester.enterText(find.byKey(const Key('askInput')), 'Second question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(find.text('Second answer ok.'), findsOneWidget);

      // Retrying the failed bubble within the same minute hits client-side rateLimitedMinute
      // but keeps the Retry button visible.
      failFirst = false;
      await tester.tap(find.byKey(const Key('askRetryButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askRetryButton')), findsOneWidget);
      expect(find.text('First answer recovered.'), findsNothing);

      // After the 1-minute rolling window expires, tapping Retry succeeds in place.
      nowCtrl.add(t0.add(const Duration(seconds: 61)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askRetryButton')));
      await tester.pumpAndSettle();
      expect(find.text('First answer recovered.'), findsOneWidget);
      expect(find.byKey(const Key('askRetryButton')), findsNothing);
    });
  });
}
