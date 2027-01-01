import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/bidi.dart' show formatWesternBidi;
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets, contrastRatio;
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/widgets/assistant_gate.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/coptic_cross.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
  nameEn: 'St. Maximus & St. Domadius Church',
  addressAr: 'آخر شارع 45، العصافرة قبلي، الإسكندرية',
  addressEn: 'End of St. 45, El-Asafra, Alexandria',
  phones: [PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '035368888')],
  whatsapp: '201001234567',
);

class _StubModel implements AssistantModel, AssistantServerGrounded {
  _StubModel({this.pending, this.reply = 'قداس الجمعة يبدأ الساعة 7:00 صباحًا.', this.fail = false});

  final Completer<String?>? pending;
  final String reply;
  final bool fail;
  final List<String> prompts = [];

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
    prompts.add(prompt);
    if (pending != null) return pending!.future;
    if (fail) throw StateError('simulated error');
    return reply;
  }
}

class _PendingSettingsRepo extends SeedRepository {
  _PendingSettingsRepo(super.seed, this._stream);
  final Stream<ChurchSettings> _stream;
  @override
  Stream<ChurchSettings> settings() => _stream;
}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

const _defaultAskSettings = AssistantSettings(
  showSuggestions: true,
  suggestionsAr: 'متى قداس الجمعة؟\nما قراءات اليوم؟\nمواعيد قداسات الصوم؟\nكيف أتواصل مع الكنيسة؟\nمواعيد اجتماعات الشباب؟',
  suggestionsEn:
      'When is Friday liturgy?\nWhat are today readings?\nLiturgy times during fasting?\nHow to contact the church?\nYouth meeting times?',
);

class _AskViewport {
  const _AskViewport({
    this.locale = const Locale('ar'),
    this.size = const Size(390, 844),
    this.textScale = 1.0,
    this.disableAnimations = false,
  });

  final Locale locale;
  final Size size;
  final double textScale;
  final bool disableAnimations;
}

class _AskStubs {
  const _AskStubs({
    this.model,
    this.settings = _defaultAskSettings,
    this.themeKey = ThemePresets.goldenHour,
  });

  final AssistantModel? model;
  final AssistantSettings settings;
  final String themeKey;
}

GoRouter _buildAskRouter() => GoRouter(
  initialLocation: '/ask',
  routes: [
    GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
    GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('MASS_DEST'))),
    GoRoute(path: '/readings', builder: (_, _) => const Scaffold(body: Text('READINGS_DEST'))),
    GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT_DEST'))),
  ],
);

Widget _buildAskScope(GoRouter router, _AskViewport viewport, _AskStubs stubs) {
  final now = CairoTime.at(2026, 12, 23, 12 * 60).toUtc();
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
      settingsProvider.overrideWithValue(const AsyncData(_church)),
      assistantSettingsProvider.overrideWithValue(AsyncData(stubs.settings)),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      featuresLiveProvider.overrideWithValue(true),
      assistantVisibleProvider.overrideWithValue(true),
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
      connectivityProvider.overrideWithValue(const AsyncData(true)),
      assistantModelProvider.overrideWithValue(stubs.model ?? _StubModel()),
      assistantUsageStoreProvider.overrideWith(
        (_) async => MemoryUsageStore(usage: DailyUsage(cairoDayKey(now), 0)),
      ),
      nowProvider.overrideWithValue(AsyncData(now)),
    ],
    child: MaterialApp.router(
      locale: viewport.locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(viewport.locale, palette: ThemePresets.palettes[stubs.themeKey]!, key: stubs.themeKey),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(viewport.textScale),
          disableAnimations: viewport.disableAnimations,
        ),
        child: child!,
      ),
      routerConfig: router,
    ),
  );
}

