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

const _modePrecedence = [
  SeasonMode.fullPause,
  SeasonMode.weekdayShift,
  SeasonMode.additive,
];

Set<int> _validWeekdays(Iterable<int> weekdays) =>
    weekdays.where((w) => w >= 1 && w <= 7).toSet();

bool _hasPartialReplacement(Season season, Set<int> distinctWeekdays) =>
    distinctWeekdays.isNotEmpty || season.replaceDates.isNotEmpty;

/// Classifies a single [Season] into [SeasonMode].
SeasonMode classifySeasonMode(Season season) {
  final distinctWeekdays = _validWeekdays(season.replaceWeekdays);
  if (season.replacesRegular || distinctWeekdays.length >= 7) return SeasonMode.fullPause;
  return _hasPartialReplacement(season, distinctWeekdays)
      ? SeasonMode.weekdayShift
      : SeasonMode.additive;
}

/// Classifies a set of currently active [seasons] using precedence:
/// [SeasonMode.fullPause] > [SeasonMode.weekdayShift] > [SeasonMode.additive].
/// Returns `null` when [seasons] is empty.
SeasonMode? classifyActiveSeasonsMode(Iterable<Season> seasons) {
  final modes = seasons.map(classifySeasonMode).toSet();
  return _modePrecedence.cast<SeasonMode?>().firstWhere(modes.contains, orElse: () => null);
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
  final isMidnight = (c.hour | c.minute | c.second | c.millisecond | c.microsecond) == 0;
  return DateTime(c.year, c.month, isMidnight ? c.day - 1 : c.day);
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
  if (liturgy.seasonKey == null) return liturgy.validUntil;
  final parent = _matchOrResolveSeason(liturgy, seasons, season: season, now: now);
  return parent == null ? null : seasonInclusiveEndDate(parent);
}

/// Resolves the active/upcoming parent [Season] for an undated seasonal [liturgy].
Season? resolveLiturgySeason(
  Liturgy liturgy, {
  Iterable<Season> seasons = const [],
  Season? season,
  DateTime? now,
}) {
  if (liturgy.seasonKey == null) return null;
  return _matchOrResolveSeason(liturgy, seasons, season: season, now: now);
}

Season? _matchOrResolveSeason(
  Liturgy liturgy,
  Iterable<Season> seasons, {
  Season? season,
  DateTime? now,
}) {
  if (season != null && season.key == liturgy.seasonKey) return season;
  return _resolveParentSeason(liturgy, seasons, now: now);
}

T? _firstOrNull<T>(Iterable<T> items) => items.isEmpty ? null : items.first;

int _compareSeasonStart(Season a, Season b) =>
    (a.startsAt ?? DateTime(9999)).compareTo(b.startsAt ?? DateTime(9999));

Season? _firstUpcomingSeason(Iterable<Season> matching, DateTime now) {
  final upcoming = matching.where((s) => !seasonEndedBeforeToday(s, now)).toList()
    ..sort(_compareSeasonStart);
  return _firstOrNull(upcoming);
}

Season? _resolveParentSeason(Liturgy liturgy, Iterable<Season> seasons, {DateTime? now}) {
  final key = liturgy.seasonKey;
  final matching = seasons.where((s) => s.active && s.key == key).toList();
  if (matching.isEmpty) return null;
  if (now == null) return matching.first;
  return _firstOrNull(matching.where((s) => isSeasonActiveAt(s, now))) ??
      _firstUpcomingSeason(matching, now);
}

List<int> _sortedDistinctWeekdays(Iterable<int> weekdays) =>
    _validWeekdays(weekdays).toList()..sort();

bool _isContiguous(List<int> sorted) =>
    sorted.length >= 3 && sorted.last - sorted.first == sorted.length - 1;

List<int> _combinedReplaceWeekdays(Iterable<Season> seasons) => _sortedDistinctWeekdays(
      seasons.where((s) => !s.replacesRegular).expand((s) => s.replaceWeekdays),
    );

class _SeasonFormatter {
  const _SeasonFormatter({required this.arabic});

  final bool arabic;

  String formatContiguousWeekdays(List<int> sorted) {
    final first = weekdayName(sorted.first, arabic: arabic);
    final last = weekdayName(sorted.last, arabic: arabic);
    return arabic ? '$first إلى $last' : '$first to $last';
  }

  String joinWeekdayNames(List<String> names) {
    if (arabic) return names.join(' و');
    if (names.length == 2) return '${names[0]} and ${names[1]}';
    return '${names.sublist(0, names.length - 1).join(', ')}, and ${names.last}';
  }

  String formatTwoBounds(DateTime start, DateTime end) {
    final sameYear = start.year == end.year;
    final from = sameYear ? formatDayMonth(start, arabic: arabic) : formatDate(start, arabic: arabic);
    final to = sameYear ? formatDayMonth(end, arabic: arabic) : formatDate(end, arabic: arabic);
    return from == to ? from : '$from – $to';
  }

  String pickSeasonName(Season s) {
    final primary = arabic ? s.nameAr : s.nameEn;
    final fallback = arabic ? s.nameEn : s.nameAr;
    return primary.isNotEmpty ? primary : fallback;
  }

  String joinSeasonNames(Iterable<Season> seasons) =>
      seasons.map(pickSeasonName).where((n) => n.isNotEmpty).join(arabic ? '، ' : ', ');

