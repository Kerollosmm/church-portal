import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'models.dart';
import 'schedule.dart';

/// A stable identity for one concrete occurrence: the map key a snapshot uses
/// to attach its parallel halls (`liturgyId@startEpochMs`).
String occurrenceSnapshotKey(LiturgyOccurrence o) => '${o.liturgy.id}@${o.start.millisecondsSinceEpoch}';

/// The inputs every schedule resolver shares (ADR-142): the services to show,
/// the seasons in force for the preview, the programme options and whether an
/// unannounced season is allowed to appear.
class ScheduleSource {
  final Iterable<Liturgy> liturgies;
  final Iterable<Season> seasons;
  final ProgramOptions opts;
  final bool includeUnannounced;

  const ScheduleSource({
    required this.liturgies,
    required this.seasons,
    this.opts = const ProgramOptions(),
    this.includeUnannounced = false,
  });
}

/// The next-mass card as pure data: [result] plus the parallel halls,
/// already split by their relation to [NextMassResult.next]'s start (ADR-142).
class NextMassPresentation {
  final NextMassResult result;

  /// Other halls running at this moment ([NextMassResult.alsoRunning]).
  final List<Liturgy> nowParallel;

  /// Halls running at the same time as [NextMassResult.next], or already
  /// running when it starts.
  final List<Liturgy> nextParallelSameTime;

  /// Services starting later while [NextMassResult.next] still runs.
  final List<LiturgyOccurrence> nextParallelThen;

  const NextMassPresentation({
    required this.result,
    this.nowParallel = const [],
    this.nextParallelSameTime = const [],
    this.nextParallelThen = const [],
  });
}

/// The single next-mass resolver shared by the public card and the admin
/// preview, so both name the same service and the same parallel halls.
NextMassPresentation resolveNextMassPresentation(
  ScheduleSource source, {
  required DateTime now,
  ScheduleIndex? index,
  NextMassResult? precomputedResult,
}) {
  final idx = index ?? ScheduleIndex(liturgies: source.liturgies, seasons: source.seasons);
  final result = precomputedResult ??
      computeNextMass(
        liturgies: source.liturgies,
        seasons: source.seasons,
        now: now,
        includeUnannounced: source.includeUnannounced,
        index: idx,
      );
  final next = result.next;
  if (next == null) {
    return NextMassPresentation(result: result, nowParallel: result.alsoRunning(source.opts));
  }
  final nextSeasons = visibleSeasonsWithImminent(
    source.seasons,
    now: now,
    imminentDays: 1,
    includeUnannounced: source.includeUnannounced,
  );
  final around = occurrencesAround(
    liturgies: source.liturgies,
    seasons: nextSeasons,
    day: CairoTime.startOfDay(CairoTime.fromInstant(next.start)),
    dayOffset: next.dayOffset,
    now: null,
    includeUnannounced: true,
    index: idx,
  );
  final parallels = [
    for (final o in parallelOccurrencesOf(next, around, source.opts))
      if (!result.shownInNowBox(o, source.opts)) o,
  ];
  return _buildNextMassPresentation(result, parallels, source.opts);
}

NextMassPresentation _buildNextMassPresentation(
  NextMassResult result,
  List<LiturgyOccurrence> parallels,
  ProgramOptions opts,
) {
  final next = result.next!;
  return NextMassPresentation(
    result: result,
    nowParallel: result.alsoRunning(opts),
    // One starting later, while the next service runs, is named with its own
    // time («وبعدها ٠٧:٠٠ ص: …»), not «في نفس الوقت» (ADR-053); one already
    // running when it starts stays «في نفس الوقت».
    nextParallelSameTime: [for (final o in parallels) if (!o.start.isAfter(next.start)) o.liturgy],
    nextParallelThen: [for (final o in parallels) if (o.start.isAfter(next.start)) o],
  );
}

