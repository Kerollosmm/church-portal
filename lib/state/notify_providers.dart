// Notification state, scheduling provider, and background replenishment (ADR-058 / PR B).

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import '../core/motion_env.dart';
import '../data/local_notifications.dart';
import '../data/push_messaging.dart';
import '../data/readings_store.dart';
import '../data/synaxarium_source.dart';
import '../domain/admin_serialization.dart';
import '../domain/cairo_time.dart';
import '../domain/daily_verse.dart';
import '../domain/features.dart';
import '../domain/models.dart';
import '../domain/notify_plan.dart';
import '../domain/readings.dart';
import '../domain/reminder_reconciliation.dart';
import '../domain/reminders.dart';
import '../domain/season_preset.dart';
import '../domain/season_verses.dart';
import '../domain/today.dart';
import 'providers.dart';

export '../domain/reminder_reconciliation.dart'
    show computeLiturgyOccurrences, computeMeetingOccurrences;

/// SharedPreferences key for the local notification plan JSON list.
const notifyPlanStorageKey = 'church_portal_notify_plan';

/// SharedPreferences key for the planner inputs snapshot JSON.
const notifySnapshotStorageKey = 'church_portal_notify_snapshot';

/// SharedPreferences key for recording the last background replenishment timestamp.
const notifyDiagLastReplenishKey = 'church_portal_diag_last_replenish';

/// Unique Workmanager job name for unmetered 7-day readings prefetch.
const readingsPrefetchUniqueName = 'church_portal_readings_prefetch';

/// Workmanager task name dispatched to prefetch upcoming Katameros readings.
const readingsPrefetchTaskName = 'readingsPrefetch';

/// Daily verse configuration provider derived from [featuresProvider].
final dailyVerseConfigProvider = Provider<DailyVerseConfig>((ref) {
  return ref.watch(featuresProvider.select((f) => f.dailyVerse));
});

/// Local notification manager instance provider (overridable in tests).
final localNotifierProvider = Provider<LocalNotifier>((ref) {
  return LocalNotifier();
});

/// Notification planner provider coordinating debounced re-planning.
final notifyPlannerProvider = Provider<NotifyPlanner>((ref) {
  final planner = NotifyPlanner(ref);
  ref.onDispose(planner.dispose);
  return planner;
});

/// FCM topic subscription updater (overridable in tests).
final topicSyncProvider = Provider<Future<bool> Function(PushPrefs prefs, String lang)>(
  (ref) => PushMessaging.updateSubscriptions,
);

/// Loads the currently stored plan from SharedPreferences.
Future<List<PlannedNotification>> loadStoredPlan({SharedPreferences? prefs}) async {
  final sp = prefs ?? await SharedPreferences.getInstance();
  final raw = sp.getString(notifyPlanStorageKey);
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw) as List;
    return list
        .whereType<Map>()
        .map((m) => PlannedNotification.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  } catch (_) {
    return const [];
  }
}

/// Returns the 60 Cairo ISO date strings (`YYYY-MM-DD`) swept by
/// [computeLiturgyOccurrences]: `[cNow .. cNow + 59 days]`.
Set<String> plannedLiturgyDaysWindow(tz.TZDateTime cNow, {int dayCount = 60}) => {
      for (var d = 0; d < dayCount; d++)
        isoDate(CairoTime.at(cNow.year, cNow.month, cNow.day + d)),
    };

