// Season preset (ADR-042): the owner's pre-season checklist (SOP, owner plan
// §4) as ONE explicit, reversible action in /admin → «تجهيز الموسم».
//
// Apply writes the chosen changes AND a snapshot of the values they replace
// into `settings/features.seasonPreset`; «استرجاع الإعدادات السابقة» writes
// the snapshot back. When the season ends, every visitor's app already reads
// the snapshot values for the switches the preset turned off (see
// [FeatureSettings.effectiveAt]), so the site returns to normal at the end of
// the season with no write and no Cloud Function; the admin dashboard then
// offers the restore button to make the stored values match. Pure Dart.

import 'admin_serialization.dart' show SeasonPresetAdminSerialization;
import 'cairo_time.dart';
import 'models.dart' show Liturgy, Season;
import 'schedule.dart' show occurrencesForDay;
import 'season_keys.dart';

export 'schedule.dart' show countEffectiveSeasonPrayers, isEffectiveSeasonPrayer;

DateTime? _date(Object? v) {
  if (v is DateTime) return v;
  if (v is String) return DateTime.tryParse(v);
  // Firestore Timestamp without importing cloud_firestore.
  try {
    final d = (v as dynamic)?.toDate();
    if (d is DateTime) return d;
  } catch (_) {}
  return null;
}

/// The checklist items an admin can tick.
class PresetOption {
  PresetOption._();

  /// The season's services replace the regular weekly schedule
  /// (`seasons/{id}.replacesRegular` = true).
  static const replaceRegular = 'replaceRegular';

  /// Hide the meetings section (`sections.meetings` = false).
  static const hideMeetings = 'hideMeetings';

  /// Hero motion and video off (`heroMotion` = false).
  static const heroMotionOff = 'heroMotionOff';

  /// The wedding choice of hall-booking requests is hidden on the contact
  /// form (`weddingBookingOff` = true).
  static const weddingOff = 'weddingOff';

  /// Live-stream link (`liveUrl`, `liveEndsAt` = season end). The banner
  /// itself is still switched on by hand when the prayers start.
  static const live = 'live';

  /// Season programme PDF / Drive link (`seasons/{id}.attachmentUrl`).
  static const pdf = 'pdf';

  /// Pick the season's occasion theme by hand (`theme` = the season key's
  /// theme, ADR-043). Only needed when «اتّباع الموسم» is off: with it on,
  /// the theme already follows the active season.
  static const theme = 'theme';

  static const all = [replaceRegular, hideMeetings, heroMotionOff, weddingOff, live, pdf, theme];
}

/// Keys of [SeasonPreset.previous] (mirrored by firestore.rules
/// validSeasonPreset).
class PresetPrev {
  PresetPrev._();
  static const seasonActive = 'seasonActive';
  static const replacesRegular = 'replacesRegular';
  static const meetings = 'meetings';
  static const heroMotion = 'heroMotion';
  static const weddingBookingOff = 'weddingBookingOff';
  static const liveUrl = 'liveUrl';
  static const liveEndsAt = 'liveEndsAt';
  static const attachmentUrl = 'attachmentUrl';
  static const attachmentLabelAr = 'attachmentLabelAr';
  static const attachmentLabelEn = 'attachmentLabelEn';

  /// The stored `settings/features.theme` before the preset (ADR-043).
  static const theme = 'theme';
  static const all = [
    seasonActive,
    replacesRegular,
    meetings,
    heroMotion,
    weddingBookingOff,
    liveUrl,
    liveEndsAt, //
    attachmentUrl, attachmentLabelAr, attachmentLabelEn, theme,
  ];
}

/// The three states of an applied preset at an instant (ADR-133): scheduled
/// but not yet started, running, or expired.
enum SeasonPresetPhase { beforeStart, running, expired }

({bool isStaged, String liveUrl, DateTime? liveEndsAt}) _stagedOf(Object? v) {
  if (v is! Map) return (isStaged: false, liveUrl: '', liveEndsAt: null);
  return (isStaged: true, liveUrl: v['liveUrl'] is String ? v['liveUrl'] as String : '', liveEndsAt: _date(v['liveEndsAt']));
}

/// `settings/features.seasonPreset` (null / missing = no preset applied).
class SeasonPreset {
  /// `seasons/{seasonId}` the preset was applied for.
  final String seasonId;

  /// The season's key (holy_week, revival_moses…), for labels.
  final String seasonKey;

  final DateTime? appliedAt;

  /// The season's start when applied (ADR-043; older presets: none). Lets
  /// the theme follow the season from the first paint, before the seasons
  /// list has loaded.
  final DateTime? startsAt;

  /// The season's end when applied; null = until restored by hand.
  final DateTime? endsAt;

  /// Ticked [PresetOption]s.
  final List<String> options;

  /// Values replaced by the apply, keyed by [PresetPrev] (bool / String /
  /// DateTime / null).
  final Map<String, Object?> previous;

  /// ADR-133: a staged preset (written by the new `planApply`) never touches
  /// the live switches; its ticked options overlay them only inside
  /// `[startsAt, endsAt)`. Legacy pre-PR-2 presets have no `staged` map.
  final bool isStaged;

  /// The live-stream link the preset stages for its window (only when
  /// [PresetOption.live] was ticked; '' = none staged).
  final String stagedLiveUrl;

