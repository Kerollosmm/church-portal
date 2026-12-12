// Pure-Dart client-side public site search & shared Arabic text normalization.
// Zero Flutter or Firebase imports so matching/normalization are unit-tested
// directly and shared with the admin list search without duplicating logic.

import 'cairo_time.dart';
import 'custom_content.dart';
import 'features.dart';
import 'item_detail.dart';
import 'models.dart';
import 'rules.dart';
import 'schedule.dart' show ScheduleTab, isSeasonAnnounced, isWithinValidityDates, scheduleTabForWeekday;
import 'time_format.dart';

final RegExp _arabicDiacriticsAndTatweel = RegExp(r'[\u0640\u064B-\u065F\u0670]');
final RegExp _collapseWhitespace = RegExp(r'\s+');

/// Normalizes Arabic and Latin text for client-side search (shared by the
/// public site search and the admin list filter):
/// - converts Arabic-Indic / Persian digits to ASCII digits via [normalizeDigits]
/// - strips Arabic diacritics (tashkeel) and tatweel
/// - unifies Arabic Alef variants (`أ إ آ ٱ` -> `ا`), Teh Marbuta (`ة` -> `ه`),
///   and Alef Maksura (`ى` -> `ي`)
/// - lower-cases Latin characters and collapses whitespace.
String normalizeSearchText(String input) {
  if (input.isEmpty) return '';
  final digits = normalizeDigits(input);
  final stripped = digits.replaceAll(_arabicDiacriticsAndTatweel, '');
  final buf = StringBuffer();
  for (final rune in stripped.runes) {
    switch (rune) {
      case 0x0622: // آ
      case 0x0623: // أ
      case 0x0625: // إ
      case 0x0671: // ٱ
        buf.writeCharCode(0x0627); // ا
      case 0x0629: // ة
        buf.writeCharCode(0x0647); // ه
      case 0x0649: // ى
        buf.writeCharCode(0x064A); // ي
      default:
        buf.writeCharCode(rune);
    }
  }
  return buf.toString().toLowerCase().replaceAll(_collapseWhitespace, ' ').trim();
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
  churchInfo,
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
  final String matchSnippetAr;
  final String matchSnippetEn;

  const SearchResult({
    required this.kind,
    required this.id,
    required this.titleAr,
    required this.titleEn,
    this.subtitleAr = '',
    this.subtitleEn = '',
    required this.route,
    this.titleMatched = false,
    this.matchSnippetAr = '',
    this.matchSnippetEn = '',
  });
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
  settings,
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
  final SearchSourcePhase settings;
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
    this.settings = SearchSourcePhase.ready,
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
        SearchSource.settings => settings,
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
        if (features.enabled(Sections.contactInfo) || features.enabled(Sections.history)) SearchSource.settings,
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
  final ChurchSettings? settings;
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
    this.settings,
    this.categories = const [],
    this.entries = const [],
    this.pages = const [],
  });
}

class _DeepField {
  final String labelAr;
  final String labelEn;
  final String textAr;
  final String textEn;

  const _DeepField({
    required this.labelAr,
    required this.labelEn,
    this.textAr = '',
    this.textEn = '',
  });
}

class _IndexedDeepField {
  final _DeepField field;
  final String normText;

  const _IndexedDeepField({required this.field, required this.normText});
}

String _extraFieldsText(ItemDetails d) => [
      for (final f in d.extraFields) ...[f.titleAr, f.titleEn, f.valueAr, f.valueEn],
    ].join(' ');

String _programText(ProgramInfo p) =>
    '${p.speakerAr} ${p.speakerEn} ${p.topicAr} ${p.topicEn} ${p.choirAr} ${p.choirEn} ${p.attachmentLabelAr} ${p.attachmentLabelEn}';

List<_DeepField> _detailsDeepFields(ItemDetails d) => [
      if (d.detailsAr.trim().isNotEmpty || d.detailsEn.trim().isNotEmpty)
        _DeepField(labelAr: 'التفاصيل', labelEn: 'details', textAr: d.detailsAr, textEn: d.detailsEn),
      for (final f in d.extraFields)
        _DeepField(
          labelAr: f.titleAr.trim().isNotEmpty ? f.titleAr.trim() : 'التفاصيل',
          labelEn: f.titleEn.trim().isNotEmpty ? f.titleEn.trim() : 'details',
          textAr: f.valueAr,
          textEn: f.valueEn,
        ),
    ];

