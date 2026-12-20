// "Today" layer of the home page (ADR-039 / ADR-040): settings/today, the
// admin's church events of the day (`dayEvents`), the daily Katameros
// commemoration published by a scheduled GitHub Action
// (`calendar/synaxarium`) and the live-stream banner. Pure Dart.

import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

import 'cairo_time.dart';
import 'coptic_calendar.dart';
import 'coptic_feasts.dart';
import 'media.dart';
import 'features.dart' show Hideable;
import 'models.dart' show Liturgy, Season, parseDate, parseHm;
import 'reminders.dart' show isoDate;
import 'schedule.dart';

const Map<int, int> _arabicCombiningClasses = {
  0x064B: 27, // FATHATAN
  0x064C: 28, // DAMMATAN
  0x064D: 29, // KASRATAN
  0x064E: 30, // FATHA
  0x064F: 31, // DAMMA
  0x0650: 32, // KASRA
  0x0651: 33, // SHADDA
  0x0652: 34, // SUKUN
  0x0670: 35, // SUPERSCRIPT ALEF
  0x0655: 220, // HAMZA BELOW
  0x0656: 220, // SUBSCRIPT ALEF
  0x065C: 220, // VOWEL SIGN DOT BELOW
  0x065F: 220, // WAVY HAMZA BELOW
  0x0653: 230, // MADDAH ABOVE
  0x0654: 230, // HAMZA ABOVE
  0x0657: 230, // INVERTED DAMMA
  0x0658: 230, // NOON GHUNNA
  0x0659: 230, // ZWARAKAY
  0x065A: 230, // VOWEL SIGN SMALL V ABOVE
  0x065B: 230, // VOWEL SIGN INVERTED SMALL V ABOVE
  0x065D: 230, // REVERSED DAMMA
  0x065E: 230, // FATHA WITH TWO DOTS
};

void _flushCombiningMarks(List<int> marks, StringBuffer buf) {
  if (marks.isEmpty) return;
  for (var i = 1; i < marks.length; i++) {
    final key = marks[i];
    final keyClass = _arabicCombiningClasses[key] ?? 0;
    var j = i - 1;
    while (j >= 0 && (_arabicCombiningClasses[marks[j]] ?? 0) > keyClass) {
      marks[j + 1] = marks[j];
      j--;
    }
    marks[j + 1] = key;
  }
  for (final m in marks) {
    buf.writeCharCode(m);
  }
  marks.clear();
}

/// Normalizes Arabic text to Unicode NFC equivalence.
String nfcNormalizeArabic(String input) {
  if (input.isEmpty) return input;
  final s = input
      .replaceAll('\u0627\u0653', '\u0622')
      .replaceAll('\u0627\u0654', '\u0623')
      .replaceAll('\u0648\u0654', '\u0624')
      .replaceAll('\u0627\u0655', '\u0625')
      .replaceAll('\u064A\u0654', '\u0626')
      .replaceAll('\u0647\u0654', '\u06C0');

  final buf = StringBuffer();
  final markBuffer = <int>[];
  for (final r in s.runes) {
    if ((_arabicCombiningClasses[r] ?? 0) > 0) {
      markBuffer.add(r);
    } else {
      _flushCombiningMarks(markBuffer, buf);
      buf.writeCharCode(r);
    }
  }
  _flushCombiningMarks(markBuffer, buf);
  return buf.toString();
}

String _str(Object? v) => v is String ? v : (v == null ? '' : v.toString());
bool _bool(Object? v, bool def) => v is bool ? v : def;

/// Where the Coptic date strip shows.
class CopticStripModes {
  static const all = 'all';
  static const home = 'home';
  static const off = 'off';
  static const values = [all, home, off];
}

/// `settings/today` (public read, admin write). Missing doc / key = the
/// defaults below; nothing is seeded.
class TodaySettings {
  /// Coptic date strip: on every page (default), home only, or off.
  final String copticStrip;

  /// How the liturgical day starts: at the fixed [dayStartsAt] (default,
  /// 18:00) or at sunset at the church in Alexandria.
  final String dayStartMode;

  /// Fixed start ("HH:mm") for [DayStartModes.fixed]; blank
  /// = 18:00, "00:00" = civil midnight.
  final String dayStartsAt;

  /// The "top event of the day" card on the home page.
  final bool topEvent;

  /// When no church event (and no programme service, [topEventServices])
  /// is shown: the day's commemoration (Katameros / the computed feast list).
  /// Off = church events and programme services only.
  final bool commemoration;