/// Reads cached readings for the rolling 9-day window from storage.
Map<String, DayReadings> loadCachedReadingsFromStorage(
  SharedPreferences sp,
  tz.TZDateTime cNow,
) {
  final cached = <String, DayReadings>{};
  for (var d = 0; d < 9; d++) {
    final dayDate = CairoTime.at(cNow.year, cNow.month, cNow.day + d);
    final iso = isoDate(dayDate);
    final raw = sp.getString('church_portal_readings_$iso');
    if (raw != null && raw.isNotEmpty) {
      try {
        cached[iso] = DayReadings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
  }
  return cached;
}

/// Serialized snapshot of planner inputs used by background replenishment workers.
class PlannerSnapshot {
  final DateTime savedAt;
  final PushPrefs pushPrefs;
  final FeatureSettings features;
  final List<Reminder> reminders;
  final DailyVerseConfig verseConfig;
  final List<Verse> verses;
  final List<Liturgy> liturgies;
  final bool liturgiesLoaded;
  final List<Meeting> meetings;
  final List<Season> seasons;

  PlannerSnapshot({
    required this.savedAt,
    required this.pushPrefs,
    required this.features,
    required this.reminders,
    required this.verseConfig,
    required this.verses,
    required this.liturgies,
    this.liturgiesLoaded = true,
    required this.meetings,
    required this.seasons,
  });

  Map<String, dynamic> toJson() => {
        'savedAt': savedAt.toIso8601String(),
        'pushPrefs': pushPrefs.toJson(),
        'features': snapshotFeaturesMap(features),
        'reminders': reminders.map((r) => r.toJson()).toList(),
        'verseConfig': verseConfig.toMap(),
        'verses': verses
            .map((v) => {
                  'textAr': v.textAr,
                  'refAr': v.refAr,
                  'refEn': v.refEn,
                  'textEn': v.textEn,
                })
            .toList(),
        'liturgies': liturgies.map(_liturgyToMap).toList(),
        'liturgiesLoaded': liturgiesLoaded,
        'meetings': meetings.map(_meetingToMap).toList(),
        'seasons': seasons.map(_seasonToMap).toList(),
      };

  factory PlannerSnapshot.fromJson(Map<String, dynamic> json) {
    final pushPrefsJson = json['pushPrefs'];
    final pushPrefsMap = pushPrefsJson is Map ? Map<String, dynamic>.from(pushPrefsJson) : null;

    final featuresJson = json['features'];
    final featuresMap = featuresJson is Map ? Map<String, dynamic>.from(featuresJson) : null;

    final liturgies = (json['liturgies'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Liturgy.fromMap(m['id'] as String? ?? '', Map<String, dynamic>.from(m)))
        .toList();
    final liturgiesLoaded = json['liturgiesLoaded'] is bool
        ? json['liturgiesLoaded'] as bool
        : liturgies.isNotEmpty;

    return PlannerSnapshot(
      savedAt: DateTime.tryParse(json['savedAt'] as String? ?? '') ?? DateTime.now(),
      pushPrefs: PushPrefs.fromJson(pushPrefsMap),
      features: featuresMap != null ? FeatureSettings.fromMap(featuresMap) : FeatureSettings.defaults,
      reminders: (json['reminders'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Reminder.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      verseConfig: DailyVerseConfig.fromMap(json['verseConfig']),
      verses: (json['verses'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Verse(
                textAr: m['textAr'] as String? ?? '',
                refAr: m['refAr'] as String? ?? '',
                refEn: m['refEn'] as String? ?? '',
                textEn: m['textEn'] as String? ?? '',
              ))
          .toList(),
      liturgies: liturgies,
      liturgiesLoaded: liturgiesLoaded,
      meetings: (json['meetings'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Meeting.fromMap(m['id'] as String? ?? '', Map<String, dynamic>.from(m)))
          .toList(),
      seasons: (json['seasons'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Season.fromMap(m['id'] as String? ?? '', Map<String, dynamic>.from(m)))
          .toList(),
    );
  }
}

/// `FeatureSettings.toMap()` is the admin-editor map and omits the push keys, `dayEvents`,
/// `notifyTypes`, `seasonPreset` and `seasonVerses`;
/// the background worker needs them, or it would plan types the admin withdrew, drop custom
/// templates/times, ignore `hideMeetings` season presets, and lose the times of day-event
/// reminders. Written in the Firestore shape so `FeatureSettings.fromMap` reads them back unchanged.
Map<String, dynamic> snapshotFeaturesMap(FeatureSettings f) => {
      ...f.toMap(),
      'push': f.pushSettings.enabled,
      'pushTypes': f.pushSettings.offered.map((t) => t.name).toList(),
      'reminderLeads': f.pushSettings.reminderLeads,
      'reminderDefaultLead': f.pushSettings.defaultLead,
      'reminderSources': f.pushSettings.reminderSources.toList()..sort(),
      'notifyTypes': f.notifyTypes,
      if (f.seasonPreset != null) 'seasonPreset': _seasonPresetForSnapshot(f.seasonPreset!),
      'dayEvents': _dayEventsForSnapshot(f.dayEvents),
      'seasonVerses': [
        for (final e in f.seasonVerses.bySeason.entries)
          for (final v in e.value) [e.key, v.textAr, v.refAr, v.textEn, v.refEn].join(SeasonVerses.sep),
      ],
    };

Map<String, dynamic> _seasonPresetForSnapshot(SeasonPreset p) => {
      'seasonId': p.seasonId,
      'seasonKey': p.seasonKey,
      if (p.appliedAt != null) 'appliedAt': p.appliedAt!.toUtc().toIso8601String(),
      if (p.startsAt != null) 'startsAt': p.startsAt!.toUtc().toIso8601String(),
      if (p.endsAt != null) 'endsAt': p.endsAt!.toUtc().toIso8601String(),
      'options': p.options,
      'previous': {
        for (final e in p.previous.entries)
          e.key: e.value is DateTime ? (e.value as DateTime).toUtc().toIso8601String() : e.value,
      },
      if (p.isStaged)
        'staged': {
          if (p.stagedLiveUrl.isNotEmpty) 'liveUrl': p.stagedLiveUrl,
          if (p.stagedLiveEndsAt != null) 'liveEndsAt': p.stagedLiveEndsAt!.toUtc().toIso8601String(),
        },
    };

/// Day events keep their stored id and fields.
List<Map<String, dynamic>?> _dayEventsForSnapshot(List<DayEvent> events) {
  final out = <Map<String, dynamic>?>[];
  for (final e in events) {
    final map = {
      'id': e.id,
      'date': e.date != null ? isoDate(e.date!) : null,
      'endDate': e.endDate != null ? isoDate(e.endDate!) : null,
      'start': e.start,
      'end': e.end,
      'titleAr': e.titleAr,
      'titleEn': e.titleEn,
      'link': e.link,
      'visible': e.visible,
    };
    out.add(map);
  }
  return out;
}

Map<String, dynamic> _liturgyToMap(Liturgy l) => {
      'id': l.id,
      'type': l.type,
      'nameAr': l.nameAr,
      'nameEn': l.nameEn,
      'weekday': l.weekday,
      'date': l.date?.toIso8601String(),
      'validFrom': l.validFrom?.toUtc().toIso8601String(),
      'validUntil': l.validUntil?.toUtc().toIso8601String(),
      'start': l.start,
      'end': l.end,
      'placeAr': l.placeAr,
      'placeEn': l.placeEn,
      'seasonKey': l.seasonKey,
      'order': l.order,
      'sample': l.sample,
      'replacesDay': l.replacesDay,
    };

Map<String, dynamic> _meetingToMap(Meeting m) => {
      'id': m.id,
      'stage': m.stage,
      'nameAr': m.nameAr,
      'nameEn': m.nameEn,
      'weekday': m.weekday,
      'validFrom': m.validFrom?.toUtc().toIso8601String(),
      'validUntil': m.validUntil?.toUtc().toIso8601String(),
      'start': m.start,
      'end': m.end,
      'hallAr': m.hallAr,
      'hallEn': m.hallEn,
      'notes': m.notes,
      'sample': m.sample,
    };

Map<String, dynamic> _seasonToMap(Season s) => {
      'id': s.id,
      'key': s.key,
      'nameAr': s.nameAr,
      'nameEn': s.nameEn,
      'startsAt': s.startsAt?.toIso8601String(),
      'endsAt': s.endsAt?.toIso8601String(),
      'active': s.active,
      'replacesRegular': s.replacesRegular,
      'replaceDates': s.replaceDates,
      'replaceWeekdays': s.replaceWeekdays,
      'announceUpcoming': s.announceUpcoming,
      'announceFrom': s.announceFrom?.toIso8601String(),
    };

/// Saves a snapshot of inputs into SharedPreferences.
Future<bool> savePlannerSnapshot({
  required SharedPreferences prefs,
  required DateTime now,
  required PushPrefs pushPrefs,
  required FeatureSettings features,
  required List<Reminder> reminders,
  required DailyVerseConfig verseConfig,
  required List<Verse> verses,
  required List<Liturgy> liturgies,
  bool liturgiesLoaded = true,
  required List<Meeting> meetings,
  required List<Season> seasons,
}) {
  final snapshot = PlannerSnapshot(
    savedAt: now,
    pushPrefs: pushPrefs,
    features: features,
    reminders: reminders,
    verseConfig: verseConfig,
    verses: verses,
    liturgies: liturgies,
    liturgiesLoaded: liturgiesLoaded,
    meetings: meetings,
    seasons: seasons,
  );
  return prefs.setString(notifySnapshotStorageKey, jsonEncode(snapshot.toJson()));
}

/// Loads the stored planner snapshot from SharedPreferences.
Future<PlannerSnapshot?> loadPlannerSnapshot({SharedPreferences? prefs}) async {
  final sp = prefs ?? await SharedPreferences.getInstance();
  final raw = sp.getString(notifySnapshotStorageKey);
  if (raw == null || raw.isEmpty) return null;
  try {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return PlannerSnapshot.fromJson(map);
  } catch (_) {
    return null;
  }
}

/// Manages debounced local notification re-planning in the foreground app.
class NotifyPlanner {
  final Ref ref;
  Timer? _debounceTimer;
  AppLifecycleListener? _lifecycleListener;
  List<PlannedNotification> _currentPlan = const [];
  String? _currentLang;
  bool? _lastExactAlarmsAllowed;
  bool? _lastNotificationsEnabled;
  bool _checkingResumeCapabilities = false;
  bool _hasScheduledOnce = false;
  bool _forceFullReschedule = false;
  bool _pendingPlanPersistence = false;
  bool _isPlanning = false;
  bool _needsAnotherReplan = false;
  bool _disposed = false;
  bool _pendingTopicSync = false;
  bool _retryingTopicSync = false;
  bool _retryPendingReconnect = false;
  Future<void>? _inFlightTopicSync;
  ({PushPrefs prefs, String lang})? _queuedTopicSync;

  NotifyPlanner(this.ref) {
    _listen();
    _syncSubscriptions();
    if (!kIsWeb) {
      try {
        _lifecycleListener = AppLifecycleListener(
          onResume: () {
            if (!MotionEnv.isTest) {
              unawaited(_refreshPermissionOnResume());
              if (defaultTargetPlatform == TargetPlatform.iOS) {
                scheduleReplan(Duration.zero);
              } else if (defaultTargetPlatform == TargetPlatform.android) {
                unawaited(_reconcileCapabilitiesOnResume());
              }
            }
            unawaited(_retryPendingTopicSync());
          },
        );
      } catch (_) {}
    }
  }

  Future<void> _refreshPermissionOnResume() async {
    if (_disposed) return;
    try {
      final next = await ref.read(pushEnvProvider).refreshPermission();
      if (_disposed) return;
      if (next != ref.read(pushPermissionProvider)) {
        ref.invalidate(pushPermissionProvider);
      }
    } catch (_) {
      // Ignore transient platform probe errors on resume.
    }
  }

  bool _shouldRunFullSchedule(bool notificationsEnabled) {
    if (!_hasScheduledOnce || _forceFullReschedule) return true;
    return _lastNotificationsEnabled == false && notificationsEnabled;
  }

  Future<bool> _probeNotificationsEnabled(LocalNotifier notifier) async {
    try {
      return await notifier.areNotificationsEnabled();
    } catch (_) {
      return _lastNotificationsEnabled ?? false;
    }
  }

  Future<void> _reconcileCapabilitiesOnResume() async {
    if (_disposed || _checkingResumeCapabilities) return;
    _checkingResumeCapabilities = true;
    try {
      final notifier = ref.read(localNotifierProvider);
      final exactAllowed = await notifier.canScheduleExactAlarms();
      final notificationsEnabled = await notifier.areNotificationsEnabled();
      if (_disposed) return;
      final notificationsReenabled =
          _lastNotificationsEnabled == false && notificationsEnabled;
      if (notificationsReenabled) {
        _forceFullReschedule = true;
      }
      final needsReplan = !_hasScheduledOnce || _forceFullReschedule;
      final capabilitiesChanged = _lastExactAlarmsAllowed != exactAllowed ||
          _lastNotificationsEnabled != notificationsEnabled;
      if (needsReplan || capabilitiesChanged) {
        scheduleReplan(Duration.zero);
      }
    } catch (_) {
      // Ignore transient platform probe errors on resume.
    } finally {
      _checkingResumeCapabilities = false;
    }
  }

  List<PlannedNotification> get currentPlan => _currentPlan;
  bool get hasActiveDebounce => _debounceTimer?.isActive ?? false;
  @visibleForTesting
  bool get hasPendingTopicSyncInMemory => _pendingTopicSync;

  void _syncSubscriptions() {
    final prefs = ref.read(pushPrefsProvider);
    final lang = ref.read(localeProvider).languageCode;
    unawaited(_runTopicSync(prefs, lang));
  }

  Future<void> _runTopicSync(PushPrefs prefs, String lang) async {
    if (_disposed) return;
    if (_inFlightTopicSync != null) {
      _queuedTopicSync = (prefs: prefs, lang: lang);
      return _inFlightTopicSync!;
    }
    Future<void> run() async {
      var current = (prefs: prefs, lang: lang);
      while (!_disposed) {
        var ok = false;
        try {
          ok = await ref.read(topicSyncProvider)(current.prefs, current.lang);
        } catch (_) {
          ok = false;
        }
        _pendingTopicSync = !ok;
        if (ok) {
          _retryPendingReconnect = false;
        }
        final next = _queuedTopicSync;
        _queuedTopicSync = null;
        if (next != null) {
          current = next;
          continue;
        }
        if (!ok && _retryPendingReconnect) {
          _retryPendingReconnect = false;
          current = (
            prefs: ref.read(pushPrefsProvider),
            lang: ref.read(localeProvider).languageCode,
          );
          continue;
        }
        break;
      }
    }

    final future = run();
    _inFlightTopicSync = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightTopicSync, future)) {
        _inFlightTopicSync = null;
      }
    }
  }

  Future<void> _retryPendingTopicSync() async {
    if (_disposed) return;
    if (_inFlightTopicSync != null) {
      _retryPendingReconnect = true;
      return;
    }
    if (_retryingTopicSync) return;
    _retryingTopicSync = true;
    try {
      final hasPending = _pendingTopicSync || await PushMessaging.hasPendingTopicSync();
      if (!hasPending || _disposed) return;
      final prefs = ref.read(pushPrefsProvider);
      final lang = ref.read(localeProvider).languageCode;
      await _runTopicSync(prefs, lang);
    } finally {
      _retryingTopicSync = false;
    }
  }

  void _listen() {
    ref.listen<PushPrefs>(pushPrefsProvider, (prev, next) {
      scheduleReplan();
      if (prev == null || !setEquals(prev.types, next.types) || prev.lang != next.lang) {
        final lang = ref.read(localeProvider).languageCode;
        unawaited(_runTopicSync(next, lang));
      }
    });
    ref.listen<Locale>(localeProvider, (prev, next) {
      final prefs = ref.read(pushPrefsProvider);
      if (prefs.lang != next.languageCode) {
        Future.microtask(() {
          if (!_disposed) {
            ref.read(pushPrefsProvider.notifier).setLang(next.languageCode);
          }
        });
      }
      unawaited(_runTopicSync(prefs, next.languageCode));
    });
    ref.listen<AsyncValue<bool>>(connectivityProvider, (prev, next) {
      final wasOnline = prev?.value;
      final isOnline = next.value;
      if (wasOnline == false && isOnline == true) {
        unawaited(_retryPendingTopicSync());
      }
    });
    ref.listen<FeatureSettings>(featuresProvider, (prev, next) => scheduleReplan());
    ref.listen<AsyncValue<List<Liturgy>>>(liturgiesProvider, (prev, next) => scheduleReplan());
    ref.listen<List<Reminder>>(userRemindersProvider, (prev, next) => scheduleReplan());
    ref.listen<DailyVerseConfig>(dailyVerseConfigProvider, (prev, next) => scheduleReplan());
    ref.listen<AsyncValue<List<Verse>>>(dailyVersesProvider, (prev, next) => scheduleReplan());
    ref.listen<AsyncValue<List<Meeting>>>(meetingsProvider, (prev, next) => scheduleReplan());
    ref.listen<AsyncValue<List<Season>>>(seasonsProvider, (prev, next) => scheduleReplan());
  }

  /// Triggers a re-planning cycle after [delay] (defaults to 2 seconds debounce).
  void scheduleReplan([Duration delay = const Duration(seconds: 2)]) {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () {
      replan();
    });
  }

  /// Executes plan generation immediately, updates notifications, and stores snapshots.
  Future<List<PlannedNotification>> replan({
    DateTime? now,
    SharedPreferences? prefs,
  }) async {
    _debounceTimer?.cancel();
    if (_disposed) return _currentPlan;
    if (_isPlanning) {
      _needsAnotherReplan = true;
      return _currentPlan;
    }
    _isPlanning = true;

    try {
      final sp = prefs ?? await SharedPreferences.getInstance();
      if (_disposed) return _currentPlan;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
        await sp.remove(notifyPlanStorageKey);
        if (_disposed) return const [];
        _currentPlan = const [];
        _currentLang = null;
        _lastExactAlarmsAllowed = null;
        _lastNotificationsEnabled = null;
        _hasScheduledOnce = false;
        _forceFullReschedule = false;
        _pendingPlanPersistence = false;
        return const [];
      }

      final effectiveNow = now ?? DateTime.now();
      CairoTime.ensureInitialized();
      final cNow = CairoTime.fromInstant(effectiveNow);

      final pushPrefs = ref.read(pushPrefsProvider);
      final FeatureSettings features =
          ref.read(featuresStreamProvider).value ?? ref.read(featuresProvider);
      final reminders = ref.read(userRemindersProvider);
      final verseConfig = ref.read(dailyVerseConfigProvider);
      final verses = ref.read(dailyVersesProvider).value ?? const [];
      final liturgiesAsync = ref.read(liturgiesProvider);
      final liturgies = liturgiesAsync.value ?? const [];
      final meetings = ref.read(meetingsProvider).value ?? const [];
      final seasons = ref.read(seasonsProvider).value ?? const [];
      final notifier = ref.read(localNotifierProvider);

      final exactAllowed = await notifier.canScheduleExactAlarms();
      final notificationsEnabled = await _probeNotificationsEnabled(notifier);
      if (_disposed) return _currentPlan;

      final liturgyOccurrences = computeLiturgyOccurrences(liturgies, seasons, cNow);
      final meetingOccurrences = computeMeetingOccurrences(meetings, cNow);
      final plannedLiturgyDays = liturgiesAsync.hasValue
          ? plannedLiturgyDaysWindow(cNow)
          : null;

      final cachedReadings = loadCachedReadingsFromStorage(sp, cNow);

      final rawPlan = planNotifications(
        now: effectiveNow,
        prefs: pushPrefs,
        features: features,
        reminders: reminders,
        verseConfig: verseConfig,
        verses: verses,
        liturgies: liturgyOccurrences,
        meetings: meetingOccurrences,
        dayEvents: features.dayEvents,
        cachedReadings: cachedReadings,
        computedFeasts: const [],
        exactAlarmsAllowed: exactAllowed,
        seasons: seasons,
        plannedLiturgyDays: plannedLiturgyDays,
      );
      final plan = (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
          ? capPlanForPlatform(rawPlan, now: effectiveNow, maxPending: iosPendingNotificationCap)
          : rawPlan;

      final encodedPlanJson = jsonEncode(plan.map((n) => n.toJson()).toList());
      var osUpdated = false;
      if (_shouldRunFullSchedule(notificationsEnabled)) {
        await notifier.schedulePlan(plan, lang: pushPrefs.lang);
        if (_disposed) return _currentPlan;
        _forceFullReschedule = false;
        _hasScheduledOnce = true;
        osUpdated = true;
      } else {
        final diff = diffNotificationPlans(
          _currentPlan,
          plan,
          previousLang: _currentLang,
          nextLang: pushPrefs.lang,
        );
        if (!diff.isEmpty) {
          await notifier.applyPlanDiff(diff, lang: pushPrefs.lang);
          if (_disposed) return _currentPlan;
          osUpdated = true;
        }
      }

      final prevPlanRaw = sp.getString(notifyPlanStorageKey);
      final initialSnapshotRaw = sp.getString(notifySnapshotStorageKey);
      final mustPersistPlan = osUpdated || _pendingPlanPersistence || prevPlanRaw != encodedPlanJson;
      Future<bool> writeSnapshot() => savePlannerSnapshot(
            prefs: sp,
            now: effectiveNow,
            pushPrefs: pushPrefs,
            features: features,
            reminders: reminders,
            verseConfig: verseConfig,
            verses: verses,
            liturgies: liturgies,
            liturgiesLoaded: liturgiesAsync.hasValue,
            meetings: meetings,
            seasons: seasons,
          );

      if (mustPersistPlan) {
        final persisted = await _persistPlanAndSnapshot(
          prefs: sp,
          planJson: encodedPlanJson,
          previousPlanRaw: prevPlanRaw,
          initialSnapshotRaw: initialSnapshotRaw,
          saveSnapshot: writeSnapshot,
        );
        if (_disposed) return plan;
        _pendingPlanPersistence = !persisted;
      } else {
        ++_notifyPersistSeq;
        var snapshotSaved = false;
        try {
          snapshotSaved = await writeSnapshot();
        } catch (_) {
          snapshotSaved = false;
        }
        if (_disposed) return plan;
        _pendingPlanPersistence = !snapshotSaved;
      }

      _currentPlan = plan;
      _currentLang = pushPrefs.lang;
      _lastExactAlarmsAllowed = exactAllowed;
      _lastNotificationsEnabled = notificationsEnabled;
      return plan;
    } finally {
      _isPlanning = false;
      if (_needsAnotherReplan && !_disposed) {
        _needsAnotherReplan = false;
        scheduleReplan(Duration.zero);
      }
    }
  }

  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _lifecycleListener?.dispose();
  }
}

/// WorkManager top-level callback dispatcher for background replenishment and
/// unmetered 11-day readings prefetch.
@pragma('vm:entry-point')
void notificationReplenishCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName == readingsPrefetchTaskName) {
      return await executeReadingsPrefetchTask();
    }
    return await executeReplenishmentTask();
  });
}