  /// The switch-off instant staged with [stagedLiveUrl].
  final DateTime? stagedLiveEndsAt;

  const SeasonPreset({
    required this.seasonId,
    this.seasonKey = '',
    this.appliedAt,
    this.startsAt,
    this.endsAt,
    this.options = const [],
    this.previous = const {},
    this.isStaged = false,
    this.stagedLiveUrl = '',
    this.stagedLiveEndsAt,
  });

  static final _idRe = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

  static SeasonPreset? fromMap(Object? v) {
    if (v is! Map) return null;
    final id = v['seasonId'];
    if (id is! String || !_idRe.hasMatch(id)) return null;
    final opts = v['options'];
    final prev = v['previous'];
    final staged = _stagedOf(v['staged']);
    return SeasonPreset(
      seasonId: id,
      seasonKey: v['seasonKey'] is String ? v['seasonKey'] as String : '',
      appliedAt: _date(v['appliedAt']),
      startsAt: _date(v['startsAt']),
      endsAt: _date(v['endsAt']),
      options: opts is List
          ? [
              for (final o in opts)
                if (o is String && PresetOption.all.contains(o)) o,
            ]
          : const [],
      previous: prev is Map
          ? {
              for (final e in prev.entries)
                if (PresetPrev.all.contains(e.key)) e.key as String: e.key == PresetPrev.liveEndsAt ? _date(e.value) : e.value,
            }
          : const {},
      isStaged: staged.isStaged,
      stagedLiveUrl: staged.liveUrl,
      stagedLiveEndsAt: staged.liveEndsAt,
    );
  }

  bool has(String option) => options.contains(option);

  /// The season is over: visitors read the [previous] values again.
  bool expiredAt(DateTime instant) => endsAt != null && !instant.isBefore(endsAt!);

  /// The preset's season is running at [instant] (from its start, or from
  /// the apply when the preset predates ADR-043, until its end).
  bool seasonRunningAt(DateTime instant) {
    final from = startsAt ?? appliedAt;
    if (from != null && instant.isBefore(from)) return false;
    return !expiredAt(instant);
  }

  /// The preset's state at [instant]: before its start, running inside its
  /// window, or expired at/after its end (ADR-133 three-state watch).
  SeasonPresetPhase phaseAt(DateTime instant) {
    final from = startsAt ?? appliedAt;
    if (from != null && instant.isBefore(from)) return SeasonPresetPhase.beforeStart;
    if (expiredAt(instant)) return SeasonPresetPhase.expired;
    return SeasonPresetPhase.running;
  }

  bool? prevBool(String key) => previous[key] is bool ? previous[key] as bool : null;
  String prevString(String key) => previous[key] is String ? previous[key] as String : '';
  DateTime? prevDate(String key) => previous[key] is DateTime ? previous[key] as DateTime : null;
}

/// What the admin ticked on the checklist.
class PresetRequest {
  final Set<String> options;
  final String liveUrl;
  final String attachmentUrl, attachmentLabelAr, attachmentLabelEn;
  const PresetRequest({
    this.options = const {},
    this.liveUrl = '',
    this.attachmentUrl = '',
    this.attachmentLabelAr = '',
    this.attachmentLabelEn = '',
  });

  /// The checklist defaults per season kind (owner SOP): Holy Week / Pascha /
  /// Nativity replace the weekly schedule, hide meetings, stop
  /// the hero motion and hide wedding bookings; revivals add evening prayers
  /// on top of the regular masses, so nothing is replaced or hidden. The
  /// fasts (`fast`, Great Lent, the Apostles' fast, Kiahk — the Nativity fast
  /// uses `fast` or `kiahk`) hide wedding bookings: no weddings in a fast
  /// (ADR-051, issue 12).
  static Set<String> defaultsFor(String seasonKey) => switch (seasonKey) {
    'holy_week' => {PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.heroMotionOff, PresetOption.weddingOff},
    'pascha' || 'nativity' => {PresetOption.replaceRegular},
    _ when SeasonKeys.isFast(seasonKey) => {PresetOption.weddingOff},
    _ => const {},
  };

  /// Smart defaults for the unified Season Workspace: extends [defaultsFor]
  /// with [PresetOption.theme] whenever the season key maps to a theme.
  static Set<String> workspaceDefaultsFor(String seasonKey, {String? seasonTheme}) => {
    ...defaultsFor(seasonKey),
    if (seasonTheme != null) PresetOption.theme,
  };
}

/// The writes of one apply / restore: `settings/features` fields and the
/// `seasons/{id}` fields (empty map = no write to that doc).
/// Thrown inside a fresh apply / restore when the stored preset or season
/// changed since the screen read it (another admin): nothing is written.
class PresetConflict implements Exception {
  /// The season's long-replace warning no longer matches what was confirmed
  /// (ADR-054; CodeRabbit on PR #48).
  final bool replaceChanged;
  const PresetConflict({this.replaceChanged = false});
}

class PresetWrites {
  final Map<String, dynamic> features;
  final String seasonId;
  final Map<String, dynamic> season;

