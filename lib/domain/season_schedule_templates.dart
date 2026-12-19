// Pure-Dart seasonal schedule templates and bulk generators (no Flutter imports).
import 'cairo_time.dart';
import 'models.dart';

const int maxBulkRevivalDays = 31;
enum ScheduleApplyMode { append, replace }

final _hmRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

String normalizeSeasonHm(String raw) {
  final buf = StringBuffer();
  for (final r in raw.trim().runes) {
    final d = r >= 0x0660 && r <= 0x0669 ? r - 0x0660 : (r >= 0x06F0 && r <= 0x06F9 ? r - 0x06F0 : -1);
    buf.writeCharCode(d >= 0 ? 0x30 + d : r);
  }
  final s = buf.toString(), m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s);
  if (m == null) return s;
  final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
  return h > 23 || mi > 59 ? s : '${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}';
}

bool isValidSeasonHm(String hm) => _hmRe.hasMatch(normalizeSeasonHm(hm));

class SeasonPrayerDraft {
  final String uid, type, nameAr, start, end, placeAr, speakerAr, topicAr;
  final String? docId;
  final DateTime? date;
  final int? weekday;
  final int order;
  final bool visible;

  const SeasonPrayerDraft({
    required this.uid, this.docId, this.type = 'vespers', this.nameAr = '', this.date, this.weekday,
    this.start = '18:00', this.end = '', this.placeAr = '', this.speakerAr = '', this.topicAr = '',
    this.order = 0, this.visible = true,
  });

  factory SeasonPrayerDraft.fromDoc(String id, Map<String, dynamic> m) {
    final l = Liturgy.fromMap(id, m);
    return SeasonPrayerDraft(
      uid: 'doc_$id', docId: id, type: l.type, nameAr: l.nameAr, date: l.date,
      weekday: l.date == null ? l.weekday : null, start: l.start, end: l.end, placeAr: l.placeAr,
      speakerAr: l.program.speakerAr, topicAr: l.program.topicAr, order: l.order, visible: l.visible,
    );
  }

  SeasonPrayerDraft copyWith({
    String? docId, String? type, String? nameAr, DateTime? date, int? weekday, bool clearWeekday = false,
    String? start, String? end, String? placeAr, String? speakerAr, String? topicAr, int? order, bool? visible,
  }) => SeasonPrayerDraft(
    uid: uid, docId: docId ?? this.docId, type: type ?? this.type, nameAr: nameAr ?? this.nameAr,
    date: date ?? this.date, weekday: clearWeekday ? null : (weekday ?? this.weekday),
    start: start ?? this.start, end: end ?? this.end, placeAr: placeAr ?? this.placeAr,
    speakerAr: speakerAr ?? this.speakerAr, topicAr: topicAr ?? this.topicAr, order: order ?? this.order, visible: visible ?? this.visible,
  );

  Map<String, dynamic> toFirestoreMap(String seasonKey, {required int order, required bool isCreate}) => {
    'type': type, 'nameAr': nameAr.trim(), 'date': date, 'weekday': date != null ? null : weekday,
    'start': normalizeSeasonHm(start), 'end': end.trim().isEmpty ? '' : normalizeSeasonHm(end),
    'placeAr': placeAr.trim(), 'speakerAr': speakerAr.trim(), 'topicAr': topicAr.trim(),
    'seasonKey': seasonKey, 'order': order, 'visible': visible, 'deletedAt': null, if (isCreate) 'replacesDay': false,
  };

  bool sameContentAs(SeasonPrayerDraft o) =>
      type == o.type && nameAr.trim() == o.nameAr.trim() && _sameDay(date, o.date) && weekday == o.weekday &&
      normalizeSeasonHm(start) == normalizeSeasonHm(o.start) && normalizeSeasonHm(end) == normalizeSeasonHm(o.end) &&
      placeAr.trim() == o.placeAr.trim() && speakerAr.trim() == o.speakerAr.trim() && topicAr.trim() == o.topicAr.trim() && visible == o.visible;
}

bool _sameDay(DateTime? a, DateTime? b) {
  if (a == null || b == null) return a == b;
  final ca = CairoTime.calendarDate(a), cb = CairoTime.calendarDate(b);
  return ca.year == cb.year && ca.month == cb.month && ca.day == cb.day;
}

DateTime _cairoDay(DateTime t) { final c = CairoTime.calendarDate(t); return CairoTime.at(c.year, c.month, c.day); }

