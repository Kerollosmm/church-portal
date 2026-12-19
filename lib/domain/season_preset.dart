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

import 'cairo_time.dart';
import 'models.dart' show Liturgy, Season;
import 'schedule.dart' show occurrencesForDay;
import 'season_keys.dart';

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

  Map<String, dynamic> toMap() => {
    'seasonId': seasonId,
    'seasonKey': seasonKey,
    'appliedAt': appliedAt,
    if (startsAt != null) 'startsAt': startsAt,
    'endsAt': endsAt,
    'options': options,
    'previous': previous,
    // `{}` when nothing is staged (firestore.rules allows it); legacy
    // presets omit the key entirely.
    if (isStaged)
      'staged': {if (stagedLiveUrl.isNotEmpty) 'liveUrl': stagedLiveUrl, if (stagedLiveEndsAt != null) 'liveEndsAt': stagedLiveEndsAt},
  };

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

  /// Smart per-season defaults for the unified Season Workspace: builds on
  /// [defaultsFor], adds [PresetOption.theme] when the season maps to a theme,
  /// and keeps Kiahk / revivals non-destructive by default.
  static Set<String> workspaceDefaultsFor(String seasonKey, {bool hasTheme = false}) {
    final base = switch (seasonKey) {
      'kiahk' => const <String>{},
      'resurrection' => const {PresetOption.replaceRegular},
      _ => defaultsFor(seasonKey),
    };
    return {...base, if (hasTheme) PresetOption.theme};
  }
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

/// Applying [applied] when [existing] is an expired preset of another
/// season (ADR-133): the new preset is written as-is and the expired one is
/// restored in the same batch — its season document via
/// [PresetWrites.restoredSeasons], plus (for a legacy preset only) the live
/// `settings/features` fields it had replaced. A running preset, the same
/// season, or no existing preset returns [applied] unchanged.
PresetWrites planApplyOverExpired(
  PresetWrites applied,
  SeasonPreset? existing, {
  required DateTime now,
  required Map<String, bool> sections,
}) {
  if (existing == null || existing.seasonId == applied.seasonId || !existing.expiredAt(now)) return applied;
  final keys = [for (final k in sections.keys) k, if (!sections.containsKey('meetings')) 'meetings'];
  final restore = planRestore(existing, sections: sections, sectionKeys: keys);
  return PresetWrites(
    {...restore.features, ...applied.features},
    applied.seasonId,
    applied.season,
    restoredSeasons: {existing.seasonId: restore.season},
  );
}

