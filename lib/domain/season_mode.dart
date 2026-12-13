import 'cairo_time.dart';
import 'models.dart';
import 'season_schedule.dart';
import 'time_format.dart';

/// How an active liturgical season interacts with the regular weekly schedule.
enum SeasonMode {
  /// Replaces all regular masses for the duration of the season (e.g. Holy Week).
  fullPause,

  /// Replaces regular masses on specific weekdays or dates while regular masses
  /// continue on the remaining days (e.g. Great Lent Mon–Fri).
  weekdayShift,

  /// Runs alongside the regular weekly mass schedule (e.g. an evening revival).
  additive,
}

/// Classifies a single [Season] into [SeasonMode].
SeasonMode classifySeasonMode(Season season) {
  if (season.replacesRegular) return SeasonMode.fullPause;
  final distinctWeekdays = {
    for (final w in season.replaceWeekdays)
      if (w >= 1 && w <= 7) w,
  };
  if (distinctWeekdays.length >= 7) return SeasonMode.fullPause;
  if (distinctWeekdays.isNotEmpty || season.replaceDates.isNotEmpty) {
    return SeasonMode.weekdayShift;
  }
  return SeasonMode.additive;
}

/// Classifies a set of currently active [seasons] using precedence:
/// [SeasonMode.fullPause] > [SeasonMode.weekdayShift] > [SeasonMode.additive].
/// Returns `null` when [seasons] is empty.
SeasonMode? classifyActiveSeasonsMode(Iterable<Season> seasons) {
  SeasonMode? mode;
  for (final s in seasons) {
    final m = classifySeasonMode(s);
    if (m == SeasonMode.fullPause) return SeasonMode.fullPause;
    if (m == SeasonMode.weekdayShift || mode == null) mode = m;
  }
  return mode;
}

/// Inclusive Cairo calendar end date derived from a season's half-open
/// `[startsAt, endsAt)` window.
///
/// Exact Cairo midnight (`00:00:00.000`) belongs to the end of the previous
/// Cairo calendar day; any later time on that day keeps that calendar day.
DateTime? seasonInclusiveEndDate(Season season) {
  final end = season.endsAt;
  if (end == null) return null;
  final c = CairoTime.fromInstant(end);
  final exactMidnight =
      c.hour == 0 && c.minute == 0 && c.second == 0 && c.millisecond == 0 && c.microsecond == 0;
  return exactMidnight ? DateTime(c.year, c.month, c.day - 1) : DateTime(c.year, c.month, c.day);
}

/// Calendar / reminder recurrence upper bound for [liturgy].
///
/// - Dated one-off services (`date != null`) are not recurring -> `null`.
/// - Regular weekly liturgies (`seasonKey == null`) use `liturgy.validUntil`.
/// - Undated seasonal liturgies (`seasonKey != null && date == null`) inherit
///   the inclusive end date of their active parent [Season].
DateTime? liturgyRecurUntil(
  Liturgy liturgy, {
  Iterable<Season> seasons = const [],
  Season? season,
  DateTime? now,
}) {
  if (liturgy.date != null) return null;
  final key = liturgy.seasonKey;
  if (key == null) return liturgy.validUntil;
  if (season != null && season.key == key) return seasonInclusiveEndDate(season);
  final parent = _resolveParentSeason(key, seasons, now: now);
  return parent == null ? null : seasonInclusiveEndDate(parent);
}

Season? _resolveParentSeason(String key, Iterable<Season> seasons, {DateTime? now}) {
  final matching = [for (final s in seasons) if (s.active && s.key == key) s];
  if (matching.isEmpty) return null;
  if (now != null) {
    for (final s in matching) {
      if (isSeasonActiveAt(s, now)) return s;
    }
    final upcoming = [for (final s in matching) if (!seasonEndedBeforeToday(s, now)) s];
    if (upcoming.isNotEmpty) {
      upcoming.sort((a, b) => (a.startsAt ?? DateTime(9999)).compareTo(b.startsAt ?? DateTime(9999)));
      return upcoming.first;
    }
    return null;
  }
  return matching.first;
}

List<int> _sortedDistinctWeekdays(Iterable<int> weekdays) {
  final set = {
    for (final w in weekdays)
      if (w >= 1 && w <= 7) w,
  };
  return set.toList()..sort();
}

bool _isContiguous(List<int> sorted) {
  if (sorted.length < 3) return false;
  for (var i = 1; i < sorted.length; i++) {
    if (sorted[i] != sorted[i - 1] + 1) return false;
  }
  return true;
}