const _holyWeekSpec = [
  (0, 'mass', 'أحد الشعانين', '07:00', '11:00'),
  (1, 'praise', 'البصخة الصباحية — الاثنين', '09:00', '12:00'), (1, 'vespers', 'البصخة المسائية — الاثنين', '18:00', '21:00'),
  (2, 'praise', 'البصخة الصباحية — الثلاثاء', '09:00', '12:00'), (2, 'vespers', 'البصخة المسائية — الثلاثاء', '18:00', '21:00'),
  (3, 'praise', 'البصخة الصباحية — الأربعاء', '09:00', '12:00'), (3, 'vespers', 'البصخة المسائية — الأربعاء', '18:00', '21:00'),
  (4, 'mass', 'خميس العهد', '08:00', '14:00'), (5, 'praise', 'الجمعة العظيمة', '06:00', '18:00'), (6, 'mass', 'سبت النور', '00:00', '06:00'),
];

List<SeasonPrayerDraft> buildHolyWeekTemplate({DateTime? startsAt, DateTime? endsAt, DateTime? fallbackAnchor, String placeAr = '', int uidSeed = 0}) {
  final endDay = endsAt == null ? null : _cairoDay(endsAt);
  final anchor = startsAt != null ? _cairoDay(startsAt) : (endDay != null ? CairoTime.at(endDay.year, endDay.month, endDay.day - 6) : _cairoDay(fallbackAnchor ?? DateTime.utc(2026, 4, 5)));
  return [
    for (var i = 0; i < _holyWeekSpec.length; i++)
      SeasonPrayerDraft(
        uid: 'hw_${uidSeed}_$i', type: _holyWeekSpec[i].$2, nameAr: _holyWeekSpec[i].$3,
        date: (() { final d = CairoTime.at(anchor.year, anchor.month, anchor.day + _holyWeekSpec[i].$1); return endDay != null && d.isAfter(endDay) ? endDay : d; })(),
        start: _holyWeekSpec[i].$4, end: _holyWeekSpec[i].$5, placeAr: placeAr.trim(), order: (i + 1) * 10,
      ),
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

List<SeasonPrayerDraft> reindexSeasonDrafts(List<SeasonPrayerDraft> items) => [for (var i = 0; i < items.length; i++) items[i].copyWith(order: (i + 1) * 10)];
List<SeasonPrayerDraft> applyScheduleDrafts(List<SeasonPrayerDraft> existing, List<SeasonPrayerDraft> generated, ScheduleApplyMode mode) => reindexSeasonDrafts(mode == ScheduleApplyMode.replace ? generated : [...existing, ...generated]);

({int rowIndex, String errorKey})? validateSeasonProgram(List<SeasonPrayerDraft> items) {
  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    if (it.nameAr.trim().isEmpty) return (rowIndex: i, errorKey: 'spErrTitle');
    if (it.date == null && it.weekday == null) return (rowIndex: i, errorKey: 'spErrDate');
    if (!isValidSeasonHm(it.start)) return (rowIndex: i, errorKey: 'spErrStart');
    if (it.end.trim().isNotEmpty && (!isValidSeasonHm(it.end) || normalizeSeasonHm(it.end) == normalizeSeasonHm(it.start))) return (rowIndex: i, errorKey: 'spErrEnd');
  }
  return null;
}

({Map<(String, String), Map<String, dynamic>> updates, List<(String, String)> deletes, List<SeasonPrayerDraft> committed}) buildSeasonProgramBatch({
  required List<SeasonPrayerDraft> initial, required List<SeasonPrayerDraft> current, required String seasonKey, required String idPrefix,
}) {
  final initById = {for (final d in initial) if (d.docId != null) d.docId!: d};
  final keptIds = {for (final d in current) if (d.docId != null) d.docId!};
  final deletes = [for (final id in initById.keys) if (!keptIds.contains(id)) ('liturgies', id)];
  final updates = <(String, String), Map<String, dynamic>>{};
  final committed = <SeasonPrayerDraft>[];
  for (var i = 0; i < current.length; i++) {
    final item = current[i], order = (i + 1) * 10, id = item.docId ?? '${idPrefix}_$i';
    final orig = item.docId == null ? null : initById[item.docId!];
    if (orig == null || orig.order != order || !item.sameContentAs(orig)) updates[('liturgies', id)] = item.toFirestoreMap(seasonKey, order: order, isCreate: orig == null);
    committed.add(item.copyWith(docId: id, order: order));
  }
  return (updates: updates, deletes: deletes, committed: committed);
}

bool hasSeasonProgramChanges(List<SeasonPrayerDraft> initial, List<SeasonPrayerDraft> current) {
  if (initial.length != current.length) return true;
  for (var i = 0; i < current.length; i++) {
    if (initial[i].docId != current[i].docId || !initial[i].sameContentAs(current[i])) return true;
  }
  return false;
}