List<_DeepField> _programDeepFields(ProgramInfo p) => [
      if (p.speakerAr.trim().isNotEmpty || p.speakerEn.trim().isNotEmpty)
        _DeepField(labelAr: 'المتحدث', labelEn: 'speaker', textAr: p.speakerAr, textEn: p.speakerEn),
      if (p.topicAr.trim().isNotEmpty || p.topicEn.trim().isNotEmpty)
        _DeepField(labelAr: 'الموضوع', labelEn: 'topic', textAr: p.topicAr, textEn: p.topicEn),
      if (p.choirAr.trim().isNotEmpty || p.choirEn.trim().isNotEmpty)
        _DeepField(labelAr: 'الكورال', labelEn: 'choir', textAr: p.choirAr, textEn: p.choirEn),
    ];

String _joinParts(Iterable<String> parts) => parts.where((s) => s.trim().isNotEmpty).join(' • ');

String _highlightRoute(String path, String id) => '$path?highlight=${Uri.encodeQueryComponent(id)}';

String _liturgyRoute(Liturgy l) {
  final highlight = Uri.encodeQueryComponent(l.id);
  if (l.seasonKey != null && l.seasonKey!.isNotEmpty) {
    final season = Uri.encodeQueryComponent(l.seasonKey!);
    return '/mass-schedule?season=$season&highlight=$highlight';
  }
  final weekday = l.date != null ? CairoTime.calendarDate(l.date!).weekday : l.weekday;
  final isSpecialDated = l.date != null && l.type != 'vespers' && l.type != 'praise';
  final tab = isSpecialDated ? ScheduleTab.all.name : scheduleTabForWeekday(weekday);
  return '/mass-schedule?tab=$tab&highlight=$highlight';
}

String _excerptFor(String raw, List<String> tokens) {
  final clean = raw.replaceAll(_collapseWhitespace, ' ').trim();
  if (clean.isEmpty || clean.length <= 56) return clean;
  final lower = clean.toLowerCase();
  var idx = -1;
  for (final t in tokens) {
    idx = lower.indexOf(t);
    if (idx >= 0) break;
  }
  final start = idx > 16 ? idx - 12 : 0;
  final end = (start + 56).clamp(0, clean.length);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < clean.length ? '…' : '';
  return '$prefix${clean.substring(start, end).trim()}$suffix';
}

(String, String) _buildMatchSnippet(List<_IndexedDeepField> fields, List<String> tokens) {
  _DeepField? best;
  for (final entry in fields) {
    if (entry.normText.isEmpty) continue;
    if (matchesSearchTokens(entry.normText, tokens)) {
      best = entry.field;
      break;
    }
    if (best == null && tokens.any(entry.normText.contains)) best = entry.field;
  }
  if (best == null) return const ('', '');
  final rawAr = best.textAr.trim().isNotEmpty ? best.textAr : best.textEn;
  final rawEn = best.textEn.trim().isNotEmpty ? best.textEn : best.textAr;
  final exAr = _excerptFor(rawAr, tokens);
  final exEn = _excerptFor(rawEn, tokens);
  final ar = exAr.isEmpty ? 'تطابق في ${best.labelAr}' : 'تطابق في ${best.labelAr}: $exAr';
  final en = exEn.isEmpty ? 'Matched in ${best.labelEn}' : 'Matched in ${best.labelEn}: $exEn';
  return (ar, en);
}

List<SearchResult> _orderByTitleMatch(List<SearchResult> list) {
  if (list.length <= 1) return list;
  return [
    for (final r in list)
      if (r.titleMatched) r,
    for (final r in list)
      if (!r.titleMatched) r,
  ];
}

/// One pre-normalized public item ready for fast token matching.
class _IndexedSearchEntry {
  final SearchResult result;
  final String normTitle;
  final String normVisible;
  final String normBody;
  final List<_IndexedDeepField> deepFields;

