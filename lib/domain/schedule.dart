import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'models.dart';
import 'recurrence_schedule.dart';
import 'season_schedule.dart';

export 'recurrence_schedule.dart';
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
      ))
        o.liturgy,
    ];

bool _overlapsOccurrence(LiturgyOccurrence a, LiturgyOccurrence b) =>
    a.start.isBefore(b.end) && b.start.isBefore(a.end);

bool _mayReplaceOccurrence(LiturgyOccurrence by, LiturgyOccurrence target) =>
    !by.liturgy.sample || target.liturgy.sample;

List<(LiturgyOccurrence, List<Season>)> _collectSeasonalCandidates(
  Iterable<Liturgy> liturgies,
  List<Season> active,
  tz.TZDateTime dayStart,
  int dayOffset,
) {
  final candidates = <(LiturgyOccurrence, List<Season>)>[];
  for (final l in liturgies) {
    if (l.seasonKey == null || !matchesLiturgyDay(l, dayStart)) continue;
    final o = buildLiturgyOccurrence(l, dayStart, dayOffset);
    if (o == null) continue;
    final windows = active
        .where((s) =>
            s.key == l.seasonKey &&
            isSeasonActiveAt(s, o.start) &&
            !undatedSuppressedOn(s, l, liturgies, dayStart))
        .toList();
    if (windows.isNotEmpty) candidates.add((o, windows));
  }
  return candidates;
}

bool _isSupersededByAdditive(
  LiturgyOccurrence o,
  Map<Season, List<LiturgyOccurrence>> additive,
) {
  for (final MapEntry(key: s, value: services) in additive.entries) {
    switch (o.liturgy.type) {
      case 'mass':
        if (isSeasonActiveAt(s, o.start) &&
            services.any((x) =>
                _mayReplaceOccurrence(x, o) &&
                (x.liturgy.replacesDay || (x.liturgy.type == 'mass' && _overlapsOccurrence(o, x))))) {
          return true;
        }
      case 'vespers' || 'praise':
        if (services.any((x) => _mayReplaceOccurrence(x, o) && _overlapsOccurrence(o, x))) return true;
    }
  }
  return false;
}

bool _isSupersededByRegularReplacesDay(
  LiturgyOccurrence o,
  Iterable<Liturgy> liturgies,
  tz.TZDateTime dayStart,
) {
  if (o.liturgy.type != 'mass' || o.liturgy.replacesDay) return false;
  for (final l in liturgies) {
    if (l.seasonKey == null &&
        l.id != o.liturgy.id &&
        l.visible &&
        l.replacesDay &&
        l.type == 'mass' &&
        l.startMinutes != null &&
        matchesLiturgyDay(l, dayStart)) {
      if (!l.sample || o.liturgy.sample) return true;
    }
  }
  return false;
}

List<LiturgyOccurrence> _collectOvernightCarryover(
  Iterable<Liturgy> liturgies,
  Iterable<Season> seasons,
  tz.TZDateTime dayStart,
  int dayOffset, {
  DateTime? now,
  bool includeUnannounced = false,
}) {
  final prevDay = CairoTime.at(dayStart.year, dayStart.month, dayStart.day - 1);
  final prevVisible = carryoverSeasonsForPriorDay(
    seasons,
    prevDay,
    now: now,
    includeUnannounced: includeUnannounced,
  );
  final prevActive = prevVisible.where((s) => isSeasonActiveOnDay(s, prevDay)).toList();
  if (prevActive.isEmpty) return const [];
  final prevCandidates = _collectSeasonalCandidates(liturgies, prevActive, prevDay, dayOffset - 1);
  return [
    for (final (o, _) in prevCandidates)
      if (o.end.isAfter(dayStart) &&
          !(o.liturgy.sample && prevCandidates.any((c) => !c.$1.liturgy.sample && _overlapsOccurrence(c.$1, o))))
        o,
  ];
}

