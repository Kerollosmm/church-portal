import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/share.dart' show kCanonicalOrigin;
import 'package:church_portal/domain/simple_markdown.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/widgets/safe_markdown.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubModel extends AssistantModel {
  @override
  Future<void> warmUp() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async =>
      'القداس الساعة 07:00 ص';
}

class _SeededSessionNotifier extends AssistantSessionNotifier {
  final AssistantSessionState initial;
  _SeededSessionNotifier(this.initial);

  @override
  AssistantSessionState build() {
    super.build();
    return initial;
  }

  void setBusy(bool busy) => state = state.copyWith(busy: busy);

  void appendPair(String q, String a) => state = state.copyWith(
        messages: [
          ...state.messages,
          AssistantMessage(true, q),
          AssistantMessage(false, a, outcome: AssistantOutcome.answer),
        ],
      );
}

List<TapGestureRecognizer> _recognizersIn(WidgetTester tester) {
  final out = <TapGestureRecognizer>[];
  final finder = find.descendant(of: find.byType(SafeMarkdown), matching: find.byType(RichText));
  for (final rt in tester.widgetList<RichText>(finder)) {
    rt.text.visitChildren((s) {
      if (s is TextSpan && s.recognizer is TapGestureRecognizer) {
        out.add(s.recognizer! as TapGestureRecognizer);
      }
      return true;
    });
  }
  return out;
}

List<AssistantMessage> _buildConversation(int turns) => [
      for (var i = 0; i < turns; i++) ...[
        AssistantMessage(true, 'سؤال رقم $i: متى قداس الجمعة؟'),
        AssistantMessage(
          false,
          '**إجابة رقم $i**\n- الجمعة: ٧:٠٠ ص\n- راجع [جدول القداسات](/mass-schedule) أو اتصل بـ 035368888',
          outcome: AssistantOutcome.answer,
        ),
      ],
    ];

Future<_SeededSessionNotifier> _pumpSeededAsk(
  WidgetTester tester,
  SeedData seed,
  List<AssistantMessage> messages, {
  Size size = const Size(400, 700),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final notifier = _SeededSessionNotifier(AssistantSessionState(messages: messages));
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(seed)),
      assistantSettingsProvider.overrideWithValue(const AsyncData(AssistantSettings(showSuggestions: false))),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      assistantVisibleProvider.overrideWithValue(true),
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
      connectivityProvider.overrideWithValue(const AsyncData(true)),
      assistantModelProvider.overrideWithValue(_StubModel()),
      assistantUsageStoreProvider.overrideWith((_) async => MemoryUsageStore()),
      assistantSessionProvider.overrideWith(() => notifier),
    ],
    child: MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      home: const Scaffold(body: AssistantPage()),
    ),
  ));
  await tester.pumpAndSettle();
  return notifier;
}

Future<void> _testSafeMarkdownCaching(WidgetTester tester) async {
  const md1 = '**القداس** الساعة ٧:٠٠ ص — راجع [جدول القداسات](/mass-schedule) و [اتصل](tel:+2035368888)';
  const md2 = 'Updated English reply: visit [Daily readings](/readings)';
  final data = ValueNotifier<String>(md1);
  final themeKey = ValueNotifier<String>(ThemePresets.goldenHour);
  final westernBidi = ValueNotifier<bool>(true);
  addTearDown(() {
    data.dispose();
    themeKey.dispose();
    westernBidi.dispose();
  });

  SafeMarkdown.debugParseCount = 0;
  await tester.pumpWidget(ValueListenableBuilder<String>(
    valueListenable: themeKey,
    builder: (_, key, _) {
      final pal = ThemePresets.palettes[key]!;
      return MaterialApp(
        locale: const Locale('ar'),
        theme: buildTheme(const Locale('ar'), palette: pal, key: key),
        home: Scaffold(
          body: ValueListenableBuilder<String>(
            valueListenable: data,
            builder: (_, text, _) => ValueListenableBuilder<bool>(
              valueListenable: westernBidi,
              builder: (_, bidi, _) => SafeMarkdown(text, style: TextStyle(color: Color(pal.ink)), westernBidi: bidi),
            ),
          ),
        ),
      );
    },
  ));

  final recsInitial = _recognizersIn(tester);
  expect((SafeMarkdown.debugParseCount, recsInitial.length), (1, 2));

  themeKey.value = ThemePresets.holyWeek;
  westernBidi.value = false;
  await tester.pump();
  final recsAfterTheme = _recognizersIn(tester);
  expect(
    (SafeMarkdown.debugParseCount, identical(recsInitial[0], recsAfterTheme[0]), identical(recsInitial[1], recsAfterTheme[1])),
    (1, true, true),
  );

  data.value = md2;
  await tester.pump();
  final recsAfterData = _recognizersIn(tester);
  expect(
    (SafeMarkdown.debugParseCount, recsAfterData.length, identical(recsInitial[0], recsAfterData[0])),
    (2, 1, false),
  );
  expect(find.byKey(const Key('safeMarkdownLink_0')), findsOneWidget);
}

