import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'models.dart';
import 'recurrence_schedule.dart';

/// Zero-allocation Cairo calendar day key (`YYYYMMDD`).
int calendarDayKey(int year, int month, int day) => year * 10000 + month * 100 + day;

/// Calendar day key for a Cairo [tz.TZDateTime].
int tzDayKey(tz.TZDateTime day) => calendarDayKey(day.year, day.month, day.day);

/// Calendar day key for a stored [DateTime] interpreted in Cairo time.
int storedDateDayKey(DateTime date) {
  final c = CairoTime.calendarDate(date);
  return calendarDayKey(c.year, c.month, c.day);
}

/// Pre-partitioned seasonal liturgies for a single `seasonKey`.
class SeasonLiturgyBucket {
  final List<Liturgy> all = [];
  final Map<int, List<Liturgy>> byDate = {};
  final List<Liturgy> datedReal = [];
  final List<List<Liturgy>> byWeekday = List<List<Liturgy>>.generate(8, (_) => <Liturgy>[]);
  bool hasReal = false;
  bool hasUndatedRealWithStart = false;
}

/// Sorted, merged half-open millisecond intervals `[startMs, endMs)` for O(1)
/// empty-check and O(log K) overlap queries.
class MergedTimeIntervals {
  static const MergedTimeIntervals empty = MergedTimeIntervals._([]);

  // Interleaved [start0, end0, start1, end1, ...]
  final List<int> _bounds;

  const MergedTimeIntervals._(this._bounds);

  bool get isEmpty => _bounds.isEmpty;

  /// Builds merged intervals from [occurrences].
  factory MergedTimeIntervals.fromOccurrences(Iterable<LiturgyOccurrence> occurrences) {
    final filtered = <LiturgyOccurrence>[
      for (final o in occurrences)
        if (o.start.millisecondsSinceEpoch < o.end.millisecondsSinceEpoch) o,
    ];
    if (filtered.isEmpty) return empty;
    filtered.sort((a, b) => a.start.millisecondsSinceEpoch.compareTo(b.start.millisecondsSinceEpoch));
    final bounds = <int>[
      filtered[0].start.millisecondsSinceEpoch,
      filtered[0].end.millisecondsSinceEpoch,
    ];
    for (var i = 1; i < filtered.length; i++) {
      final s = filtered[i].start.millisecondsSinceEpoch;
      final e = filtered[i].end.millisecondsSinceEpoch;
      if (s <= bounds.last) {
        if (e > bounds.last) bounds[bounds.length - 1] = e;
      } else {
        bounds..add(s)..add(e);
      }
    }
    return MergedTimeIntervals._(bounds);
  }

  /// Whether `[startMs, endMs)` overlaps any interval in this set.
  bool overlapsMs(int startMs, int endMs) {
    final count = _bounds.length >> 1;
    if (count == 0) return false;
    var lo = 0;
    var hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_bounds[(mid << 1) + 1] <= startMs) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < count && _bounds[lo << 1] < endMs;
  }

  bool overlapsOccurrence(LiturgyOccurrence o) =>
      overlapsMs(o.start.millisecondsSinceEpoch, o.end.millisecondsSinceEpoch);
}

/// Immutable pre-indexed view of [liturgies] and [seasons] shared across
/// schedule, season, snapshot, assistant, and notification queries.
///
/// Holds no mutable state; construct a fresh instance whenever [liturgies] or
/// [seasons] change.
class ScheduleIndex {
  /// Seasonal liturgies partitioned by `seasonKey`.
  final Map<String, SeasonLiturgyBucket> seasonalByKey = {};

  /// Input order position of each indexed liturgy.
  final Map<Liturgy, int> liturgyOrder = Map<Liturgy, int>.identity();

  /// Regular (`seasonKey == null`) liturgies by ISO weekday (1..7) and by date.
  final List<List<Liturgy>> regularByWeekday = List<List<Liturgy>>.generate(8, (_) => <Liturgy>[]);
  final Map<int, List<Liturgy>> regularByDate = {};

