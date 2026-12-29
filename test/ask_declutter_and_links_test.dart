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
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets, contrastRatio;
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/safe_markdown.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeModel implements AssistantModel {
  _FakeModel({this.fail = false, this.replyOverride});
  final bool fail;
  final String? replyOverride;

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
    if (fail) throw StateError('simulated error');
    return replyOverride ??
        'أهلاً بك. يمكنك متابعة قناة الكنيسة على واتساب: '
            'https://whatsapp.com/channel/0029Vb6Kmbs2UPBMUcrlVB0g '
            'أو قراءة https://katameros.app/readings/2026-12-23 '
            'أو الاتصال على 035368888.';
  }
}

class _AskHarnessOpts {
  const _AskHarnessOpts({
    this.locale = const Locale('ar'),
    this.size = const Size(390, 844),
    this.textScale = 1.0,
    this.themeKey = ThemePresets.goldenHour,
    this.fail = false,
    this.suggestions = const [],
    this.replyOverride,
  });

  final Locale locale;
  final Size size;
  final double textScale;
  final String themeKey;
  final bool fail;
  final List<String> suggestions;
  final String? replyOverride;
}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

GoRouter _askRouter(List<String> navigated) => GoRouter(
      initialLocation: '/ask',
      routes: [
        GoRoute(path: '/ask', builder: (_, _) => const Scaffold(body: AssistantPage())),
        GoRoute(
          path: '/readings',
          builder: (_, s) {
            navigated.add(s.uri.toString());
            return const Scaffold(body: Text('READINGS_INDEX'));
          },
        ),
        GoRoute(
          path: '/readings/:date',
          builder: (_, s) {
            navigated.add(s.uri.toString());
            return Scaffold(body: Text('READINGS:${s.pathParameters['date']}'));
          },
        ),
        GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('MASS'))),
        GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('CONTACT'))),
      ],
    );

Future<List<String>> _pumpAsk(WidgetTester tester, [_AskHarnessOpts opts = const _AskHarnessOpts()]) async {
  tester.view.physicalSize = opts.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final navigated = <String>[];
  final now = CairoTime.at(2026, 12, 23, 12 * 60).toUtc();
  final joined = opts.suggestions.join('\n');
  final cfg = AssistantSettings(
    showSuggestions: opts.suggestions.isNotEmpty,
    suggestionsAr: joined,
    suggestionsEn: joined,
  );
  final router = _askRouter(navigated);
  addTearDown(router.dispose);

  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
      assistantSettingsProvider.overrideWith((_) => Stream.value(cfg)),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      featuresLiveProvider.overrideWithValue(true),
      assistantVisibleProvider.overrideWithValue(true),
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
      connectivityProvider.overrideWithValue(const AsyncData(true)),
      assistantModelProvider.overrideWithValue(_FakeModel(fail: opts.fail, replyOverride: opts.replyOverride)),
      assistantUsageStoreProvider.overrideWith((_) async => MemoryUsageStore(usage: DailyUsage(cairoDayKey(now), 0))),
      nowProvider.overrideWith((_) => Stream.value(now)),
    ],
    child: MaterialApp.router(
      locale: opts.locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(opts.locale, palette: ThemePresets.palettes[opts.themeKey]!, key: opts.themeKey),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(opts.textScale)),
        child: child!,
      ),
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();
  return navigated;
}

Future<void> _testTopEventCard(WidgetTester tester) async {
  final now = CairoTime.at(2026, 12, 23, 12 * 60).toUtc();
  String? visited;
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: TopEventCard())),
      GoRoute(
        path: '/readings/:date',
        builder: (_, s) {
          visited = s.uri.path;
          return Text('READINGS:${s.pathParameters['date']}');
        },
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      featuresLiveProvider.overrideWithValue(true),
      nowProvider.overrideWith((_) => Stream.value(now)),
      topEventProvider.overrideWithValue(const TopEvent(
        kind: TopEventKind.commemoration,
        titleAr: 'تذكار القديسة أوفيمية',
        titleEn: 'Commemoration of St. Euphemia',
        fromKatameros: true,
      )),
    ],
    child: MaterialApp.router(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();

  expect(find.textContaining('katameros.app'), findsNothing);
  await tester.tap(find.byKey(const Key('readKatamerosButton')));
  await tester.pumpAndSettle();
  expect(visited, '/readings/2026-12-23');
}

