// Public item detail pages (ADR-020, PR #13). Pure Dart: routes, parent
// sections and the gating rules of `ItemDetailPage`, unit-tested.

import 'cairo_time.dart';
import 'features.dart';
import 'models.dart';

/// The 7 collections whose items can have a public detail page.
enum DetailKind { meeting, activity, facility, priest, saint, milestone }

extension DetailKindX on DetailKind {
  /// Route prefix of the item's detail page (`<basePath>/<id>`).
  String get basePath => switch (this) {
        DetailKind.meeting => '/church-education',
        DetailKind.activity => '/church-activities',
        DetailKind.facility => '/public-services',
        DetailKind.priest => '/about/priests',
        DetailKind.saint => '/about/saints',
        DetailKind.milestone => '/about/milestones',
      };

  /// Public page listing the item (where "Back" goes). Milestones are listed
  /// on /about («محطات الكنيسة», ADR-052) unless the admin keeps them on Home
  /// only ([FeatureSettings.aboutMilestones] off) or the About page itself is
  /// off (its own sections all off): then Home ("Our story").
  String parentPathIn(FeatureSettings f) => switch (this) {
        DetailKind.priest || DetailKind.saint => '/about',
        DetailKind.milestone => f.showAboutMilestones && f.routeEnabled('/about') ? '/about' : '/',
        _ => basePath,
      };

  /// Firestore collection holding the items.
  String get collection => switch (this) {
        DetailKind.meeting => 'meetings',
        DetailKind.activity => 'activities',
        DetailKind.facility => 'facilities',
        DetailKind.priest => 'priests',
        DetailKind.saint => 'saints',
        DetailKind.milestone => 'milestones',
      };
}

/// Detail kind of a Firestore [collection], or null when it has no detail pages.
DetailKind? detailKindForCollection(String collection) {
  for (final k in DetailKind.values) {
    if (k.collection == collection) return k;
  }
  return null;
}

/// Shareable path of an item's detail page (the id is URL-encoded).
String detailPathFor(DetailKind kind, String id) => '${kind.basePath}/${Uri.encodeComponent(id)}';

/// The detail kind and item id behind [location], or null when it is not a
/// detail route. Trailing `/`, query and fragment are ignored.
(DetailKind, String)? parseDetailPath(String location) {
  var p = location;
  final cut = p.indexOf(RegExp('[?#]'));
  if (cut >= 0) p = p.substring(0, cut);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  for (final k in DetailKind.values) {
    final prefix = '${k.basePath}/';
    if (!p.startsWith(prefix)) continue;
    final rest = p.substring(prefix.length);
    if (rest.isEmpty || rest.contains('/')) continue;
    String id;
    try {
      id = Uri.decodeComponent(rest);
    } catch (_) {
      id = rest; // malformed %-escape in a hand-typed URL: keep it raw, never throw
    }
    return (k, id);
  }
  return null;
}

/// What a detail page shows.
enum DetailState {
  /// The item, with its details.
  available,

  /// "Not available": no such item, hidden by an admin, or its detail page
  /// is switched off (an explicit `detailsEnabled: false`; a missing field
  /// means on, PR #14). Not indexable.
  unavailable,

  /// The section the item belongs to is off (a departed father while
  /// `departedPriests` is off, or a serving one while `priests` is off).
  sectionOff,
}

/// Gating of a detail page (plan PR #13, Task 3.2). [details] null = item not
/// found. [priestDeparted] is set for priests only: their page needs the
/// section matching their status, not just "any priests section" (which is
/// all the route itself checks).
DetailState detailStateFor(
  ItemDetails? details, {
  required FeatureSettings features,
  bool visible = true,
  bool hasContent = true,
  bool? priestDeparted,
}) {
  if (details == null || !visible || !hasContent || !details.detailsEnabled) {
    return DetailState.unavailable;
  }
  if (priestDeparted != null) {
    final allowed =
        priestDeparted ? features.enabled(Sections.departedPriests) : features.enabled(Sections.priests);
    if (!allowed) return DetailState.sectionOff;
  }
  return DetailState.available;
}

/// Whether an item's social / external links are shown (its own switch and
/// the site-wide `socials` section).
bool itemSocialsShown(ItemDetails d, FeatureSettings f) => d.showSocials && f.enabled(Sections.socials);

