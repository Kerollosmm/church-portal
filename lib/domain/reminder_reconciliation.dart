// Pure-Dart live schedule occurrence computation and reminder reconciliation
// in Africa/Cairo wall-clock time.

import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'features.dart';
import 'models.dart';
import 'notify_plan.dart';
import 'reminders.dart';
import 'schedule.dart';
import 'today.dart';

/// Computes liturgy occurrences for up to 60 days in Cairo time.
///
/// Passes `includeUnannounced: true` so every active (`s.active == true`)
/// season is evaluated against each future day's window and exact service start
/// time while inactive drafts (`s.active == false`) remain ignored.
List<LiturgyOccurrence> computeLiturgyOccurrences(
  List<Liturgy> liturgies,
  List<Season> seasons,
  tz.TZDateTime cNow,
) =>
    occurrencesForDayRange(
      liturgies: liturgies,
      seasons: seasons,
      startDay: cNow,
      dayCount: 60,
      startOffset: 0,
      now: cNow,
      includeUnannounced: true,
    );

/// Computes meeting occurrences for up to 60 days in Cairo time.
List<MeetingOccurrence> computeMeetingOccurrences(
  List<Meeting> meetings,
  tz.TZDateTime cNow,
) {
  final list = <MeetingOccurrence>[];
  for (final m in meetings) {
    if (m.weekday == null) continue;
    for (var d = 0; d < 60; d++) {
      final targetDay = CairoTime.at(cNow.year, cNow.month, cNow.day + d);
      if (m.weekday == targetDay.weekday &&
          isWithinValidityDates(m.validFrom, m.validUntil, targetDay)) {
        final sMin = parseHm(m.start) ?? 0;
        final eMin = parseHm(m.end) ?? (sMin + 60);
        list.add(MeetingOccurrence(
          m,
          CairoTime.at(targetDay.year, targetDay.month, targetDay.day, sMin),
          CairoTime.at(targetDay.year, targetDay.month, targetDay.day, eMin),
          d,
        ));
      }
    }
  }
  return list;
}

/// Live reconciliation output combining [reconcileReminders] classification with
/// metadata distinguishing paused meetings from superseded/removed schedules.
class LiveReminderReconciliation {
  final ReconciledReminders reconciled;

  /// Reminder IDs (`Reminder.id`) whose meeting occurrence is paused by a
  /// seasonal preset (`hideMeetings`) or by `Sections.meetings` being disabled.
  final Set<String> pausedReminderIds;

  /// Reminder IDs (`Reminder.id`) whose liturgy was superseded by an active
  /// season (e.g. Holy Week) or removed from the live schedule.
  final Set<String> supersededReminderIds;

  const LiveReminderReconciliation({
    required this.reconciled,
    this.pausedReminderIds = const {},
    this.supersededReminderIds = const {},
  });

  bool isPaused(Reminder r) => pausedReminderIds.contains(r.id);
  bool isSuperseded(Reminder r) => supersededReminderIds.contains(r.id);
}

bool _liturgyMatchesKey(Liturgy liturgy, String eventKey) =>
    liturgy.id == eventKey || 'lit-${liturgy.id}' == eventKey;

bool _meetingMatchesKey(Meeting meeting, String eventKey) =>
    meeting.id == eventKey || 'meeting-${meeting.id}' == eventKey;

bool _dayEventMatchesKey(DayEvent event, String eventKey) =>
    event.id == eventKey || 'day-${event.id}' == eventKey;

bool _seasonReplacesDay(List<Season> seasons, tz.TZDateTime day) {
  final dayStart = CairoTime.at(day.year, day.month, day.day);
  return activeSeasonsAt(seasons, day).any((s) => s.replacesOn(dayStart));
}

