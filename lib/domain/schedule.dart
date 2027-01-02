import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'models.dart';
import 'recurrence_schedule.dart';
import 'schedule_index.dart';
import 'season_schedule.dart';

export 'recurrence_schedule.dart';
export 'schedule_index.dart';
export 'season_mode.dart';
export 'season_schedule.dart';

class NextMassResult {
  /// Liturgy currently in progress (now within [start, end)): the first of
  /// [runningNow].
  final LiturgyOccurrence? happeningNow;

  /// EVERY counted service in progress at now, in start order (yesterday's
  /// overnight ones first), so services held at the same moment in other
  /// halls are not dropped (ADR-049 item 1). [happeningNow] is its first.
  final List<LiturgyOccurrence> runningNow;

  /// Next liturgy whose start is after now (today, else tomorrow, else the
  /// next day that has one within a week).
  final LiturgyOccurrence? next;

  /// Seasons that are overriding the regular schedule right now.
  final List<Season> activeSeasons;
  const NextMassResult({this.happeningNow, this.next, this.activeSeasons = const [], this.runningNow = const []});

  /// The other services running now in ANOTHER venue / hall than
  /// [happeningNow] (ADR-041 rule: both must name a place), for the
  /// «وفي نفس الوقت» line of the «يُقام الآن» box (ADR-049).
  List<Liturgy> alsoRunning([ProgramOptions? opts]) {
    final h = happeningNow;
    if (h == null) return const [];
    final key = _placeKey(h.liturgy, opts);
    if (key.isEmpty) return const [];
    return [
      for (final o in runningNow)
        if (o.liturgy.id != h.liturgy.id && _placeKey(o.liturgy, opts).isNotEmpty && _placeKey(o.liturgy, opts) != key)
          o.liturgy,
    ];
  }

  /// Is [o] already named in the «يُقام الآن» box: [happeningNow] itself, or
  /// one of its «وفي نفس الوقت» services ([alsoRunning])?
  bool shownInNowBox(LiturgyOccurrence o, [ProgramOptions? opts]) {
    final h = happeningNow;
    if (h == null) return false;
    bool same(LiturgyOccurrence a) => a.liturgy.id == o.liturgy.id && a.start.isAtSameMomentAs(o.start);
    if (same(h)) return true;
    final also = {for (final l in alsoRunning(opts)) l.id};
    return runningNow.any((a) => also.contains(a.liturgy.id) && same(a));
  }

  bool get isEmpty => happeningNow == null && next == null;

  static bool _listEq<T>(List<T> a, List<T> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NextMassResult &&
          other.happeningNow == happeningNow &&
          other.next == next &&
          _listEq(other.runningNow, runningNow) &&
          _listEq(other.activeSeasons, activeSeasons));

  @override
  int get hashCode => Object.hash(
        happeningNow,
        next,
        Object.hashAll(runningNow),
        Object.hashAll(activeSeasons),
      );
}