/// Absolute, shareable URL of an item's detail page on [origin]
/// (`?lang=en` when shared from the English site).
String absoluteDetailUrl(String origin, DetailKind kind, String id, {bool english = false}) =>
    '$origin${detailPathFor(kind, id)}${english ? '?lang=en' : ''}';

const _rruleDays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

String _calStamp(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}${two(d.month)}${two(d.day)}T${two(d.hour)}${two(d.minute)}00';
}

String _utcCalStamp(DateTime d) {
  final u = d.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

/// Google Calendar "add event" link for an item that repeats every week on
/// ISO [weekdays] (1 = Monday … 7 = Sunday) from [start] to [end] ("HH:mm",
/// Cairo wall time). The first event is the next occurrence after [now]
/// (later today counts); a missing / invalid [end] means one hour, an [end]
/// before [start] rolls to the next day. Null when there is no usable day or
/// start time. Times are sent as Cairo local time with `ctz=Africa/Cairo`, so
/// the visitor's calendar converts them correctly wherever they are. When
/// [recurUntil] is provided, appends `;UNTIL=<UTC>` for the end (`23:59:59`)
/// of that inclusive Cairo calendar day.
String? weeklyCalendarUrl({
  required String title,
  required List<int> weekdays,
  required String start,
  String end = '',
  String details = '',
  String location = '',
  required DateTime now,
  DateTime? recurUntil,
}) {
  final days = weekdays.where((d) => d >= 1 && d <= 7).toSet().toList()..sort();
  final startMin = parseHm(start);
  if (days.isEmpty || startMin == null) return null;
  var endMin = parseHm(end) ?? startMin + 60;
  if (endMin <= startMin) endMin += 24 * 60;
  final c = CairoTime.fromInstant(now);
  final nowMin = c.hour * 60 + c.minute;
  var offset = 0;
  while (offset < 8) {
    final day = CairoTime.at(c.year, c.month, c.day + offset);
    if (days.contains(day.weekday) && (offset > 0 || startMin > nowMin)) break;
    offset++;
  }
  final from = CairoTime.at(c.year, c.month, c.day + offset, startMin);
  final to = CairoTime.at(c.year, c.month, c.day + offset, endMin);
  final untilPart = recurUntil == null ? '' : ';UNTIL=${_utcCalStamp(CairoTime.endOfCalendarDayUtc(recurUntil))}';
  return Uri.https('calendar.google.com', '/calendar/render', {
    'action': 'TEMPLATE',
    'text': title,
    'dates': '${_calStamp(from)}/${_calStamp(to)}',
    'ctz': 'Africa/Cairo',
    'recur': 'RRULE:FREQ=WEEKLY;BYDAY=${days.map((d) => _rruleDays[d - 1]).join(',')}$untilPart',
    if (details.isNotEmpty) 'details': details,
    if (location.isNotEmpty) 'location': location,
  }).toString();
}

/// Up to [max] other items from [items] for a "More in this section" list:
/// [self] excluded, items in the same group ([sameGroup]) first, list order
/// kept otherwise.
List<T> pickRelated<T>(List<T> items, T self, {bool Function(T)? sameGroup, int max = 3}) {
  final others = [for (final i in items) if (i != self) i];
  final g = sameGroup;
  final ordered = g == null ? others : [...others.where(g), ...others.where((i) => !g(i))];
  return ordered.take(max).toList();
}

/// Id of a detail-page item (one of the 7 [DetailKind] models), '' otherwise.
String detailItemId(Object o) => switch (o) {
      Meeting m => m.id,
      Activity a => a.id,
      Facility f => f.id,
      Priest p => p.id,
      Saint s => s.id,
      Milestone m => m.id,
      _ => '',
    };

/// The detail fields of a detail-page item ([ItemDetails.none] otherwise).
ItemDetails detailItemDetails(Object o) => switch (o) {
      Meeting m => m.details,
      Activity a => a.details,
      Facility f => f.details,
      Priest p => p.details,
      Saint s => s.details,
      Milestone m => m.details,
      _ => ItemDetails.none,
    };

/// Shown on its list page: visible.
bool detailItemListed(Object o) => switch (o) {
      Hideable h => h.visible,
      _ => false,
    };

/// Whether a public service [f] has any real content worth opening its own
/// detail page (PR 7.4). Empty or placeholder services stay listed on
/// `/public-services` while hiding `/public-services/<id>` until an admin fills
/// description, hours, phone, image, or detail/contact/link fields.
bool facilityHasDetailContent(Facility f) {
  final d = f.details;
  return f.descAr.trim().isNotEmpty ||
      f.descEn.trim().isNotEmpty ||
      f.hoursAr.trim().isNotEmpty ||
      f.hoursEn.trim().isNotEmpty ||
      f.phone.trim().isNotEmpty ||
      f.image != null ||
      d.detailsAr.trim().isNotEmpty ||
      d.detailsEn.trim().isNotEmpty ||
      d.extraFields.isNotEmpty ||
      d.gallery.isNotEmpty ||
      d.contactPhone.trim().isNotEmpty ||
      d.whatsapp.trim().isNotEmpty ||
      d.whatsappUrl.trim().isNotEmpty ||
      d.facebookUrl.trim().isNotEmpty ||
      d.youtubeUrl.trim().isNotEmpty ||
      d.instagramUrl.trim().isNotEmpty ||
      d.externalUrl.trim().isNotEmpty ||
      d.contactNoteAr.trim().isNotEmpty ||
      d.contactNoteEn.trim().isNotEmpty;
}

bool _hasCommonDetailOnlyFields(ItemDetails d) =>
    d.detailsAr.trim().isNotEmpty ||
    d.detailsEn.trim().isNotEmpty ||
    d.extraFields.isNotEmpty ||
    d.gallery.isNotEmpty ||
    d.contactNoteAr.trim().isNotEmpty ||
    d.contactNoteEn.trim().isNotEmpty ||
    d.youtubeUrl.trim().isNotEmpty ||
    d.instagramUrl.trim().isNotEmpty;

/// Whether [d] has detail-only content not already shown on list cards for
/// models without card-level contact/link fields (`Priest`, `Saint`,
/// `Milestone`). Model-agnostic so eager home widgets avoid pulling deferred
/// directory models into `main.dart.js`.
bool itemDetailsHasDetailOnlyContent(ItemDetails d) =>
    _hasCommonDetailOnlyFields(d) ||
    d.contactPhone.trim().isNotEmpty ||
    d.whatsapp.trim().isNotEmpty ||
    d.whatsappUrl.trim().isNotEmpty ||
    d.facebookUrl.trim().isNotEmpty ||
    d.externalUrl.trim().isNotEmpty;

/// Whether [o] has detail-only content not already shown on its directory list
/// card (ADR-190). Used to gate card-level `DetailsLink` and `DetailTapArea`
/// across all six directory collections (`meetings`, `activities`, `facilities`,
/// `priests`, `saints`, `milestones`) while keeping direct detail URLs and
/// truncated home-page saint teasers working.
bool itemHasDetailOnlyContent(Object o) {
  final d = detailItemDetails(o);
  if (_hasCommonDetailOnlyFields(d)) return true;
  return switch (o) {
    Meeting _ =>
      d.contactPhone.trim().isNotEmpty ||
      d.whatsapp.trim().isNotEmpty ||
      d.externalUrl.trim().isNotEmpty,
    Activity _ =>
      d.whatsapp.trim().isNotEmpty ||
      d.whatsappUrl.trim().isNotEmpty ||
      d.facebookUrl.trim().isNotEmpty,
    Facility _ =>
      d.whatsappUrl.trim().isNotEmpty ||
      d.facebookUrl.trim().isNotEmpty ||
      d.externalUrl.trim().isNotEmpty,
    Priest _ || Saint _ || Milestone _ => itemDetailsHasDetailOnlyContent(d),
    _ => false,
  };
}

/// Whether [o] has enough real content to render its own detail page.
bool detailItemHasContent(Object o) => switch (o) {
      Facility f => facilityHasDetailContent(f),
      _ => true,
    };

/// Whether [o]'s own detail page opens ([DetailState.available]) under [f].
/// Used by `ItemDetailPage` (related items) and the sitemap (ADR-038); the
/// route's own section switch is `FeatureSettings.routeEnabled`.
bool detailItemOpens(Object o, FeatureSettings f) =>
    detailStateFor(
      detailItemDetails(o),
      features: f,
      visible: detailItemListed(o),
      hasContent: detailItemHasContent(o),
      priestDeparted: o is Priest ? o.departed : null,
    ) ==
    DetailState.available;