/// Prefetches the 11-day Cairo window (yesterday through +9 days) of Katameros
/// readings, warms today's Synaxarium cache over Hosting (without Firestore in
/// the background isolate), and prunes days older than yesterday in Africa/Cairo time.
Future<bool> executeReadingsPrefetchTask({
  DateTime? now,
  ReadingsStore? store,
  @visibleForTesting ReadingsStore Function()? storeFactory,
  SynaxariumSource? synaxariumSource,
  @visibleForTesting SynaxariumSource Function()? synaxariumSourceFactory,
}) async {
  CairoTime.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    return true;
  }
  final ownsStore = store == null;
  final target = store ?? (storeFactory ?? ReadingsStore.new)();
  try {
    await target.prefetchUpcomingDays(todayCairo: now);
    final todayCairo = CairoTime.fromInstant(now ?? DateTime.now());
    try {
      final synaxarium = synaxariumSource ??
          (synaxariumSourceFactory != null
              ? synaxariumSourceFactory()
              : SynaxariumSource(
                  client: ownsStore ? target.httpClient : null,
                  allowFirestoreFallback: false,
                  now: () => todayCairo,
                ));
      await synaxarium.load(todayCairo);
    } catch (e) {
      debugPrint('Background synaxarium prefetch failed: $e');
    }
  } finally {
    if (ownsStore) {
      target.close();
    }
  }
  return true;
}