  /// Other seasons restored by the same batch (ADR-133 `planApplyOverExpired`:
  /// the expired preset's season), keyed by season id.
  final Map<String, Map<String, dynamic>> restoredSeasons;
  const PresetWrites(this.features, this.seasonId, this.season, {this.restoredSeasons = const {}});

  /// Every document of the batch: `settings/features`, the applied season
  /// (only when it is written) and each restored season.
  Map<String, Map<String, dynamic>> get docs => {
    'settings/features': features,
    if (season.isNotEmpty) 'seasons/$seasonId': season,
    for (final e in restoredSeasons.entries) 'seasons/${e.key}': e.value,
  };
}

final _httpsRe = RegExp(r'^https://[^/\s]+\.[^/\s]+(\S*)$', caseSensitive: false);
final _httpRe = RegExp(r'^https?://[^/\s]+\.[^/\s]+(\S*)$', caseSensitive: false);

/// Longest live-stream / programme link the rules accept.
const presetMaxUrl = 500;

/// Why [planApply] refuses (null = fine).
String? presetProblem(PresetRequest r, Season? season) {
  if (season == null) return 'season';
  // Same 500-character cap as the rules (`liveUrl`, `attachmentUrl`; CodeRabbit review on PR #33).
  final live = r.liveUrl.trim(), pdf = r.attachmentUrl.trim();
  if (r.options.contains(PresetOption.live) && (live.length > presetMaxUrl || !_httpRe.hasMatch(live))) return 'liveUrl';
  if (r.options.contains(PresetOption.pdf) && (pdf.length > presetMaxUrl || !_httpsRe.hasMatch(pdf))) {
    return 'attachmentUrl';
  }
  return null;
}

/// The apply writes for [r] on [season] (ADR-133 staged model).
///
/// Nothing is written to the live `settings/features` switches
/// (`sections`, `heroMotion`, `weddingBookingOff`, `theme`, `liveUrl`,
/// `liveEndsAt`): the ticked options travel inside the staged
/// `seasonPreset` and overlay the live settings only inside
/// `[startsAt, endsAt)` (see `FeatureSettings.effectiveAt`), so a preset
/// prepared days ahead changes nothing before the season starts and never
/// shadows later admin edits. [previous] keeps only the season document's
/// own replaced values (`seasonActive`, `replacesRegular`, `attachment*`),
/// which `planRestore` puts back.
///
/// Always activates the season (so clients may read it; stores its previous
/// `active`). The live-switch parameters ([sections], [sectionKeys],
/// [heroMotion], [weddingBookingOff], [liveUrl], [liveEndsAt],
/// [storedTheme]) are kept for existing callers and are no longer written.
PresetWrites planApply({
  required PresetRequest r,
  required Season season,
  required Map<String, bool> sections,
  required List<String> sectionKeys,
  required bool heroMotion,
  required bool weddingBookingOff,
  required String liveUrl,
  required DateTime? liveEndsAt,
  required DateTime now,
  String storedTheme = '',
  String? seasonTheme,
  DateTime? liveEnd,
}) {
  final o = r.options;
  final prev = <String, Object?>{PresetPrev.seasonActive: season.active};
  final s = <String, dynamic>{'active': true};

  if (o.contains(PresetOption.replaceRegular)) {
    prev[PresetPrev.replacesRegular] = season.replacesRegular;
    s['replacesRegular'] = true;
  }
  if (o.contains(PresetOption.pdf)) {
    prev[PresetPrev.attachmentUrl] = season.program.attachmentUrl;
    prev[PresetPrev.attachmentLabelAr] = season.program.attachmentLabelAr;
    prev[PresetPrev.attachmentLabelEn] = season.program.attachmentLabelEn;
    s['attachmentUrl'] = r.attachmentUrl.trim();
    s['attachmentLabelAr'] = r.attachmentLabelAr.trim();
    s['attachmentLabelEn'] = r.attachmentLabelEn.trim();
  }
  // ADR-051 (issue 10): tonight's end ([presetLiveEnd], editable on the
  // screen); null = the season's end (older callers). Staged, not live.
  final staged = SeasonPreset(
    seasonId: season.id,
    seasonKey: season.key,
    appliedAt: now,
    startsAt: season.startsAt,
    endsAt: season.endsAt,
    options: [
      for (final k in PresetOption.all)
        if (o.contains(k) && (k != PresetOption.theme || seasonTheme != null)) k,
    ],
    previous: prev,
    isStaged: true,
    stagedLiveUrl: o.contains(PresetOption.live) ? r.liveUrl.trim() : '',
    stagedLiveEndsAt: o.contains(PresetOption.live) ? (liveEnd ?? season.endsAt) : null,
  );
  return PresetWrites({'seasonPreset': staged.toMap()}, season.id, s);
}

