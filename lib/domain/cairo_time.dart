import 'package:timezone/timezone.dart' as tz;

import 'cairo_tzdata.dart';

/// All schedule logic runs on Africa/Cairo wall-clock time.
///
/// Egypt alternates between UTC+2 (EET, winter) and UTC+3 (EEST, summer
/// daylight saving: last Friday of April -> last Thursday of October). The
/// generated `Africa/Cairo` record from the `timezone` package carries those
/// rules (`dart run tool/gen_cairo_tz.dart`), so we never hard-code an offset
/// and never ship all ~450 world timezones in `main.dart.js`.
class CairoTime {
  CairoTime._();

  static bool _initialized = false;
  static late tz.Location _cairo;

  static const int _statutoryDstEndYear = 2099;

  static void ensureInitialized() {
    if (_initialized) return;
    tz.initializeDatabase(cairoTzData);
    final extended = _extendStatutoryDst(tz.getLocation('Africa/Cairo'));
    tz.timeZoneDatabase.locations[extended.name] = extended;
    _cairo = extended;
    _initialized = true;
  }

  /// Appends Egypt's statutory Law No. 24 of 2023 DST transitions from the year
  /// after the embedded tzdb table ends through [_statutoryDstEndYear]:
  /// - Spring forward to EEST (+03:00): last Friday of April 00:00 EET (Thu 22:00Z).
  /// - Fall back to EET (+02:00): last Thursday of October 24:00 EEST (Thu 21:00Z).
  static tz.Location _extendStatutoryDst(tz.Location base) {
    final eestIndex = base.zones.indexWhere((z) => z.isDst && z.offset.inMinutes == 180);
    final eetIndex = base.zones.indexWhere((z) => !z.isDst && z.offset.inMinutes == 120);
    if (base.transitionAt.isEmpty || eestIndex < 0 || eetIndex < 0) return base;

    final startYear = DateTime.fromMillisecondsSinceEpoch(base.transitionAt.last, isUtc: true).year + 1;
    if (startYear > _statutoryDstEndYear) return base;

    final transitionAt = List<int>.from(base.transitionAt);
    final transitionZone = List<int>.from(base.transitionZone);
    for (var year = startYear; year <= _statutoryDstEndYear; year++) {
      transitionAt.add(_springDstUtc(year).millisecondsSinceEpoch);
      transitionZone.add(eestIndex);
      transitionAt.add(_fallDstUtc(year).millisecondsSinceEpoch);
      transitionZone.add(eetIndex);
    }
    return tz.Location(base.name, transitionAt, transitionZone, base.zones);
  }

  static DateTime _springDstUtc(int year) {
    final apr30 = DateTime.utc(year, 4, 30);
    final lastFriday = 30 - (apr30.weekday - DateTime.friday + 7) % 7;
    return DateTime.utc(year, 4, lastFriday).subtract(const Duration(hours: 2));
  }

  static DateTime _fallDstUtc(int year) {
    final oct31 = DateTime.utc(year, 10, 31);
    final lastThursday = 31 - (oct31.weekday - DateTime.thursday + 7) % 7;
    return DateTime.utc(year, 10, lastThursday, 21);
  }

  static tz.Location get location {
    ensureInitialized();
    return _cairo;
  }

  /// Converts any instant to Cairo wall time.
  static tz.TZDateTime fromInstant(DateTime instant) {
    ensureInitialized();
    return tz.TZDateTime.from(instant, _cairo);
  }

  static DateTime Function()? _clock;

  /// Runs synchronous [action] with a custom [clock] backing [CairoTime.now],
  /// restoring the previous clock on completion (including on error). Intended
  /// for tests exercising omitted-`now` default-clock paths deterministically.
  static T withClock<T>(DateTime Function() clock, T Function() action) {
    final prev = _clock;
    _clock = clock;
    try {
      return action();
    } finally {
      _clock = prev;
    }
  }

  static tz.TZDateTime now() =>
      fromInstant(_clock != null ? _clock!() : DateTime.now());

  /// Builds a Cairo wall-clock moment. Overflowing minutes (e.g. 24:30) roll
  /// into the next day.
  static tz.TZDateTime at(int year, int month, int day, [int minutesOfDay = 0]) {
    ensureInitialized();
    return tz.TZDateTime(_cairo, year, month, day, 0, minutesOfDay);
  }

  /// Cairo midnight at the start of the given Cairo calendar day.
  static tz.TZDateTime startOfDay(tz.TZDateTime t) => at(t.year, t.month, t.day);

  /// Cairo calendar date of a stored date value. Date-only strings parse as
  /// local (non-UTC) DateTimes and keep their y/m/d; UTC instants (e.g.
  /// Firestore Timestamps) are converted to Cairo first.
  static DateTime calendarDate(DateTime d) {
    if (d.isUtc) {
      final c = fromInstant(d);
      return DateTime(c.year, c.month, c.day);
    }
    return DateTime(d.year, d.month, d.day);
  }

  /// Whether [a] and [b] fall on the same Cairo calendar day.
  static bool isSameDay(DateTime a, DateTime b) => calendarDate(a) == calendarDate(b);

  /// Last second (`23:59:59`) of [d]'s inclusive Cairo calendar day, in UTC.
  static DateTime endOfCalendarDayUtc(DateTime d) {
    final cal = calendarDate(d);
    return at(cal.year, cal.month, cal.day + 1).subtract(const Duration(seconds: 1)).toUtc();
  }
}