NextMassPresentation _resolveNextMassPresentationCached(_SnapshotDayCache cache) {
  final result = cache.computeNextMass();
  final next = result.next;
  if (next == null) {
    return NextMassPresentation(result: result, nowParallel: result.alsoRunning(cache.source.opts));
  }
  final parallels = _parallelsAroundNextCached(cache, result, next);
  return _buildNextMassPresentation(result, parallels, cache.source.opts);
}

/// From that day's real occurrences, so a suppressed or out-of-season service
/// is never named; with the days either side, so a service crossing midnight
/// meets the next day's (ADR-049).
List<LiturgyOccurrence> _parallelsAroundNextCached(
  _SnapshotDayCache cache,
  NextMassResult result,
  LiturgyOccurrence next,
) {
  final nextDayStart = CairoTime.startOfDay(CairoTime.fromInstant(next.start));
  final around = cache.aroundForNextMass(nextDayStart, next.dayOffset);
  // A service the «يُقام الآن» box already names is not repeated under the
  // next one (ADR-054).
  return [
    for (final o in parallelOccurrencesOf(next, around, cache.source.opts))
      if (!result.shownInNowBox(o, cache.source.opts)) o,
  ];
}

/// Everything the admin date preview needs to draw one Cairo day exactly as a
/// visitor would see it at [simInstant] (ADR-142).
class DayScheduleSnapshot {
  /// The normalised Cairo start of the chosen day.
  final tz.TZDateTime dayStart;

  /// The simulated "now", which may be any moment (not only today).
  final DateTime simInstant;

  /// Seasons that apply at some moment of [dayStart].
  final List<Season> seasonsInEffect;

  /// Services begun the day before that are still running at [simInstant].
  final List<LiturgyOccurrence> ongoingFromPreviousDay;

  /// The day's own occurrences, as [occurrencesForDay] resolves them.
  final List<LiturgyOccurrence> occurrences;

  /// Regular services a season supersedes that day.
  final List<Liturgy> supersededRegular;

  /// Parallel halls of every shown occurrence, by [occurrenceSnapshotKey].
  final Map<String, List<LiturgyOccurrence>> parallelByOccurrenceKey;

  /// Visitor announcement status of each stored season at [simInstant].
  final Map<String, bool> announcedBySeasonId;

  /// The next-mass presentation at [simInstant].
  final NextMassPresentation nextPresentation;

  const DayScheduleSnapshot({
    required this.dayStart,
    required this.simInstant,
    required this.seasonsInEffect,
    required this.ongoingFromPreviousDay,
    required this.occurrences,
    required this.supersededRegular,
    required this.parallelByOccurrenceKey,
    required this.announcedBySeasonId,
    required this.nextPresentation,
  });
}

/// Lightweight per-day schedule snapshot for the assistant prompt (ADR-197):
/// resolves [ongoingFromPreviousDay], [occurrences], and [supersededRegular]
/// from raw seasons without computing unused NextMassPresentation or parallel halls.
class AssistantDaySchedule {
  final tz.TZDateTime dayStart;
  final List<LiturgyOccurrence> ongoingFromPreviousDay;
  final List<LiturgyOccurrence> occurrences;
  final List<Liturgy> supersededRegular;

  const AssistantDaySchedule({
    required this.dayStart,
    required this.ongoingFromPreviousDay,
    required this.occurrences,
    required this.supersededRegular,
  });
}

