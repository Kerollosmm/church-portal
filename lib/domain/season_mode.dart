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

bool _isValidWeekday(int w) => w >= 1 && w <= 7;

Set<int> _validWeekdays(Iterable<int> weekdays) => weekdays.where(_isValidWeekday).toSet();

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
  final key = liturgy.seasonKey;
  if (key == null) return liturgy.validUntil;
  final parent = _matchOrResolveSeason(key, seasons, season: season, now: now);
  return parent == null ? null : seasonInclusiveEndDate(parent);
}

Season? _matchOrResolveSeason(
  String key,
  Iterable<Season> seasons, {
  Season? season,
  DateTime? now,
}) {
  if (season != null && season.key == key) return season;
  return _resolveParentSeason(key, seasons, now: now);
}

T? _firstOrNull<T>(Iterable<T> items) => items.isEmpty ? null : items.first;

int _compareSeasonStart(Season a, Season b) =>
    (a.startsAt ?? DateTime(9999)).compareTo(b.startsAt ?? DateTime(9999));

Season? _firstUpcomingSeason(Iterable<Season> matching, DateTime now) {
  final upcoming = matching.where((s) => !seasonEndedBeforeToday(s, now)).toList()
    ..sort(_compareSeasonStart);
  return _firstOrNull(upcoming);
}