/// Effective liturgies for a Cairo day, sorted by start time then order.
///
/// Delegates to [occurrencesForDay] so the two can never disagree (e.g. on a
/// season that starts or ends mid-day, or an additive revival season).
List<Liturgy> effectiveLiturgiesForDay({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  Set<String>? types,
  DateTime? now,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) =>
    [
      for (final o in occurrencesForDay(
        liturgies: liturgies,
        seasons: seasons,
        day: day,
        dayOffset: 0,
        types: types,
        now: now,
        includeUnannounced: includeUnannounced,
        index: index,
      ))
        o.liturgy,
    ];

bool _overlapsOccurrence(LiturgyOccurrence a, LiturgyOccurrence b) =>
    a.start.isBefore(b.end) && b.start.isBefore(a.end);

bool _mayReplaceOccurrence(LiturgyOccurrence by, LiturgyOccurrence target) =>
    !by.liturgy.sample || target.liturgy.sample;

/// Result of resolving one day's occurrences alongside its carryover state
/// for reuse by the following Cairo calendar day.
class DayOccurrencesWithCarryover {
  final List<LiturgyOccurrence> occurrences;
  final int dayKey;
  final List<Season> activeSeasons;
  final List<LiturgyOccurrence> seasonal;

  const DayOccurrencesWithCarryover(this.occurrences, this.dayKey, this.activeSeasons, this.seasonal);
  DayOccurrencesWithCarryover get carryover => this;
}

typedef DaySeasonalCarryover = DayOccurrencesWithCarryover;

class _SeasonalCandidate {
  final LiturgyOccurrence occ;
  final List<Season> windows;
  const _SeasonalCandidate(this.occ, this.windows);
}

bool _sameSeasonList(List<Season> a, List<Season> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

MergedTimeIntervals _realCandidateIntervals(List<_SeasonalCandidate> candidates) {
  var anyReal = false;
  for (final c in candidates) {
    if (!c.occ.liturgy.sample) {
      anyReal = true;
      break;
    }
  }
  if (!anyReal) return MergedTimeIntervals.empty;
  return MergedTimeIntervals.fromOccurrences(
    [for (final c in candidates) if (!c.occ.liturgy.sample) c.occ],
  );
}

List<_SeasonalCandidate> _collectSeasonalCandidatesIndexed(
  ScheduleIndex index,
  List<Season> active,
  tz.TZDateTime dayStart,
  int dayOffset,
) {
  if (active.isEmpty) return const [];
  final activeByKey = <String, List<Season>>{};
  for (final s in active) {
    (activeByKey[s.key] ??= []).add(s);
  }
  final dayKey = tzDayKey(dayStart);
  final weekday = dayStart.weekday;
  final candidates = <_SeasonalCandidate>[];

  for (final MapEntry(key: key, value: keySeasons) in activeByKey.entries) {
    final bucket = index.seasonalByKey[key];
    if (bucket == null) continue;
    final dated = bucket.byDate[dayKey];
    final weekly = bucket.byWeekday[weekday];
    for (var pass = 0; pass < 2; pass++) {
      final list = pass == 0 ? dated : weekly;
      if (list == null || list.isEmpty) continue;
      for (final l in list) {
        final o = buildLiturgyOccurrence(l, dayStart, dayOffset);
        if (o == null) continue;
        final windows = <Season>[];
        for (final s in keySeasons) {
          if (isSeasonActiveAt(s, o.start) && !undatedSuppressedOnIndexed(s, l, index, dayStart)) {
            windows.add(s);
          }
        }
        if (windows.isNotEmpty) candidates.add(_SeasonalCandidate(o, windows));
      }
    }
  }
  return candidates;
}

bool _additiveSeasonSupersedesOccurrence(
  Season s,
  List<LiturgyOccurrence> services,
  LiturgyOccurrence o,
) =>
    switch (o.liturgy.type) {
      'mass' => isSeasonActiveAt(s, o.start) &&
          services.any((x) =>
              _mayReplaceOccurrence(x, o) &&
              (x.liturgy.replacesDay || (x.liturgy.type == 'mass' && _overlapsOccurrence(o, x)))),
      'vespers' || 'praise' => services.any((x) => _mayReplaceOccurrence(x, o) && _overlapsOccurrence(o, x)),
      _ => false,
    };

bool _isSupersededByAdditive(
  LiturgyOccurrence o,
  Map<Season, List<LiturgyOccurrence>> additive,
) {
  for (final MapEntry(key: s, value: services) in additive.entries) {
    if (_additiveSeasonSupersedesOccurrence(s, services, o)) return true;
  }
  return false;
}

bool _isBoundedSeason(Season s) => s.startsAt != null && s.endsAt != null;

/// Deterministic precedence comparator for overlapping replacing seasons:
/// 1. bounded [startsAt, endsAt) before unbounded,
/// 2. shorter duration first (both bounded),
/// 3. latest startsAt next (non-null before null),
/// 4. lexicographic key then id.
int _compareReplacingSeason(Season a, Season b) {
  final aBounded = _isBoundedSeason(a);
  final bBounded = _isBoundedSeason(b);
  if (aBounded != bBounded) return aBounded ? -1 : 1;
  if (aBounded) {
    final aDur = a.endsAt!.millisecondsSinceEpoch - a.startsAt!.millisecondsSinceEpoch;
    final bDur = b.endsAt!.millisecondsSinceEpoch - b.startsAt!.millisecondsSinceEpoch;
    final durCmp = aDur.compareTo(bDur);
    if (durCmp != 0) return durCmp;
  }
  final startCmp = _compareLatestStart(a.startsAt, b.startsAt);
  if (startCmp != 0) return startCmp;
  final keyCmp = a.key.compareTo(b.key);
  return keyCmp != 0 ? keyCmp : a.id.compareTo(b.id);
}

int _compareLatestStart(DateTime? a, DateTime? b) {
  if (a != null && b != null) return b.millisecondsSinceEpoch.compareTo(a.millisecondsSinceEpoch);
  if (a == null && b == null) return 0;
  return a != null ? -1 : 1;
}

Season? _winningReplacingSeasonAt(Iterable<Season> replacing, DateTime instant) {
  Season? best;
  for (final s in replacing) {
    if (!isSeasonActiveAt(s, instant)) continue;
    if (best == null || _compareReplacingSeason(s, best) < 0) best = s;
  }
  return best;
}

bool _prayerInSeasonWindow(Season s, Liturgy l, int m) {
  final start = s.startsAt, end = s.endsAt;
  if (l.date != null) {
    final c = CairoTime.calendarDate(l.date!);
    final t = CairoTime.at(c.year, c.month, c.day, m);
    return (start == null || !t.isBefore(start)) && (end == null || t.isBefore(end));
  }
  final w = l.weekday;
  if (w == null || w < 1 || w > 7) return false;
  if (start == null || end == null) return true;
  final f = CairoTime.calendarDate(start);
  final off = (w - f.weekday + 7) % 7;
  var t = CairoTime.at(f.year, f.month, f.day + off, m);
  if (t.isBefore(start)) t = CairoTime.at(f.year, f.month, f.day + off + 7, m);
  return t.isBefore(end);
}

bool isEffectiveSeasonPrayer(Season s, Liturgy l, {bool includeSample = false}) {
  final key = s.key.trim(), m = l.startMinutes;
  return key.isNotEmpty &&
      l.visible &&
      (includeSample || !l.sample) &&
      m != null &&
      (l.seasonKey ?? '').trim() == key &&
      _prayerInSeasonWindow(s, l, m);
}

int countEffectiveSeasonPrayers(Season s, Iterable<Liturgy> liturgies) =>
    liturgies.where((l) => isEffectiveSeasonPrayer(s, l)).length;

bool seasonHasVisibleWindowPrayer(Season s, ScheduleIndex index) =>
    index.seasonalByKey[s.key]?.all.any((l) => isEffectiveSeasonPrayer(s, l, includeSample: true)) ?? false;

Set<Season> _collectReplacingSeasonsForDay(
  List<Season> active,
  List<_SeasonalCandidate> candidates,
  tz.TZDateTime dayStart,
  ScheduleIndex index,
) {
  final replacing = <Season>{
    for (final s in active)
      if (s.replacesOn(dayStart) && _isBoundedSeason(s) && seasonHasVisibleWindowPrayer(s, index)) s,
  };
  for (final c in candidates) {
    if (!c.occ.liturgy.visible) continue;
    for (final s in c.windows) {
      if (s.replacesOn(dayStart)) replacing.add(s);
    }
  }
  return replacing;
}

Set<Season> _collectRealReplacingSeasonsForDay(
  List<_SeasonalCandidate> candidates,
  tz.TZDateTime dayStart,
) {
  final realReplacing = <Season>{};
  for (final c in candidates) {
    if (c.occ.liturgy.sample) continue;
    for (final s in c.windows) {
      if (s.replacesOn(dayStart)) realReplacing.add(s);
    }
  }
  return realReplacing;
}

List<_SeasonalCandidate> _filterCandidatesBySeasonPrecedence(
  List<_SeasonalCandidate> candidates,
  Set<Season> realReplacing,
) {
  if (candidates.isEmpty || realReplacing.isEmpty) return candidates;
  return [
    for (final c in candidates)
      if (_winningReplacingSeasonAt(realReplacing, c.occ.start) case final winner?)
        if (c.windows.contains(winner)) c else ...const []
      else
        c,
  ];
}

typedef _OvernightCarryover = ({List<LiturgyOccurrence> occurrences, List<_SeasonalCandidate> candidates});

_OvernightCarryover _collectOvernightCarryoverIndexed(
  ScheduleIndex index,
  Iterable<Season> seasons,
  tz.TZDateTime dayStart,
  int dayOffset, {
  DateTime? now,
  bool includeUnannounced = false,
  DaySeasonalCarryover? priorDayCarryover,
}) {
  final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
  final prevVisible = carryoverSeasonsForPriorDay(
    seasons,
    prevDay,
    now: now,
    includeUnannounced: includeUnannounced,
  );
  final prevActive = [
    for (final s in prevVisible)
      if (isSeasonActiveOnDay(s, prevDay)) s,
  ];
  if (prevActive.isEmpty) return const (occurrences: [], candidates: []);

  if (priorDayCarryover != null &&
      priorDayCarryover.dayKey == tzDayKey(prevDay) &&
      _sameSeasonList(prevActive, priorDayCarryover.activeSeasons)) {
    return (
      occurrences: [
        for (final o in priorDayCarryover.seasonal)
          if (o.end.isAfter(dayStart)) o,
      ],
      candidates: const [],
    );
  }

  final rawPrevCandidates = _collectSeasonalCandidatesIndexed(index, prevActive, prevDay, dayOffset - 1);
  if (rawPrevCandidates.isEmpty) return const (occurrences: [], candidates: []);
  final prevRealReplacing = _collectRealReplacingSeasonsForDay(rawPrevCandidates, prevDay);
  final prevCandidates = _filterCandidatesBySeasonPrecedence(rawPrevCandidates, prevRealReplacing);
  final prevRealIntervals = _realCandidateIntervals(prevCandidates);
  final kept = [
    for (final c in prevCandidates)
      if (c.occ.end.isAfter(dayStart) && !(c.occ.liturgy.sample && prevRealIntervals.overlapsOccurrence(c.occ))) c,
  ];
  return (occurrences: [for (final c in kept) c.occ], candidates: kept);
}

bool _isRegularSupersededIndexed(
  LiturgyOccurrence o,
  Set<Season> replacing,
  Map<Season, List<LiturgyOccurrence>> additive,
  MergedTimeIntervals realCarryoverIntervals,
  MergedTimeIntervals allCarryoverIntervals,
  bool hasRealRegularReplacesDay,
  bool hasAnyRegularReplacesDay,
) {
  if (replacing.isNotEmpty && replacing.any((s) => isSeasonActiveAt(s, o.start))) return true;
  if (additive.isNotEmpty && _isSupersededByAdditive(o, additive)) return true;
  final carryoverIntervals = o.liturgy.sample ? allCarryoverIntervals : realCarryoverIntervals;
  if (!carryoverIntervals.isEmpty && carryoverIntervals.overlapsOccurrence(o)) return true;
  if (o.liturgy.type == 'mass' && !o.liturgy.replacesDay) {
    if (hasRealRegularReplacesDay || (o.liturgy.sample && hasAnyRegularReplacesDay)) return true;
  }
  return false;
}

typedef _ResolvedDay = ({
  DayOccurrencesWithCarryover result,
  Set<Season> replacing,
  Map<Season, List<LiturgyOccurrence>> additive,
  List<_SeasonalCandidate> overnightCandidates,
});

_ResolvedDay _resolveDayOccurrences({
  required ScheduleIndex index,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  required int dayOffset,
  Set<String>? types,
  DateTime? now,
  bool includeUnannounced = false,
  DaySeasonalCarryover? priorDayCarryover,
}) {
  final dayStart = CairoTime.startOfDay(day);
  final active = [
    for (final s in visibleSeasonsFor(seasons, now: now, includeUnannounced: includeUnannounced))
      if (isSeasonActiveOnDay(s, dayStart)) s,
  ];
  final rawCandidates = _collectSeasonalCandidatesIndexed(index, active, dayStart, dayOffset);
  final overnight = _collectOvernightCarryoverIndexed(
    index,
    seasons,
    dayStart,
    dayOffset,
    now: now,
    includeUnannounced: includeUnannounced,
    priorDayCarryover: priorDayCarryover,
  );

  final replacing = _collectReplacingSeasonsForDay(active, rawCandidates, dayStart, index);
  final realReplacing = _collectRealReplacingSeasonsForDay(rawCandidates, dayStart);
  final candidates = _filterCandidatesBySeasonPrecedence(rawCandidates, realReplacing);
  final seasonal = <LiturgyOccurrence>[];
  final additive = <Season, List<LiturgyOccurrence>>{};
  if (candidates.isNotEmpty) {
    final realIntervals = _realCandidateIntervals(candidates);
    for (final c in candidates) {
      final o = c.occ;
      final hidden = o.liturgy.sample && realIntervals.overlapsOccurrence(o);
      if (!hidden) seasonal.add(o);
      for (final s in c.windows) {
        if (!s.replacesOn(dayStart) && !hidden) {
          (additive[s] ??= []).add(o);
        }
      }
    }
  }

  final (realCarryoverIntervals, allCarryoverIntervals) = _carryoverIntervalSets(overnight.occurrences);
  final replacesFlags = index.regularReplacesDayFlagsOn(dayStart);
  final hasRealRegularReplacesDay = (replacesFlags & 2) != 0;
  final hasAnyRegularReplacesDay = (replacesFlags & 1) != 0;

  final result = <LiturgyOccurrence>[
    for (final o in seasonal)
      if (types == null || types.contains(o.liturgy.type)) o,
    for (final l in index.regularLiturgiesOn(dayStart))
      if (types == null || types.contains(l.type))
        if (buildLiturgyOccurrence(l, dayStart, dayOffset) case final o?)
          if (!_isRegularSupersededIndexed(
            o,
            replacing,
            additive,
            realCarryoverIntervals,
            allCarryoverIntervals,
            hasRealRegularReplacesDay,
            hasAnyRegularReplacesDay,
          ))
            o,
  ];
  result.sort(compareOccurrences);
  return (
    result: DayOccurrencesWithCarryover(result, tzDayKey(dayStart), active, seasonal),
    replacing: replacing,
    additive: additive,
    overnightCandidates: overnight.candidates,
  );
}

(MergedTimeIntervals, MergedTimeIntervals) _carryoverIntervalSets(List<LiturgyOccurrence> overnightCarryover) {
  if (overnightCarryover.isEmpty) return (MergedTimeIntervals.empty, MergedTimeIntervals.empty);
  final hasSample = overnightCarryover.any((x) => x.liturgy.sample);
  final realIntervals = MergedTimeIntervals.fromOccurrences(
    [for (final x in overnightCarryover) if (!x.liturgy.sample) x],
  );
  final allIntervals = hasSample ? MergedTimeIntervals.fromOccurrences(overnightCarryover) : realIntervals;
  return (realIntervals, allIntervals);
}

/// Resolves one Cairo day using [index] and returns both the concrete
/// occurrences and the day's [DaySeasonalCarryover] for consecutive-day reuse.
DayOccurrencesWithCarryover occurrencesForDayWithCarryover({
  required ScheduleIndex index,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  required int dayOffset,
  Set<String>? types,
  DateTime? now,
  bool includeUnannounced = false,
  DaySeasonalCarryover? priorDayCarryover,
}) =>
    _resolveDayOccurrences(
      index: index,
      seasons: seasons,
      day: day,
      dayOffset: dayOffset,
      types: types,
      now: now,
      includeUnannounced: includeUnannounced,
      priorDayCarryover: priorDayCarryover,
    ).result;

/// Concrete occurrences for a Cairo day, honouring each season's exact time
/// window: a seasonal service counts only if it starts inside its season's
/// [startsAt, endsAt).
///
/// Sorted by start time, then real before sample, then order.
List<LiturgyOccurrence> occurrencesForDay({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  required int dayOffset,
  Set<String>? types,
  DateTime? now,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) {
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasons);
  return occurrencesForDayWithCarryover(
    index: idx,
    seasons: seasons,
    day: day,
    dayOffset: dayOffset,
    types: types,
    now: now,
    includeUnannounced: includeUnannounced,
  ).occurrences;
}

/// Sweeps [dayCount] consecutive Cairo days starting from [startDay] (with
/// `dayOffset` starting at [startOffset]), reusing one [ScheduleIndex] and
/// carrying forward prior-day seasonal occurrences.
List<LiturgyOccurrence> occurrencesForDayRange({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required tz.TZDateTime startDay,
  required int dayCount,
  int startOffset = 0,
  Set<String>? types,
  DateTime? now,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) {
  if (dayCount <= 0) return const [];
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasons);
  final out = <LiturgyOccurrence>[];
  DaySeasonalCarryover? prevCarryover;
  for (var i = 0; i < dayCount; i++) {
    final day = CairoTime.at(startDay.year, startDay.month, startDay.day + i);
    final resolved = occurrencesForDayWithCarryover(
      index: idx,
      seasons: seasons,
      day: day,
      dayOffset: startOffset + i,
      types: types,
      now: now,
      includeUnannounced: includeUnannounced,
      priorDayCarryover: prevCarryover,
    );
    out.addAll(resolved.occurrences);
    prevCarryover = resolved.carryover;
  }
  return out;
}

/// Start time, then a real service before a sample (ADR-050, P3 B2), then
/// the admin's order.
int compareOccurrences(LiturgyOccurrence a, LiturgyOccurrence b) {
  final c = a.start.compareTo(b.start);
  if (c != 0) return c;
  final s = (a.liturgy.sample ? 1 : 0).compareTo(b.liturgy.sample ? 1 : 0);
  return s != 0 ? s : a.liturgy.order.compareTo(b.liturgy.order);
}

/// Derives the regular services superseded on [dayStart] directly from a
/// previously resolved [occurrences] list for that day, avoiding a redundant
/// [occurrencesForDay] evaluation.
List<Liturgy> regularSupersededFromOccurrences(
  ScheduleIndex index,
  tz.TZDateTime dayStart,
  Iterable<LiturgyOccurrence> occurrences,
) {
  final kept = {for (final o in occurrences) o.liturgy.id};
  return [
    for (final l in index.regularLiturgiesOn(dayStart))
      if (l.startMinutes != null && !kept.contains(l.id)) l,
  ];
}

/// The regular (non-seasonal) services that [occurrencesForDay] leaves out
/// on the Cairo day of [day] because a season supersedes them.
List<Liturgy> regularSupersededOn({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  DateTime? now,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) {
  final dayStart = CairoTime.startOfDay(day);
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasons);
  final occ = occurrencesForDay(
    liturgies: liturgies,
    seasons: seasons,
    day: dayStart,
    dayOffset: 0,
    now: now,
    includeUnannounced: includeUnannounced,
    index: idx,
  );
  return regularSupersededFromOccurrences(idx, dayStart, occ);
}

List<(tz.TZDateTime, int)> _collectSupersedingCheckDays(
  List<Season> seasonList,
  ScheduleIndex idx,
  tz.TZDateTime today,
) {
  final checkedDayKeys = <int>{};
  final checkDays = <(tz.TZDateTime, int)>[];

  void addDay(tz.TZDateTime day, int offset) {
    if (checkedDayKeys.add(tzDayKey(day))) checkDays.add((day, offset));
  }

  for (var i = 0; i < 7; i++) {
    addDay(CairoTime.at(today.year, today.month, today.day + i), i);
  }
  for (final s in seasonList) {
    final start = s.startsAt;
    if (start != null && start.isBefore(today)) {
      final startCal = CairoTime.calendarDate(start);
      final startDay = CairoTime.at(startCal.year, startCal.month, startCal.day);
      final diff = DateTime.utc(today.year, today.month, today.day)
          .difference(DateTime.utc(startDay.year, startDay.month, startDay.day))
          .inDays;
      final backDays = diff > 6 ? 6 : diff;
      for (var k = 1; k <= backDays; k++) {
        addDay(CairoTime.at(today.year, today.month, today.day - k), -k);
      }
    }
    final bucket = idx.seasonalByKey[s.key];
    if (bucket == null) continue;
    for (final l in bucket.all) {
      if (l.date == null || !l.visible || (l.sample && idx.seasonHasRealServicesFor(s))) {
        continue;
      }
      final cal = CairoTime.calendarDate(l.date!);
      final day = CairoTime.at(cal.year, cal.month, cal.day);
      if (day.isBefore(today)) continue;
      final offset = DateTime.utc(day.year, day.month, day.day)
          .difference(DateTime.utc(today.year, today.month, today.day))
          .inDays;
      addDay(day, offset);
      addDay(CairoTime.at(cal.year, cal.month, cal.day + 1), offset + 1);
    }
  }
  return checkDays;
}

void _attributeSupersedingSeasons(
  _ResolvedDay resolved,
  LiturgyOccurrence regularOcc,
  Set<Season> out,
) {
  for (final s in resolved.replacing) {
    if (isSeasonActiveAt(s, regularOcc.start)) out.add(s);
  }
  for (final MapEntry(key: s, value: services) in resolved.additive.entries) {
    if (_additiveSeasonSupersedesOccurrence(s, services, regularOcc)) out.add(s);
  }
  for (final c in resolved.overnightCandidates) {
    final x = c.occ;
    if (x.start.millisecondsSinceEpoch < x.end.millisecondsSinceEpoch &&
        _mayReplaceOccurrence(x, regularOcc) &&
        _overlapsOccurrence(regularOcc, x)) {
      out.addAll(c.windows);
    }
  }
}

/// Returns the subset of [seasons] that supersede at least one regular weekly
/// or dated service in the merged schedule across the upcoming 7-day cycle
/// from [now], any recently started days of an active season in the current
/// week, or any upcoming dated seasonal service days inside [seasons]' windows.
Set<Season> seasonsSupersedingRegularOccurrences({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required DateTime now,
  ScheduleIndex? index,
}) {
  final seasonList = seasons.toList();
  if (seasonList.isEmpty) return const {};
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasonList);
  final checkDays = _collectSupersedingCheckDays(
    seasonList,
    idx,
    CairoTime.startOfDay(CairoTime.fromInstant(now)),
  );
  final superseding = <Season>{};
  for (final (day, offset) in checkDays) {
    final base = occurrencesForDay(
      liturgies: liturgies,
      seasons: const [],
      day: day,
      dayOffset: offset,
      now: now,
      index: idx,
    );
    if (base.isEmpty) continue;
    final resolved = _resolveDayOccurrences(
      index: idx,
      seasons: seasonList,
      day: day,
      dayOffset: offset,
      now: now,
    );
    final kept = <String>{for (final o in resolved.result.occurrences) o.liturgy.id};
    for (final o in base) {
      if (o.liturgy.seasonKey == null && !kept.contains(o.liturgy.id)) {
        _attributeSupersedingSeasons(resolved, o, superseding);
      }
    }
  }
  return superseding;
}

/// Whether [seasons] supersede at least one regular weekly or dated service
/// across the upcoming 7-day cycle from [now], any recently started days of an
/// active season in the current week, or any upcoming dated seasonal service
/// days inside [seasons]' windows.
bool seasonsSupersedeRegularOccurrences({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required DateTime now,
  ScheduleIndex? index,
}) =>
    seasonsSupersedingRegularOccurrences(
      liturgies: liturgies,
      seasons: seasons,
      now: now,
      index: index,
    ).isNotEmpty;

List<Season>? _resolveActiveMatchingSeasons(
  Liturgy replacing,
  Iterable<Liturgy> all,
  Iterable<Season> seasons,
  tz.TZDateTime? dayStart,
  int weekday,
) {
  if (replacing.seasonKey == null) return const [];
  final matching = seasons.where((s) => s.key == replacing.seasonKey && s.active).toList();
  if (matching.isEmpty) return null;

  if (dayStart != null) {
    final repStart = replacing.startMinutes != null
        ? CairoTime.at(dayStart.year, dayStart.month, dayStart.day, replacing.startMinutes!)
        : dayStart;
    final active = [
      for (final s in matching)
        if (isSeasonActiveOnDay(s, dayStart) &&
            (replacing.startMinutes == null || isSeasonActiveAt(s, repStart)) &&
            !undatedSuppressedOn(s, replacing, all, dayStart))
          s,
    ];
    return active.isEmpty ? null : active;
  }

  final active = [
    for (final s in matching)
      if (s.startsAt == null ||
          s.endsAt == null ||
          _seasonCoversWeekdayTimes(s, weekday, replacing.startMinutes, replacing.startMinutes))
        s,
  ];
  return active.isEmpty ? null : active;
}

bool _isEligibleRegularMassForHide(Liturgy l, Liturgy replacing) {
  if (l.id == replacing.id || !l.visible || l.replacesDay) return false;
  if (l.seasonKey != null || l.type != 'mass' || l.startMinutes == null) return false;
  return !replacing.sample || l.sample;
}

bool _matchesHiddenCandidate(
  Liturgy l,
  Liturgy replacing,
  tz.TZDateTime? dayStart,
  int weekday,
  List<Season> activeMatchingSeasons,
) {
  if (!_isEligibleRegularMassForHide(l, replacing)) return false;

  if (dayStart != null) {
    if (!matchesLiturgyDay(l, dayStart)) return false;
    if (replacing.seasonKey == null) return true;
    final candStart = CairoTime.at(dayStart.year, dayStart.month, dayStart.day, l.startMinutes!);
    return activeMatchingSeasons.any((s) => isSeasonActiveAt(s, candStart));
  }

  final lWeekday = l.date != null ? CairoTime.calendarDate(l.date!).weekday : l.weekday;
  if (lWeekday != weekday) return false;
  if (replacing.seasonKey == null) return true;
  return activeMatchingSeasons.any(
    (s) => _seasonCoversWeekdayTimes(s, weekday, replacing.startMinutes, l.startMinutes!),
  );
}

/// The regular masses that [replacing] hides when [Liturgy.replacesDay] is
/// true (the admin preview for «يحل محل قداسات اليوم المعتادة», ADR-050).
List<Liturgy> liturgiesHiddenBy(
  Liturgy replacing,
  Iterable<Liturgy> all, {
  Iterable<Season> seasons = const [],
}) {
  if (!replacing.visible || !replacing.replacesDay || replacing.startMinutes == null) return const [];
  if (replacing.seasonKey == null && replacing.type != 'mass') return const [];

  final date = replacing.date != null ? CairoTime.calendarDate(replacing.date!) : null;
  final weekday = date != null ? date.weekday : replacing.weekday;
  if (weekday == null) return const [];

  final dayStart = date != null ? CairoTime.at(date.year, date.month, date.day) : null;
  final activeMatchingSeasons = _resolveActiveMatchingSeasons(replacing, all, seasons, dayStart, weekday);
  if (activeMatchingSeasons == null) return const [];

  final matches = [
    for (final l in all)
      if (_matchesHiddenCandidate(l, replacing, dayStart, weekday, activeMatchingSeasons)) l,
  ];
  matches.sort((a, b) {
    final c = (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0);
    if (c != 0) return c;
    final s = (a.sample ? 1 : 0).compareTo(b.sample ? 1 : 0);
    return s != 0 ? s : a.order.compareTo(b.order);
  });
  return matches;
}

bool _seasonCoversWeekdayTimes(Season s, int weekday, int? minA, int? minB) {
  if (!s.active) return false;
  if (s.startsAt == null || s.endsAt == null) return true;
  final startCal = CairoTime.calendarDate(s.startsAt!);
  final endCal = CairoTime.calendarDate(s.endsAt!);
  final startUtc = DateTime.utc(startCal.year, startCal.month, startCal.day);
  final endUtc = DateTime.utc(endCal.year, endCal.month, endCal.day);
  final offset = (weekday - startUtc.weekday + 7) % 7;
  final first = startUtc.add(Duration(days: offset));
  if (first.isAfter(endUtc)) return false;

  bool coversAt(DateTime cal, int? m) {
    final day = CairoTime.at(cal.year, cal.month, cal.day);
    return m == null ? isSeasonActiveOnDay(s, day) : isSeasonActiveAt(s, CairoTime.at(cal.year, cal.month, cal.day, m));
  }

  bool both(DateTime cal) => coversAt(cal, minA) && coversAt(cal, minB);
  if (both(first)) return true;
  final second = first.add(const Duration(days: 7));
  if (!second.isAfter(endUtc) && both(second)) return true;
  final totalWeeks = endUtc.difference(first).inDays ~/ 7;
  if (totalWeeks >= 2 && both(first.add(Duration(days: totalWeeks * 7)))) return true;
  return false;
}

/// Next-mass smart card logic (see SPEC "Business rules").
NextMassResult computeNextMass({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required DateTime now,
  Set<String> types = const {'mass'},
  int lookAheadDays = 7,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) {
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasons);
  final cairoNow = CairoTime.fromInstant(now);
  final today = CairoTime.startOfDay(cairoNow);
  final visibleSeasons = visibleSeasonsWithImminent(
    seasons,
    now: now,
    imminentDays: 1,
    includeUnannounced: includeUnannounced,
  );
  final running = <LiturgyOccurrence>[];
  LiturgyOccurrence? next;

  final yesterday = CairoTime.at(today.year, today.month, today.day - 1);
  final yesterdaySeasons = carryoverSeasonsForPriorDay(
    seasons,
    yesterday,
    now: now,
    includeUnannounced: includeUnannounced,
  );

  DaySeasonalCarryover? prevCarryover;
  for (var offset = -1; offset <= lookAheadDays && next == null; offset++) {
    final d = offset < 0 ? yesterday : CairoTime.at(today.year, today.month, today.day + offset);
    final sList = offset < 0 ? yesterdaySeasons : visibleSeasons;
    final resolved = occurrencesForDayWithCarryover(
      index: idx,
      seasons: sList,
      day: d,
      dayOffset: offset,
      now: null,
      includeUnannounced: true,
      priorDayCarryover: prevCarryover,
    );
    prevCarryover = resolved.carryover;
    for (final o in resolved.occurrences) {
      final isCounted = types.contains(o.liturgy.type) ||
          (o.liturgy.seasonKey != null &&
              sList.any((s) => s.key == o.liturgy.seasonKey && isSeasonActiveAt(s, o.start)));
      if (!isCounted) continue;
      if (offset <= 0 && o.isHappeningAt(cairoNow)) {
        running.add(o);
        continue;
      }
      if (offset >= 0 && o.start.isAfter(cairoNow)) {
        next = o;
        break;
      }
    }
  }
  return NextMassResult(
    happeningNow: running.isEmpty ? null : running.first,
    runningNow: List.unmodifiable(running),
    next: next,
    activeSeasons: activeSeasonsAt(visibleSeasons, cairoNow),
  );
}

/// Canonical venue/place comparison key for parallel-service matching.
String liturgyPlaceKey(Liturgy l, ProgramOptions? opts) => _placeKey(l, opts);

String _placeKey(Liturgy l, ProgramOptions? opts) {
  final v = l.program.venue;
  if (v.isNotEmpty) {
    final name = opts?.venue(v)?.labelAr.trim() ?? '';
    return name.isNotEmpty ? 'n:$name' : 'v:$v';
  }
  if (l.placeAr.trim().isNotEmpty) return 'n:${l.placeAr.trim()}';
  return l.placeEn.trim().isEmpty ? '' : 'e:${l.placeEn.trim().toLowerCase()}';
}

int _endMinutes(Liturgy l) {
  final s = l.startMinutes!;
  final e = l.endMinutes;
  if (e == null) return s + 1;
  return e <= s ? e + 24 * 60 : e;
}

class _ParallelSlot {
  final Liturgy liturgy;
  final bool isDated;
  final int dayNum;
  final String placeKey;
  final int startMinutes;
  final int endMinutes;
  final DateTime? startInstant;
  final DateTime? endInstant;
  final tz.TZDateTime? nextDayMidnight;

  const _ParallelSlot({
    required this.liturgy,
    required this.isDated,
    required this.dayNum,
    required this.placeKey,
    required this.startMinutes,
    required this.endMinutes,
    this.startInstant,
    this.endInstant,
    this.nextDayMidnight,
  });
}

/// Services of [list] held at the same time in ANOTHER venue / hall.
Map<String, List<Liturgy>> parallelServices(Iterable<Liturgy> list, [ProgramOptions? opts]) =>
    _parallelServicesMatching(list, opts, null);

/// Services held at the same time in another hall across the seasons of
/// [grouped] (ADR-142). Services of one season always pair; services of two
/// seasons pair only while those seasons' windows overlap, so two disjoint
/// seasons (Great Lent, Apostles' Fast) never cross-pair their undated weekly
/// services.
Map<String, List<Liturgy>> parallelSeasonalServices(Map<Season, List<Liturgy>> grouped, [ProgramOptions? opts]) {
  if (grouped.isEmpty) return {};
  final uniqueSeasons = grouped.keys.toList(growable: false);
  final seasonCount = uniqueSeasons.length;
  final seasonIndexOf = Map<Season, int>.identity();
  for (var i = 0; i < seasonCount; i++) {
    seasonIndexOf[uniqueSeasons[i]] = i;
  }

  // Precompute symmetric season-overlap adjacency matrix once.
  final overlapMatrix = List<bool>.filled(seasonCount * seasonCount, false);
  for (var i = 0; i < seasonCount; i++) {
    overlapMatrix[i * seasonCount + i] = true;
    for (var j = i + 1; j < seasonCount; j++) {
      final overlaps = _seasonsOverlap(uniqueSeasons[i], uniqueSeasons[j]);
      overlapMatrix[i * seasonCount + j] = overlaps;
      overlapMatrix[j * seasonCount + i] = overlaps;
    }
  }

  final seasonIdsOf = <Liturgy, List<int>>{};
  for (final MapEntry(key: season, value: services) in grouped.entries) {
    final sIdx = seasonIndexOf[season]!;
    for (final l in services) {
      (seasonIdsOf[l] ??= []).add(sIdx);
    }
  }

  bool mayPair(Liturgy a, Liturgy b) {
    final aIds = seasonIdsOf[a];
    final bIds = seasonIdsOf[b];
    if (aIds == null || bIds == null) return false;
    if (aIds.length == 1 && bIds.length == 1) {
      return overlapMatrix[aIds[0] * seasonCount + bIds[0]];
    }
    for (final u in aIds) {
      final row = u * seasonCount;
      for (final v in bIds) {
        if (overlapMatrix[row + v]) return true;
      }
    }
    return false;
  }

  return _parallelServicesMatching(seasonIdsOf.keys, opts, mayPair);
}

/// Do the effective windows of [a] and [b] overlap? Missing bounds are
/// open-ended and [Season.endsAt] is exclusive, so touching windows do not.
bool _seasonsOverlap(Season a, Season b) {
  final aStart = a.startsAt;
  final aEnd = a.endsAt;
  final bStart = b.startsAt;
  final bEnd = b.endsAt;
  if (aStart != null && bEnd != null && !aStart.isBefore(bEnd)) return false;
  if (bStart != null && aEnd != null && !bStart.isBefore(aEnd)) return false;
  return true;
}

Map<String, List<Liturgy>> _parallelServicesMatching(
  Iterable<Liturgy> list,
  ProgramOptions? opts,
  bool Function(Liturgy a, Liturgy b)? mayPair,
) {
  final datedBuckets = <int, List<_ParallelSlot>>{};
  final weeklyBuckets = List<List<_ParallelSlot>>.generate(8, (_) => <_ParallelSlot>[]);

  for (final l in list) {
    final sMin = l.startMinutes;
    if (sMin == null) continue;
    final pk = _placeKey(l, opts);
    if (pk.isEmpty) continue;
    final eMin = _endMinutes(l);
    final d = l.date;
    if (d != null) {
      final c = CairoTime.calendarDate(d);
      final dayNum = DateTime.utc(c.year, c.month, c.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      final slot = _ParallelSlot(
        liturgy: l,
        isDated: true,
        dayNum: dayNum,
        placeKey: pk,
        startMinutes: sMin,
        endMinutes: eMin,
        startInstant: CairoTime.at(c.year, c.month, c.day, sMin),
        endInstant: CairoTime.at(c.year, c.month, c.day, eMin),
        nextDayMidnight: CairoTime.at(c.year, c.month, c.day + 1),
      );
      (datedBuckets[dayNum] ??= []).add(slot);
    } else if (l.weekday case final w? when w >= 1 && w <= 7) {
      weeklyBuckets[w].add(_ParallelSlot(
        liturgy: l,
        isDated: false,
        dayNum: w,
        placeKey: pk,
        startMinutes: sMin,
        endMinutes: eMin,
      ));
    }
  }

  final found = <String, List<(Liturgy, int)>>{};

  void record(_ParallelSlot a, _ParallelSlot b, int shift) {
    (found[a.liturgy.id] ??= []).add((b.liturgy, b.startMinutes + shift * 24 * 60));
    (found[b.liturgy.id] ??= []).add((a.liturgy, a.startMinutes - shift * 24 * 60));
  }

  // Dated buckets: shift == 0 and shift == +1 (shift == -1 is symmetric).
  for (final MapEntry(key: dayNum, value: bucket) in datedBuckets.entries) {
    for (var i = 0; i < bucket.length; i++) {
      final a = bucket[i];
      for (var j = i + 1; j < bucket.length; j++) {
        final b = bucket[j];
        if (a.placeKey == b.placeKey) continue;
        if (mayPair != null && !mayPair(a.liturgy, b.liturgy)) continue;
        if (a.startInstant!.isBefore(b.endInstant!) && b.startInstant!.isBefore(a.endInstant!)) {
          record(a, b, 0);
        }
      }
    }
    final nextBucket = datedBuckets[dayNum + 1];
    if (nextBucket != null) {
      for (final a in bucket) {
        if (!a.endInstant!.isAfter(a.nextDayMidnight!)) continue;
        for (final b in nextBucket) {
          if (a.placeKey == b.placeKey) continue;
          if (mayPair != null && !mayPair(a.liturgy, b.liturgy)) continue;
          if (a.startInstant!.isBefore(b.endInstant!) && b.startInstant!.isBefore(a.endInstant!)) {
            record(a, b, 1);
          }
        }
      }
    }
  }

  // Weekly buckets: shift == 0 and shift == +1 (wrapping Sun 7 -> Mon 1).
  for (var w = 1; w <= 7; w++) {
    final bucket = weeklyBuckets[w];
    if (bucket.isEmpty) continue;
    for (var i = 0; i < bucket.length; i++) {
      final a = bucket[i];
      for (var j = i + 1; j < bucket.length; j++) {
        final b = bucket[j];
        if (a.placeKey == b.placeKey) continue;
        if (mayPair != null && !mayPair(a.liturgy, b.liturgy)) continue;
        if (a.startMinutes < b.endMinutes && b.startMinutes < a.endMinutes) {
          record(a, b, 0);
        }
      }
    }
    final nextBucket = weeklyBuckets[(w % 7) + 1];
    if (nextBucket.isNotEmpty) {
      for (final a in bucket) {
        if (a.endMinutes <= 24 * 60) continue;
        for (final b in nextBucket) {
          if (a.placeKey == b.placeKey) continue;
          if (mayPair != null && !mayPair(a.liturgy, b.liturgy)) continue;
          final bStart = b.startMinutes + 24 * 60;
          final bEnd = b.endMinutes + 24 * 60;
          if (a.startMinutes < bEnd && bStart < a.endMinutes) {
            record(a, b, 1);
          }
        }
      }
    }
  }

  return {
    for (final MapEntry(:key, :value) in found.entries)
      key: [for (final (l, _) in value..sort((x, y) => x.$2.compareTo(y.$2))) l],
  };
}

/// The occurrences of the Cairo day of [day] together with those of the day
/// before and the day after ([occurrencesForDay] each, with their own
/// season windows), so services overlapping across midnight compare.
List<LiturgyOccurrence> occurrencesAround({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  required int dayOffset,
  DateTime? now,
  bool includeUnannounced = false,
  ScheduleIndex? index,
}) {
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasons);
  final d = CairoTime.fromInstant(day);
  final out = <LiturgyOccurrence>[];
  DaySeasonalCarryover? prevCarryover;
  for (final k in const [-1, 0, 1]) {
    final dayK = CairoTime.at(d.year, d.month, d.day + k);
    final resolved = occurrencesForDayWithCarryover(
      index: idx,
      seasons: k < 0
          ? carryoverSeasonsForPriorDay(seasons, dayK, now: now, includeUnannounced: includeUnannounced)
          : seasons,
      day: dayK,
      dayOffset: dayOffset + k,
      now: k < 0 ? null : now,
      includeUnannounced: k < 0 ? true : includeUnannounced,
      priorDayCarryover: prevCarryover,
    );
    out.addAll(resolved.occurrences);
    prevCarryover = resolved.carryover;
  }
  return out;
}

/// The services held at the same time as [target] in ANOTHER venue / hall,
/// among [sameDay] = that day's real occurrences.
List<Liturgy> parallelOccurrences(LiturgyOccurrence target, Iterable<LiturgyOccurrence> sameDay,
        [ProgramOptions? opts]) =>
    [for (final o in parallelOccurrencesOf(target, sameDay, opts)) o.liturgy];

/// [parallelOccurrences] with each service's own occurrence.
List<LiturgyOccurrence> parallelOccurrencesOf(LiturgyOccurrence target, Iterable<LiturgyOccurrence> sameDay,
    [ProgramOptions? opts]) {
  final key = _placeKey(target.liturgy, opts);
  if (key.isEmpty) return const [];
  final tEnd = target.liturgy.endMinutes == null ? target.start.add(const Duration(minutes: 1)) : target.end;
  return [
    for (final o in sameDay)
      if (o.liturgy.id != target.liturgy.id &&
          _placeKey(o.liturgy, opts).isNotEmpty &&
          _placeKey(o.liturgy, opts) != key &&
          o.start.isBefore(tEnd) &&
          target.start.isBefore(o.liturgy.endMinutes == null ? o.start.add(const Duration(minutes: 1)) : o.end))
        o,
  ]..sort((a, b) => a.start.compareTo(b.start));
}
