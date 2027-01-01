import 'cairo_time.dart';
import 'custom_content.dart' show BuiltInSections, PagePlacements, isValidSlug, isWithinSchedule;
import 'features.dart';
import 'models.dart';
import 'season_mode.dart' show inclusiveSeasonEndDate;
import 'season_schedule_templates.dart';
import 'share.dart';
import 'time_format.dart';

export 'share.dart' show WhatsAppLaunchCheck, checkWhatsAppShareUri, kWhatsAppSafeUriLength;

const Map<String, String> _collectionPublicPaths = {
  'alerts': '/',
  'liturgies': '/mass-schedule',
  'seasons': '/mass-schedule',
  'meetings': '/church-education',
  'activities': '/church-activities',
  'facilities': '/public-services',
  'priests': '/about',
  'saints': '/about',
  'milestones': '/about',
};

const Map<String, String> _collectionSections = {
  'alerts': Sections.alerts,
  'liturgies': Sections.schedule,
  'seasons': Sections.schedule,
  'meetings': Sections.meetings,
  'activities': Sections.activities,
  'facilities': Sections.services,
  'saints': Sections.saints,
  'milestones': Sections.milestones,
};

/// Describes an admin item being formatted or linked for WhatsApp sharing.
class AdminShareItem {
  final String collection;
  final Map<String, dynamic> data;
  final String? docId;
  final bool arabic;
  final String origin;
  final DateTime? now;
  final bool? categoryHasContent;
  final bool? parentCategoryVisible;

  const AdminShareItem({
    required this.collection,
    this.data = const {},
    this.docId,
    this.arabic = true,
    this.origin = kCanonicalOrigin,
    this.now,
    this.categoryHasContent,
    this.parentCategoryVisible,
  });

  bool get english => !arabic;
}

/// Resolves [urlOrPath] against [origin] and appends `src=wa`, preserving any
/// existing query parameters and fragment.
String appendWhatsAppAttribution(
  String urlOrPath, {
  String origin = kCanonicalOrigin,
}) {
  final raw = urlOrPath.trim();
  if (raw.isEmpty) return '';
  final parsed = Uri.tryParse(raw);
  if (parsed == null) return '';
  final resolved = parsed.hasScheme
      ? parsed
      : Uri.parse(canonicalShareUrl(path: raw, origin: origin));
  final params = Map<String, String>.from(resolved.queryParameters);
  params['src'] = 'wa';
  return resolved.replace(queryParameters: params).toString();
}

String? _attributedPath(
  FeatureSettings features,
  String path,
  AdminShareItem item,
) {
  final parsed = Uri.tryParse(path.trim());
  if (parsed == null) return null;
  final cleanPath = parsed.path.isEmpty ? '/' : parsed.path;
  if (!features.routeEnabled(cleanPath)) return null;
  final params = Map<String, String>.from(parsed.queryParameters);
  if (item.english) params['lang'] = 'en';
  final target = params.isEmpty
      ? parsed.replace(path: cleanPath)
      : parsed.replace(path: cleanPath, queryParameters: params);
  return appendWhatsAppAttribution(target.toString(), origin: item.origin);
}

bool _isCollectionSectionEnabled(FeatureSettings features, AdminShareItem item) {
  if (item.collection == 'priests') {
    final isDeparted = item.data['status']?.toString() == 'departed';
    return features.enabled(isDeparted ? Sections.departedPriests : Sections.priests);
  }
  final section = _collectionSections[item.collection];
  return section == null || features.enabled(section);
}

String? _alertShareUrl(FeatureSettings features, AdminShareItem item) {
  if (!features.enabled(Sections.alerts)) return null;
  final rawLink = '${item.data['link'] ?? ''}'.trim();
  final parsedLink = Uri.tryParse(rawLink);
  if (rawLink.startsWith('/') && parsedLink != null) {
    final clean = parsedLink.path.isEmpty ? '/' : parsedLink.path;
    if (features.routeEnabled(clean)) {
      return _attributedPath(features, rawLink, item);
    }
  }
  return _attributedPath(features, '/', item);
}