Season? _resolveParentSeason(String key, Iterable<Season> seasons, {DateTime? now}) {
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

String _formatContiguousWeekdays(List<int> sorted, {required bool arabic}) {
  final first = weekdayName(sorted.first, arabic: arabic);
  final last = weekdayName(sorted.last, arabic: arabic);
  return arabic ? '$first إلى $last' : '$first to $last';
}

String _joinWeekdayNames(List<String> names, {required bool arabic}) {
  if (arabic) return names.join(' و');
  if (names.length == 2) return '${names[0]} and ${names[1]}';
  return '${names.sublist(0, names.length - 1).join(', ')}, and ${names.last}';
}

/// Formats ISO weekdays (`1=Mon .. 7=Sun`) into a readable Arabic or English
/// phrase (e.g. `الاثنين إلى الجمعة` / `Monday to Friday`, `السبت والأحد` /
/// `Saturday and Sunday`).
String formatWeekdayList(Iterable<int> weekdays, {required bool arabic}) {
  final sorted = _sortedDistinctWeekdays(weekdays);
  if (sorted.isEmpty) return '';
  if (sorted.length == 1) return weekdayName(sorted.first, arabic: arabic);
  if (_isContiguous(sorted)) return _formatContiguousWeekdays(sorted, arabic: arabic);
  final names = sorted.map((w) => weekdayName(w, arabic: arabic)).toList();
  return _joinWeekdayNames(names, arabic: arabic);
}

String _formatBound(DateTime d, {required bool sameYear, required bool arabic}) =>
    sameYear ? formatDayMonth(d, arabic: arabic) : formatDate(d, arabic: arabic);

String _formatTwoBounds(DateTime start, DateTime end, {required bool arabic}) {
  final sameYear = start.year == end.year;
  final from = _formatBound(start, sameYear: sameYear, arabic: arabic);
  final to = _formatBound(end, sameYear: sameYear, arabic: arabic);
  return from == to ? from : '$from – $to';
}

/// Formats a season's inclusive date window in Arabic or English, omitting the
/// year when both bounds fall in the same year and omitting the range when
/// unbounded.
String formatSeasonDateRange(Season season, {required bool arabic}) {
  final start = season.startsAt == null ? null : CairoTime.calendarDate(season.startsAt!);
  final end = seasonInclusiveEndDate(season);
  if (start != null && end != null) return _formatTwoBounds(start, end, arabic: arabic);
  final single = start ?? end;
  return single == null ? '' : formatDayMonth(single, arabic: arabic);
}

String _pickSeasonName(Season s, {required bool arabic}) {
  final primary = arabic ? s.nameAr : s.nameEn;
  final fallback = arabic ? s.nameEn : s.nameAr;
  return primary.isNotEmpty ? primary : fallback;
}

String _joinSeasonNames(Iterable<Season> seasons, {required bool arabic}) => seasons
    .map((s) => _pickSeasonName(s, arabic: arabic))
    .where((n) => n.isNotEmpty)
    .join(arabic ? '، ' : ', ');

List<int> _combinedReplaceWeekdays(Iterable<Season> seasons) => _sortedDistinctWeekdays(
      seasons.where((s) => !s.replacesRegular).expand((s) => s.replaceWeekdays),
    );

String _fullPauseCardLabel(String names, {required bool arabic}) =>
    arabic ? '$names — تتوقف القداسات المعتادة' : '$names — Regular masses paused';

String _additiveCardLabel(String names, {required bool arabic}) =>
    arabic ? '$names — بجانب القداسات المعتادة' : '$names — Alongside regular masses';

String _weekdayShiftCardLabel(String names, List<Season> seasons, {required bool arabic}) {
  final shifted = _combinedReplaceWeekdays(seasons);
  if (shifted.isEmpty) {
    return arabic ? '$names — تتغير بعض الأيام المعتادة' : '$names — Selected days shifted';
  }
  final daysText = formatWeekdayList(shifted, arabic: arabic);
  return arabic ? '$names — جدول موسمي ($daysText)' : '$names — Shifted schedule ($daysText)';
}

/// Concise, mode-specific badge label for `NextMassCard` showing the active
/// season name(s) and how they affect regular masses.
String seasonModeCardLabel(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  final names = _joinSeasonNames(list, arabic: arabic);
  return switch (mode) {
    SeasonMode.fullPause => _fullPauseCardLabel(names, arabic: arabic),
    SeasonMode.weekdayShift => _weekdayShiftCardLabel(names, list, arabic: arabic),
    SeasonMode.additive => _additiveCardLabel(names, arabic: arabic),
  };
}

String _bannerHeader(List<Season> seasons, {required bool arabic}) {
  final names = _joinSeasonNames(seasons, arabic: arabic);
  final range = seasons.length == 1 ? formatSeasonDateRange(seasons.first, arabic: arabic) : '';
  return range.isEmpty ? names : '$names ($range)';
}

String _fullPauseBannerText(String header, {required bool arabic}) => arabic
    ? '$header: تتوقف جميع القداسات المعتادة خلال هذا الموسم وتُقام صلوات الموسم فقط.'
    : '$header: All regular masses are paused during this season; only seasonal services are held.';

String _additiveBannerText(String header, {required bool arabic}) => arabic
    ? '$header: تُقام صلوات هذا الموسم بجانب جدول القداسات الأسبوعي المعتاد.'
    : '$header: Seasonal services run alongside the regular weekly mass schedule.';

String _feastDatesBannerText(String header, {required bool arabic}) => arabic
    ? '$header: تتغير مواعيد القداسات في أيام محددة، وتستمر القداسات المعتادة في باقي الأيام.'
    : '$header: Mass times shift on selected feast dates, while regular masses continue on other days.';

String _weekdayShiftBannerText(String header, List<Season> seasons, {required bool arabic}) {
  final shifted = _combinedReplaceWeekdays(seasons);
  if (shifted.isEmpty) return _feastDatesBannerText(header, arabic: arabic);
  final shiftedText = formatWeekdayList(shifted, arabic: arabic);
  final remaining = List.generate(7, (i) => i + 1).where((w) => !shifted.contains(w));
  final remainingText = formatWeekdayList(remaining, arabic: arabic);
  if (arabic) {
    final prep = _isContiguous(shifted) ? 'من' : 'في أيام';
    return '$header: تتغير مواعيد القداسات $prep $shiftedText، وتستمر قداسات $remainingText المعتادة.';
  }
  return '$header: Mass times shift on $shiftedText, while regular $remainingText masses continue.';
}

/// Contextual Season Mode Banner sentence for `/mass-schedule`, naming the
/// active season(s), inclusive date window, and exact schedule rule.
String seasonModeBannerText(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  final header = _bannerHeader(list, arabic: arabic);
  return switch (mode) {
    SeasonMode.fullPause => _fullPauseBannerText(header, arabic: arabic),
    SeasonMode.weekdayShift => _weekdayShiftBannerText(header, list, arabic: arabic),
    SeasonMode.additive => _additiveBannerText(header, arabic: arabic),
  };
}