  ScheduleIndex({
    required Iterable<Liturgy> liturgies,
    required Iterable<Season> seasons,
  }) {
    var i = 0;
    for (final l in liturgies) {
      _indexLiturgy(l, i++);
    }
  }

  void _indexLiturgy(Liturgy l, int order) {
    liturgyOrder[l] = order;
    final key = l.seasonKey;
    final date = l.date;
    if (key == null) {
      _indexRegularLiturgy(l, date);
      return;
    }
    _indexSeasonalLiturgy(l, key, date);
  }

  static bool _isIsoWeekday(int? weekday) {
    if (weekday == null) return false;
    return weekday >= 1 && weekday <= 7;
  }

  void _indexRegularLiturgy(Liturgy l, DateTime? date) {
    if (date != null) {
      (regularByDate[storedDateDayKey(date)] ??= []).add(l);
      return;
    }
    final weekday = l.weekday;
    if (!_isIsoWeekday(weekday)) return;
    regularByWeekday[weekday!].add(l);
  }

  void _indexSeasonalLiturgy(Liturgy l, String key, DateTime? date) {
    final b = seasonalByKey.putIfAbsent(key, SeasonLiturgyBucket.new);
    _addToSeasonalBucket(b, l, date);
  }

  void _addToSeasonalBucket(SeasonLiturgyBucket b, Liturgy l, DateTime? date) {
    b.all.add(l);
    if (!l.sample) b.hasReal = true;
    if (date != null) {
      _indexSeasonalOnDate(b, l, date);
      return;
    }
    _indexSeasonalUndated(b, l);
  }

  void _indexSeasonalOnDate(SeasonLiturgyBucket b, Liturgy l, DateTime date) {
    (b.byDate[storedDateDayKey(date)] ??= []).add(l);
    if (!l.sample) b.datedReal.add(l);
  }

  static bool _undatedRealWithStartTime(Liturgy l) {
    if (l.sample) return false;
    return l.startMinutes != null;
  }

  void _indexSeasonalUndated(SeasonLiturgyBucket b, Liturgy l) {
    if (_undatedRealWithStartTime(l)) b.hasUndatedRealWithStart = true;
    final weekday = l.weekday;
    if (!_isIsoWeekday(weekday)) return;
    b.byWeekday[weekday!].add(l);
  }

  /// Indexed [seasonHasRealServices] check using the pre-partitioned bucket.
  bool seasonHasRealServicesFor(Season s) {
    final bucket = seasonalByKey[s.key];
    if (bucket == null) return false;
    if (bucket.hasUndatedRealWithStart) return true;
    if (!s.active) return false;
    for (final l in bucket.datedReal) {
      if (_datedRealLiturgyHasOccurrenceInSeason(l, s)) return true;
    }
    return false;
  }

  bool _datedRealLiturgyHasOccurrenceInSeason(Liturgy l, Season s) {
    if (l.startMinutes == null) return false;
    final date = l.date;
    if (date == null) return false;
    if (!_indexDateInSeason(date, s)) return false;
    final d = CairoTime.calendarDate(date);
    final o = buildLiturgyOccurrence(l, CairoTime.at(d.year, d.month, d.day), 0);
    if (o == null) return false;
    if (_occurrenceStartsBeforeSeason(s, o)) return false;
    return _occurrenceBeforeSeasonEnd(s, o);
  }

  static bool _occurrenceStartsBeforeSeason(Season s, LiturgyOccurrence o) =>
      s.startsAt != null && o.start.isBefore(s.startsAt!);

  static bool _occurrenceBeforeSeasonEnd(Season s, LiturgyOccurrence o) =>
      s.endsAt == null || o.start.isBefore(s.endsAt!);

  /// Indexed `_hasOwnDatedRealService` check using the pre-partitioned bucket.
  bool hasOwnDatedRealServiceFor(Season s) {
    final bucket = seasonalByKey[s.key];
    if (bucket == null) return false;
    for (final l in bucket.datedReal) {
      if (_indexDateInSeason(l.date!, s)) return true;
    }
    return false;
  }

