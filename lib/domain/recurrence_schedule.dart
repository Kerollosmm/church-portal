import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'coptic_calendar.dart' show holyWeekDayName;
import 'models.dart';
import 'season_preset.dart' show PresetOption, SeasonPreset;

/// A concrete liturgy occurrence on a given Cairo day.
class LiturgyOccurrence {
  final Liturgy liturgy;
  final tz.TZDateTime start;
  final tz.TZDateTime end;

  /// 0 = today, 1 = tomorrow, ...
  final int dayOffset;
  const LiturgyOccurrence(this.liturgy, this.start, this.end, this.dayOffset);

  bool isHappeningAt(DateTime instant) => !instant.isBefore(start) && instant.isBefore(end);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LiturgyOccurrence &&
          other.liturgy == liturgy &&
          other.start == start &&
          other.end == end &&
          other.dayOffset == dayOffset);

  @override
  int get hashCode => Object.hash(liturgy, start, end, dayOffset);

  @override
  String toString() => 'LiturgyOccurrence(${liturgy.id}, $start-$end, +$dayOffset)';
}

/// Inclusive Cairo calendar-date validity window (`null` = unbounded).
class ValidityWindow {
  final DateTime? fromCal;
  final DateTime? untilCal;

  ValidityWindow({DateTime? validFrom, DateTime? validUntil})
      : fromCal = validFrom != null ? CairoTime.calendarDate(validFrom) : null,
        untilCal = validUntil != null ? CairoTime.calendarDate(validUntil) : null;

  bool get isInverted => fromCal != null && untilCal != null && untilCal!.isBefore(fromCal!);

  bool isExpired(DateTime todayCal) => untilCal != null && todayCal.isAfter(untilCal!);

  bool containsDate(DateTime calDate) {
    if (isInverted) return false;
    if (fromCal != null && calDate.isBefore(fromCal!)) return false;
    if (untilCal != null && calDate.isAfter(untilCal!)) return false;
    return true;
  }

  bool contains(DateTime day) => containsDate(CairoTime.calendarDate(day));
}

/// Whether the Cairo calendar date of [day] falls inside the inclusive
/// `[validFrom, validUntil]` window (`null` = unbounded).
bool isWithinValidityDates(DateTime? validFrom, DateTime? validUntil, DateTime day) {
  if (validFrom == null && validUntil == null) return true;
  return ValidityWindow(validFrom: validFrom, validUntil: validUntil).contains(day);
}

DateTime _effectiveStartDate(DateTime todayCal, ValidityWindow window) {
  final from = window.fromCal;
  return (from != null && from.isAfter(todayCal)) ? from : todayCal;
}

tz.TZDateTime? _nextOccurrenceInWindow(
  int weekday,
  int startMinutes,
  tz.TZDateTime cNow,
  DateTime baseCal,
  tz.TZDateTime? untilEnd,
) {
  final daysAhead = (weekday - baseCal.weekday + 7) % 7;
  final candDay = baseCal.day + daysAhead;
  var t = CairoTime.at(baseCal.year, baseCal.month, candDay, startMinutes);
  if (t.isBefore(cNow)) {
    t = CairoTime.at(baseCal.year, baseCal.month, candDay + 7, startMinutes);
  }
  if (untilEnd != null && !t.isBefore(untilEnd)) return null;
  return t;
}

DateTime? _pickEarliest(DateTime? current, DateTime? candidate) {
  if (candidate == null) return current;
  if (current == null || candidate.isBefore(current)) return candidate;
  return current;
}

/// Whether [instant] falls in computed Holy Week (Palm Sunday through
/// Bright/Joyous Saturday, inclusive in Cairo calendar dates).
bool isHolyWeekDate(DateTime instant) =>
    holyWeekDayName(CairoTime.calendarDate(instant), arabic: true) != null;

/// Whether meetings are paused at [instant] in Cairo time: during computed
/// Holy Week (Palm Sunday through Bright Saturday, inclusive) or an active
/// `hideMeetings` season preset.
bool isMeetingsPausedAt(DateTime instant, {SeasonPreset? preset}) {
  if (isHolyWeekDate(instant)) return true;
  if (preset == null || !preset.has(PresetOption.hideMeetings)) return false;
  return preset.isStaged ? preset.seasonRunningAt(instant) : !preset.expiredAt(instant);
}