  /// When no church event is set for the liturgical day: show today's /
  /// tonight's programme service of an active season (a revival night with
  /// its speaker, topic and PDF; ADR-045). Default on.
  final bool topEventServices;

  /// Live-stream banner.
  final bool liveEnabled;
  final String liveUrl, liveLabelAr, liveLabelEn;

  /// Optional automatic switch-off instant (null = until switched off).
  final DateTime? liveEndsAt;

  /// ADR-044: on Home the red live banner (with its «شاهد البث» button) is
  /// enough, so the top bar's live badge hides there while the banner shows
  /// (default on). Off = Home shows both. Other pages always show the badge.
  final bool liveBadgeHideOnHome;

  const TodaySettings({
    this.copticStrip = CopticStripModes.all,
    this.dayStartMode = DayStartModes.fixed,
    this.dayStartsAt = '',
    this.topEvent = true,
    this.commemoration = true,
    this.topEventServices = true,
    this.liveEnabled = false,
    this.liveUrl = '',
    this.liveLabelAr = '',
    this.liveLabelEn = '',
    this.liveEndsAt,
    this.liveBadgeHideOnHome = true,
  });

  static const defaults = TodaySettings();

  factory TodaySettings.fromMap(Map<String, dynamic> m) => TodaySettings(
        copticStrip: CopticStripModes.values.contains(m['copticStrip']) ? m['copticStrip'] as String : CopticStripModes.all,
        dayStartMode: DayStartModes.values.contains(m['dayStartMode']) ? m['dayStartMode'] as String : DayStartModes.fixed,
        dayStartsAt: _str(m['dayStartsAt']),
        topEvent: _bool(m['topEvent'], true),
        commemoration: _bool(m['commemoration'], true),
        topEventServices: _bool(m['topEventServices'], true),
        liveEnabled: _bool(m['liveEnabled'], false),
        liveUrl: _str(m['liveUrl']).trim(),
        liveLabelAr: _str(m['liveLabelAr']),
        liveLabelEn: _str(m['liveLabelEn']),
        liveEndsAt: parseDate(m['liveEndsAt']),
        liveBadgeHideOnHome: _bool(m['liveBadgeHideOnHome'], true),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TodaySettings && _coreFieldsEqual(other) && _liveFieldsEqual(other));

  bool _coreFieldsEqual(TodaySettings other) =>
      other.copticStrip == copticStrip &&
      other.dayStartMode == dayStartMode &&
      other.dayStartsAt == dayStartsAt &&
      other.topEvent == topEvent &&
      other.commemoration == commemoration &&
      other.topEventServices == topEventServices;

  bool _liveFieldsEqual(TodaySettings other) =>
      other.liveEnabled == liveEnabled &&
      other.liveUrl == liveUrl &&
      other.liveLabelAr == liveLabelAr &&
      other.liveLabelEn == liveLabelEn &&
      other.liveEndsAt == liveEndsAt &&
      other.liveBadgeHideOnHome == liveBadgeHideOnHome;

  @override
  int get hashCode => Object.hash(copticStrip, dayStartMode, dayStartsAt, topEvent, commemoration, topEventServices,
      liveEnabled, liveUrl, liveLabelAr, liveLabelEn, liveEndsAt, liveBadgeHideOnHome);

  /// Is a service starting at [start] on the eve of the next liturgical day
  /// (at or after the day's start, e.g. 18:00)?
  bool isEveService(DateTime start, {double? lat, double? lng}) => liturgicalDay(start, lat: lat, lng: lng).isEve;

  /// The admin's live label for the page language (ADR-051, issue 14):
  /// [liveLabelAr] on Arabic pages, [liveLabelEn] on English ones — never
  /// the other language's text; '' = the generic «بث مباشر…» / "Live now…".
  String liveLabelFor({required bool arabic}) => (arabic ? liveLabelAr : liveLabelEn).trim();

  /// The liturgical day at [now] with these settings (church coordinates
  /// [lat] / [lng], default the church in Alexandria).
  LiturgicalDay liturgicalDay(DateTime now, {double? lat, double? lng}) =>
      liturgicalDayAt(now, mode: dayStartMode, fixedAt: dayStartsAt, lat: lat, lng: lng);

  /// Is the live banner on at [now]? Needs the switch, an http(s) link and
  /// (when set) a switch-off time still ahead.
  bool liveOn(DateTime now) =>
      liveEnabled && isLiveUrl(liveUrl) && (liveEndsAt == null || now.isBefore(liveEndsAt!));