/// The default end of the live banner the preset sets (ADR-051, issue 10):
/// the end of the last of [season]'s visible evening services (starting at
/// [eveningFrom] or later) on its first evening — today, or the season's
/// first day when it has not started yet — plus 30 minutes (an overnight
/// service ends the next morning); 23:59 that day when it has none then, or
/// when they have all ended before [now]. A service of the season running
/// at [now] since yesterday (applied at 00:30 during an all-night praise)
/// gives its own end + 30 minutes. Never after the season's end. The admin
/// can change it before applying, and the live banner is still switched on
/// by hand every night.
DateTime presetLiveEnd({required Season season, required Iterable<Liturgy> liturgies, required DateTime now}) {
  // Hidden services never set the end (CodeRabbit on PR #44).
  final shown = [
    for (final l in liturgies)
      if (l.visible) l,
  ];
  final c = CairoTime.fromInstant(now);
  var day = CairoTime.at(c.year, c.month, c.day);
  final start = season.startsAt;
  if (start != null && !start.isBefore(CairoTime.at(c.year, c.month, c.day + 1))) {
    final s = CairoTime.fromInstant(start);
    day = CairoTime.at(s.year, s.month, s.day);
  }
  // The season as it will be once applied (the preset activates it).
  final active = Season(
    id: season.id,
    key: season.key,
    nameAr: season.nameAr,
    nameEn: season.nameEn,
    startsAt: season.startsAt,
    endsAt: season.endsAt,
    replacesRegular: season.replacesRegular,
    replaceDates: season.replaceDates,
    replaceWeekdays: season.replaceWeekdays,
  );
  // Last night's service still running now (an all-night praise at 00:30).
  final yesterday = CairoTime.at(c.year, c.month, c.day - 1);
  for (final o in occurrencesForDay(liturgies: shown, seasons: [active], day: yesterday, dayOffset: -1)) {
    if (o.liturgy.seasonKey == season.key && !o.start.isAfter(now) && o.end.isAfter(now)) {
      return _utc(o.end.add(const Duration(minutes: 30)));
    }
  }
  DateTime? last;
  for (final o in occurrencesForDay(liturgies: shown, seasons: [active], day: day, dayOffset: 0)) {
    if (o.liturgy.seasonKey != season.key) continue;
    // Evening services only, unless it is running now (CodeRabbit on PR #44).
    final evening = !o.start.isBefore(CairoTime.at(day.year, day.month, day.day, eveningFrom));
    final runningNow = !o.start.isAfter(now) && o.end.isAfter(now);
    if (!evening && !runningNow) continue;
    if (last == null || o.end.isAfter(last)) last = o.end;
  }
  final fallback = CairoTime.at(day.year, day.month, day.day, 23 * 60 + 59);
  var end = last == null ? fallback : last.add(const Duration(minutes: 30));
  if (!end.isAfter(now)) end = fallback;
  final seasonEnd = season.endsAt;
  if (seasonEnd != null && end.isAfter(seasonEnd) && seasonEnd.isAfter(now)) end = seasonEnd;
  return _utc(end);
}

/// Services starting at or after this minute of the day count as the
/// evening's for [presetLiveEnd] (12:00: Lent's afternoon liturgy and every
/// vespers, praise and revival night).
const eveningFrom = 12 * 60;

DateTime _utc(DateTime d) => DateTime.fromMillisecondsSinceEpoch(d.millisecondsSinceEpoch, isUtc: true);

/// The restore writes: every value [p] replaced goes back, and the preset is
/// cleared (`seasonPreset` = null). [sections] = the current effective
/// switches (only the ones the preset turned off are put back).
/// A staged preset never wrote the live switches, so restoring it only
/// clears the preset and puts the season document's own values back (only
/// the attachment keys the apply actually recorded).
PresetWrites _restoreStaged(SeasonPreset p) {
  final s = <String, dynamic>{};
  final active = p.prevBool(PresetPrev.seasonActive);
  if (active != null) s['active'] = active;
  if (p.has(PresetOption.replaceRegular)) {
    s['replacesRegular'] = p.prevBool(PresetPrev.replacesRegular) ?? true;
  }
  if (p.has(PresetOption.pdf)) {
    for (final k in [PresetPrev.attachmentUrl, PresetPrev.attachmentLabelAr, PresetPrev.attachmentLabelEn]) {
      if (p.previous.containsKey(k)) s[k] = p.prevString(k);
    }
  }
  return PresetWrites({'seasonPreset': null}, p.seasonId, s);
}

PresetWrites planRestore(SeasonPreset p, {required Map<String, bool> sections, required List<String> sectionKeys}) {
  if (p.isStaged) return _restoreStaged(p);
  final f = <String, dynamic>{'seasonPreset': null};
  final s = <String, dynamic>{};
  final active = p.prevBool(PresetPrev.seasonActive);
  if (active != null) s['active'] = active;
  if (p.has(PresetOption.replaceRegular)) {
    s['replacesRegular'] = p.prevBool(PresetPrev.replacesRegular) ?? true;
  }
  if (p.has(PresetOption.hideMeetings)) {
    final next = {for (final k in sectionKeys) k: sections[k] ?? true};
    next['meetings'] = p.prevBool(PresetPrev.meetings) ?? true;
    f['sections'] = next;
  }
  if (p.has(PresetOption.heroMotionOff)) f['heroMotion'] = p.prevBool(PresetPrev.heroMotion) ?? true;
  if (p.has(PresetOption.weddingOff)) f['weddingBookingOff'] = p.prevBool(PresetPrev.weddingBookingOff) ?? false;
  if (p.has(PresetOption.live)) {
    f['liveUrl'] = p.prevString(PresetPrev.liveUrl);
    f['liveEndsAt'] = p.prevDate(PresetPrev.liveEndsAt);
  }
  if (p.has(PresetOption.pdf)) {
    s['attachmentUrl'] = p.prevString(PresetPrev.attachmentUrl);
    s['attachmentLabelAr'] = p.prevString(PresetPrev.attachmentLabelAr);
    s['attachmentLabelEn'] = p.prevString(PresetPrev.attachmentLabelEn);
  }
  if (p.has(PresetOption.theme)) {
    final t = p.prevString(PresetPrev.theme);
    f['theme'] = t.isEmpty ? 'goldenHour' : t;
  }
  return PresetWrites(f, p.seasonId, s);
}