  const _IndexedSearchEntry({
    required this.result,
    required this.normTitle,
    required this.normVisible,
    required this.normBody,
    this.deepFields = const [],
  });

  SearchResult withMatch({required bool titleMatched, required (String, String) snippet}) =>
      titleMatched == result.titleMatched &&
              snippet.$1 == result.matchSnippetAr &&
              snippet.$2 == result.matchSnippetEn
          ? result
          : SearchResult(
              kind: result.kind,
              id: result.id,
              titleAr: result.titleAr,
              titleEn: result.titleEn,
              subtitleAr: result.subtitleAr,
              subtitleEn: result.subtitleEn,
              route: result.route,
              titleMatched: titleMatched,
              matchSnippetAr: snippet.$1,
              matchSnippetEn: snippet.$2,
            );
}

_IndexedSearchEntry _indexEntry(
  SearchResult result, [
  Iterable<String> extraSearchParts = const [],
  List<_DeepField> deepFields = const [],
]) =>
    _IndexedSearchEntry(
      result: result,
      normTitle: normalizeSearchText('${result.titleAr} ${result.titleEn}'),
      normVisible: normalizeSearchText('${result.titleAr} ${result.titleEn} ${result.subtitleAr} ${result.subtitleEn}'),
      normBody: normalizeSearchText([
        result.titleAr,
        result.titleEn,
        result.subtitleAr,
        result.subtitleEn,
        ...extraSearchParts,
        for (final f in deepFields) ...[f.textAr, f.textEn],
      ].join(' ')),
      deepFields: [
        for (final f in deepFields)
          _IndexedDeepField(field: f, normText: normalizeSearchText('${f.textAr} ${f.textEn}')),
      ],
    );

/// Pre-normalized in-memory site search index.
///
/// Built once per collection / date update so repeated keystrokes only run
/// substring token matching against cached normalized text.
class SiteSearchIndex {
  final Map<SearchResultKind, List<_IndexedSearchEntry>> _groups;

  const SiteSearchIndex._(this._groups);

  /// Number of indexed public items across all enabled sections.
  int get itemCount => _groups.values.fold(0, (sum, list) => sum + list.length);

  /// Builds a pre-normalized search index from [input], honoring feature
  /// toggles, validity windows, and scheduled custom content visibility.
  factory SiteSearchIndex.build(SiteSearchInput input) {
    final f = input.features;
    final groups = <SearchResultKind, List<_IndexedSearchEntry>>{};
    void put(SearchResultKind kind, List<_IndexedSearchEntry> entries) {
      if (entries.isNotEmpty) groups[kind] = entries;
    }

    if (f.enabled(Sections.schedule)) put(SearchResultKind.liturgy, _indexLiturgies(input));
    if (f.enabled(Sections.meetings)) put(SearchResultKind.meeting, _indexMeetings(input));
    if (f.enabled(Sections.activities)) put(SearchResultKind.activity, _indexActivities(input));
    if (f.enabled(Sections.services)) put(SearchResultKind.facility, _indexFacilities(input));
    if (f.enabled(Sections.priests) || f.enabled(Sections.departedPriests)) {
      put(SearchResultKind.priest, _indexPriests(input));
    }
    if (f.enabled(Sections.saints)) put(SearchResultKind.saint, _indexSaints(input));
    if (f.enabled(Sections.milestones)) put(SearchResultKind.milestone, _indexMilestones(input));
    if (f.enabled(Sections.contactInfo) || f.enabled(Sections.history)) {
      put(SearchResultKind.churchInfo, _indexChurchInfo(input));
    }

    final pubPages =
        f.enabled(Sections.customPages) ? publicPages(input.pages, now: input.now) : const <CustomPage>[];
    final pubCats = f.enabled(Sections.customSections)
        ? publicNonEmptyCategories(input.categories, input.entries, pubPages, now: input.now)
        : const <CustomCategory>[];

    if (f.enabled(Sections.customSections)) {
      put(SearchResultKind.customSection, _indexCustomSections(input, pubCats));
    }
    if (f.enabled(Sections.customPages)) {
      put(SearchResultKind.customPage, _indexCustomPages(f, pubPages, pubCats));
    }

    return SiteSearchIndex._(groups);
  }