  /// Is the full-width red live banner on for [location] at [now]?
  /// Shown on Home (`'/'`) only while live so non-Home pages stay uncluttered
  /// and show only the compact top-bar live badge (single CTA per route).
  bool liveBannerOn(DateTime now, String location) =>
      liveOn(now) && location == '/';

  /// Does the top bar show the compact live badge on [location] at [now]?
  /// Shown on all non-Home routes while live; on Home (`'/'`) it is hidden by
  /// default while [liveBannerOn] is true so visitors never see duplicate
  /// «شاهد البث» CTAs, unless the admin explicitly turned
  /// [liveBadgeHideOnHome] off to show both (ADR-044).
  bool liveBadgeOn(DateTime now, String location) =>
      liveOn(now) && (!liveBadgeHideOnHome || location != '/');
}

final _httpsAttachmentRe = RegExp(r'^https://[^/\s]+\.[^/\s]+(\S*)$', caseSensitive: false);

/// A day event's PDF link: https only (like a programme's attachment).
String _httpsAttachment(String url) => _httpsAttachmentRe.hasMatch(url) ? url : '';

final _liveUrlRe = RegExp(r'^https?://[^/\s]+\.[^/\s]+(\S*)$', caseSensitive: false);

/// A usable stream link (YouTube, Facebook or any http(s) page).
bool isLiveUrl(String url) => _liveUrlRe.hasMatch(url.trim());

/// An admin-set church event for a date (`dayEvents/{id}`), e.g. «الليلة
/// الرابعة من نهضة الشفعاء» or «بصخة ليلة الأربعاء». It takes the top of the
/// home page on its day(s).
class DayEvent implements Hideable {
  final String id;
  final String titleAr, titleEn;

  /// First day (local calendar date) and optional last day (inclusive).
  final DateTime? date, endDate;

  /// Optional "HH:mm" times; after [end] on the last day the event yields.
  final String start, end;
  final String speakerAr, speakerEn, topicAr, topicEn, noteAr, noteEn;

  /// "Details" link: in-app path or http(s) URL.
  final String link;

  /// Programme / PDF (Google Drive or any https URL) with its own button and
  /// label, e.g. «تحميل برنامج النهضة (PDF)» (ADR-045). '' = none.
  final String attachmentUrl, attachmentLabelAr, attachmentLabelEn;
  final MediaImage? image;
  @override
  final bool visible;
  @override
  final int order;

  const DayEvent({
    required this.id,
    required this.titleAr,
    this.titleEn = '',
    this.date,
    this.endDate,
    this.start = '',
    this.end = '',
    this.speakerAr = '',
    this.speakerEn = '',
    this.topicAr = '',
    this.topicEn = '',
    this.noteAr = '',
    this.noteEn = '',
    this.link = '',
    this.attachmentUrl = '',
    this.attachmentLabelAr = '',
    this.attachmentLabelEn = '',
    this.image,
    this.visible = true,
    this.order = 0,
  });

  factory DayEvent.fromMap(String id, Map<String, dynamic> m) => DayEvent(
        id: id,
        titleAr: _str(m['titleAr']),
        titleEn: _str(m['titleEn']),
        date: parseDate(m['date']),
        endDate: parseDate(m['endDate']),
        start: _str(m['start']),
        end: _str(m['end']),
        speakerAr: _str(m['speakerAr']),
        speakerEn: _str(m['speakerEn']),
        topicAr: _str(m['topicAr']),
        topicEn: _str(m['topicEn']),
        noteAr: _str(m['noteAr']),
        noteEn: _str(m['noteEn']),
        link: _str(m['link']).trim(),
        attachmentUrl: _httpsAttachment(_str(m['attachmentUrl']).trim()),
        attachmentLabelAr: _str(m['attachmentLabelAr']),
        attachmentLabelEn: _str(m['attachmentLabelEn']),
        image: MediaImage.fromMap(m['image']),
        visible: _bool(m['visible'], true),
        order: m['order'] is num ? (m['order'] as num).toInt() : 0,
      );

  /// Stored field order of one event string (U+001F separated, ADR-040).
  static const storedKeys = [
    'date', 'endDate', 'start', 'end', 'titleAr', 'titleEn', 'speakerAr', 'speakerEn', //
    'topicAr', 'topicEn', 'noteAr', 'noteEn', 'link',
    // ADR-045: optional trailing fields; a 13-field string (before) stays valid.
    'attachmentUrl', 'attachmentLabelAr', 'attachmentLabelEn',
    // ADR-059: persistent id (8-char random or 10-char SHA-1 hex prefix).
    'id',
  ];
  static const sep = '\u001f';

