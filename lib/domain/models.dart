// Pure-Dart domain models. No Flutter / Firebase imports here so the
// business logic stays unit-testable. The data layer normalises Firestore
// values (Timestamp -> DateTime) before calling the `fromMap` factories.

import 'alert_schedule.dart';
import 'cairo_time.dart';
import 'features.dart';
import 'media.dart';
import 'pending_text.dart';
import 'program.dart';

export 'media.dart' show MediaImage;
export 'program.dart' show ProgramInfo, ProgramOption, ProgramOptions;

DateTime? parseDate(Object? v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
  if (v is int) return DateTime.fromMillisecondsSinceEpoch(v, isUtc: true);
  return null;
}

/// Whether a content document is in the soft-delete bin (`deletedAt != null`).
bool isSoftDeleted(Map<String, dynamic>? data) => data != null && data['deletedAt'] != null;

/// How long a soft-deleted document stays in «المحذوفات مؤخرًا» (the admin
/// trash) before it is purged for good (#146, ADR-095). Mirrored by
/// `TRASH_RETENTION_DAYS` in `tool/push_daily.js`.
const softDeleteRetention = Duration(days: 30);

/// Whether a soft-deleted document's retention ([softDeleteRetention]) has
/// expired, so it may be purged permanently.
bool isExpiredSoftDelete(
  Map<String, dynamic>? data,
  DateTime nowUtc, {
  Duration grace = softDeleteRetention,
}) {
  if (data == null) return false;
  final v = data['deletedAt'];
  if (v is! DateTime) return false;
  return !nowUtc.toUtc().isBefore(v.toUtc().add(grace));
}

/// Whole days left before a soft-deleted document is purged (0 when due or
/// not soft-deleted; rounded up, so 29 d 1 h left reads 30).
int trashDaysRemaining(Map<String, dynamic>? data, DateTime nowUtc, {Duration retention = softDeleteRetention}) {
  final v = data?['deletedAt'];
  if (v is! DateTime) return 0;
  final left = v.toUtc().add(retention).difference(nowUtc.toUtc());
  if (left <= Duration.zero) return 0;
  return (left.inMicroseconds + Duration.microsecondsPerDay - 1) ~/ Duration.microsecondsPerDay;
}

/// Whether a content document's scheduled date/end time has already passed
/// relative to [nowCairo] (used for the admin "Expired" status tag).
///
/// Unbounded recurring liturgies (which use `weekday` without a fixed `date`
/// or `validUntil`) never expire.
bool isExpiredAdminDoc(
  String collectionName,
  Map<String, dynamic> data,
  DateTime nowCairo,
) {
  if (collectionName == 'alerts') {
    return isAlertEndsAtExpired(data['endsAt'], now: nowCairo);
  }
  final now = CairoTime.fromInstant(nowCairo);
  final todayStart = CairoTime.startOfDay(now);

  if (data['endsAt'] != null) {
    final end = parseDate(data['endsAt']);
    if (end != null && end.isBefore(now)) return true;
  }

  if (data['endDate'] != null && '${data['endDate']}'.trim().isNotEmpty) {
    final end = parseDate(data['endDate']);
    if (end != null) {
      final cal = CairoTime.calendarDate(end);
      final calStart = CairoTime.at(cal.year, cal.month, cal.day);
      if (calStart.isBefore(todayStart)) return true;
    }
  }

  if (const {'events', 'liturgies', 'announcements', 'notices'}.contains(collectionName)) {
    if (data['endDate'] == null && data['endsAt'] == null && data['date'] != null) {
      final d = parseDate(data['date']);
      if (d != null) {
        final cal = CairoTime.calendarDate(d);
        final calStart = CairoTime.at(cal.year, cal.month, cal.day);
        if (calStart.isBefore(todayStart)) return true;
      }
    }
  }

  final appliesValidity = (collectionName == 'liturgies' &&
          parseDate(data['date']) == null &&
          '${data['seasonKey'] ?? ''}'.trim().isEmpty) ||
      (collectionName == 'meetings' && _ni(data['weekday']) != null);
  if (appliesValidity && data['validUntil'] != null) {
    final until = parseDate(data['validUntil']);
    if (until != null) {
      final cal = CairoTime.calendarDate(until);
      final calStart = CairoTime.at(cal.year, cal.month, cal.day);
      if (calStart.isBefore(todayStart)) return true;
    }
  }

  return false;
}

