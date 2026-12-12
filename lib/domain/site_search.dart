// Pure-Dart client-side public site search & shared Arabic text normalization.
// Zero Flutter or Firebase imports so matching/normalization are unit-tested
// directly and shared with the admin list search without duplicating logic.

import 'cairo_time.dart';
import 'custom_content.dart';
import 'features.dart';
import 'item_detail.dart';
import 'models.dart';
import 'rules.dart';
import 'schedule.dart' show isSeasonAnnounced, isWithinValidityDates, scheduleTabForWeekday, scheduleTabQuerySlug;
import 'time_format.dart';

bool _isSearchWhitespace(int c) {
  if (c <= 0x20) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  if (c < 0xA0) return false;
  return c == 0x00A0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;
}

bool _isDiacriticOrTatweel(int c) =>
    c == 0x0640 || (c >= 0x064B && c <= 0x065F) || c == 0x0670;

int _unifyArabicLetter(int c) => switch (c) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627, // آ أ إ ٱ -> ا
      0x0624 => 0x0648, // ؤ -> و
      0x0626 => 0x064A, // ئ -> ي
      0x0629 => 0x0647, // ة -> ه
      0x0649 => 0x064A, // ى -> ي
      _ => c,
    };

int _normalizeSearchChar(int c) {
  if (c >= 0x0041 && c <= 0x005A) return c + 32; // ASCII A-Z -> a-z
  if (c >= 0x0660 && c <= 0x0669) return 0x0030 + (c - 0x0660); // Arabic-Indic digits -> ASCII
  if (c >= 0x06F0 && c <= 0x06F9) return 0x0030 + (c - 0x06F0); // Persian digits -> ASCII
  return _unifyArabicLetter(c);
}

bool _mayNeedUnicodeLower(int c) => c > 0x007F && (c < 0x0600 || c > 0x06FF);

/// Normalizes Arabic and Latin text for client-side search (shared by the
/// public site search and the admin list filter) in a single pass:
/// - converts Arabic-Indic / Persian digits to ASCII digits
/// - strips Arabic diacritics (tashkeel) and tatweel
/// - unifies Arabic Alef variants (`أ إ آ ٱ` -> `ا`), hamza carriers
///   (`ؤ` -> `و`, `ئ` -> `ي`), Teh Marbuta (`ة` -> `ه`), and Alef Maksura
///   (`ى` -> `ي`)
/// - lower-cases Latin characters and collapses whitespace.
String normalizeSearchText(String input) {
  if (input.isEmpty) return '';
  final buf = StringBuffer();
  final len = input.length;
  var pendingSpace = false;
  var hasWritten = false;
  var needsUnicodeLower = false;

  for (var i = 0; i < len; i++) {
    final c = input.codeUnitAt(i);
    if (_isSearchWhitespace(c)) {
      pendingSpace = pendingSpace || hasWritten;
      continue;
    }
    if (_isDiacriticOrTatweel(c)) continue;

    final out = _normalizeSearchChar(c);
    needsUnicodeLower = needsUnicodeLower || _mayNeedUnicodeLower(out);

    if (pendingSpace) {
      buf.writeCharCode(0x20);
      pendingSpace = false;
    }
    buf.writeCharCode(out);
    hasWritten = true;
  }

  final res = buf.toString();
  return needsUnicodeLower ? res.toLowerCase() : res;
}

/// Tokenizes [query] after [normalizeSearchText].
List<String> searchTokens(String query) {
  final q = normalizeSearchText(query);
  if (q.isEmpty) return const [];
  return q.split(' ').where((t) => t.isNotEmpty).toList();
}

/// True when every normalized [tokens] entry appears in [normalizedHaystack].
bool matchesSearchTokens(String normalizedHaystack, List<String> tokens) =>
    tokens.isNotEmpty && tokens.every(normalizedHaystack.contains);

/// Content categories shown in grouped search results.
enum SearchResultKind {
  liturgy,
  meeting,
  activity,
  facility,
  priest,
  saint,
  milestone,
  alert,
  customSection,
  customPage,
}

/// One matching public item with its destination in-app route.
class SearchResult {
  final SearchResultKind kind;
  final String id;
  final String titleAr;
  final String titleEn;
  final String subtitleAr;
  final String subtitleEn;
  final String route;
  final bool titleMatched;

