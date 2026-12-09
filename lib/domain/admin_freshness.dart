import 'cairo_time.dart';

/// Threshold (in Cairo calendar days) after which an admin item or section
/// is nudged as stale.
const int kAdminStaleAfterDays = 30;

/// Freshness state of an admin document or collection based on `updatedAt`.
enum AdminFreshness { undated, fresh, stale }

/// Whole Cairo calendar days elapsed since [updatedAt], or `null` when
/// [updatedAt] is missing (legacy / seeded documents).
int? adminAgeDays(DateTime? updatedAt, {DateTime? nowCairo}) {
  if (updatedAt == null) return null;
  final current = nowCairo != null ? CairoTime.fromInstant(nowCairo) : CairoTime.now();
  final updated = CairoTime.fromInstant(updatedAt);
  final currentDay = DateTime.utc(current.year, current.month, current.day);
  final updatedDay = DateTime.utc(updated.year, updated.month, updated.day);
  final days = currentDay.difference(updatedDay).inDays;
  return days < 0 ? 0 : days;
}

/// Classifies [updatedAt] into [AdminFreshness.undated], [AdminFreshness.fresh],
/// or [AdminFreshness.stale] (`> 30` Cairo calendar days).
AdminFreshness adminFreshnessOf(DateTime? updatedAt, {DateTime? nowCairo}) {
  final days = adminAgeDays(updatedAt, nowCairo: nowCairo);
  if (days == null) return AdminFreshness.undated;
  return days > kAdminStaleAfterDays ? AdminFreshness.stale : AdminFreshness.fresh;
}

/// Computes the latest non-null `updatedAt` and freshness across a collection.
({DateTime? latestUpdatedAt, AdminFreshness freshness, int? ageDays}) sectionFreshnessOf(
  Iterable<DateTime?> updatedDates, {
  DateTime? nowCairo,
}) {
  DateTime? latest;
  for (final d in updatedDates) {
    if (d == null) continue;
    if (latest == null || d.isAfter(latest)) latest = d;
  }
  return (
    latestUpdatedAt: latest,
    freshness: adminFreshnessOf(latest, nowCairo: nowCairo),
    ageDays: adminAgeDays(latest, nowCairo: nowCairo),
  );
}