/// Whether a scheduled custom page, category entry, alert, regular liturgy, or
/// weekly meeting has not yet reached its start window relative to [nowCairo]
/// (used for the admin «مجدول» / "Scheduled" status tag).
bool isScheduledAdminDoc(
  String collectionName,
  Map<String, dynamic> data,
  DateTime nowCairo,
) {
  if (collectionName == 'alerts') {
    return isAlertStartsAtScheduled(data['startsAt'], now: nowCairo);
  }
  final now = CairoTime.fromInstant(nowCairo);
  if (const {'pages', 'entries'}.contains(collectionName)) {
    final start = parseDate(data['startsAt']);
    return start != null && now.isBefore(start);
  }
  final appliesValidity = (collectionName == 'liturgies' &&
          parseDate(data['date']) == null &&
          '${data['seasonKey'] ?? ''}'.trim().isEmpty) ||
      (collectionName == 'meetings' && _ni(data['weekday']) != null);
  if (appliesValidity && data['validFrom'] != null) {
    final from = parseDate(data['validFrom']);
    if (from != null) {
      final cal = CairoTime.calendarDate(from);
      final calStart = CairoTime.at(cal.year, cal.month, cal.day);
      final todayStart = CairoTime.startOfDay(now);
      if (todayStart.isBefore(calStart)) return true;
    }
  }
  return false;
}

String _s(Object? v) => v == null ? '' : v.toString();
String? _ns(Object? v) {
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

int? _ni(Object? v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString());
}