  const SearchResult({
    required this.kind,
    required this.id,
    required this.titleAr,
    required this.titleEn,
    this.subtitleAr = '',
    this.subtitleEn = '',
    required this.route,
    this.titleMatched = false,
  });

  SearchResult _withTitleMatched(bool matched) => matched == titleMatched
      ? this
      : SearchResult(
          kind: kind,
          id: id,
          titleAr: titleAr,
          titleEn: titleEn,
          subtitleAr: subtitleAr,
          subtitleEn: subtitleEn,
          route: route,
          titleMatched: matched,
        );
}

/// Grouped search hits for one [SearchResultKind].
class SearchResultGroup {
  final SearchResultKind kind;
  final List<SearchResult> items;
  const SearchResultGroup({required this.kind, required this.items});
}

/// Underlying public collections watched by client-side site search.
enum SearchSource {
  liturgies,
  seasons,
  meetings,
  activities,
  facilities,
  priests,
  saints,
  milestones,
  alerts,
  categories,
  entries,
  pages,
}

/// Readiness phase of one collection stream.
enum SearchSourcePhase { loading, ready, error }

/// Readiness phases for all 12 public collections searched in memory.
class SearchSourceStates {
  final SearchSourcePhase liturgies;
  final SearchSourcePhase seasons;
  final SearchSourcePhase meetings;
  final SearchSourcePhase activities;
  final SearchSourcePhase facilities;
  final SearchSourcePhase priests;
  final SearchSourcePhase saints;
  final SearchSourcePhase milestones;
  final SearchSourcePhase alerts;
  final SearchSourcePhase categories;
  final SearchSourcePhase entries;
  final SearchSourcePhase pages;

  const SearchSourceStates({
    this.liturgies = SearchSourcePhase.ready,
    this.seasons = SearchSourcePhase.ready,
    this.meetings = SearchSourcePhase.ready,
    this.activities = SearchSourcePhase.ready,
    this.facilities = SearchSourcePhase.ready,
    this.priests = SearchSourcePhase.ready,
    this.saints = SearchSourcePhase.ready,
    this.milestones = SearchSourcePhase.ready,
    this.alerts = SearchSourcePhase.ready,
    this.categories = SearchSourcePhase.ready,
    this.entries = SearchSourcePhase.ready,
    this.pages = SearchSourcePhase.ready,
  });

  SearchSourcePhase phaseOf(SearchSource source) => switch (source) {
        SearchSource.liturgies => liturgies,
        SearchSource.seasons => seasons,
        SearchSource.meetings => meetings,
        SearchSource.activities => activities,
        SearchSource.facilities => facilities,
        SearchSource.priests => priests,
        SearchSource.saints => saints,
        SearchSource.milestones => milestones,
        SearchSource.alerts => alerts,
        SearchSource.categories => categories,
        SearchSource.entries => entries,
        SearchSource.pages => pages,
      };

  /// Sources whose governing section is currently enabled in [features].
  List<SearchSource> enabledSources(FeatureSettings features) => [
        if (features.enabled(Sections.schedule)) ...const [SearchSource.liturgies, SearchSource.seasons],
        if (features.enabled(Sections.meetings)) SearchSource.meetings,
        if (features.enabled(Sections.activities)) SearchSource.activities,
        if (features.enabled(Sections.services)) SearchSource.facilities,
        if (features.enabled(Sections.priests) || features.enabled(Sections.departedPriests)) SearchSource.priests,
        if (features.enabled(Sections.saints)) SearchSource.saints,
        if (features.enabled(Sections.milestones)) SearchSource.milestones,
        if (features.enabled(Sections.alerts)) SearchSource.alerts,
        if (features.enabled(Sections.customSections)) ...const [SearchSource.categories, SearchSource.entries],
        if (features.enabled(Sections.customPages)) SearchSource.pages,
      ];

  /// Enabled sources currently in [SearchSourcePhase.error].
  List<SearchSource> failedEnabledSources(FeatureSettings features) => [
        for (final source in enabledSources(features))
          if (phaseOf(source) == SearchSourcePhase.error) source,
      ];
}

