import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/widgets/feature_gate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _StubModel implements AssistantModel {
  const _StubModel(this.reply);
  final String reply;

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
  }) async =>
      reply;
}

class _AskScenario {
  const _AskScenario({
    required this.rawFeatures,
    required this.model,
    this.locale = const Locale('ar'),
    this.settings = AssistantSettings.defaults,
  });

  final FeatureSettings rawFeatures;
  final AssistantModel model;
  final Locale locale;
  final AssistantSettings settings;
}

final _runningNow = CairoTime.at(2026, 11, 2, 12 * 60).toUtc();

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

GoRouter _buildAskRouter(List<String> navigated) => GoRouter(
      initialLocation: '/ask',
      routes: [
        GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
        GoRoute(
          path: '/church-education',
          builder: (_, s) {
            navigated.add(s.uri.toString());
            return const Scaffold(
              body: FeatureGate(
                path: '/church-education',
                child: Text('EDUCATION_CONTENT'),
              ),
            );
          },
        ),
      ],
    );

Widget _buildAskApp(_AskScenario scenario, GoRouter router) => ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
        assistantSettingsProvider.overrideWith((_) => Stream.value(scenario.settings)),
        featuresStreamProvider.overrideWithValue(AsyncData(scenario.rawFeatures)),
        featuresProvider.overrideWithValue(scenario.rawFeatures.effectiveAt(_runningNow)),
        featuresReadyProvider.overrideWithValue(true),
        featuresLiveProvider.overrideWithValue(true),
        assistantVisibleProvider.overrideWithValue(true),
        firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
        connectivityProvider.overrideWithValue(const AsyncData(true)),
        assistantModelProvider.overrideWithValue(scenario.model),
        assistantUsageStoreProvider
            .overrideWith((_) async => MemoryUsageStore(usage: DailyUsage(cairoDayKey(_runningNow), 0))),
        nowProvider.overrideWith((_) => Stream.value(_runningNow)),
      ],
      child: MaterialApp.router(
        locale: scenario.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(
          scenario.locale,
          palette: ThemePresets.palettes[ThemePresets.goldenHour]!,
          key: ThemePresets.goldenHour,
        ),
        routerConfig: router,
      ),
    );

Future<List<String>> _pumpAsk(WidgetTester tester, _AskScenario scenario) async {
  tester.view.physicalSize = const Size(430, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final navigated = <String>[];
  final router = _buildAskRouter(navigated);
  addTearDown(router.dispose);

  await tester.pumpWidget(_buildAskApp(scenario, router));
  await tester.pumpAndSettle();
  return navigated;
}

Future<void> _sendQuestion(WidgetTester tester, String question) async {
  await tester.enterText(find.byKey(const Key('askInput')), question);
  await tester.pump();
  await tester.tap(find.byKey(const Key('askSendButton')));
  await tester.pumpAndSettle();
}

Future<void> _testStagedHideMeetings(WidgetTester tester) async {
  final rawFeatures = FeatureSettings.fromMap({
    'sections': {'meetings': true},
    'seasonPreset': {
      'seasonId': 's-revival',
      'seasonKey': 'revival',
      'options': ['hideMeetings'],
      'startsAt': '2026-11-01T00:00:00Z',
      'endsAt': '2026-11-10T00:00:00Z',
      'staged': {},
    },
  });
  expect(rawFeatures.effectiveAt(_runningNow).routeEnabled('/church-education'), isFalse);

  final navigated = await _pumpAsk(
    tester,
    _AskScenario(
      rawFeatures: rawFeatures,
      settings: const AssistantSettings(welcomeAr: 'للتفاصيل راجع /church-education.'),
      model: const _StubModel(
        'الاجتماعات متوقفة حاليًا خلال الموسم. راجع /church-education أو [اجتماع الشباب](/church-education/youth).',
      ),
    ),
  );

  // Welcome text links /church-education as a localized clickable link.
  final welcomeLink = find.byKey(const Key('safeMarkdownLink_0'));
  expect(welcomeLink, findsOneWidget);
  expect(find.descendant(of: welcomeLink, matching: find.text('مدارس الأحد والاجتماعات')), findsOneWidget);

  await _sendQuestion(tester, 'متى مواعيد مدارس الأحد؟');

  // Reply links exact /church-education, while sub-route /church-education/youth stays unlinked plain text.
  final replyLink = find.byKey(const Key('safeMarkdownLink_0'));
  expect(replyLink, findsOneWidget);
  expect(find.descendant(of: replyLink, matching: find.text('مدارس الأحد والاجتماعات')), findsOneWidget);
  expect(find.byKey(const Key('safeMarkdownLink_1')), findsNothing);
  expect(find.textContaining('اجتماع الشباب', findRichText: true), findsOneWidget);
  expect(find.textContaining('/church-education', findRichText: true), findsNothing);

  // Tapping the link navigates to /church-education where FeatureGate renders the calm pause notice.
  await tester.tap(replyLink);
  await tester.pumpAndSettle();
  expect(navigated, ['/church-education']);
  expect(find.byKey(const Key('educationMeetingsPausedNotice')), findsOneWidget);
}

Future<void> _testLegacyHideMeetings(WidgetTester tester) async {
  final rawFeatures = FeatureSettings.fromMap({
    'sections': {'meetings': false},
    'seasonPreset': {
      'seasonId': 's-legacy',
      'seasonKey': 'revival',
      'options': ['hideMeetings'],
      'previous': {'meetings': true},
      'startsAt': '2026-11-01T00:00:00Z',
      'endsAt': '2026-11-10T00:00:00Z',
    },
  });
  final navigated = await _pumpAsk(
    tester,
    _AskScenario(
      rawFeatures: rawFeatures,
      locale: const Locale('en'),
      model: const _StubModel('Meetings are paused during the season. Visit /church-education for details.'),
    ),
  );

  await _sendQuestion(tester, 'When is Sunday school?');

  final link = find.byKey(const Key('safeMarkdownLink_0'));
  expect(link, findsOneWidget);
  expect(find.descendant(of: link, matching: find.text('Sunday school & meetings')), findsOneWidget);

  await tester.tap(link);
  await tester.pumpAndSettle();
  expect(navigated, ['/church-education']);
  expect(find.byKey(const Key('educationMeetingsPausedNotice')), findsOneWidget);
}

Future<void> _testManualDisable(WidgetTester tester) async {
  final rawFeatures = FeatureSettings.fromMap({
    'sections': {'meetings': false},
  });
  await _pumpAsk(
    tester,
    _AskScenario(
      rawFeatures: rawFeatures,
      model: const _StubModel('راجع /church-education للتفاصيل.'),
    ),
  );

  await _sendQuestion(tester, 'متى مواعيد الاجتماعات؟');

  expect(find.byKey(const Key('safeMarkdownLink_0')), findsNothing);
  expect(find.textContaining('مدارس الأحد والاجتماعات', findRichText: true), findsOneWidget);
  expect(find.textContaining('/church-education', findRichText: true), findsNothing);
}

void main() {
  group('AssistantPage paused meetings link gate & disabled route labels', () {
    testWidgets(
      'renders clickable /church-education link during staged hideMeetings and navigates to pause notice',
      _testStagedHideMeetings,
    );
    testWidgets(
      'renders clickable /church-education link during legacy hideMeetings preset',
      _testLegacyHideMeetings,
    );
    testWidgets(
      'degrades bare /church-education to localized plain text when meetings are manually disabled',
      _testManualDisable,
    );
  });
}
