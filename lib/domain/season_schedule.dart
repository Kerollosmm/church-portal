import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'models.dart';
import 'recurrence_schedule.dart';
import 'schedule_index.dart';

bool _instantInSeason(Season s, DateTime instant) {
  if (s.startsAt != null && instant.isBefore(s.startsAt!)) return false;
  return s.endsAt == null || instant.isBefore(s.endsAt!);
}

bool _rangeOverlapsSeason(Season s, tz.TZDateTime start, tz.TZDateTime end) {
  if (s.startsAt != null && !s.startsAt!.isBefore(end)) return false;
  return s.endsAt == null || s.endsAt!.isAfter(start);
}

/// Is [s] active at [instant]? (flag on and instant within [startsAt, endsAt)).
bool isSeasonActiveAt(Season s, DateTime instant) => s.active && _instantInSeason(s, instant);

/// Is [s] active at any moment during the Cairo calendar day starting at
/// [dayStart]?
bool isSeasonActiveOnDay(Season s, tz.TZDateTime dayStart) {
  if (!s.active) return false;
  return _rangeOverlapsSeason(s, dayStart, CairoTime.at(dayStart.year, dayStart.month, dayStart.day + 1));
}

bool _isAnnouncedFutureSeason(Season s, DateTime now) {
  if (!s.active || !s.announceUpcoming) return false;
  final start = s.startsAt;
  if (start == null || !now.isBefore(start)) return false;
  final announceFrom = s.announceFrom;
  return announceFrom == null || !now.isBefore(announceFrom);
}

/// Whether an active season [s] should be shown to visitors at [now] (#142).
///
/// Inactive seasons are never announced. A season that has already started and
/// has not ended before today is ALWAYS announced (so [Season.announceUpcoming]
/// = false only hides it while it is still in the future, never after its
/// start time). A future season is announced only when [Season.announceUpcoming]
/// is true and [Season.announceFrom] is null or `<= now`.
bool isSeasonAnnounced(Season s, DateTime now) {
  if (!s.active) return false;
  final start = s.startsAt;
  if (start != null && now.isBefore(start)) return _isAnnouncedFutureSeason(s, now);
  return !seasonEndedBeforeToday(s, now);
}

List<Season> activeSeasonsAt(Iterable<Season> seasons, DateTime instant) =>
    seasons.where((s) => isSeasonActiveAt(s, instant)).toList();

/// Boundary state key for Cairo date plus active seasons' schedule bounds.
///
/// Only changes at Cairo midnight or when [now] crosses a season's `startsAt`,
/// `endsAt`, or `announceFrom` boundary, allowing `nowProvider.select` to
/// avoid 30s rebuild churn on `MassSchedulePage` and `siteSearchIndexProvider`.
String seasonsScheduleStateKey(Iterable<Season> seasons, DateTime now) {
  final c = CairoTime.fromInstant(now);
  final buf = StringBuffer('${c.year}-${c.month}-${c.day};');
  for (final s in seasons) {
    if (!s.active) continue;
    final started = s.startsAt != null && !now.isBefore(s.startsAt!) ? 1 : 0;
    final ended = s.endsAt != null && !now.isBefore(s.endsAt!) ? 1 : 0;
    final announced = s.announceFrom != null && !now.isBefore(s.announceFrom!) ? 1 : 0;
    buf.write('s:${s.id}:$started:$ended:$announced;');
  }
  return buf.toString();
}

/// Active seasons that should be visible to visitors at [now] (#142).
List<Season> announcedSeasonsAt(Iterable<Season> seasons, DateTime now) =>
    [for (final s in seasons) if (isSeasonAnnounced(s, now)) s];

/// Filters [seasons] to those visible at [now] (or all when [includeUnannounced]).
Iterable<Season> visibleSeasonsFor(
  Iterable<Season> seasons, {
  DateTime? now,
  bool includeUnannounced = false,
}) {
  if (includeUnannounced) return seasons;
  if (now != null) return announcedSeasonsAt(seasons, now);
  return [for (final s in seasons) if (s.active && s.announceUpcoming && s.announceFrom == null) s];
}

