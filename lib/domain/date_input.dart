import 'rules.dart' show normalizeDigits;

final RegExp _bidiMarksRe = RegExp(r'[\u200E\u200F\u061C\u202A-\u202E\u2066-\u2069]');
final RegExp _dmyRe = RegExp(r'^(\d{1,2})([/-])(\d{1,2})\2(\d{4})$');
final RegExp _ymdRe = RegExp(r'^(\d{4})([/-])(\d{1,2})\2(\d{1,2})$');

/// Parses typed Arabic or Latin date strings (`d/M/yyyy`, `d-M-yyyy`,
/// `yyyy/M/d`, `yyyy-M-d`) with day-first interpretation for ambiguous dates
/// (e.g. `05/06/2026` -> 5 June 2026). Rejects 2-digit years and mixed
/// separators. Returns local midnight `DateTime` or `null` if invalid.
DateTime? parseArabicFlexibleDate(String? input) {
  if (input == null) return null;
  final cleaned = normalizeDigits(input.replaceAll(_bidiMarksRe, '')).trim();
  if (cleaned.isEmpty) return null;

  int year, month, day;
  if (_dmyRe.firstMatch(cleaned) case final m?) {
    day = int.parse(m[1]!);
    month = int.parse(m[3]!);
    year = int.parse(m[4]!);
  } else if (_ymdRe.firstMatch(cleaned) case final m?) {
    year = int.parse(m[1]!);
    month = int.parse(m[3]!);
    day = int.parse(m[4]!);
  } else {
    return null;
  }

  if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) return null;
  final check = DateTime.utc(year, month, day);
  if (check.year != year || check.month != month || check.day != day) return null;
  return DateTime(year, month, day);
}