String? _slugShareUrl(FeatureSettings features, AdminShareItem item) {
  final slug = '${item.data['slug'] ?? ''}'.trim();
  if (!isValidSlug(slug) || item.data['visible'] == false) return null;
  final effectiveFeatures = item.now == null
      ? features
      : features.effectiveAt(CairoTime.fromInstant(item.now!));
  if (item.collection == 'pages') {
    final startsAt = parseDate(item.data['startsAt']);
    final endsAt = parseDate(item.data['endsAt']);
    if (!isWithinSchedule(startsAt, endsAt, item.now)) return null;
    final placement = '${item.data['placement'] ?? ''}'.trim();
    if (placement == PagePlacements.section) {
      final cid = '${item.data['categoryId'] ?? ''}'.trim();
      if (cid.isNotEmpty) {
        final builtInPath = BuiltInSections.pathFor(cid);
        if (builtInPath != null) {
          if (!effectiveFeatures.routeEnabled(builtInPath)) return null;
        } else {
          if (!effectiveFeatures.enabled(Sections.customSections)) return null;
          if (item.parentCategoryVisible == false) return null;
        }
      }
    }
    return _attributedPath(effectiveFeatures, '/page/$slug', item);
  }
  if (item.categoryHasContent == false) return null;
  return _attributedPath(effectiveFeatures, '/section/$slug', item);
}

/// Returns the `?src=wa` canonical URL for [item], or `null` when its section
/// or route is disabled in [features].
String? adminSectionShareUrl(FeatureSettings features, AdminShareItem item) {
  final c = item.collection;
  if (c.startsWith('/')) return _attributedPath(features, c, item);
  if (c == 'alerts') return _alertShareUrl(features, item);
  if (c == 'pages' || c == 'categories') return _slugShareUrl(features, item);
  if (!_isCollectionSectionEnabled(features, item)) return null;
  final path = _collectionPublicPaths[c];
  return path == null ? null : _attributedPath(features, path, item);
}

String _pickText(Map<String, dynamic> data, String arKey, String enKey, {required bool arabic}) {
  final ar = '${data[arKey] ?? ''}'.trim();
  final en = '${data[enKey] ?? ''}'.trim();
  final primary = arabic ? ar : en;
  return primary.isNotEmpty ? primary : (arabic ? en : ar);
}

String _pickTitle(Map<String, dynamic> data, {required bool arabic}) {
  if (data.containsKey('titleAr') || data.containsKey('titleEn')) {
    return _pickText(data, 'titleAr', 'titleEn', arabic: arabic);
  }
  if (data.containsKey('nameAr') || data.containsKey('nameEn')) {
    return _pickText(data, 'nameAr', 'nameEn', arabic: arabic);
  }
  return _pickText(data, 'name', 'nameEn', arabic: arabic);
}

String _pickBody(Map<String, dynamic> data, {required bool arabic}) {
  for (final pair in const [
    ('bodyAr', 'bodyEn'),
    ('descAr', 'descEn'),
    ('bioAr', 'bioEn'),
    ('descriptionAr', 'descriptionEn'),
  ]) {
    final text = _pickText(data, pair.$1, pair.$2, arabic: arabic);
    if (text.isNotEmpty) return text;
  }
  return '';
}

String _speakerTopicText(String speaker, String topic, {required bool arabic}) {
  final s = speaker.trim();
  final t = topic.trim();
  final speakerLabel = arabic ? 'المتكلم' : 'Speaker';
  final topicLabel = arabic ? 'الموضوع' : 'Topic';
  return [
    if (s.isNotEmpty) '$speakerLabel: $s',
    if (t.isNotEmpty) '$topicLabel: $t',
  ].join(' — ');
}

String _speakerTopicFromMap(Map<String, dynamic> data, {required bool arabic}) => _speakerTopicText(
      _pickText(data, 'speakerAr', 'speakerEn', arabic: arabic),
      _pickText(data, 'topicAr', 'topicEn', arabic: arabic),
      arabic: arabic,
    );

String _seasonDateRange(DateTime? startsAt, DateTime? endsAt, {required bool arabic}) {
  final sDay = startsAt == null ? null : CairoTime.calendarDate(startsAt);
  final eDay = endsAt == null ? null : inclusiveSeasonEndDate(endsAt);
  if (sDay == null && eDay == null) return '';
  if (sDay != null && eDay != null) {
    final sLabel = formatDate(sDay, arabic: arabic);
    final sameDay = sDay.year == eDay.year && sDay.month == eDay.month && sDay.day == eDay.day;
    if (sameDay) return sLabel;
    return '$sLabel – ${formatDate(eDay, arabic: arabic)}';
  }
  if (sDay != null) return formatDate(sDay, arabic: arabic);
  return formatDate(eDay!, arabic: arabic);
}