/// Earliest upcoming Cairo occurrence for [weekdays] at [startMinutes] after
/// [now] whose Cairo calendar day falls inside [window], or `null` when none
/// exists. When [isAllowed] is provided, skips disallowed weeks (e.g. paused
/// dates) up to a year ahead.
DateTime? nextValidWeeklyStart(
  Iterable<int> weekdays,
  int? startMinutes,
  DateTime now, {
  ValidityWindow? window,
  bool Function(DateTime)? isAllowed,
}) {
  if (startMinutes == null) return null;
  final valid = weekdays.where((d) => d >= 1 && d <= 7).toSet();
  if (valid.isEmpty) return null;

  final cNow = CairoTime.fromInstant(now);
  final todayCal = DateTime(cNow.year, cNow.month, cNow.day);
  final activeWindow = window ?? ValidityWindow();
  if (activeWindow.isInverted || activeWindow.isExpired(todayCal)) return null;

  final baseCal = _effectiveStartDate(todayCal, activeWindow);
  final untilCal = activeWindow.untilCal;
  final untilEnd = untilCal == null ? null : CairoTime.at(untilCal.year, untilCal.month, untilCal.day + 1);
  DateTime? target;
  for (final weekday in valid) {
    var t = _nextOccurrenceInWindow(weekday, startMinutes, cNow, baseCal, untilEnd);
    for (var w = 0; t != null && isAllowed != null && !isAllowed(t) && w < 54; w++) {
      final next = CairoTime.at(t.year, t.month, t.day + 7, startMinutes);
      t = (untilEnd != null && !next.isBefore(untilEnd)) ? null : next;
    }
    if (t != null && (isAllowed == null || isAllowed(t))) {
      target = _pickEarliest(target, t);
    }
  }
  return target;
}

/// Whether [l] is scheduled on the Cairo calendar day [day].
bool matchesLiturgyDay(Liturgy l, tz.TZDateTime day) {
  if (l.date != null) {
    final d = CairoTime.calendarDate(l.date!);
    return d.year == day.year && d.month == day.month && d.day == day.day;
  }
  if (l.weekday == null || l.weekday != day.weekday) return false;
  if (l.seasonKey == null && !isWithinValidityDates(l.validFrom, l.validUntil, day)) return false;
  return true;
}

/// Builds a [LiturgyOccurrence] for [l] on [day], or `null` if it has no start time.
LiturgyOccurrence? buildLiturgyOccurrence(Liturgy l, tz.TZDateTime day, int dayOffset) {
  final s = l.startMinutes;
  if (s == null) return null;
  var e = l.endMinutes ?? (s + 120);
  if (e <= s) e += 24 * 60; // crosses midnight (e.g. Easter night liturgy)
  return LiturgyOccurrence(
    l,
    CairoTime.at(day.year, day.month, day.day, s),
    CairoTime.at(day.year, day.month, day.day, e),
    dayOffset,
  );
}

/// Day tabs on the mass-schedule page.
enum ScheduleTab { all, friday, sunday, wednesday, saturday, other }

const Map<ScheduleTab, Set<int>> scheduleTabWeekdays = {
  ScheduleTab.all: {1, 2, 3, 4, 5, 6, 7},
  ScheduleTab.friday: {5},
  ScheduleTab.sunday: {7},
  ScheduleTab.wednesday: {3},
  ScheduleTab.saturday: {6},
  ScheduleTab.other: {1, 2, 4},
};

/// Maps an ISO weekday (1 = Monday .. 7 = Sunday) to its [ScheduleTab], or
/// `null` when [weekday] is missing or outside `1..7`.
ScheduleTab? scheduleTabForWeekday(int? weekday) => switch (weekday) {
      5 => ScheduleTab.friday,
      7 => ScheduleTab.sunday,
      3 => ScheduleTab.wednesday,
      6 => ScheduleTab.saturday,
      1 || 2 || 4 => ScheduleTab.other,
      _ => null,
    };

/// Lowercase `?day=` query parameter slug for [tab].
String scheduleTabQuerySlug(ScheduleTab tab) => tab.name;

/// Parses a recognized `?day=` query value to [ScheduleTab], or `null` when
/// [raw] is missing or unrecognized.
ScheduleTab? tryParseScheduleTabQuery(String? raw) => switch (raw?.trim().toLowerCase()) {
      'all' => ScheduleTab.all,
      'friday' => ScheduleTab.friday,
      'sunday' => ScheduleTab.sunday,
      'wednesday' => ScheduleTab.wednesday,
      'saturday' => ScheduleTab.saturday,
      'other' => ScheduleTab.other,
      _ => null,
    };

/// Parses a `?day=` query value to [ScheduleTab], defaulting to
/// [ScheduleTab.all] for missing or unrecognized values.
ScheduleTab parseScheduleTabQuery(String? raw) => tryParseScheduleTabQuery(raw) ?? ScheduleTab.all;

/// Parses a `?season=` query value (`1`/`true` => `true`, `0`/`false` => `false`),
/// returning `null` when missing or unrecognized.
bool? parseScheduleSeasonQuery(String? raw) => switch (raw?.trim().toLowerCase()) {
      '1' || 'true' => true,
      '0' || 'false' => false,
      _ => null,
    };

