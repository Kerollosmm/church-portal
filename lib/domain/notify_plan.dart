// Pure Dart domain logic for local notification planning on Android (ADR-058 / PR B).
// Schedules local-owned notification types (verse, Katameros, feasts, reminders).
// All time computations run on Africa/Cairo wall-clock time via CairoTime.

import 'dart:convert';
import 'package:timezone/timezone.dart' as tz;

import 'cairo_time.dart';
import 'coptic_feasts.dart';
import 'daily_verse.dart';
import 'features.dart';
import 'models.dart';
import 'readings.dart';
import 'reminders.dart';
import 'rules.dart' show normalizeDigits;
import 'schedule.dart';
import 'season_verses.dart';
import 'time_format.dart';
import 'today.dart';

typedef ChurchEvent = DayEvent;

/// A concrete meeting occurrence for reminder scheduling.
class MeetingOccurrence {
  final Meeting meeting;
  final DateTime start;
  final DateTime end;
  final int dayOffset;

  const MeetingOccurrence(this.meeting, this.start, this.end, [this.dayOffset = 0]);
}

/// A planned notification ready to be scheduled on the Android device.
class PlannedNotification {
  final int id;
  final String key;
  final NotifyType type;
  final DateTime scheduledAt;
  final String titleAr;
  final String titleEn;
  final String bodyAr;
  final String bodyEn;
  final String? payload;
  final bool exact;
  final String channelId;
  final bool silent;

