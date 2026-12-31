// Pure-Dart seasonal schedule templates and bulk generators (no Flutter imports).
import 'cairo_time.dart';
import 'coptic_calendar.dart';
import 'models.dart';
import 'occasion_theme.dart' show orthodoxEaster;
import 'season_keys.dart';
import 'season_mode.dart' show inclusiveSeasonEndDate;

const int maxBulkRevivalDays = 31;
enum ScheduleApplyMode { append, replace }

final _hmRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
final _arabicDigitsRe = RegExp(r'[\u0660-\u0669\u06F0-\u06F9]');

String normalizeSeasonHm(String raw) {
  final s = raw.trim().replaceAllMapped(_arabicDigitsRe, (m) => '${m.group(0)!.codeUnitAt(0) & 0x0F}');
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s);
  if (m == null) return s;
  final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return s;
  return '${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}';
}

bool isValidSeasonHm(String hm) => _hmRe.hasMatch(normalizeSeasonHm(hm));

class SeasonPrayerPatch {
  final String? docId, type, nameAr, start, end, placeAr, speakerAr, topicAr;
  final DateTime? date;
  final int? weekday, order;
  final bool? visible;
  final bool clearWeekday;
  const SeasonPrayerPatch({this.docId, this.type, this.nameAr, this.date, this.weekday, this.clearWeekday = false, this.start, this.end, this.placeAr, this.speakerAr, this.topicAr, this.order, this.visible});
}

class SeasonWriteContext {
  final String seasonKey;
  final int order;
  final bool isCreate;
  const SeasonWriteContext({required this.seasonKey, required this.order, required this.isCreate});
}

class SeasonPrayerDraft {
  final String uid, type, nameAr, start, end, placeAr, speakerAr, topicAr;
  final String? docId;
  final DateTime? date;
  final int? weekday;
  final int order;
  final bool visible;
  final bool sample;

  const SeasonPrayerDraft({required this.uid, this.docId, this.type = 'vespers', this.nameAr = '', this.date, this.weekday, this.start = '18:00', this.end = '', this.placeAr = '', this.speakerAr = '', this.topicAr = '', this.order = 0, this.visible = true, this.sample = false});

  factory SeasonPrayerDraft.fromDoc(String id, Map<String, dynamic> m) {
    final l = Liturgy.fromMap(id, m);
    return SeasonPrayerDraft(uid: 'doc_$id', docId: id, type: l.type, nameAr: l.nameAr, date: l.date, weekday: l.date == null ? l.weekday : null, start: l.start, end: l.end, placeAr: l.placeAr, speakerAr: l.program.speakerAr, topicAr: l.program.topicAr, order: l.order, visible: l.visible, sample: l.sample);
  }

  /// Serializes this row for `AdminDraftStore` local draft storage.
  Map<String, dynamic> toDraftMap() => {
    'uid': uid,
    if (docId != null) 'docId': docId,
    'type': type,
    'nameAr': nameAr,
    if (date != null) 'date': date,
    if (weekday != null) 'weekday': weekday,
    'start': start,
    'end': end,
    'placeAr': placeAr,
    'speakerAr': speakerAr,
    'topicAr': topicAr,
    'order': order,
    'visible': visible,
    if (sample) 'sample': sample,
  };

  /// Reconstructs a [SeasonPrayerDraft] decoded from `AdminDraftStore`.
  factory SeasonPrayerDraft.fromDraftMap(Map<String, dynamic> m) {
    final rawOrder = m['order'];
    final order = rawOrder is num && rawOrder.isFinite ? rawOrder.toInt() : 0;
    final rawUid = m['uid'];
    final rawDocId = m['docId'];
    final rawDate = m['date'];
    final rawWeekday = m['weekday'];
    final weekday = rawWeekday is num && rawWeekday.isFinite ? rawWeekday.toInt() : null;
    return SeasonPrayerDraft(
      uid: rawUid is String && rawUid.isNotEmpty ? rawUid : 'draft_$order',
      docId: rawDocId is String && rawDocId.isNotEmpty ? rawDocId : null,
      type: m['type'] is String && (m['type'] as String).isNotEmpty ? m['type'] as String : 'vespers',
      nameAr: m['nameAr'] is String ? m['nameAr'] as String : '',
      date: rawDate is DateTime ? rawDate : (rawDate is String ? DateTime.tryParse(rawDate) : null),
      weekday: weekday,
      start: m['start'] is String ? m['start'] as String : '18:00',
      end: m['end'] is String ? m['end'] as String : '',
      placeAr: m['placeAr'] is String ? m['placeAr'] as String : '',
      speakerAr: m['speakerAr'] is String ? m['speakerAr'] as String : '',
      topicAr: m['topicAr'] is String ? m['topicAr'] as String : '',
      order: order,
      visible: m['visible'] is bool ? m['visible'] as bool : true,
      sample: m['sample'] == true,
    );
  }