/// Resolves [days] consecutive Cairo days starting at `CairoTime.startOfDay(now)`
/// using the same [_SnapshotDayCache] and raw-season carryover semantics as
/// [resolveDayScheduleSnapshot].
List<AssistantDaySchedule> resolveAssistantDaySchedules(
  ScheduleSource source, {
  required DateTime now,
  int days = 8,
  ScheduleIndex? index,
}) {
  final idx = index ?? ScheduleIndex(liturgies: source.liturgies, seasons: source.seasons);
  final cairoNow = CairoTime.fromInstant(now);
  final today = CairoTime.startOfDay(cairoNow);
  final cache = _SnapshotDayCache(index: idx, source: source, simInstant: now);
  final out = <AssistantDaySchedule>[];
  for (var k = 0; k < days; k++) {
    final dayStart = CairoTime.at(today.year, today.month, today.day + k);
    final prevDay = CairoTime.at(today.year, today.month, today.day + k - 1);
    final prevOcc = cache.getCarryover(prevDay, k - 1);
    final cutoff = k == 0 && cairoNow.isAfter(dayStart) ? cairoNow : dayStart;
    final ongoing = _ongoingFromPreviousDay(prevOcc, dayStart, cutoff);
    final occurrences = cache.getStandard(dayStart, k);
    out.add(AssistantDaySchedule(
      dayStart: dayStart,
      ongoingFromPreviousDay: ongoing,
      occurrences: occurrences,
      supersededRegular: cache.supersededRegular(dayStart, occurrences),
    ));
  }
  return out;
}

/// Resolves one Cairo day into the visitor's exact view at [simInstant]:
/// running-now carryover, the day's occurrences, superseded regular services,
/// parallel halls, announcement badges and the next-mass card (ADR-142).
DayScheduleSnapshot resolveDayScheduleSnapshot(
  ScheduleSource source, {
  required tz.TZDateTime day,
  required DateTime simInstant,
  Iterable<Season>? storedSeasons,
  ScheduleIndex? index,
}) {
  final idx = index ?? ScheduleIndex(liturgies: source.liturgies, seasons: source.seasons);
  final dayStart = CairoTime.startOfDay(CairoTime.fromInstant(day));
  final cache = _SnapshotDayCache(index: idx, source: source, simInstant: simInstant);
  final around = cache.around(dayStart, 0);
  final ongoing = _ongoingFromPreviousDay(around, dayStart, simInstant);
  final occurrences = cache.getStandard(dayStart, 0);
  return DayScheduleSnapshot(
    dayStart: dayStart,
    simInstant: simInstant,
    seasonsInEffect: _seasonsInEffect(source.seasons, dayStart),
    ongoingFromPreviousDay: ongoing,
    occurrences: occurrences,
    supersededRegular: cache.supersededRegular(dayStart, occurrences),
    parallelByOccurrenceKey: _parallelsByKey([...ongoing, ...occurrences], around, source.opts),
    // Judged on the stored season, not a preview copy: «include inactive»
    // forces a disabled season on, and a disabled season is never announced.
    announcedBySeasonId: _announcements(storedSeasons ?? source.seasons, simInstant),
    nextPresentation: _resolveNextMassPresentationCached(cache),
  );
}

typedef _CachedDay = ({int dayOffset, List<LiturgyOccurrence> occurrences, DaySeasonalCarryover carryover});

class _SnapshotDayCache {
  final ScheduleIndex index;
  final ScheduleSource source;
  final DateTime simInstant;
  late final List<Season> visibleSeasons =
      visibleSeasonsFor(source.seasons, now: simInstant, includeUnannounced: source.includeUnannounced).toList();
  late final List<Season> nextMassSeasons = visibleSeasonsWithImminent(
    source.seasons,
    now: simInstant,
    imminentDays: 1,
    includeUnannounced: source.includeUnannounced,
  );
  late final bool _nextMassMatchesStandard = _sameSeasons(nextMassSeasons, visibleSeasons);

  final Map<int, _CachedDay> _standardByDayKey = {};
  final Map<int, _CachedDay> _nextMassByDayKey = {};
  final Map<int, _CachedDay> _carryoverByDayKey = {};

  _SnapshotDayCache({
    required this.index,
    required this.source,
    required this.simInstant,
  });

  static List<LiturgyOccurrence> _retagOffset(List<LiturgyOccurrence> list, int cachedOffset, int requestedOffset) {
    if (cachedOffset == requestedOffset) return list;
    return [for (final o in list) LiturgyOccurrence(o.liturgy, o.start, o.end, requestedOffset)];
  }

