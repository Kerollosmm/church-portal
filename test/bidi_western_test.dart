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
}