double? _nd(Object? v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

bool _b(Object? v, [bool def = false]) => v is bool ? v : def;

/// Minutes since midnight parsed from "HH:mm". Returns null if invalid.
int? parseHm(String? hm) {
  if (hm == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hm.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return null;
  return h * 60 + mi;
}

/// One admin-defined "title: value" row on an item's detail page.
class CustomField {
  final String titleAr, titleEn, valueAr, valueEn;
  const CustomField({this.titleAr = '', this.titleEn = '', this.valueAr = '', this.valueEn = ''});

  bool get isEmpty =>
      titleAr.trim().isEmpty && titleEn.trim().isEmpty && valueAr.trim().isEmpty && valueEn.trim().isEmpty;

  factory CustomField.fromMap(Map<String, dynamic> m) => CustomField(
        titleAr: _s(m['titleAr']),
        titleEn: _s(m['titleEn']),
        valueAr: _s(m['valueAr']),
        valueEn: _s(m['valueEn']),
      );

  Map<String, dynamic> toMap() => {'titleAr': titleAr, 'titleEn': titleEn, 'valueAr': valueAr, 'valueEn': valueEn};
}

/// Optional item detail page shared by meetings, activities,
/// facilities, priests, milestones and saints (not liturgies, seasons or
/// alerts). Every field is optional. Detail pages are opt-OUT (PR #14): a
/// missing `detailsEnabled` means the page is on; only an explicit `false`
/// (an admin switching it off) removes it. Images / contacts / socials are
/// shown wherever the item already shows them.
class ItemDetails {
  final bool detailsEnabled, showDetailImages, showContacts, showSocials;
  final String detailsAr, detailsEn;

  /// Non-empty rows only, at most [MediaLimits.maxExtraFields].
  final List<CustomField> extraFields;

  /// Usable images only, at most [MediaLimits.maxGalleryItems]. Inline bytes
  /// (`media/{id}`) are fetched only when the detail page opens.
  final List<MediaImage> gallery;

  /// Primary phone: `contactPhone`, or the collection's existing phone field
  /// (facilities: `phone`).
  final String contactPhone;

  /// WhatsApp number (chat) and WhatsApp group / channel URL.
  final String whatsapp, whatsappUrl;
  final String facebookUrl, youtubeUrl, instagramUrl;

  /// External / registration button: `externalUrl` (activities: their
  /// existing `link`) with an optional custom label.
  final String externalUrl, externalLabelAr, externalLabelEn;

  /// How to contact / register.
  final String contactNoteAr, contactNoteEn;

  const ItemDetails({
    this.detailsEnabled = true,
    this.showDetailImages = true,
    this.showContacts = true,
    this.showSocials = true,
    this.detailsAr = '',
    this.detailsEn = '',
    this.extraFields = const [],
    this.gallery = const [],
    this.contactPhone = '',
    this.whatsapp = '',
    this.whatsappUrl = '',
    this.facebookUrl = '',
    this.youtubeUrl = '',
    this.instagramUrl = '',
    this.externalUrl = '',
    this.externalLabelAr = '',
    this.externalLabelEn = '',
    this.contactNoteAr = '',
    this.contactNoteEn = '',
  });

  /// No admin-entered details: the page still shows the item's own info.
  static const none = ItemDetails();

  /// [phoneKey] / [urlKey] name the document field holding the primary phone
  /// and the external link (so a collection never gets a duplicate input).
  factory ItemDetails.fromMap(Map<String, dynamic> m,
      {String phoneKey = 'contactPhone', String urlKey = 'externalUrl'}) {
    final rawFields = m['extraFields'];
    final rawGallery = m['gallery'];
    return ItemDetails(
      detailsEnabled: _b(m['detailsEnabled'], true),
      showDetailImages: _b(m['showDetailImages'], true),
      showContacts: _b(m['showContacts'], true),
      showSocials: _b(m['showSocials'], true),
      detailsAr: _s(m['detailsAr']),
      detailsEn: _s(m['detailsEn']),
      extraFields: rawFields is List
          ? rawFields
              .whereType<Map>()
              .map((e) => CustomField.fromMap(Map<String, dynamic>.from(e)))
              .where((f) => !f.isEmpty)
              .take(MediaLimits.maxExtraFields)
              .toList()
          : const [],
      gallery: rawGallery is List
          ? rawGallery.map(MediaImage.fromMap).whereType<MediaImage>().take(MediaLimits.maxGalleryItems).toList()
          : const [],
      contactPhone: _s(m[phoneKey]),
      whatsapp: _s(m['whatsapp']),
      whatsappUrl: _s(m['whatsappUrl']),
      facebookUrl: _s(m['facebookUrl']),
      youtubeUrl: _s(m['youtubeUrl']),
      instagramUrl: _s(m['instagramUrl']),
      externalUrl: _s(m[urlKey]),
      externalLabelAr: _s(m['externalLabelAr']),
      externalLabelEn: _s(m['externalLabelEn']),
      contactNoteAr: _s(m['contactNoteAr']),
      contactNoteEn: _s(m['contactNoteEn']),
    );
  }
}

class PhoneEntry {
  final String labelAr;
  final String labelEn;
  final String number;
  final bool isMobile;
  const PhoneEntry({required this.labelAr, required this.labelEn, required this.number, this.isMobile = false});
  factory PhoneEntry.fromMap(Map<String, dynamic> m) => PhoneEntry(
        labelAr: _s(m['labelAr'] ?? m['label']),
        labelEn: _s(m['labelEn'] ?? m['label']),
        number: _s(m['number']),
        isMobile: _b(m['isMobile']),
      );
  Map<String, dynamic> toMap() => {'labelAr': labelAr, 'labelEn': labelEn, 'number': number, 'isMobile': isMobile};
}

class Altar {
  final String nameAr;
  final String nameEn;
  final String kind; // main | second | annex
  const Altar({required this.nameAr, required this.nameEn, required this.kind});
  factory Altar.fromMap(Map<String, dynamic> m) =>
      Altar(nameAr: _s(m['nameAr']), nameEn: _s(m['nameEn']), kind: _s(m['kind']));
}

class ChurchSettings {
  final String nameAr, nameEn, addressAr, addressEn;
  final String transportAr, transportEn;
  final double? lat, lng;
  final String mapsUrl, mapsQuery;
  final List<PhoneEntry> phones;
  final String whatsapp, whatsappChannel, facebook, youtube, instagram;
  final String verseAr, verseEn, verseRef, verseRefAr;
  final String heroImageUrl;
  final String historyAr, historyEn;
  final String bishopAr, bishopEn;
  final List<Altar> altars;
  final bool assistantEnabled;
  final bool sample;

  const ChurchSettings({
    required this.nameAr,
    required this.nameEn,
    required this.addressAr,
    required this.addressEn,
    this.transportAr = '',
    this.transportEn = '',
    this.lat,
    this.lng,
    this.mapsUrl = '',
    this.mapsQuery = '',
    this.phones = const [],
    this.whatsapp = '',
    this.whatsappChannel = '',
    this.facebook = '',
    this.youtube = '',
    this.instagram = '',
    this.verseAr = '',
    this.verseEn = '',
    this.verseRef = '',
    this.verseRefAr = '',
    this.heroImageUrl = '',
    this.historyAr = '',
    this.historyEn = '',
    this.bishopAr = '',
    this.bishopEn = '',
    this.altars = const [],
    this.assistantEnabled = false,
    this.sample = false,
  });

  factory ChurchSettings.fromMap(Map<String, dynamic> m) => ChurchSettings(
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        addressAr: _s(m['addressAr']),
        addressEn: _s(m['addressEn']),
        transportAr: _s(m['transportAr']),
        transportEn: _s(m['transportEn']),
        lat: _nd(m['lat']),
        lng: _nd(m['lng']),
        mapsUrl: _s(m['mapsUrl']),
        mapsQuery: _s(m['mapsQuery']),
        phones: ((m['phones'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PhoneEntry.fromMap(Map<String, dynamic>.from(e)))
            .toList(),
        whatsapp: _s(m['whatsapp']),
        whatsappChannel: _s(m['whatsappChannel']),
        facebook: _s(m['facebook']),
        youtube: _s(m['youtube']),
        instagram: _s(m['instagram']),
        verseAr: _s(m['verseAr']),
        verseEn: _s(m['verseEn']),
        verseRef: _s(m['verseRef']),
        verseRefAr: _s(m['verseRefAr']),
        heroImageUrl: _s(m['heroImageUrl']),
        historyAr: _s(m['historyAr']),
        historyEn: _s(m['historyEn']),
        bishopAr: _s(m['bishopAr']),
        bishopEn: _s(m['bishopEn']),
        altars: ((m['altars'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Altar.fromMap(Map<String, dynamic>.from(e)))
            .toList(),
        assistantEnabled: _b(m['assistantEnabled']),
        sample: _b(m['sample']),
      );
}

class Alert implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  @override
  final int order;
  final String id;
  final String titleAr, titleEn, bodyAr, bodyEn;
  final bool active;
  final DateTime? startsAt, endsAt;

  /// True when a non-empty `endsAt` value failed to parse; prevents treating a
  /// malformed expiry as active/unbounded.
  final bool hasInvalidEndsAt;
  final int priority;
  final String? link;

  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;
  final DateTime? updatedAt;
  const Alert({
    this.visible = true,
    this.order = 0,
    required this.id,
    required this.titleAr,
    required this.titleEn,
    this.bodyAr = '',
    this.bodyEn = '',
    this.active = true,
    this.startsAt,
    this.endsAt,
    this.hasInvalidEndsAt = false,
    this.priority = 0,
    this.link,
    this.image,
    this.imageStyle = '',
    this.updatedAt,
  });
  factory Alert.fromMap(String id, Map<String, dynamic> m) {
    final parsedStart = parseAlertScheduleBoundary(m['startsAt']);
    final parsedEnd = parseAlertScheduleBoundary(m['endsAt'], endOfDay: true);
    return Alert(
      visible: m['visible'] is bool ? m['visible'] as bool : true,
      order: _ni(m['order']) ?? 0,
      id: id,
      titleAr: stripPendingPlaceholders(_s(m['titleAr'])),
      titleEn: stripPendingPlaceholders(_s(m['titleEn'])),
      bodyAr: stripPendingPlaceholders(_s(m['bodyAr'])),
      bodyEn: stripPendingPlaceholders(_s(m['bodyEn'])),
      active: _b(m['active']),
      startsAt: parsedStart.instant,
      endsAt: parsedEnd.instant,
      hasInvalidEndsAt: parsedEnd.isInvalid,
      priority: _ni(m['priority']) ?? 0,
      link: _ns(m['link']),
      image: MediaImage.fromMap(m['image']),
      imageStyle: _s(m['imageStyle']),
      updatedAt: parseDate(m['updatedAt']),
    );
  }
}

class Season {
  final String id;
  final String key;
  final String nameAr, nameEn;
  final DateTime? startsAt, endsAt;
  final bool active;

  /// true (Holy Week, Pascha, Nativity): its services REPLACE the regular
  /// schedule: every regular service starting inside its window when it has
  /// both dates (ADR-053), else on the days its services cover. false (evening revivals): ADDITIVE, the
  /// regular morning masses continue. Missing in Firestore = true, so older
  /// documents behave exactly as before.
  final bool replacesRegular;

  /// ADR-051: civil Cairo dates ('YYYY-MM-DD') on which an ADDITIVE season
  /// still replaces the regular services that start inside its window (the
  /// feast night of a revival or a fast). Ignored when [replacesRegular].
  final List<String> replaceDates;

  /// ADR-140: ISO weekdays (1=Mon … 7=Sun) on which an ADDITIVE season still
  /// replaces the regular services that start inside its window — the
  /// weekday-shifted fasts (Great Lent Monday–Friday, Jonah's Fast Mon–Wed),
  /// while Saturday/Sunday keep the regular masses. Ignored when
  /// [replacesRegular].
  final List<int> replaceWeekdays;

  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;

  /// Optional programme details (speaker, topic, choir, venue, audience, PDF
  /// link; ADR-041).
  final ProgramInfo program;

  /// Whether this active future season is shown to visitors as "upcoming"
  /// before [startsAt] (#142). Missing in Firestore = true so existing
  /// seasons behave as before; new seasons created in /admin default to false.
  /// Once [startsAt] is reached, an active season is always visible.
  final bool announceUpcoming;

  /// Optional instant from which an active future season with
  /// [announceUpcoming] == true starts showing as upcoming (#142).
  final DateTime? announceFrom;

  /// Server-stamped last update instant from Firestore (`updatedAt`, ADR-175).
  final DateTime? updatedAt;

  const Season({
    required this.id,
    required this.key,
    required this.nameAr,
    required this.nameEn,
    this.startsAt,
    this.endsAt,
    this.active = true,
    this.replacesRegular = true,
    this.replaceDates = const [],
    this.replaceWeekdays = const [],
    this.image,
    this.imageStyle = '',
    this.program = ProgramInfo.none,
    this.announceUpcoming = true,
    this.announceFrom,
    this.updatedAt,
  });

  static final _ymdRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// A real calendar date 'YYYY-MM-DD' (2027-02-31 is refused; CodeRabbit on PR #44).
  static bool _isCalendarDate(String s) {
    final m = _ymdRe.firstMatch(s);
    if (m == null) return false;
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final dt = DateTime.utc(y, mo, d);
    return dt.year == y && dt.month == mo && dt.day == d;
  }

  /// Does the season replace the regular services on the Cairo calendar day
  /// [day] (y/m/d read as is)? Always for a full-override season; for an
  /// additive one on its [replaceWeekdays] (a weekday-shifted fast) and its
  /// [replaceDates] (a feast night, ADR-051).
  bool replacesOn(DateTime day) {
    if (replacesRegular) return true;
    if (replaceWeekdays.contains(day.weekday)) return true;
    if (replaceDates.isEmpty) return false;
    String two(int v) => v.toString().padLeft(2, '0');
    return replaceDates.contains('${day.year}-${two(day.month)}-${two(day.day)}');
  }
  factory Season.fromMap(String id, Map<String, dynamic> m) => Season(
        id: id,
        key: _s(m['key']),
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        startsAt: parseDate(m['startsAt']),
        endsAt: parseDate(m['endsAt']),
        active: _b(m['active']),
        replacesRegular: m['replacesRegular'] is bool ? m['replacesRegular'] as bool : true,
        replaceDates: m['replaceDates'] is List
            ? [
                for (final d in m['replaceDates'] as List)
                  if (d is String && _isCalendarDate(d.trim())) d.trim(),
              ]
            : const [],
        replaceWeekdays: m['replaceWeekdays'] is List
            ? [
                for (final w in m['replaceWeekdays'] as List)
                  if (w is int && w >= 1 && w <= 7) w,
              ]
            : const [],
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        program: ProgramInfo.fromMap(m),
        announceUpcoming: m['announceUpcoming'] is bool ? m['announceUpcoming'] as bool : true,
        announceFrom: parseDate(m['announceFrom']),
        updatedAt: parseDate(m['updatedAt']),
      );
}

class Liturgy implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  final String id;
  final String type; // mass | vespers | praise | other
  final String nameAr, nameEn;
  final int? weekday; // ISO 1=Mon .. 7=Sun
  final DateTime? date; // one-off (calendar date in Cairo)
  final DateTime? validFrom, validUntil; // optional inclusive Cairo validity window for regular weekly liturgies
  final String start, end; // HH:mm
  final String placeAr, placeEn, audienceAr, audienceEn;
  final String? seasonKey;
  @override
  final int order;

  /// Placeholder time not yet confirmed by the church.
  final bool sample;

  /// Optional programme details (speaker, topic, choir, venue, audience, PDF
  /// link; ADR-041).
  final ProgramInfo program;

  /// A seasonal feast liturgy that replaces EVERY regular mass of its day in
  /// an additive season (admin checkbox «يحل محل قداسات اليوم المعتادة»;
  /// ADR-050). Off (the default), a seasonal mass hides only the regular
  /// masses that overlap it in time.
  final bool replacesDay;

  /// Server-stamped last update instant from Firestore (`updatedAt`, ADR-175).
  final DateTime? updatedAt;

  const Liturgy({
    this.visible = true,
    required this.id,
    required this.type,
    required this.nameAr,
    required this.nameEn,
    this.weekday,
    this.date,
    this.validFrom,
    this.validUntil,
    required this.start,
    required this.end,
    this.placeAr = '',
    this.placeEn = '',
    this.audienceAr = '',
    this.audienceEn = '',
    this.seasonKey,
    this.order = 0,
    this.sample = false,
    this.program = ProgramInfo.none,
    this.replacesDay = false,
    this.updatedAt,
  });
  factory Liturgy.fromMap(String id, Map<String, dynamic> m) => Liturgy(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        id: id,
        type: _s(m['type']).isEmpty ? 'mass' : _s(m['type']),
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        weekday: _ni(m['weekday']),
        date: parseDate(m['date']),
        validFrom: parseDate(m['validFrom']),
        validUntil: parseDate(m['validUntil']),
        start: _s(m['start']),
        end: _s(m['end']),
        placeAr: _s(m['placeAr']),
        placeEn: _s(m['placeEn']),
        audienceAr: _s(m['audienceAr']),
        audienceEn: _s(m['audienceEn']),
        seasonKey: _ns(m['seasonKey']),
        order: _ni(m['order']) ?? 0,
        sample: _b(m['sample']),
        program: ProgramInfo.fromMap(m),
        replacesDay: _b(m['replacesDay']),
        updatedAt: parseDate(m['updatedAt']),
      );
  int? get startMinutes => parseHm(start);
  int? get endMinutes => parseHm(end);

  /// Calendar export recurrence bound: only regular weekly liturgies
  /// (`seasonKey == null && date == null`) use `validUntil`.
  DateTime? get calendarRecurUntil => (seasonKey == null && date == null) ? validUntil : null;
}

class Meeting implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  @override
  final int order;
  final String id, stage, nameAr, nameEn;
  final int? weekday;
  final DateTime? validFrom, validUntil; // optional inclusive Cairo validity window for weekly meetings
  final String start, end, hallAr, hallEn;
  final String facebookUrl, whatsappUrl, notes;
  final bool sample;
  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;
  /// Detail page settings (on unless an admin switches it off).
  final ItemDetails details;

  /// Optional programme details (speaker, topic, choir, venue, audience, PDF
  /// link; ADR-041).
  final ProgramInfo program;

  /// Server-stamped last update instant from Firestore (`updatedAt`, ADR-175).
  final DateTime? updatedAt;

  const Meeting({
    this.visible = true,
    this.order = 0,
    required this.id,
    required this.stage,
    required this.nameAr,
    required this.nameEn,
    this.weekday,
    this.validFrom,
    this.validUntil,
    this.start = '',
    this.end = '',
    this.hallAr = '',
    this.hallEn = '',
    this.facebookUrl = '',
    this.whatsappUrl = '',
    this.notes = '',
    this.sample = false,
    this.image,
    this.imageStyle = '',
    this.details = ItemDetails.none,
    this.program = ProgramInfo.none,
    this.updatedAt,
  });
  factory Meeting.fromMap(String id, Map<String, dynamic> m) => Meeting(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        order: _ni(m['order']) ?? 0,
        id: id,
        stage: _s(m['stage']),
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        weekday: _ni(m['weekday']),
        validFrom: parseDate(m['validFrom']),
        validUntil: parseDate(m['validUntil']),
        start: _s(m['start']),
        end: _s(m['end']),
        hallAr: _s(m['hallAr']),
        hallEn: _s(m['hallEn']),
        facebookUrl: _s(m['facebookUrl']),
        whatsappUrl: _s(m['whatsappUrl']),
        notes: _s(m['notes']),
        sample: _b(m['sample']),
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        details: ItemDetails.fromMap(m),
        program: ProgramInfo.fromMap(m),
        updatedAt: parseDate(m['updatedAt']),
      );
}

class Activity implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  @override
  final int order;
  final String id, category, titleAr, titleEn, descAr, descEn, scheduleAr, scheduleEn, ageRange, contactPhone;

  /// Optional external page (Facebook page, YouTube playlist...).
  final String link;
  final bool sample;
  /// Detail page settings (on unless an admin switches it off).
  final ItemDetails details;

  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;

  /// Server-stamped last update instant from Firestore (`updatedAt`, ADR-175).
  final DateTime? updatedAt;

  const Activity({
    this.visible = true,
    this.order = 0,
    required this.id,
    required this.category,
    required this.titleAr,
    required this.titleEn,
    this.descAr = '',
    this.descEn = '',
    this.scheduleAr = '',
    this.scheduleEn = '',
    this.ageRange = '',
    this.contactPhone = '',
    this.link = '',
    this.image,
    this.imageStyle = '',
    this.sample = false,
    this.details = ItemDetails.none,
    this.updatedAt,
  });
  factory Activity.fromMap(String id, Map<String, dynamic> m) => Activity(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        order: _ni(m['order']) ?? 0,
        id: id,
        category: _s(m['category']),
        titleAr: _s(m['titleAr']),
        titleEn: _s(m['titleEn']),
        descAr: stripPendingPlaceholders(_s(m['descAr'])),
        descEn: stripPendingPlaceholders(_s(m['descEn'])),
        scheduleAr: _s(m['scheduleAr']),
        scheduleEn: _s(m['scheduleEn']),
        ageRange: _s(m['ageRange']),
        contactPhone: _s(m['contactPhone']),
        link: _s(m['link']),
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        sample: _b(m['sample']),
        details: ItemDetails.fromMap(m, urlKey: 'link'),
        updatedAt: parseDate(m['updatedAt']),
      );
}

class Facility implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  @override
  final int order;
  final String id, type, nameAr, nameEn, descAr, descEn, phone, hoursAr, hoursEn;
  final bool sample;
  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;
  /// Detail page settings (on unless an admin switches it off).
  final ItemDetails details;
  const Facility({
    this.visible = true,
    this.order = 0,
    required this.id,
    required this.type,
    required this.nameAr,
    required this.nameEn,
    this.descAr = '',
    this.descEn = '',
    this.phone = '',
    this.hoursAr = '',
    this.hoursEn = '',
    this.sample = false,
    this.image,
    this.imageStyle = '',
    this.details = ItemDetails.none,
  });
  factory Facility.fromMap(String id, Map<String, dynamic> m) => Facility(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        order: _ni(m['order']) ?? 0,
        id: id,
        type: _s(m['type']),
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        descAr: stripPendingPlaceholders(_s(m['descAr'])),
        descEn: stripPendingPlaceholders(_s(m['descEn'])),
        phone: _s(m['phone']),
        hoursAr: stripPendingPlaceholders(_s(m['hoursAr'])),
        hoursEn: stripPendingPlaceholders(_s(m['hoursEn'])),
        sample: _b(m['sample']),
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        details: ItemDetails.fromMap(m, phoneKey: 'phone'),
      );
}

class Priest implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  final String id, name, nameEn, photoUrl, rank, status, bioAr, bioEn;
  final String ordinationDate, hegumenDate, departedDate;
  @override
  final int order;
  final bool sample;

  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;
  /// Detail page settings (on unless an admin switches it off).
  final ItemDetails details;
  const Priest({
    this.visible = true,
    required this.id,
    required this.name,
    this.nameEn = '',
    this.photoUrl = '',
    this.rank = 'priest',
    this.ordinationDate = '',
    this.hegumenDate = '',
    this.departedDate = '',
    this.status = 'serving',
    this.bioAr = '',
    this.bioEn = '',
    this.order = 0,
    this.sample = false,
    this.image,
    this.imageStyle = '',
    this.details = ItemDetails.none,
  });
  factory Priest.fromMap(String id, Map<String, dynamic> m) => Priest(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        id: id,
        name: _s(m['name']),
        nameEn: _s(m['nameEn']),
        photoUrl: _s(m['photoUrl']),
        rank: _s(m['rank']).isEmpty ? 'priest' : _s(m['rank']),
        ordinationDate: _s(m['ordinationDate']),
        hegumenDate: _s(m['hegumenDate']),
        departedDate: _s(m['departedDate']),
        status: _s(m['status']).isEmpty ? 'serving' : _s(m['status']),
        bioAr: stripPendingPlaceholders(_s(m['bioAr'])),
        bioEn: stripPendingPlaceholders(_s(m['bioEn'])),
        order: _ni(m['order']) ?? 0,
        sample: _b(m['sample']),
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        details: ItemDetails.fromMap(m),
      );
  bool get departed => status == 'departed';

  /// [image], else the legacy `photoUrl` when it is an https URL.
  MediaImage? get displayImage => image ?? (isValidImageUrl(photoUrl) ? MediaImage.url(photoUrl) : null);
}

