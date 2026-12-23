import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets;
import 'package:church_portal/domain/simple_markdown.dart';
import 'package:church_portal/ui/widgets/safe_markdown.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _arabicReply = '**مواعيد القداسات:**\n'
    '* الجمعة: **07:00 ص**\n'
    '* الأحد: *08:00 ص*\n'
    '1. اتصل بـ [مكتب الكنيسة](tel:+2035551234)\n'
    '2. أو زر [صفحة القداسات](/mass)\n'
    'رابط غير آمن: [اضغط هنا](javascript:alert(1)) و ![صورة](https://x.org/a.png) <b>نص</b>';

const _whatsappChannelUrl = 'https://whatsapp.com/channel/0029Vb6Kmbs2UPBMUcrlVB0g';

List<TextSpan> _spans(WidgetTester tester) {
  final out = <TextSpan>[];
  for (final rt in tester.widgetList<RichText>(find.descendant(of: find.byType(SafeMarkdown), matching: find.byType(RichText)))) {
    rt.text.visitChildren((s) {
      if (s is TextSpan) out.add(s);
      return true;
    });
  }
  return out;
}

String _allText(WidgetTester tester) => tester
    .widgetList<RichText>(find.descendant(of: find.byType(SafeMarkdown), matching: find.byType(RichText)))
    .map((r) => r.text.toPlainText())
    .join('\n');

Future<void> _pump(
  WidgetTester tester,
  String data, {
  String themeKey = ThemePresets.goldenHour,
}) async {
  final pal = ThemePresets.palettes[themeKey]!;
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('ar'),
    theme: buildTheme(const Locale('ar'), palette: pal, key: themeKey),
    home: Scaffold(body: SafeMarkdown(data, style: TextStyle(color: Color(pal.ink)))),
  ));
}

