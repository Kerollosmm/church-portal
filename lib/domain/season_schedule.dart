import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'models.dart';
import 'recurrence_schedule.dart';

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

bool _hasVisibleWeekdayInWindow(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  bool crossCheck,
) {
  final first = CairoTime.calendarDate(s.startsAt!);
  final last = CairoTime.calendarDate(s.endsAt!);
  final lastDay = CairoTime.at(last.year, last.month, last.day);
  var day = CairoTime.at(first.year, first.month, first.day);
  var sawWeekday = false;

  for (var i = 0; i < 400 && !day.isAfter(lastDay); i++) {
    if (_isActiveOnWeekdayDay(l, s, day)) {
      sawWeekday = true;
      if (_isDayVisibleForUndatedSample(l, s, all, seasons, day, crossCheck)) return true;
    }
    day = CairoTime.at(day.year, day.month, day.day + 1);
  }
  if (!day.isAfter(lastDay)) return true;
  return !sawWeekday;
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
}) {
  if (!_canHaveSampleExceptions(l, s)) return const [];
  final visibleSeasons = visibleSeasonsFor(seasons, now: from, includeUnannounced: includeUnannounced).toList();
  if (!_crossSeasonCheck(l, s, all, visibleSeasons)) return const [];

  final last = CairoTime.calendarDate(s.endsAt!);
  final lastDay = CairoTime.at(last.year, last.month, last.day);
  var day = _initialExceptionScanDay(s, from);

  final out = <SeasonListException>[];
  for (var i = 0; i < 400 && !day.isAfter(lastDay); i++) {
    final by = _exceptionOnDay(l, s, all, visibleSeasons, day);
    if (by != null) out.add(SeasonListException(DateTime(day.year, day.month, day.day), by));
    day = CairoTime.at(day.year, day.month, day.day + 1);
  }
  return out;
}

Liturgy? _exceptionOnDay(
  Liturgy l,
  Season s,
  Iterable<Liturgy> all,
  List<Season> visibleSeasons,
  tz.TZDateTime day,
) {
  if (day.weekday != l.weekday) return null;
  final o = buildLiturgyOccurrence(l, day, 0);
  if (o == null || !isSeasonActiveAt(s, o.start) || undatedSuppressedOn(s, l, all, day)) return null;
  return otherSeasonServiceHiding(l, s, all, visibleSeasons, day);
}

/// Has [s] ended before the Cairo day of [now] began? Such a season is no
/// longer listed on /mass-schedule or in the assistant prompt (ADR-054). A
/// season ending later today stays listed until midnight.
bool seasonEndedBeforeToday(Season s, DateTime now) {
  final end = s.endsAt;
  if (end == null) return false;
  return !end.isAfter(CairoTime.startOfDay(CairoTime.fromInstant(now)));
}

int _compareSeasonLiturgies(Liturgy a, Liturgy b) {
  final da = a.date ?? DateTime(2000, 1, a.weekday ?? 0);
  final db = b.date ?? DateTime(2000, 1, b.weekday ?? 0);
  final c = da.compareTo(db);
  if (c != 0) return c;
  final t = (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0);
  return t != 0 ? t : a.order.compareTo(b.order);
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
}) {
  final ctx = (context ?? seasons).where((s) => _isContextSeason(s, now)).toList();
  final sorted = seasons.where((s) => _isListedSeason(s, now)).toList()..sort(_compareSeasonStart);
  final map = <Season, List<Liturgy>>{};
  for (final s in sorted) {
    final ls = all.where((l) => liturgyInSeason(l, s, all, ctx)).toList()..sort(_compareSeasonLiturgies);
    if (ls.isNotEmpty) map[s] = ls;
  }
  return map;
}