final _leadingPunctRe = RegExp(r'^[\s(\[{—–\-:]+');

final _clericalPrefixRe = RegExp(
  r'^(?:(?:المتنيح\s+)?(?:أبونا|ابونا|القمص|القس)\s+|fr(?:\.\s*|\s+)|father\s+)',
  caseSensitive: false,
);

const _arTestWord = r'(?:تجرب[ةه]|[اإأ]ختبار)';
const _arTestTail =
    r'(?:\s+(?:تجرب[ةه]|[اإأ]ختبار|test|draft|wip|dummy|placeholder|مسود[ةه])){0,3}\s*'
    r'(?:$|[0-9_\-—–:(\[{)\]}.,;،؛/|])';

final _testOrDraftStartRe = RegExp(
  r'^(?:(?:a\s+)?test(?:\b|[\s_\-0-9])|dummy\b|placeholder\b|sample\b|draft\b|wip\b|'
  r'(?:مسود[ةه]|قيد\s+[اإأ]ل[اإأ]عداد|تحت\s+[اإأ]ل[اإأ]نشاء)'
  r'(?:$|[\s_\-0-9)\]}.,:;،؛/])|'
  '$_arTestWord$_arTestTail'
  r')',
  caseSensitive: false,
);

final _testOrDraftAnywhereRe = RegExp(
  r'(?:^|[\s(\[{\-_—–:|/،؛])'
  r'(?:draft\b|wip\b|dummy\b|placeholder\b|'
  r'(?:مسود[ةه]|قيد\s+[اإأ]ل[اإأ]عداد|تحت\s+[اإأ]ل[اإأ]نشاء)(?:$|[\s)\]}\-_—–:|/.,;،؛]))',
  caseSensitive: false,
);

