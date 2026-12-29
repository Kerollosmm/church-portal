// Deferred-only season mode banner and date-range formatters used by
// `/mass-schedule` and `/search`. Kept out of `season_mode.dart` so eager
// `NextMassCard` (`seasonModeCardLabel`) does not pull them into `main.dart.js`.

import 'cairo_time.dart';
import 'models.dart';
import 'season_mode.dart';
import 'time_format.dart';

String _formatTwoBounds(DateTime start, DateTime end, {required bool arabic}) {
  final sameYear = start.year == end.year;
  final from = sameYear ? formatDayMonth(start, arabic: arabic) : formatDate(start, arabic: arabic);
  final to = sameYear ? formatDayMonth(end, arabic: arabic) : formatDate(end, arabic: arabic);
  return from == to ? from : '$from – $to';
}

String _bannerHeader(List<Season> seasons, {required bool arabic}) {
  final names = joinSeasonNames(seasons, arabic: arabic);
  final range = seasons.length == 1 ? formatSeasonDateRange(seasons.first, arabic: arabic) : '';
  return range.isEmpty ? names : '$names ($range)';
}

String _fullPauseBannerText(List<Season> seasons, {required bool arabic}) {
  final header = _bannerHeader(seasons, arabic: arabic);
  return arabic
      ? '$header: تتوقف جميع القداسات المعتادة خلال هذا الموسم وتُقام صلوات الموسم فقط.'
      : '$header: All regular masses are paused during this season; only seasonal services are held.';
}

String _additiveBannerText(List<Season> seasons, {required bool arabic}) {
  final header = _bannerHeader(seasons, arabic: arabic);
  return arabic
      ? '$header: تُقام صلوات هذا الموسم بجانب جدول القداسات الأسبوعي المعتاد.'
      : '$header: Seasonal services run alongside the regular weekly mass schedule.';
}

String _weekdayShiftBannerText(List<Season> seasons, {required bool arabic}) {
  final header = _bannerHeader(seasons, arabic: arabic);
  final shifted = combinedReplaceWeekdays(seasons);
  final hasDates = seasons.any((s) => !s.replacesRegular && s.replaceDates.isNotEmpty);
  if (shifted.isEmpty) {
    return arabic
        ? '$header: تتغير مواعيد القداسات في أيام محددة، وتستمر القداسات المعتادة في باقي الأيام.'
        : '$header: Mass times shift on selected feast dates, while regular masses continue on other days.';
  }
  final shiftedText = formatWeekdayList(shifted, arabic: arabic);
  final remaining = [
    for (var w = 1; w <= 7; w++)
      if (!shifted.contains(w)) w,
  ];
  final remainingText = remaining.isEmpty ? '' : formatWeekdayList(remaining, arabic: arabic);
  if (arabic) {
    final prep = shifted.length == 1
        ? 'يوم'
        : shifted.length == 2
            ? 'في يومي'
            : isContiguousWeekdays(shifted)
                ? 'من'
                : 'في أيام';
    final datesNote = hasDates ? ' وفي أيام محددة' : '';
    if (remaining.isEmpty) {
      return '$header: تتغير مواعيد القداسات $prep $shiftedText$datesNote ولا تُقام قداسات معتادة.';
    }
    final restSuffix = hasDates ? ' في باقي الأيام' : '';
    return '$header: تتغير مواعيد القداسات $prep $shiftedText$datesNote، وتستمر قداسات $remainingText المعتادة$restSuffix.';
  }
  final datesNoteEn = hasDates ? ' and selected feast dates' : '';
  if (remaining.isEmpty) {
    return '$header: Mass times shift on $shiftedText$datesNoteEn, with no regular masses continuing.';
  }
  final restSuffixEn = hasDates ? ' on other days' : '';
  return '$header: Mass times shift on $shiftedText$datesNoteEn, while regular $remainingText masses continue$restSuffixEn.';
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

/// Contextual Season Mode Banner sentence for `/mass-schedule`, naming the
/// active season(s), inclusive date window, and exact schedule rule.
String seasonModeBannerText(Iterable<Season> activeSeasons, {required bool arabic}) {
  final list = activeSeasons.toList();
  final mode = classifyActiveSeasonsMode(list);
  if (mode == null) return '';
  return switch (mode) {
    SeasonMode.fullPause => _fullPauseBannerText(list, arabic: arabic),
    SeasonMode.weekdayShift => _weekdayShiftBannerText(list, arabic: arabic),
    SeasonMode.additive => _additiveBannerText(list, arabic: arabic),
  };
}