  static bool _sameSeasons(List<Season> a, List<Season> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  DaySeasonalCarryover? _priorCarryoverFor(tz.TZDateTime dayStart) {
    final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
    final prevKey = tzDayKey(prevDay);
    return _standardByDayKey[prevKey]?.carryover ?? _carryoverByDayKey[prevKey]?.carryover;
  }

  List<LiturgyOccurrence> getStandard(tz.TZDateTime dayStart, int dayOffset) {
    final key = tzDayKey(dayStart);
    final cached = _standardByDayKey[key];
    if (cached != null) return _retagOffset(cached.occurrences, cached.dayOffset, dayOffset);

    final resolved = occurrencesForDayWithCarryover(
      index: index,
      seasons: source.seasons,
      day: dayStart,
      dayOffset: dayOffset,
      now: simInstant,
      includeUnannounced: source.includeUnannounced,
      priorDayCarryover: _priorCarryoverFor(dayStart),
    );
    _standardByDayKey[key] = (
      dayOffset: dayOffset,
      occurrences: resolved.occurrences,
      carryover: resolved.carryover,
    );
    return resolved.occurrences;
  }

  List<LiturgyOccurrence> getCarryover(tz.TZDateTime dayStart, int dayOffset) {
    final key = tzDayKey(dayStart);
    final cached = _carryoverByDayKey[key];
    if (cached != null) return _retagOffset(cached.occurrences, cached.dayOffset, dayOffset);

    final carryoverSeasons = carryoverSeasonsForPriorDay(
      source.seasons,
      dayStart,
      now: simInstant,
      includeUnannounced: source.includeUnannounced,
    );
    if (_sameSeasons(carryoverSeasons, visibleSeasons)) {
      final std = _standardByDayKey[key];
      if (std != null) {
        _carryoverByDayKey[key] = std;
        return _retagOffset(std.occurrences, std.dayOffset, dayOffset);
      }
    }

    final resolved = occurrencesForDayWithCarryover(
      index: index,
      seasons: carryoverSeasons,
      day: dayStart,
      dayOffset: dayOffset,
      now: null,
      includeUnannounced: true,
      priorDayCarryover: _priorCarryoverFor(dayStart),
    );
    final entry = (
      dayOffset: dayOffset,
      occurrences: resolved.occurrences,
      carryover: resolved.carryover,
    );
    _carryoverByDayKey[key] = entry;
    if (_sameSeasons(carryoverSeasons, visibleSeasons)) {
      _standardByDayKey[key] = entry;
    }
    return resolved.occurrences;
  }

  List<LiturgyOccurrence> getNextMassDay(tz.TZDateTime dayStart, int dayOffset) {
    if (_nextMassMatchesStandard) return getStandard(dayStart, dayOffset);
    final key = tzDayKey(dayStart);
    final cached = _nextMassByDayKey[key];
    if (cached != null) return _retagOffset(cached.occurrences, cached.dayOffset, dayOffset);

    final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
    final prevKey = tzDayKey(prevDay);
    final resolved = occurrencesForDayWithCarryover(
      index: index,
      seasons: nextMassSeasons,
      day: dayStart,
      dayOffset: dayOffset,
      now: null,
      includeUnannounced: true,
      priorDayCarryover: _nextMassByDayKey[prevKey]?.carryover ?? _carryoverByDayKey[prevKey]?.carryover,
    );
    _nextMassByDayKey[key] = (
      dayOffset: dayOffset,
      occurrences: resolved.occurrences,
      carryover: resolved.carryover,
    );
    return resolved.occurrences;
  }

  List<LiturgyOccurrence> aroundForNextMass(tz.TZDateTime dayStart, int dayOffset) {
    if (_nextMassMatchesStandard) return around(dayStart, dayOffset);
    final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
    final nextDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day + 1);
    return [
      ...getNextMassDay(prevDay, dayOffset - 1),
      ...getNextMassDay(dayStart, dayOffset),
      ...getNextMassDay(nextDay, dayOffset + 1),
    ];
  }