bool _isRegularSuperseded(
  LiturgyOccurrence o,
  Set<Season> replacing,
  Map<Season, List<LiturgyOccurrence>> additive,
  List<LiturgyOccurrence> overnightCarryover,
  Iterable<Liturgy> liturgies,
  tz.TZDateTime dayStart,
) {
  if (replacing.any((s) => isSeasonActiveAt(s, o.start))) return true;
  if (_isSupersededByAdditive(o, additive)) return true;
  if (overnightCarryover.any((x) => _mayReplaceOccurrence(x, o) && _overlapsOccurrence(o, x))) return true;
  return _isSupersededByRegularReplacesDay(o, liturgies, dayStart);
}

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
}) {
  final dayStart = CairoTime.startOfDay(day);
  final active = visibleSeasonsFor(seasons, now: now, includeUnannounced: includeUnannounced)
      .where((s) => isSeasonActiveOnDay(s, dayStart))
      .toList();
  final candidates = _collectSeasonalCandidates(liturgies, active, dayStart, dayOffset);
  final overnightCarryover = _collectOvernightCarryover(
    liturgies,
    seasons,
    dayStart,
    dayOffset,
    now: now,
    includeUnannounced: includeUnannounced,
  );

  final seasonal = <LiturgyOccurrence>[];
  final replacing = <Season>{
    for (final s in active)
      if (s.replacesOn(dayStart) && s.startsAt != null && s.endsAt != null) s,
  };
  final additive = <Season, List<LiturgyOccurrence>>{};
  for (final (o, windows) in candidates) {
    final hidden = o.liturgy.sample && candidates.any((c) => !c.$1.liturgy.sample && _overlapsOccurrence(c.$1, o));
    if (!hidden) seasonal.add(o);
    for (final s in windows) {
      if (s.replacesOn(dayStart)) {
        replacing.add(s);
      } else if (!hidden) {
        (additive[s] ??= []).add(o);
      }
    }
  }

  bool typeOk(Liturgy l) => types == null || types.contains(l.type);
  final result = <LiturgyOccurrence>[
    for (final o in seasonal)
      if (typeOk(o.liturgy)) o,
    for (final l in liturgies)
      if (l.seasonKey == null && matchesLiturgyDay(l, dayStart) && typeOk(l))
        if (buildLiturgyOccurrence(l, dayStart, dayOffset) case final o?)
          if (!_isRegularSuperseded(o, replacing, additive, overnightCarryover, liturgies, dayStart)) o,
  ];
  result.sort(compareOccurrences);
  return result;
}

/// Start time, then a real service before a sample (ADR-050, P3 B2), then
/// the admin's order.
int compareOccurrences(LiturgyOccurrence a, LiturgyOccurrence b) {
  final c = a.start.compareTo(b.start);
  if (c != 0) return c;
  final s = (a.liturgy.sample ? 1 : 0).compareTo(b.liturgy.sample ? 1 : 0);
  return s != 0 ? s : a.liturgy.order.compareTo(b.liturgy.order);
}

