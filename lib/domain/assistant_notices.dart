import 'cairo_time.dart';
import 'custom_content.dart' show CustomCategory, CustomPage, resolvePublicLink;
import 'features.dart';
import 'models.dart';
import 'season_preset.dart';

const _bannerTextClip = 300;

/// Immutable summary of an applied [SeasonPreset] for assistant grounding.
class SeasonPresetNotice {
  const SeasonPresetNotice({
    required this.seasonId,
    required this.seasonKey,
    required this.seasonNameAr,
    required this.seasonNameEn,
    required this.phase,
    required this.isStaged,
    required this.hideMeetings,
    required this.weddingOff,
    this.startsAt,
    this.endsAt,
  });

  final String seasonId;
  final String seasonKey;
  final String seasonNameAr;
  final String seasonNameEn;
  final SeasonPresetPhase phase;
  final bool isStaged;
  final bool hideMeetings;
  final bool weddingOff;
  final DateTime? startsAt;
  final DateTime? endsAt;

  bool get hasNotice =>
      (phase == SeasonPresetPhase.beforeStart && isStaged && (hideMeetings || weddingOff)) ||
      (phase == SeasonPresetPhase.running && (hideMeetings || weddingOff));

  String get displayName => _bi(seasonNameAr, seasonNameEn, fallback: seasonKey);

  /// Prompt lines describing upcoming staged pauses (`beforeStart`) or active
  /// seasonal pause explanations (`running`). Empty when no notice applies.
  List<String> promptLines() {
    if (!hasNotice) return const [];
    if (phase == SeasonPresetPhase.beforeStart) {
      return [_beforeStartLine()];
    }
    return [
      if (hideMeetings) _runningMeetingsLine(),
      if (weddingOff) _runningWeddingLine(),
    ];
  }

  /// Concise explanation of a running seasonal wedding pause for `/contact`.
  String? runningWeddingContactNote() {
    if (phase != SeasonPresetPhase.running || !weddingOff) return null;
    final until = _formatResumeBound(endsAt);
    final season = displayName.isNotEmpty ? ' during $displayName' : ' during the current church season';
    return 'Wedding (فرح) hall bookings are paused$season$until; say so clearly if asked.';
  }

  String signature() =>
      '$seasonId|${phase.name}|$isStaged|$hideMeetings|$weddingOff|${startsAt?.millisecondsSinceEpoch}|${endsAt?.millisecondsSinceEpoch}|$displayName';

  String _beforeStartLine() {
    final affected = <String>[
      if (hideMeetings) 'Sunday school & meetings will be paused',
      if (weddingOff) 'wedding (فرح) hall bookings will be paused',
    ].join(' and ');
    final window = _formatWindow(startsAt, endsAt);
    final resume = _formatResumeBound(endsAt);
    return 'Upcoming seasonal schedule change ($displayName$window): $affected$resume. '
        'Until then, current schedules remain active.';
  }

  String _runningMeetingsLine() {
    final resume = _formatResumeBound(endsAt);
    return 'Sunday school & meetings are currently paused for $displayName$resume.';
  }

  String _runningWeddingLine() {
    final resume = _formatResumeBound(endsAt);
    return 'Wedding (فرح) hall bookings are currently paused for $displayName$resume.';
  }
}

/// Immutable summary of the Home announcement banner for assistant grounding.
class HomeBannerNotice {
  const HomeBannerNotice({
    required this.textAr,
    required this.textEn,
    this.link = '',
  });

  final String textAr;
  final String textEn;
  final String link;

  bool get isEmpty => textAr.isEmpty && textEn.isEmpty;

  String get displayText => _bi(textAr, textEn);

  List<String> promptLines() {
    if (isEmpty) return const [];
    final linkSuffix = link.isNotEmpty ? ' Link: $link' : '';
    return [
      '',
      '## Home announcement banner',
      '- $displayText$linkSuffix',
    ];
  }

  String signature() => '$textAr\u0000$textEn\u0000$link';
}

/// Resolves the assistant [SeasonPresetNotice] from [features], [seasons], and [now].
SeasonPresetNotice? resolveSeasonPresetNotice(
  FeatureSettings features,
  List<Season> seasons,
  DateTime now,
) {
  final p = features.seasonPreset;
  if (p == null) return null;
  final phase = p.phaseAt(now);
  if (phase == SeasonPresetPhase.expired) return null;
  final hideMeetings = p.has(PresetOption.hideMeetings);
  final weddingOff = p.has(PresetOption.weddingOff);
  if (!hideMeetings && !weddingOff) return null;
  if (phase == SeasonPresetPhase.beforeStart && !p.isStaged) return null;
  final matched = _findSeason(seasons, p);
  return SeasonPresetNotice(
    seasonId: p.seasonId,
    seasonKey: p.seasonKey,
    seasonNameAr: matched?.nameAr.trim() ?? '',
    seasonNameEn: matched?.nameEn.trim() ?? '',
    phase: phase,
    isStaged: p.isStaged,
    hideMeetings: hideMeetings,
    weddingOff: weddingOff,
    startsAt: p.startsAt,
    endsAt: p.endsAt,
  );
}

/// Resolves the assistant [HomeBannerNotice] from [features], honoring
/// [FeatureSettings.showHomeBlock] and gating internal links via [resolvePublicLink].
HomeBannerNotice? resolveHomeBannerNotice(
  FeatureSettings features, {
  Iterable<CustomPage>? pages,
  Iterable<CustomCategory>? categories,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
}) {
  if (!features.showHomeBlock(HomeBlocks.banner)) return null;
  final ar = _clip(features.bannerAr.trim(), _bannerTextClip);
  final en = _clip(features.bannerEn.trim(), _bannerTextClip);
  if (ar.isEmpty && en.isEmpty) return null;
  final link = resolvePublicLink(
        features.bannerLink,
        features: features,
        pages: pages,
        categories: categories,
        pageSlugs: pageSlugs,
        categorySlugs: categorySlugs,
      ) ??
      '';
  return HomeBannerNotice(textAr: ar, textEn: en, link: link);
}

Season? _findSeason(List<Season> seasons, SeasonPreset p) {
  for (final s in seasons) {
    if (s.id == p.seasonId) return s;
  }
  for (final s in seasons) {
    if (p.seasonKey.isNotEmpty && s.key == p.seasonKey) return s;
  }
  return null;
}

String _bi(String ar, String en, {String fallback = ''}) {
  if (en.isNotEmpty && ar.isNotEmpty) return '$en ($ar)';
  if (en.isNotEmpty) return en;
  if (ar.isNotEmpty) return ar;
  return fallback;
}

String _clip(String s, int max) => s.length <= max ? s : '${s.substring(0, max).trimRight()}…';

String _two(int n) => n.toString().padLeft(2, '0');

String _formatBound(DateTime d, {required bool isStart}) {
  final c = CairoTime.fromInstant(d);
  final ymd = '${c.year}-${_two(c.month)}-${_two(c.day)}';
  final isDayBound = isStart ? (c.hour == 0 && c.minute == 0) : (c.hour == 23 && c.minute == 59);
  return isDayBound ? ymd : '$ymd ${_two(c.hour)}:${_two(c.minute)}';
}

String _formatWindow(DateTime? start, DateTime? end) {
  if (start == null && end == null) return '';
  final s = start != null ? _formatBound(start, isStart: true) : 'open';
  final e = end != null ? _formatBound(end, isStart: false) : 'open';
  return ', $s -> $e';
}

String _formatResumeBound(DateTime? endsAt) {
  if (endsAt == null) return '';
  return ' (resumes ${_formatBound(endsAt, isStart: false)})';
}