  /// Computes the 10-character lowercase hex SHA-1 prefix of the normalized event data.
  static String computeHashId(String date, String start, String titleAr) {
    final raw = '${date.trim()}\u001f${start.trim()}\u001f${nfcNormalizeArabic(titleAr.trim())}';
    final digest = sha1.convert(utf8.encode(raw));
    return digest.toString().substring(0, 10);
  }

  /// Generates a random 8-character [a-z0-9]{8} ID for new events.
  static String generateRandomId([Random? rng]) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = rng ?? Random();
    return List.generate(8, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Max events in `settings/features.dayEvents` (firestore.rules).
  static const maxEvents = 20;

  static final _validStoredIdRe = RegExp(r'^[a-z0-9]{8,10}$');

  static Map<String, dynamic>? _decodePipeStoredEvent(String raw) {
    final parts = raw.split(sep);
    final m = <String, dynamic>{
      for (var i = 0; i < storedKeys.length; i++) storedKeys[i]: i < parts.length ? parts[i] : '',
    };
    final d = DateTime.tryParse(m['date'] as String);
    if (d == null) return null;
    m['date'] = DateTime(d.year, d.month, d.day);
    final e = DateTime.tryParse(m['endDate'] as String);
    m['endDate'] = e == null ? null : DateTime(e.year, e.month, e.day);
    return m;
  }

  /// One event of `settings/features.dayEvents`: an encoded string (or,
  /// tolerantly, a map). Invalid entries return null.
  /// Tolerates both `fromStored(index, raw)` and `fromStored(raw, [index])`.
  static DayEvent? fromStored(Object? vOrIndex, [Object? raw]) {
    final order = vOrIndex is int && raw != null ? vOrIndex : 0;
    final v = vOrIndex is int && raw != null ? raw : vOrIndex;

    final Map<String, dynamic>? m = switch (v) {
      String s => _decodePipeStoredEvent(s),
      Map rawMap => rawMap.cast<String, dynamic>(),
      _ => null,
    };
    if (m == null) return null;

    final dateStr = (m['date'] is DateTime ? isoDate(m['date'] as DateTime) : _str(m['date'])).trim();
    final startStr = _str(m['start']).trim();
    final titleAr = _str(m['titleAr']).trim();

    var id = _str(m['id']).trim();
    if (!_validStoredIdRe.hasMatch(id)) {
      id = computeHashId(dateStr, startStr, titleAr);
    }

    final e = DayEvent.fromMap(id, {...m, 'id': id, 'order': order});
    return e.titleAr.trim().isEmpty || e.firstDay == null ? null : e;
  }

  static List<DayEvent> listFrom(Object? raw) {
    if (raw is! List) return const [];
    final out = <DayEvent>[];
    for (var i = 0; i < raw.length && out.length < maxEvents; i++) {
      final e = fromStored(i, raw[i]);
      if (e != null) out.add(e);
    }
    return out;
  }

  DateTime? get firstDay {
    final d = date;
    if (d == null) return null;
    final c = CairoTime.calendarDate(d);
    return DateTime.utc(c.year, c.month, c.day);
  }

  /// An end time at or before the start (e.g. 22:00–02:00) runs past
  /// midnight into the next date.
  bool get overnight {
    final s = parseHm(start), e = parseHm(end);
    return s != null && e != null && e <= s;
  }

  /// Last calendar date the event touches (its end date, or its date; one
  /// more for an [overnight] event, which ends there at [end]).
  DateTime? get lastDay {
    final f = firstDay;
    if (f == null) return null;
    final e = endDate;
    var l = f;
    if (e != null) {
      final c = CairoTime.calendarDate(e);
      final x = DateTime.utc(c.year, c.month, c.day);
      if (x.isAfter(f)) l = x;
    }
    return overnight ? l.add(const Duration(days: 1)) : l;
  }

  /// Does the event cover the calendar date [day] (date-only)?
  bool covers(DateTime day) {
    if (titleAr.trim().isEmpty) return false;
    final f = firstDay, l = lastDay;
    if (f == null || l == null) return false;
    return !day.isBefore(f) && !day.isAfter(l);
  }

  bool _isStartDay(DateTime d, DateTime f, DateTime lastStart) => !d.isBefore(f) && !d.isAfter(lastStart);

  bool _isPastMidnightOvernight(int nowMin, int? endMin) => overnight && endMin != null && nowMin < endMin;

  bool _isTodaySessionOpen(DateTime now, int nowMin, int? endMin) {
    final todayDone = !overnight && endMin != null && nowMin >= endMin;
    return !todayDone && !endedAt(now);
  }

  /// Date (UTC midnight) of the occurrence a «ذكّرني» on this event's card
  /// is for at [now]: an [overnight] occurrence that started yesterday and is
  /// still running after midnight; else today while today is a start day and
  /// today's session has not ended; else tomorrow (the next day's session of
  /// a multi-day event, or the eve the card shows ahead).
  DateTime reminderDay(DateTime now) {
    final c = CairoTime.fromInstant(now);
    final today = DateTime.utc(c.year, c.month, c.day);
    final f = firstDay, l = lastDay;
    if (f == null || l == null) return today;

    final lastStart = overnight ? l.subtract(const Duration(days: 1)) : l;
    final nowMin = c.hour * 60 + c.minute;
    final endMin = parseHm(end);

    if (_isPastMidnightOvernight(nowMin, endMin)) {
      final y = today.subtract(const Duration(days: 1));
      if (_isStartDay(y, f, lastStart)) return y;
    }
    // A multi-day event runs as one session a day: once today's (non-
    // overnight) session has ended, the next one is tomorrow's.
    if (_isStartDay(today, f, lastStart) && _isTodaySessionOpen(now, nowMin, endMin)) {
      return today;
    }
    return today.add(const Duration(days: 1));
  }

  /// Instant at which this event ends in Cairo time, or null when undated.
  DateTime? get endInstant {
    final l = lastDay;
    if (l == null) return null;
    final e = parseHm(end);
    return CairoTime.at(l.year, l.month, l.day, e ?? 24 * 60);
  }

  /// Has it finished at [now] ([end] passed on its [lastDay]; no end time =
  /// the end of that day; an [overnight] event ends at [end] on the date
  /// after its last date)?
  bool endedAt(DateTime now) {
    final cutoff = endInstant;
    return cutoff == null || !now.isBefore(cutoff);
  }

  bool _matchesText(DayEvent other) =>
      other.titleAr == titleAr &&
      other.titleEn == titleEn &&
      other.speakerAr == speakerAr &&
      other.speakerEn == speakerEn &&
      other.topicAr == topicAr &&
      other.topicEn == topicEn &&
      other.noteAr == noteAr &&
      other.noteEn == noteEn;

  bool _matchesSchedule(DayEvent other) =>
      other.date == date &&
      other.endDate == endDate &&
      other.start == start &&
      other.end == end &&
      other.visible == visible &&
      other.order == order;

  bool _matchesLinks(DayEvent other) =>
      other.link == link &&
      other.attachmentUrl == attachmentUrl &&
      other.attachmentLabelAr == attachmentLabelAr &&
      other.attachmentLabelEn == attachmentLabelEn &&
      other.image == image;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DayEvent || other.id != id) return false;
    return _matchesText(other) && _matchesSchedule(other) && _matchesLinks(other);
  }

  @override
  int get hashCode => Object.hashAll([
        id,
        titleAr,
        titleEn,
        date,
        endDate,
        start,
        end,
        speakerAr,
        speakerEn,
        topicAr,
        topicEn,
        noteAr,
        noteEn,
        link,
        attachmentUrl,
        attachmentLabelAr,
        attachmentLabelEn,
        image,
        visible,
        order,
      ]);
}