final _testOrDraftDelimitedRe = RegExp(
  r'(?:[(\[{]|[\-_—–:|/]\s*)(?:'
  r'test(?=$|[\s_\-0-9)\]}.,:;،؛/])|'
  '$_arTestWord$_arTestTail'
  r')',
  caseSensitive: false,
);

bool _looksLikeTestOrDraftName(String raw, {required bool stripClericalPrefix}) {
  if (stripPendingPlaceholders(raw).isEmpty) return true;
  var s = raw.trim().replaceFirst(_leadingPunctRe, '');
  if (stripClericalPrefix) {
    s = s.replaceFirst(_clericalPrefixRe, '').trimLeft();
  }
  if (s.isEmpty) return true;
  return _testOrDraftStartRe.hasMatch(s) ||
      _testOrDraftAnywhereRe.hasMatch(s) ||
      _testOrDraftDelimitedRe.hasMatch(s);
}

bool _isTestOrDraftRecord(Iterable<String> names, {bool stripClericalPrefix = false}) {
  var hasAny = false;
  for (final raw in names) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    hasAny = true;
    if (_looksLikeTestOrDraftName(trimmed, stripClericalPrefix: stripClericalPrefix)) {
      return true;
    }
  }
  return !hasAny;
}

/// Pure-Dart public UI guard that filters obvious test/draft/placeholder priest
/// records (e.g. `A test 2026-11-30`, `أبونا إختبار`, `Fr. Draft`) so they never
/// leak into public views.
bool isTestOrDraftPriest(Priest p) =>
    _isTestOrDraftRecord([p.name, p.nameEn], stripClericalPrefix: true);

