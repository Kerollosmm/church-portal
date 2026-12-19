// Pure-Dart seasonal schedule templates and bulk generators (no Flutter imports).
import 'cairo_time.dart';
import 'models.dart';

const int maxBulkRevivalDays = 31;
const int maxSeasonNameLen = 300;
const int maxSeasonPlaceLen = 300;
const int maxSeasonSpeakerLen = 200;
const int maxSeasonTopicLen = 300;

enum ScheduleApplyMode { append, replace }
enum SeasonMembershipPolicy { assignNewKey, keepExisting }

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
  final String? docId, type, nameAr, start, end, placeAr, speakerAr, topicAr, seasonKey;
  final DateTime? date;
  final int? weekday, order;
  final bool? visible;
  final bool clearWeekday;
  const SeasonPrayerPatch({this.docId, this.type, this.nameAr, this.date, this.weekday, this.clearWeekday = false, this.start, this.end, this.placeAr, this.speakerAr, this.topicAr, this.seasonKey, this.order, this.visible});
}

class SeasonWriteContext {
  final String seasonKey;
  final int order;
  final bool isCreate;
  final bool keepExistingSeasonKey;
  const SeasonWriteContext({required this.seasonKey, required this.order, required this.isCreate, this.keepExistingSeasonKey = false});
}

class SeasonPrayerDraft {
  final String uid, type, nameAr, start, end, placeAr, speakerAr, topicAr, seasonKey;
  final String? docId;
  final DateTime? date;
  final int? weekday;
  final int order;
  final bool visible;

  const SeasonPrayerDraft({required this.uid, this.docId, this.type = 'vespers', this.nameAr = '', this.date, this.weekday, this.start = '18:00', this.end = '', this.placeAr = '', this.speakerAr = '', this.topicAr = '', this.seasonKey = '', this.order = 0, this.visible = true});

  factory SeasonPrayerDraft.fromDoc(String id, Map<String, dynamic> m) {
    final l = Liturgy.fromMap(id, m);
    return SeasonPrayerDraft(uid: 'doc_$id', docId: id, type: l.type, nameAr: l.nameAr, date: l.date, weekday: l.date == null ? l.weekday : null, start: l.start, end: l.end, placeAr: l.placeAr, speakerAr: l.program.speakerAr, topicAr: l.program.topicAr, seasonKey: l.seasonKey ?? '', order: l.order, visible: l.visible);
  }

  SeasonPrayerDraft withPatch(SeasonPrayerPatch p) => SeasonPrayerDraft(
    uid: uid, docId: p.docId ?? docId, type: p.type ?? type, nameAr: p.nameAr ?? nameAr,
    date: p.date ?? date, weekday: p.clearWeekday ? null : (p.weekday ?? weekday),
    start: p.start ?? start, end: p.end ?? end, placeAr: p.placeAr ?? placeAr,
    speakerAr: p.speakerAr ?? speakerAr, topicAr: p.topicAr ?? topicAr, seasonKey: p.seasonKey ?? seasonKey, order: p.order ?? order, visible: p.visible ?? visible,
  );

  Map<String, dynamic> _editableFields(int order) => {
    'type': type, 'nameAr': nameAr.trim(), 'start': normalizeSeasonHm(start),
    'end': end.trim().isEmpty ? '' : normalizeSeasonHm(end),
    'placeAr': placeAr.trim(), 'speakerAr': speakerAr.trim(), 'topicAr': topicAr.trim(),
    'order': order, 'visible': visible,
  };

  Map<String, dynamic> toFirestoreMap(SeasonWriteContext ctx) => {
    ..._editableFields(ctx.order),
    'date': date, 'weekday': date != null ? null : weekday,
    'seasonKey': ctx.seasonKey, 'deletedAt': null, if (ctx.isCreate) 'replacesDay': false,
  };