/// Formats ISO weekdays (`1=Mon .. 7=Sun`) into a readable Arabic or English
/// phrase (e.g. `الاثنين إلى الجمعة` / `Monday to Friday`, `السبت والأحد` /
/// `Saturday and Sunday`).
String formatWeekdayList(Iterable<int> weekdays, {required bool arabic}) {
  final sorted = _sortedDistinctWeekdays(weekdays);
  if (sorted.isEmpty) return '';
  if (sorted.length == 1) return weekdayName(sorted.first, arabic: arabic);
  if (_isContiguous(sorted)) {
    final first = weekdayName(sorted.first, arabic: arabic);
    final last = weekdayName(sorted.last, arabic: arabic);
    return arabic ? '$first إلى $last' : '$first to $last';
  }
  final names = [for (final w in sorted) weekdayName(w, arabic: arabic)];
  if (arabic) return names.join(' و');
  if (names.length == 2) return '${names[0]} and ${names[1]}';
  return '${names.sublist(0, names.length - 1).join(', ')}, and ${names.last}';
}

/// Formats a season's inclusive date window in Arabic or English, omitting the
/// year when both bounds fall in the same year and omitting the range when
/// unbounded.
String formatSeasonDateRange(Season season, {required bool arabic}) {
  final start = season.startsAt != null ? CairoTime.calendarDate(season.startsAt!) : null;
  final end = seasonInclusiveEndDate(season);
  if (start == null && end == null) return '';
  if (start != null && end != null) {
    final sameYear = start.year == end.year;
    final from = sameYear ? formatDayMonth(start, arabic: arabic) : formatDate(start, arabic: arabic);
    final to = sameYear ? formatDayMonth(end, arabic: arabic) : formatDate(end, arabic: arabic);
    return from == to ? from : '$from – $to';
  }
  final single = start ?? end!;
  return formatDayMonth(single, arabic: arabic);
}

String _pickSeasonName(Season s, {required bool arabic}) {
  if (arabic) return s.nameAr.isNotEmpty ? s.nameAr : s.nameEn;
  return s.nameEn.isNotEmpty ? s.nameEn : s.nameAr;
}

String _joinSeasonNames(Iterable<Season> seasons, {required bool arabic}) =>
    seasons.map((s) => _pickSeasonName(s, arabic: arabic)).where((n) => n.isNotEmpty).join(arabic ? '، ' : ', ');

List<int> _combinedReplaceWeekdays(Iterable<Season> seasons) => _sortedDistinctWeekdays(
      seasons.where((s) => !s.replacesRegular).expand((s) => s.replaceWeekdays),
    );

/// Concise, mode-specific badge label for `NextMassCard` showing the active
/// season name(s) and how they affect regular masses.
String seasonModeCardLabel(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  final names = _joinSeasonNames(list, arabic: arabic);
  switch (mode) {
    case SeasonMode.fullPause:
      return arabic ? '$names — تتوقف القداسات المعتادة' : '$names — Regular masses paused';
    case SeasonMode.weekdayShift:
      final shifted = _combinedReplaceWeekdays(list);
      if (shifted.isEmpty) {
        return arabic ? '$names — تتغير بعض الأيام المعتادة' : '$names — Selected days shifted';
      }
      final daysText = formatWeekdayList(shifted, arabic: arabic);
      return arabic ? '$names — جدول موسمي ($daysText)' : '$names — Shifted schedule ($daysText)';
    case SeasonMode.additive:
      return arabic ? '$names — بجانب القداسات المعتادة' : '$names — Alongside regular masses';
  }
}

/// Contextual Season Mode Banner sentence for `/mass-schedule`, naming the
/// active season(s), inclusive date window, and exact schedule rule.
String seasonModeBannerText(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  final names = _joinSeasonNames(list, arabic: arabic);
  final range = list.length == 1 ? formatSeasonDateRange(list.first, arabic: arabic) : '';
  final header = range.isEmpty ? names : '$names ($range)';
  switch (mode) {
    case SeasonMode.fullPause:
      return arabic
          ? '$header: تتوقف جميع القداسات المعتادة خلال هذا الموسم وتُقام صلوات الموسم فقط.'
          : '$header: All regular masses are paused during this season; only seasonal services are held.';
    case SeasonMode.weekdayShift:
      final shifted = _combinedReplaceWeekdays(list);
      if (shifted.isEmpty) {
        return arabic
            ? '$header: تتغير مواعيد القداسات في أيام محددة، وتستمر القداسات المعتادة في باقي الأيام.'
            : '$header: Mass times shift on selected feast dates, while regular masses continue on other days.';
      }
      final shiftedText = formatWeekdayList(shifted, arabic: arabic);
      final remaining = [for (var w = 1; w <= 7; w++) if (!shifted.contains(w)) w];
      final remainingText = formatWeekdayList(remaining, arabic: arabic);
      if (arabic) {
        final prep = _isContiguous(shifted) ? 'من' : 'في أيام';
        return '$header: تتغير مواعيد القداسات $prep $shiftedText، وتستمر قداسات $remainingText المعتادة.';
      }
      return '$header: Mass times shift on $shiftedText, while regular $remainingText masses continue.';
    case SeasonMode.additive:
      return arabic
          ? '$header: تُقام صلوات هذا الموسم بجانب جدول القداسات الأسبوعي المعتاد.'
          : '$header: Seasonal services run alongside the regular weekly mass schedule.';
  }
}