/// One day of the Katameros commemoration document.
class SynaxariumDay {
  /// Feast title (e.g. «عيد الميلاد»), empty on ordinary days.
  final String feastAr, feastEn;

  /// Synaxarium entries (commemorations) in order.
  final List<String> ar, en;

  /// Coptic date as published ("25/2/1743"), informational.
  final String coptic;

  const SynaxariumDay({this.feastAr = '', this.feastEn = '', this.ar = const [], this.en = const [], this.coptic = ''});

  static List<String> _list(Object? v) =>
      v is List ? [for (final x in v) if (x is String && x.trim().isNotEmpty) x.trim()] : const [];

  factory SynaxariumDay.fromMap(Map m) => SynaxariumDay(
        feastAr: _str(m['feastAr']).trim(),
        feastEn: _str(m['feastEn']).trim(),
        ar: _list(m['ar']),
        en: _list(m['en']),
        coptic: _str(m['coptic']),
      );

  static String _firstNonEmpty(Object? primary, Object? fallback) {
    final first = _str(primary).trim();
    return first.isNotEmpty ? first : _str(fallback).trim();
  }

  static String? _synaxariumTitle(Object? rawReading) {
    if (rawReading is! Map || rawReading['kind'] != 'synaxarium') return null;
    final t = _str(rawReading['titleAr']).trim();
    return t.isEmpty ? null : t;
  }

