part of 'assistant_context.dart';

void _appendSeasonSummary(StringBuffer b, AssistantPromptData d) {
  if (!d.features.enabled(Sections.schedule)) return;
  // The active season first (ADR-042), so organisational questions in a
  // busy season (Holy Week prayers, Lakan, revival nights) are answered
  // from its schedule below.
  final activeSeasons = [
    for (final s in d.seasons)
      if (isSeasonActiveAt(s, d.now)) s,
  ];
  if (activeSeasons.isNotEmpty) {
    final activeText = activeSeasons.map((s) => '${_bi(s.nameAr, s.nameEn)} (${_formatSeasonBounds(s)})').join('; ');
    b.writeln('Current church season: $activeText. '
        'For questions about today\'s or this week\'s prayers, use that season\'s schedule under "Holy seasons" first.');
  } else {
    b.writeln('Current church season: none (لا يوجد موسم جاري حاليًا).');
  }
  _appendNextUpcomingSeason(b, d);
}

void _appendNextUpcomingSeason(StringBuffer b, AssistantPromptData d) {
  final next = nextUpcomingSeason(d.seasons, d.now);
  if (next == null) {
    b.writeln('Next upcoming season: none announced (لا يوجد موسم قادم مُعلن حاليًا).');
    return;
  }
  final cairoNow = CairoTime.fromInstant(d.now);
  final startCal = CairoTime.calendarDate(next.startsAt!);
  final todayCal = DateTime(cairoNow.year, cairoNow.month, cairoNow.day);
  final days = DateTime.utc(startCal.year, startCal.month, startCal.day)
      .difference(DateTime.utc(todayCal.year, todayCal.month, todayCal.day))
      .inDays;
  final bound = _seasonDateBound(next.startsAt!);
  final when = days == 0 ? 'starts today $bound (in 0 days)' : 'starts $bound (in $days ${days == 1 ? 'day' : 'days'})';
  b.writeln('Next upcoming season: ${_bi(next.nameAr, next.nameEn)}, $when.');
}

String _formatSeasonBounds(Season s) {
  final start = s.startsAt != null ? _seasonDateBound(s.startsAt!) : 'open';
  final end = s.endsAt != null ? _seasonDateBound(s.endsAt!) : 'open';
  return '$start -> $end';
}

String _seasonDateBound(DateTime instant) {
  final c = CairoTime.fromInstant(instant);
  final ymd = _ymd(c);
  final hhmm = c.hour * 60 + c.minute;
  if (hhmm == 0 || hhmm == 23 * 60 + 59) return ymd;
  final hh = c.hour.toString().padLeft(2, '0');
  final mm = c.minute.toString().padLeft(2, '0');
  return '$ymd $hh:$mm';
}

/// Services for today and the next 7 days resolved with the exact same logic
/// as the Home "Next service" card and `/mass-schedule` (ADR-050, ADR-114).
void _appendUpcomingDaysSchedule(StringBuffer b, AssistantPromptData data, tz.TZDateTime cairoNow) {
  final today = CairoTime.startOfDay(cairoNow);
  final announced = announcedSeasonsAt(data.seasons, data.now);
  b
    ..writeln()
    ..writeln('## Services today and the next 7 days (exactly as the website shows them)');
  for (var k = 0; k <= 7; k++) {
    final day = CairoTime.at(today.year, today.month, today.day + k);
    _appendDaySchedule(b, data, announced, cairoNow, today, day);
  }
}

void _appendDaySchedule(
  StringBuffer b,
  AssistantPromptData data,
  List<Season> seasons,
  tz.TZDateTime cairoNow,
  tz.TZDateTime today,
  tz.TZDateTime d,
) {
  final k = DateTime.utc(d.year, d.month, d.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;
  final occ = occurrencesForDay(liturgies: data.liturgies, seasons: seasons, day: d, dayOffset: k, now: cairoNow);
  // A service of the evening before that runs past midnight (the home card
  // shows it; CodeRabbit on PR #45): today only while it is still on
  // (Sentry on PR #45), future days as the previous night's service ending after midnight.
  final prev = CairoTime.at(d.year, d.month, d.day - 1);
  final ongoing = occurrencesForDay(liturgies: data.liturgies, seasons: seasons, day: prev, dayOffset: k - 1, now: cairoNow)
      .where((o) => o.end.isAfter(d) && (k > 0 || o.end.isAfter(cairoNow)))
      .toList();
  final off = regularSupersededOn(liturgies: data.liturgies, seasons: seasons, day: d, now: cairoNow);
  final prefix = _dayLabelPrefix(d, today);
  final name = '$prefix${_ymd(d)} (${weekdayNamesEn[d.weekday]})';
  final opts = data.features.programOptions;
  if (occ.isEmpty && ongoing.isEmpty) {
    b.writeln('- $name: no services listed.');
  }
  for (final o in ongoing) {
    final endHm = '${o.end.hour.toString().padLeft(2, '0')}:${o.end.minute.toString().padLeft(2, '0')}';
    b.writeln('- $name: [${k == 0 ? 'ONGOING' : 'CONTINUES'} from the evening before, until ${formatTimeLatin(endHm)}] '
        '${_unconfirmedTag(o.liturgy.sample, data.assistant)}${_liturgyLine(o.liturgy, opts)}');
  }
  for (final o in occ) {
    b.writeln('- $name: ${_unconfirmedTag(o.liturgy.sample, data.assistant)}${_liturgyLine(o.liturgy, opts)}');
  }
  if (off.isNotEmpty) {
    b.writeln('- $name, NOT held (the season replaces them): '
        '${off.map((l) => '${_bi(l.nameAr, l.nameEn)} ${formatRangeLatin(l.start, l.end)}').join('; ')}');
  }
}

String _dayLabelPrefix(tz.TZDateTime d, tz.TZDateTime today) {
  final k = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  if (k == 0) return 'Today ';
  if (k == 1) return 'Tomorrow ';
  return '';
}