String _scheduleMeta(Map<String, dynamic> data, {required bool arabic}) {
  final weekdayRaw = data['weekday'];
  final weekday = weekdayRaw is int ? weekdayRaw : int.tryParse('$weekdayRaw');
  final dayLabel = weekdayName(weekday, arabic: arabic);
  final date = parseDate(data['date']);
  final dateLabel = date != null ? formatDate(CairoTime.calendarDate(date), arabic: arabic) : '';
  final start = '${data['start'] ?? ''}'.trim();
  final end = '${data['end'] ?? ''}'.trim();
  final timeLabel = arabic ? formatRangeArabic(start, end) : formatRangeLatin(start, end);
  final placeKey = data.containsKey('placeAr') ? 'place' : 'hall';
  final place = _pickText(data, '${placeKey}Ar', '${placeKey}En', arabic: arabic);
  final mainLine = [
    if (dateLabel.isNotEmpty) dateLabel else if (dayLabel.isNotEmpty) dayLabel,
    if (timeLabel.isNotEmpty) timeLabel,
    if (place.isNotEmpty) place,
  ].join(' — ');
  final programLine = _speakerTopicFromMap(data, arabic: arabic);
  return _joinLines([mainLine, programLine]);
}

String _seasonMeta(Map<String, dynamic> data, {required bool arabic}) {
  final range = _seasonDateRange(parseDate(data['startsAt']), parseDate(data['endsAt']), arabic: arabic);
  final summary = _pickBody(data, arabic: arabic);
  final programLine = _speakerTopicFromMap(data, arabic: arabic);
  return _joinLines([range, summary, programLine]);
}

String _joinLines(List<String?> parts) =>
    parts.whereType<String>().where((s) => s.isNotEmpty).join('\n');

/// Formats an admin document (`alerts`, `liturgies`, `seasons`, `meetings`, etc.)
/// into a clean WhatsApp message with an attributed `?src=wa` link when its
/// section is enabled.
String formatAdminWhatsAppMessage(
  AdminShareItem item, {
  required FeatureSettings features,
}) {
  final data = item.data;
  final title = _pickTitle(data, arabic: item.arabic);
  final String body;
  if (item.collection == 'seasons') {
    body = _seasonMeta(data, arabic: item.arabic);
  } else if (item.collection == 'liturgies' || item.collection == 'meetings') {
    body = _scheduleMeta(data, arabic: item.arabic);
  } else {
    body = _pickBody(data, arabic: item.arabic);
  }
  final url = adminSectionShareUrl(features, item);
  return _joinLines([title, body, url]);
}

/// Header metadata for exporting a multi-day seasonal program to WhatsApp.
class SeasonWhatsAppHeader {
  final String nameAr;
  final String nameEn;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final String summaryAr;
  final String summaryEn;
  final String speakerAr;
  final String speakerEn;
  final String topicAr;
  final String topicEn;

  const SeasonWhatsAppHeader({
    this.nameAr = '',
    this.nameEn = '',
    this.startsAt,
    this.endsAt,
    this.summaryAr = '',
    this.summaryEn = '',
    this.speakerAr = '',
    this.speakerEn = '',
    this.topicAr = '',
    this.topicEn = '',
  });
}

int _cairoDaySerial(DateTime d) {
  final c = CairoTime.calendarDate(d);
  return DateTime.utc(c.year, c.month, c.day).millisecondsSinceEpoch;
}

bool _inDayWindow(SeasonPrayerDraft d, DateTime todayCairo, int upcomingDays) {
  final startSerial = DateTime.utc(todayCairo.year, todayCairo.month, todayCairo.day).millisecondsSinceEpoch;
  final endDay = DateTime.utc(todayCairo.year, todayCairo.month, todayCairo.day + upcomingDays - 1);
  if (d.date != null) {
    final s = _cairoDaySerial(d.date!);
    return s >= startSerial && s <= endDay.millisecondsSinceEpoch;
  }
  if (d.weekday != null) {
    if (upcomingDays >= 7) return true;
    for (var i = 0; i < upcomingDays; i++) {
      final w = DateTime.utc(todayCairo.year, todayCairo.month, todayCairo.day + i).weekday;
      if (w == d.weekday) return true;
    }
    return false;
  }
  return false;
}