/// Constructs the live `currentOccurrences` map from live [liturgies],
/// [seasons], [meetings], and [features] in Africa/Cairo time and reconciles
/// [reminders] via [reconcileReminders].
LiveReminderReconciliation reconcileLiveReminders({
  required List<Reminder> reminders,
  required DateTime now,
  required List<Liturgy> liturgies,
  required List<Season> seasons,
  required List<Meeting> meetings,
  required FeatureSettings features,
  bool liturgiesLoaded = true,
  bool meetingsLoaded = true,
}) {
  if (reminders.isEmpty) {
    return const LiveReminderReconciliation(
      reconciled: ReconciledReminders(
        items: [],
        kept: [],
        moved: [],
        changed: [],
        expired: [],
      ),
    );
  }

  CairoTime.ensureInitialized();
  final cNow = CairoTime.fromInstant(now);
  final windowStartIso = isoDate(cNow);
  final windowEndIso = isoDate(CairoTime.at(cNow.year, cNow.month, cNow.day + 59));
  bool inWindow(String iso) =>
      iso.compareTo(windowStartIso) >= 0 && iso.compareTo(windowEndIso) <= 0;

  final liturgyOccurrences = computeLiturgyOccurrences(liturgies, seasons, cNow);
  final meetingOccurrences = computeMeetingOccurrences(meetings, cNow);

  final currentOccurrences = <String, DateTime>{};
  final pausedReminderIds = <String>{};
  final supersededReminderIds = <String>{};

  for (final r in reminders) {
    final compositeKey = '${r.eventKey}:${r.occurrence ?? 'all'}';
    final targetStartsAt = r.every ? r.nextStartsAt(now) : r.startsAt;
    final cTarget = CairoTime.fromInstant(targetStartsAt);
    final targetIso = r.every ? isoDate(cTarget) : (r.occurrence ?? isoDate(cTarget));

    if (r.eventKey.startsWith('lit-')) {
      final matchingSameDay = liturgyOccurrences
          .where((o) => isoDate(o.start) == targetIso && _liturgyMatchesKey(o.liturgy, r.eventKey))
          .toList();

      if (matchingSameDay.isNotEmpty) {
        currentOccurrences[compositeKey] = matchingSameDay.first.start;
        continue;
      }

      // If a one-off dated liturgy moved to a different future date, report it as moved.
      if (!r.every) {
        final movedDated = liturgyOccurrences
            .where((o) =>
                o.liturgy.date != null &&
                _liturgyMatchesKey(o.liturgy, r.eventKey) &&
                o.start.isAfter(now))
            .toList();
        if (movedDated.isNotEmpty) {
          currentOccurrences[compositeKey] = movedDated.first.start;
          continue;
        }
      }

      final seasonReplaced = _seasonReplacesDay(seasons, cTarget);
      if (inWindow(targetIso) && (liturgiesLoaded || seasonReplaced)) {
        // Superseded by a season (e.g. Holy Week) or removed from the schedule.
        if (!r.isExpired(now)) {
          supersededReminderIds.add(r.id);
        }
      } else if (!r.isExpired(now)) {
        // Liturgies have not loaded yet (and no replacing season covers the day),
        // or the reminder is beyond our 60-day horizon: keep as scheduled.
        currentOccurrences[compositeKey] = targetStartsAt;
      }
    } else if (r.eventKey.startsWith('meeting-')) {
      final meetingsPaused = !features.effectiveAt(targetStartsAt).enabled(Sections.meetings) ||
          isMeetingsPausedAt(targetStartsAt, preset: features.seasonPreset);
      if (meetingsPaused) {
        if (!r.isExpired(now)) {
          pausedReminderIds.add(r.id);
        }
        continue;
      }

      final matchingSameDay = meetingOccurrences
          .where((m) => isoDate(m.start) == targetIso && _meetingMatchesKey(m.meeting, r.eventKey))
          .toList();
      if (matchingSameDay.isNotEmpty) {
        currentOccurrences[compositeKey] = matchingSameDay.first.start;
        continue;
      }

      // Resolve the selected occurrence directly from the meeting definition
      // before considering another upcoming occurrence as a move, so an
      // unchanged past one-off (e.g. Nov 6 reconciled on Nov 7) preserves its
      // expiry instead of matching next week's occurrence (Nov 13).
      final selectedMeetingDay = CairoTime.at(cTarget.year, cTarget.month, cTarget.day);
      final selectedOccurrence = meetings
          .where((m) =>
              _meetingMatchesKey(m, r.eventKey) &&
              m.weekday == selectedMeetingDay.weekday &&
              isWithinValidityDates(m.validFrom, m.validUntil, selectedMeetingDay))
          .toList();
      if (selectedOccurrence.isNotEmpty) {
        final sMin = parseHm(selectedOccurrence.first.start) ?? 0;
        currentOccurrences[compositeKey] = CairoTime.at(
          selectedMeetingDay.year,
          selectedMeetingDay.month,
          selectedMeetingDay.day,
          sMin,
        );
        continue;
      }

      // Only fall back to another upcoming occurrence within the 60-day horizon
      // when the selected occurrence itself is within that horizon (e.g. the
      // meeting's weekday moved).
      if (inWindow(targetIso)) {
        final movedMeeting = meetingOccurrences
            .where((m) => _meetingMatchesKey(m.meeting, r.eventKey) && m.start.isAfter(now))
            .toList();
        if (movedMeeting.isNotEmpty) {
          currentOccurrences[compositeKey] = movedMeeting.first.start;
          continue;
        }
      }

      if (inWindow(targetIso) && meetingsLoaded) {
        // Meeting was removed or its validity window ended.
      } else if (!r.isExpired(now)) {
        // Meetings not loaded yet or beyond 60-day horizon: keep as scheduled.
        currentOccurrences[compositeKey] = targetStartsAt;
      }
    } else if (r.eventKey.startsWith('day-')) {
      final matching = features.dayEvents
          .where((e) => e.visible && _dayEventMatchesKey(e, r.eventKey))
          .toList();
      if (matching.isNotEmpty) {
        final e = matching.first;
        final sMinutes = parseHm(e.start);
        if (sMinutes != null) {
          final parsedRaw = r.occurrence != null ? DateTime.tryParse(r.occurrence!) : null;
          final parsedOcc = parsedRaw == null
              ? null
              : (() {
                  final cal = parsedRaw.isUtc ? CairoTime.calendarDate(parsedRaw) : parsedRaw;
                  return DateTime.utc(cal.year, cal.month, cal.day);
                })();
          final baseDay = (parsedOcc != null &&
                  e.firstDay != null &&
                  e.lastDay != null &&
                  !parsedOcc.isBefore(e.firstDay!) &&
                  !parsedOcc.isAfter(e.lastDay!))
              ? parsedOcc
              : (e.firstDay ?? cTarget);
          currentOccurrences[compositeKey] =
              CairoTime.at(baseDay.year, baseDay.month, baseDay.day, sMinutes);
        } else {
          currentOccurrences[compositeKey] = targetStartsAt;
        }
      }
      // If missing from dayEvents, omit so reconcileReminders marks expired or changed.
    } else {
      // Custom or unrecognized event key: preserve stored schedule unless expired.
      if (!r.isExpired(now)) {
        currentOccurrences[compositeKey] = targetStartsAt;
      }
    }
  }

  final reconciled = reconcileReminders(reminders, currentOccurrences, now);
  return LiveReminderReconciliation(
    reconciled: reconciled,
    pausedReminderIds: pausedReminderIds,
    supersededReminderIds: supersededReminderIds,
  );
}