  SeasonPrayerDraft withPatch(SeasonPrayerPatch p) => SeasonPrayerDraft(
    uid: uid, docId: p.docId ?? docId, type: p.type ?? type, nameAr: p.nameAr ?? nameAr,
    date: p.date ?? date, weekday: p.clearWeekday ? null : (p.weekday ?? weekday),
    start: p.start ?? start, end: p.end ?? end, placeAr: p.placeAr ?? placeAr,
    speakerAr: p.speakerAr ?? speakerAr, topicAr: p.topicAr ?? topicAr, order: p.order ?? order, visible: p.visible ?? visible, sample: sample,
  );

  Map<String, dynamic> toFirestoreMap(SeasonWriteContext ctx) => {
    'type': type, 'nameAr': nameAr.trim(), 'date': date, 'weekday': date != null ? null : weekday,
    'start': normalizeSeasonHm(start), 'end': end.trim().isEmpty ? '' : normalizeSeasonHm(end),
    'placeAr': placeAr.trim(), 'speakerAr': speakerAr.trim(), 'topicAr': topicAr.trim(),
    'seasonKey': ctx.seasonKey, 'order': ctx.order, 'visible': visible, 'deletedAt': null, if (ctx.isCreate) 'replacesDay': false,
  };

  Object _contentKey() => (type, nameAr.trim(), _dayKey(date), weekday, normalizeSeasonHm(start), normalizeSeasonHm(end), placeAr.trim(), speakerAr.trim(), topicAr.trim(), visible);
  bool sameContentAs(SeasonPrayerDraft o) => _contentKey() == o._contentKey();
}

(int, int, int)? _dayKey(DateTime? d) {
  if (d == null) return null;
  final c = CairoTime.calendarDate(d);
  return (c.year, c.month, c.day);
}

DateTime _cairoDay(DateTime t) { final c = CairoTime.calendarDate(t); return CairoTime.at(c.year, c.month, c.day); }

DateTime _cairoInclusiveEndDay(DateTime t) { final c = inclusiveSeasonEndDate(t); return CairoTime.at(c.year, c.month, c.day); }

const _holyWeekSpec = [
  (0, 'mass', 'سبت لعازر', '07:00', '10:00'),
  (1, 'mass', 'أحد الشعانين', '07:00', '11:00'),
  (1, 'other', 'الجناز العام', '11:00', '12:00'),
  (2, 'praise', 'البصخة الصباحية — الاثنين', '09:00', '12:00'),
  (2, 'vespers', 'البصخة المسائية — الاثنين', '18:00', '21:00'),
  (3, 'praise', 'البصخة الصباحية — الثلاثاء', '09:00', '12:00'),
  (3, 'vespers', 'البصخة المسائية — الثلاثاء', '18:00', '21:00'),
  (4, 'praise', 'البصخة الصباحية — الأربعاء', '09:00', '12:00'),
  (4, 'vespers', 'البصخة المسائية — الأربعاء', '18:00', '21:00'),
  (5, 'praise', 'صلاة اللقان — خميس العهد', '08:00', '10:00'),
  (5, 'mass', 'خميس العهد', '10:00', '14:00'),
  (6, 'praise', 'الجمعة العظيمة', '06:00', '18:00'),
  (7, 'praise', 'سبت النور — أبو غلمسيس', '00:00', '04:00'),
  (7, 'mass', 'قداس سبت النور', '04:00', '06:00'),
  (7, 'mass', 'قداس عيد القيامة', '19:00', '00:30'),
];

const _jonahFastSpec = [
  (0, 'mass', 'قداس صوم يونان (قداسات متأخرة) — الاثنين', '13:00', '15:30'),
  (1, 'mass', 'قداس صوم يونان (قداسات متأخرة) — الثلاثاء', '13:00', '15:30'),
  (2, 'mass', 'قداس صوم يونان (قداسات متأخرة) — الأربعاء', '13:00', '15:30'),
  (3, 'mass', 'قداس فصح يونان — الخميس', '08:00', '11:00'),
];

final List<(int, String, String, String, String)> _marianRevivalSpec = List.unmodifiable([
  for (var day = 1; day <= 15; day++)
    (day - 1, 'vespers', 'نهضة صوم السيدة العذراء — اليوم $day', '18:30', '21:00'),
  (15, 'mass', 'قداس عيد صعود جسد السيدة العذراء', '07:00', '10:00'),
]);

enum SeasonScheduleTemplateKind { holyWeek, kiahk, jonahFast, marianRevival }