Future<void> _testReadingsPageCredit(WidgetTester tester) async {
  final fixture = {
    'date': '2026-12-23',
    'coptic': '14/4/1743',
    'titleAr': 'تذكار يومي',
    'titleEn': 'Daily commemoration',
    'sections': [
      {
        'key': 'liturgy',
        'titleAr': 'قداس',
        'titleEn': 'Liturgy',
        'readings': [
          {
            'kind': 'gospel',
            'titleAr': 'الإنجيل',
            'titleEn': 'Gospel',
            'refAr': 'لوقا 7:36',
            'refEn': 'Luke 7:36',
            'textAr': 'نص القراءة للاختبار.',
            'textEn': 'Reading text for test.',
          },
        ],
      },
    ],
    'source': 'api.katameros.app',
  };
  SharedPreferences.setMockInitialValues({'church_portal_readings_2026-12-23': jsonEncode(fixture)});
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      home: const Scaffold(body: ReadingsPage(dateIso: '2026-12-23')),
    ),
  ));
  await tester.pumpAndSettle();

  await tester.scrollUntilVisible(find.textContaining('katameros.app'), 400, scrollable: find.byType(Scrollable).last);
  final credit = tester.widget<Text>(find.textContaining('katameros.app'));
  expect(credit.style?.fontSize, lessThanOrEqualTo(12.5));
}

void _registerTopEventAndReadingsTests() {
  testWidgets(
    'TopEventCard routes internally to /readings/<iso> and omits katamerosCredit on Home',
    _testTopEventCard,
  );
  testWidgets(
    'ReadingsPage retains katamerosCredit as small muted secondary text',
    _testReadingsPageCredit,
  );
}

Future<void> _testKatamerosInternalNavigation(WidgetTester tester) async {
  final launched = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    final args = call.arguments;
    if (args is Map && args['url'] is String) launched.add(args['url'] as String);
    return true;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  final navigated = await _pumpAsk(tester);
  await tester.enterText(find.byKey(const Key('askInput')), 'ما قراءات اليوم؟');
  await tester.pump();
  await tester.tap(find.byKey(const Key('askSendButton')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('safeMarkdownLink_1')));
  await tester.pumpAndSettle();
  expect(navigated, ['/readings/2026-12-23']);
  expect(launched, isEmpty);
}

Future<void> _testEmptyAndActiveDeclutter(WidgetTester tester) async {
  await _pumpAsk(tester, const _AskHarnessOpts(suggestions: ['متى القداس؟']));

  expect(find.byType(PageHeader), findsNothing);
  expect(find.byType(PosterSurfaceCard), findsNothing);
  expect(find.byKey(const Key('askChatSurface')), findsNothing);
  expect(find.byKey(const Key('askCompactHeader')), findsNothing);
  expect(find.byKey(const Key('askNewConversationButton')), findsNothing);
  final listView = tester.widget<ListView>(find.byKey(const Key('askChatList')));
  expect(listView.keyboardDismissBehavior, ScrollViewKeyboardDismissBehavior.onDrag);
  expect(
    find.descendant(of: find.byType(AssistantPage), matching: find.byIcon(Icons.auto_awesome_rounded)),
    findsNothing,
  );
  expect(find.byKey(const Key('askStarterReadingsButton')), findsOneWidget);
  expect(find.byKey(const Key('askSuggestedHeading')), findsOneWidget);
  expect(find.text('أسئلة مقترحة'), findsOneWidget);
  expect(
    tester.getBottomLeft(find.byKey(const Key('askSuggestedHeading'))).dy,
    lessThanOrEqualTo(tester.getTopLeft(find.byType(ActionChip)).dy + 1),
  );
  expect(find.byType(ActionChip), findsOneWidget);

  final askInput = tester.widget<TextField>(find.byKey(const Key('askInput')));
  expect(askInput.decoration?.counterText, isNull);
  expect(find.byKey(const Key('askCharCounter')), findsNothing);
  final threshold = (AssistantSettings.defaults.maxChars * 0.8).ceil();
  await tester.enterText(find.byKey(const Key('askInput')), 'أ' * threshold);
  await tester.pump();
  final quotaY = tester.getCenter(find.byKey(const Key('askQuotaCaption'))).dy;
  final counterY = tester.getCenter(find.byKey(const Key('askCharCounter'))).dy;
  expect((quotaY - counterY).abs(), lessThan(6));

  await tester.enterText(find.byKey(const Key('askInput')), 'متى القداس؟');
  await tester.pump();
  await tester.tap(find.byKey(const Key('askSendButton')));
  await tester.pumpAndSettle();

  expect(find.byType(PageHeader), findsNothing);
  expect(find.byType(PageIntro), findsNothing);
  expect(find.byKey(const Key('askSuggestedHeading')), findsNothing);
  expect(find.byKey(const Key('askCompactHeader')), findsNothing);
  expect(find.byType(PosterSurfaceCard), findsNothing);
  expect(
    find.descendant(of: find.byKey(const Key('askChatList')), matching: find.byKey(const Key('askNewConversationButton'))),
    findsOneWidget,
  );
  expect(find.byKey(const Key('askStarterReadingsButton')), findsNothing);
  expect(find.byType(ActionChip), findsNothing);
  expect(find.byType(SafeMarkdown), findsOneWidget);
  expect(find.byKey(const Key('safeMarkdownLinksBar')), findsOneWidget);
  final userAlign = tester.widget<Align>(
    find.ancestor(of: find.byType(SelectableText), matching: find.byType(Align)).first,
  );
  expect(userAlign.alignment, AlignmentDirectional.centerStart);
  expect(tester.takeException(), isNull);
}