void _testStartsRtlAndParseParity() {
  for (final rtl in const [
    'مرحبا',
    '**مرحبا** hello',
    '12345 — \u05D0\u05D1\u05D2',
    '   \uFB1D hebrew presentation',
    '*** \uFB50 arabic presentation A',
    '--- \uFE70 arabic presentation B',
  ]) {
    expect(startsRtl(rtl), isTrue, reason: rtl);
  }
  for (final ltr in const [
    'Hello مرحبا',
    '12345 — Église مرحبا',
    '*** ümlaut',
    '12345 !@#',
    '',
  ]) {
    expect(startsRtl(ltr), isFalse, reason: ltr);
  }

  final blocks = parseSimpleMarkdown(
    '> اقتباس مع **نص عريض**\n\n'
    '* عنصر `snake_case_name` و a_b_c\n'
    '1. اتصل بـ [المكتب](tel:+2035368888) أو [الموقع](https://example.org/p)\n'
    'غير آمن: [x](javascript:alert(1))',
  );
  expect(blocks.map((b) => b.kind).toList(), [
    MdBlockKind.paragraph,
    MdBlockKind.bullet,
    MdBlockKind.numbered,
    MdBlockKind.paragraph,
  ]);
  expect(blocks[0].plainText, 'اقتباس مع نص عريض');
  expect(blocks[1].plainText, 'عنصر snake_case_name و a_b_c');
  expect(blocks[2].spans.where((s) => s.link != null).map((s) => s.link).toList(), [
    'tel:+2035368888',
    'https://example.org/p',
  ]);
  expect(blocks[3].spans.where((s) => s.link != null), isEmpty);
}

Future<void> _testVirtualizationAndZeroReparse(WidgetTester tester, SeedData seed) async {
  final messages = _buildConversation(16); // 32 messages total (16 assistant bubbles)
  final notifier = await _pumpSeededAsk(tester, seed, messages, size: const Size(400, 640));

  final mountedCount = tester.widgetList(find.byType(SafeMarkdown)).length;
  expect(mountedCount, allOf(greaterThan(0), lessThan(16)));

  final contentBox = tester.widget<ConstrainedBox>(find.byKey(const Key('askChatContent')));
  expect(contentBox.constraints.maxWidth, 928);

  // Unrelated rebuilds: keyboard open, busy toggle, and off-screen append must not re-parse mounted bubbles.
  final topRecBefore = _recognizersIn(tester).first;
  final parsesBefore = SafeMarkdown.debugParseCount;
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  await tester.pump();
  expect(
    (SafeMarkdown.debugParseCount, identical(topRecBefore, _recognizersIn(tester).first)),
    (parsesBefore, true),
  );
  tester.view.viewInsets = FakeViewPadding.zero;
  await tester.pump();
  final parsesAfterClose = SafeMarkdown.debugParseCount;
  notifier.setBusy(true);
  await tester.pump();
  notifier.setBusy(false);
  await tester.pump();
  notifier.appendPair('سؤال أخير', 'إجابة أخيرة الساعة 08:00 ص');
  await tester.pump();
  expect(
    (SafeMarkdown.debugParseCount, identical(topRecBefore, _recognizersIn(tester).first)),
    (parsesAfterClose, true),
  );
}

Future<void> _testLazyCopyAndWhatsAppParity(WidgetTester tester, SeedData seed) async {
  String? copiedText;
  final launchedUrls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copiedText = (call.arguments as Map)['text'] as String?;
    return null;
  });
  const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(urlChannel, (call) async {
    final args = call.arguments;
    if (args is Map && args['url'] is String) launchedUrls.add(args['url'] as String);
    return true;
  });
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(urlChannel, null);
  });

  await _pumpSeededAsk(tester, seed, _buildConversation(1), size: const Size(1366, 900));
  expect(tester.getSize(find.byKey(const Key('askChatContent'))).width, 928);

  await tester.tap(find.byKey(const Key('askCopyButton_1')));
  await tester.pump();
  expect(
    copiedText,
    allOf(
      isNotNull,
      isNot(contains('**')),
      contains('• الجمعة: \u20667:00\u2069 ص'),
      contains('\u2066$kCanonicalOrigin/mass-schedule\u2069'),
    ),
  );

  await tester.tap(find.byKey(const Key('askWhatsAppShareButton_1')));
  await tester.pump();
  expect(launchedUrls, hasLength(1));
  expect(Uri.parse(launchedUrls.single).queryParameters['text'], copiedText);
}

void main() {
  late SeedData seed;
  setUpAll(() {
    seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
  });

  test('startsRtl and parseSimpleMarkdown preserve parity across scripts and links', _testStartsRtlAndParseParity);
  testWidgets('SafeMarkdown caches parsed state and preserves TapGestureRecognizer identity on rebuild', _testSafeMarkdownCaching);
  testWidgets('AssistantPage virtualizes 32-message transcript with 0 re-parses on resize/busy/append', (t) => _testVirtualizationAndZeroReparse(t, seed));
  testWidgets('AssistantPage lazy Copy and WhatsApp Share preserve exact plain-text output and 928 maxWidth', (t) => _testLazyCopyAndWhatsAppParity(t, seed));
}