Future<bool> _isSnapshotUnchanged(SharedPreferences sp, String initialSnapshotRaw) async {
  try {
    await sp.reload();
  } catch (_) {}
  return sp.getString(notifySnapshotStorageKey) == initialSnapshotRaw;
}

/// Executes daily replenishment check and re-schedules local notifications if needed.
Future<bool> executeReplenishmentTask({
  DateTime? now,
  SharedPreferences? prefs,
  LocalNotifier? notifier,
}) async {
  CairoTime.ensureInitialized();
  final effectiveNow = now ?? DateTime.now();
  final sp = prefs ?? await SharedPreferences.getInstance();
  // «آخر تشغيل في الخلفية» (diagnostic, PR B §3.6): stamped on every run, not only when the
  // window needed refilling, so a healthy worker never shows as stale.
  await sp.setString(notifyDiagLastReplenishKey, effectiveNow.toIso8601String());

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    return true;
  }

  try {
    await sp.reload();
  } catch (_) {}

  final previousPlanRaw = sp.getString(notifyPlanStorageKey);
  final currentPlan = await loadStoredPlan(prefs: sp);
  final initialSnapshotRaw = sp.getString(notifySnapshotStorageKey);
  final snapshot = await loadPlannerSnapshot(prefs: sp);
  if (snapshot == null || initialSnapshotRaw == null) {
    return true;
  }

  final offered = snapshot.features.pushSettings.offered.toSet();
  final enabledLocalTypes = snapshot.pushPrefs.types
      .where((t) => isLocalOwned(t, 'app') && offered.contains(t))
      .toSet();

  final cNow = CairoTime.fromInstant(effectiveNow);
  final liturgyOccurrences = computeLiturgyOccurrences(snapshot.liturgies, snapshot.seasons, cNow);
  final meetingOccurrences = computeMeetingOccurrences(snapshot.meetings, cNow);
  final plannedLiturgyDays = snapshot.liturgiesLoaded ? plannedLiturgyDaysWindow(cNow) : null;

  // The worker runs in its own isolate: initialize lazily only if needed.
  final localNotifier = notifier ?? LocalNotifier();
  var notifierInitialized = notifier != null;
  bool? cachedExactAllowed;
  Future<bool> getExactAllowed() async {
    if (cachedExactAllowed != null) return cachedExactAllowed!;
    if (!notifierInitialized) {
      await localNotifier.initialize();
      notifierInitialized = true;
    }
    return cachedExactAllowed = await localNotifier.canScheduleExactAlarms();
  }

  final hasTightOneOff = snapshot.reminders.any((r) {
    if (r.every) return false;
    final remFire = r.startsAt.subtract(Duration(minutes: r.lead));
    final delta = remFire.difference(effectiveNow);
    return delta > Duration.zero && delta < const Duration(minutes: 10);
  });
  final exactForCheck = hasTightOneOff ? await getExactAllowed() : true;

  // If enabled daily types and reminders still satisfy the horizon and no
  // active season boundary was crossed since the last plan, skip rescheduling.
  if (!needsReplenishment(
    currentPlan,
    effectiveNow,
    minRemainingDays: 4,
    enabledTypes: enabledLocalTypes,
    reminders: snapshot.reminders,
    reminderSources: snapshot.features.pushSettings.reminderSources,
    seasons: snapshot.seasons,
    lastPlannedAt: snapshot.savedAt,
    features: snapshot.features,
    liturgies: liturgyOccurrences,
    plannedLiturgyDays: plannedLiturgyDays,
    meetings: meetingOccurrences,
    dayEvents: snapshot.features.dayEvents,
    exactAlarmsAllowed: exactForCheck,
  )) {
    return true;
  }

  final cachedReadings = loadCachedReadingsFromStorage(sp, cNow);
  final exactAllowed = await getExactAllowed();

  final rawPlan = planNotifications(
    now: effectiveNow,
    prefs: snapshot.pushPrefs,
    features: snapshot.features,
    reminders: snapshot.reminders,
    verseConfig: snapshot.verseConfig,
    verses: snapshot.verses,
    liturgies: liturgyOccurrences,
    meetings: meetingOccurrences,
    dayEvents: snapshot.features.dayEvents,
    cachedReadings: cachedReadings,
    computedFeasts: const [],
    exactAlarmsAllowed: exactAllowed,
    seasons: snapshot.seasons,
    plannedLiturgyDays: plannedLiturgyDays,
  );
  final newPlan = (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
      ? capPlanForPlatform(rawPlan, now: effectiveNow, maxPending: iosPendingNotificationCap)
      : rawPlan;

  // Abort if a foreground replan updated the snapshot while initializing/probing.
  if (!await _isSnapshotUnchanged(sp, initialSnapshotRaw)) {
    return true;
  }

  await localNotifier.schedulePlan(newPlan, lang: snapshot.pushPrefs.lang);

  // Do not overwrite a newer snapshot or plan saved by a foreground replan while
  // schedulePlan was in flight.
  if (!await _isSnapshotUnchanged(sp, initialSnapshotRaw)) {
    return true;
  }

  final planJson = jsonEncode(newPlan.map((n) => n.toJson()).toList());
  return _persistPlanAndSnapshot(
    prefs: sp,
    planJson: planJson,
    previousPlanRaw: previousPlanRaw,
    initialSnapshotRaw: initialSnapshotRaw,
    saveSnapshot: () => savePlannerSnapshot(
      prefs: sp,
      now: effectiveNow,
      pushPrefs: snapshot.pushPrefs,
      features: snapshot.features,
      reminders: snapshot.reminders,
      verseConfig: snapshot.verseConfig,
      verses: snapshot.verses,
      liturgies: snapshot.liturgies,
      liturgiesLoaded: snapshot.liturgiesLoaded,
      meetings: snapshot.meetings,
      seasons: snapshot.seasons,
    ),
  );
}