/// The days, rounded up, that applying a preset with [options] to [season]
/// at [now] would replace the whole weekly schedule, when that is more than
/// 3 days; null otherwise (ADR-054, sims r3 O-3: the Pascha preset's
/// default replaceRegular on a 50-day window). Counted from the later of the
/// season's start and [now] to its end; the season replaces when the preset
/// ticks [PresetOption.replaceRegular] or it already does. A season without
/// a start or an end replaces only on its service days: null.
int? presetReplaceDays(Season season, Set<String> options, DateTime now) {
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

const workspaceToggleOptions = [
  PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.heroMotionOff, PresetOption.theme,
];

/// Immutable state for the Season Workspace's inline Behavior & Appearance panel.
class SeasonWorkspaceBehavior {
  final Set<String> options, customized;
  final String liveUrl;
  const SeasonWorkspaceBehavior({this.options = const {}, this.liveUrl = '', this.customized = const {}});

  bool get replacesRegular => options.contains(PresetOption.replaceRegular);
  bool get hideMeetings => options.contains(PresetOption.hideMeetings);
  bool get weddingOff => options.contains(PresetOption.weddingOff);
  bool get heroMotionOff => options.contains(PresetOption.heroMotionOff);
  bool get applyTheme => options.contains(PresetOption.theme);
  bool get hasStagedBehavior => hideMeetings || weddingOff || heroMotionOff || applyTheme || liveUrl.trim().isNotEmpty;

  factory SeasonWorkspaceBehavior.initial({
    required String seasonKey, required bool isNew, required bool? storedReplacesRegular,
    required SeasonPreset? existingPreset, required String? docId, required bool hasTheme,
  }) {
    final defs = PresetRequest.workspaceDefaultsFor(seasonKey, hasTheme: hasTheme);
    if (isNew) return SeasonWorkspaceBehavior(options: defs);
    final replaces = storedReplacesRegular ?? true;
    final owned = existingPreset != null && docId != null && existingPreset.seasonId == docId ? existingPreset : null;
    final rest = owned != null
        ? workspaceToggleOptions.where((k) => k != PresetOption.replaceRegular && owned.has(k) && (k != PresetOption.theme || hasTheme))
        : defs.where((k) => k != PresetOption.replaceRegular);
    return SeasonWorkspaceBehavior(
      options: {if (replaces) PresetOption.replaceRegular, ...rest},
      liveUrl: owned?.stagedLiveUrl ?? '',
      customized: {
        if (replaces != defs.contains(PresetOption.replaceRegular)) PresetOption.replaceRegular,
        if (owned != null) ...workspaceToggleOptions.where((k) => k != PresetOption.replaceRegular),
      },
    );
  }

  SeasonWorkspaceBehavior withSeasonKey(String newKey, {required bool hasTheme}) {
    final defs = PresetRequest.workspaceDefaultsFor(newKey, hasTheme: hasTheme);
    return SeasonWorkspaceBehavior(
      options: {for (final k in workspaceToggleOptions) if ((k != PresetOption.theme || hasTheme) && (customized.contains(k) ? options.contains(k) : defs.contains(k))) k},
      liveUrl: liveUrl, customized: customized,
    );
  }

  SeasonWorkspaceBehavior withToggle(String option, bool enabled) => SeasonWorkspaceBehavior(
        options: enabled ? {...options, option} : ({...options}..remove(option)), liveUrl: liveUrl, customized: {...customized, option},
      );

  SeasonWorkspaceBehavior withLiveUrl(String url) => SeasonWorkspaceBehavior(options: options, liveUrl: url, customized: customized);
  bool sameConfig(SeasonWorkspaceBehavior other) => liveUrl.trim() == other.liveUrl.trim() && options.length == other.options.length && options.containsAll(other.options);
}

String? workspaceLiveUrlProblem(String liveUrl) =>
    liveUrl.trim().isEmpty || (liveUrl.trim().length <= presetMaxUrl && _httpRe.hasMatch(liveUrl.trim())) ? null : 'liveUrl';

/// Atomic multi-doc writes for saving a season from the unified Season Workspace.
Map<String, Map<String, dynamic>> planWorkspaceSave({
  required String seasonId, required Map<String, dynamic> seasonWrite, required Season seasonAfterSave,
  required SeasonWorkspaceBehavior behavior, required Map<String, dynamic>? storedFeatures,
  required DateTime now, required String? seasonTheme, Iterable<Liturgy> liturgies = const [],
}) {
  final existing = SeasonPreset.fromMap(storedFeatures?['seasonPreset']);
  final owns = existing != null && existing.seasonId == seasonId;
  final live = behavior.liveUrl.trim(), pdf = seasonAfterSave.program.attachmentUrl.trim();
  final writes = <String, Map<String, dynamic>>{'seasons/$seasonId': {...seasonWrite, 'replacesRegular': behavior.replacesRegular}};
  if (!behavior.hasStagedBehavior && !(behavior.replacesRegular && owns)) {
    if (owns) writes['settings/features'] = {'seasonPreset': null};
    return writes;
  }
  final applied = planApply(
    r: PresetRequest(
      options: {...behavior.options.where((o) => o != PresetOption.theme || seasonTheme != null), if (live.isNotEmpty) PresetOption.live, if (pdf.isNotEmpty) PresetOption.pdf},
      liveUrl: live, attachmentUrl: pdf, attachmentLabelAr: seasonAfterSave.program.attachmentLabelAr, attachmentLabelEn: seasonAfterSave.program.attachmentLabelEn,
    ),
    season: seasonAfterSave, sections: const {}, sectionKeys: const [], heroMotion: true, weddingBookingOff: false,
    liveUrl: '', liveEndsAt: null, now: now, seasonTheme: seasonTheme,
    liveEnd: live.isEmpty ? null : presetLiveEnd(season: seasonAfterSave, liturgies: liturgies, now: now),
  );
  final merged = planApplyOverExpired(applied, existing, now: now, sections: const {});
  writes['settings/features'] = merged.features;
  for (final e in merged.restoredSeasons.entries) { if (e.value.isNotEmpty) writes['seasons/${e.key}'] = e.value; }
  return writes;
}