  List<LiturgyOccurrence> around(tz.TZDateTime dayStart, int dayOffset) {
    final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
    final nextDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day + 1);
    return [
      ...getCarryover(prevDay, dayOffset - 1),
      ...getStandard(dayStart, dayOffset),
      ...getStandard(nextDay, dayOffset + 1),
    ];
  }

  List<Liturgy> supersededRegular(tz.TZDateTime dayStart, List<LiturgyOccurrence> dayOccurrences) {
    if (!source.includeUnannounced) {
      return regularSupersededFromOccurrences(index, dayStart, dayOccurrences);
    }
    // When source.includeUnannounced is true, _supersededRegular must still use
    // includeUnannounced: false. Reuse dayOccurrences when no unannounced season
    // is active on dayStart or carrying over from the prior day.
    final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
    final announcedToday = [
      for (final s in visibleSeasonsFor(source.seasons, now: simInstant, includeUnannounced: false))
        if (isSeasonActiveOnDay(s, dayStart)) s,
    ];
    final previewToday = [
      for (final s in visibleSeasons)
        if (isSeasonActiveOnDay(s, dayStart)) s,
    ];
    final announcedPrev = [
      for (final s in carryoverSeasonsForPriorDay(source.seasons, prevDay, now: simInstant, includeUnannounced: false))
        if (isSeasonActiveOnDay(s, prevDay)) s,
    ];
    final previewPrev = [
      for (final s in carryoverSeasonsForPriorDay(source.seasons, prevDay, now: simInstant, includeUnannounced: true))
        if (isSeasonActiveOnDay(s, prevDay)) s,
    ];
    if (_sameSeasons(announcedToday, previewToday) && _sameSeasons(announcedPrev, previewPrev)) {
      return regularSupersededFromOccurrences(index, dayStart, dayOccurrences);
    }
    return regularSupersededOn(
      liturgies: source.liturgies,
      seasons: source.seasons,
      day: dayStart,
      now: simInstant,
      includeUnannounced: false,
      index: index,
    );
  }

  NextMassResult computeNextMass({
    Set<String> types = const {'mass'},
    int lookAheadDays = 7,
  }) {
    final cairoNow = CairoTime.fromInstant(simInstant);
    final today = CairoTime.startOfDay(cairoNow);
    final running = <LiturgyOccurrence>[];
    LiturgyOccurrence? next;

    final yesterday = CairoTime.at(today.year, today.month, today.day - 1);
    final yesterdaySeasons = carryoverSeasonsForPriorDay(
      source.seasons,
      yesterday,
      now: simInstant,
      includeUnannounced: source.includeUnannounced,
    );

    bool counts(LiturgyOccurrence o, List<Season> sList) =>
        types.contains(o.liturgy.type) ||
        (o.liturgy.seasonKey != null &&
            sList.any((s) => s.key == o.liturgy.seasonKey && isSeasonActiveAt(s, o.start)));

    for (final o in getCarryover(yesterday, -1)) {
      if (counts(o, yesterdaySeasons) && o.isHappeningAt(cairoNow)) running.add(o);
    }

    for (var offset = 0; offset <= lookAheadDays && next == null; offset++) {
      final d = CairoTime.at(today.year, today.month, today.day + offset);
      for (final o in getNextMassDay(d, offset)) {
        if (!counts(o, nextMassSeasons)) continue;
        if (offset == 0 && o.isHappeningAt(cairoNow)) {
          running.add(o);
          continue;
        }
        if (o.start.isAfter(cairoNow)) {
          next = o;
          break;
        }
      }
    }
    return NextMassResult(
      happeningNow: running.isEmpty ? null : running.first,
      runningNow: List.unmodifiable(running),
      next: next,
      activeSeasons: activeSeasonsAt(nextMassSeasons, cairoNow),
    );
  }
}