/// The `settings/features` write that moves an applied preset's end to the
/// season's current [seasonEnd] after the admin changed the season's dates
/// (Sentry review on PR #33): the auto-revert follows. When the preset set
/// the live link and its `liveEndsAt` still equals the preset's old end
/// ([storedLiveEndsAt]; not changed by hand since), the live end is pulled in
/// to a shortened season end — never pushed later: since ADR-051 the live end
/// is tonight's ([presetLiveEnd]), and extending it would keep a switched-on
/// banner for days (CodeRabbit on PR #44).
PresetWrites planSyncEnd(SeasonPreset p, DateTime seasonEnd, {DateTime? storedLiveEndsAt}) =>
    planSyncDates(p, endsAt: seasonEnd, storedLiveEndsAt: storedLiveEndsAt);

/// The `settings/features` write that moves an applied preset's
/// [SeasonPreset.startsAt] and/or [SeasonPreset.endsAt] to the season's new
/// dates after the admin changed them (ADR-133; the overlay window and the
/// legacy auto-revert follow). A shortened season pulls a staged live end
/// that still equals the preset's old end in to the new end — never pushed
/// later: extending it would keep a switched-on banner for days. For a
/// legacy preset the same pull-in writes the live `liveEndsAt` when
/// [storedLiveEndsAt] still equals the preset's old end (not edited by hand
/// since); a hand-edited live end is left alone.
const _keepDate = Object();

PresetWrites planSyncDates(
  SeasonPreset p, {
  Object? startsAt = _keepDate,
  Object? endsAt = _keepDate,
  DateTime? storedLiveEndsAt,
}) {
  final newStart = identical(startsAt, _keepDate) ? p.startsAt : startsAt as DateTime?;
  final newEnd = identical(endsAt, _keepDate) ? p.endsAt : endsAt as DateTime?;
  final shortened = newEnd != null && p.endsAt != null && newEnd.isBefore(p.endsAt!);
  final pullStaged = p.isStaged && shortened && p.stagedLiveEndsAt == p.endsAt;
  final synced = SeasonPreset(
    seasonId: p.seasonId,
    seasonKey: p.seasonKey,
    appliedAt: p.appliedAt,
    startsAt: newStart,
    endsAt: newEnd,
    options: p.options,
    previous: p.previous,
    isStaged: p.isStaged,
    stagedLiveUrl: p.stagedLiveUrl,
    stagedLiveEndsAt: pullStaged ? newEnd : p.stagedLiveEndsAt,
  );
  final pullLive = !p.isStaged && p.has(PresetOption.live) && shortened && storedLiveEndsAt != null && storedLiveEndsAt == p.endsAt;
  return PresetWrites({'seasonPreset': synced.toMap(), if (pullLive) 'liveEndsAt': newEnd}, p.seasonId, const {});
}

/// Night-2 clearing (ADR-141): drop the staged live target an admin just
/// overrode by hand in «اليوم والبث المباشر», so the staged preset never
/// shadows the manual edit when the season starts. Only the edited field is
/// cleared; null when [p] is legacy or the field is already empty.
PresetWrites? planClearStagedLive(SeasonPreset p, {required bool clearLiveUrl, required bool clearLiveEndsAt}) {
  if (!p.isStaged) return null;
  final clearUrl = clearLiveUrl && p.stagedLiveUrl.isNotEmpty;
  final clearEnd = clearLiveEndsAt && p.stagedLiveEndsAt != null;
  if (!clearUrl && !clearEnd) return null;
  final stagedUrl = clearUrl ? '' : p.stagedLiveUrl;
  final stagedEnd = clearEnd ? null : p.stagedLiveEndsAt;
  final cleared = SeasonPreset(
    seasonId: p.seasonId,
    seasonKey: p.seasonKey,
    appliedAt: p.appliedAt,
    startsAt: p.startsAt,
    endsAt: p.endsAt,
    // Nothing staged for the live stream any more: drop its option too.
    options: _optionsAfterStagedLiveClear(p.options, stagedUrl, stagedEnd),
    previous: p.previous,
    isStaged: true,
    stagedLiveUrl: stagedUrl,
    stagedLiveEndsAt: stagedEnd,
  );
  return PresetWrites({'seasonPreset': cleared.toMap()}, p.seasonId, const {});
}

List<String> _optionsAfterStagedLiveClear(List<String> options, String url, DateTime? end) {
  if (url.isNotEmpty || end != null) return options;
  return options.where((o) => o != PresetOption.live).toList();
}