int _compareSeasonDrafts((int, SeasonPrayerDraft) a, (int, SeasonPrayerDraft) b) {
  final da = a.$2, db = b.$2;
  final hasDateA = da.date != null, hasDateB = db.date != null;
  if (hasDateA != hasDateB) return hasDateA ? -1 : 1;
  if (hasDateA && hasDateB) {
    final cmp = _cairoDaySerial(da.date!).compareTo(_cairoDaySerial(db.date!));
    if (cmp != 0) return cmp;
  } else {
    final wa = da.weekday ?? 8, wb = db.weekday ?? 8;
    final cmp = wa.compareTo(wb);
    if (cmp != 0) return cmp;
  }
  final ta = parseHm(normalizeSeasonHm(da.start)) ?? 9999;
  final tb = parseHm(normalizeSeasonHm(db.start)) ?? 9999;
  final timeCmp = ta.compareTo(tb);
  if (timeCmp != 0) return timeCmp;
  final orderCmp = da.order.compareTo(db.order);
  return orderCmp != 0 ? orderCmp : a.$1.compareTo(b.$1);
}

bool _isEligibleRealDraft(SeasonPrayerDraft item, SeasonDateWindow? window) {
  if (item.sample || !item.visible) return false;
  final startMinutes = parseHm(normalizeSeasonHm(item.start));
  if (startMinutes == null) return false;
  if (window == null) return true;
  if (!isSeasonDraftInWindow(item, window.startsAt, window.endsAt)) return false;
  if (item.date == null) return true;
  final cal = CairoTime.calendarDate(item.date!);
  final startInstant = CairoTime.at(cal.year, cal.month, cal.day, startMinutes);
  final startsAt = window.startsAt == null ? null : CairoTime.fromInstant(window.startsAt!);
  final endsAt = window.endsAt == null ? null : CairoTime.fromInstant(window.endsAt!);
  if (startsAt != null && startInstant.isBefore(startsAt)) return false;
  if (endsAt != null && !startInstant.isBefore(endsAt)) return false;
  return true;
}

bool _hasVisibleRealDraft(List<SeasonPrayerDraft> items, SeasonDateWindow? window) =>
    items.any((item) => _isEligibleRealDraft(item, window));

/// Filters hidden entries (`visible == false`), suppresses `sample: true`
/// seed drafts whenever a visible real (non-sample) draft exists in [window]
/// (ADR-045), optionally restricts dated entries to [window] (`[startsAt, endsAt)`
/// in Cairo time) and/or to [upcomingDays] starting on [now]'s Cairo calendar
/// date (`1` = today, `3` = today + next 2 days, `7` = next 7 days), and orders
/// entries chronologically by date/weekday and start time.
List<SeasonPrayerDraft> selectSeasonProgramDrafts(
  List<SeasonPrayerDraft> items, {
  int? upcomingDays,
  DateTime? now,
  SeasonDateWindow? window,
}) {
  final nowCairo = now == null ? CairoTime.now() : CairoTime.fromInstant(now);
  final todayCairo = DateTime(nowCairo.year, nowCairo.month, nowCairo.day);
  final suppressSamples = _hasVisibleRealDraft(items, window);
  final indexed = <(int, SeasonPrayerDraft)>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (!item.visible || (suppressSamples && item.sample)) continue;
    if (window != null && !isSeasonDraftInWindow(item, window.startsAt, window.endsAt)) {
      continue;
    }
    if (upcomingDays != null && upcomingDays > 0 && !_inDayWindow(item, todayCairo, upcomingDays)) {
      continue;
    }
    indexed.add((i, item));
  }
  indexed.sort(_compareSeasonDrafts);
  return [for (final e in indexed) e.$2];
}

String _formatSeasonDraftEntry(SeasonPrayerDraft d, {required bool arabic}) {
  final dateLabel = d.date != null
      ? formatDate(CairoTime.calendarDate(d.date!), arabic: arabic)
      : weekdayName(d.weekday, arabic: arabic);
  final name = d.nameAr.trim();
  final head = [
    if (dateLabel.isNotEmpty) dateLabel,
    if (name.isNotEmpty) name,
  ].join(' — ');
  final start = normalizeSeasonHm(d.start);
  final end = d.end.trim().isEmpty ? '' : normalizeSeasonHm(d.end);
  final timeLabel = arabic ? formatRangeArabic(start, end) : formatRangeLatin(start, end);
  final place = d.placeAr.trim();
  final timePlace = [
    if (timeLabel.isNotEmpty) timeLabel,
    if (place.isNotEmpty) place,
  ].join(' — ');
  final programLine = _speakerTopicText(d.speakerAr, d.topicAr, arabic: arabic);
  return _joinLines([
    if (head.isNotEmpty) '• $head',
    if (timePlace.isNotEmpty) '  $timePlace',
    if (programLine.isNotEmpty) '  $programLine',
  ]);
}