/// Seasons visible for imminent schedule lookahead at [now]: every announced
/// season plus any active season starting before the end of
/// `today + imminentDays` in Cairo time (`imminentDays = 0` = later today;
/// `imminentDays = 1` = later today or tomorrow). Distant unannounced future
/// seasons remain hidden unless [includeUnannounced] is true.
List<Season> visibleSeasonsWithImminent(
  Iterable<Season> seasons, {
  required DateTime now,
  int imminentDays = 1,
  bool includeUnannounced = false,
}) {
  if (includeUnannounced) return seasons.toList();
  final today = CairoTime.startOfDay(CairoTime.fromInstant(now));
  final cutoff = CairoTime.at(today.year, today.month, today.day + imminentDays + 1);
  return [
    for (final s in seasons)
      if (isSeasonAnnounced(s, now) ||
          (s.active && s.startsAt != null && !seasonEndedBeforeToday(s, now) && s.startsAt!.isBefore(cutoff)))
        s,
  ];
}

/// Seasons eligible for [prevDay] overnight carryover when viewed at [now]:
/// includes currently visible seasons plus any active season that had already
/// started by [now] and had not ended before [prevDay].
List<Season> carryoverSeasonsForPriorDay(
  Iterable<Season> seasons,
  tz.TZDateTime prevDay, {
  DateTime? now,
  bool includeUnannounced = false,
}) {
  if (includeUnannounced) return seasons.toList();
  if (now == null) return visibleSeasonsFor(seasons).toList();
  return [
    for (final s in seasons)
      if (isSeasonAnnounced(s, now) ||
          (s.active && (s.startsAt == null || !now.isBefore(s.startsAt!)) && !seasonEndedBeforeToday(s, prevDay)))
        s,
  ];
}

/// [s] with [Season.active] forced on, so a not-yet-enabled season can be
/// previewed on a date inside its window. The window itself is unchanged.
Season seasonForcedActive(Season s) => Season(
      id: s.id,
      key: s.key,
      nameAr: s.nameAr,
      nameEn: s.nameEn,
      startsAt: s.startsAt,
      endsAt: s.endsAt,
      active: true,
      replacesRegular: s.replacesRegular,
      replaceDates: s.replaceDates,
      replaceWeekdays: s.replaceWeekdays,
      image: s.image,
      imageStyle: s.imageStyle,
      program: s.program,
      announceUpcoming: s.announceUpcoming,
      announceFrom: s.announceFrom,
    );

/// Seasons as a visitor would see them, optionally treating inactive seasons
/// as enabled (start/end still apply).
List<Season> seasonsForVisitorPreview(Iterable<Season> seasons, {required bool includeInactive}) {
  if (!includeInactive) return List<Season>.from(seasons);
  return [for (final s in seasons) s.active ? s : seasonForcedActive(s)];
}

/// The enabled announced season that starts soonest after [instant] (ADR-055,
/// #142): the «الموسم القادم» line of the seasonal view's empty state. Null
/// when no announced enabled season has a start in the future. Works on the
/// seasons already loaded: no extra read.
Season? nextUpcomingSeason(Iterable<Season> seasons, DateTime instant) {
  Season? best;
  for (final s in seasons) {
    if (!_isAnnouncedFutureSeason(s, instant)) continue;
    if (best == null || s.startsAt!.isBefore(best.startsAt!)) best = s;
  }
  return best;
}

bool _dateInSeason(DateTime date, Season s) {
  final d = CairoTime.calendarDate(date);
  return _rangeOverlapsSeason(
    s,
    CairoTime.at(d.year, d.month, d.day),
    CairoTime.at(d.year, d.month, d.day + 1),
  );
}

bool _isRealServiceInSeason(Season s, Liturgy l) {
  if (l.seasonKey != s.key) return false;
  if (l.sample || l.startMinutes == null) return false;
  if (l.date == null) return true;
  if (!_dateInSeason(l.date!, s)) return false;
  final d = CairoTime.calendarDate(l.date!);
  final o = buildLiturgyOccurrence(l, CairoTime.at(d.year, d.month, d.day), 0);
  return o != null && isSeasonActiveAt(s, o.start);
}

