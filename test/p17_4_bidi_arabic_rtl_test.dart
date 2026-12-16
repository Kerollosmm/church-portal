import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/coptic_calendar.dart';
import 'package:church_portal/domain/coptic_feasts.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/share.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapLocale(Locale locale, Widget child) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

void main() {
  group('P17-4: formatVerseShareText English quotes vs Arabic guillemets', () {
    test('uses ASCII double quotes when english is true and strips outer quotes', () {
      final en = formatVerseShareText(
        verse: 'Be faithful until death',
        ref: 'Rev 2:10',
        path: '/readings/2026-11-08?tab=verse',
        english: true,
      );
      expect(
        en,
        '"Be faithful until death"\nRev 2:10\n$kCanonicalOrigin/readings/2026-11-08?tab=verse&lang=en',
      );
      expect(en, isNot(contains('«')));
      expect(en, isNot(contains('»')));

      final alreadyQuoted = formatVerseShareText(
        verse: '"Be faithful until death"',
        english: true,
      );
      expect(alreadyQuoted.split('\n').first, '"Be faithful until death"');
    });

    test('keeps Arabic guillemets when english is false', () {
      final ar = formatVerseShareText(
        verse: 'كن أمينًا إلى الموت',
        ref: 'رؤيا ٢: ١٠',
        english: false,
      );
      expect(ar.split('\n').first, '«كن أمينًا إلى الموت»');
    });
  });

  group('P17-4: BiDi isolate & scripture ref helpers', () {
    test('ltrIsolate wraps non-empty tokens once and preserves empty strings', () {
      expect(ltrIsolate(''), '');
      expect(ltrIsolate('   '), '');
      expect(ltrIsolate('+201012345678'), '\u2066+201012345678\u2069');
      expect(ltrIsolate('\u2066+201012345678\u2069'), '\u2066+201012345678\u2069');
      expect(ltrIsolate('2026-04-12 08:30'), '\u20662026-04-12 08:30\u2069');
    });

    test('formatBidiScriptureRef isolates numeric ranges in RTL and leaves LTR untouched', () {
      expect(formatBidiScriptureRef('يوحنا 3:16', isRtl: true), 'يوحنا \u20663:16\u2069');
      expect(formatBidiScriptureRef('John 3:16', isRtl: false), 'John 3:16');
    });

    test('siteSearch isolates phones and donation tokens in Arabic while keeping them searchable', () {
      const settings = ChurchSettings(
        nameAr: 'الكنيسة',
        nameEn: 'Church',
        addressAr: 'شارع 45',
        addressEn: 'Street 45',
        phones: [PhoneEntry(labelAr: 'السكرتارية', labelEn: 'Office', number: '+201012345678')],
      );
      final page = CustomPage(
        id: 'donate',
        slug: 'donate',
        titleAr: 'التبرعات',
        titleEn: 'Donations',
        blocks: const [
          PageBlock(
            type: BlockTypes.donation,
            account: 'EG1234567890',
            instapay: 'church@instapay',
            wallet: '01099887766',
          ),
        ],
      );
      final input = SiteSearchInput(settings: settings, pages: [page]);

      final phoneHits = searchSite('01012345678', input);
      expect(phoneHits, isNotEmpty);
      expect(phoneHits.first.items.first.subtitleAr, contains('\u2066+201012345678\u2069'));

      final instaHits = searchSite('church@instapay', input);
      expect(instaHits, isNotEmpty);
      expect(instaHits.first.items.first.matchSnippetAr, contains('\u2066church@instapay\u2069'));

      final accountHits = searchSite('EG1234567890', input);
      expect(accountHits, isNotEmpty);
      expect(accountHits.first.items.first.matchSnippetAr, contains('\u2066EG1234567890\u2069'));

      final walletHits = searchSite('01099887766', input);
      expect(walletHits, isNotEmpty);
      expect(walletHits.first.items.first.matchSnippetAr, contains('\u206601099887766\u2069'));
    });

    testWidgets('custom page link block URL fallback uses TextDirection.ltr', (tester) async {
      await tester.pumpWidget(
        _wrapLocale(
          const Locale('ar'),
          const PageBlockView(
            block: PageBlock(type: BlockTypes.link, url: 'https://example.org/path'),
          ),
        ),
      );
      final text = tester.widget<Text>(find.textContaining('https://example.org/path'));
      expect(text.textDirection, TextDirection.ltr);
      expect(text.data, '\u2066https://example.org/path\u2069');
    });
  });

  group('P17-4: Arabic pluralization & Coptic season/feast parity', () {
    testWidgets('inDays and dayCount handle 0 and >= 100 in Arabic and English', (tester) async {
      late BuildContext arCtx;
      await tester.pumpWidget(
        _wrapLocale(
          const Locale('ar'),
          Builder(builder: (c) {
            arCtx = c;
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(arCtx.inDays(0), 'اليوم');
      expect(arCtx.inDays(1), 'غدًا');
      expect(arCtx.inDays(2), 'بعد يومين');
      expect(arCtx.inDays(3), 'بعد ٣ أيام');
      expect(arCtx.inDays(11), 'بعد ١١ يومًا');
      expect(arCtx.inDays(100), 'بعد ١٠٠ يوم');
      expect(arCtx.inDays(101), 'بعد ١٠١ يوم');
      expect(arCtx.inDays(103), 'بعد ١٠٣ أيام');
      expect(arCtx.inDays(111), 'بعد ١١١ يومًا');

      expect(arCtx.dayCount(0), '٠ يوم');
      expect(arCtx.dayCount(1), 'يوم واحد');
      expect(arCtx.dayCount(2), 'يومين');
      expect(arCtx.dayCount(5), '٥ أيام');
      expect(arCtx.dayCount(15), '١٥ يومًا');
      expect(arCtx.dayCount(100), '١٠٠ يوم');
      expect(arCtx.dayCount(102), '١٠٢ يوم');
      expect(arCtx.dayCount(105), '١٠٥ أيام');
      expect(arCtx.dayCount(115), '١١٥ يومًا');

      // opt_fast no longer conflates Jonah's Fast with general fasts.
      expect(arCtx.tr('opt_fast'), isNot(contains('يونان')));
      expect(arCtx.tr('opt_jonah_fast'), 'صوم يونان');

      late BuildContext enCtx;
      await tester.pumpWidget(
        _wrapLocale(
          const Locale('en'),
          Builder(builder: (c) {
            enCtx = c;
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(enCtx.inDays(0), 'Today');
      expect(enCtx.dayCount(0), '0 days');
      expect(enCtx.dayCount(1), '1 day');
      expect(enCtx.dayCount(100), '100 days');
      expect(enCtx.tr('opt_fast'), isNot(contains('Nineveh')));
    });

    test('leadLabel uses Arabic-Indic digits and proper plural nouns for custom lead times', () {
      expect(leadLabel(1, 'ar'), 'قبل دقيقة');
      expect(leadLabel(2, 'ar'), 'قبل دقيقتين');
      expect(leadLabel(7, 'ar'), 'قبل ٧ دقائق');
      expect(leadLabel(45, 'ar'), 'قبل ٤٥ دقيقة');
      expect(leadLabel(240, 'ar'), 'قبل ٤ ساعات');
      expect(leadLabel(720, 'ar'), 'قبل ١٢ ساعة');
      expect(leadLabel(1, 'en'), '1 minute before');
      expect(leadLabel(45, 'en'), '45 minutes before');
      expect(leadLabel(240, 'en'), '4 hours before');
    });

    test('Holy Week day names match between holyWeekDayName and copticFeastsOn', () {
      // Easter 2027 = 2 May; Holy Monday = 26 April .. Joyous Saturday = 1 May.
      for (var offset = -7; offset <= -1; offset++) {
        final d = DateTime.utc(2027, 5, 2).add(Duration(days: offset));
        final calAr = holyWeekDayName(d, arabic: true);
        final feastAr = copticFeastsOn(d).first.ar;
        expect(feastAr, calAr, reason: 'Mismatch at Easter offset $offset');
      }
    });
  });

  group('P17-4: DocEditor LTR field direction in Arabic RTL', () {
    testWidgets('applies TextDirection.ltr to lang:en, slug, and ltr:true fields while keeping Arabic fields RTL',
        (tester) async {
      const fields = [
        FieldDef('nameAr', 'الاسم (عربي)', 'Name (Arabic)', FieldType.text),
        FieldDef('nameEn', 'الاسم (إنجليزي)', 'Name (English)', FieldType.text, lang: 'en'),
        FieldDef('slug', 'الرابط', 'Slug', FieldType.text, slug: true),
        FieldDef('account', 'الحساب البنكي', 'Bank account', FieldType.text, ltr: true),
      ];
      await tester.pumpWidget(
        _wrapLocale(
          const Locale('ar'),
          DocEditor(
            title: 'اختبار',
            fields: fields,
            englishEnabled: true,
            onSave: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      TextField fieldOf(String key) =>
          tester.widget<TextField>(find.descendant(of: find.byKey(ValueKey('field-$key')), matching: find.byType(TextField)));

      expect(fieldOf('nameAr').textDirection, isNull);
      expect(fieldOf('nameEn').textDirection, TextDirection.ltr);
      expect(fieldOf('slug').textDirection, TextDirection.ltr);
      expect(fieldOf('account').textDirection, TextDirection.ltr);
    });
  });
}
