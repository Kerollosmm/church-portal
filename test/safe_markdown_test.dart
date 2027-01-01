import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets;
import 'package:church_portal/domain/rules.dart' show whatsappLink;
import 'package:church_portal/domain/share.dart' show kCanonicalOrigin;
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
  bool westernBidi = false,
}) async {
  final pal = ThemePresets.palettes[themeKey]!;
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('ar'),
    theme: buildTheme(const Locale('ar'), palette: pal, key: themeKey),
    home: Scaffold(body: SafeMarkdown(data, style: TextStyle(color: Color(pal.ink)), westernBidi: westernBidi)),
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

    test('prefersRtlDirection detects Arabic letters even with leading Latin or URLs', () {
      for (final rtl in const [
        'WhatsApp: قناة الكنيسة الساعة 07:00',
        'YouTube: البث المباشر للقداس',
        'https://example.org/stream شاهد البث الآن',
        'مرحبا بك',
        'שלום',
      ]) {
        expect(prefersRtlDirection(rtl), isTrue, reason: rtl);
      }
      for (final ltr in const [
        'Mass is at 7:00 AM',
        'Mass starts at ٧:٠٠ AM.',
        'Schedule: ٧:٠٠ — ٩:٠٠، updated؟ Yes؛ done.',
        'https://example.org/schedule',
        '12345 — :!?',
        '',
      ]) {
        expect(prefersRtlDirection(ltr), isFalse, reason: ltr);
      }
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

    test('direct internal Markdown links respect routeEnabled including sub-paths, queries, fragments, and slashes', () {
      final disabled = formatAssistantReply(
        'Visit [Contact](/contact), [Contact slash](/contact/), [Contact query](/contact?tab=form), '
        '[Contact frag](/contact#hours), [Meetings](/church-education), [Youth](/church-education/youth?x=1#top), '
        '[Schedule](/mass-schedule?day=fri), [St-Takla](https://st-takla.org), and [Office](tel:+2035368888).',
        arabic: false,
        routeEnabled: (p) => p != '/contact' && p != '/church-education' && !p.startsWith('/church-education/'),
      );
      final links = parseSimpleMarkdown(disabled).single.spans.where((s) => s.link != null).toList();
      expect(links.map((s) => s.link).toList(), [
        '/mass-schedule?day=fri',
        'https://st-takla.org',
        'tel:+2035368888',
      ]);
      expect(disabled, contains('Visit Contact, Contact slash, Contact query, Contact frag, Meetings, Youth,'));
      expect(disabled, isNot(contains('](/contact')));
      expect(disabled, isNot(contains('](/church-education')));

      // Arabic AM/PM localization is preserved on both degraded labels and enabled links.
      final ar = formatAssistantReply(
        'تواصل عبر [مكتب الساعة 7 PM](/contact?tab=form) أو [قداس 8 AM](/mass-schedule) أو [المصدر 9 PM](https://st-takla.org).',
        arabic: true,
        routeEnabled: (p) => p != '/contact',
      );
      expect(ar, contains('مكتب الساعة 7 م'));
      expect(ar, contains('[قداس 8 ص](/mass-schedule)'));
      expect(ar, contains('[المصدر 9 م](https://st-takla.org)'));
      expect(ar, isNot(contains('/contact')));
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

    test('formatted bare URLs (bold, italic, underscore, backticks) parse cleanly without leaking Markdown', () {
      const wikiUrl = 'https://en.wikipedia.org/wiki/Coptic_Orthodox_Church_(Alexandria)';
      const underscoreUrl = 'https://example.org/mass_schedule';
      const portalMassUrl = 'https://maximos-domadios-church.web.app/mass-schedule';

      // Bold WhatsApp URL (Arabic)
      final boldWa = formatAssistantReply('تابع **$_whatsappChannelUrl**', arabic: true);
      final boldWaBlock = parseSimpleMarkdown(boldWa).single;
      final boldWaLink = boldWaBlock.spans.singleWhere((s) => s.link != null);
      expect(boldWaLink.link, _whatsappChannelUrl);
      expect(boldWaLink.text, 'قناة الكنيسة على واتساب');
      expect(boldWaLink.bold, isTrue);
      expect(boldWaBlock.plainText, isNot(contains('](')));
      expect(boldWaBlock.plainText, isNot(contains('*')));

      // Bold portal URL rewrites via _portalInternalRoute (Arabic & English)
      final boldPortalAr = formatAssistantReply('راجع **$portalMassUrl**', arabic: true);
      final boldPortalArLink = parseSimpleMarkdown(boldPortalAr).single.spans.singleWhere((s) => s.link != null);
      expect(boldPortalArLink.link, '/mass-schedule');
      expect(boldPortalArLink.text, 'جدول القداسات والمواسم');
      expect(boldPortalArLink.bold, isTrue);

      final boldPortalEn = formatAssistantReply('See **$portalMassUrl**.', arabic: false);
      final boldPortalEnBlock = parseSimpleMarkdown(boldPortalEn).single;
      final boldPortalEnLink = boldPortalEnBlock.spans.singleWhere((s) => s.link != null);
      expect(boldPortalEnLink.link, '/mass-schedule');
      expect(boldPortalEnLink.text, 'Mass schedule');
      expect(boldPortalEnLink.bold, isTrue);
      expect(boldPortalEnBlock.plainText, endsWith('.'));

      // Italic *...* and _..._ and strong __...__ bare URLs
      final italicStar = formatAssistantReply('Check *$_whatsappChannelUrl* now', arabic: false);
      final italicStarLink = parseSimpleMarkdown(italicStar).single.spans.singleWhere((s) => s.link != null);
      expect(italicStarLink.link, _whatsappChannelUrl);
      expect(italicStarLink.italic, isTrue);

      final italicUnderscore = formatAssistantReply('See _${underscoreUrl}_ for details', arabic: false);
      final italicUnderscoreBlock = parseSimpleMarkdown(italicUnderscore).single;
      final italicUnderscoreLink = italicUnderscoreBlock.spans.singleWhere((s) => s.link != null);
      expect(italicUnderscoreLink.link, underscoreUrl);
      expect(italicUnderscoreLink.italic, isTrue);
      expect(italicUnderscoreBlock.plainText, isNot(contains('](')));

      final boldUnderscore = formatAssistantReply('راجع __${portalMassUrl}__', arabic: true);
      final boldUnderscoreLink = parseSimpleMarkdown(boldUnderscore).single.spans.singleWhere((s) => s.link != null);
      expect(boldUnderscoreLink.link, '/mass-schedule');
      expect(boldUnderscoreLink.bold, isTrue);

      // Backtick-wrapped bare external and portal URLs unwrap so _inline parses the link
      final backtickAr = formatAssistantReply('تابع `$_whatsappChannelUrl` أو `$portalMassUrl`.', arabic: true);
      final backtickArBlock = parseSimpleMarkdown(backtickAr).single;
      final backtickArLinks = backtickArBlock.spans.where((s) => s.link != null).toList();
      expect(backtickArLinks.map((s) => s.link).toList(), [_whatsappChannelUrl, '/mass-schedule']);
      expect(backtickArBlock.plainText, isNot(contains('`')));
      expect(backtickArBlock.plainText, isNot(contains('](')));

      final backtickEn = formatAssistantReply('Open `https://example.org/page.`', arabic: false);
      final backtickEnBlock = parseSimpleMarkdown(backtickEn).single;
      final backtickEnLink = backtickEnBlock.spans.singleWhere((s) => s.link != null);
      expect(backtickEnLink.link, 'https://example.org/page');
      expect(backtickEnBlock.plainText, endsWith('.'));

      // Balanced parentheses inside bolded URL are preserved while trailing ** is stripped
      final boldWiki = formatAssistantReply('Read **$wikiUrl**', arabic: false);
      final boldWikiLink = parseSimpleMarkdown(boldWiki).single.spans.singleWhere((s) => s.link != null);
      expect(boldWikiLink.link, wikiUrl);
      expect(boldWikiLink.bold, isTrue);

      // Legitimate URLs with interior/trailing underscores stay intact when not wrapped in leading _
      final plainUnderscore = formatAssistantReply('Visit $underscoreUrl and ${underscoreUrl}_', arabic: false);
      final plainUnderscoreLinks = parseSimpleMarkdown(plainUnderscore).single.spans.where((s) => s.link != null).toList();
      expect(plainUnderscoreLinks.map((s) => s.link).toList(), [underscoreUrl, '${underscoreUrl}_']);

      // Identifier prefix before underscores (including 3+ underscores) is not treated as a bare URL,
      // while standalone Markdown emphasis URLs still link cleanly.
      for (final unlinked in const [
        'foo_https://example.org/bar',
        'foo__https://example.org/bar',
        'foo___https://example.org/bar',
        'foo123____https://example.org/bar',
      ]) {
        final prefixed = formatAssistantReply(unlinked, arabic: false);
        expect(parseSimpleMarkdown(prefixed).single.spans.where((s) => s.link != null), isEmpty, reason: unlinked);
      }

      for (final linked in const [
        '__https://example.org/bold__',
        '(__https://example.org/paren__)',
        '_https://example.org/italic_',
      ]) {
        final formattedEmphasis = formatAssistantReply(linked, arabic: false);
        final links = parseSimpleMarkdown(formattedEmphasis).single.spans.where((s) => s.link != null).toList();
        expect(links, hasLength(1), reason: linked);
      }

      // Unwrapped URLs preserve valid RFC 3986 trailing asterisks; only matching Markdown markers are stripped
      const wildcardUrl = 'https://example.org/search?q=church*';
      final unwrappedWildcard = formatAssistantReply('Search $wildcardUrl', arabic: false);
      final unwrappedLink = parseSimpleMarkdown(unwrappedWildcard).single.spans.singleWhere((s) => s.link != null);
      expect(unwrappedLink.link, wildcardUrl);

      final bulletWildcard = formatAssistantReply('* $wildcardUrl', arabic: false);
      final bulletBlock = parseSimpleMarkdown(bulletWildcard).single;
      expect(bulletBlock.kind, MdBlockKind.bullet);
      expect(bulletBlock.spans.singleWhere((s) => s.link != null).link, wildcardUrl);

      final twoWildcards = formatAssistantReply(
        'Compare https://example.org/search?q=a* and https://example.org/search?q=b*',
        arabic: false,
      );
      expect(
        parseSimpleMarkdown(twoWildcards).single.spans.where((s) => s.link != null).map((s) => s.link).toList(),
        ['https://example.org/search?q=a*', 'https://example.org/search?q=b*'],
      );

      final boldWildcard = formatAssistantReply('Search **$wildcardUrl**', arabic: false);
      final boldWildcardLink = parseSimpleMarkdown(boldWildcard).single.spans.singleWhere((s) => s.link != null);
      expect(boldWildcardLink.link, wildcardUrl);
      expect(boldWildcardLink.bold, isTrue);

      final boldPhraseUrl = formatAssistantReply('**See https://example.org/page**', arabic: false);
      final boldPhraseLink = parseSimpleMarkdown(boldPhraseUrl).single.spans.singleWhere((s) => s.link != null);
      expect(boldPhraseLink.link, 'https://example.org/page');
      expect(boldPhraseLink.bold, isTrue);

      final boldInteriorWildcard = formatAssistantReply('**See $wildcardUrl for details**', arabic: false);
      final boldInteriorLink =
          parseSimpleMarkdown(boldInteriorWildcard).single.spans.singleWhere((s) => s.link != null);
      expect(boldInteriorLink.link, wildcardUrl);
      expect(boldInteriorLink.bold, isTrue);

      final boldInnerPunct = formatAssistantReply('**https://example.org/page.**', arabic: false);
      final boldInnerPunctBlock = parseSimpleMarkdown(boldInnerPunct).single;
      final boldInnerPunctLink = boldInnerPunctBlock.spans.singleWhere((s) => s.link != null);
      expect(boldInnerPunctLink.link, 'https://example.org/page');
      expect(boldInnerPunctLink.bold, isTrue);
      expect(boldInnerPunctBlock.plainText, endsWith('.'));
    });

    test('bare phone numbers do not cross newlines into numbered lists while same-line separators still link', () {
      final cases = <({String input, String expectedTel, bool arabic})>[
        (input: 'اتصل على 035368888\n1. مواعيد القداسات', expectedTel: 'tel:035368888', arabic: true),
        (input: 'اتصل على ٠٣٥٣٦٨٨٨٨\n1. مواعيد القداسات', expectedTel: 'tel:035368888', arabic: true),
        (input: 'اتصل على +20 3 536 8888\n1. مواعيد القداسات', expectedTel: 'tel:+2035368888', arabic: true),
        (input: 'Call +20 3 536 8888\n1. Mass schedule', expectedTel: 'tel:+2035368888', arabic: false),
        (input: 'Call 035368888\n1. Mass schedule', expectedTel: 'tel:035368888', arabic: false),
      ];

      for (final c in cases) {
        final formatted = formatAssistantReply(c.input, arabic: c.arabic);
        final blocks = parseSimpleMarkdown(formatted);
        expect(blocks.map((b) => b.kind).toList(), [MdBlockKind.paragraph, MdBlockKind.numbered], reason: c.input);
        expect(blocks[1].marker, '1.', reason: c.input);
        final links = blocks[0].spans.where((s) => s.link != null).toList();
        expect(links, hasLength(1), reason: c.input);
        expect(links.single.link, c.expectedTel, reason: c.input);
        expect(links.single.text, isNot(contains('\n')), reason: c.input);
      }

      // Same-line space/hyphen/NBSP/NNBSP separators still link cleanly; dates and times stay plain
      final sameLine = formatAssistantReply(
        'الأرقام: +20 3 536 8888 و 03-536-8888 و ٠٣ ٥٣٦ ٨٨٨٨ يوم 2026-12-23 الساعة 05:00.',
        arabic: true,
      );
      final sameLineBlock = parseSimpleMarkdown(sameLine).single;
      final sameLineLinks = sameLineBlock.spans.where((s) => s.link != null).toList();
      expect(sameLineLinks.map((s) => s.link).toList(), [
        'tel:+2035368888',
        'tel:035368888',
        'tel:035368888',
      ]);
      expect(sameLineBlock.plainText, contains('2026-12-23'));
      expect(sameLineBlock.plainText, contains('05:00'));

      final nbspPhones = formatAssistantReply(
        'Call +20\u00A03\u00A0536\u00A08888 or +20\u202F3\u202F536\u202F8888 or '
        '010\u00A00123\u202F4567 or ٠٣\u00A0٥٣٦\u202F٨٨٨٨ or tel:+20\u00A03\u00A0536\u00A08888.',
        arabic: false,
      );
      final nbspLinks = parseSimpleMarkdown(nbspPhones).single.spans.where((s) => s.link != null).toList();
      expect(nbspLinks.map((s) => s.link).toList(), [
        'tel:+2035368888',
        'tel:+2035368888',
        'tel:01001234567',
        'tel:035368888',
        'tel:+2035368888',
      ]);
    });

    test('parenthesized internal portal routes auto-link cleanly and respect routeEnabled', () {
      final ar = formatAssistantReply(
        'يمكنك التواصل عبر صفحة التواصل (/contact) أو مراجعة القراءات (/readings) '
        'أو قراءات اليوم (/readings/2026-12-23) أو [تواصل معنا](/contact).',
        arabic: true,
      );
      final arBlock = parseSimpleMarkdown(ar).single;
      final arLinks = arBlock.spans.where((s) => s.link != null).toList();
      expect(arLinks.map((s) => s.link).toList(), [
        '/contact',
        '/readings',
        '/readings/2026-12-23',
        '/contact',
      ]);
      expect(arLinks[0].text, 'صفحة تواصل معنا');
      expect(arLinks[1].text, 'القراءات اليومية');
      expect(arLinks[3].text, 'تواصل معنا');
      expect(arBlock.plainText, isNot(contains('](')));

      final en = formatAssistantReply(
        'Visit the contact page (/contact) or daily readings (/readings).',
        arabic: false,
      );
      final enLinks = parseSimpleMarkdown(en).single.spans.where((s) => s.link != null).toList();
      expect(enLinks.map((s) => s.link).toList(), ['/contact', '/readings']);
      expect(enLinks.map((s) => s.text).toList(), ['Contact page', 'Daily readings']);

      final disabled = formatAssistantReply(
        'See (/contact) and (/readings).',
        arabic: false,
        routeEnabled: (p) => p != '/contact',
      );
      final enabledLinks = parseSimpleMarkdown(disabled).single.spans.where((s) => s.link != null).toList();
      expect(enabledLinks.map((s) => s.link).toList(), ['/readings']);
      expect(disabled, contains('(Contact page)'));
      expect(disabled, isNot(contains('/contact')));
    });

    test('genuinely disabled bare routes degrade to localized plain labels without raw paths', () {
      final ar = formatAssistantReply(
        'راجع /church-education أو /contact للتفاصيل.',
        arabic: true,
        routeEnabled: (p) => p != '/church-education' && p != '/contact',
      );
      expect(parseSimpleMarkdown(ar).single.spans.where((s) => s.link != null), isEmpty);
      expect(ar, 'راجع مدارس الأحد والاجتماعات أو صفحة تواصل معنا للتفاصيل.');
      expect(ar, isNot(contains('/church-education')));
      expect(ar, isNot(contains('/contact')));

      final en = formatAssistantReply(
        'Check /church-education or /mass-schedule for details.',
        arabic: false,
        routeEnabled: (p) => p != '/church-education',
      );
      final enLinks = parseSimpleMarkdown(en).single.spans.where((s) => s.link != null).toList();
      expect(enLinks.map((s) => s.link).toList(), ['/mass-schedule']);
      expect(en, 'Check Sunday school & meetings or [Mass schedule](/mass-schedule) for details.');
      expect(en, isNot(contains('/church-education')));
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

    testWidgets('Latin-prefixed Arabic replies stay RTL with Western BiDi isolation', (tester) async {
      const cases = <({String input, String isolated})>[
        (input: 'WhatsApp: تواصل على 035368888 الساعة 07:00 ص', isolated: '\u2066035368888\u2069'),
        (input: 'YouTube: البث المباشر الساعة 08:30 ص', isolated: '\u206608:30\u2069'),
        (input: 'https://example.org/live البث يوم 2026-12-23 الساعة 09:00', isolated: '\u20662026-12-23\u2069'),
      ];
      for (final c in cases) {
        await _pump(tester, c.input, westernBidi: true);
        final dir = tester.widget<Directionality>(
            find.ancestor(of: find.byType(SelectionArea), matching: find.byType(Directionality)).first);
        expect(dir.textDirection, TextDirection.rtl, reason: c.input);
        expect(_allText(tester), contains(c.isolated), reason: c.input);
      }
    });

    testWidgets('pure-English reply with westernBidi stays LTR without BiDi isolate wrapping', (tester) async {
      await _pump(tester, 'WhatsApp: call +20 3 536 8888 at 07:00 AM', westernBidi: true);
      final dir = tester.widget<Directionality>(
          find.ancestor(of: find.byType(SelectionArea), matching: find.byType(Directionality)).first);
      expect(dir.textDirection, TextDirection.ltr);
      expect(_allText(tester), allOf(contains('07:00'), isNot(contains('\u2066'))));
    });

    testWidgets('English reply with Arabic-Indic digits or punctuation stays LTR', (tester) async {
      await _pump(tester, 'Mass starts at ٧:٠٠ AM، see schedule؟', westernBidi: true);
      final dir = tester.widget<Directionality>(
          find.ancestor(of: find.byType(SelectionArea), matching: find.byType(Directionality)).first);
      expect(dir.textDirection, TextDirection.ltr);
      expect(_allText(tester), allOf(contains('7:00'), isNot(contains('\u2066'))));
    });

    testWidgets('hidden Arabic in Markdown targets or stripped HTML does not flip English reply to RTL',
        (tester) async {
      const cases = <String>[
        'Read [details](https://example.org/قداس).',
        'See ![photo](https://example.org/قداس.png) and <span title="قداس">schedule</span>.',
      ];
      for (final input in cases) {
        await _pump(tester, input, westernBidi: true);
        final dir = tester.widget<Directionality>(
            find.ancestor(of: find.byType(SelectionArea), matching: find.byType(Directionality)).first);
        expect(dir.textDirection, TextDirection.ltr, reason: input);
      }
    });

    testWidgets('disabled internal Markdown links render as untappable plain text with no link pill', (tester) async {
      final reply = formatAssistantReply(
        'See [Contact](/contact?tab=form) or [Meetings](/church-education) or [Schedule](/mass-schedule).',
        arabic: false,
        routeEnabled: (p) => p == '/mass-schedule',
      );
      await _pump(tester, reply);
      final spans = _spans(tester);
      final tappable = spans.where((s) => s.recognizer != null).toList();
      expect(tappable.map((s) => s.text).toList(), ['Schedule']);
      expect(_allText(tester), contains('Contact'));
      expect(_allText(tester), contains('Meetings'));
      expect(find.byKey(const Key('safeMarkdownLink_0')), findsOneWidget);
      expect(find.byKey(const Key('safeMarkdownLink_1')), findsNothing);
    });

    testWidgets('formatted bare URL, phone before numbered list, and parenthesized route render action pills',
        (tester) async {
      final reply = formatAssistantReply(
        'تابع **$_whatsappChannelUrl** أو اتصل على 035368888\n'
        '1. راجع صفحة التواصل (/contact)',
        arabic: true,
      );
      await _pump(tester, reply);

      expect(find.byKey(const Key('safeMarkdownLinksBar')), findsOneWidget);
      expect(find.byKey(const Key('safeMarkdownLink_0')), findsOneWidget);
      expect(find.byKey(const Key('safeMarkdownLink_1')), findsOneWidget);
      expect(find.byKey(const Key('safeMarkdownLink_2')), findsOneWidget);
      expect(find.text('1.'), findsOneWidget);
      final rendered = _allText(tester);
      expect(rendered, isNot(contains('](')));
      expect(rendered, isNot(contains('*')));
      expect(rendered, contains('قناة الكنيسة على واتساب'));
      expect(rendered, contains('صفحة تواصل معنا'));
    });
  });

  group('formatAssistantPlainText & boundWhatsAppShareText', () {
    test('strips raw Markdown syntax, preserves headings, nested bullets and numbered lists', () {
      const md = '# **مواعيد القداسات**\n\n'
          'تابع `الجدول` _الأسبوعي_ __المحدث__:\n'
          '- الجمعة: **07:00 ص**\n'
          '  - قداس ثانٍ: *09:00 ص*\n'
          '1. اتصل بالكنيسة\n'
          '2. أو زر <b>الصفحة</b> و ![صورة](https://x.org/a.png)\n\n\n'
          'ملاحظة *غير مغلقة   ';
      final out = formatAssistantPlainText(md);
      expect(out, isNot(contains('**')));
      expect(out, isNot(contains('__')));
      expect(out, isNot(contains('`')));
      expect(out, isNot(contains('#')));
      expect(out, isNot(contains('<b>')));
      expect(out, isNot(contains('*')));
      expect(out, isNot(contains('\n\n\n')));
      expect(out, startsWith('مواعيد القداسات\n\n'));
      expect(out, contains('• الجمعة: \u206607:00\u2069 ص\n  • قداس ثانٍ: \u206609:00\u2069 ص'));
      expect(out, contains('\n\u20661.\u2069 اتصل بالكنيسة\n\u20662.\u2069 أو زر الصفحة و صورة'));
      for (final line in out.split('\n')) {
        expect(line, equals(line.trimRight()));
      }
      expect(formatAssistantPlainText('   \n\n  '), isEmpty);
    });

    test('expands internal routes canonically without utm params, keeps external URLs and formats tel links', () {
      final formatted = formatAssistantReply(
        'راجع [جدول القداسات](/mass-schedule) و /readings/2026-12-26 '
        'و [صفحة الكنيسة](https://example.org/church) '
        'و [https://example.org/same](https://example.org/same) '
        'و [**مكتب** الكنيسة](tel:+2035368888) و 01001234567',
        arabic: true,
      );
      final out = formatAssistantPlainText(formatted);
      expect(out, contains('جدول القداسات: \u2066$kCanonicalOrigin/mass-schedule\u2069'));
      expect(out, contains('القراءات اليومية: \u2066$kCanonicalOrigin/readings/2026-12-26\u2069'));
      expect(out, contains('صفحة الكنيسة: \u2066https://example.org/church\u2069'));
      expect(out, contains('مكتب الكنيسة: \u2066+2035368888\u2069'));
      expect(out, contains('\u206601001234567\u2069'));
      expect(out, isNot(contains('utm_')));
      expect(out, isNot(contains('](')));
      expect(out, isNot(contains('tel:')));
      // Identical label and URL must not duplicate the URL.
      expect(RegExp(r'https://example\.org/same').allMatches(out).length, 1);
      // Direct identical route label does not duplicate either.
      expect(
        formatAssistantPlainText('[/mass-schedule](/mass-schedule)'),
        '\u2066$kCanonicalOrigin/mass-schedule\u2069',
      );
    });

    test('strips tracking parameters from internal routes while preserving route query parameters (#24)', () {
      expect(
        formatAssistantPlainText('[الجدول](/mass-schedule?utm_source=x&utm_medium=social&fbclid=123&gclid=456&mc_cid=7&mc_eid=8&igshid=9&si=abc)'),
        'الجدول: \u2066$kCanonicalOrigin/mass-schedule\u2069',
      );
      expect(
        formatAssistantPlainText('[القراءات](/readings/2026-12-26?tab=katameros&utm_campaign=lent&fbclid=1)'),
        'القراءات: \u2066$kCanonicalOrigin/readings/2026-12-26?tab=katameros\u2069',
      );
      expect(
        formatAssistantPlainText('[تواصل](/contact?category=c2&subtype=condolence&utm_term=foo&_ga=1)'),
        'تواصل: \u2066$kCanonicalOrigin/contact?category=c2&subtype=condolence\u2069',
      );
    });

    test('enforces Western numerals 0-9 and BiDi isolation without nesting', () {
      final out = formatAssistantPlainText(
        'القداس من ٧:٠٠ - ٩:٠٠ ص، هاتف +٢٠ ٣ ٥٣٦ ٨٨٨٨، شارع ٤٥، قراءات ٢٠٢٦-١٢-٢٦ و https://example.org/2026-12-26.',
      );
      expect(out, isNot(matches(RegExp(r'[٠-٩۰-۹]'))));
      expect(out, contains('\u20667:00 - 9:00\u2069'));
      expect(out, contains('\u2066+20 3 536 8888\u2069'));
      expect(out, contains('\u206645\u2069'));
      expect(out, contains('\u20662026-12-26\u2069'));
      expect(out, contains('\u2066https://example.org/2026-12-26\u2069.'));
      // Verify isolates are strictly balanced and never nested.
      var depth = 0;
      for (final r in out.runes) {
        if (r == 0x2066) depth++;
        if (r == 0x2069) depth--;
        expect(depth, inInclusiveRange(0, 1));
      }
      expect(depth, 0);
    });

    test('isolates Arabic-Indic numbered list markers in RTL plain text with balanced isolates', () {
      const md = '١. قداس الجمعة الساعة ٧:٠٠ ص\n٢) قداس الأحد الساعة ٩:٠٠ ص';
      final out = formatAssistantPlainText(md);
      expect(out, isNot(matches(RegExp(r'[٠-٩۰-۹]'))));
      expect(out, '\u20661.\u2069 قداس الجمعة الساعة \u20667:00\u2069 ص\n\u20662.\u2069 قداس الأحد الساعة \u20669:00\u2069 ص');
      var depth = 0;
      for (final r in out.runes) {
        if (r == 0x2066) depth++;
        if (r == 0x2069) depth--;
        expect(depth, inInclusiveRange(0, 1));
      }
      expect(depth, 0);
    });

    test('preserves tel targets for unrelated digits, Unicode numerals in URLs, and non-matching URL labels', () {
      // Unrelated digits in a tel: label must not suppress the target phone number.
      expect(
        formatAssistantPlainText('[Office 123](tel:+2035368888)'),
        'Office \u2066123\u2069: \u2066+2035368888\u2069',
      );
      // Matching phone digits in the label still deduplicate cleanly.
      expect(
        formatAssistantPlainText('[+20 3 536 8888](tel:+2035368888)'),
        '\u2066+20 3 536 8888\u2069',
      );
      expect(
        formatAssistantPlainText('[مكتب ٢ (+20 3 536 8888)](tel:+2035368888)'),
        'مكتب \u20662\u2069 (\u2066+20 3 536 8888\u2069)',
      );

      // URL targets keep Arabic-Indic digits verbatim across links and bare URLs, while prose stays Western.
      expect(
        formatAssistantPlainText('عام ٢٠٢٦: [التفاصيل](https://example.org/٢٠٢٦) و https://example.org/٢٠٢٦.'),
        'عام \u20662026\u2069: التفاصيل: \u2066https://example.org/٢٠٢٦\u2069 و \u2066https://example.org/٢٠٢٦\u2069.',
      );
      expect(
        formatAssistantPlainText('[أخبار ٢٠٢٦](/news/٢٠٢٦)'),
        'أخبار \u20662026\u2069: \u2066$kCanonicalOrigin/news/٢٠٢٦\u2069',
      );

      // URL deduplication compares complete URL tokens, not substrings.
      expect(
        formatAssistantPlainText('[See https://example.org/news-old](https://example.org/news)'),
        'See \u2066https://example.org/news-old\u2069: \u2066https://example.org/news\u2069',
      );
      expect(
        formatAssistantPlainText('[See https://example.org/news.](https://example.org/news)'),
        'See \u2066https://example.org/news\u2069.',
      );
    });

    test('boundWhatsAppShareText bounds long text safely without splitting surrogate pairs or BiDi isolates', () {
      const short = 'مرحبا 07:00';
      expect(boundWhatsAppShareText(short, maxEncodedLength: 200), short);

      final longWithEmoji = '${'القداس 🙏 ' * 200}\u2066+20 3 536 8888\u2069';
      final bounded = boundWhatsAppShareText(longWithEmoji, maxEncodedLength: 400);
      expect(bounded, endsWith('…'));
      expect(Uri.encodeComponent(bounded).length, lessThanOrEqualTo(400));
      // No unpaired UTF-16 surrogates (Uri.encodeComponent would throw on broken surrogates).
      final waUrl = whatsappLink('', text: bounded);
      final parsed = Uri.parse(waUrl);
      expect(parsed.host, 'wa.me');
      expect(parsed.queryParameters['text'], bounded);

      // Truncating inside an active BiDi isolate closes it cleanly before ellipsis.
      final midIsolate = 'رقم: \u2066${'0123456789' * 20}\u2069';
      final boundedIsolate = boundWhatsAppShareText(midIsolate, maxEncodedLength: 100);
      expect(Uri.encodeComponent(boundedIsolate).length, lessThanOrEqualTo(100));
      expect('\u2066'.allMatches(boundedIsolate).length, '\u2069'.allMatches(boundedIsolate).length);
      expect(boundedIsolate, endsWith('\u2069…'));
    });
  });
}
