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
}