class SeasonTemplateConfig {
  final DateTime? startsAt, endsAt, fallbackAnchor;
  final String placeAr;
  final int uidSeed;
  const SeasonTemplateConfig({
    this.startsAt,
    this.endsAt,
    this.fallbackAnchor,
    this.placeAr = '',
    this.uidSeed = 0,
  });
}

class HolyWeekConfig extends SeasonTemplateConfig {
  const HolyWeekConfig({super.startsAt, super.endsAt, super.fallbackAnchor, super.placeAr, super.uidSeed});
}

class SeasonScheduleTemplateSpec {
  final SeasonScheduleTemplateKind kind;
  final String seasonKey;
  final String labelKey;
  final String buttonKey;
  final List<SeasonPrayerDraft> Function(SeasonTemplateConfig cfg) build;
  const SeasonScheduleTemplateSpec({
    required this.kind,
    required this.seasonKey,
    required this.labelKey,
    required this.buttonKey,
    required this.build,
  });
}

DateTime _upcomingMovableSeasonStart(DateTime? fallbackAnchor, {required int startOffset, required int spanDays}) {
  final ref = _cairoDay(fallbackAnchor ?? CairoTime.now());
  final refUtc = DateTime.utc(ref.year, ref.month, ref.day);
  var year = ref.year;
  var easter = orthodoxEaster(year);
  if (refUtc.isAfter(easter.add(Duration(days: startOffset + spanDays)))) {
    year += 1;
    easter = orthodoxEaster(year);
  }
  final startUtc = easter.add(Duration(days: startOffset));
  return CairoTime.at(startUtc.year, startUtc.month, startUtc.day);
}

DateTime _upcomingCopticSeasonStart(DateTime? fallbackAnchor, {required int month, required int startDay, required int endDay}) {
  final ref = _cairoDay(fallbackAnchor ?? CairoTime.now());
  final refUtc = DateTime.utc(ref.year, ref.month, ref.day);
  var copticYear = CopticDate.fromGregorian(refUtc).year;
  if (refUtc.isAfter(CopticDate(copticYear, month, endDay).toGregorian())) {
    copticYear += 1;
  }
  final startUtc = CopticDate(copticYear, month, startDay).toGregorian();
  return CairoTime.at(startUtc.year, startUtc.month, startUtc.day);
}

DateTime _anchoredStart(SeasonTemplateConfig cfg, DateTime? endDay, int defaultSpanDays, DateTime defaultFallback) {
  if (cfg.startsAt != null) return _cairoDay(cfg.startsAt!);
  if (endDay != null) return CairoTime.at(endDay.year, endDay.month, endDay.day - defaultSpanDays);
  return defaultFallback;
}

DateTime _clampDay(DateTime day, DateTime? endDay) {
  if (endDay == null) return day;
  return day.isAfter(endDay) ? endDay : day;
}