  const PlannedNotification({
    required this.id,
    required this.key,
    required this.type,
    required this.scheduledAt,
    required this.titleAr,
    required this.titleEn,
    required this.bodyAr,
    required this.bodyEn,
    this.payload,
    this.exact = false,
    required this.channelId,
    this.silent = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'key': key,
        'type': type.name,
        'scheduledAt': scheduledAt.toIso8601String(),
        'titleAr': titleAr,
        'titleEn': titleEn,
        'bodyAr': bodyAr,
        'bodyEn': bodyEn,
        if (payload != null) 'payload': payload,
        'exact': exact,
        'channelId': channelId,
        if (silent) 'silent': silent,
      };

  factory PlannedNotification.fromJson(Map<String, dynamic> json) {
    final rawType = json['type'] as String?;
    final type = NotifyType.tryParse(rawType) ?? NotifyType.verse_daily;
    return PlannedNotification(
      id: (json['id'] as num).toInt(),
      key: json['key'] as String? ?? '',
      type: type,
      scheduledAt: CairoTime.fromInstant(DateTime.parse(json['scheduledAt'] as String)),
      titleAr: json['titleAr'] as String? ?? '',
      titleEn: json['titleEn'] as String? ?? '',
      bodyAr: json['bodyAr'] as String? ?? '',
      bodyEn: json['bodyEn'] as String? ?? '',
      payload: json['payload'] as String?,
      exact: json['exact'] == true,
      channelId: json['channelId'] as String? ?? type.name,
      silent: json['silent'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlannedNotification &&
          other.id == id &&
          other.key == key &&
          other.type == type &&
          other.scheduledAt.isAtSameMomentAs(scheduledAt) &&
          other.titleAr == titleAr &&
          other.titleEn == titleEn &&
          other.bodyAr == bodyAr &&
          other.bodyEn == bodyEn &&
          other.payload == payload &&
          other.exact == exact &&
          other.channelId == channelId &&
          other.silent == silent;

  @override
  int get hashCode => Object.hash(
        id,
        key,
        type,
        scheduledAt.millisecondsSinceEpoch,
        titleAr,
        titleEn,
        bodyAr,
        bodyEn,
        payload,
        exact,
        channelId,
        silent,
      );

  @override
  String toString() =>
      'PlannedNotification(id: $id, key: $key, type: ${type.name}, at: $scheduledAt, exact: $exact)';
}

/// Incremental diff between a previously scheduled notification plan and a new plan.
class NotificationPlanDiff {
  final List<int> toCancel;
  final List<PlannedNotification> toSchedule;

  const NotificationPlanDiff({
    required this.toCancel,
    required this.toSchedule,
  });

  bool get isEmpty => toCancel.isEmpty && toSchedule.isEmpty;
}

/// Computes the minimal set of notification IDs to cancel and notifications to
/// schedule when transitioning from [previous] (with [previousLang]) to [next]
/// (with [nextLang]) (ADR-204).
NotificationPlanDiff diffNotificationPlans(
  List<PlannedNotification> previous,
  List<PlannedNotification> next, {
  String? previousLang,
  String? nextLang,
}) {
  final prevById = {for (final n in previous) n.id: n};
  final nextIds = {for (final n in next) n.id};
  final langChanged = previousLang != nextLang;

  final toCancel = <int>[
    for (final id in prevById.keys)
      if (!nextIds.contains(id)) id,
  ];
  final toSchedule = <PlannedNotification>[
    for (final n in next)
      if (langChanged || prevById[n.id] != n) n,
  ];
  return NotificationPlanDiff(toCancel: toCancel, toSchedule: toSchedule);
}

/// Deterministic 31-bit positive integer hash of [key] in [0, 2147483647].
int notificationIdFor(String key) {
  var hash = 0x811c9dc5;
  for (var i = 0; i < key.length; i++) {
    hash ^= key.codeUnitAt(i);
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash & 0x7FFFFFFF;
}

/// Evaluates whether [moment] falls within quiet hours [fromHm]..[toHm],
/// and calculates the end moment when quiet hours finish.
(bool inside, tz.TZDateTime nextEnd) evaluateQuietHours(
  tz.TZDateTime moment,
  String fromHm,
  String toHm,
) {
  final fromM = parseHm(fromHm) ?? 22 * 60;
  final toM = parseHm(toHm) ?? 7 * 60;
  final minuteOfDay = moment.hour * 60 + moment.minute;

  if (fromM <= toM) {
    // Single-day window (e.g. 01:00 to 06:00)
    final inside = minuteOfDay >= fromM && minuteOfDay < toM;
    final endMoment = CairoTime.at(moment.year, moment.month, moment.day, toM);
    return (inside, endMoment);
  } else {
    // Crosses midnight (e.g. 22:00 to 07:00)
    final inside = minuteOfDay >= fromM || minuteOfDay < toM;
    final endDay = minuteOfDay >= fromM ? moment.day + 1 : moment.day;
    final endMoment = CairoTime.at(moment.year, moment.month, endDay, toM);
    return (inside, endMoment);
  }
}

tz.TZDateTime _shiftOutOfQuietHours(tz.TZDateTime scheduledAt, PushPrefs prefs) {
  if (!prefs.quietHoursEnabled) return scheduledAt;
  final (inQuiet, quietEnd) = evaluateQuietHours(scheduledAt, prefs.quiet.from, prefs.quiet.to);
  return inQuiet ? quietEnd : scheduledAt;
}

/// Evaluates whether a push arriving at [now] should be silenced according to
/// [prefs] in Africa/Cairo wall-clock time.
bool shouldSilencePush({
  required DateTime now,
  required PushPrefs prefs,
  bool isPersonalReminder = false,
}) {
  if (!prefs.quietHoursEnabled) return false;
  if (isPersonalReminder && !prefs.remindersRespectQuietHours) return false;
  CairoTime.ensureInitialized();
  final cairoNow = CairoTime.fromInstant(now);
  final (inside, _) = evaluateQuietHours(cairoNow, prefs.quiet.from, prefs.quiet.to);
  return inside;
}

PlannedNotification? _buildReminderNotification({
  required Reminder reminder,
  required tz.TZDateTime effectiveStart,
  required String dateIso,
  required DateTime now,
  required PushPrefs prefs,
  required bool exactAlarmsAllowed,
  required NotifyTypeSpec spec,
  String placeAr = '',
  String placeEn = '',
}) {
  final nominalFire = effectiveStart.subtract(Duration(minutes: reminder.lead));
  final scheduledAt = reminderFireTime(
    nominalFire: nominalFire,
    now: now,
    createdAt: reminder.createdAt,
    exactAllowed: exactAlarmsAllowed,
  );
  if (scheduledAt == null) return null;

  var silent = false;
  if (prefs.quietHoursEnabled && prefs.remindersRespectQuietHours) {
    final (inQuiet, _) = evaluateQuietHours(scheduledAt, prefs.quiet.from, prefs.quiet.to);
    if (inQuiet) silent = true;
  }

  final rawAr = reminder.title['ar']?.trim() ?? '';
  final rawEn = reminder.title['en']?.trim() ?? '';
  final eventAr = rawAr.isNotEmpty ? rawAr : rawEn;
  final eventEn = rawEn.isNotEmpty ? rawEn : rawAr;
  final cleanPlaceAr = placeAr.trim();
  final cleanPlaceEn = placeEn.trim().isNotEmpty ? placeEn.trim() : cleanPlaceAr;

  final cOcc = CairoTime.fromInstant(effectiveStart);
  final hm = '${cOcc.hour.toString().padLeft(2, '0')}:${cOcc.minute.toString().padLeft(2, '0')}';
  final varsAr = {
    'event': eventAr,
    'time': formatTimeArabic(hm),
    'place': cleanPlaceAr,
    'lead': leadLabel(reminder.lead, 'ar'),
    'date': dateIso,
  };
  final varsEn = {
    'event': eventEn,
    'time': formatTimeLatin(hm),
    'place': cleanPlaceEn,
    'lead': leadLabel(reminder.lead, 'en'),
    'date': dateIso,
  };
  final renderedTitleAr = renderReminderTemplate(spec.titleAr, varsAr);
  final renderedTitleEn = renderReminderTemplate(spec.titleEn, varsEn);
  final titleAr = eventAr.isEmpty && renderedTitleAr == 'تذكير:' ? 'تذكير' : (renderedTitleAr.isNotEmpty ? renderedTitleAr : 'تذكير');
  final titleEn = eventEn.isEmpty && renderedTitleEn == 'Reminder:' ? 'Reminder' : (renderedTitleEn.isNotEmpty ? renderedTitleEn : 'Reminder');
  final bodyAr = renderReminderTemplate(spec.bodyAr, varsAr);
  final bodyEn = renderReminderTemplate(spec.bodyEn, varsEn);

  final key = 'local:reminders:$dateIso:${reminder.eventKey}:${reminder.lead}';
  final payload = jsonEncode({
    'type': 'reminders',
    'eventKey': reminder.eventKey,
    'date': dateIso,
    'lead': reminder.lead,
  });

  return PlannedNotification(
    id: notificationIdFor(key),
    key: key,
    type: NotifyType.reminders,
    scheduledAt: scheduledAt,
    titleAr: titleAr,
    titleEn: titleEn,
    bodyAr: bodyAr,
    bodyEn: bodyEn,
    payload: payload,
    exact: exactAlarmsAllowed,
    channelId: NotifyType.reminders.name,
    silent: silent,
  );
}

/// Plans pending local notifications on Android for a rolling ~9-day window.
///
/// Only local-owned Android types are scheduled (`verse_daily`, `katameros_daily`,
/// `feasts`, `reminders`). Remote-owned FCM types (`announcements`, `seasons`)
/// are never emitted.
///
/// [features] should be the raw `FeatureSettings` (before `effectiveAt(now)`)
/// so each meeting occurrence evaluates `features.effectiveAt(occurrenceStart)`
/// against the untouched baseline section flags.
List<PlannedNotification> planNotifications({
  required DateTime now,
  required PushPrefs prefs,
  required FeatureSettings features,
  required List<Reminder> reminders,
  required DailyVerseConfig verseConfig,
  required List<Verse> verses,
  required List<LiturgyOccurrence> liturgies,
  required List<MeetingOccurrence> meetings,
  required List<ChurchEvent> dayEvents,
  required Map<String, DayReadings> cachedReadings,
  required List<CopticFeast> computedFeasts,
  bool exactAlarmsAllowed = true,
  List<Season> seasons = const [],
  Set<String>? plannedLiturgyDays,
}) {
  CairoTime.ensureInitialized();
  final cairoNow = CairoTime.fromInstant(now);
  final notifyConfig = NotifyConfig.fromFeatures(features);

  final offered = features.pushSettings.offered;
  bool isLocalTypeAllowed(NotifyType type) {
    if (!isLocalOwned(type, 'app')) return false;
    if (!offered.contains(type)) return false;
    if (!prefs.types.contains(type)) return false;
    return true;
  }

  final reminderNotifications = <PlannedNotification>[];
  final dailyNotifications = <PlannedNotification>[];

  // 1. Daily types: rolling ~9-day window (day 0 through day 8)
  for (var dayOffset = 0; dayOffset < 9; dayOffset++) {
    final dayDate = CairoTime.at(cairoNow.year, cairoNow.month, cairoNow.day + dayOffset);
    final dateIso = isoDate(dayDate);

    // 1A. Daily verse
    if (isLocalTypeAllowed(NotifyType.verse_daily)) {
      final spec = notifyConfig.specFor(NotifyType.verse_daily);
      final vTime = prefs.verseTime ?? (spec.time.isNotEmpty ? spec.time : NotifyTypeConfig.defaultVerseTime);
      final parsedVTime = parseHm(vTime) ?? (7 * 60);
      var vScheduledAt = _shiftOutOfQuietHours(
        CairoTime.at(dayDate.year, dayDate.month, dayDate.day, parsedVTime),
        prefs,
      );

      if (!vScheduledAt.isBefore(now)) {
        // Same choice as Home / the reading screen: fixed admin verse, else the active season's set.
        final seasonSet = features.seasonVerses.activeSet(seasons, vScheduledAt);
        final verse = resolveSeasonalVerse(verseConfig, verses, vScheduledAt, day: dayDate, seasonSet: seasonSet);

        String verseTextAr = '';
        String verseRefAr = '';
        String verseTextEn = '';
        String verseRefEn = '';
        if (verse != null) {
          final arText = verse.textAr.trim();
          final arRef = normalizeDigits(verse.refAr.trim());
          final truncatedAr = arText.length > 120 ? '${arText.substring(0, 120).trimRight()}…' : arText;
          verseTextAr = truncatedAr;
          verseRefAr = arRef;

          final enText = verse.textEn.trim().isNotEmpty ? verse.textEn.trim() : arText;
          final enRef = verse.refEn.trim().isNotEmpty
              ? verse.refEn.trim()
              : (arRef.isNotEmpty ? arRef : '');
          final truncatedEn = enText.length > 120 ? '${enText.substring(0, 120).trimRight()}…' : enText;
          verseTextEn = truncatedEn;
          verseRefEn = enRef;
        }

        final verseVarsAr = {
          'date': dateIso,
          'verse': verseTextAr,
          'ref': verseRefAr,
        };
        final verseVarsEn = {
          'date': dateIso,
          'verse': verseTextEn,
          'ref': verseRefEn,
        };

        String titleAr = renderTemplate(spec.titleAr, verseVarsAr);
        String titleEn = renderTemplate(spec.titleEn, verseVarsEn);
        String bodyAr = renderTemplate(spec.bodyAr, verseVarsAr).trim();
        String bodyEn = renderTemplate(spec.bodyEn, verseVarsEn).trim();

        if (bodyAr.isEmpty || bodyAr == '()') {
          bodyAr = verseRefAr.isNotEmpty ? '$verseTextAr ($verseRefAr)' : verseTextAr;
        }
        if (bodyEn.isEmpty || bodyEn == '()') {
          bodyEn = verseRefEn.isNotEmpty ? '$verseTextEn ($verseRefEn)' : verseTextEn;
        }
        if (bodyAr.isEmpty) bodyAr = 'آية يومية مشجعة مع قراءات اليوم';
        if (bodyEn.isEmpty) bodyEn = 'Encouraging daily verse with scripture reference';

        final key = 'local:verse_daily:$dateIso:verse';
        final payload = jsonEncode({'type': 'verse_daily', 'date': dateIso});

        dailyNotifications.add(PlannedNotification(
          id: notificationIdFor(key),
          key: key,
          type: NotifyType.verse_daily,
          scheduledAt: vScheduledAt,
          titleAr: titleAr,
          titleEn: titleEn,
          bodyAr: bodyAr,
          bodyEn: bodyEn,
          payload: payload,
          exact: false,
          channelId: NotifyType.verse_daily.name,
        ));
      }
    }

    // 1B. Katameros daily readings
    if (isLocalTypeAllowed(NotifyType.katameros_daily)) {
      final spec = notifyConfig.specFor(NotifyType.katameros_daily);
      final kTime = prefs.katamerosTime ?? (spec.time.isNotEmpty ? spec.time : NotifyTypeConfig.defaultKatamerosTime);
      final parsedKTime = parseHm(kTime) ?? (6 * 60 + 30);
      var kScheduledAt = _shiftOutOfQuietHours(
        CairoTime.at(dayDate.year, dayDate.month, dayDate.day, parsedKTime),
        prefs,
      );

      if (!kScheduledAt.isBefore(now)) {
        final readings = cachedReadings[dateIso];
        String readingAr = '';
        String readingEn = '';
        String refAr = '';
        String refEn = '';

        if (readings != null) {
          final gospel = readings.liturgyGospel;
          if (gospel != null && gospel.refAr.trim().isNotEmpty) {
            readingAr = 'إنجيل القداس: ${gospel.refAr.trim()}';
            refAr = gospel.refAr.trim();
            readingEn = gospel.refEn.trim().isNotEmpty
                ? 'Liturgy Gospel: ${gospel.refEn.trim()}'
                : 'Liturgy Gospel: ${gospel.refAr.trim()}';
            refEn = gospel.refEn.trim().isNotEmpty ? gospel.refEn.trim() : gospel.refAr.trim();
          } else if (readings.titleAr.trim().isNotEmpty) {
            readingAr = readings.titleAr.trim();
            readingEn = readings.titleEn.trim().isNotEmpty ? readings.titleEn.trim() : readings.titleAr.trim();
          }
        }

        final katVarsAr = {'date': dateIso, 'reading': readingAr, 'ref': refAr};
        final katVarsEn = {'date': dateIso, 'reading': readingEn, 'ref': refEn};

        String titleAr = renderTemplate(spec.titleAr, katVarsAr);
        String titleEn = renderTemplate(spec.titleEn, katVarsEn);
        if (spec.titleAr == NotifyTypeSpec.builtInDefaults[NotifyType.katameros_daily]!.titleAr &&
            readings != null &&
            readings.titleAr.trim().isNotEmpty) {
          titleAr = 'قراءات اليوم — ${readings.titleAr.trim()}';
        }
        if (spec.titleEn == NotifyTypeSpec.builtInDefaults[NotifyType.katameros_daily]!.titleEn &&
            readings != null &&
            readings.titleEn.trim().isNotEmpty) {
          titleEn = "Today's Readings — ${readings.titleEn.trim()}";
        }

        String bodyAr = renderTemplate(spec.bodyAr, katVarsAr).trim();
        String bodyEn = renderTemplate(spec.bodyEn, katVarsEn).trim();
        if (bodyAr.isEmpty) bodyAr = 'قراءات القداس اليومية بحسب طقس الكنيسة القبطية';
        if (bodyEn.isEmpty) bodyEn = 'Daily Coptic liturgical readings';

        final key = 'local:katameros_daily:$dateIso:katameros';
        final payload = jsonEncode({'type': 'katameros_daily', 'date': dateIso});

        dailyNotifications.add(PlannedNotification(
          id: notificationIdFor(key),
          key: key,
          type: NotifyType.katameros_daily,
          scheduledAt: kScheduledAt,
          titleAr: titleAr,
          titleEn: titleEn,
          bodyAr: bodyAr,
          bodyEn: bodyEn,
          payload: payload,
          exact: false,
          channelId: NotifyType.katameros_daily.name,
        ));
      }
    }

    // 1C. Feasts & commemorations
    if (isLocalTypeAllowed(NotifyType.feasts)) {
      List<CopticFeast> feastsOnDay;
      if (dayOffset == 0 && computedFeasts.isNotEmpty) {
        feastsOnDay = computedFeasts;
      } else {
        feastsOnDay = copticFeastsOn(dayDate);
      }

      if (feastsOnDay.isNotEmpty) {
        final feast = feastsOnDay.first;
        final spec = notifyConfig.specFor(NotifyType.feasts);
        final fTime = spec.time.isNotEmpty ? spec.time : NotifyTypeConfig.defaultFeastsTime;
        final parsedFTime = parseHm(fTime) ?? (7 * 60 + 30);
        var fScheduledAt = _shiftOutOfQuietHours(
          CairoTime.at(dayDate.year, dayDate.month, dayDate.day, parsedFTime),
          prefs,
        );

        if (!fScheduledAt.isBefore(now)) {
          final feastVarsAr = {'date': dateIso, 'feast': feast.ar};
          final feastVarsEn = {'date': dateIso, 'feast': feast.en};

          String titleAr = renderTemplate(spec.titleAr, feastVarsAr);
          String titleEn = renderTemplate(spec.titleEn, feastVarsEn);
          if (spec.titleAr == NotifyTypeSpec.builtInDefaults[NotifyType.feasts]!.titleAr) {
            titleAr = feast.ar;
          }
          if (spec.titleEn == NotifyTypeSpec.builtInDefaults[NotifyType.feasts]!.titleEn) {
            titleEn = feast.en;
          }

          String bodyAr = renderTemplate(spec.bodyAr, feastVarsAr).trim();
          String bodyEn = renderTemplate(spec.bodyEn, feastVarsEn).trim();
          if (bodyAr.isEmpty) bodyAr = 'تذكار مبارك: ${feast.ar}';
          if (bodyEn.isEmpty) bodyEn = 'Commemoration: ${feast.en}';

          final key = 'local:feasts:$dateIso:feast';
          final payload = jsonEncode({'type': 'feasts', 'date': dateIso});

          dailyNotifications.add(PlannedNotification(
            id: notificationIdFor(key),
            key: key,
            type: NotifyType.feasts,
            scheduledAt: fScheduledAt,
            titleAr: titleAr,
            titleEn: titleEn,
            bodyAr: bodyAr,
            bodyEn: bodyEn,
            payload: payload,
            exact: false,
            channelId: NotifyType.feasts.name,
          ));
        }
      }
    }
  }

  // 2. User Reminders
  if (isLocalTypeAllowed(NotifyType.reminders)) {
    final reminderSpec = notifyConfig.specFor(NotifyType.reminders);
    // Liturgy occurrences cover a known date range (the provider computes ~60 days). Inside it, a
    // `lit-` reminder whose service has no occurrence that day is replaced / removed; outside it (or
    // before the liturgies have loaded) nothing can be concluded, so the stored time is kept.
    final litDays = plannedLiturgyDays == null
        ? (liturgies.map((o) => isoDate(o.start)).toList()..sort())
        : const <String>[];
    bool covered(String iso) => plannedLiturgyDays != null
        ? plannedLiturgyDays.contains(iso)
        : (litDays.isNotEmpty && iso.compareTo(litDays.first) >= 0 && iso.compareTo(litDays.last) <= 0);

    for (final reminder in reminders) {
      if (!features.pushSettings.reminderSources.contains(PushSettings.sourceOf(reminder.eventKey))) continue;
      if (reminder.every) {
        // Recurring reminder: schedule up to 4 upcoming occurrences within 60 days
        var scheduledOccurrences = 0;
        final cBase = CairoTime.fromInstant(reminder.startsAt);
        final baseMinutes = cBase.hour * 60 + cBase.minute;

        // Start from next startsAt
        var candidateStartsAt = CairoTime.fromInstant(reminder.nextStartsAt(now));
        // If fireTime is before now, advance by weekly intervals
        while (candidateStartsAt.subtract(Duration(minutes: reminder.lead)).isBefore(now)) {
          final cCand = CairoTime.fromInstant(candidateStartsAt);
          candidateStartsAt = CairoTime.at(cCand.year, cCand.month, cCand.day + 7, baseMinutes);
        }

        while (scheduledOccurrences < 4 && candidateStartsAt.difference(now).inDays <= 60) {
          final cCand = CairoTime.fromInstant(candidateStartsAt);
          final candDateIso = isoDate(cCand);

          // Check if replaced
          bool replaced = false;
          tz.TZDateTime effectiveStart = candidateStartsAt;
          var placeAr = '';
          var placeEn = '';

          if (reminder.eventKey.startsWith('lit-') && covered(candDateIso)) {
            final matching = liturgies.where((o) =>
                isoDate(o.start) == candDateIso &&
                (o.liturgy.id == reminder.eventKey || 'lit-${o.liturgy.id}' == reminder.eventKey)).toList();
            if (matching.isEmpty) {
              // Replaced by a season (e.g. Holy Week — even when the season leaves the day with no
              // liturgy at all), hidden or removed: nothing rings that day.
              replaced = true;
            } else {
              effectiveStart = matching.first.start;
              placeAr = matching.first.liturgy.placeAr;
              placeEn = matching.first.liturgy.placeEn;
            }
          } else if (reminder.eventKey.startsWith('meeting-')) {
            final sameDayMeetings = meetings.where((m) => isoDate(m.start) == candDateIso).toList();
            if (sameDayMeetings.isNotEmpty) {
              final matching = sameDayMeetings.where((m) =>
                  m.meeting.id == reminder.eventKey ||
                  'meeting-${m.meeting.id}' == reminder.eventKey).toList();
              if (matching.isNotEmpty) {
                effectiveStart = CairoTime.fromInstant(matching.first.start);
                placeAr = matching.first.meeting.hallAr;
                placeEn = matching.first.meeting.hallEn;
              }
            }
            if (!features.effectiveAt(effectiveStart).enabled(Sections.meetings) ||
                isMeetingsPausedAt(effectiveStart, preset: features.seasonPreset)) {
              replaced = true;
            }
          }

          if (!replaced) {
            final planned = _buildReminderNotification(
              reminder: reminder,
              effectiveStart: effectiveStart,
              dateIso: candDateIso,
              now: now,
              prefs: prefs,
              exactAlarmsAllowed: exactAlarmsAllowed,
              spec: reminderSpec,
              placeAr: placeAr,
              placeEn: placeEn,
            );
            if (planned != null) {
              reminderNotifications.add(planned);
              scheduledOccurrences++;
            }
          }

          // Advance 7 days for next candidate occurrence
          candidateStartsAt = CairoTime.at(cCand.year, cCand.month, cCand.day + 7, baseMinutes);
        }
      } else {
        final planned = _resolveOneOffReminder(
          reminder: reminder,
          liturgies: liturgies,
          meetings: meetings,
          dayEvents: dayEvents,
          features: features,
          covered: covered,
        );
        if (!planned.suppressed) {
          final built = _buildReminderNotification(
            reminder: reminder,
            effectiveStart: planned.effectiveStart,
            dateIso: planned.dateIso,
            now: now,
            prefs: prefs,
            exactAlarmsAllowed: exactAlarmsAllowed,
            spec: reminderSpec,
            placeAr: planned.placeAr,
            placeEn: planned.placeEn,
          );
          if (built != null) {
            reminderNotifications.add(built);
          }
        }
      }
    }
  }

  // 3. Prioritize: user reminders first, then earliest date/time first.
  reminderNotifications.sort((a, b) {
    final cmp = a.scheduledAt.compareTo(b.scheduledAt);
    if (cmp != 0) return cmp;
    return a.id.compareTo(b.id);
  });

  dailyNotifications.sort((a, b) {
    final cmp = a.scheduledAt.compareTo(b.scheduledAt);
    if (cmp != 0) return cmp;
    return a.id.compareTo(b.id);
  });

  final combined = <PlannedNotification>[...reminderNotifications, ...dailyNotifications];
  return combined.take(80).toList();
}

/// When a reminder occurrence whose nominal fire time is [nominalFire] should be scheduled, or
/// null when it must not be (PR B §3.2 «Exactness»).
///
/// * A nominal time already in the past is never (re)scheduled — otherwise every re-plan would
///   ring an expired reminder again.
/// * Exact alarms: the nominal time.
/// * Inexact fallback: 10 min earlier. When that early slot has already passed, a reminder that
///   existed before it was already scheduled for (and has rung at) that slot, so it is skipped —
///   re-planning it would ring twice. A reminder created inside the last 10 minutes rings in 30 s.
tz.TZDateTime? reminderFireTime({
  required tz.TZDateTime nominalFire,
  required DateTime now,
  required DateTime createdAt,
  required bool exactAllowed,
}) {
  if (nominalFire.isBefore(now)) return null;
  if (exactAllowed) return nominalFire;
  final early = nominalFire.subtract(const Duration(minutes: 10));
  if (!early.isBefore(now)) return early;
  if (createdAt.isBefore(early)) return null;
  final soon = CairoTime.fromInstant(now.add(const Duration(seconds: 30)));
  return soon.isAfter(nominalFire) ? nominalFire : soon;
}

bool _isDailyLocalType(NotifyType type) =>
    type == NotifyType.verse_daily ||
    type == NotifyType.katameros_daily ||
    type == NotifyType.feasts;

({
  bool suppressed,
  tz.TZDateTime effectiveStart,
  String dateIso,
  String placeAr,
  String placeEn,
}) _resolveOneOffReminder({
  required Reminder reminder,
  required List<LiturgyOccurrence> liturgies,
  required List<MeetingOccurrence> meetings,
  required List<DayEvent> dayEvents,
  required FeatureSettings features,
  required bool Function(String dateIso) covered,
}) {
  var startsAt = CairoTime.fromInstant(reminder.startsAt);
  final remDateIso = reminder.occurrence ?? isoDate(startsAt);
  var replaced = false;
  var placeAr = '';
  var placeEn = '';

  if (reminder.eventKey.startsWith('lit-') && covered(remDateIso)) {
    final matching = liturgies.where((o) =>
        isoDate(o.start) == remDateIso &&
        (o.liturgy.id == reminder.eventKey || 'lit-${o.liturgy.id}' == reminder.eventKey)).toList();
    if (matching.isEmpty) {
      replaced = true;
    } else {
      startsAt = matching.first.start;
      placeAr = matching.first.liturgy.placeAr;
      placeEn = matching.first.liturgy.placeEn;
    }
  } else if (reminder.eventKey.startsWith('meeting-')) {
    final sameDayMeetings = meetings.where((m) => isoDate(m.start) == remDateIso).toList();
    if (sameDayMeetings.isNotEmpty) {
      final matching = sameDayMeetings.where((m) =>
          m.meeting.id == reminder.eventKey ||
          'meeting-${m.meeting.id}' == reminder.eventKey).toList();
      if (matching.isNotEmpty) {
        startsAt = CairoTime.fromInstant(matching.first.start);
        placeAr = matching.first.meeting.hallAr;
        placeEn = matching.first.meeting.hallEn;
      }
    }
    if (!features.effectiveAt(startsAt).enabled(Sections.meetings) ||
        isMeetingsPausedAt(startsAt, preset: features.seasonPreset)) {
      replaced = true;
    }
  } else if (reminder.eventKey.startsWith('day-')) {
    final matching = dayEvents.where((e) =>
        e.id == reminder.eventKey ||
        'day-${e.id}' == reminder.eventKey).toList();
    if (matching.isNotEmpty) {
      final e = matching.first;
      final sMinutes = parseHm(e.start);
      if (sMinutes != null) {
        final d = DateTime.tryParse(remDateIso) ?? (e.firstDay ?? startsAt);
        startsAt = CairoTime.at(d.year, d.month, d.day, sMinutes);
      }
    }
  }

  return (
    suppressed: replaced,
    effectiveStart: startsAt,
    dateIso: remDateIso,
    placeAr: placeAr,
    placeEn: placeEn,
  );
}

bool _matchesReminderNotificationKey(String notifKey, Reminder reminder) {
  const prefix = 'local:reminders:';
  if (!notifKey.startsWith(prefix)) return false;
  final rest = notifKey.substring(prefix.length);
  final sep = rest.indexOf(':');
  if (sep < 0) return false;
  if (rest.substring(sep + 1) != '${reminder.eventKey}:${reminder.lead}') {
    return false;
  }
  if (!reminder.every) {
    final expectedDate = reminder.occurrence ?? isoDate(CairoTime.fromInstant(reminder.startsAt));
    if (rest.substring(0, sep) != expectedDate) return false;
  }
  return true;
}

bool _hasCrossedActiveSeasonBoundary(
  List<Season> seasons,
  DateTime lastPlannedAt,
  DateTime now,
) {
  bool crossed(DateTime? boundary) =>
      boundary != null && boundary.isAfter(lastPlannedAt) && !boundary.isAfter(now);
  for (final s in seasons) {
    if (!s.active) continue;
    if (crossed(s.startsAt) || crossed(s.endsAt) || crossed(s.announceFrom)) {
      return true;
    }
  }
  return false;
}

/// Replenishment check: returns true if enabled daily types have fewer than
/// [minRemainingDays] future calendar days scheduled, if enabled
/// [NotifyType.reminders] have a recurring window running low or an unscheduled
/// upcoming one-off reminder, or if [now] has crossed an active season's
/// `startsAt`, `endsAt`, or `announceFrom` boundary since [lastPlannedAt].
///
/// When [enabledTypes] is omitted (legacy callers), falls back to inspecting
/// the notification types present in [currentPlan] (evaluating daily types if
/// present, otherwise evaluating scheduled [NotifyType.reminders] days).
bool needsReplenishment(
  List<PlannedNotification> currentPlan,
  DateTime now, {
  int minRemainingDays = 4,
  Set<NotifyType>? enabledTypes,
  List<Reminder>? reminders,
  Set<String>? reminderSources,
  List<Season> seasons = const [],
  DateTime? lastPlannedAt,
  FeatureSettings? features,
  List<LiturgyOccurrence>? liturgies,
  Set<String>? plannedLiturgyDays,
  List<MeetingOccurrence>? meetings,
  List<DayEvent>? dayEvents,
  bool exactAlarmsAllowed = true,
}) {
  final crossedSeasonBoundary = lastPlannedAt != null &&
      _hasCrossedActiveSeasonBoundary(seasons, lastPlannedAt, now);

  final dailyRemainingDays = <String>{};
  final reminderRemainingDays = <String>{};
  var hasDailyInPlan = false;
  var hasRemindersInPlan = false;

  for (final notif in currentPlan) {
    if (_isDailyLocalType(notif.type)) {
      hasDailyInPlan = true;
      if (notif.scheduledAt.isAfter(now)) {
        final cairoTime = CairoTime.fromInstant(notif.scheduledAt);
        dailyRemainingDays.add(isoDate(cairoTime));
      }
    } else if (notif.type == NotifyType.reminders) {
      hasRemindersInPlan = true;
      if (notif.scheduledAt.isAfter(now)) {
        final cairoTime = CairoTime.fromInstant(notif.scheduledAt);
        reminderRemainingDays.add(isoDate(cairoTime));
      }
    }
  }

  if (enabledTypes == null) {
    if (crossedSeasonBoundary) {
      return true;
    }
    if (hasDailyInPlan) {
      return dailyRemainingDays.length < minRemainingDays;
    }
    if (hasRemindersInPlan) {
      return reminderRemainingDays.length < minRemainingDays;
    }
    return true;
  }

  final dailyEnabled = enabledTypes.any(_isDailyLocalType);
  final remindersEnabled = enabledTypes.contains(NotifyType.reminders);

  if (!dailyEnabled && !remindersEnabled) {
    return false;
  }

  if (crossedSeasonBoundary) {
    return true;
  }

  if (dailyEnabled && dailyRemainingDays.length < minRemainingDays) {
    return true;
  }

  if (remindersEnabled) {
    if (reminders == null) {
      return reminderRemainingDays.length < minRemainingDays;
    }
    final eligible = [
      for (final r in reminders)
        if (reminderSources == null ||
            reminderSources.contains(PushSettings.sourceOf(r.eventKey)))
          r,
    ];
    if (eligible.isEmpty) {
      return false;
    }

    final hasPlannerContext = features != null ||
        liturgies != null ||
        plannedLiturgyDays != null ||
        meetings != null ||
        dayEvents != null ||
        !exactAlarmsAllowed;
    final liturgyDays = liturgies == null
        ? const <String>{}
        : {for (final o in liturgies) isoDate(o.start)};
    bool covered(String dayIso) =>
        (plannedLiturgyDays?.contains(dayIso) ?? false) || liturgyDays.contains(dayIso);

    // planNotifications schedules up to 4 upcoming occurrences per recurring reminder.
    final recurringTarget = minRemainingDays < 4 ? minRemainingDays : 4;
    for (final r in eligible) {
      if (r.every) {
        var futureCount = 0;
        for (final notif in currentPlan) {
          if (notif.type == NotifyType.reminders &&
              notif.scheduledAt.isAfter(now) &&
              _matchesReminderNotificationKey(notif.key, r)) {
            futureCount++;
          }
        }
        if (futureCount < recurringTarget) {
          return true;
        }
      } else {
        var effectiveStart = CairoTime.fromInstant(r.startsAt);
        if (hasPlannerContext) {
          final resolved = _resolveOneOffReminder(
            reminder: r,
            liturgies: liturgies ?? const [],
            meetings: meetings ?? const [],
            dayEvents: dayEvents ?? features?.dayEvents ?? const [],
            features: features ?? const FeatureSettings(),
            covered: covered,
          );
          if (resolved.suppressed) continue;
          effectiveStart = resolved.effectiveStart;
        }
        final nominalFire = effectiveStart.subtract(Duration(minutes: r.lead));
        final fire = hasPlannerContext
            ? reminderFireTime(
                nominalFire: nominalFire,
                now: now,
                createdAt: r.createdAt,
                exactAllowed: exactAlarmsAllowed,
              )
            : (nominalFire.isAfter(now) ? nominalFire : null);
        if (fire == null) continue;
        final isScheduled = currentPlan.any(
          (notif) =>
              notif.type == NotifyType.reminders &&
              notif.scheduledAt.isAfter(now) &&
              _matchesReminderNotificationKey(notif.key, r),
        );
        if (!isScheduled) {
          return true;
        }
      }
    }
  }

  return false;
}

final _isoDateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Maps a local-notification payload (JSON encoded or a plain internal path)
/// or FCM data payload into a safe in-app GoRouter route.
String notificationRouteFromPayload(String? rawPayload) {
  if (rawPayload == null) return '/';
  final trimmed = rawPayload.trim();
  if (trimmed.isEmpty) return '/';
  if (trimmed.startsWith('/')) return safeNotificationLink(trimmed);

  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) return '/';
    final rawLink = decoded['link']?.toString();
    if (rawLink != null && rawLink.trim().startsWith('/')) {
      return safeNotificationLink(rawLink);
    }

    final type = decoded['type']?.toString().trim() ?? '';
    final date = decoded['date']?.toString().trim() ?? '';
    final eventKey = decoded['eventKey']?.toString().trim() ?? '';

    switch (type) {
      case 'verse_daily':
        return _isoDateRe.hasMatch(date) ? '/readings/$date?tab=verse' : '/';
      case 'katameros_daily':
        return _isoDateRe.hasMatch(date) ? '/readings/$date?tab=katameros' : '/';
      case 'feasts':
        return '/';
      case 'reminders':
        if (eventKey.startsWith('lit-') || eventKey.startsWith('season-')) {
          return '/mass-schedule';
        }
        if (eventKey.startsWith('meeting-')) {
          final id = eventKey.substring('meeting-'.length).trim();
          return id.isNotEmpty ? '/church-education/${Uri.encodeComponent(id)}' : '/church-education';
        }
        return '/';
      case 'seasons':
      case 'announcements':
        return safeNotificationLink(rawLink);
      default:
        return '/';
    }
  } catch (_) {
    return '/';
  }
}

/// iOS `UNUserNotificationCenter` allows at most 64 pending local notifications per app.
const int iosPendingNotificationCap = 64;

/// Filters out past notifications and, when [maxPending] is provided (e.g., iOS's
/// 64-notification UNUserNotificationCenter limit), retains the earliest entries
/// in chronological order.
List<PlannedNotification> capPlanForPlatform(
  List<PlannedNotification> plan, {
  required DateTime now,
  int? maxPending,
}) {
  final future = [
    for (final n in plan)
      if (!n.scheduledAt.isBefore(now)) n,
  ]..sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
  if (maxPending == null || maxPending < 0 || future.length <= maxPending) {
    return future;
  }
  return future.sublist(0, maxPending);
}

