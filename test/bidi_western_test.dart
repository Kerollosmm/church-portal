import 'package:church_portal/domain/bidi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatWesternBidi', () {
    test('normalizes Eastern/Persian digits to Western and wraps with LRI/PDI', () {
      expect(formatWesternBidi('٠١٢٣٤٥٦٧٨٩'), '\u20660123456789\u2069');
      expect(formatWesternBidi('۰۱۲۳۴۵۶۷۸۹'), '\u20660123456789\u2069');
      expect(formatWesternBidi('٢٠٢٦-١٢-٢٣ ٠٧:٣٠'), '\u20662026-12-23 07:30\u2069');
      expect(formatWesternBidi('+٢٠ ١٠١ ٢٣٤ ٥٦٧٨'), '\u2066+20 101 234 5678\u2069');
    });

    test('preserves ASCII tokens, trims whitespace, and is idempotent', () {
      expect(formatWesternBidi('  1.4.2  '), '\u20661.4.2\u2069');
      expect(formatWesternBidi('\u20661.4.2\u2069'), '\u20661.4.2\u2069');
      expect(formatWesternBidi('\u2066٢٠٢٦\u2069'), '\u20662026\u2069');
    });

    test('returns empty string for empty or whitespace-only input', () {
      expect(formatWesternBidi(''), '');
      expect(formatWesternBidi('   '), '');
    });
  });

  group('firstStrongIsolate', () {
    test('wraps Arabic, LTR, URL, and time values in FSI/PDI marks', () {
      expect(firstStrongIsolate('Old Church'), '\u2068Old Church\u2069');
      expect(firstStrongIsolate('كنيسة قديمة'), '\u2068كنيسة قديمة\u2069');
      expect(firstStrongIsolate('https://ex.co/a.jpg'), '\u2068https://ex.co/a.jpg\u2069');
      expect(firstStrongIsolate('06:00 م'), '\u206806:00 م\u2069');
    });

    test('trims whitespace, is idempotent, and returns empty string for blank input', () {
      expect(firstStrongIsolate('  07:00 PM  '), '\u206807:00 PM\u2069');
      expect(firstStrongIsolate('\u206807:00 PM\u2069'), '\u206807:00 PM\u2069');
      expect(firstStrongIsolate(''), '');
      expect(firstStrongIsolate('   '), '');
    });
  });

  group('isolateWesternNumeralsInText', () {
    test('normalizes and isolates embedded phone numbers with + and separators in one span', () {
      expect(
        isolateWesternNumeralsInText('اتصل على +20 12 3456 7890 أو 035368888', isRtl: true),
        'اتصل على \u2066+20 12 3456 7890\u2069 أو \u2066035368888\u2069',
      );
      expect(
        isolateWesternNumeralsInText('هاتف +٢٠ ١٢ ٣٤٥٦ ٧٨٩٠ و ٠١٢-٣٤٥٦-٧٨٩٠', isRtl: true),
        'هاتف \u2066+20 12 3456 7890\u2069 و \u2066012-3456-7890\u2069',
      );
    });

    test('isolates percentages as a single LTR token so % stays right of digits', () {
      expect(
        isolateWesternNumeralsInText('الحجم 100% أو ١٢.٥% فقط.', isRtl: true),
        'الحجم \u2066100%\u2069 أو \u206612.5%\u2069 فقط.',
      );
    });

    test('keeps 7+ digit decimals and percentages in one token while preserving spaced phones', () {
      expect(
        isolateWesternNumeralsInText('المبلغ 1234567.50 والنسبة 1234567% و١٢٣٤٥٦٧.٥٠ و١٢٣٤٥٦٧%', isRtl: true),
        'المبلغ \u20661234567.50\u2069 والنسبة \u20661234567%\u2069 و\u20661234567.50\u2069 و\u20661234567%\u2069',
      );
      expect(
        isolateWesternNumeralsInText('اتصل على 012 3456 7890 أو 035368888.', isRtl: true),
        'اتصل على \u2066012 3456 7890\u2069 أو \u2066035368888\u2069.',
      );
    });

    test('keeps grouped phone numbers intact across compact and spaced slash/comma separators', () {
      expect(
        isolateWesternNumeralsInText('للحجز +20 12 3456 7890/035368888', isRtl: true),
        'للحجز \u2066+20 12 3456 7890\u2069/\u2066035368888\u2069',
      );
      expect(
        isolateWesternNumeralsInText('للحجز +20 12 3456 7890 / 035368888', isRtl: true),
        'للحجز \u2066+20 12 3456 7890\u2069 / \u2066035368888\u2069',
      );
      expect(
        isolateWesternNumeralsInText('للحجز +20 12 3456 7890,035368888', isRtl: true),
        'للحجز \u2066+20 12 3456 7890\u2069,\u2066035368888\u2069',
      );
      expect(
        isolateWesternNumeralsInText('للحجز +20 12 3456 7890 , 035368888', isRtl: true),
        'للحجز \u2066+20 12 3456 7890\u2069 , \u2066035368888\u2069',
      );
      expect(
        isolateWesternNumeralsInText('للحجز ٠١٢ ٣٤٥٦ ٧٨٩٠/٠١١ ٢٢٣٣ ٤٤٥٥/٠٣٥٣٦٨٨٨٨', isRtl: true),
        'للحجز \u2066012 3456 7890\u2069/\u2066011 2233 4455\u2069/\u2066035368888\u2069',
      );
      expect(
        isolateWesternNumeralsInText('المبلغ 1234567,50 والنسبة 1234567% و 1234567.50', isRtl: true),
        'المبلغ \u20661234567,50\u2069 والنسبة \u20661234567%\u2069 و \u20661234567.50\u2069',
      );
    });

    test('isolates spaced and compact time/numeric ranges as a single LTR span', () {
      expect(
        isolateWesternNumeralsInText('المواعيد 08:00 – 10:00 و 14:00 - 16:30 و 08:00–09:30', isRtl: true),
        'المواعيد \u206608:00 – 10:00\u2069 و \u206614:00 - 16:30\u2069 و \u206608:00–09:30\u2069',
      );
      expect(
        isolateWesternNumeralsInText('من ٠٨:٠٠ – ١٠:٠٠ يومياً', isRtl: true),
        'من \u206608:00 – 10:00\u2069 يومياً',
      );
    });

    test('isolates Coptic years and Eastern/Persian digits while preserving Arabic prose', () {
      expect(
        isolateWesternNumeralsInText('سنة 1743 ش و ١٧٤٣ ش و ۱۴۰۵', isRtl: true),
        'سنة \u20661743\u2069 ش و \u20661743\u2069 ش و \u20661405\u2069',
      );
    });

    test('leaves URLs, emails, and already-isolated spans intact and is idempotent', () {
      const sample = 'زوروا https://wa.me/201234567890 أو info2026@church.org الساعة 08:00 – 10:00 بنسبة 100% وهاتف +20 3 536 8888';
      final once = isolateWesternNumeralsInText(sample, isRtl: true);
      expect(
        once,
        'زوروا https://wa.me/201234567890 أو info2026@church.org الساعة \u206608:00 – 10:00\u2069 بنسبة \u2066100%\u2069 وهاتف \u2066+20 3 536 8888\u2069',
      );
      expect(isolateWesternNumeralsInText('1 - 2026@church.org', isRtl: true), '\u20661\u2069 - 2026@church.org');
      expect(isolateWesternNumeralsInText('123 2026@church.org', isRtl: true), '\u2066123\u2069 2026@church.org');
      expect(isolateWesternNumeralsInText(once, isRtl: true), once);
      expect(isolateWesternNumeralsInText(sample, isRtl: false), sample);
    });
  });
}