/// Does [s] have a real (non-sample) service of its own: a dated one inside
/// its window, or an undated one of its key? Then the seed's undated
/// `sample: true` templates of that key are not part of it (ADR-045, sims
/// B5: the owner's programme replaces the sample one).
///
/// Only a service that can take place counts (CodeRabbit on PR #45): it has
/// a start time, and a dated one starts inside the season's window.
bool seasonHasRealServices(Season s, Iterable<Liturgy> all) =>
    all.any((l) => _isRealServiceInSeason(s, l));

bool _isActiveDatedRealService(Season s, Liturgy d, tz.TZDateTime dayStart) {
  if (d.seasonKey != s.key || d.sample) return false;
  final date = d.date;
  if (date == null) return false;
  if (!matchesLiturgyDay(d, dayStart) || !_dateInSeason(date, s)) return false;
  final o = buildLiturgyOccurrence(d, dayStart, 0);
  return o != null && isSeasonActiveAt(s, o.start);
}

bool _overlapsDatedReal(LiturgyOccurrence? mine, Liturgy d, tz.TZDateTime dayStart) {
  if (mine == null) return true;
  final o = buildLiturgyOccurrence(d, dayStart, 0);
  return o != null && o.start.isBefore(mine.end) && mine.start.isBefore(o.end);
}

bool _hasSuppressingDatedReal(
  Season s,
  Liturgy l,
  Iterable<Liturgy> all,
  tz.TZDateTime dayStart,
) {
  final mine = buildLiturgyOccurrence(l, dayStart, 0);
  final replaces = s.replacesOn(dayStart);
  for (final d in all) {
    if (!_isActiveDatedRealService(s, d, dayStart)) continue;
    if (replaces || _overlapsDatedReal(mine, d, dayStart)) return true;
  }
  return false;
}

bool _hasSuppressingDatedRealIndexed(
  Season s,
  Liturgy l,
  ScheduleIndex index,
  tz.TZDateTime dayStart,
) {
  final dated = index.seasonalByKey[s.key]?.byDate[tzDayKey(dayStart)];
  if (dated == null || dated.isEmpty) return false;
  final replaces = s.replacesOn(dayStart);
  LiturgyOccurrence? mine;
  var computedMine = false;
  for (final d in dated) {
    if (d.sample) continue;
    final date = d.date;
    if (date == null || !_dateInSeason(date, s)) continue;
    final o = buildLiturgyOccurrence(d, dayStart, 0);
    if (o == null || !isSeasonActiveAt(s, o.start)) continue;
    if (replaces) return true;
    if (!computedMine) {
      mine = buildLiturgyOccurrence(l, dayStart, 0);
      computedMine = true;
    }
    if (mine == null || _occurrencesOverlap(o, mine)) return true;
  }
  return false;
}

/// Indexed variant of [undatedSuppressedOn] backed by [ScheduleIndex].
bool undatedSuppressedOnIndexed(Season s, Liturgy l, ScheduleIndex index, tz.TZDateTime dayStart) {
  if (l.seasonKey != s.key) return false;
  if (l.date != null && !l.sample) return false;
  if (l.sample && index.seasonHasRealServicesFor(s)) return true;
  return _hasSuppressingDatedRealIndexed(s, l, index, dayStart);
}

/// Does the seasonal service [l] of [s] give way on the Cairo day
/// [dayStart]? (ADR-043 B4, widened in ADR-045 B5 and ADR-050)
bool undatedSuppressedOn(Season s, Liturgy l, Iterable<Liturgy> all, tz.TZDateTime dayStart) {
  if (l.seasonKey != s.key) return false;
  if (l.date != null && !l.sample) return false;
  if (l.sample && seasonHasRealServices(s, all)) return true;
  return _hasSuppressingDatedReal(s, l, all, dayStart);
}

bool _sampleHiddenByOtherSeason(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  tz.TZDateTime dayStart,
) =>
    otherSeasonServiceHiding(l, s, all, seasons, dayStart) != null;

bool _isOtherSeasonRealCandidate(Liturgy d, Season s, tz.TZDateTime dayStart) {
  if (d.sample || d.seasonKey == null || d.seasonKey == s.key) return false;
  return matchesLiturgyDay(d, dayStart);
}