Future<GoRouter> _pumpAsk(
  WidgetTester tester, {
  _AskViewport viewport = const _AskViewport(),
  _AskStubs stubs = const _AskStubs(),
}) async {
  tester.view.physicalSize = viewport.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final router = _buildAskRouter();
  addTearDown(router.dispose);

  await tester.pumpWidget(_buildAskScope(router, viewport, stubs));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Pure-Dart rankAssistantFollowUps', () {
    test('filters out already-asked prompts (trimmed/case-insensitive), ranks by topic affinity, and caps at 3', () {
      final result = rankAssistantFollowUps(
        candidates: const [
          '  When is Friday liturgy? ',
          'How to contact the church?',
          'Liturgy times during fasting?',
          'What are today readings?',
          'Youth meeting times?',
          'Liturgy times during fasting?',
        ],
        askedQuestions: const ['when is friday liturgy?'],
        lastQuestion: 'When is Friday liturgy?',
        lastReply: 'The Friday liturgy starts at 7:00 AM.',
      );
      expect(result, hasLength(3));
      expect(result, isNot(contains('When is Friday liturgy?')));
      expect(result.first, 'Liturgy times during fasting?');
    });

    test('ranks Arabic reading follow-ups highest after a Katameros turn', () {
      final result = rankAssistantFollowUps(
        candidates: const [
          'عنوان الكنيسة والمواصلات',
          'مواعيد الاجتماعات الأسبوعية',
          'قراءات القطمارس اليوم إيه؟',
          'مواعيد قداسات الجمعة؟',
        ],
        askedQuestions: const ['مواعيد قداسات الجمعة؟'],
        lastQuestion: 'ما سنكسار اليوم؟',
        lastReply: 'يمكنك متابعة قراءات اليوم والسنكسار.',
      );
      expect(result, hasLength(3));
      expect(result.first, 'قراءات القطمارس اليوم إيه؟');
    });

    test('avoids ASCII substring false positives on unrelated English words (shall vs hall, silent vs lent)', () {
      final result = rankAssistantFollowUps(
        candidates: const [
          'What is Friday liturgy?',
          'How can I book a church hall?',
          'Where are youth meetings held?',
        ],
        askedQuestions: const [],
        lastQuestion: 'What shall I bring with me? It was silent and excellent!',
        lastReply: 'Thank you for asking.',
      );
      expect(result.first, 'What is Friday liturgy?');
    });
  });

  group('AssistantGate & AssistantUnavailablePage emblem, loading skeleton, and route shortcuts', () {
    testWidgets('loading gate renders CopticCross emblem, PosterStateCard.loading, and zero spinners/sparkles',
        (tester) async {
      final ctrl = StreamController<ChurchSettings>();
      addTearDown(ctrl.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(_PendingSettingsRepo(_loadSeed(), ctrl.stream)),
            assistantVisibleProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(body: AssistantGate(builder: (_) => const Text('LOADED'))),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PageBody), findsOneWidget);
      expect(tester.widget<PageBody>(find.byType(PageBody)).maxContentWidth, 928);
      expect(find.byType(PosterStateCard), findsOneWidget);
      expect(tester.widget<PosterStateCard>(find.byType(PosterStateCard)).semanticLabel, 'جارٍ تحميل الصفحة…');
      expect(find.byType(CopticCross), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);
    });

    testWidgets('loading gate localizes PosterStateCard semanticLabel for English locale', (tester) async {
      final ctrl = StreamController<ChurchSettings>();
      addTearDown(ctrl.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(_PendingSettingsRepo(_loadSeed(), ctrl.stream)),
            assistantVisibleProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: Scaffold(body: AssistantGate(builder: (_) => const Text('LOADED'))),
          ),
        ),
      );
      await tester.pump();

      final card = tester.widget<PosterStateCard>(find.byType(PosterStateCard));
      expect(card.semanticLabel, 'Loading page…');
    });

    testWidgets('AssistantPage loading state localizes PosterStateCard semanticLabel and shows CopticCross emblem',
        (tester) async {
      final ctrl = StreamController<ChurchSettings>();
      addTearDown(ctrl.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(_PendingSettingsRepo(_loadSeed(), ctrl.stream)),
            assistantVisibleProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: AssistantPage()),
          ),
        ),
      );
      await tester.pump();

      final card = tester.widget<PosterStateCard>(find.byType(PosterStateCard));
      expect(card.semanticLabel, 'Loading page…');
      expect(find.byType(CopticCross), findsOneWidget);
    });

    testWidgets('unavailable page uses CopticCross and adds enabled /mass-schedule and /readings stadium shortcuts',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final router = GoRouter(
        initialLocation: '/ask',
        routes: [
          GoRoute(path: '/ask', builder: (_, _) => Scaffold(body: AssistantGate(builder: (_) => const Text('NEVER')))),
          GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('MASS_DEST'))),
          GoRoute(path: '/readings', builder: (_, _) => const Scaffold(body: Text('READINGS_DEST'))),
          GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT_DEST'))),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            settingsProvider.overrideWithValue(const AsyncData(_church)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            assistantVisibleProvider.overrideWithValue(false),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('askUnavailableCard')), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);
      expect(find.byIcon(Icons.smart_toy_outlined), findsNothing);
      expect(find.byType(CopticCross), findsNWidgets(2));
      expect(find.byKey(const Key('askUnavailableMassSchedule')), findsOneWidget);
      expect(find.byKey(const Key('askUnavailableReadings')), findsOneWidget);

      for (final key in const [Key('askUnavailableMassSchedule'), Key('askUnavailableReadings')]) {
        final sz = tester.getSize(find.byKey(key));
        expect(sz.width, greaterThanOrEqualTo(48));
        expect(sz.height, greaterThanOrEqualTo(48));
      }

      await tester.tap(find.byKey(const Key('askUnavailableMassSchedule')));
      await tester.pumpAndSettle();
      expect(find.text('MASS_DEST'), findsOneWidget);

      router.go('/ask');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askUnavailableReadings')));
      await tester.pumpAndSettle();
      expect(find.text('READINGS_DEST'), findsOneWidget);
    });

    testWidgets('unavailable shortcuts respect features.routeEnabled gating', (tester) async {
      final router = GoRouter(
        initialLocation: '/ask',
        routes: [
          GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantUnavailablePage())),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            settingsProvider.overrideWithValue(const AsyncData(_church)),
            featuresProvider.overrideWithValue(
              FeatureSettings.fromMap({'sections': {'schedule': false, 'dailyVerse': false}}),
            ),
            assistantVisibleProvider.overrideWithValue(false),
          ],
          child: MaterialApp.router(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('askUnavailableMassSchedule')), findsNothing);
      expect(find.byKey(const Key('askUnavailableReadings')), findsOneWidget);
    });
  });

  group('Warm-gold typing dots in _statusBubble', () {
    testWidgets('renders warm-gold typing dots without CircularProgressIndicator and zero tickers when disableAnimations is true',
        (tester) async {
      final pending = Completer<String?>();
      await _pumpAsk(
        tester,
        viewport: const _AskViewport(disableAnimations: true),
        stubs: _AskStubs(model: _StubModel(pending: pending)),
      );

      await tester.enterText(find.byKey(const Key('askInput')), 'متى قداس الجمعة؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      // Under disableAnimations: true, zero running tickers exist so pumpAndSettle completes immediately!
      await tester.pumpAndSettle();

      final status = find.byKey(const Key('askStatusBubble'));
      expect(status, findsOneWidget);
      expect(find.descendant(of: status, matching: find.byKey(const Key('askTypingDots'))), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final sem = tester.widget<Semantics>(find.ancestor(of: status, matching: find.byType(Semantics)).first);
      expect(sem.properties.liveRegion, isTrue);

      pending.complete('قداس الجمعة الساعة 7:00 صباحًا.');
      await tester.pumpAndSettle();
      expect(status, findsNothing);
    });

    testWidgets('toggling disableAnimations false -> true -> false while pending recreates ticker without error',
        (tester) async {
      final pending = Completer<String?>();
      final disableNotifier = ValueNotifier<bool>(false);
      addTearDown(disableNotifier.dispose);
      final router = _buildAskRouter();
      addTearDown(router.dispose);
      final now = CairoTime.at(2026, 12, 23, 12 * 60).toUtc();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            settingsProvider.overrideWithValue(const AsyncData(_church)),
            assistantSettingsProvider.overrideWithValue(const AsyncData(_defaultAskSettings)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            featuresLiveProvider.overrideWithValue(true),
            assistantVisibleProvider.overrideWithValue(true),
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
            connectivityProvider.overrideWithValue(const AsyncData(true)),
            assistantModelProvider.overrideWithValue(_StubModel(pending: pending)),
            assistantUsageStoreProvider.overrideWith((_) async => MemoryUsageStore(usage: DailyUsage(cairoDayKey(now), 0))),
            nowProvider.overrideWithValue(AsyncData(now)),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            builder: (context, child) => ValueListenableBuilder<bool>(
              valueListenable: disableNotifier,
              builder: (_, disable, _) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: disable),
                child: child!,
              ),
            ),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('askInput')), 'متى قداس الجمعة؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pump();
      final stateBefore = tester.state(find.byKey(const Key('askTypingDots')));

      disableNotifier.value = true;
      await tester.pumpAndSettle();
      expect(tester.state(find.byKey(const Key('askTypingDots'))), same(stateBefore));

      disableNotifier.value = false;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.state(find.byKey(const Key('askTypingDots'))), same(stateBefore));

      pending.complete('قداس الجمعة الساعة 7:00 صباحًا.');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askStatusBubble')), findsNothing);
    });
  });

  group('Contextual inline follow-up prompt strip', () {
    testWidgets('shows up to 3 unasked topic-ranked follow-up chips below completed reply and submits on tap',
        (tester) async {
      final model = _StubModel(reply: 'سهرات كيهك والقداسات مستمرة يوميًا الساعة 7:00 صباحًا.');
      await _pumpAsk(
        tester,
        stubs: _AskStubs(model: model, settings: const AssistantSettings(showSuggestions: true)),
      );

      expect(find.byKey(const Key('askFollowUpStrip')), findsNothing);

      await tester.enterText(find.byKey(const Key('askInput')), 'مواعيد سهرات وتسابيح كيهك إيه؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();

      final strip = find.byKey(const Key('askFollowUpStrip'));
      expect(strip, findsOneWidget);
      expect(find.byKey(const Key('askFollowUpHeading')), findsOneWidget);
      expect(find.text('أسئلة أخرى'), findsOneWidget);

      final chips = find.descendant(of: strip, matching: find.byType(ActionChip));
      expect(chips, findsNWidgets(3));
      expect(find.descendant(of: strip, matching: find.text('مواعيد سهرات وتسابيح كيهك إيه؟')), findsNothing);

      for (var i = 0; i < 3; i++) {
        final sz = tester.getSize(chips.at(i));
        expect(sz.width, greaterThanOrEqualTo(48));
        expect(sz.height, greaterThanOrEqualTo(48));
      }

      // First ranked follow-up should have Kiahk liturgy topic affinity.
      final firstChipText = tester.widget<Text>(
        find.descendant(of: chips.first, matching: find.byType(Text)).first,
      );
      expect(firstChipText.data, 'مواعيد قداسات شهر كيهك؟');

      await tester.ensureVisible(chips.first);
      await tester.pumpAndSettle();
      await tester.tap(chips.first);
      await tester.pumpAndSettle();

      expect(model.prompts, hasLength(2));
      expect(model.prompts.last, contains('مواعيد قداسات شهر كيهك؟'));
      expect(find.descendant(of: strip, matching: find.text('مواعيد قداسات شهر كيهك؟')), findsNothing);
    });

    testWidgets('hides follow-up strip on error replies and when quota is exhausted', (tester) async {
      await _pumpAsk(tester, stubs: _AskStubs(model: _StubModel(fail: true)));
      await tester.enterText(find.byKey(const Key('askInput')), 'متى قداس الجمعة؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askFollowUpStrip')), findsNothing);

      await _pumpAsk(
        tester,
        stubs: _AskStubs(
          settings: AssistantSettings.fromMap({
            'perDay': 1,
            'showSuggestions': true,
            'suggestionsAr': 'متى قداس الجمعة؟\nما قراءات اليوم؟',
          }),
        ),
      );
      await tester.enterText(find.byKey(const Key('askInput')), 'متى قداس الجمعة؟');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askFollowUpStrip')), findsNothing);
    });
  });

  group('Reactive askSendButton & 80%-threshold askCharCounter', () {
    testWidgets('disables askSendButton on empty/whitespace input and reveals askCharCounter only at >= 80%',
        (tester) async {
      await _pumpAsk(
        tester,
        stubs: _AskStubs(
          settings: AssistantSettings.fromMap({'maxChars': 100, 'showSuggestions': false}),
        ),
      );

      IconButton sendBtn() => tester.widget<IconButton>(find.byKey(const Key('askSendButton')));

      expect(sendBtn().onPressed, isNull);
      expect(find.byKey(const Key('askCharCounter')), findsNothing);

      await tester.enterText(find.byKey(const Key('askInput')), '   \n\t  ');
      await tester.pump();
      expect(sendBtn().onPressed, isNull);
      expect(find.byKey(const Key('askCharCounter')), findsNothing);

      await tester.enterText(find.byKey(const Key('askInput')), 'أ' * 79);
      await tester.pump();
      expect(sendBtn().onPressed, isNotNull);
      expect(find.byKey(const Key('askCharCounter')), findsNothing);

      await tester.enterText(find.byKey(const Key('askInput')), 'أ' * 80);
      await tester.pump();
      expect(sendBtn().onPressed, isNotNull);
      expect(find.byKey(const Key('askCharCounter')), findsOneWidget);
      expect(find.text(formatWesternBidi('80/100')), findsOneWidget);
    });

    testWidgets('composer askCharCounter and precheck agree on vocalized Arabic and multi-code-unit emojis',
        (tester) async {
      final model = _StubModel(reply: 'تمت الإجابة.');
      await _pumpAsk(
        tester,
        stubs: _AskStubs(
          model: model,
          settings: AssistantSettings.fromMap({'maxChars': 50, 'perMinute': 10, 'perDay': 10, 'showSuggestions': false}),
        ),
      );

      // 48 vocalized Arabic graphemes ("بَ" * 48) = 96 UTF-16 code units (> 50).
      final vocalized = 'بَ' * 48;
      await tester.enterText(find.byKey(const Key('askInput')), vocalized);
      await tester.pump();
      expect(find.text(formatWesternBidi('48/50')), findsOneWidget);

      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(model.prompts, hasLength(1));
      expect(find.textContaining('الحد الأقصى'), findsNothing);

      // 50 surrogate-pair emojis ("🙏" * 50) = 100 UTF-16 code units (> 50).
      final emojis = '🙏' * 50;
      await tester.enterText(find.byKey(const Key('askInput')), emojis);
      await tester.pump();
      expect(find.text(formatWesternBidi('50/50')), findsOneWidget);

      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      expect(model.prompts, hasLength(2));
      expect(find.textContaining('الحد الأقصى'), findsNothing);
    });
  });

  group('Responsive layout (320/390/400/1366px @ 200% scale) & 5-theme contrast guardrails', () {
    testWidgets('renders without overflow across 320/390/400/1366px and 200% text scale in AR and EN', (tester) async {
      const cases = [
        (Locale('ar'), Size(320, 740), 1.0),
        (Locale('ar'), Size(390, 844), 1.0),
        (Locale('ar'), Size(400, 844), 1.0),
        (Locale('ar'), Size(1366, 900), 1.0),
        (Locale('ar'), Size(320, 844), 2.0),
        (Locale('en'), Size(390, 844), 2.0),
      ];
      for (final (locale, size, scale) in cases) {
        await _pumpAsk(tester, viewport: _AskViewport(locale: locale, size: size, textScale: scale));
        await tester.enterText(
          find.byKey(const Key('askInput')),
          locale.languageCode == 'ar' ? 'متى قداس الجمعة؟' : 'When is Friday liturgy?',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('askSendButton')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('askFollowUpStrip')), findsOneWidget, reason: '$locale $size $scale');
        expect(tester.takeException(), isNull, reason: '$locale $size $scale');
      }
    });

    testWidgets('maintains >= 4.5:1 contrast across all 5 seasonal themes including holyWeek', (tester) async {
      for (final themeKey in ThemePresets.palettes.keys) {
        await _pumpAsk(tester, stubs: _AskStubs(themeKey: themeKey));
        await tester.enterText(find.byKey(const Key('askInput')), 'متى قداس الجمعة؟');
        await tester.pump();
        await tester.tap(find.byKey(const Key('askSendButton')));
        await tester.pumpAndSettle();

        final strip = find.byKey(const Key('askFollowUpStrip'));
        final chip = tester.widget<ActionChip>(find.descendant(of: strip, matching: find.byType(ActionChip)).first);
        final chipLabel = chip.label as Text;
        expect(
          contrastRatio(chipLabel.style!.color!.toARGB32(), chip.backgroundColor!.toARGB32()),
          greaterThanOrEqualTo(4.5),
          reason: '$themeKey follow-up chip contrast',
        );

        final sendStyle = tester.widget<IconButton>(find.byKey(const Key('askSendButton'))).style!;
        expect(
          contrastRatio(
            sendStyle.foregroundColor!.resolve({})!.toARGB32(),
            sendStyle.backgroundColor!.resolve({})!.toARGB32(),
          ),
          greaterThanOrEqualTo(4.5),
          reason: '$themeKey send button contrast',
        );
      }
    });

    test('source files contain zero raw spinners, sparkle/robot icons, or forbidden saveLayer/BackdropFilter/ShaderMask',
        () {
      for (final path in const [
        'lib/ui/pages/assistant_page.dart',
        'lib/ui/widgets/assistant_gate.dart',
      ]) {
        final src = File(path).readAsStringSync();
        for (final forbidden in const [
          'CircularProgressIndicator',
          'Icons.auto_awesome_rounded',
          'Icons.smart_toy_outlined',
          'BackdropFilter',
          'ShaderMask',
          'saveLayer',
        ]) {
          expect(src, isNot(contains(forbidden)), reason: '$path must not contain $forbidden');
        }
      }
    });
  });
}