/// Top-level presentation state of `/search`.
enum SearchViewKind { idle, loading, results, error, empty }

/// Resolved view state for `/search`, including progressive footer flags.
class SearchViewState {
  final SearchViewKind kind;
  final bool hasLoadingSources;
  final bool hasFailedSources;

  const SearchViewState({
    required this.kind,
    this.hasLoadingSources = false,
    this.hasFailedSources = false,
  });

  @override
  bool operator ==(Object other) =>
      other is SearchViewState &&
      other.kind == kind &&
      other.hasLoadingSources == hasLoadingSources &&
      other.hasFailedSources == hasFailedSources;

  @override
  int get hashCode => Object.hash(kind, hasLoadingSources, hasFailedSources);

  @override
  String toString() =>
      'SearchViewState(kind: $kind, hasLoadingSources: $hasLoadingSources, hasFailedSources: $hasFailedSources)';
}

/// Resolves the progressive search UI state from query presence, current hits,
/// enabled feature sections, and per-collection stream readiness.
SearchViewState resolveSearchViewState({
  required bool hasQuery,
  required List<SearchResultGroup> groups,
  required FeatureSettings features,
  required SearchSourceStates sources,
}) {
  if (!hasQuery) return const SearchViewState(kind: SearchViewKind.idle);

  var anyLoading = false;
  var anyError = false;
  for (final source in sources.enabledSources(features)) {
    switch (sources.phaseOf(source)) {
      case SearchSourcePhase.loading:
        anyLoading = true;
      case SearchSourcePhase.error:
        anyError = true;
      case SearchSourcePhase.ready:
        break;
    }
  }

  if (groups.isNotEmpty) {
    return SearchViewState(
      kind: SearchViewKind.results,
      hasLoadingSources: anyLoading,
      hasFailedSources: anyError,
    );
  }
  if (anyLoading) {
    return SearchViewState(
      kind: SearchViewKind.loading,
      hasLoadingSources: true,
      hasFailedSources: anyError,
    );
  }
  if (anyError) {
    return const SearchViewState(
      kind: SearchViewKind.error,
      hasFailedSources: true,
    );
  }
  return const SearchViewState(kind: SearchViewKind.empty);
}

/// Already-loaded client collections searched in memory with zero extra reads.
class SiteSearchInput {
  final FeatureSettings features;
  final DateTime? now;
  final List<Liturgy> liturgies;
  final List<Season> seasons;
  final List<Meeting> meetings;
  final List<Activity> activities;
  final List<Facility> facilities;
  final List<Priest> priests;
  final List<Saint> saints;
  final List<Milestone> milestones;
  final List<Alert> alerts;
  final List<CustomCategory> categories;
  final List<CategoryEntry> entries;
  final List<CustomPage> pages;

  const SiteSearchInput({
    this.features = FeatureSettings.defaults,
    this.now,
    this.liturgies = const [],
    this.seasons = const [],
    this.meetings = const [],
    this.activities = const [],
    this.facilities = const [],
    this.priests = const [],
    this.saints = const [],
    this.milestones = const [],
    this.alerts = const [],
    this.categories = const [],
    this.entries = const [],
    this.pages = const [],
  });
}

String _extraFieldsText(ItemDetails d) => [
      for (final f in d.extraFields) ...[f.titleAr, f.titleEn, f.valueAr, f.valueEn],
    ].join(' ');

String _programText(ProgramInfo p) =>
    '${p.speakerAr} ${p.speakerEn} ${p.topicAr} ${p.topicEn} ${p.choirAr} ${p.choirEn} ${p.attachmentLabelAr} ${p.attachmentLabelEn}';

String _joinParts(Iterable<String> parts) => parts.where((s) => s.trim().isNotEmpty).join(' • ');

String _liturgySearchRoute(Liturgy l) {
  if (l.seasonKey != null && l.seasonKey!.isNotEmpty) return '/mass-schedule?season=1';
  if (l.date != null) return '/mass-schedule';
  final tab = scheduleTabForWeekday(l.weekday);
  return tab == null ? '/mass-schedule' : '/mass-schedule?day=${scheduleTabQuerySlug(tab)}';
}