  /// Searches this pre-normalized index for [query], returning non-empty
  /// groups ordered by section type with title matches ranked first.
  List<SearchResultGroup> search(String query) {
    final tokens = searchTokens(query);
    if (tokens.isEmpty) return const [];
    final groups = <SearchResultGroup>[];
    for (final entry in _groups.entries) {
      final hits = <SearchResult>[];
      for (final item in entry.value) {
        if (!matchesSearchTokens(item.normBody, tokens)) continue;
        final visibleMatched = matchesSearchTokens(item.normVisible, tokens);
        final snippet = visibleMatched ? const ('', '') : _buildMatchSnippet(item.deepFields, tokens);
        hits.add(item.withMatch(
          titleMatched: matchesSearchTokens(item.normTitle, tokens),
          snippet: snippet,
        ));
      }
      if (hits.isNotEmpty) {
        groups.add(SearchResultGroup(kind: entry.key, items: _orderByTitleMatch(hits)));
      }
    }
    return groups;
  }
}

bool _isSearchableLiturgy(Liturgy l, Set<String> activeSeasonKeys, DateTime? cairoNow, DateTime? todayStart) {
  if (!l.visible) return false;
  final isSeasonal = l.seasonKey != null && l.seasonKey!.isNotEmpty;
  if (isSeasonal && !activeSeasonKeys.contains(l.seasonKey)) return false;
  if (todayStart != null && l.date != null) {
    final cal = CairoTime.calendarDate(l.date!);
    if (CairoTime.at(cal.year, cal.month, cal.day).isBefore(todayStart)) return false;
  }
  if (!isSeasonal && l.date == null && cairoNow != null) {
    return isWithinValidityDates(l.validFrom, l.validUntil, cairoNow);
  }
  return true;
}

List<_IndexedSearchEntry> _indexLiturgies(SiteSearchInput input) {
  final nowInstant = input.now;
  final cairoNow = nowInstant == null ? null : CairoTime.fromInstant(nowInstant);
  final todayStart = cairoNow == null ? null : CairoTime.startOfDay(cairoNow);
  final activeSeasonKeys = {
    for (final s in input.seasons)
      if (s.key.isNotEmpty &&
          (nowInstant != null ? isSeasonAnnounced(s, nowInstant) : (s.active && s.announceUpcoming)))
        s.key,
  };
  final entries = <_IndexedSearchEntry>[];
  for (final l in input.liturgies) {
    if (!_isSearchableLiturgy(l, activeSeasonKeys, cairoNow, todayStart)) continue;
    final dayAr = l.date != null
        ? formatDate(CairoTime.calendarDate(l.date!), arabic: true)
        : weekdayName(l.weekday, arabic: true);
    final dayEn = l.date != null
        ? formatDate(CairoTime.calendarDate(l.date!), arabic: false)
        : weekdayName(l.weekday, arabic: false);
    entries.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.liturgy,
        id: l.id,
        titleAr: l.nameAr,
        titleEn: l.nameEn,
        subtitleAr: _joinParts([dayAr, formatRangeArabic(l.start, l.end), l.placeAr]),
        subtitleEn: _joinParts([dayEn, formatRangeLatin(l.start, l.end), l.placeEn]),
        route: _liturgyRoute(l),
      ),
      [
        l.type,
        l.placeAr,
        l.placeEn,
        l.audienceAr,
        l.audienceEn,
        _programText(l.program),
        weekdayName(l.weekday, arabic: true),
        weekdayName(l.weekday, arabic: false),
      ],
      [
        if (l.audienceAr.trim().isNotEmpty || l.audienceEn.trim().isNotEmpty)
          _DeepField(labelAr: 'الفئة', labelEn: 'audience', textAr: l.audienceAr, textEn: l.audienceEn),
        ..._programDeepFields(l.program),
      ],
    ));
  }
  return entries;
}