bool _occurrencesOverlap(LiturgyOccurrence a, LiturgyOccurrence b) =>
    a.start.isBefore(b.end) && b.start.isBefore(a.end);

/// The real service of another active season that hides the sample [l] of
/// [s] on [dayStart], or null (ADR-054: the lists name it beside the sample's
/// exception date).
Liturgy? otherSeasonServiceHiding(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  tz.TZDateTime dayStart,
) {
  if (!l.sample) return null;
  final mine = buildLiturgyOccurrence(l, dayStart, 0);
  if (mine == null) return null;
  for (final d in all) {
    if (!_isOtherSeasonRealCandidate(d, s, dayStart)) continue;
    final o = buildLiturgyOccurrence(d, dayStart, 0);
    if (o == null || !_occurrencesOverlap(o, mine)) continue;
    if (_hasActiveUnSuppressedSeason(d, o.start, all, seasons, dayStart)) return d;
  }
  return null;
}

bool _hasActiveUnSuppressedSeason(
  Liturgy d,
  tz.TZDateTime start,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  tz.TZDateTime dayStart,
) {
  for (final s2 in seasons) {
    if (s2.key == d.seasonKey && isSeasonActiveAt(s2, start) && !undatedSuppressedOn(s2, d, all, dayStart)) {
      return true;
    }
  }
  return false;
}

bool _datedLiturgyInSeason(Liturgy l, Season s, Iterable<Liturgy> all, Iterable<Season> seasons) {
  if (!_dateInSeason(l.date!, s)) return false;
  if (l.sample && seasonHasRealServices(s, all)) return false;
  final d = CairoTime.calendarDate(l.date!);
  final day = CairoTime.at(d.year, d.month, d.day);
  return !undatedSuppressedOn(s, l, all, day) && !_sampleHiddenByOtherSeason(l, s, all, seasons, day);
}

bool _isActiveOnWeekdayDay(Liturgy l, Season s, tz.TZDateTime day) {
  if (day.weekday != l.weekday) return false;
  if (l.startMinutes == null) return true;
  final o = buildLiturgyOccurrence(l, day, 0);
  return o != null && isSeasonActiveAt(s, o.start);
}

Map<String, List<Season>> _groupActiveSeasonsByKey(Iterable<Season> seasons) {
  final map = <String, List<Season>>{};
  for (final s in seasons) {
    if (s.active) (map[s.key] ??= []).add(s);
  }
  return map;
}

bool _mayOverlapMinutes(Liturgy a, Liturgy b) {
  final aStart = a.startMinutes;
  final bStart = b.startMinutes;
  if (aStart == null || bStart == null) return false;
  var aEnd = a.endMinutes ?? (aStart + 120);
  if (aEnd <= aStart) aEnd += 24 * 60;
  var bEnd = b.endMinutes ?? (bStart + 120);
  if (bEnd <= bStart) bEnd += 24 * 60;
  // 60-minute buffer keeps this pre-filter 100% safe across Cairo DST transitions.
  return aStart < bEnd + 60 && bStart < aEnd + 60;
}

Map<String, List<Season>> _overlappingOtherSeasonsByKey(
  Season target,
  ScheduleIndex index,
  Map<String, List<Season>> activeSeasonsByKey,
  tz.TZDateTime rangeStart,
  tz.TZDateTime rangeEndExclusive,
) {
  final out = <String, List<Season>>{};
  for (final MapEntry(key: key, value: list) in activeSeasonsByKey.entries) {
    if (key == target.key || index.seasonalByKey[key]?.hasReal != true) continue;
    for (final s2 in list) {
      if (_rangeOverlapsSeason(s2, rangeStart, rangeEndExclusive)) {
        (out[key] ??= []).add(s2);
      }
    }
  }
  return out;
}