List<Season> _seasonsInEffect(Iterable<Season> seasons, tz.TZDateTime dayStart) =>
    [for (final s in seasons) if (isSeasonActiveOnDay(s, dayStart)) s];

Map<String, bool> _announcements(Iterable<Season> stored, DateTime simInstant) =>
    {for (final s in stored) s.id: isSeasonAnnounced(s, simInstant)};

List<LiturgyOccurrence> _ongoingFromPreviousDay(
  Iterable<LiturgyOccurrence> around,
  tz.TZDateTime dayStart,
  DateTime simInstant,
) =>
    [
      for (final o in around)
        if (o.start.isBefore(dayStart) && o.end.isAfter(dayStart) && o.end.isAfter(simInstant)) o,
    ];

typedef _SweepOccurrence = ({
  LiturgyOccurrence occurrence,
  String placeKey,
  int startMs,
  int endMs,
  String? snapshotKey,
});

int _occurrenceEndMs(LiturgyOccurrence o) =>
    (o.liturgy.endMinutes == null ? o.start.add(const Duration(minutes: 1)) : o.end).millisecondsSinceEpoch;

Map<String, List<LiturgyOccurrence>> _parallelsByKey(
  List<LiturgyOccurrence> shown,
  List<LiturgyOccurrence> around,
  ProgramOptions opts,
) {
  final result = <String, List<LiturgyOccurrence>>{};
  final shownItems = <_SweepOccurrence>[];
  for (final o in shown) {
    final key = occurrenceSnapshotKey(o);
    final pk = liturgyPlaceKey(o.liturgy, opts);
    if (pk.isEmpty) {
      result[key] = const [];
      continue;
    }
    result[key] = <LiturgyOccurrence>[];
    shownItems.add((
      occurrence: o,
      placeKey: pk,
      startMs: o.start.millisecondsSinceEpoch,
      endMs: _occurrenceEndMs(o),
      snapshotKey: key,
    ));
  }
  if (shownItems.isEmpty || around.isEmpty) return result;

  final aroundItems = <_SweepOccurrence>[];
  for (final o in around) {
    final pk = liturgyPlaceKey(o.liturgy, opts);
    if (pk.isEmpty) continue;
    aroundItems.add((
      occurrence: o,
      placeKey: pk,
      startMs: o.start.millisecondsSinceEpoch,
      endMs: _occurrenceEndMs(o),
      snapshotKey: null,
    ));
  }
  if (aroundItems.isEmpty) return result;

  shownItems.sort((a, b) => a.startMs.compareTo(b.startMs));
  aroundItems.sort((a, b) => a.startMs.compareTo(b.startMs));

  final active = <_SweepOccurrence>[];
  var ptr = 0;

  for (final s in shownItems) {
    final out = result[s.snapshotKey!]!;
    // Prune active occurrences that ended at or before s.startMs.
    active.retainWhere((a) => a.endMs > s.startMs);
    // Advance ptr for all around occurrences starting at or before s.startMs.
    while (ptr < aroundItems.length && aroundItems[ptr].startMs <= s.startMs) {
      final a = aroundItems[ptr++];
      if (a.endMs > s.startMs) active.add(a);
    }
    // All active items overlap s (a.startMs <= s.startMs < a.endMs and s.startMs < s.endMs).
    for (final a in active) {
      if (a.occurrence.liturgy.id != s.occurrence.liturgy.id && a.placeKey != s.placeKey) {
        out.add(a.occurrence);
      }
    }
    // Scan forward for around items starting strictly after s.startMs and before s.endMs.
    for (var k = ptr; k < aroundItems.length; k++) {
      final a = aroundItems[k];
      if (a.startMs >= s.endMs) break;
      if (a.occurrence.liturgy.id != s.occurrence.liturgy.id && a.placeKey != s.placeKey) {
        out.add(a.occurrence);
      }
    }
  }

  return result;
}