/// Pure-Dart public UI guard that filters obvious test/draft/placeholder saint
/// records so they never leak into public views or the sitemap.
bool isTestOrDraftSaint(Saint s) => _isTestOrDraftRecord([s.nameAr, s.nameEn]);

/// Pure-Dart public UI guard that filters empty, pending-only, or
/// test/draft/placeholder alert records from public feeds and archives.
bool isTestOrDraftAlert(Alert a) => _isTestOrDraftRecord([a.titleAr, a.titleEn]);

class Milestone implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  final String id, titleAr, titleEn, descAr, descEn, icon;
  final int? year;
  @override
  final int order;

  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;
  /// Detail page settings (on unless an admin switches it off).
  final ItemDetails details;
  const Milestone({
    this.visible = true,
    required this.id,
    required this.titleAr,
    required this.titleEn,
    this.descAr = '',
    this.descEn = '',
    this.year,
    this.icon = '',
    this.order = 0,
    this.image,
    this.imageStyle = '',
    this.details = ItemDetails.none,
  });
  factory Milestone.fromMap(String id, Map<String, dynamic> m) => Milestone(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        id: id,
        titleAr: _s(m['titleAr']),
        titleEn: _s(m['titleEn']),
        descAr: stripPendingPlaceholders(_s(m['descAr'])),
        descEn: stripPendingPlaceholders(_s(m['descEn'])),
        year: _ni(m['year']),
        icon: _s(m['icon']),
        order: _ni(m['order']) ?? 0,
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        details: ItemDetails.fromMap(m),
      );
}

