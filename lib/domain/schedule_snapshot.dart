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
NextMassPresentation resolveNextMassPresentation(ScheduleSource source, {required DateTime now}) {
  final result = computeNextMass(
    liturgies: source.liturgies,
    seasons: source.seasons,
    now: now,
    includeUnannounced: source.includeUnannounced,
  );
  final next = result.next;
  if (next == null) {
    return NextMassPresentation(result: result, nowParallel: result.alsoRunning(source.opts));
  }
  final parallels = _parallelsAroundNext(source, result, next, now);
  return NextMassPresentation(
    result: result,
    nowParallel: result.alsoRunning(source.opts),
    // One starting later, while the next service runs, is named with its own
    // time («وبعدها ٠٧:٠٠ ص: …»), not «في نفس الوقت» (ADR-053); one already
    // running when it starts stays «في نفس الوقت».
    nextParallelSameTime: [for (final o in parallels) if (!o.start.isAfter(next.start)) o.liturgy],
    nextParallelThen: [for (final o in parallels) if (o.start.isAfter(next.start)) o],
  );
}

/// From that day's real occurrences, so a suppressed or out-of-season service
/// is never named; with the days either side, so a service crossing midnight
/// meets the next day's (ADR-049).
List<LiturgyOccurrence> _parallelsAroundNext(
  ScheduleSource source,
  NextMassResult result,
  LiturgyOccurrence next,
  DateTime now,
) {
  final around = occurrencesAround(
    liturgies: source.liturgies,
    seasons: source.seasons,
    day: next.start,
    dayOffset: next.dayOffset,
    now: now,
    includeUnannounced: source.includeUnannounced,
  );
  // A service the «يُقام الآن» box already names is not repeated under the
  // next one (ADR-054).
  return [
    for (final o in parallelOccurrencesOf(next, around, source.opts))
      if (!result.shownInNowBox(o, source.opts)) o,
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

/// Resolves one Cairo day into the visitor's exact view at [simInstant]:
/// running-now carryover, the day's occurrences, superseded regular services,
/// parallel halls, announcement badges and the next-mass card (ADR-142).
DayScheduleSnapshot resolveDayScheduleSnapshot(
  ScheduleSource source, {
  required tz.TZDateTime day,
  required DateTime simInstant,
  Iterable<Season>? storedSeasons,
}) {
  final dayStart = CairoTime.startOfDay(CairoTime.fromInstant(day));
  final around = _around(source, dayStart, simInstant);
  final ongoing = _ongoingFromPreviousDay(around, dayStart, simInstant);
  final occurrences = occurrencesForDay(
    liturgies: source.liturgies,
    seasons: source.seasons,
    day: dayStart,
    dayOffset: 0,
    now: simInstant,
    includeUnannounced: source.includeUnannounced,
  );
  return DayScheduleSnapshot(
    dayStart: dayStart,
    simInstant: simInstant,
    seasonsInEffect: _seasonsInEffect(source.seasons, dayStart),
    ongoingFromPreviousDay: ongoing,
    occurrences: occurrences,
    supersededRegular: _supersededRegular(source, dayStart, simInstant),
    parallelByOccurrenceKey: _parallelsByKey([...ongoing, ...occurrences], around, source.opts),
    // Judged on the stored season, not a preview copy: «include inactive»
    // forces a disabled season on, and a disabled season is never announced.
    announcedBySeasonId: _announcements(storedSeasons ?? source.seasons, simInstant),
    nextPresentation: resolveNextMassPresentation(source, now: simInstant),
  );
}

List<LiturgyOccurrence> _around(ScheduleSource source, tz.TZDateTime dayStart, DateTime simInstant) =>
    occurrencesAround(
      liturgies: source.liturgies,
      seasons: source.seasons,
      day: dayStart,
      dayOffset: 0,
      now: simInstant,
      includeUnannounced: source.includeUnannounced,
    );

List<Season> _seasonsInEffect(Iterable<Season> seasons, tz.TZDateTime dayStart) =>
    [for (final s in seasons) if (isSeasonActiveOnDay(s, dayStart)) s];

List<Liturgy> _supersededRegular(ScheduleSource source, tz.TZDateTime dayStart, DateTime simInstant) =>
    regularSupersededOn(
      liturgies: source.liturgies,
      seasons: source.seasons,
      day: dayStart,
      now: simInstant,
    );

Map<String, bool> _announcements(Iterable<Season> stored, DateTime simInstant) =>
    {for (final s in stored) s.id: isSeasonAnnounced(s, simInstant)};

List<LiturgyOccurrence> _ongoingFromPreviousDay(
  Iterable<LiturgyOccurrence> around,
  tz.TZDateTime dayStart,
  DateTime simInstant,
) =>
    [
      for (final o in around)
        if (o.start.isBefore(dayStart) && o.end.isAfter(simInstant)) o,
    ];

Map<String, List<LiturgyOccurrence>> _parallelsByKey(
  List<LiturgyOccurrence> shown,
  List<LiturgyOccurrence> around,
  ProgramOptions opts,
) =>
    {for (final o in shown) occurrenceSnapshotKey(o): parallelOccurrencesOf(o, around, opts)};