List<_IndexedSearchEntry> _indexMeetings(SiteSearchInput input) {
  final cairoNow = input.now == null ? null : CairoTime.fromInstant(input.now!);
  final entries = <_IndexedSearchEntry>[];
  for (final m in input.meetings) {
    if (!m.visible) continue;
    if (cairoNow != null && m.weekday != null && !isWithinValidityDates(m.validFrom, m.validUntil, cairoNow)) {
      continue;
    }
    entries.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.meeting,
        id: m.id,
        titleAr: m.nameAr,
        titleEn: m.nameEn,
        subtitleAr: _joinParts([weekdayName(m.weekday, arabic: true), formatRangeArabic(m.start, m.end), m.hallAr]),
        subtitleEn: _joinParts([weekdayName(m.weekday, arabic: false), formatRangeLatin(m.start, m.end), m.hallEn]),
        route: m.details.detailsEnabled ? detailPathFor(DetailKind.meeting, m.id) : _highlightRoute('/church-education', m.id),
      ),
      [
        m.stage,
        m.hallAr,
        m.hallEn,
        m.notes,
        _programText(m.program),
        m.details.detailsAr,
        m.details.detailsEn,
        _extraFieldsText(m.details),
      ],
      [
        if (m.notes.trim().isNotEmpty) _DeepField(labelAr: 'الملاحظات', labelEn: 'notes', textAr: m.notes, textEn: m.notes),
        ..._programDeepFields(m.program),
        ..._detailsDeepFields(m.details),
      ],
    ));
  }
  return entries;
}

List<_IndexedSearchEntry> _indexActivities(SiteSearchInput input) => [
      for (final a in input.activities)
        if (a.visible)
          _indexEntry(
            SearchResult(
              kind: SearchResultKind.activity,
              id: a.id,
              titleAr: a.titleAr,
              titleEn: a.titleEn,
              subtitleAr: a.scheduleAr.isNotEmpty ? a.scheduleAr : a.ageRange,
              subtitleEn: a.scheduleEn.isNotEmpty ? a.scheduleEn : a.ageRange,
              route: a.details.detailsEnabled
                  ? detailPathFor(DetailKind.activity, a.id)
                  : _highlightRoute('/church-activities', a.id),
            ),
            [
              a.descAr,
              a.descEn,
              a.ageRange,
              a.category,
              a.details.detailsAr,
              a.details.detailsEn,
              _extraFieldsText(a.details),
            ],
            [
              if (a.descAr.trim().isNotEmpty || a.descEn.trim().isNotEmpty)
                _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: a.descAr, textEn: a.descEn),
              ..._detailsDeepFields(a.details),
            ],
          ),
    ];

List<_IndexedSearchEntry> _indexFacilities(SiteSearchInput input) {
  final f = input.features;
  return [
    for (final fac in input.facilities)
      if (fac.visible)
        _indexEntry(
          SearchResult(
            kind: SearchResultKind.facility,
            id: fac.id,
            titleAr: fac.nameAr,
            titleEn: fac.nameEn,
            subtitleAr: fac.hoursAr.isNotEmpty ? fac.hoursAr : fac.descAr,
            subtitleEn: fac.hoursEn.isNotEmpty ? fac.hoursEn : fac.descEn,
            route: detailItemOpens(fac, f)
                ? detailPathFor(DetailKind.facility, fac.id)
                : _highlightRoute('/public-services', fac.id),
          ),
          [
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
          [
            if (fac.phone.trim().isNotEmpty)
              _DeepField(labelAr: 'الهاتف', labelEn: 'phone', textAr: fac.phone, textEn: fac.phone),
            if (fac.descAr.trim().isNotEmpty || fac.descEn.trim().isNotEmpty)
              _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: fac.descAr, textEn: fac.descEn),
            ..._detailsDeepFields(fac.details),
          ],
        ),
  ];
}