int _notifyPersistSeq = 0;

/// Atomically persists [planJson] followed by [saveSnapshot], rolling back
/// [notifyPlanStorageKey] to [previousPlanRaw] on snapshot failure ONLY when no
/// other commit modified storage or incremented [_notifyPersistSeq].
Future<bool> _persistPlanAndSnapshot({
  required SharedPreferences prefs,
  required String planJson,
  required String? previousPlanRaw,
  required String? initialSnapshotRaw,
  required Future<bool> Function() saveSnapshot,
}) async {
  final mySeq = ++_notifyPersistSeq;
  var planSaved = false;
  try {
    planSaved = await prefs.setString(notifyPlanStorageKey, planJson);
  } catch (_) {
    planSaved = false;
  }
  if (!planSaved) return false;

  var snapshotSaved = false;
  try {
    snapshotSaved = await saveSnapshot();
  } catch (_) {
    snapshotSaved = false;
  }
  if (snapshotSaved) return true;

  try {
    await prefs.reload();
  } catch (_) {}
  final ownedByThisCommit = _notifyPersistSeq == mySeq &&
      prefs.getString(notifyPlanStorageKey) == planJson &&
      prefs.getString(notifySnapshotStorageKey) == initialSnapshotRaw;
  if (ownedByThisCommit) {
    try {
      if (previousPlanRaw == null) {
        await prefs.remove(notifyPlanStorageKey);
      } else {
        await prefs.setString(notifyPlanStorageKey, previousPlanRaw);
      }
    } catch (_) {}
  }
  return false;
}