int _compareLiturgyChronologically(Liturgy a, Liturgy b) {
  final aDated = a.date != null;
  final bDated = b.date != null;
  if (aDated != bDated) return aDated ? 1 : -1;
  final dayCmp = aDated
      ? CairoTime.calendarDate(a.date!).compareTo(CairoTime.calendarDate(b.date!))
      : (a.weekday ?? 8).compareTo(b.weekday ?? 8);
  if (dayCmp != 0) return dayCmp;
  final timeCmp = (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0);
  return timeCmp != 0 ? timeCmp : a.order.compareTo(b.order);
}

/// Boundary state key for [SearchIndex] time-dependent visibility:
/// - Cairo calendar date (for one-off liturgy cutoffs, liturgy/meeting validity
///   windows, and `seasonEndedBeforeToday`)
/// - Announced season states (`isSeasonAnnounced` transitions at `announceFrom`
///   and `startsAt`)
/// - Scheduled custom page and category entry boundaries (`startsAt` / `endsAt`).
///
/// Allows `nowProvider.select(...)` to avoid 30 s index rebuild churn while
/// invalidating immediately when any visibility boundary is crossed.
String searchTimeBoundaryKey({
  required DateTime now,
  Iterable<Season> seasons = const [],
  Iterable<CustomPage> pages = const [],
  Iterable<CategoryEntry> entries = const [],
}) {
  final c = CairoTime.fromInstant(now);
  final buf = StringBuffer()
    ..write(c.year)
    ..write('-')
    ..write(c.month)
    ..write('-')
    ..write(c.day)
    ..write('|');
  for (final s in seasons) {
    if (s.key.isNotEmpty && s.active) {
      buf
        ..write(s.id)
        ..write(':')
        ..write(s.key)
        ..write(':')
        ..write(isSeasonAnnounced(s, now) ? '1' : '0')
        ..write(';');
    }
  }
  buf.write('|');
  buf.write(customScheduleStateKey(pages: pages, entries: entries, now: now));
  return buf.toString();
}

class _IndexedSearchEntry {
  final String normTitle;
  final String normBody;
  final SearchResult result;

  const _IndexedSearchEntry({
    required this.normTitle,
    required this.normBody,
    required this.result,
  });
}

class _IndexedSearchGroup {
  final SearchResultKind kind;
  final List<_IndexedSearchEntry> entries;

  const _IndexedSearchGroup({required this.kind, required this.entries});
}

_IndexedSearchEntry _buildEntry({
  required SearchResultKind kind,
  required String id,
  required String titleAr,
  required String titleEn,
  String subtitleAr = '',
  String subtitleEn = '',
  required Iterable<String> extraSearchParts,
  required String route,
}) {
  final normTitle = normalizeSearchText('$titleAr $titleEn');
  final normBody = normalizeSearchText([titleAr, titleEn, subtitleAr, subtitleEn, ...extraSearchParts].join(' '));
  return _IndexedSearchEntry(
    normTitle: normTitle,
    normBody: normBody,
    result: SearchResult(
      kind: kind,
      id: id,
      titleAr: titleAr,
      titleEn: titleEn,
      subtitleAr: subtitleAr,
      subtitleEn: subtitleEn,
      route: route,
    ),
  );
}

Set<String> _activeSeasonKeys(List<Season> seasons, DateTime? nowInstant) {
  final keys = <String>{};
  for (final s in seasons) {
    if (s.key.isEmpty) continue;
    final announced = nowInstant != null ? isSeasonAnnounced(s, nowInstant) : (s.active && s.announceUpcoming);
    if (announced) keys.add(s.key);
  }
  return keys;
}

bool _isBeforeToday(DateTime? date, DateTime? todayStart) {
  if (todayStart == null || date == null) return false;
  final cal = CairoTime.calendarDate(date);
  return CairoTime.at(cal.year, cal.month, cal.day).isBefore(todayStart);
}