List<_IndexedSearchEntry> _indexPriests(SiteSearchInput input) {
  final f = input.features;
  final entries = <_IndexedSearchEntry>[];
  for (final p in input.priests) {
    if (!p.visible) continue;
    final allowed = p.departed ? f.enabled(Sections.departedPriests) : f.enabled(Sections.priests);
    if (!allowed) continue;
    final rankAr = p.rank == 'hegumen' ? 'القمص' : 'القس';
    final rankEn = p.rank == 'hegumen' ? 'Hegumen' : 'Priest';
    entries.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.priest,
        id: p.id,
        titleAr: p.name,
        titleEn: p.nameEn,
        subtitleAr: p.departed ? '$rankAr • متنيح' : rankAr,
        subtitleEn: p.departed ? '$rankEn • Departed' : rankEn,
        route: p.details.detailsEnabled ? detailPathFor(DetailKind.priest, p.id) : _highlightRoute('/about', p.id),
      ),
      [
        p.rank,
        p.status,
        p.bioAr,
        p.bioEn,
        p.details.detailsAr,
        p.details.detailsEn,
        _extraFieldsText(p.details),
      ],
      [
        if (p.bioAr.trim().isNotEmpty || p.bioEn.trim().isNotEmpty)
          _DeepField(labelAr: 'السيرة', labelEn: 'biography', textAr: p.bioAr, textEn: p.bioEn),
        ..._detailsDeepFields(p.details),
      ],
    ));
  }
  return entries;
}

List<_IndexedSearchEntry> _indexSaints(SiteSearchInput input) => [
      for (final s in input.saints)
        if (s.visible)
          _indexEntry(
            SearchResult(
              kind: SearchResultKind.saint,
              id: s.id,
              titleAr: s.nameAr,
              titleEn: s.nameEn,
              subtitleAr: s.feastCopticAr.isNotEmpty ? s.feastCopticAr : s.feastGregorianAr,
              subtitleEn: s.feastCopticEn.isNotEmpty ? s.feastCopticEn : s.feastGregorian,
              route: s.details.detailsEnabled ? detailPathFor(DetailKind.saint, s.id) : _highlightRoute('/about', s.id),
            ),
            [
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
            [
              if (s.bioAr.trim().isNotEmpty || s.bioEn.trim().isNotEmpty)
                _DeepField(labelAr: 'السيرة', labelEn: 'biography', textAr: s.bioAr, textEn: s.bioEn),
              ..._detailsDeepFields(s.details),
            ],
          ),
    ];

List<_IndexedSearchEntry> _indexMilestones(SiteSearchInput input) {
  final f = input.features;
  final useAbout = f.showAboutMilestones && f.routeEnabled('/about');
  final entries = <_IndexedSearchEntry>[];
  for (final m in input.milestones) {
    if (!m.visible) continue;
    final yearStr = m.year != null ? '${m.year}' : '';
    final fallbackRoute = useAbout ? _highlightRoute('/about', m.id) : '/';
    entries.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.milestone,
        id: m.id,
        titleAr: m.titleAr,
        titleEn: m.titleEn,
        subtitleAr: yearStr.isNotEmpty ? toArabicDigits(yearStr) : '',
        subtitleEn: yearStr,
        route: m.details.detailsEnabled ? detailPathFor(DetailKind.milestone, m.id) : fallbackRoute,
      ),
      [
        m.descAr,
        m.descEn,
        yearStr,
        m.details.detailsAr,
        m.details.detailsEn,
        _extraFieldsText(m.details),
      ],
      [
        if (m.descAr.trim().isNotEmpty || m.descEn.trim().isNotEmpty)
          _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: m.descAr, textEn: m.descEn),
        ..._detailsDeepFields(m.details),
      ],
    ));
  }
  return entries;
}