/// Applying [applied] when [existing] is an expired or orphaned preset of
/// another season (ADR-133): the new preset is written as-is and the prior one
/// is restored in the same batch — its season document via
/// [PresetWrites.restoredSeasons] (omitted when [existingOrphaned] is true so
/// a deleted season document is never recreated), plus (for a legacy preset
/// only) the live `settings/features` fields it had replaced. A running
/// non-orphaned preset, the same season, or no existing preset returns
/// [applied] unchanged.
PresetWrites planApplyOverExpired(
  PresetWrites applied,
  SeasonPreset? existing, {
  required DateTime now,
  required Map<String, bool> sections,
  bool existingOrphaned = false,
}) {
  if (existing == null || existing.seasonId == applied.seasonId) return applied;
  if (!existingOrphaned && !existing.expiredAt(now)) return applied;
  final keys = [for (final k in sections.keys) k, if (!sections.containsKey('meetings')) 'meetings'];
  final restore = planRestore(existing, sections: sections, sectionKeys: keys);
  return PresetWrites(
    {...restore.features, ...applied.features},
    applied.seasonId,
    applied.season,
    restoredSeasons: existingOrphaned ? const {} : {existing.seasonId: restore.season},
  );
}

/// The days, rounded up, that applying a preset with [options] to [season]
/// at [now] would replace the whole weekly schedule, when that is more than
/// 3 days on a non-Holy-Week season; null otherwise (ADR-054, sims r3 O-3:
/// the Pascha preset's default replaceRegular on a 50-day window). Holy Week
/// (`SeasonKeys.holyWeek`) legitimately replaces the weekly schedule for the
/// full 4–7 day Pascha week and is exempt from the >3-day warning. Counted
/// from the later of the season's start and [now] to its end; the season
/// replaces when the preset ticks [PresetOption.replaceRegular] or it already
/// does. A season without a start or an end replaces only on its service days:
/// null.
int? presetReplaceDays(Season season, Set<String> options, DateTime now) {
  if (season.key == SeasonKeys.holyWeek) return null;
  final replaces = options.contains(PresetOption.replaceRegular) || season.replacesRegular;
  final end = season.endsAt, begin = season.startsAt;
  // Without a start or an end the season replaces only on its service days
  // (ADR-053), not the whole window: no such warning (CodeRabbit on PR #48).
  if (!replaces || end == null || begin == null) return null;
  final start = begin.isBefore(now) ? now : begin;
  final span = end.difference(start);
  if (span <= const Duration(days: 3)) return null;
  return (span.inMicroseconds / const Duration(days: 1).inMicroseconds).ceil();
}

/// Result of [evaluateSeasonReplaceGuardrails] for a season save or preset apply.
class SeasonReplaceGuardrailResult {
  /// True when `replacesRegular` is enabled while the season has 0 visible
  /// linked/staged seasonal prayers — a hard block that cannot be bypassed
  /// (otherwise `/mass-schedule` and `NextMassCard` would be empty for visitors).
  final bool zeroPrayersBlocked;

  /// Rounded-up day count when `replacesRegular` is enabled for more than 3 days
  /// on a non-Holy-Week season; null otherwise.
  final int? longReplaceDays;

  const SeasonReplaceGuardrailResult({
    this.zeroPrayersBlocked = false,
    this.longReplaceDays,
  });

  bool get isBlocked => zeroPrayersBlocked;
  bool get hasConfirmableWarning => longReplaceDays != null;
  bool get hasAnyIssue => isBlocked || hasConfirmableWarning;
}

/// Shared save & activation guardrail check for seasons replacing the regular
/// weekly schedule. Used by both `DocEditor` (including the unified Season
/// Workspace) and `SeasonPresetScreen`.
SeasonReplaceGuardrailResult evaluateSeasonReplaceGuardrails({
  required Season season,
  required bool replacesRegular,
  required int linkedPrayerCount,
  required DateTime now,
}) {
  final partialReplace = season.replaceWeekdays.isNotEmpty || season.replaceDates.isNotEmpty;
  if (!replacesRegular && !partialReplace) return const SeasonReplaceGuardrailResult();
  return SeasonReplaceGuardrailResult(
    zeroPrayersBlocked: linkedPrayerCount <= 0,
    longReplaceDays: replacesRegular ? presetReplaceDays(season, const {PresetOption.replaceRegular}, now) : null,
  );
}

/// Contextual inputs for [planWorkspaceSave].
class WorkspaceSaveContext {
  final Map<String, dynamic> seasonPayload;
  final DateTime now;
  final SeasonPreset? existingPreset;
  final bool existingPresetOrphaned;
  final String? seasonTheme;
  final DateTime? liveEnd;
  final Map<String, bool> sections;

  const WorkspaceSaveContext({
    required this.seasonPayload,
    required this.now,
    this.existingPreset,
    this.existingPresetOrphaned = false,
    this.seasonTheme,
    this.liveEnd,
    this.sections = const {},
  });
}

/// Atomic write plan produced by [planWorkspaceSave].
class WorkspaceSavePlan {
  final Map<String, Map<String, dynamic>> docs;
  final bool blockedByOtherPreset;
  const WorkspaceSavePlan(this.docs, {this.blockedByOtherPreset = false});
}

/// Whether [r] carries at least one workspace option that would stage a preset
/// for [seasonTheme] when the season is active.
bool hasStagedWorkspaceOptions(PresetRequest r, {String? seasonTheme}) =>
    _stagedWorkspaceOptions(r, seasonTheme).isNotEmpty;