  String fullPauseCardLabel(List<Season> seasons) {
    final names = joinSeasonNames(seasons);
    return arabic ? '$names — تتوقف القداسات المعتادة' : '$names — Regular masses paused';
  }

  String additiveCardLabel(List<Season> seasons) {
    final names = joinSeasonNames(seasons);
    return arabic ? '$names — بجانب القداسات المعتادة' : '$names — Alongside regular masses';
  }

  String weekdayShiftCardLabel(List<Season> seasons) {
    final names = joinSeasonNames(seasons);
    final shifted = _combinedReplaceWeekdays(seasons);
    if (shifted.isEmpty) {
      return arabic ? '$names — تتغير بعض الأيام المعتادة' : '$names — Selected days shifted';
    }
    final daysText = formatWeekdayList(shifted, arabic: arabic);
    return arabic ? '$names — جدول موسمي ($daysText)' : '$names — Shifted schedule ($daysText)';
  }

  String bannerHeader(List<Season> seasons) {
    final names = joinSeasonNames(seasons);
    final range = seasons.length == 1 ? formatSeasonDateRange(seasons.first, arabic: arabic) : '';
    return range.isEmpty ? names : '$names ($range)';
  }

  String fullPauseBannerText(List<Season> seasons) {
    final header = bannerHeader(seasons);
    return arabic
        ? '$header: تتوقف جميع القداسات المعتادة خلال هذا الموسم وتُقام صلوات الموسم فقط.'
        : '$header: All regular masses are paused during this season; only seasonal services are held.';
  }

  String additiveBannerText(List<Season> seasons) {
    final header = bannerHeader(seasons);
    return arabic
        ? '$header: تُقام صلوات هذا الموسم بجانب جدول القداسات الأسبوعي المعتاد.'
        : '$header: Seasonal services run alongside the regular weekly mass schedule.';
  }

  String weekdayShiftBannerText(List<Season> seasons) {
    final header = bannerHeader(seasons);
    final shifted = _combinedReplaceWeekdays(seasons);
    if (shifted.isEmpty) {
      return arabic
          ? '$header: تتغير مواعيد القداسات في أيام محددة، وتستمر القداسات المعتادة في باقي الأيام.'
          : '$header: Mass times shift on selected feast dates, while regular masses continue on other days.';
    }
    final shiftedText = formatWeekdayList(shifted, arabic: arabic);
    final remaining = List.generate(7, (i) => i + 1).where((w) => !shifted.contains(w));
    final remainingText = formatWeekdayList(remaining, arabic: arabic);
    if (arabic) {
      final prep = _isContiguous(shifted) ? 'من' : 'في أيام';
      return '$header: تتغير مواعيد القداسات $prep $shiftedText، وتستمر قداسات $remainingText المعتادة.';
    }
    return '$header: Mass times shift on $shiftedText, while regular $remainingText masses continue.';
  }
}

/// Formats ISO weekdays (`1=Mon .. 7=Sun`) into a readable Arabic or English
/// phrase (e.g. `الاثنين إلى الجمعة` / `Monday to Friday`, `السبت والأحد` /
/// `Saturday and Sunday`).
String formatWeekdayList(Iterable<int> weekdays, {required bool arabic}) {
  final sorted = _sortedDistinctWeekdays(weekdays);
  if (sorted.isEmpty) return '';
  if (sorted.length == 1) return weekdayName(sorted.first, arabic: arabic);
  final fmt = _SeasonFormatter(arabic: arabic);
  if (_isContiguous(sorted)) return fmt.formatContiguousWeekdays(sorted);
  final names = sorted.map((w) => weekdayName(w, arabic: arabic)).toList();
  return fmt.joinWeekdayNames(names);
}

/// Formats a season's inclusive date window in Arabic or English, omitting the
/// year when both bounds fall in the same year and omitting the range when
/// unbounded.
String formatSeasonDateRange(Season season, {required bool arabic}) {
  final start = season.startsAt == null ? null : CairoTime.calendarDate(season.startsAt!);
  final end = seasonInclusiveEndDate(season);
  if (start != null && end != null) return _SeasonFormatter(arabic: arabic).formatTwoBounds(start, end);
  final single = start ?? end;
  return single == null ? '' : formatDayMonth(single, arabic: arabic);
}

/// Concise, mode-specific badge label for `NextMassCard` showing the active
/// season name(s) and how they affect regular masses.
String seasonModeCardLabel(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  final fmt = _SeasonFormatter(arabic: arabic);
  return switch (mode) {
    SeasonMode.fullPause => fmt.fullPauseCardLabel(list),
    SeasonMode.weekdayShift => fmt.weekdayShiftCardLabel(list),
    SeasonMode.additive => fmt.additiveCardLabel(list),
  };
}

/// Contextual Season Mode Banner sentence for `/mass-schedule`, naming the
/// active season(s), inclusive date window, and exact schedule rule.
String seasonModeBannerText(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  final fmt = _SeasonFormatter(arabic: arabic);
  return switch (mode) {
    SeasonMode.fullPause => fmt.fullPauseBannerText(list),
    SeasonMode.weekdayShift => fmt.weekdayShiftBannerText(list),
    SeasonMode.additive => fmt.additiveBannerText(list),
  };
}