Future<void> _testComposerPlacement(WidgetTester tester) async {
  await _pumpAsk(tester, const _AskHarnessOpts(size: Size(390, 844), suggestions: ['متى القداس؟']));
  expect(tester.getSize(find.byKey(const Key('askChatList'))).width, 390);
  expect(tester.getRect(find.byKey(const Key('askChatContent'))).left, 16);
  expect(
    find.descendant(of: find.byKey(const Key('askChatList')), matching: find.byKey(const Key('askInput'))),
    findsNothing,
  );
  expect(
    find.descendant(of: find.byKey(const Key('askComposer')), matching: find.byType(SafeArea)),
    findsOneWidget,
  );

  await _pumpAsk(tester, const _AskHarnessOpts(size: Size(1366, 900), locale: Locale('en'), suggestions: ['Times?']));
  expect(find.text('Suggested questions'), findsOneWidget);
  expect(tester.getSize(find.byKey(const Key('askChatList'))).width, 1366);
  expect(tester.getSize(find.byKey(const Key('askChatContent'))).width, 928);
  expect(
    find.descendant(of: find.byKey(const Key('askChatList')), matching: find.byKey(const Key('askInput'))),
    findsNothing,
  );
  expect(
    find.descendant(of: find.byKey(const Key('askComposer')), matching: find.byType(SafeArea)),
    findsOneWidget,
  );
}

Future<void> _testAssistantReadingAliasNav(WidgetTester tester) async {
  final navigated = await _pumpAsk(
    tester,
    const _AskHarnessOpts(replyOverride: 'يمكنك قراءة اليوم من /reading أو /readings.'),
  );
  await tester.enterText(find.byKey(const Key('askInput')), 'ما قراءات اليوم؟');
  await tester.pump();
  await tester.tap(find.byKey(const Key('askSendButton')));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('safeMarkdownLink_0')));
  await tester.pumpAndSettle();
  expect(navigated, ['/readings/2026-12-23']);
}

void _registerAskKatamerosAndDeclutterTests() {
  testWidgets('assistant reply with Katameros URL navigates internally via GoRouter', _testKatamerosInternalNavigation);
  testWidgets('assistant reply with /reading or /readings routes to today date', _testAssistantReadingAliasNav);
  testWidgets(
    'renders unboxed full-page chat without redundant headers and keeps new-conversation inside scroll',
    _testEmptyAndActiveDeclutter,
  );
  testWidgets('pins composer in SafeArea and centers 928 desktop / 16px mobile content', _testComposerPlacement);
}