  Map<String, dynamic> diffFirestoreMap(SeasonPrayerDraft orig, SeasonWriteContext ctx) {
    final prev = orig._editableFields(orig.order), next = _editableFields(ctx.order);
    final diff = <String, dynamic>{for (final e in next.entries) if (prev[e.key] != e.value) e.key: e.value};
    if (_dayKey(date) != _dayKey(orig.date) || weekday != orig.weekday) {
      diff['date'] = date;
      diff['weekday'] = date != null ? null : weekday;
    }
    if (!ctx.keepExistingSeasonKey && orig.seasonKey != ctx.seasonKey) diff['seasonKey'] = ctx.seasonKey;
    return diff;
  }

  Object _contentKey() => (type, nameAr.trim(), _dayKey(date), weekday, normalizeSeasonHm(start), normalizeSeasonHm(end), placeAr.trim(), speakerAr.trim(), topicAr.trim(), visible);
  bool sameContentAs(SeasonPrayerDraft o) => _contentKey() == o._contentKey();
}

(int, int, int)? _dayKey(DateTime? d) {
  if (d == null) return null;
  final c = CairoTime.calendarDate(d);
  return (c.year, c.month, c.day);
}

DateTime _cairoDay(DateTime t) { final c = CairoTime.calendarDate(t); return CairoTime.at(c.year, c.month, c.day); }

const _holyWeekSpec = [
  (0, 'mass', 'أحد الشعانين', '07:00', '11:00'),
  (1, 'praise', 'البصخة الصباحية — الاثنين', '09:00', '12:00'), (1, 'vespers', 'البصخة المسائية — الاثنين', '18:00', '21:00'),
  (2, 'praise', 'البصخة الصباحية — الثلاثاء', '09:00', '12:00'), (2, 'vespers', 'البصخة المسائية — الثلاثاء', '18:00', '21:00'),
  (3, 'praise', 'البصخة الصباحية — الأربعاء', '09:00', '12:00'), (3, 'vespers', 'البصخة المسائية — الأربعاء', '18:00', '21:00'),
  (4, 'mass', 'خميس العهد', '08:00', '14:00'), (5, 'praise', 'الجمعة العظيمة', '06:00', '18:00'), (6, 'mass', 'سبت النور', '00:00', '06:00'),
];

class HolyWeekConfig {
  final DateTime? startsAt, endsAt, fallbackAnchor;
  final String placeAr;
  final int uidSeed;
  const HolyWeekConfig({this.startsAt, this.endsAt, this.fallbackAnchor, this.placeAr = '', this.uidSeed = 0});
}

DateTime _holyWeekAnchor(HolyWeekConfig cfg, DateTime? endDay) {
  if (cfg.startsAt != null) return _cairoDay(cfg.startsAt!);
  if (endDay != null) return CairoTime.at(endDay.year, endDay.month, endDay.day - 6);
  return _cairoDay(cfg.fallbackAnchor ?? DateTime.utc(2026, 4, 5));
}

DateTime _clampDay(DateTime day, DateTime? endDay) {
  if (endDay == null) return day;
  return day.isAfter(endDay) ? endDay : day;
}

List<SeasonPrayerDraft> buildHolyWeekTemplate([HolyWeekConfig cfg = const HolyWeekConfig()]) {
  final endDay = cfg.endsAt == null ? null : _cairoDay(cfg.endsAt!);
  final anchor = _holyWeekAnchor(cfg, endDay);
  return [
    for (var i = 0; i < _holyWeekSpec.length; i++)
      SeasonPrayerDraft(uid: 'hw_${cfg.uidSeed}_$i', type: _holyWeekSpec[i].$2, nameAr: _holyWeekSpec[i].$3, date: _clampDay(CairoTime.at(anchor.year, anchor.month, anchor.day + _holyWeekSpec[i].$1), endDay), start: _holyWeekSpec[i].$4, end: _holyWeekSpec[i].$5, placeAr: cfg.placeAr.trim(), order: (i + 1) * 10),
  ];
}