_IndexedSearchEntry? _indexChurchContact(ChurchSettings s, FeatureSettings f) {
  final phoneNumbers = [for (final p in s.phones) p.number];
  final phoneLabels = [for (final p in s.phones) ...[p.labelAr, p.labelEn, p.number]];
  final hasAddress = s.addressAr.isNotEmpty || s.addressEn.isNotEmpty;
  final hasTransport = s.transportAr.isNotEmpty || s.transportEn.isNotEmpty;
  if (!hasAddress && s.phones.isEmpty && !hasTransport) return null;
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.churchInfo,
      id: 'church-contact',
      titleAr: 'عنوان الكنيسة والهاتف',
      titleEn: 'Church address & phone',
      subtitleAr: _joinParts([s.addressAr, ...phoneNumbers]),
      subtitleEn: _joinParts([s.addressEn, ...phoneNumbers]),
      route: f.routeEnabled('/contact') ? _highlightRoute('/contact', 'contact') : '/',
    ),
    [...phoneLabels, s.transportAr, s.transportEn],
    [
      if (phoneLabels.isNotEmpty)
        _DeepField(
          labelAr: 'بيانات التواصل',
          labelEn: 'contact details',
          textAr: _joinParts([for (final p in s.phones) '${p.labelAr} ${p.number}'.trim()]),
          textEn: _joinParts([for (final p in s.phones) '${p.labelEn} ${p.number}'.trim()]),
        ),
      if (hasTransport)
        _DeepField(labelAr: 'المواصلات', labelEn: 'directions', textAr: s.transportAr, textEn: s.transportEn),
    ],
  );
}

_IndexedSearchEntry? _indexChurchHistoryEntry(ChurchSettings s, bool aboutEnabled) {
  final hasBishop = s.bishopAr.trim().isNotEmpty || s.bishopEn.trim().isNotEmpty;
  final hasHistory = s.historyAr.trim().isNotEmpty || s.historyEn.trim().isNotEmpty;
  if (!hasBishop && !hasHistory) return null;
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.churchInfo,
      id: 'church-history',
      titleAr: 'تاريخ الكنيسة والأسقف',
      titleEn: 'Church history & bishop',
      subtitleAr: s.bishopAr.isNotEmpty ? s.bishopAr : s.historyAr,
      subtitleEn: s.bishopEn.isNotEmpty ? s.bishopEn : s.historyEn,
      route: aboutEnabled ? _highlightRoute('/about', 'history') : '/',
    ),
    [s.bishopAr, s.bishopEn, s.historyAr, s.historyEn],
    [
      if (hasBishop) _DeepField(labelAr: 'الأسقف', labelEn: 'bishop', textAr: s.bishopAr, textEn: s.bishopEn),
      if (hasHistory)
        _DeepField(labelAr: 'تاريخ الكنيسة', labelEn: 'church history', textAr: s.historyAr, textEn: s.historyEn),
    ],
  );
}

_IndexedSearchEntry? _indexChurchAltarsEntry(ChurchSettings s, bool aboutEnabled) {
  if (s.altars.isEmpty) return null;
  final altarsAr = _joinParts([for (final a in s.altars) a.nameAr]);
  final altarsEn = _joinParts([for (final a in s.altars) a.nameEn.isNotEmpty ? a.nameEn : a.nameAr]);
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.churchInfo,
      id: 'church-altars',
      titleAr: 'مذابح الكنيسة',
      titleEn: 'Church altars',
      subtitleAr: altarsAr,
      subtitleEn: altarsEn,
      route: aboutEnabled ? _highlightRoute('/about', 'altars') : '/',
    ),
    const [],
    [_DeepField(labelAr: 'المذابح', labelEn: 'altars', textAr: altarsAr, textEn: altarsEn)],
  );
}

List<_IndexedSearchEntry> _indexChurchHistory(ChurchSettings s, FeatureSettings f) {
  final aboutEnabled = f.routeEnabled('/about');
  return [
    ?_indexChurchHistoryEntry(s, aboutEnabled),
    ?_indexChurchAltarsEntry(s, aboutEnabled),
  ];
}

List<_IndexedSearchEntry> _indexChurchInfo(SiteSearchInput input) {
  final s = input.settings;
  if (s == null) return const [];
  final f = input.features;
  final entries = <_IndexedSearchEntry>[];
  if (f.enabled(Sections.contactInfo)) {
    final contact = _indexChurchContact(s, f);
    if (contact != null) entries.add(contact);
  }
  if (f.enabled(Sections.history)) {
    entries.addAll(_indexChurchHistory(s, f));
  }
  return entries;
}