  static Iterable<String> _readingsSynaxariumTitles(Object? rawSection) {
    if (rawSection is! Map || rawSection['readings'] is! List) return const [];
    return (rawSection['readings'] as List).map(_synaxariumTitle).whereType<String>();
  }

  static List<String> _sectionSynaxariumTitles(Object? rawSections) {
    if (rawSections is! List) return const [];
    return rawSections.expand(_readingsSynaxariumTitles).take(6).toList();
  }

  /// Maps a Firestore `readings/<date>` document into a [SynaxariumDay], or
  /// `null` when it has neither feast nor commemoration titles.
  static SynaxariumDay? fromReadingDoc(Map<String, dynamic> m) {
    final arPrimary = _list(m['synaxariumAr']);
    final arFallback = arPrimary.isNotEmpty ? arPrimary : _list(m['ar']);
    final ar = arFallback.isNotEmpty ? arFallback : _sectionSynaxariumTitles(m['sections']);
    final enPrimary = _list(m['synaxariumEn']);
    final en = enPrimary.isNotEmpty ? enPrimary : _list(m['en']);
    final day = SynaxariumDay(
      feastAr: _firstNonEmpty(m['feastAr'], m['titleAr']),
      feastEn: _firstNonEmpty(m['feastEn'], m['titleEn']),
      ar: ar,
      en: en,
      coptic: _str(m['coptic']).trim(),
    );
    return day.isEmpty ? null : day;
  }

  Map<String, dynamic> toMap() => {
        'feastAr': feastAr,
        'feastEn': feastEn,
        'ar': ar,
        'en': en,
        'coptic': coptic,
      };

  bool get isEmpty => feastAr.isEmpty && feastEn.isEmpty && ar.isEmpty && en.isEmpty;
}

/// `calendar/synaxarium`: written only by the scheduled workflow
/// (tool/fetch_synaxarium.js) with the service account; public read.
class SynaxariumData {
  final Map<String, SynaxariumDay> days;
  final DateTime? fetchedAt;
  const SynaxariumData({this.days = const {}, this.fetchedAt});

  static const empty = SynaxariumData();

  factory SynaxariumData.fromMap(Map<String, dynamic> m) {
    final raw = m['days'];
    final days = <String, SynaxariumDay>{};
    if (raw is! Map) {
      return SynaxariumData(days: days, fetchedAt: parseDate(m['fetchedAt']));
    }
    for (final e in raw.entries) {
      if (e.key is! String || e.value is! Map) continue;
      final d = SynaxariumDay.fromMap(e.value as Map);
      if (!d.isEmpty) days[e.key as String] = d;
    }
    return SynaxariumData(days: days, fetchedAt: parseDate(m['fetchedAt']));
  }

  Map<String, dynamic> toMap() => {
        'source': 'api.katameros.app',
        'fetchedAt': ?fetchedAt?.toIso8601String(),
        'days': {for (final e in days.entries) e.key: e.value.toMap()},
      };

  SynaxariumDay? dayOf(DateTime date) => days[isoDate(date)];
}

enum TopEventKind { church, service, feast, commemoration }

/// What the home page shows at the top for the day.
class TopEvent {
  final TopEventKind kind;
  final String titleAr, titleEn;

  /// Up to two further lines (e.g. the day's other commemorations).
  final List<String> linesAr, linesEn;

  /// The church event itself (speaker, topic, times, link) for [TopEventKind.church].
  final DayEvent? event;

  /// Today's / tonight's programme service of an active season (speaker,
  /// topic, choir, PDF) for [TopEventKind.service] (ADR-045).
  final LiturgyOccurrence? service;

  /// [service] starts after the liturgical day's start: «الليلة».
  final bool tonight;

  /// From the Katameros commemoration (/data/today.json): credit the source.
  final bool fromKatameros;

  const TopEvent({
    this.fromKatameros = false,
    required this.kind,
    required this.titleAr,
    this.titleEn = '',
    this.linesAr = const [],
    this.linesEn = const [],
    this.event,
    this.service,
    this.tonight = false,
  });