Set<String> _stagedWorkspaceOptions(PresetRequest r, String? seasonTheme) => {
  for (final o in r.options)
    if ((o != PresetOption.theme || seasonTheme != null) &&
        (o != PresetOption.live || r.liveUrl.trim().isNotEmpty) &&
        (o != PresetOption.pdf || r.attachmentUrl.trim().isNotEmpty))
      o,
};

Map<String, Map<String, dynamic>> _seasonOnlyDocs(String seasonPath, Map<String, dynamic> payload) => {
  if (payload.isNotEmpty) seasonPath: payload,
};

WorkspaceSavePlan _emptyWorkspacePlan(String seasonPath, Season season, WorkspaceSaveContext ctx) {
  final existing = ctx.existingPreset;
  final clearOwn = existing != null && existing.seasonId == season.id;
  final Map<String, dynamic>? features;
  if (!clearOwn) {
    features = null;
  } else if (existing.isStaged) {
    features = const {'seasonPreset': null};
  } else {
    final keys = [for (final k in ctx.sections.keys) k, if (!ctx.sections.containsKey('meetings')) 'meetings'];
    features = planRestore(existing, sections: ctx.sections, sectionKeys: keys).features;
  }
  return WorkspaceSavePlan({
    'settings/features': ?features,
    ..._seasonOnlyDocs(seasonPath, ctx.seasonPayload),
  });
}

bool _isBlockedByOtherPreset(
  SeasonPreset? other,
  String seasonId,
  DateTime now, {
  bool existingPresetOrphaned = false,
}) =>
    !existingPresetOrphaned && other != null && other.seasonId != seasonId && !other.expiredAt(now);

/// Plans one atomic write for the unified Season Workspace: saves
/// `seasons/{id}` together with its staged `settings/features.seasonPreset`
/// (bound to `[startsAt, endsAt)`) when `season.active` is true, clears its own
/// preset when inactive or when all options are off, restores an expired or
/// orphaned preset of another season in the same batch, and avoids clobbering
/// another live season's running/staged preset.
WorkspaceSavePlan planWorkspaceSave(Season season, PresetRequest request, WorkspaceSaveContext ctx) {
  final seasonPath = 'seasons/${season.id}';
  final stagedOpts = _stagedWorkspaceOptions(request, ctx.seasonTheme);
  final other = ctx.existingPreset;
  if (!season.active || stagedOpts.isEmpty) return _emptyWorkspacePlan(seasonPath, season, ctx);
  if (_isBlockedByOtherPreset(other, season.id, ctx.now, existingPresetOrphaned: ctx.existingPresetOrphaned)) {
    return WorkspaceSavePlan(_seasonOnlyDocs(seasonPath, ctx.seasonPayload), blockedByOtherPreset: true);
  }
  final applied = planApply(
    r: PresetRequest(
      options: stagedOpts,
      liveUrl: request.liveUrl,
      attachmentUrl: request.attachmentUrl,
      attachmentLabelAr: request.attachmentLabelAr,
      attachmentLabelEn: request.attachmentLabelEn,
    ),
    season: season,
    sections: ctx.sections,
    sectionKeys: ctx.sections.keys.toList(),
    heroMotion: true,
    weddingBookingOff: false,
    liveUrl: '',
    liveEndsAt: null,
    now: ctx.now,
    seasonTheme: ctx.seasonTheme,
    liveEnd: ctx.liveEnd,
  );
  final merged = planApplyOverExpired(
    applied,
    other,
    now: ctx.now,
    sections: ctx.sections,
    existingOrphaned: ctx.existingPresetOrphaned,
  );
  return WorkspaceSavePlan({
    'settings/features': merged.features,
    seasonPath: {...ctx.seasonPayload, 'replacesRegular': stagedOpts.contains(PresetOption.replaceRegular)},
    for (final e in merged.restoredSeasons.entries) 'seasons/${e.key}': e.value,
  });
}

/// What [planSeasonRevertPresetSync] decides to do with `settings/features.seasonPreset`
/// when a season document is reverted.
enum SeasonRevertPresetAction { none, clear, resync }

/// Contextual inputs from `settings/features` for [planSeasonRevertPresetSync].
class SeasonRevertPresetContext {
  final SeasonPreset? existingPreset;
  final String? seasonTheme;
  final String? previousSeasonTheme;
  final String? storedTheme;
  final Map<String, bool> sections;
  final DateTime? storedLiveEndsAt;

  const SeasonRevertPresetContext({
    this.existingPreset,
    this.seasonTheme,
    this.previousSeasonTheme,
    this.storedTheme,
    this.sections = const {},
    this.storedLiveEndsAt,
  });
}

/// Result of [planSeasonRevertPresetSync] for `settings/features`.
class SeasonRevertPresetPlan {
  final SeasonRevertPresetAction action;
  final Map<String, dynamic> featuresWrites;

  const SeasonRevertPresetPlan({
    required this.action,
    this.featuresWrites = const {},
  });

  bool get hasWrites => featuresWrites.isNotEmpty;
}