List<_IndexedSearchEntry> _indexCustomSections(SiteSearchInput input, List<CustomCategory> pubCats) {
  final entries = <_IndexedSearchEntry>[];
  for (final c in pubCats) {
    entries.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.customSection,
        id: 'cat-${c.id}',
        titleAr: c.nameAr,
        titleEn: c.nameEn,
        subtitleAr: c.introAr,
        subtitleEn: c.introEn,
        route: c.path,
      ),
    ));
    for (final e in entriesOf(c.id, input.entries, now: input.now)) {
      entries.add(_indexEntry(
        SearchResult(
          kind: SearchResultKind.customSection,
          id: 'entry-${e.id}',
          titleAr: e.titleAr,
          titleEn: e.titleEn,
          subtitleAr: c.nameAr,
          subtitleEn: c.nameEn.isNotEmpty ? c.nameEn : c.nameAr,
          route: _highlightRoute(c.path, e.id),
        ),
        [
          e.descAr,
          e.descEn,
          e.contactPhone,
          e.externalLabelAr,
          e.externalLabelEn,
          c.nameAr,
          c.nameEn,
        ],
        [
          if (e.descAr.trim().isNotEmpty || e.descEn.trim().isNotEmpty)
            _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: e.descAr, textEn: e.descEn),
          if (e.contactPhone.trim().isNotEmpty)
            _DeepField(labelAr: 'الهاتف', labelEn: 'phone', textAr: e.contactPhone, textEn: e.contactPhone),
        ],
      ));
    }
  }
  return entries;
}

({List<String> texts, List<_DeepField> deepFields}) _visiblePageBlockData(
  CustomPage page,
  FeatureSettings features,
  List<CustomPage> pubPages,
  List<CustomCategory> pubCats,
) {
  final blockTexts = <String>[];
  final deepFields = <_DeepField>[];
  for (final b in page.blocks) {
    if (b.isEmpty || !isPageBlockVisible(b, features: features, pages: pubPages, categories: pubCats)) continue;
    final ar = b.textAr.replaceAll(PageBlock.listSeparator, ' ');
    final en = b.textEn.replaceAll(PageBlock.listSeparator, ' ');
    blockTexts.addAll([ar, en]);
    if (ar.trim().isNotEmpty || en.trim().isNotEmpty) {
      deepFields.add(_DeepField(labelAr: 'محتوى الصفحة', labelEn: 'page content', textAr: ar, textEn: en));
    }
    if (b.account.isNotEmpty) {
      blockTexts.add(b.account);
      deepFields.add(_DeepField(labelAr: 'بيانات الحساب', labelEn: 'account', textAr: b.account, textEn: b.account));
    }
    if (b.instapay.isNotEmpty) {
      blockTexts.add(b.instapay);
      deepFields.add(_DeepField(labelAr: 'إنستاباي', labelEn: 'InstaPay', textAr: b.instapay, textEn: b.instapay));
    }
    if (b.wallet.isNotEmpty) {
      blockTexts.add(b.wallet);
      deepFields.add(_DeepField(labelAr: 'المحفظة', labelEn: 'wallet', textAr: b.wallet, textEn: b.wallet));
    }
  }
  return (texts: blockTexts, deepFields: deepFields);
}

List<_IndexedSearchEntry> _indexCustomPages(
  FeatureSettings features,
  List<CustomPage> pubPages,
  List<CustomCategory> pubCats,
) =>
    [
      for (final p in pubPages)
        () {
          final blocks = _visiblePageBlockData(p, features, pubPages, pubCats);
          return _indexEntry(
            SearchResult(
              kind: SearchResultKind.customPage,
              id: p.id,
              titleAr: p.titleAr,
              titleEn: p.titleEn,
              subtitleAr: p.subtitleAr,
              subtitleEn: p.subtitleEn,
              route: p.path,
            ),
            blocks.texts,
            blocks.deepFields,
          );
        }(),
    ];

/// Searches already-loaded public collections in memory and returns non-empty
/// groups ordered by section type, honoring [SiteSearchInput.features] toggles.
List<SearchResultGroup> searchSite(String query, SiteSearchInput input) {
  if (searchTokens(query).isEmpty) return const [];
  return SiteSearchIndex.build(input).search(query);
}