bool _isLiturgyVisible(
  Liturgy l,
  Set<String> activeSeasonKeys,
  DateTime? todayStart,
  DateTime? cairoNow,
) {
  if (!l.visible) return false;
  final isSeasonal = l.seasonKey != null && l.seasonKey!.isNotEmpty;
  if (isSeasonal && !activeSeasonKeys.contains(l.seasonKey)) return false;
  if (_isBeforeToday(l.date, todayStart)) return false;
  if (!isSeasonal && l.date == null && cairoNow != null) {
    return isWithinValidityDates(l.validFrom, l.validUntil, cairoNow);
  }
  return true;
}

List<_IndexedSearchEntry> _indexLiturgies(SiteSearchInput input) {
  if (!input.features.enabled(Sections.schedule)) return const [];
  final activeSeasonKeys = _activeSeasonKeys(input.seasons, input.now);
  final cairoNow = input.now == null ? null : CairoTime.fromInstant(input.now!);
  final todayStart = cairoNow == null ? null : CairoTime.startOfDay(cairoNow);
  final visible = [
    for (final l in input.liturgies)
      if (_isLiturgyVisible(l, activeSeasonKeys, todayStart, cairoNow)) l,
  ]..sort(_compareLiturgyChronologically);
  final items = <_IndexedSearchEntry>[];
  for (final l in visible) {
    final dayAr = l.date != null
        ? formatDate(CairoTime.calendarDate(l.date!), arabic: true)
        : weekdayName(l.weekday, arabic: true);
    final dayEn = l.date != null
        ? formatDate(CairoTime.calendarDate(l.date!), arabic: false)
        : weekdayName(l.weekday, arabic: false);
    items.add(_buildEntry(
      kind: SearchResultKind.liturgy,
      id: l.id,
      titleAr: l.nameAr,
      titleEn: l.nameEn,
      subtitleAr: _joinParts([dayAr, formatRangeArabic(l.start, l.end), l.placeAr]),
      subtitleEn: _joinParts([dayEn, formatRangeLatin(l.start, l.end), l.placeEn]),
      extraSearchParts: [
        l.type,
        l.placeAr,
        l.placeEn,
        l.audienceAr,
        l.audienceEn,
        _programText(l.program),
        weekdayName(l.weekday, arabic: true),
        weekdayName(l.weekday, arabic: false),
      ],
      route: _liturgySearchRoute(l),
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexMeetings(SiteSearchInput input) {
  if (!input.features.enabled(Sections.meetings)) return const [];
  final cairoNow = input.now == null ? null : CairoTime.fromInstant(input.now!);
  final items = <_IndexedSearchEntry>[];
  for (final m in input.meetings) {
    if (!m.visible) continue;
    if (cairoNow != null && m.weekday != null && !isWithinValidityDates(m.validFrom, m.validUntil, cairoNow)) {
      continue;
    }
    items.add(_buildEntry(
      kind: SearchResultKind.meeting,
      id: m.id,
      titleAr: m.nameAr,
      titleEn: m.nameEn,
      subtitleAr: _joinParts([weekdayName(m.weekday, arabic: true), formatRangeArabic(m.start, m.end), m.hallAr]),
      subtitleEn: _joinParts([weekdayName(m.weekday, arabic: false), formatRangeLatin(m.start, m.end), m.hallEn]),
      extraSearchParts: [
        m.stage,
        m.hallAr,
        m.hallEn,
        m.notes,
        _programText(m.program),
        m.details.detailsAr,
        m.details.detailsEn,
        _extraFieldsText(m.details),
      ],
      route: m.details.detailsEnabled ? detailPathFor(DetailKind.meeting, m.id) : '/church-education',
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexActivities(SiteSearchInput input) {
  if (!input.features.enabled(Sections.activities)) return const [];
  final items = <_IndexedSearchEntry>[];
  for (final a in input.activities) {
    if (!a.visible) continue;
    items.add(_buildEntry(
      kind: SearchResultKind.activity,
      id: a.id,
      titleAr: a.titleAr,
      titleEn: a.titleEn,
      subtitleAr: a.scheduleAr.isNotEmpty ? a.scheduleAr : a.ageRange,
      subtitleEn: a.scheduleEn.isNotEmpty ? a.scheduleEn : a.ageRange,
      extraSearchParts: [
        a.descAr,
        a.descEn,
        a.ageRange,
        a.category,
        a.details.detailsAr,
        a.details.detailsEn,
        _extraFieldsText(a.details),
      ],
      route: a.details.detailsEnabled ? detailPathFor(DetailKind.activity, a.id) : '/church-activities',
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexFacilities(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.services)) return const [];
  final items = <_IndexedSearchEntry>[];
  for (final fac in input.facilities) {
    if (!fac.visible) continue;
    items.add(_buildEntry(
      kind: SearchResultKind.facility,
      id: fac.id,
      titleAr: fac.nameAr,
      titleEn: fac.nameEn,
      subtitleAr: fac.hoursAr.isNotEmpty ? fac.hoursAr : fac.descAr,
      subtitleEn: fac.hoursEn.isNotEmpty ? fac.hoursEn : fac.descEn,
      extraSearchParts: [
        fac.descAr,
        fac.descEn,
        fac.hoursAr,
        fac.hoursEn,
        fac.type,
        fac.phone,
        fac.details.detailsAr,
        fac.details.detailsEn,
        _extraFieldsText(fac.details),
      ],
      route: detailItemOpens(fac, f) ? detailPathFor(DetailKind.facility, fac.id) : '/public-services',
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexPriests(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.priests) && !f.enabled(Sections.departedPriests)) return const [];
  final items = <_IndexedSearchEntry>[];
  for (final p in input.priests) {
    if (!p.visible) continue;
    final allowed = p.departed ? f.enabled(Sections.departedPriests) : f.enabled(Sections.priests);
    if (!allowed) continue;
    final rankAr = p.rank == 'hegumen' ? 'القمص' : 'القس';
    final rankEn = p.rank == 'hegumen' ? 'Hegumen' : 'Priest';
    items.add(_buildEntry(
      kind: SearchResultKind.priest,
      id: p.id,
      titleAr: p.name,
      titleEn: p.nameEn,
      subtitleAr: p.departed ? '$rankAr • متنيح' : rankAr,
      subtitleEn: p.departed ? '$rankEn • Departed' : rankEn,
      extraSearchParts: [
        p.rank,
        p.status,
        p.bioAr,
        p.bioEn,
        p.details.detailsAr,
        p.details.detailsEn,
        _extraFieldsText(p.details),
      ],
      route: p.details.detailsEnabled ? detailPathFor(DetailKind.priest, p.id) : '/about',
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexSaints(SiteSearchInput input) {
  if (!input.features.enabled(Sections.saints)) return const [];
  final items = <_IndexedSearchEntry>[];
  for (final s in input.saints) {
    if (!s.visible) continue;
    items.add(_buildEntry(
      kind: SearchResultKind.saint,
      id: s.id,
      titleAr: s.nameAr,
      titleEn: s.nameEn,
      subtitleAr: s.feastCopticAr.isNotEmpty ? s.feastCopticAr : s.feastGregorianAr,
      subtitleEn: s.feastCopticEn.isNotEmpty ? s.feastCopticEn : s.feastGregorian,
      extraSearchParts: [
        s.bioAr,
        s.bioEn,
        s.feastCopticAr,
        s.feastCopticEn,
        s.feastGregorianAr,
        s.feastGregorian,
        s.details.detailsAr,
        s.details.detailsEn,
        _extraFieldsText(s.details),
      ],
      route: s.details.detailsEnabled ? detailPathFor(DetailKind.saint, s.id) : '/about',
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexMilestones(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.milestones)) return const [];
  final items = <_IndexedSearchEntry>[];
  final fallbackRoute = f.showAboutMilestones && f.routeEnabled('/about') ? '/about' : '/';
  for (final m in input.milestones) {
    if (!m.visible) continue;
    final yearStr = m.year != null ? '${m.year}' : '';
    items.add(_buildEntry(
      kind: SearchResultKind.milestone,
      id: m.id,
      titleAr: m.titleAr,
      titleEn: m.titleEn,
      subtitleAr: yearStr.isNotEmpty ? toArabicDigits(yearStr) : '',
      subtitleEn: yearStr,
      extraSearchParts: [
        m.descAr,
        m.descEn,
        yearStr,
        m.details.detailsAr,
        m.details.detailsEn,
        _extraFieldsText(m.details),
      ],
      route: m.details.detailsEnabled ? detailPathFor(DetailKind.milestone, m.id) : fallbackRoute,
    ));
  }
  return items;
}

String _alertRoute(String? rawLink, FeatureSettings features) {
  final link = rawLink?.trim() ?? '';
  if (!link.startsWith('/') || link.startsWith('//')) return '/';
  final path = Uri.tryParse(link)?.path ?? link;
  return features.routeEnabled(path) ? link : '/';
}

List<_IndexedSearchEntry> _indexAlerts(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.alerts)) return const [];
  final visible = input.alerts.where((a) => a.visible);
  final active = input.now != null ? visibleAlerts(visible, input.now!) : visible.where((a) => a.active);
  return [
    for (final a in active)
      _buildEntry(
        kind: SearchResultKind.alert,
        id: a.id,
        titleAr: a.titleAr,
        titleEn: a.titleEn,
        subtitleAr: a.bodyAr,
        subtitleEn: a.bodyEn,
        extraSearchParts: const [],
        route: _alertRoute(a.link, f),
      ),
  ];
}

List<_IndexedSearchEntry> _indexCategoryEntries(CustomCategory category, CustomContentIndex customIndex) => [
      for (final e in customIndex.entriesFor(category.id))
        _buildEntry(
          kind: SearchResultKind.customSection,
          id: 'entry-${e.id}',
          titleAr: e.titleAr,
          titleEn: e.titleEn,
          subtitleAr: category.nameAr,
          subtitleEn: category.nameEn.isNotEmpty ? category.nameEn : category.nameAr,
          extraSearchParts: [
            e.descAr,
            e.descEn,
            e.contactPhone,
            e.externalLabelAr,
            e.externalLabelEn,
            category.nameAr,
            category.nameEn,
          ],
          route: category.path,
        ),
    ];

List<_IndexedSearchEntry> _indexCustomSections(CustomContentIndex customIndex) {
  final items = <_IndexedSearchEntry>[];
  for (final c in customIndex.nonEmptyCategories) {
    items.add(_buildEntry(
      kind: SearchResultKind.customSection,
      id: 'cat-${c.id}',
      titleAr: c.nameAr,
      titleEn: c.nameEn,
      subtitleAr: c.introAr,
      subtitleEn: c.introEn,
      extraSearchParts: const [],
      route: c.path,
    ));
    items.addAll(_indexCategoryEntries(c, customIndex));
  }
  return items;
}

List<String> _collectVisibleBlockTexts(
  CustomPage page,
  FeatureSettings features,
  CustomContentIndex customIndex,
) {
  final texts = <String>[];
  for (final b in page.blocks) {
    final visible = !b.isEmpty &&
        isPageBlockVisible(
          b,
          features: features,
          pageSlugs: customIndex.publicPageSlugs,
          categorySlugs: customIndex.publicCategorySlugs,
        );
    if (!visible) continue;
    texts.add(b.textAr.replaceAll(PageBlock.listSeparator, ' '));
    texts.add(b.textEn.replaceAll(PageBlock.listSeparator, ' '));
    if (b.account.isNotEmpty) texts.add(b.account);
    if (b.instapay.isNotEmpty) texts.add(b.instapay);
    if (b.wallet.isNotEmpty) texts.add(b.wallet);
  }
  return texts;
}

List<_IndexedSearchEntry> _indexCustomPages(CustomContentIndex customIndex, FeatureSettings features) => [
      for (final p in customIndex.pages)
        _buildEntry(
          kind: SearchResultKind.customPage,
          id: p.id,
          titleAr: p.titleAr,
          titleEn: p.titleEn,
          subtitleAr: p.subtitleAr,
          subtitleEn: p.subtitleEn,
          extraSearchParts: _collectVisibleBlockTexts(p, features, customIndex),
          route: p.path,
        ),
    ];

void _addCustomGroups(
  SiteSearchInput input,
  void Function(SearchResultKind kind, List<_IndexedSearchEntry> entries) addGroup,
) {
  final f = input.features;
  final customSectionsOn = f.enabled(Sections.customSections);
  final customPagesOn = f.enabled(Sections.customPages);
  if (!customSectionsOn && !customPagesOn) return;
  final customIndex = CustomContentIndex.build(
    categories: customSectionsOn ? input.categories : const [],
    entries: customSectionsOn ? input.entries : const [],
    pages: customPagesOn ? input.pages : const [],
    now: input.now,
  );
  if (customSectionsOn) addGroup(SearchResultKind.customSection, _indexCustomSections(customIndex));
  if (customPagesOn) addGroup(SearchResultKind.customPage, _indexCustomPages(customIndex, f));
}

/// Immutable pre-normalized search index built once per [SiteSearchInput]
/// snapshot so repeated [query] calls run in $O(N)$ substring checks without
/// re-normalizing the corpus or re-sorting custom content.
class SearchIndex {
  final List<_IndexedSearchGroup> _groups;

  const SearchIndex._(this._groups);

  /// An empty search index.
  const SearchIndex.empty() : _groups = const [];

  /// Total number of indexed searchable entries across all groups.
  int get entryCount {
    var count = 0;
    for (final g in _groups) {
      count += g.entries.length;
    }
    return count;
  }

  /// Alias for [entryCount] kept for compatibility with [SiteSearchIndex].
  int get itemCount => entryCount;

  /// Builds an immutable [SearchIndex] from [input], pre-filtering visible
  /// items using domain predicates and pre-normalizing titles and bodies.
  factory SearchIndex(SiteSearchInput input) {
    final groups = <_IndexedSearchGroup>[];
    void addGroup(SearchResultKind kind, List<_IndexedSearchEntry> entries) {
      if (entries.isNotEmpty) {
        groups.add(_IndexedSearchGroup(
          kind: kind,
          entries: List<_IndexedSearchEntry>.unmodifiable(entries),
        ));
      }
    }

    addGroup(SearchResultKind.liturgy, _indexLiturgies(input));
    addGroup(SearchResultKind.meeting, _indexMeetings(input));
    addGroup(SearchResultKind.activity, _indexActivities(input));
    addGroup(SearchResultKind.facility, _indexFacilities(input));
    addGroup(SearchResultKind.priest, _indexPriests(input));
    addGroup(SearchResultKind.saint, _indexSaints(input));
    addGroup(SearchResultKind.milestone, _indexMilestones(input));
    addGroup(SearchResultKind.alert, _indexAlerts(input));
    _addCustomGroups(input, addGroup);

    return SearchIndex._(List<_IndexedSearchGroup>.unmodifiable(groups));
  }

  /// Compatibility factory alias for [SiteSearchIndex.build].
  factory SearchIndex.build(SiteSearchInput input) => SearchIndex(input);

  /// Queries the pre-normalized index in $O(N)$ and returns non-empty groups
  /// ordered by section type, with title matches ordered before body matches.
  List<SearchResultGroup> query(String query) {
    final tokens = searchTokens(query);
    if (tokens.isEmpty) return const [];

    final groups = <SearchResultGroup>[];
    for (final group in _groups) {
      final titleHits = <SearchResult>[];
      final bodyHits = <SearchResult>[];
      for (final entry in group.entries) {
        if (!matchesSearchTokens(entry.normBody, tokens)) continue;
        if (matchesSearchTokens(entry.normTitle, tokens)) {
          titleHits.add(entry.result._withTitleMatched(true));
        } else {
          bodyHits.add(entry.result);
        }
      }
      if (titleHits.isNotEmpty || bodyHits.isNotEmpty) {
        groups.add(SearchResultGroup(
          kind: group.kind,
          items: titleHits.isEmpty
              ? bodyHits
              : bodyHits.isEmpty
                  ? titleHits
                  : [...titleHits, ...bodyHits],
        ));
      }
    }
    return groups;
  }

  /// Compatibility alias for [query].
  List<SearchResultGroup> search(String query) => this.query(query);
}

/// Alias for [SearchIndex] kept for compatibility with `SiteSearchIndex` callers.
typedef SiteSearchIndex = SearchIndex;

/// Searches already-loaded public collections in memory and returns non-empty
/// groups ordered by section type, honoring [SiteSearchInput.features] toggles.
List<SearchResultGroup> searchSite(String query, SiteSearchInput input) {
  if (searchTokens(query).isEmpty) return const [];
  return SearchIndex(input).query(query);
}