  static bool _listEq(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _matchesHeader(TopEvent other) =>
      other.kind == kind &&
      other.titleAr == titleAr &&
      other.titleEn == titleEn &&
      other.tonight == tonight &&
      other.fromKatameros == fromKatameros;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TopEvent || !_matchesHeader(other)) return false;
    if (other.event != event || other.service != service) return false;
    return _listEq(linesAr, other.linesAr) && _listEq(linesEn, other.linesEn);
  }

  @override
  int get hashCode => Object.hash(
        kind,
        titleAr,
        titleEn,
        Object.hashAll(linesAr),
        Object.hashAll(linesEn),
        event,
        service,
        tonight,
        fromKatameros,
      );
}

int _compareDayEvents(DayEvent a, DayEvent b) {
  final o = a.order.compareTo(b.order);
  return o != 0 ? o : (parseHm(a.start) ?? 0).compareTo(parseHm(b.start) ?? 0);
}

DayEvent? _firstMatchingEvent(Iterable<DayEvent> events, bool Function(DayEvent) test) {
  final matches = [for (final e in events) if (e.visible && test(e)) e]..sort(_compareDayEvents);
  return matches.isEmpty ? null : matches.first;
}

TopEvent? _pickChurchTopEvent(Iterable<DayEvent> events, LiturgicalDay day, DateTime now) {
  var pick = _firstMatchingEvent(events, (e) => e.covers(day.civilDate) && !e.endedAt(now));
  if (pick == null && day.isEve) {
    pick = _firstMatchingEvent(events, (e) => e.covers(day.date));
  }
  if (pick == null) return null;
  return TopEvent(kind: TopEventKind.church, titleAr: pick.titleAr, titleEn: pick.titleEn, event: pick);
}

TopEvent? _toServiceTopEvent(LiturgyOccurrence? o, TodaySettings settings, {double? lat, double? lng}) {
  if (o == null) return null;
  return TopEvent(
    kind: TopEventKind.service,
    titleAr: o.liturgy.nameAr,
    titleEn: o.liturgy.nameEn,
    service: o,
    tonight: settings.isEveService(o.start, lat: lat, lng: lng),
  );
}

TopEvent? _pickSynaxariumTopEvent(SynaxariumData synaxarium, DateTime liturgicalDate) {
  final s = synaxarium.dayOf(liturgicalDate);
  if (s == null) return null;
  if (s.feastAr.isNotEmpty || s.feastEn.isNotEmpty) {
    return TopEvent(
      fromKatameros: true,
      kind: TopEventKind.feast,
      titleAr: s.feastAr.isNotEmpty ? s.feastAr : (s.ar.isNotEmpty ? s.ar.first : ''),
      titleEn: s.feastEn,
      linesAr: s.ar.take(2).toList(),
      linesEn: s.en.take(2).toList(),
    );
  }
  if (s.ar.isEmpty && s.en.isEmpty) return null;
  return TopEvent(
    fromKatameros: true,
    kind: TopEventKind.commemoration,
    titleAr: s.ar.isNotEmpty ? s.ar.first : '',
    titleEn: s.en.isNotEmpty ? s.en.first : '',
    linesAr: s.ar.skip(1).take(2).toList(),
    linesEn: s.en.skip(1).take(2).toList(),
  );
}

TopEvent? _pickCopticFeastTopEvent(DateTime liturgicalDate) {
  final feasts = copticFeastsOn(liturgicalDate);
  if (feasts.isEmpty) return null;
  return TopEvent(
    kind: TopEventKind.feast,
    titleAr: feasts.first.ar,
    titleEn: feasts.first.en,
    linesAr: [for (final f in feasts.skip(1)) f.ar],
    linesEn: [for (final f in feasts.skip(1)) f.en],
  );
}

/// The top event at [now] (hierarchy, ADR-040):
/// 1. an admin church event covering today (not yet ended), else — on the
///    eve, after the liturgical day started — one covering the liturgical
///    day (lowest `order`, then earliest start);
/// 2. else (when [TodaySettings.topEventServices], ADR-045) today's /
///    tonight's not-yet-ended service of an active season that has a speaker
///    or a topic (a revival night), from [liturgies] / [seasons];
/// 3. else (when [TodaySettings.commemoration]) the Katameros commemoration
///    of the liturgical day: its feast, else its first synaxarium entry;
/// 4. else the computed feast list for that day;
/// null when nothing applies or the card is switched off.
TopEvent? resolveTopEvent({
  required DateTime now,
  required TodaySettings settings,
  required Iterable<DayEvent> events,
  SynaxariumData synaxarium = SynaxariumData.empty,
  Iterable<Liturgy> liturgies = const [],
  Iterable<Season> seasons = const [],
  ScheduleIndex? index,
  double? lat,
  double? lng,
}) {
  if (!settings.topEvent) return null;
  final day = settings.liturgicalDay(now, lat: lat, lng: lng);
  final church = _pickChurchTopEvent(events, day, now);
  if (church != null) return church;

  final service = settings.topEventServices
      ? _toServiceTopEvent(programmeServiceAt(now, liturgies, seasons, index: index), settings, lat: lat, lng: lng)
      : null;
  if (service != null) return service;

  if (!settings.commemoration) return null;
  return _pickSynaxariumTopEvent(synaxarium, day.date) ?? _pickCopticFeastTopEvent(day.date);
}