Map<String, dynamic> _clearPresetFeatures(SeasonPreset p, Map<String, bool> sections) {
  if (p.isStaged) return const {'seasonPreset': null};
  final keys = [for (final k in sections.keys) k, if (!sections.containsKey('meetings')) 'meetings'];
  return planRestore(p, sections: sections, sectionKeys: keys).features;
}

List<String> _alignRevertOptions(
  List<String> current, {
  required bool replacesRegular,
  required bool hasSeasonTheme,
}) {
  final next = <String>[
    for (final o in current)
      if ((o != PresetOption.theme || hasSeasonTheme) && (o != PresetOption.replaceRegular || replacesRegular)) o,
  ];
  if (replacesRegular && !next.contains(PresetOption.replaceRegular)) {
    next.insert(0, PresetOption.replaceRegular);
  }
  return next;
}

bool _samePresetInstant(DateTime? a, DateTime? b) {
  if (a == null || b == null) return a == b;
  return a.isAtSameMomentAs(b);
}

bool _sameOptionList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _presetUnchanged(SeasonPreset a, SeasonPreset b) =>
    a.seasonKey == b.seasonKey &&
    _samePresetInstant(a.startsAt, b.startsAt) &&
    _samePresetInstant(a.endsAt, b.endsAt) &&
    _samePresetInstant(a.stagedLiveEndsAt, b.stagedLiveEndsAt) &&
    _sameOptionList(a.options, b.options);

String? _legacyThemeWrite(SeasonPreset p, Season revertedSeason, SeasonRevertPresetContext ctx) {
  if (p.isStaged || !p.has(PresetOption.theme)) return null;
  final nextTheme = ctx.seasonTheme;
  if (nextTheme == null || nextTheme.isEmpty) {
    final prevTheme = p.prevString(PresetPrev.theme);
    return prevTheme.isEmpty ? 'goldenHour' : prevTheme;
  }
  if (p.seasonKey == revertedSeason.key) return null;
  if (ctx.storedTheme == null || ctx.previousSeasonTheme == null) return null;
  if (ctx.storedTheme != ctx.previousSeasonTheme || ctx.storedTheme == nextTheme) return null;
  return nextTheme;
}

/// Plans the `settings/features` update to commit atomically when reverting
/// `seasons/{id}` to [revertedSeason].
///
/// Guards every write on ownership (`existingPreset.seasonId == revertedSeason.id`):
/// - Inactive reverted season → clears the owning preset (staged: `seasonPreset: null`;
///   legacy: full `planRestore` feature restoration).
/// - Active reverted season → syncs `startsAt`, `endsAt` (with shortened-live-end
///   pull-in), `seasonKey`, theme availability (updating a legacy preset's stored
///   `theme` when the key changes and the stored theme was not manually overridden),
///   and `replacesRegular`. If removing options leaves no active preset options,
///   clears `seasonPreset` instead.
SeasonRevertPresetPlan planSeasonRevertPresetSync(Season revertedSeason, SeasonRevertPresetContext ctx) {
  final p = ctx.existingPreset;
  if (p == null || p.seasonId != revertedSeason.id) {
    return const SeasonRevertPresetPlan(action: SeasonRevertPresetAction.none);
  }
  if (!revertedSeason.active) {
    return SeasonRevertPresetPlan(
      action: SeasonRevertPresetAction.clear,
      featuresWrites: _clearPresetFeatures(p, ctx.sections),
    );
  }
  final hasSeasonTheme = ctx.seasonTheme != null && ctx.seasonTheme!.isNotEmpty;
  final nextOptions = _alignRevertOptions(
    p.options,
    replacesRegular: revertedSeason.replacesRegular,
    hasSeasonTheme: hasSeasonTheme,
  );
  if (nextOptions.isEmpty) {
    return SeasonRevertPresetPlan(
      action: SeasonRevertPresetAction.clear,
      featuresWrites: _clearPresetFeatures(p, ctx.sections),
    );
  }
  final dateSynced = planSyncDates(
    p,
    startsAt: revertedSeason.startsAt,
    endsAt: revertedSeason.endsAt,
    storedLiveEndsAt: ctx.storedLiveEndsAt,
  );
  final afterDates = SeasonPreset.fromMap(dateSynced.features['seasonPreset'])!;
  final synced = SeasonPreset(
    seasonId: p.seasonId,
    seasonKey: revertedSeason.key,
    appliedAt: p.appliedAt,
    startsAt: afterDates.startsAt,
    endsAt: afterDates.endsAt,
    options: nextOptions,
    previous: p.previous,
    isStaged: p.isStaged,
    stagedLiveUrl: afterDates.stagedLiveUrl,
    stagedLiveEndsAt: afterDates.stagedLiveEndsAt,
  );
  final legacyThemeWrite = _legacyThemeWrite(p, revertedSeason, ctx);
  final pulledLiveEnd = dateSynced.features.containsKey('liveEndsAt');
  if (legacyThemeWrite == null && !pulledLiveEnd && _presetUnchanged(p, synced)) {
    return const SeasonRevertPresetPlan(action: SeasonRevertPresetAction.none);
  }
  final writes = <String, dynamic>{
    ...dateSynced.features,
    'seasonPreset': synced.toMap(),
    'theme': ?legacyThemeWrite,
  };
  return SeasonRevertPresetPlan(
    action: SeasonRevertPresetAction.resync,
    featuresWrites: writes,
  );
}
