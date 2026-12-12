// Pure-Dart locale typography rules (ADR-154): keeps cursive Arabic script
// free of non-zero Material 3 letter spacing that breaks character joins.

final _localeSeparator = RegExp('[-_]');

/// Returns `true` when [languageCode] uses cursive Arabic script where
/// non-zero letter spacing separates joined glyphs.
bool shouldZeroLetterSpacing(String languageCode) {
  final base = languageCode.trim().toLowerCase().split(_localeSeparator).first;
  return base == 'ar';
}