Liturgy? _otherSeasonServiceHidingIndexed(
  Liturgy l,
  Season s,
  ScheduleIndex index,
  Map<String, List<Season>> activeSeasonsByKey,
  tz.TZDateTime dayStart,
) {
  if (!l.sample || activeSeasonsByKey.isEmpty) return null;
  if (l.startMinutes == null) return null;

  LiturgyOccurrence? mine;
  Liturgy? best;
  var bestOrder = 1 << 30;

  void scanList(List<Liturgy>? list, List<Season> seasonsForKey) {
    if (list == null || list.isEmpty) return;
    for (final d in list) {
      if (d.sample) continue;
      final order = index.liturgyOrder[d] ?? 0;
      if (order >= bestOrder) break;
      if (!_mayOverlapMinutes(l, d)) continue;
      mine ??= buildLiturgyOccurrence(l, dayStart, 0);
      if (mine == null) return;
      final o = buildLiturgyOccurrence(d, dayStart, 0);
      if (o == null || !_occurrencesOverlap(o, mine!)) continue;
      if (seasonsForKey.any((s2) => isSeasonActiveAt(s2, o.start) && !undatedSuppressedOnIndexed(s2, d, index, dayStart))) {
        best = d;
        bestOrder = order;
        break;
      }
    }
  }

  final weekday = dayStart.weekday;
  final dayKey = tzDayKey(dayStart);
  for (final MapEntry(key: key, value: seasonsForKey) in activeSeasonsByKey.entries) {
    if (key == s.key || seasonsForKey.isEmpty) continue;
    final bucket = index.seasonalByKey[key];
    if (bucket == null || !bucket.hasReal) continue;
    scanList(bucket.byWeekday[weekday], seasonsForKey);
    scanList(bucket.byDate[dayKey], seasonsForKey);
  }
  return best;
}

bool _hasVisibleWeekdayInWindow(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  bool crossCheck,
) {
  final first = CairoTime.calendarDate(s.startsAt!);
  final last = CairoTime.calendarDate(s.endsAt!);
  final startDay = CairoTime.at(first.year, first.month, first.day);
  final lastDay = CairoTime.at(last.year, last.month, last.day);
  final cutoffDay = CairoTime.at(first.year, first.month, first.day + 399);
  final limitDay = lastDay.isAfter(cutoffDay) ? cutoffDay : lastDay;
  final offset = (l.weekday! - startDay.weekday + 7) % 7;
  var day = CairoTime.at(startDay.year, startDay.month, startDay.day + offset);
  var sawWeekday = false;

  while (!day.isAfter(limitDay)) {
    if (_isActiveOnWeekdayDay(l, s, day)) {
      sawWeekday = true;
      if (_isDayVisibleForUndatedSample(l, s, all, seasons, day, crossCheck)) return true;
    }
    day = CairoTime.at(day.year, day.month, day.day + 7);
  }
  if (lastDay.isAfter(cutoffDay)) return true;
  return !sawWeekday;
}

bool _hasVisibleWeekdayInWindowIndexed(
  Liturgy l,
  Season s,
  ScheduleIndex index,
  Map<String, List<Season>> activeSeasonsByKey,
  bool crossCheck,
) {
  final first = CairoTime.calendarDate(s.startsAt!);
  final last = CairoTime.calendarDate(s.endsAt!);
  final startDay = CairoTime.at(first.year, first.month, first.day);
  final lastDay = CairoTime.at(last.year, last.month, last.day);
  final cutoffDay = CairoTime.at(first.year, first.month, first.day + 399);
  final limitDay = lastDay.isAfter(cutoffDay) ? cutoffDay : lastDay;
  final offset = (l.weekday! - startDay.weekday + 7) % 7;
  var day = CairoTime.at(startDay.year, startDay.month, startDay.day + offset);
  var sawWeekday = false;

  while (!day.isAfter(limitDay)) {
    if (_isActiveOnWeekdayDay(l, s, day)) {
      sawWeekday = true;
      if (!undatedSuppressedOnIndexed(s, l, index, day) &&
          (!crossCheck || _otherSeasonServiceHidingIndexed(l, s, index, activeSeasonsByKey, day) == null)) {
        return true;
      }
    }
    day = CairoTime.at(day.year, day.month, day.day + 7);
  }
  if (lastDay.isAfter(cutoffDay)) return true;
  return !sawWeekday;
}