/// Sorts milestones chronologically by [Milestone.year] ascending (`null` last),
/// breaking ties stably by [Milestone.order] then [Milestone.id].
int compareMilestonesByYear(Milestone a, Milestone b) {
  final ay = a.year;
  final by = b.year;
  if (ay != null && by != null) {
    final cmp = ay.compareTo(by);
    if (cmp != 0) return cmp;
  } else if (ay == null && by != null) {
    return 1;
  } else if (ay != null && by == null) {
    return -1;
  }
  final orderCmp = a.order.compareTo(b.order);
  if (orderCmp != 0) return orderCmp;
  return a.id.compareTo(b.id);
}

class Saint implements Hideable {

  /// Shown on the public site (false = hidden by an admin, not deleted).
  @override
  final bool visible;
  final String id, nameAr, nameEn, bioAr, bioEn, feastCopticAr, feastCopticEn, feastGregorian, feastGregorianAr;
  @override
  final int order;

  /// Optional picture (null = keep the icon / initials placeholder).
  final MediaImage? image;

  /// How [image] is displayed on the card (ImageStyles); '' = section default.
  final String imageStyle;
  /// Detail page settings (on unless an admin switches it off).
  final ItemDetails details;
  const Saint({
    this.visible = true,
    required this.id,
    required this.nameAr,
    required this.nameEn,
    this.bioAr = '',
    this.bioEn = '',
    this.feastCopticAr = '',
    this.feastCopticEn = '',
    this.feastGregorian = '',
    this.feastGregorianAr = '',
    this.order = 0,
    this.image,
    this.imageStyle = '',
    this.details = ItemDetails.none,
  });
  factory Saint.fromMap(String id, Map<String, dynamic> m) => Saint(
        visible: m['visible'] is bool ? m['visible'] as bool : true,
        id: id,
        nameAr: _s(m['nameAr']),
        nameEn: _s(m['nameEn']),
        bioAr: stripPendingPlaceholders(_s(m['bioAr'])),
        bioEn: stripPendingPlaceholders(_s(m['bioEn'])),
        feastCopticAr: _s(m['feastCopticAr']),
        feastCopticEn: _s(m['feastCopticEn']),
        feastGregorian: _s(m['feastGregorian']),
        feastGregorianAr: _s(m['feastGregorianAr']),
        order: _ni(m['order']) ?? 0,
        image: MediaImage.fromMap(m['image']),
        imageStyle: _s(m['imageStyle']),
        details: ItemDetails.fromMap(m),
      );
}