bool _hasProgrammeDetails(Liturgy l) {
  final p = l.program;
  return p.speakerAr.trim().isNotEmpty ||
      p.speakerEn.trim().isNotEmpty ||
      p.topicAr.trim().isNotEmpty ||
      p.topicEn.trim().isNotEmpty;
}

bool _isProgrammeCandidate(
  LiturgyOccurrence o,
  Map<String, List<Season>> seasonsByKey,
) {
  final key = o.liturgy.seasonKey;
  if (key == null || !_hasProgrammeDetails(o.liturgy)) return false;
  final matching = seasonsByKey[key];
  return matching != null && matching.any((s) => isSeasonActiveAt(s, o.start));
}

List<LiturgyOccurrence> _programmeServiceCandidates(
  DateTime referenceNow,
  Iterable<Liturgy> liturgies,
  Iterable<Season> seasons, {
  ScheduleIndex? index,
}) {
  if (liturgies.isEmpty || seasons.isEmpty) return const [];
  final c = CairoTime.fromInstant(referenceNow);
  final yesterday = CairoTime.at(c.year, c.month, c.day - 1);
  final yesterdaySeasons = carryoverSeasonsForPriorDay(seasons, yesterday, now: referenceNow);
  final todaySeasons = visibleSeasonsWithImminent(seasons, now: referenceNow, imminentDays: 0);
  if (yesterdaySeasons.isEmpty && todaySeasons.isEmpty) return const [];
  final idx = index ?? ScheduleIndex(liturgies: liturgies, seasons: seasons);
  final seasonsByKey = <String, List<Season>>{};
  for (final s in {...yesterdaySeasons, ...todaySeasons}) {
    (seasonsByKey[s.key] ??= []).add(s);
  }
  return [
    for (final offset in const [-1, 0])
      for (final o in occurrencesForDay(
          liturgies: liturgies,
          seasons: offset < 0 ? yesterdaySeasons : todaySeasons,
          day: CairoTime.at(c.year, c.month, c.day + offset),
          dayOffset: offset,
          includeUnannounced: true,
          index: idx))
        if (_isProgrammeCandidate(o, seasonsByKey)) o,
  ]..sort((a, b) => a.start.compareTo(b.start));
}

/// Sub-day transition instants at which [resolveTopEvent] can change within
/// the current [LiturgicalDay] and season-schedule state: end instants of
/// visible [events] covering [day.civilDate] and end instants of active
/// programme-service candidates.
List<DateTime> topEventTransitionInstants({
  required LiturgicalDay day,
  required Iterable<DayEvent> events,
  DateTime? referenceNow,
  Iterable<Liturgy> liturgies = const [],
  Iterable<Season> seasons = const [],
  ScheduleIndex? index,
}) {
  final transitions = <DateTime>[];
  for (final e in events) {
    if (!e.visible || !e.covers(day.civilDate)) continue;
    final cutoff = e.endInstant;
    if (cutoff != null) transitions.add(cutoff);
  }
  if (referenceNow != null && liturgies.isNotEmpty && seasons.isNotEmpty) {
    for (final o in _programmeServiceCandidates(referenceNow, liturgies, seasons, index: index)) {
      transitions.add(o.end);
    }
  }
  return transitions;
}

/// Today's programme service for the top event (ADR-045): among the Cairo
/// day's real occurrences ([occurrencesForDay]: season windows, suppression
/// and templates already applied) plus yesterday's still running past
/// midnight, the first one of an ACTIVE season that has a speaker or a topic
/// and has not ended at [now]. null when none.
LiturgyOccurrence? programmeServiceAt(
  DateTime now,
  Iterable<Liturgy> liturgies,
  Iterable<Season> seasons, {
  ScheduleIndex? index,
}) {
  for (final o in _programmeServiceCandidates(now, liturgies, seasons, index: index)) {
    if (o.end.isAfter(now)) return o;
  }
  return null;
}