void main() {
  group('parseSimpleMarkdown', () {
    test('bold, italics, bullets and numbered items; no stray asterisks', () {
      final b = parseSimpleMarkdown(_arabicReply);
      expect(b.map((x) => x.kind).toList(), [
        MdBlockKind.paragraph,
        MdBlockKind.bullet,
        MdBlockKind.bullet,
        MdBlockKind.numbered,
        MdBlockKind.numbered,
        MdBlockKind.paragraph,
      ]);
      expect(b[0].spans.single.bold, isTrue);
      expect(b[1].spans.last.text, '07:00 ص');
      expect(b[1].spans.last.bold, isTrue);
      expect(b[2].spans.last.italic, isTrue);
      expect(b[3].marker, '1.');
      for (final x in b) {
        expect(x.plainText, isNot(contains('*')));
      }
    });

    test('only http(s), tel: and internal routes are links; images and HTML are dropped', () {
      final b = parseSimpleMarkdown(_arabicReply);
      expect(b[3].spans.last.link, 'tel:+2035551234');
      expect(b[4].spans.last.link, '/mass');
      final last = b[5];
      expect(last.spans.where((s) => s.link != null), isEmpty);
      expect(last.plainText, 'رابط غير آمن: اضغط هنا و صورة نص');
      for (final bad in ['javascript:alert(1)', 'data:text/html,x', '//evil.org', 'file:///etc', 'ftp://x.org', 'https:/x']) {
        expect(safeLinkTarget(bad), isNull, reason: bad);
      }
      for (final ok in ['https://maximos-domadios-church.web.app', 'http://x.org/a', 'tel:+203555', '/church-education']) {
        expect(safeLinkTarget(ok), ok, reason: ok);
      }
    });

    test('snake_case and unpaired markers', () {
      expect(parseInline('a_b_c').single.text, 'a_b_c');
      expect(parseInline('5 * 3 and **open').map((s) => s.text).join(), '5  3 and open');
      expect(startsRtl('**مرحبا** hello'), isTrue);
      expect(startsRtl('Hi مرحبا'), isFalse);
    });
  });

  group('formatAssistantReply auto-linking & rewriting', () {
    test('bare WhatsApp channel URL gets friendly label and deduplicates preceding prefix', () {
      final formatted = formatAssistantReply(
        'يمكنك متابعة قناة الكنيسة على واتساب: $_whatsappChannelUrl',
        arabic: true,
      );
      expect(formatted, 'يمكنك متابعة [قناة الكنيسة على واتساب]($_whatsappChannelUrl)');
      final blocks = parseSimpleMarkdown(formatted);
      final linkSpan = blocks.single.spans.singleWhere((s) => s.link != null);
      expect(linkSpan.link, _whatsappChannelUrl);
      expect(linkSpan.text, 'قناة الكنيسة على واتساب');
      expect(blocks.single.plainText, isNot(contains('https://')));
    });

    test('bare https URL strips trailing Arabic and ASCII punctuation', () {
      final samples = <String, String>{
        'زر https://example.org/path، لمزيد': '،',
        'هل جربت https://example.org/info؟': '؟',
        'المصدر: https://example.org/ref؛ ثم': '؛',
        'انظر (https://example.org/page).': ').',
        'المقال «https://example.org/post»': '»',
      };
      for (final entry in samples.entries) {
        final formatted = formatAssistantReply(entry.key, arabic: true);
        final blocks = parseSimpleMarkdown(formatted);
        final link = blocks.single.spans.singleWhere((s) => s.link != null);
        expect(link.link, startsWith('https://example.org/'), reason: entry.key);
        expect(link.link, isNot(endsWith('،')), reason: entry.key);
        expect(link.link, isNot(endsWith('؟')), reason: entry.key);
        expect(link.link, isNot(endsWith('؛')), reason: entry.key);
        expect(link.link, isNot(endsWith('.')), reason: entry.key);
        expect(link.link, isNot(endsWith(')')), reason: entry.key);
        expect(link.link, isNot(endsWith('»')), reason: entry.key);
        expect(blocks.single.plainText, contains(entry.value), reason: entry.key);
      }
    });

    test('bare phone numbers and tel: URIs link with LTR isolation; dates/times stay plain', () {
      final formatted = formatAssistantReply(
        'اتصل على 035368888 أو +20 3 536 8888 أو 01001234567 أو ٠٣٥٣٦٨٨٨٨ أو tel:+2035368888 '
        'في 2026-12-23 الساعة 05:00.',
        arabic: true,
      );
      final links = parseSimpleMarkdown(formatted).single.spans.where((s) => s.link != null).toList();
      expect(links.map((s) => s.link).toList(), [
        'tel:035368888',
        'tel:+2035368888',
        'tel:01001234567',
        'tel:035368888',
        'tel:+2035368888',
      ]);
      for (final link in links) {
        expect(link.text, startsWith('\u2066'));
        expect(link.text, endsWith('\u2069'));
      }
      final plain = parseSimpleMarkdown(formatted).single.plainText;
      expect(plain, contains('2026-12-23'));
      expect(plain, contains('05:00'));

      // Trailing spaces and newlines after bare tel: URIs are preserved, and Arabic-Indic tel: links work.
      final spaced = formatAssistantReply('اتصل على tel:+20 3 536 8888 أو\nالموقع و tel:٠٣٥٣٦٨٨٨٨.', arabic: true);
      expect(spaced, contains('](tel:+2035368888) أو\nالموقع'));
      expect(spaced, contains('](tel:035368888).'));
    });

    test('internal routes keep Arabic/English labels and respect routeEnabled', () {
      final formattedAr = formatAssistantReply(
        'راجع /readings و /readings/2026-12-23 و /mass-schedule و /contact و /news و /donations و /notifications و /search',
        arabic: true,
      );
      final linksAr = parseSimpleMarkdown(formattedAr).single.spans.where((s) => s.link != null).toList();
      expect(linksAr.map((s) => s.link).toList(), [
        '/readings',
        '/readings/2026-12-23',
        '/mass-schedule',
        '/contact',
        '/news',
        '/donations',
        '/notifications',
        '/search',
      ]);
      expect(linksAr.first.text, 'القراءات اليومية');
      expect(linksAr[1].text, 'القراءات اليومية');

      final disabled = formatAssistantReply(
        'راجع /readings و /donations',
        arabic: true,
        routeEnabled: (p) => p != '/readings',
      );
      final enabledLinks = parseSimpleMarkdown(disabled).single.spans.where((s) => s.link != null).toList();
      expect(enabledLinks.map((s) => s.link).toList(), ['/donations']);
    });

    test('external Katameros URLs rewrite to internal /readings and respect routeEnabled', () {
      expect(isExternalKatamerosUrl('https://katameros.app'), isTrue);
      expect(isExternalKatamerosUrl('https://api.katameros.app/readings/gregorian/23-12-2026'), isTrue);
      expect(isExternalKatamerosUrl('https://example.org/katameros.app'), isFalse);
      expect(rewriteKatamerosUrl('https://katameros.app/readings/2026-12-23'), '/readings/2026-12-23');
      expect(rewriteKatamerosUrl('https://katameros.bible/23-12-2026'), '/readings/2026-12-23');
      expect(rewriteKatamerosUrl('https://katameros.app'), '/readings');
      expect(rewriteKatamerosUrl('https://katameros.bible/31-02-2026'), '/readings');

      final bare = formatAssistantReply(
        'تابع https://katameros.app و [القطمارس](https://katameros.app/readings/2026-12-23) '
        'و [القراءات](HTTPS://katameros.app/readings/2026-12-23)',
        arabic: true,
      );
      final links = parseSimpleMarkdown(bare).single.spans.where((s) => s.link != null).toList();
      expect(links.map((s) => s.link).toList(), ['/readings', '/readings/2026-12-23', '/readings/2026-12-23']);
      expect(links.first.text, 'القراءات اليومية');
      expect(links[1].text, 'القطمارس');
      expect(links.last.text, 'القراءات');

      final disabled = formatAssistantReply(
        'تابع https://katameros.app و [القطمارس](https://katameros.app/readings/2026-12-23)',
        arabic: true,
        routeEnabled: (p) => !p.startsWith('/readings'),
      );
      expect(parseSimpleMarkdown(disabled).single.spans.where((s) => s.link != null), isEmpty);
      expect(disabled, isNot(contains('katameros.app')));
    });

    test('normalizes /reading and undated or alias readings routes to todayReadingsIso', () {
      const today = '2026-12-23';
      final bare = formatAssistantReply(
        'اليوم /reading وغداً /reading/2026-12-24 و /reading/today و /readings و /readings/today '
        'و /readings/YYYY-MM-DD و https://katameros.app و https://maximos-domadios-church.web.app/reading',
        arabic: true,
        todayReadingsIso: today,
      );
      final bareLinks = parseSimpleMarkdown(bare).single.spans.where((s) => s.link != null).toList();
      expect(
        bareLinks.map((s) => s.link).toList(),
        [
          '/readings/2026-12-23',
          '/readings/2026-12-24',
          '/readings/2026-12-23',
          '/readings/2026-12-23',
          '/readings/2026-12-23',
          '/readings/2026-12-23',
          '/readings/2026-12-23',
          '/readings/2026-12-23',
        ],
      );

      final md = formatAssistantReply(
        '[أ](/reading) [ب](/readings) [ج](/readings/today?tab=verse) [د](/readings/YYYY-MM-DD) '
        '[ه](/readings/2026-02-31) [و](/reading/2026-12-25)',
        arabic: true,
        todayReadingsIso: today,
      );
      final mdLinks = parseSimpleMarkdown(md).single.spans.where((s) => s.link != null).toList();
      expect(
        mdLinks.map((s) => s.link).toList(),
        [
          '/readings/2026-12-23',
          '/readings/2026-12-23',
          '/readings/2026-12-23?tab=verse',
          '/readings/2026-12-23',
          '/readings/2026-12-23',
          '/readings/2026-12-25',
        ],
      );

      final withoutToday = formatAssistantReply(
        'تابع /reading و https://katameros.app',
        arabic: true,
      );
      expect(
        parseSimpleMarkdown(withoutToday).single.spans.where((s) => s.link != null).map((s) => s.link).toList(),
        ['/readings', '/readings'],
      );

      final disabled = formatAssistantReply(
        '[قراءات اليوم](/reading) و /readings/today و https://katameros.app',
        arabic: true,
        todayReadingsIso: today,
        routeEnabled: (p) => !p.startsWith('/readings'),
      );
      expect(parseSimpleMarkdown(disabled).single.spans.where((s) => s.link != null), isEmpty);
      expect(disabled, contains('قراءات اليوم'));
    });

    test('unsafe schemes stay plain untappable text and Markdown raw URL labels become friendly', () {
      final unsafe = formatAssistantReply(
        'اختبار javascript:alert(1) و data:text/html,hi و //evil.org/phish و ftp://x.org '
        'و [javascript:alert(1)](javascript:alert(1)) و [$_whatsappChannelUrl]($_whatsappChannelUrl)',
        arabic: true,
      );
      final links = parseSimpleMarkdown(unsafe).single.spans.where((s) => s.link != null).toList();
      expect(links, hasLength(1));
      expect(links.single.link, _whatsappChannelUrl);
      expect(links.single.text, 'قناة الكنيسة على واتساب');
    });
  });

  group('SafeMarkdown widget', () {
    testWidgets('an Arabic reply with ** and * bullets renders with no literal asterisks, RTL', (tester) async {
      await _pump(tester, _arabicReply);
      final text = _allText(tester);
      expect(text, isNot(contains('*')));
      expect(text, contains('مواعيد القداسات:'));
      expect(text, isNot(contains('<b>')));
      expect(find.text('•'), findsNWidgets(2));
      expect(find.text('1.'), findsOneWidget);
      final bold = _spans(tester).where((s) => s.text == '07:00 ص').single;
      expect(bold.style?.fontWeight, FontWeight.w700);
      final dir = tester.widget<Directionality>(
          find.ancestor(of: find.byType(SelectionArea), matching: find.byType(Directionality)).first);
      expect(dir.textDirection, TextDirection.rtl);
      expect(find.byType(SelectionArea), findsOneWidget); // selection / copy kept
    });

    testWidgets('safe links are tappable; an unsafe link scheme is not', (tester) async {
      await _pump(tester, _arabicReply);
      final spans = _spans(tester);
      expect(spans.firstWhere((s) => s.text == 'مكتب الكنيسة').recognizer, isA<TapGestureRecognizer>());
      expect(spans.firstWhere((s) => s.text == 'صفحة القداسات').recognizer, isA<TapGestureRecognizer>());
      final unsafe = spans.firstWhere((s) => (s.text ?? '').contains('اضغط هنا'));
      expect(unsafe.recognizer, isNull);
      expect(unsafe.style?.decoration, isNot(TextDecoration.underline));
      expect(spans.where((s) => s.recognizer != null), hasLength(2));
    });

    testWidgets('bare WhatsApp URL renders friendly >=48x48 pill and launches externally on tap', (tester) async {
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      final reply = formatAssistantReply(
        'قناة الكنيسة على واتساب: $_whatsappChannelUrl\nاتصل بـ [**مكتب** الكنيسة](tel:+2035368888)',
        arabic: true,
      );
      await _pump(tester, reply);

      final pill0 = find.byKey(const Key('safeMarkdownLink_0'));
      final pill1 = find.byKey(const Key('safeMarkdownLink_1'));
      expect(pill0, findsOneWidget);
      expect(pill1, findsOneWidget);
      expect(tester.getSize(pill0).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(pill0).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(pill1).height, greaterThanOrEqualTo(48));
      expect(find.descendant(of: pill0, matching: find.text('قناة الكنيسة على واتساب')), findsOneWidget);
      // Multi-span link label concatenates completely inside the phone pill.
      expect(
        find.descendant(of: pill1, matching: find.textContaining('مكتب الكنيسة')),
        findsOneWidget,
      );
      expect(find.descendant(of: pill1, matching: find.textContaining('+2035368888')), findsOneWidget);
      expect(_allText(tester), isNot(contains('0029Vb6Kmbs2UPBMUcrlVB0g')));

      await tester.tap(pill0);
      await tester.pump();
      expect(launched, contains(_whatsappChannelUrl));
    });

    testWidgets('rewritten Katameros link navigates internally via GoRouter without calling url_launcher', (tester) async {
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      String? visited;
      final reply = formatAssistantReply('تابع القراءات: https://katameros.app/readings/2026-12-23', arabic: true);
      final router = GoRouter(
        initialLocation: '/ask',
        routes: [
          GoRoute(
            path: '/ask',
            builder: (_, _) => Scaffold(body: SafeMarkdown(reply, style: const TextStyle(color: Color(0xFF3A2416)))),
          ),
          GoRoute(
            path: '/readings/:date',
            builder: (_, state) {
              visited = state.uri.path;
              return Text('READINGS:${state.pathParameters['date']}');
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(
        locale: const Locale('ar'),
        theme: buildTheme(const Locale('ar')),
        routerConfig: router,
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('safeMarkdownLink_0')));
      await tester.pumpAndSettle();
      expect(visited, '/readings/2026-12-23');
      expect(find.text('READINGS:2026-12-23'), findsOneWidget);
      expect(launched, isEmpty);
    });

    testWidgets('an English reply stays LTR', (tester) async {
      await _pump(tester, 'Mass is at **7 AM**:\n- Friday\n- Sunday');
      expect(_allText(tester), isNot(contains('*')));
      final dir = tester.widget<Directionality>(
          find.ancestor(of: find.byType(SelectionArea), matching: find.byType(Directionality)).first);
      expect(dir.textDirection, TextDirection.ltr);
    });
  });
}