int _compareTimeOrder(Liturgy a, Liturgy b) {
  final c = (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0);
  return c != 0 ? c : a.order.compareTo(b.order);
}

int _compareByWeekdayTimeOrder(Liturgy a, Liturgy b, int? Function(Liturgy) weekdayOf) {
  final w = (weekdayOf(a) ?? 0).compareTo(weekdayOf(b) ?? 0);
  return w != 0 ? w : _compareTimeOrder(a, b);
}

/// Regular liturgies for a tab (weekly schedule, no seasonal overrides),
/// excluding vespers/praise which have their own section. When [now] is given,
/// excludes services outside their `[validFrom, validUntil]` Cairo window.
List<Liturgy> regularLiturgiesForTab(Iterable<Liturgy> all, ScheduleTab tab, {DateTime? now}) {
  final days = scheduleTabWeekdays[tab]!;
  final cairoDay = now == null ? null : CairoTime.fromInstant(now);
  final list = all
      .where((l) =>
          l.seasonKey == null &&
          l.date == null &&
          l.weekday != null &&
          days.contains(l.weekday) &&
          l.type != 'vespers' &&
          l.type != 'praise' &&
          (cairoDay == null || isWithinValidityDates(l.validFrom, l.validUntil, cairoDay)))
      .toList();
  list.sort((a, b) => _compareByWeekdayTimeOrder(a, b, (l) => l.weekday));
  return list;
}

/// Regular vespers & praise services. Weekly ones (no date) are listed when
/// inside their `[validFrom, validUntil]` Cairo window (or always when [now]
/// is null); with [now], a one-off dated one is listed from its Cairo day on
/// and, after that day, only while it is still running past midnight.
List<Liturgy> vespersAndPraise(Iterable<Liturgy> all, {DateTime? now}) {
  final cairoDay = now == null ? null : CairoTime.fromInstant(now);
  final list = all
      .where((l) =>
          l.seasonKey == null &&
          (l.type == 'vespers' || l.type == 'praise') &&
          (now == null ||
              (l.date != null
                  ? isDatedLiturgyCurrent(l, now)
                  : isWithinValidityDates(l.validFrom, l.validUntil, cairoDay!))))
      .toList();
  list.sort((a, b) => _compareByWeekdayTimeOrder(a, b, (l) => l.weekday));
  return list;
}

int? _effectiveWeekday(Liturgy l) => l.date != null ? CairoTime.calendarDate(l.date!).weekday : l.weekday;

/// Vespers & praise services filtered for [tab]. Weekly services match
/// `weekday`; dated one-offs derive their weekday from `CairoTime.calendarDate(date)`.
List<Liturgy> vespersAndPraiseForTab(Iterable<Liturgy> all, ScheduleTab tab, {DateTime? now}) {
  final base = vespersAndPraise(all, now: now);
  final days = scheduleTabWeekdays[tab]!;
  final list = tab == ScheduleTab.all
      ? List<Liturgy>.of(base)
      : [
          for (final l in base)
            if (_effectiveWeekday(l) case final wd? when days.contains(wd)) l,
        ];
  list.sort((a, b) => _compareByWeekdayTimeOrder(a, b, _effectiveWeekday));
  return list;
}

DateTime _cairoToday(DateTime now) {
  final t = CairoTime.startOfDay(CairoTime.fromInstant(now));
  return DateTime(t.year, t.month, t.day);
}

/// Is the dated one-off [l] still listed at [now]? From its Cairo day on;
/// before that day only while its occurrence (which may cross midnight, see
/// [buildLiturgyOccurrence]) has not ended yet.
bool isDatedLiturgyCurrent(Liturgy l, DateTime now) {
  final d = CairoTime.calendarDate(l.date!);
  if (!d.isBefore(_cairoToday(now))) return true;
  final o = buildLiturgyOccurrence(l, CairoTime.at(d.year, d.month, d.day), 0);
  return o != null && o.end.isAfter(now);
}

/// Standalone one-off services (a dated liturgy that belongs to no season,
/// e.g. New Year's Eve or a feast), excluding vespers / praise which have
/// their own section, from the Cairo day of [now] on (and a previous-day one
/// while it is still running past midnight). Sorted by date, start time,
/// then order.
List<Liturgy> upcomingSpecialLiturgies(Iterable<Liturgy> all, DateTime now) {
  final list = all
      .where((l) =>
          l.seasonKey == null &&
          l.date != null &&
          l.type != 'vespers' &&
          l.type != 'praise' &&
          isDatedLiturgyCurrent(l, now))
      .toList();
  list.sort((a, b) {
    final d = CairoTime.calendarDate(a.date!).compareTo(CairoTime.calendarDate(b.date!));
    return d != 0 ? d : _compareTimeOrder(a, b);
  });
  return list;
}