void _expectMinContrast(ButtonStyle? style, {double min = 4.5, Color? fallbackBg}) {
  final fg = style!.foregroundColor!.resolve({})!;
  final bg = style.backgroundColor?.resolve({}) ?? fallbackBg!;
  expect(contrastRatio(fg.toARGB32(), bg.toARGB32()), greaterThanOrEqualTo(min));
}

void _expectLinkPillsAccessible(WidgetTester tester) {
  for (var i = 0; i < 3; i++) {
    final pill = find.byKey(Key('safeMarkdownLink_$i'));
    expect(pill, findsOneWidget);
    final sz = tester.getSize(pill);
    expect(sz.width, greaterThanOrEqualTo(48));
    expect(sz.height, greaterThanOrEqualTo(48));
  }
}

void _registerResponsiveAndContrastTests() {
  testWidgets('renders without overflow across 320/390/400/1366px and 200% text scale in AR and EN', (tester) async {
    const cases = [
      _AskHarnessOpts(locale: Locale('ar'), size: Size(320, 740), suggestions: ['Mass times?']),
      _AskHarnessOpts(locale: Locale('ar'), size: Size(390, 844), suggestions: ['Mass times?']),
      _AskHarnessOpts(locale: Locale('ar'), size: Size(400, 844), suggestions: ['Mass times?']),
      _AskHarnessOpts(locale: Locale('ar'), size: Size(1366, 900), suggestions: ['Mass times?']),
      _AskHarnessOpts(locale: Locale('ar'), size: Size(320, 844), textScale: 2.0, suggestions: ['Mass times?']),
      _AskHarnessOpts(locale: Locale('en'), size: Size(390, 844), textScale: 2.0, suggestions: ['Mass times?']),
    ];
    for (final opts in cases) {
      await _pumpAsk(tester, opts);
      await tester.enterText(find.byKey(const Key('askInput')), 'Question');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askSendButton')));
      await tester.pumpAndSettle();
      _expectLinkPillsAccessible(tester);
      expect(tester.takeException(), isNull, reason: '${opts.locale.languageCode} ${opts.size} @ ${opts.textScale}');
    }
  });

  testWidgets('holyWeek dark-theme buttons and pills maintain >= 4.5:1 contrast', (tester) async {
    await _pumpAsk(tester, const _AskHarnessOpts(themeKey: ThemePresets.holyWeek));
    _expectMinContrast(tester.widget<OutlinedButton>(find.byKey(const Key('askStarterReadingsButton'))).style);
    _expectMinContrast(tester.widget<IconButton>(find.byKey(const Key('askSendButton'))).style);

    await tester.enterText(find.byKey(const Key('askInput')), 'مواعيد القداس؟');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askSendButton')));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byKey(const Key('askNewConversationButton')));
    _expectMinContrast(
      tester.widget<TextButton>(find.byKey(const Key('askNewConversationButton'))).style,
      fallbackBg: ctx.pal.background,
    );
    for (var i = 0; i < 3; i++) {
      final pill = find.byKey(Key('safeMarkdownLink_$i'));
      final mat = tester.widget<Material>(
        find.ancestor(of: pill, matching: find.byType(Material)).first,
      );
      final label = tester.widget<Text>(find.descendant(of: pill, matching: find.byType(Text)).first);
      expect(contrastRatio(label.style!.color!.toARGB32(), mat.color!.toARGB32()), greaterThanOrEqualTo(4.5));
    }

    await _pumpAsk(tester, const _AskHarnessOpts(themeKey: ThemePresets.holyWeek, fail: true));
    await tester.enterText(find.byKey(const Key('askInput')), 'سؤال اختبار');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askSendButton')));
    await tester.pumpAndSettle();

    _expectMinContrast(tester.widget<FilledButton>(find.byKey(const Key('askRetryButton'))).style);
    expect(tester.takeException(), isNull);
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Problem 2 — Readings routing stays internal and Katameros credit stays on /readings', () {
    _registerTopEventAndReadingsTests();
    _registerAskKatamerosAndDeclutterTests();
  });

  group('Problem 3 — /ask responsive layout and dark-theme legibility', _registerResponsiveAndContrastTests);
}