class RevivalBulkConfig {
  final DateTime startsAt, endsAt;
  final String startTime, endTime, serviceType, titlePrefix, placeAr;
  final int maxDays, uidSeed;
  const RevivalBulkConfig({required this.startsAt, required this.endsAt, required this.startTime, this.endTime = '', this.serviceType = 'vespers', this.titlePrefix = 'صلاة النهضة', this.placeAr = '', this.maxDays = maxBulkRevivalDays, this.uidSeed = 0});
}

({List<SeasonPrayerDraft> items, bool capped}) buildRevivalBulkSchedule(RevivalBulkConfig cfg) {
  final startDay = _cairoDay(cfg.startsAt), endDay = _cairoDay(cfg.endsAt);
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

String? _validateDraftLengths(SeasonPrayerDraft it) {
  if (it.nameAr.trim().length > maxSeasonNameLen) return 'spErrTitleLen';
  if (it.placeAr.trim().length > maxSeasonPlaceLen) return 'spErrPlaceLen';
  if (it.speakerAr.trim().length > maxSeasonSpeakerLen) return 'spErrSpeakerLen';
  if (it.topicAr.trim().length > maxSeasonTopicLen) return 'spErrTopicLen';
  return null;
}

String? _validateDraftRow(SeasonPrayerDraft it) {
  if (it.nameAr.trim().isEmpty) return 'spErrTitle';
  if (it.date == null && it.weekday == null) return 'spErrDate';
  if (!isValidSeasonHm(it.start)) return 'spErrStart';
  if (_hasInvalidEndTime(it)) return 'spErrEnd';
  return _validateDraftLengths(it);
}

int _revivalDayCount(RevivalBulkConfig cfg) {
  final sc = CairoTime.calendarDate(cfg.startsAt), ec = CairoTime.calendarDate(cfg.endsAt);
  final days = DateTime.utc(ec.year, ec.month, ec.day).difference(DateTime.utc(sc.year, sc.month, sc.day)).inDays + 1;
  if (days < 1) return 1;
  return days > cfg.maxDays ? cfg.maxDays : days;
}

String? validateRevivalBulkConfig(RevivalBulkConfig cfg) {
  final prefix = cfg.titlePrefix.trim().isEmpty ? 'صلاة النهضة' : cfg.titlePrefix.trim();
  if ('$prefix — اليوم ${_revivalDayCount(cfg)}'.length > maxSeasonNameLen) return 'spErrBulkTitleLen';
  if (cfg.placeAr.trim().length > maxSeasonPlaceLen) return 'spErrBulkPlaceLen';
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
  final DateTime? deletedAt;
  final SeasonMembershipPolicy membershipPolicy;
  final Map<String, String> allocatedIds;
  const SeasonProgramBatchRequest({
    required this.initial, required this.current, required this.seasonKey, required this.idPrefix,
    this.deletedAt, this.membershipPolicy = SeasonMembershipPolicy.assignNewKey, this.allocatedIds = const {},
  });
}

typedef SeasonProgramBatchPlan = ({
  Map<(String, String), Map<String, dynamic>> creates,
  Map<(String, String), Map<String, dynamic>> updates,
  List<SeasonPrayerDraft> committed,
  Map<String, String> allocatedIds,
});

Map<String, SeasonPrayerDraft> _indexByDocId(List<SeasonPrayerDraft> drafts) => {for (final d in drafts) if (d.docId != null) d.docId!: d};

Map<(String, String), Map<String, dynamic>> _softDeletedUpdates(Map<String, SeasonPrayerDraft> initById, List<SeasonPrayerDraft> current, DateTime deletedAt) {
  final kept = current.map((d) => d.docId).whereType<String>().toSet();
  return {for (final id in initById.keys) if (!kept.contains(id)) ('liturgies', id): {'deletedAt': deletedAt}};
}

void _recordRowWrite(Map<(String, String), Map<String, dynamic>> creates, Map<(String, String), Map<String, dynamic>> updates, SeasonPrayerDraft next, SeasonPrayerDraft? orig, SeasonWriteContext ctx) {
  final key = ('liturgies', next.docId!);
  if (orig == null) { creates[key] = next.toFirestoreMap(ctx); return; }
  final diff = next.diffFirestoreMap(orig, ctx);
  if (diff.isNotEmpty) updates[key] = diff;
}

SeasonProgramBatchPlan buildSeasonProgramBatch(SeasonProgramBatchRequest req) {
  final initById = _indexByDocId(req.initial);
  final updates = _softDeletedUpdates(initById, req.current, req.deletedAt ?? DateTime.now().toUtc());
  final creates = <(String, String), Map<String, dynamic>>{};
  final committed = <SeasonPrayerDraft>[];
  final allocated = <String, String>{};
  final keepKey = req.membershipPolicy == SeasonMembershipPolicy.keepExisting;
  for (var i = 0; i < req.current.length; i++) {
    final item = req.current[i], order = (i + 1) * 10;
    final id = item.docId ?? req.allocatedIds[item.uid] ?? '${req.idPrefix}_$i';
    if (item.docId == null) allocated[item.uid] = id;
    final orig = item.docId == null ? null : initById[item.docId!];
    final nextKey = orig != null && keepKey ? orig.seasonKey : req.seasonKey;
    final next = item.withPatch(SeasonPrayerPatch(docId: id, order: order, seasonKey: nextKey));
    _recordRowWrite(creates, updates, next, orig, SeasonWriteContext(seasonKey: req.seasonKey, order: order, isCreate: orig == null, keepExistingSeasonKey: keepKey));
    committed.add(next);
  }
  return (creates: creates, updates: updates, committed: committed, allocatedIds: allocated);
}

class SeasonProgramProgress {
  final List<SeasonPrayerDraft> initial, drafts;
  final Map<String, String> allocatedIds;
  const SeasonProgramProgress({required this.initial, required this.drafts, required this.allocatedIds});
}

SeasonPrayerDraft _advanceDraftRow(SeasonPrayerDraft d, Map<String, SeasonPrayerDraft> committedById, Set<String> committedIds, Map<String, String> alloc) {
  final id = d.docId ?? alloc[d.uid];
  if (id == null || !committedIds.contains(id) || !committedById.containsKey(id)) return d;
  alloc.remove(d.uid);
  return committedById[id]!;
}

List<SeasonPrayerDraft> _advanceInitialRows(List<SeasonPrayerDraft> prevInit, Map<String, SeasonPrayerDraft> committedById, Set<String> committedIds) {
  final next = <SeasonPrayerDraft>[], seen = <String>{};
  for (final d in prevInit) {
    final id = d.docId;
    if (id != null && committedIds.contains(id)) {
      if (committedById.containsKey(id)) { next.add(committedById[id]!); seen.add(id); }
      continue;
    }
    next.add(d);
    if (id != null) seen.add(id);
  }
  for (final e in committedById.entries) {
    if (committedIds.contains(e.key) && !seen.contains(e.key)) next.add(e.value);
  }
  return next;
}

SeasonProgramProgress advanceSeasonProgramProgress(SeasonProgramProgress prev, SeasonProgramBatchPlan plan, Set<String> committedDocIds) {
  final committedById = _indexByDocId(plan.committed);
  final nextAlloc = Map<String, String>.of(prev.allocatedIds);
  final nextDrafts = [for (final d in prev.drafts) _advanceDraftRow(d, committedById, committedDocIds, nextAlloc)];
  return SeasonProgramProgress(initial: _advanceInitialRows(prev.initial, committedById, committedDocIds), drafts: nextDrafts, allocatedIds: nextAlloc);
}

bool hasSeasonProgramChanges(List<SeasonPrayerDraft> initial, List<SeasonPrayerDraft> current) {
  if (initial.length != current.length) return true;
  for (var i = 0; i < current.length; i++) {
    if (initial[i].docId != current[i].docId || !initial[i].sameContentAs(current[i])) return true;
  }
  return false;
}