int _calendarDayDiff(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Target date range for rebasing auto-populated seasonal schedule drafts.
class SeasonDateWindow {
  final DateTime? startsAt, endsAt, fallbackAnchor;
  const SeasonDateWindow({this.startsAt, this.endsAt, this.fallbackAnchor});
}

bool _draftsWithinWindow(List<DateTime> days, DateTime? startDay, DateTime? endDay, DateTime? fallbackDay) {
  if (startDay != null || endDay != null) {
    return days.every((d) => (startDay == null || !d.isBefore(startDay)) && (endDay == null || !d.isAfter(endDay)));
  }
  if (fallbackDay == null) return true;
  return days.every((d) => d.year == fallbackDay.year);
}

DateTime _rebaseAnchor(SeasonDateWindow w, DateTime? endDay, int spanDays) {
  if (w.startsAt != null) return _cairoDay(w.startsAt!);
  if (endDay != null) return CairoTime.at(endDay.year, endDay.month, endDay.day - spanDays);
  return _cairoDay(w.fallbackAnchor!);
}

SeasonPrayerDraft _cloneDetachedDraft(SeasonPrayerDraft it, {required String uid, required DateTime? date}) =>
    SeasonPrayerDraft(
      uid: uid,
      type: it.type,
      nameAr: it.nameAr,
      date: date,
      weekday: it.weekday,
      start: it.start,
      end: it.end,
      placeAr: it.placeAr,
      speakerAr: it.speakerAr,
      topicAr: it.topicAr,
      order: it.order,
      visible: it.visible,
      sample: it.sample,
    );

SeasonPrayerDraft _rebaseSingleDraft(SeasonPrayerDraft it, DateTime firstDay, DateTime anchor, DateTime? endDay) {
  final shifted = it.date == null ? null : _clampDay(CairoTime.at(anchor.year, anchor.month, anchor.day + _calendarDayDiff(firstDay, _cairoDay(it.date!))), endDay);
  return _cloneDetachedDraft(it, uid: 'tpl_${it.uid}', date: shifted);
}

/// Clears `docId` from auto-populated seasonal drafts so saving a new season
/// creates new liturgy docs instead of binding to or overwriting another season.
List<SeasonPrayerDraft> detachSeasonDrafts(List<SeasonPrayerDraft> drafts) => [
      for (final it in drafts)
        _cloneDetachedDraft(
          it,
          uid: it.uid.startsWith('tpl_') ? it.uid : 'tpl_${it.uid}',
          date: it.date,
        ),
    ];

SeasonPrayerDraft _reconcileSingleRestoredDraft(
  SeasonPrayerDraft d,
  Map<String, SeasonPrayerDraft> initialById,
  Set<String> claimed,
) {
  if (d.docId != null || !d.uid.startsWith('tpl_doc_')) return d;
  final id = d.uid.substring('tpl_doc_'.length);
  if (!initialById.containsKey(id) || !claimed.add(id)) return d;
  return SeasonPrayerDraft(
    uid: 'doc_$id',
    docId: id,
    type: d.type,
    nameAr: d.nameAr,
    date: d.date,
    weekday: d.weekday,
    start: d.start,
    end: d.end,
    placeAr: d.placeAr,
    speakerAr: d.speakerAr,
    topicAr: d.topicAr,
    order: d.order,
    visible: d.visible,
    sample: d.sample,
  );
}

/// Reconciles pre-change detached rows (`docId == null`, `uid == 'tpl_doc_<id>'`)
/// back to their loaded liturgy identities in [initial] so restoring a legacy
/// draft for an unrebased new season does not soft-delete and recreate them.
List<SeasonPrayerDraft> reconcileRestoredSeasonDrafts(
  List<SeasonPrayerDraft> restored,
  List<SeasonPrayerDraft> initial,
) {
  if (initial.isEmpty || restored.isEmpty) return restored;
  final initialById = _indexByDocId(initial);
  if (initialById.isEmpty) return restored;
  final claimed = {for (final d in restored) if (d.docId != null) d.docId!};
  return [for (final d in restored) _reconcileSingleRestoredDraft(d, initialById, claimed)];
}

/// Returns the most recent seasonal cluster of dated drafts (plus all undated
/// drafts) so rebasing a brand-new season across multiple historical years only
/// copies from the latest prior occurrence while keeping cross-year seasons
/// such as Kiahk (Dec–Jan) intact.
List<SeasonPrayerDraft> latestSeasonProgramDrafts(List<SeasonPrayerDraft> drafts) {
  final datedDays = [for (final d in drafts) if (d.date != null) _cairoDay(d.date!)];
  if (datedDays.length < 2) return drafts;
  datedDays.sort();
  var clusterStart = datedDays.first;
  for (var i = 1; i < datedDays.length; i++) {
    if (_calendarDayDiff(datedDays[i - 1], datedDays[i]) > 120) {
      clusterStart = datedDays[i];
    }
  }
  if (clusterStart == datedDays.first) return drafts;
  return [
    for (final d in drafts)
      if (d.date == null || !_cairoDay(d.date!).isBefore(clusterStart)) d,
  ];
}

/// Rebases auto-populated seasonal drafts into [window] whenever any dated item
/// falls outside the current season's `[startsAt, endsAt]` range (or outside
/// [SeasonDateWindow.fallbackAnchor]'s year before dates are entered).
/// Detaches `docId` when rebased so saving a new season creates new liturgy docs.
({List<SeasonPrayerDraft> items, bool rebased}) rebaseSeasonDraftsToWindow(
  List<SeasonPrayerDraft> drafts,
  SeasonDateWindow window,
) {
  final days = [for (final d in drafts) if (d.date != null) _cairoDay(d.date!)];
  if (days.isEmpty) return (items: drafts, rebased: false);
  final startDay = window.startsAt == null ? null : _cairoDay(window.startsAt!);
  final endDay = window.endsAt == null ? null : _cairoInclusiveEndDay(window.endsAt!);
  if (startDay != null && endDay != null && endDay.isBefore(startDay)) return (items: drafts, rebased: false);
  final fallbackDay = window.fallbackAnchor == null ? null : _cairoDay(window.fallbackAnchor!);
  if (_draftsWithinWindow(days, startDay, endDay, fallbackDay)) return (items: drafts, rebased: false);
  if (startDay == null && endDay == null && fallbackDay == null) return (items: drafts, rebased: false);
  days.sort();
  final firstDay = days.first;
  final anchor = _rebaseAnchor(window, endDay, _calendarDayDiff(firstDay, days.last));
  return (items: [for (final it in drafts) _rebaseSingleDraft(it, firstDay, anchor, endDay)], rebased: true);
}

/// Whether [d] belongs to the season's Cairo `[startsAt, endsAt)` date window.
///
/// Undated drafts (`d.date == null`) are always included. Dated drafts are
/// compared by Cairo calendar day using [inclusiveSeasonEndDate] semantics for
/// `endsAt`, leaving any null bound unbounded.
bool isSeasonDraftInWindow(SeasonPrayerDraft d, DateTime? startsAt, DateTime? endsAt) {
  final date = d.date;
  if (date == null) return true;
  final day = _cairoDay(date);
  if (startsAt != null && day.isBefore(_cairoDay(startsAt))) return false;
  if (endsAt != null && day.isAfter(_cairoInclusiveEndDay(endsAt))) return false;
  return true;
}

bool _draftInSeasonWindow(SeasonPrayerDraft it, DateTime? startsAt, DateTime? endsAt) {
  final c = CairoTime.calendarDate(it.date!);
  final norm = normalizeSeasonHm(it.start);
  if (_hmRe.hasMatch(norm)) {
    final p = norm.split(':');
    final startInstant = CairoTime.at(c.year, c.month, c.day, int.parse(p[0]) * 60 + int.parse(p[1]));
    return (startsAt == null || !startInstant.isBefore(startsAt)) && (endsAt == null || startInstant.isBefore(endsAt));
  }
  final dayStart = CairoTime.at(c.year, c.month, c.day);
  final dayEnd = CairoTime.at(c.year, c.month, c.day + 1);
  return (startsAt == null || startsAt.isBefore(dayEnd)) && (endsAt == null || endsAt.isAfter(dayStart));
}

int countOutOfRangeSeasonDrafts(List<SeasonPrayerDraft> items, DateTime? startsAt, DateTime? endsAt) {
  if ((startsAt == null && endsAt == null) || (startsAt != null && endsAt != null && !endsAt.isAfter(startsAt))) return 0;
  return items.where((it) => it.date != null && !_draftInSeasonWindow(it, startsAt, endsAt)).length;
}

List<SeasonPrayerDraft> _buildOffsetTemplate(
  List<(int, String, String, String, String)> spec,
  SeasonTemplateConfig cfg, {
  required String uidPrefix,
  required int defaultSpanDays,
  required DateTime defaultFallback,
}) {
  final endDay = cfg.endsAt == null ? null : _cairoInclusiveEndDay(cfg.endsAt!);
  final anchor = _anchoredStart(cfg, endDay, defaultSpanDays, defaultFallback);
  if (endDay != null && endDay.isBefore(anchor)) return const [];
  return [
    for (var i = 0; i < spec.length; i++)
      SeasonPrayerDraft(
        uid: '${uidPrefix}_${cfg.uidSeed}_$i',
        type: spec[i].$2,
        nameAr: spec[i].$3,
        date: _clampDay(CairoTime.at(anchor.year, anchor.month, anchor.day + spec[i].$1), endDay),
        start: spec[i].$4,
        end: spec[i].$5,
        placeAr: cfg.placeAr.trim(),
        order: (i + 1) * 10,
      ),
  ];
}

final List<(int, String, String, String, String)> _holyWeekSundayStartSpec = List.unmodifiable([
  for (final s in _holyWeekSpec)
    if (s.$1 > 0) (s.$1 - 1, s.$2, s.$3, s.$4, s.$5),
]);

bool _isSundayStart(DateTime? startsAt) => startsAt != null && CairoTime.calendarDate(startsAt).weekday == DateTime.sunday;

List<SeasonPrayerDraft> buildHolyWeekTemplate([SeasonTemplateConfig cfg = const HolyWeekConfig()]) {
  final fallback = _upcomingMovableSeasonStart(cfg.fallbackAnchor, startOffset: -8, spanDays: 7);
  final endDay = cfg.endsAt == null ? null : _cairoInclusiveEndDay(cfg.endsAt!);
  final anchorStart = _anchoredStart(cfg, endDay, 7, fallback);
  return _buildOffsetTemplate(
    _isSundayStart(anchorStart) ? _holyWeekSundayStartSpec : _holyWeekSpec,
    cfg,
    uidPrefix: 'hw',
    defaultSpanDays: 7,
    defaultFallback: fallback,
  );
}

List<SeasonPrayerDraft> buildJonahFastTemplate([SeasonTemplateConfig cfg = const SeasonTemplateConfig()]) =>
    _buildOffsetTemplate(
      _jonahFastSpec,
      cfg,
      uidPrefix: 'jf',
      defaultSpanDays: 3,
      defaultFallback: _upcomingMovableSeasonStart(cfg.fallbackAnchor, startOffset: -69, spanDays: 3),
    );

List<SeasonPrayerDraft> buildMarianRevivalTemplate([SeasonTemplateConfig cfg = const SeasonTemplateConfig()]) =>
    _buildOffsetTemplate(
      _marianRevivalSpec,
      cfg,
      uidPrefix: 'marian',
      defaultSpanDays: 15,
      defaultFallback: _upcomingCopticSeasonStart(cfg.fallbackAnchor, month: 12, startDay: 1, endDay: 16),
    );

(DateTime, DateTime) _kiahkRange(SeasonTemplateConfig cfg) {
  if (cfg.startsAt != null) {
    final startDay = _cairoDay(cfg.startsAt!);
    final endDay = cfg.endsAt != null ? _cairoInclusiveEndDay(cfg.endsAt!) : CairoTime.at(startDay.year, startDay.month, startDay.day + 27);
    return (startDay, endDay);
  }
  if (cfg.endsAt != null) {
    final endDay = _cairoInclusiveEndDay(cfg.endsAt!);
    return (CairoTime.at(endDay.year, endDay.month, endDay.day - 27), endDay);
  }
  final startDay = _upcomingCopticSeasonStart(cfg.fallbackAnchor, month: 4, startDay: 1, endDay: 28);
  return (startDay, CairoTime.at(startDay.year, startDay.month, startDay.day + 27));
}

List<SeasonPrayerDraft> buildKiahkVigilsTemplate([SeasonTemplateConfig cfg = const SeasonTemplateConfig()]) {
  final (startDay, endDay) = _kiahkRange(cfg);
  if (endDay.isBefore(startDay)) return const [];
  final place = cfg.placeAr.trim();
  final items = <SeasonPrayerDraft>[];
  for (var offset = 0;; offset++) {
    final day = CairoTime.at(startDay.year, startDay.month, startDay.day + offset);
    if (day.isAfter(endDay)) break;
    if (CairoTime.calendarDate(day).weekday != DateTime.saturday) continue;
    items.add(SeasonPrayerDraft(
      uid: 'kiahk_${cfg.uidSeed}_${items.length}',
      type: 'praise',
      nameAr: 'سهرات تسبحة كيهك',
      date: day,
      start: '21:00',
      end: '04:30',
      placeAr: place,
      order: (items.length + 1) * 10,
    ));
    final sunday = CairoTime.at(day.year, day.month, day.day + 1);
    if (!sunday.isAfter(endDay)) {
      items.add(SeasonPrayerDraft(
        uid: 'kiahk_${cfg.uidSeed}_${items.length}',
        type: 'mass',
        nameAr: 'قداس فجر الأحد',
        date: sunday,
        start: '04:30',
        end: '07:00',
        placeAr: place,
        order: (items.length + 1) * 10,
      ));
    }
  }
  return items;
}

final List<SeasonScheduleTemplateSpec> seasonScheduleTemplates = List.unmodifiable([
  const SeasonScheduleTemplateSpec(
    kind: SeasonScheduleTemplateKind.holyWeek,
    seasonKey: SeasonKeys.holyWeek,
    labelKey: 'spHolyWeekBtn',
    buttonKey: 'sp-holy-week-btn',
    build: buildHolyWeekTemplate,
  ),
  const SeasonScheduleTemplateSpec(
    kind: SeasonScheduleTemplateKind.kiahk,
    seasonKey: SeasonKeys.kiahk,
    labelKey: 'spKiahkBtn',
    buttonKey: 'sp-kiahk-btn',
    build: buildKiahkVigilsTemplate,
  ),
  const SeasonScheduleTemplateSpec(
    kind: SeasonScheduleTemplateKind.jonahFast,
    seasonKey: SeasonKeys.jonahFast,
    labelKey: 'spJonahFastBtn',
    buttonKey: 'sp-jonah-fast-btn',
    build: buildJonahFastTemplate,
  ),
  const SeasonScheduleTemplateSpec(
    kind: SeasonScheduleTemplateKind.marianRevival,
    seasonKey: SeasonKeys.marian,
    labelKey: 'spMarianBtn',
    buttonKey: 'sp-marian-btn',
    build: buildMarianRevivalTemplate,
  ),
]);

SeasonScheduleTemplateSpec? primaryTemplateForSeasonKey(String seasonKey) {
  final k = seasonKey.trim();
  for (final spec in seasonScheduleTemplates) {
    if (spec.seasonKey == k) return spec;
  }
  return null;
}

List<SeasonScheduleTemplateSpec> secondaryTemplatesForSeasonKey(String seasonKey) {
  final k = seasonKey.trim();
  return [for (final spec in seasonScheduleTemplates) if (spec.seasonKey != k) spec];
}

class RevivalBulkConfig {
  final DateTime startsAt, endsAt;
  final String startTime, endTime, serviceType, titlePrefix, placeAr;
  final int maxDays, uidSeed;
  const RevivalBulkConfig({required this.startsAt, required this.endsAt, required this.startTime, this.endTime = '', this.serviceType = 'vespers', this.titlePrefix = 'صلاة النهضة', this.placeAr = '', this.maxDays = maxBulkRevivalDays, this.uidSeed = 0});
}

({List<SeasonPrayerDraft> items, bool capped}) buildRevivalBulkSchedule(RevivalBulkConfig cfg) {
  final startDay = _cairoDay(cfg.startsAt), endDay = _cairoInclusiveEndDay(cfg.endsAt);
  if (endDay.isBefore(startDay) || cfg.maxDays <= 0) return (items: const [], capped: false);
  final sTime = normalizeSeasonHm(cfg.startTime), eTime = cfg.endTime.trim().isEmpty ? '' : normalizeSeasonHm(cfg.endTime);
  final prefix = cfg.titlePrefix.trim().isEmpty ? 'صلاة النهضة' : cfg.titlePrefix.trim();
  final items = <SeasonPrayerDraft>[];
  var capped = false;
  for (var i = 0;; i++) {
    final day = CairoTime.at(startDay.year, startDay.month, startDay.day + i);
    if (day.isAfter(endDay)) break;
    if (i >= cfg.maxDays) { capped = true; break; }
    items.add(SeasonPrayerDraft(uid: 'rev_${cfg.uidSeed}_$i', type: cfg.serviceType, nameAr: '$prefix — اليوم ${i + 1}', date: day, start: sTime, end: eTime, placeAr: cfg.placeAr.trim(), order: (i + 1) * 10));
  }
  return (items: items, capped: capped);
}

List<SeasonPrayerDraft> reindexSeasonDrafts(List<SeasonPrayerDraft> items) => [for (var i = 0; i < items.length; i++) items[i].withPatch(SeasonPrayerPatch(order: (i + 1) * 10))];
List<SeasonPrayerDraft> applyScheduleDrafts(List<SeasonPrayerDraft> existing, List<SeasonPrayerDraft> generated, ScheduleApplyMode mode) => reindexSeasonDrafts(mode == ScheduleApplyMode.replace ? generated : [...existing, ...generated]);

bool _hasInvalidEndTime(SeasonPrayerDraft it) {
  if (it.end.trim().isEmpty) return false;
  if (!isValidSeasonHm(it.end)) return true;
  return normalizeSeasonHm(it.end) == normalizeSeasonHm(it.start);
}

String? _validateDraftRow(SeasonPrayerDraft it) {
  if (it.nameAr.trim().isEmpty) return 'spErrTitle';
  if (it.date == null && it.weekday == null) return 'spErrDate';
  if (!isValidSeasonHm(it.start)) return 'spErrStart';
  if (_hasInvalidEndTime(it)) return 'spErrEnd';
  return null;
}

({int rowIndex, String errorKey})? validateSeasonProgram(List<SeasonPrayerDraft> items) {
  for (var i = 0; i < items.length; i++) {
    final err = _validateDraftRow(items[i]);
    if (err != null) return (rowIndex: i, errorKey: err);
  }
  return null;
}

class SeasonProgramBatchRequest {
  final List<SeasonPrayerDraft> initial, current;
  final String seasonKey, idPrefix;
  final String? previousSeasonKey;
  final DateTime? deletedAt;
  const SeasonProgramBatchRequest({
    required this.initial,
    required this.current,
    required this.seasonKey,
    required this.idPrefix,
    this.previousSeasonKey,
    this.deletedAt,
  });
}

Map<String, SeasonPrayerDraft> _indexByDocId(List<SeasonPrayerDraft> drafts) => {for (final d in drafts) if (d.docId != null) d.docId!: d};

void _appendSoftDeletes(
  Map<(String, String), Map<String, dynamic>> updates,
  Map<String, SeasonPrayerDraft> initById,
  List<SeasonPrayerDraft> current,
  DateTime deletedAt, {
  Map<(String, String), Map<String, dynamic>>? rollbackUpdates,
}) {
  final kept = current.map((d) => d.docId).whereType<String>().toSet();
  for (final id in initById.keys) {
    if (!kept.contains(id)) {
      updates[('liturgies', id)] = {'deletedAt': deletedAt};
      rollbackUpdates?[('liturgies', id)] = {'deletedAt': null};
    }
  }
}

Map<String, dynamic>? _rowWritePayload(
  SeasonPrayerDraft next,
  SeasonPrayerDraft? orig, {
  required String seasonKey,
  required int order,
  required bool seasonKeyChanged,
}) {
  if (orig == null || !next.sameContentAs(orig)) {
    return next.toFirestoreMap(SeasonWriteContext(seasonKey: seasonKey, order: order, isCreate: orig == null));
  }
  if (seasonKeyChanged) {
    return {'seasonKey': seasonKey, if (orig.order != next.order) 'order': order};
  }
  if (orig.order != next.order) {
    return next.toFirestoreMap(SeasonWriteContext(seasonKey: seasonKey, order: order, isCreate: false));
  }
  return null;
}

({
  Map<(String, String), Map<String, dynamic>> updates,
  List<(String, String)> deletes,
  List<SeasonPrayerDraft> committed,
  Map<(String, String), Map<String, dynamic>> rollbackUpdates,
}) buildSeasonProgramBatch(SeasonProgramBatchRequest req) {
  final initById = _indexByDocId(req.initial);
  final deletedAt = (req.deletedAt ?? DateTime.now()).toUtc();
  final seasonKeyChanged = req.previousSeasonKey != null && req.previousSeasonKey != req.seasonKey;
  final restoreKey = seasonKeyChanged ? req.previousSeasonKey! : req.seasonKey;
  final updates = <(String, String), Map<String, dynamic>>{};
  final rollbackUpdates = <(String, String), Map<String, dynamic>>{};
  _appendSoftDeletes(updates, initById, req.current, deletedAt, rollbackUpdates: rollbackUpdates);
  final committed = <SeasonPrayerDraft>[];
  for (var i = 0; i < req.current.length; i++) {
    final item = req.current[i], order = (i + 1) * 10, id = item.docId ?? '${req.idPrefix}_$i';
    final orig = item.docId == null ? null : initById[item.docId!];
    final next = item.withPatch(SeasonPrayerPatch(docId: id, order: order));
    final write = _rowWritePayload(next, orig, seasonKey: req.seasonKey, order: order, seasonKeyChanged: seasonKeyChanged);
    if (write != null) {
      updates[('liturgies', id)] = write;
      rollbackUpdates[('liturgies', id)] = _rowRollbackPayload(orig, write, restoreKey: restoreKey, deletedAt: deletedAt);
    }
    committed.add(next);
  }
  return (updates: updates, deletes: const [], committed: committed, rollbackUpdates: rollbackUpdates);
}

/// Compensating write for one committed row: soft-deletes new rows, restores
/// only the moved key/order for minimal patches, and the original content for
/// edited rows.
Map<String, dynamic> _rowRollbackPayload(
  SeasonPrayerDraft? orig,
  Map<String, dynamic> write, {
  required String restoreKey,
  required DateTime deletedAt,
}) {
  if (orig == null) return {'deletedAt': deletedAt};
  if (write.keys.every((k) => k == 'seasonKey' || k == 'order')) {
    return {for (final k in write.keys) k: k == 'seasonKey' ? restoreKey : orig.order};
  }
  return orig.toFirestoreMap(SeasonWriteContext(seasonKey: restoreKey, order: orig.order, isCreate: false));
}

bool hasSeasonProgramChanges(List<SeasonPrayerDraft> initial, List<SeasonPrayerDraft> current) {
  if (initial.length != current.length) return true;
  for (var i = 0; i < current.length; i++) {
    if (initial[i].docId != current[i].docId || !initial[i].sameContentAs(current[i])) return true;
  }
  return false;
}

/// Reconciles an existing season's loaded program baseline and staged drafts
/// against [allCandidates] when the season's date [window] changes.
///
/// Newly in-window candidates are added to both `initial` and `current` so
/// expanding a season's window immediately surfaces them, while already-loaded
/// rows and staged edits/deletions are preserved (so narrowing dates warns
/// non-destructively instead of silently hiding rows) and never-loaded
/// out-of-window documents stay outside the deletion baseline.
({List<SeasonPrayerDraft> initial, List<SeasonPrayerDraft> current}) reconcileSeasonProgramWindow({
  required List<SeasonPrayerDraft> allCandidates,
  required List<SeasonPrayerDraft> previousInitial,
  required List<SeasonPrayerDraft> currentDrafts,
  required SeasonDateWindow window,
}) {
  final prevInitIds = {for (final d in previousInitial) if (d.docId != null) d.docId!};
  final curIds = {for (final d in currentDrafts) if (d.docId != null) d.docId!};
  final newlyIncluded = [
    for (final c in allCandidates)
      if (c.docId != null &&
          !prevInitIds.contains(c.docId) &&
          isSeasonDraftInWindow(c, window.startsAt, window.endsAt))
        c,
  ];
  if (newlyIncluded.isEmpty) {
    return (initial: previousInitial, current: currentDrafts);
  }
  final nextInitial = [...previousInitial, ...newlyIncluded]..sort((a, b) => a.order.compareTo(b.order));
  if (!hasSeasonProgramChanges(previousInitial, currentDrafts)) {
    return (initial: nextInitial, current: List<SeasonPrayerDraft>.of(nextInitial));
  }
  final toAppend = [for (final c in newlyIncluded) if (!curIds.contains(c.docId)) c];
  return (initial: nextInitial, current: [...currentDrafts, ...toAppend]);
}