bool _datedLiturgyInSeasonIndexed(
  Liturgy l,
  Season s,
  ScheduleIndex index,
  Map<String, List<Season>> activeSeasonsByKey,
) {
  if (!_dateInSeason(l.date!, s)) return false;
  if (l.sample && index.seasonHasRealServicesFor(s)) return false;
  final d = CairoTime.calendarDate(l.date!);
  final day = CairoTime.at(d.year, d.month, d.day);
  return !undatedSuppressedOnIndexed(s, l, index, day) &&
      _otherSeasonServiceHidingIndexed(l, s, index, activeSeasonsByKey, day) == null;
}

bool _crossSeasonCheckIndexed(
  Liturgy l,
  Season s,
  ScheduleIndex index,
  Map<String, List<Season>> activeSeasonsByKey,
) {
  if (!l.sample) return false;
  for (final key in activeSeasonsByKey.keys) {
    if (key != s.key && index.seasonalByKey[key]?.hasReal == true) return true;
  }
  return false;
}

bool _liturgyInSeasonIndexed(
  Liturgy l,
  Season s,
  ScheduleIndex index,
  Map<String, List<Season>> activeSeasonsByKey,
) {
  if (l.seasonKey != s.key) return false;
  if (l.date != null) return _datedLiturgyInSeasonIndexed(l, s, index, activeSeasonsByKey);
  if (l.sample && index.seasonHasRealServicesFor(s)) return false;
  if (s.startsAt == null || s.endsAt == null || l.weekday == null) return true;

  final ownDated = index.hasOwnDatedRealServiceFor(s);
  var overlappingByKey = const <String, List<Season>>{};
  if (l.sample && _crossSeasonCheckIndexed(l, s, index, activeSeasonsByKey)) {
    final first = CairoTime.calendarDate(s.startsAt!);
    final last = CairoTime.calendarDate(s.endsAt!);
    final startDay = CairoTime.at(first.year, first.month, first.day);
    final lastDay = CairoTime.at(last.year, last.month, last.day);
    final cutoffDay = CairoTime.at(first.year, first.month, first.day + 399);
    final limitDay = lastDay.isAfter(cutoffDay) ? cutoffDay : lastDay;
    overlappingByKey = _overlappingOtherSeasonsByKey(
      s,
      index,
      activeSeasonsByKey,
      startDay,
      CairoTime.at(limitDay.year, limitDay.month, limitDay.day + 1),
    );
  }
  final crossCheck = overlappingByKey.isNotEmpty;
  if (!ownDated && !crossCheck) return true;
  return _hasVisibleWeekdayInWindowIndexed(l, s, index, overlappingByKey, crossCheck);
}

bool _isDayVisibleForUndatedSample(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  tz.TZDateTime day,
  bool crossCheck,
) {
  if (undatedSuppressedOn(s, l, all, day)) return false;
  if (!crossCheck) return true;
  return !_sampleHiddenByOtherSeason(l, s, all, seasons, day);
}

bool _hasOwnDatedRealService(Season s, Iterable<Liturgy> all) =>
    all.any((d) => d.seasonKey == s.key && d.date != null && !d.sample && _dateInSeason(d.date!, s));

/// [l] is one of [s]'s services for the season lists: its key, and a dated
/// one inside the window, or an undated one that still applies on at least
/// one day of the window with its weekday ([undatedSuppressedOn]).
bool liturgyInSeason(Liturgy l, Season s, Iterable<Liturgy> all, [Iterable<Season> seasons = const []]) {
  if (l.seasonKey != s.key) return false;
  if (l.date != null) return _datedLiturgyInSeason(l, s, all, seasons);
  if (l.sample && seasonHasRealServices(s, all)) return false;
  if (s.startsAt == null || s.endsAt == null || l.weekday == null) return true;

  final ownDated = _hasOwnDatedRealService(s, all);
  final crossCheck = _crossSeasonCheck(l, s, all, seasons);
  if (!ownDated && !crossCheck) return true;
  return _hasVisibleWeekdayInWindow(l, s, all, seasons, crossCheck);
}

bool _crossSeasonCheck(Liturgy l, Season s, Iterable<Liturgy> all, Iterable<Season> seasons) =>
    l.sample &&
    all.any((d) =>
        !d.sample &&
        d.seasonKey != null &&
        d.seasonKey != s.key &&
        seasons.any((s2) => s2.active && s2.key == d.seasonKey));

