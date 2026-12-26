// Unified Coptic Orthodox liturgical hall-booking policy (pure Dart).
//
// Enforces Non-Negotiable Rule #2:
// - Weddings (`فرح / إكليل`) are forbidden on all seven Coptic fasting seasons
//   (Great Lent, Holy Week, Nativity Fast, Kiahk, Jonah's Fast, Apostles' Fast,
//   St. Mary's Fast), Nativity/Epiphany Paramoun, and regular Wednesdays and
//   Fridays (excluding Wednesdays/Fridays during the Holy Fifty Days, Nativity
//   on Jan 7, and Epiphany).
// - Condolences (`عزاء`) are never restricted or hidden in any season.

import 'cairo_time.dart';
import 'contact_categories.dart' show ContactSettings;
import 'coptic_feasts.dart';
import 'models.dart' show Season;
import 'season_keys.dart';
import 'season_schedule.dart' show activeSeasonsAt, isSeasonActiveOnDay;

const _genericFastingSeason = CopticFast('فترة صوم', 'Fasting season');

/// Whether [key] represents a Coptic fasting season (including Holy Week)
/// during which wedding hall bookings are not held.
bool isFastingSeasonKey(String key) => SeasonKeys.isFast(key) || key == SeasonKeys.holyWeek;

/// Returns the blocking Coptic fast or active fasting [Season] when wedding
/// hall bookings are forbidden on calendar date [date] (y/m/d only), or `null`
/// when weddings are permitted.
///
/// Checks the Coptic liturgical fasting calendar ([copticFastOn]: all seven
/// multi-day fasts, Paramoun fasts, and Wed/Fri weekly fasts with Holy Fifty
/// Days / Nativity / Epiphany exclusions) first, then falls back to any active
/// admin-configured fasting [Season] in [activeSeasons] covering that Cairo
/// calendar day.
CopticFast? weddingBlockedFastOn(
  DateTime date, {
  Iterable<Season> activeSeasons = const [],
}) {
  final cal = DateTime(date.year, date.month, date.day);
  final calendarFast = copticFastOn(cal);
  if (calendarFast != null) return calendarFast;

  if (activeSeasons.isNotEmpty) {
    final dayStart = CairoTime.at(cal.year, cal.month, cal.day);
    for (final s in activeSeasons) {
      if (!isFastingSeasonKey(s.key)) continue;
      if (!isSeasonActiveOnDay(s, dayStart)) continue;
      final ar = s.nameAr.trim();
      final en = s.nameEn.trim();
      return CopticFast(
        ar.isNotEmpty ? ar : (en.isNotEmpty ? en : _genericFastingSeason.ar),
        en.isNotEmpty ? en : (ar.isNotEmpty ? ar : _genericFastingSeason.en),
      );
    }
  }
  return null;
}

/// Returns the earliest calendar date in `[from, lastDate]` (inclusive) on
/// which weddings are permitted, or `null` if every date in the range is
/// blocked.
///
/// Used by `/contact` so `showDatePicker` always receives an `initialDate`
/// satisfying `selectableDayPredicate` even when Cairo today is a Wednesday,
/// Friday, or inside a multi-day fast.
DateTime? nextAllowedWeddingDate(
  DateTime from,
  DateTime lastDate, {
  Iterable<Season> activeSeasons = const [],
}) {
  var d = DateTime(from.year, from.month, from.day);
  final end = DateTime(lastDate.year, lastDate.month, lastDate.day);
  while (!d.isAfter(end)) {
    if (weddingBlockedFastOn(d, activeSeasons: activeSeasons) == null) return d;
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return null;
}

/// Effective wedding-hiding state on `/contact` at instant [now] (evaluated in
/// `Africa/Cairo` time): `true` when the manual/preset [weddingBookingOff] flag
/// is set, OR any active fasting [Season] in [seasons] is running at [now], OR
/// Cairo today falls within a multi-day Coptic fast (excluding standalone
/// weekly Wed/Fri fasts so visitors can still book weddings for future
/// non-fasting dates on a regular Wednesday or Friday).
bool isWeddingBookingEffectivelyOff({
  required bool weddingBookingOff,
  Iterable<Season> seasons = const [],
  required DateTime now,
}) {
  if (weddingBookingOff) return true;
  if (activeSeasonsAt(seasons, now).any((s) => isFastingSeasonKey(s.key))) return true;
  final cairo = CairoTime.fromInstant(now);
  return copticMultiDayFastOn(DateTime(cairo.year, cairo.month, cairo.day)) != null;
}

/// Returns visitor-facing contact settings with condolence protection always
/// applied and wedding bookings removed whenever [isWeddingBookingEffectivelyOff]
/// is `true` at [now] (in `Africa/Cairo` time).
ContactSettings effectiveContactSettings({
  ContactSettings? stored,
  required bool weddingBookingOff,
  Iterable<Season> seasons = const [],
  required DateTime now,
}) {
  final safe = (stored ?? ContactSettings.defaults).withCondolenceSafety();
  return isWeddingBookingEffectivelyOff(
    weddingBookingOff: weddingBookingOff,
    seasons: seasons,
    now: now,
  )
      ? safe.withoutWedding()
      : safe;
}