/// The regular (non-seasonal) services that [occurrencesForDay] leaves out
/// on the Cairo day of [day] because a season supersedes them.
List<Liturgy> regularSupersededOn({
  required Iterable<Liturgy> liturgies,
  required Iterable<Season> seasons,
  required tz.TZDateTime day,
  DateTime? now,
  bool includeUnannounced = false,
}) {
  final dayStart = CairoTime.startOfDay(day);
  final kept = {
    for (final o in occurrencesForDay(
      liturgies: liturgies,
      seasons: seasons,
      day: dayStart,
      dayOffset: 0,
      now: now,
      includeUnannounced: includeUnannounced,
    ))
      o.liturgy.id,
  };
  return [
    for (final l in liturgies)
      if (l.seasonKey == null && matchesLiturgyDay(l, dayStart) && l.startMinutes != null && !kept.contains(l.id)) l,
  ];
}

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
}) {
  final cairoNow = CairoTime.fromInstant(now);
  final today = CairoTime.startOfDay(cairoNow);
  final visibleSeasons = visibleSeasonsFor(seasons, now: now, includeUnannounced: includeUnannounced).toList();
  final running = <LiturgyOccurrence>[];
  LiturgyOccurrence? next;

  final yesterday = CairoTime.at(today.year, today.month, today.day - 1);
  final yesterdaySeasons = carryoverSeasonsForPriorDay(
    seasons,
    yesterday,
    now: now,
    includeUnannounced: includeUnannounced,
  );

  bool counts(LiturgyOccurrence o, List<Season> sList) =>
      types.contains(o.liturgy.type) ||
      (o.liturgy.seasonKey != null &&
          sList.any((s) => s.key == o.liturgy.seasonKey && isSeasonActiveAt(s, o.start)));

  List<LiturgyOccurrence> dayOccurrences(tz.TZDateTime d, int offset) {
    final sList = offset < 0 ? yesterdaySeasons : visibleSeasons;
    return [
      for (final o in occurrencesForDay(
        liturgies: liturgies,
        seasons: sList,
        day: d,
        dayOffset: offset,
        now: offset < 0 ? null : now,
        includeUnannounced: offset < 0 ? true : includeUnannounced,
      ))
        if (counts(o, sList)) o,
    ];
  }

  for (final o in dayOccurrences(yesterday, -1)) {
    if (o.isHappeningAt(cairoNow)) running.add(o);
  }

  for (var offset = 0; offset <= lookAheadDays && next == null; offset++) {
    final d = CairoTime.at(today.year, today.month, today.day + offset);
    for (final o in dayOccurrences(d, offset)) {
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
    activeSeasons: activeSeasonsAt(visibleSeasons, cairoNow),
  );
}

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

(String, int)? _slotDay(Liturgy l) {
  final d = l.date;
  if (d != null) {
    final c = CairoTime.calendarDate(d);
    return ('d', DateTime.utc(c.year, c.month, c.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay);
  }
  final w = l.weekday;
  return w == null ? null : ('w', w);
}

DateTime _instant(Liturgy l, int minutes) {
  final c = CairoTime.calendarDate(l.date!);
  return CairoTime.at(c.year, c.month, c.day, minutes);
}

int? _dayShift((String, int) a, (String, int) b) {
  if (a.$1 != b.$1) return null;
  var diff = b.$2 - a.$2;
  if (a.$1 == 'w') {
    diff = ((diff % 7) + 7) % 7;
    if (diff == 6) diff = -1;
  }
  return diff >= -1 && diff <= 1 ? diff : null;
}

bool _slotsOverlap(Liturgy a, Liturgy b, int shift, int aStart, int aEnd) {
  final bStart = b.startMinutes! + shift * 24 * 60;
  final bEnd = _endMinutes(b) + shift * 24 * 60;
  if (_slotDay(a)!.$1 == 'd') {
    return _instant(a, aStart).isBefore(_instant(b, _endMinutes(b))) &&
        _instant(b, b.startMinutes!).isBefore(_instant(a, aEnd));
  }
  return aStart < bEnd && bStart < aEnd;
}

/// Services of [list] held at the same time in ANOTHER venue / hall.
Map<String, List<Liturgy>> parallelServices(Iterable<Liturgy> list, [ProgramOptions? opts]) =>
    _parallelServicesMatching(list, opts, (_, _) => true);

/// Services held at the same time in another hall across the seasons of
/// [grouped] (ADR-142). Services of one season always pair; services of two
/// seasons pair only while those seasons' windows overlap, so two disjoint
/// seasons (Great Lent, Apostles' Fast) never cross-pair their undated weekly
/// services.
Map<String, List<Liturgy>> parallelSeasonalServices(Map<Season, List<Liturgy>> grouped, [ProgramOptions? opts]) {
  final seasonsOf = <Liturgy, List<Season>>{};
  for (final MapEntry(key: season, value: services) in grouped.entries) {
    for (final l in services) {
      (seasonsOf[l] ??= []).add(season);
    }
  }
  bool mayPair(Liturgy a, Liturgy b) {
    final aSeasons = seasonsOf[a];
    final bSeasons = seasonsOf[b];
    if (aSeasons == null || bSeasons == null) return false;
    return aSeasons.any((sa) => bSeasons.any((sb) => identical(sa, sb) || _seasonsOverlap(sa, sb)));
  }

  return _parallelServicesMatching(seasonsOf.keys, opts, mayPair);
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
  bool Function(Liturgy a, Liturgy b) mayPair,
) {
  final items = [
    for (final l in list)
      if (l.startMinutes != null && _placeKey(l, opts).isNotEmpty && _slotDay(l) != null) l,
  ];
  final found = <String, List<(Liturgy, int)>>{};
  for (var i = 0; i < items.length; i++) {
    final a = items[i];
    final aStart = a.startMinutes!;
    final aEnd = _endMinutes(a);
    for (var j = i + 1; j < items.length; j++) {
      final b = items[j];
      if (!mayPair(a, b)) continue;
      final shift = _dayShift(_slotDay(a)!, _slotDay(b)!);
      if (shift == null || _placeKey(a, opts) == _placeKey(b, opts)) continue;
      if (_slotsOverlap(a, b, shift, aStart, aEnd)) {
        (found[a.id] ??= []).add((b, b.startMinutes! + shift * 24 * 60));
        (found[b.id] ??= []).add((a, aStart - shift * 24 * 60));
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
}) {
  final d = CairoTime.fromInstant(day);
  return [
    for (final k in const [-1, 0, 1])
      ...() {
        final dayK = CairoTime.at(d.year, d.month, d.day + k);
        return occurrencesForDay(
          liturgies: liturgies,
          seasons: k < 0
              ? carryoverSeasonsForPriorDay(seasons, dayK, now: now, includeUnannounced: includeUnannounced)
              : seasons,
          day: dayK,
          dayOffset: dayOffset + k,
          now: k < 0 ? null : now,
          includeUnannounced: k < 0 ? true : includeUnannounced,
        );
      }(),
  ];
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
  DateTime endOf(LiturgyOccurrence o) =>
      o.liturgy.endMinutes == null ? o.start.add(const Duration(minutes: 1)) : o.end;
  final tEnd = endOf(target);
  return [
    for (final o in sameDay)
      if (o.liturgy.id != target.liturgy.id &&
          _placeKey(o.liturgy, opts).isNotEmpty &&
          _placeKey(o.liturgy, opts) != key &&
          o.start.isBefore(tEnd) &&
          target.start.isBefore(endOf(o)))
        o,
  ]..sort((a, b) => a.start.compareTo(b.start));
}