/// Formats a multi-day seasonal program for WhatsApp sharing, filtering hidden
/// entries, ordering chronologically, optionally scoping to [upcomingDays], and
/// appending the attributed `/mass-schedule?src=wa` link when `Sections.schedule`
/// is enabled.
String formatSeasonProgramWhatsAppMessage({
  required SeasonWhatsAppHeader header,
  required List<SeasonPrayerDraft> items,
  required FeatureSettings features,
  bool arabic = true,
  int? upcomingDays,
  DateTime? now,
  String origin = kCanonicalOrigin,
}) {
  final headerMap = {
    'nameAr': header.nameAr,
    'nameEn': header.nameEn,
    'summaryAr': header.summaryAr,
    'summaryEn': header.summaryEn,
    'speakerAr': header.speakerAr,
    'speakerEn': header.speakerEn,
    'topicAr': header.topicAr,
    'topicEn': header.topicEn,
  };
  final title = _pickText(headerMap, 'nameAr', 'nameEn', arabic: arabic);
  final range = _seasonDateRange(header.startsAt, header.endsAt, arabic: arabic);
  final summary = _pickText(headerMap, 'summaryAr', 'summaryEn', arabic: arabic);
  final headerProgram = _speakerTopicFromMap(headerMap, arabic: arabic);
  final selected = selectSeasonProgramDrafts(
    items,
    upcomingDays: upcomingDays,
    now: now,
    window: SeasonDateWindow(startsAt: header.startsAt, endsAt: header.endsAt),
  );
  final entries = [
    for (final d in selected) _formatSeasonDraftEntry(d, arabic: arabic),
  ].where((e) => e.isNotEmpty).join('\n');
  final url = adminSectionShareUrl(
    features,
    AdminShareItem(collection: 'seasons', arabic: arabic, origin: origin),
  );
  return _joinLines([title, range, summary, headerProgram, entries, url]);
}

/// Formats a [ScheduledNotification] announcement for WhatsApp sharing with
/// `?src=wa` when its target route is enabled in [features].
String formatScheduledPushWhatsAppMessage(
  ScheduledNotification row, {
  required FeatureSettings features,
  bool arabic = true,
  String origin = kCanonicalOrigin,
}) {
  final data = {
    'titleAr': row.titleAr,
    'titleEn': row.titleEn,
    'bodyAr': row.bodyAr,
    'bodyEn': row.bodyEn,
  };
  final title = _pickText(data, 'titleAr', 'titleEn', arabic: arabic);
  final body = _pickText(data, 'bodyAr', 'bodyEn', arabic: arabic);
  final targetPath = row.link.trim().isEmpty ? '/' : row.link.trim();
  final url = _attributedPath(
    features,
    targetPath,
    AdminShareItem(collection: targetPath, arabic: arabic, origin: origin),
  );
  return _joinLines([title, body, url]);
}

bool _isSafeHttpsUrl(String raw) {
  if (raw.isEmpty || raw.contains(RegExp(r'\s'))) return false;
  final parsed = Uri.tryParse(raw);
  if (parsed == null) return false;
  return parsed.scheme == 'https' && parsed.host.isNotEmpty;
}

String? _resolveBannerShareUrl(
  FeatureSettings features, {
  required bool arabic,
  required String origin,
}) {
  final safeOrigin = origin.trim().isEmpty ? kCanonicalOrigin : origin.trim();
  final rawLink = features.bannerLink.trim();
  if (_isSafeHttpsUrl(rawLink)) return rawLink;
  final isInternalPath = rawLink.startsWith('/') && !rawLink.startsWith('//');
  final path = isInternalPath ? rawLink : '/';
  final item = AdminShareItem(collection: path, arabic: arabic, origin: safeOrigin);
  return _attributedPath(features, path, item) ?? _attributedPath(features, '/', item);
}

/// Formats the top announcement banner from [features] into a clean WhatsApp
/// message with an attributed `?src=wa` link (or a validated `https://` link).
String formatBannerWhatsAppMessage(
  FeatureSettings features, {
  bool arabic = true,
  String origin = kCanonicalOrigin,
}) {
  final text = _pickText(
    {'bannerAr': features.bannerAr, 'bannerEn': features.bannerEn},
    'bannerAr',
    'bannerEn',
    arabic: arabic,
  );
  if (text.isEmpty) return '';
  final url = _resolveBannerShareUrl(features, arabic: arabic, origin: origin);
  return _joinLines([text, url]);
}