  /// Returns bitmask for visible regular `replacesDay` masses on [dayStart]:
  /// `0` = none, `1` = sample-only, `3` = real (and therefore any).
  int regularReplacesDayFlagsOn(tz.TZDateTime dayStart) {
    var flags = 0;
    final dated = regularByDate[tzDayKey(dayStart)];
    if (dated != null) {
      final datedFlags = _replacesDayMassFlags(dated);
      if (datedFlags == 3) return 3;
      flags = datedFlags;
    }
    final weekdayFlags = _replacesDayMassFlags(
      regularByWeekday[dayStart.weekday],
      dayStart: dayStart,
    );
    if (weekdayFlags == 3) return 3;
    return flags | weekdayFlags;
  }

  static bool _isReplacesDayMass(Liturgy l) {
    if (!l.visible) return false;
    if (!l.replacesDay) return false;
    if (l.type != 'mass') return false;
    return l.startMinutes != null;
  }

  int _replacesDayMassFlags(Iterable<Liturgy> liturgies, {tz.TZDateTime? dayStart}) {
    var flags = 0;
    for (final l in liturgies) {
      final hit = _replacesDayMassFlagFor(l, dayStart);
      if (hit == 0) continue;
      if (hit == 3) return 3;
      flags |= hit;
    }
    return flags;
  }

  int _replacesDayMassFlagFor(Liturgy l, tz.TZDateTime? dayStart) {
    if (!_isReplacesDayMass(l)) return 0;
    if (dayStart != null && _replacesDayMassOutsideValidity(l, dayStart)) return 0;
    if (!l.sample) return 3;
    return 1;
  }

  bool _replacesDayMassOutsideValidity(Liturgy l, tz.TZDateTime dayStart) {
    if (l.validFrom == null && l.validUntil == null) return false;
    return !isWithinValidityDates(l.validFrom, l.validUntil, dayStart);
  }

  /// Regular (`seasonKey == null`) liturgies matching [dayStart], preserving
  /// input order.
  List<Liturgy> regularLiturgiesOn(tz.TZDateTime dayStart) {
    final weekdayList = regularByWeekday[dayStart.weekday];
    final datedList = regularByDate[tzDayKey(dayStart)];
    if (datedList == null || datedList.isEmpty) {
      return _regularWeekdayLiturgiesOn(weekdayList, dayStart);
    }
    if (weekdayList.isEmpty) return datedList;
    return _mergeRegularWeekdayAndDated(
      _regularWeekdayLiturgiesOn(weekdayList, dayStart),
      datedList,
    );
  }

  static bool _regularLiturgyValidOn(Liturgy l, tz.TZDateTime dayStart) {
    if (l.validFrom == null && l.validUntil == null) return true;
    return isWithinValidityDates(l.validFrom, l.validUntil, dayStart);
  }

  List<Liturgy> _regularWeekdayLiturgiesOn(List<Liturgy> weekdayList, tz.TZDateTime dayStart) => [
        for (final l in weekdayList)
          if (_regularLiturgyValidOn(l, dayStart)) l,
      ];

  List<Liturgy> _mergeRegularWeekdayAndDated(List<Liturgy> weekday, List<Liturgy> dated) {
    final combined = <Liturgy>[...weekday, ...dated]
      ..sort((a, b) => (liturgyOrder[a] ?? 0).compareTo(liturgyOrder[b] ?? 0));
    return combined;
  }
}

bool _indexDateInSeason(DateTime date, Season s) {
  final d = CairoTime.calendarDate(date);
  final start = CairoTime.at(d.year, d.month, d.day);
  final end = CairoTime.at(d.year, d.month, d.day + 1);
  if (_seasonStartsOnOrAfterDayEnd(s, end)) return false;
  return _seasonEndsAfterDayStart(s, start);
}

bool _seasonStartsOnOrAfterDayEnd(Season s, tz.TZDateTime dayEnd) =>
    s.startsAt != null && !s.startsAt!.isBefore(dayEnd);

bool _seasonEndsAfterDayStart(Season s, tz.TZDateTime dayStart) =>
    s.endsAt == null || s.endsAt!.isAfter(dayStart);