/// A day on which a listed undated sample is NOT held because a real
/// service of another season ([by]) takes its time (ADR-054).
class SeasonListException {
  /// The Cairo calendar date (year, month, day; time 00:00).
  final DateTime date;
  final Liturgy by;
  const SeasonListException(this.date, this.by);

  @override
  String toString() => 'SeasonListException(${date.year}-${date.month}-${date.day}, ${by.id})';
}

bool _canHaveSampleExceptions(Liturgy l, Season s) {
  if (l.seasonKey != s.key || l.date != null || !l.sample) return false;
  if (s.startsAt == null || s.endsAt == null) return false;
  return l.weekday != null && l.startMinutes != null;
}

tz.TZDateTime _initialExceptionScanDay(Season s, DateTime? from) {
  final first = CairoTime.calendarDate(s.startsAt!);
  final day = CairoTime.at(first.year, first.month, first.day);
  if (from == null) return day;
  final fromDay = CairoTime.startOfDay(CairoTime.fromInstant(from));
  return fromDay.isAfter(day) ? fromDay : day;
}

/// The days of [s]'s window on which the undated `sample` [l] is hidden
/// behind a real service of another active season, in date order, from the
/// Cairo day of [from] on when given (ADR-054).
List<SeasonListException> seasonListExceptions(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all, {
  Iterable<Season> seasons = const [],
  DateTime? from,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) {
  if (!_canHaveSampleExceptions(l, s)) return const [];
  if (index != null) {
    if (index.seasonHasRealServicesFor(s)) return const [];
    final hasOtherReal = index.seasonalByKey.entries.any((e) => e.key != s.key && e.value.hasReal);
    if (!hasOtherReal) return const [];
  }
  final visibleSeasons = visibleSeasonsFor(seasons, now: from, includeUnannounced: includeUnannounced).toList();
  final visibleByKey = _groupActiveSeasonsByKey(visibleSeasons);
  if (visibleByKey.isEmpty) return const [];

  final last = CairoTime.calendarDate(s.endsAt!);
  final lastDay = CairoTime.at(last.year, last.month, last.day);
  final startDay = _initialExceptionScanDay(s, from);
  if (startDay.isAfter(lastDay)) return const [];

  final cutoffDay = CairoTime.at(startDay.year, startDay.month, startDay.day + 399);
  final limitDay = lastDay.isAfter(cutoffDay) ? cutoffDay : lastDay;
  final rangeEndExclusive = CairoTime.at(limitDay.year, limitDay.month, limitDay.day + 1);

  final idx = index ?? ScheduleIndex(liturgies: all, seasons: seasons);
  if (idx.seasonHasRealServicesFor(s)) return const [];

  final overlappingByKey = _overlappingOtherSeasonsByKey(s, idx, visibleByKey, startDay, rangeEndExclusive);
  if (overlappingByKey.isEmpty) return const [];

  // Narrow scan bounds to the union of overlapping other-season windows.
  tz.TZDateTime? minOtherStart;
  tz.TZDateTime? maxOtherEnd;
  var hasOpenStart = false;
  var hasOpenEnd = false;
  for (final list in overlappingByKey.values) {
    for (final s2 in list) {
      if (s2.startsAt == null) {
        hasOpenStart = true;
      } else {
        final c = CairoTime.calendarDate(s2.startsAt!);
        final d = CairoTime.at(c.year, c.month, c.day);
        if (minOtherStart == null || d.isBefore(minOtherStart)) minOtherStart = d;
      }
      if (s2.endsAt == null) {
        hasOpenEnd = true;
      } else {
        final c = CairoTime.calendarDate(s2.endsAt!);
        final d = CairoTime.at(c.year, c.month, c.day);
        if (maxOtherEnd == null || d.isAfter(maxOtherEnd)) maxOtherEnd = d;
      }
    }
  }

  final scanStart = (!hasOpenStart && minOtherStart != null && minOtherStart.isAfter(startDay))
      ? minOtherStart
      : startDay;
  final scanLimit = (!hasOpenEnd && maxOtherEnd != null && maxOtherEnd.isBefore(limitDay))
      ? maxOtherEnd
      : limitDay;
  if (scanStart.isAfter(scanLimit)) return const [];

  final offset = (l.weekday! - scanStart.weekday + 7) % 7;
  var day = CairoTime.at(scanStart.year, scanStart.month, scanStart.day + offset);

  final out = <SeasonListException>[];
  while (!day.isAfter(scanLimit)) {
    final by = _exceptionOnDayIndexed(l, s, idx, overlappingByKey, day);
    if (by != null) out.add(SeasonListException(DateTime(day.year, day.month, day.day), by));
    day = CairoTime.at(day.year, day.month, day.day + 7);
  }
  return out;
}

Liturgy? _exceptionOnDayIndexed(
  Liturgy l,
  Season s,
  ScheduleIndex index,
  Map<String, List<Season>> visibleByKey,
  tz.TZDateTime day,
) {
  final o = buildLiturgyOccurrence(l, day, 0);
  if (o == null || !isSeasonActiveAt(s, o.start) || undatedSuppressedOnIndexed(s, l, index, day)) return null;
  return _otherSeasonServiceHidingIndexed(l, s, index, visibleByKey, day);
}

/// Has [s] ended before the Cairo day of [now] began? Such a season is no
/// longer listed on /mass-schedule or in the assistant prompt (ADR-054). A
/// season ending later today stays listed until midnight.
bool seasonEndedBeforeToday(Season s, DateTime now) {
  final end = s.endsAt;
  if (end == null) return false;
  return !end.isAfter(CairoTime.startOfDay(CairoTime.fromInstant(now)));
}

final List<DateTime> _weekdaySortDates = List<DateTime>.generate(8, (w) => DateTime(2000, 1, w), growable: false);

DateTime _seasonSortDate(Liturgy l) {
  final d = l.date;
  if (d != null) return d;
  final w = l.weekday ?? 0;
  return (w >= 0 && w <= 7) ? _weekdaySortDates[w] : DateTime(2000, 1, w);
}

bool _isContextSeason(Season s, DateTime? now) {
  if (!s.active) return false;
  if (now == null) return true;
  return isSeasonAnnounced(s, now) || seasonEndedBeforeToday(s, now);
}

bool _isListedSeason(Season s, DateTime? now) {
  if (!s.active) return false;
  if (now == null) return true;
  return !seasonEndedBeforeToday(s, now) && isSeasonAnnounced(s, now);
}

int _compareSeasonStart(Season a, Season b) =>
    (a.startsAt ?? DateTime(9999)).compareTo(b.startsAt ?? DateTime(9999));

/// Seasonal liturgies grouped by season, for active seasons only, seasons
/// sorted by start date.
Map<Season, List<Liturgy>> seasonalSchedule(
  Iterable<Season> seasons,
  Iterable<Liturgy> all, {
  Iterable<Season>? context,
  DateTime? now,
  ScheduleIndex? index,
}) {
  final ctx = (context ?? seasons).where((s) => _isContextSeason(s, now)).toList();
  final sorted = seasons.where((s) => _isListedSeason(s, now)).toList()..sort(_compareSeasonStart);
  if (sorted.isEmpty) return {};

  final idx = index ?? ScheduleIndex(liturgies: all, seasons: context ?? seasons);
  final ctxByKey = _groupActiveSeasonsByKey(ctx);
  final map = <Season, List<Liturgy>>{};
  for (final s in sorted) {
    final bucket = idx.seasonalByKey[s.key];
    if (bucket == null || bucket.all.isEmpty) continue;
    final keyed = <(Liturgy, DateTime, int)>[
      for (final l in bucket.all)
        if (_liturgyInSeasonIndexed(l, s, idx, ctxByKey)) (l, _seasonSortDate(l), l.startMinutes ?? 0),
    ];
    if (keyed.isEmpty) continue;
    keyed.sort((a, b) {
      final c = a.$2.compareTo(b.$2);
      if (c != 0) return c;
      final t = a.$3.compareTo(b.$3);
      return t != 0 ? t : a.$1.order.compareTo(b.$1.order);
    });
    map[s] = [for (final item in keyed) item.$1];
  }
  return map;
}
