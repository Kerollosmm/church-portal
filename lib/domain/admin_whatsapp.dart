import 'cairo_time.dart';
import 'features.dart';
import 'models.dart';
import 'share.dart';
import 'time_format.dart';

const Map<String, String> _collectionPublicPaths = {
  'alerts': '/',
  'liturgies': '/mass-schedule',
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

  const AdminShareItem({
    required this.collection,
    this.data = const {},
    this.docId,
    this.arabic = true,
    this.origin = kCanonicalOrigin,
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
  if (slug.isEmpty || item.data['visible'] == false) return null;
  final prefix = item.collection == 'pages' ? '/page/' : '/section/';
  return _attributedPath(features, '$prefix$slug', item);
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
  return [
    if (dateLabel.isNotEmpty) dateLabel else if (dayLabel.isNotEmpty) dayLabel,
    if (timeLabel.isNotEmpty) timeLabel,
    if (place.isNotEmpty) place,
  ].join(' — ');
}

String _joinLines(List<String?> parts) =>
    parts.whereType<String>().where((s) => s.isNotEmpty).join('\n');

/// Formats an admin document (`alerts`, `liturgies`, `meetings`, etc.) into a
/// clean WhatsApp message with an attributed `?src=wa` link when its section is
/// enabled.
String formatAdminWhatsAppMessage(
  AdminShareItem item, {
  required FeatureSettings features,
}) {
  final data = item.data;
  final title = _pickTitle(data, arabic: item.arabic);
  final isSchedule = item.collection == 'liturgies' || item.collection == 'meetings';
  final body = isSchedule
      ? _scheduleMeta(data, arabic: item.arabic)
      : _pickBody(data, arabic: item.arabic);
  final url = adminSectionShareUrl(features, item);
  return _joinLines([title, body, url]);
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
