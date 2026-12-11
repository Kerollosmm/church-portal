// Pure-Dart client-side public site search & shared Arabic text normalization.
// Zero Flutter or Firebase imports so matching/normalization are unit-tested
// directly and shared with the admin list search without duplicating logic.

import 'cairo_time.dart';
import 'custom_content.dart';
import 'features.dart';
import 'item_detail.dart';
import 'models.dart';
import 'rules.dart';
import 'schedule.dart' show isSeasonAnnounced, isWithinValidityDates;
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

/// Normalizes Arabic and Latin text for client-side search (shared by the
/// public site search and the admin list filter) in a single pass:
/// - converts Arabic-Indic / Persian digits to ASCII digits
/// - strips Arabic diacritics (tashkeel) and tatweel
/// - unifies Arabic Alef variants (`أ إ آ ٱ` -> `ا`), Teh Marbuta (`ة` -> `ه`),
///   and Alef Maksura (`ى` -> `ي`)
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
      if (hasWritten) pendingSpace = true;
      continue;
    }
    if (c == 0x0640 || (c >= 0x064B && c <= 0x065F) || c == 0x0670) {
      continue;
    }

    int out;
    if (c >= 0x0041 && c <= 0x005A) {
      out = c + 32; // ASCII A-Z -> a-z
    } else if (c >= 0x0660 && c <= 0x0669) {
      out = 0x0030 + (c - 0x0660); // Arabic-Indic digits -> ASCII
    } else if (c >= 0x06F0 && c <= 0x06F9) {
      out = 0x0030 + (c - 0x06F0); // Persian digits -> ASCII
    } else if (c == 0x0622 || c == 0x0623 || c == 0x0625 || c == 0x0671) {
      out = 0x0627; // آ أ إ ٱ -> ا
    } else if (c == 0x0629) {
      out = 0x0647; // ة -> ه
    } else if (c == 0x0649) {
      out = 0x064A; // ى -> ي
    } else {
      out = c;
      if (c > 0x007F && (c < 0x0600 || c > 0x06FF)) {
        needsUnicodeLower = true;
      }
    }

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
  categories,
  entries,
  pages,
}

/// Readiness phase of one collection stream.
enum SearchSourcePhase { loading, ready, error }

/// Readiness phases for all 11 public collections searched in memory.
class SearchSourceStates {
  final SearchSourcePhase liturgies;
  final SearchSourcePhase seasons;
  final SearchSourcePhase meetings;
  final SearchSourcePhase activities;
  final SearchSourcePhase facilities;
  final SearchSourcePhase priests;
  final SearchSourcePhase saints;
  final SearchSourcePhase milestones;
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

  /// Builds an immutable [SearchIndex] from [input], pre-filtering visible
  /// items using domain predicates and pre-normalizing titles and bodies.
  factory SearchIndex(SiteSearchInput input) {
    final f = input.features;
    final groups = <_IndexedSearchGroup>[];
    void addGroup(SearchResultKind kind, List<_IndexedSearchEntry> entries) {
      if (entries.isNotEmpty) {
        groups.add(_IndexedSearchGroup(
          kind: kind,
          entries: List<_IndexedSearchEntry>.unmodifiable(entries),
        ));
      }
    }

    // 1. Liturgies (only regular or announced active-season services; skip past one-offs and out-of-window weekly ones).
    final nowInstant = input.now;
    final cairoNow = nowInstant == null ? null : CairoTime.fromInstant(nowInstant);
    if (f.enabled(Sections.schedule)) {
      final activeSeasonKeys = {
        for (final s in input.seasons)
          if (s.key.isNotEmpty &&
              (nowInstant != null ? isSeasonAnnounced(s, nowInstant) : (s.active && s.announceUpcoming)))
            s.key,
      };
      final todayStart = cairoNow == null ? null : CairoTime.startOfDay(cairoNow);
      final items = <_IndexedSearchEntry>[];
      for (final l in input.liturgies) {
        if (!l.visible) continue;
        final isSeasonal = l.seasonKey != null && l.seasonKey!.isNotEmpty;
        if (isSeasonal && !activeSeasonKeys.contains(l.seasonKey)) continue;
        if (todayStart != null && l.date != null) {
          final cal = CairoTime.calendarDate(l.date!);
          if (CairoTime.at(cal.year, cal.month, cal.day).isBefore(todayStart)) continue;
        }
        if (!isSeasonal && l.date == null && cairoNow != null && !isWithinValidityDates(l.validFrom, l.validUntil, cairoNow)) {
          continue;
        }
        final dayAr = l.date != null
            ? formatDate(CairoTime.calendarDate(l.date!), arabic: true)
            : weekdayName(l.weekday, arabic: true);
        final dayEn = l.date != null
            ? formatDate(CairoTime.calendarDate(l.date!), arabic: false)
            : weekdayName(l.weekday, arabic: false);
        final timeAr = formatRangeArabic(l.start, l.end);
        final timeEn = formatRangeLatin(l.start, l.end);
        items.add(_buildEntry(
          kind: SearchResultKind.liturgy,
          id: l.id,
          titleAr: l.nameAr,
          titleEn: l.nameEn,
          subtitleAr: _joinParts([dayAr, timeAr, l.placeAr]),
          subtitleEn: _joinParts([dayEn, timeEn, l.placeEn]),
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
          route: '/mass-schedule',
        ));
      }
      addGroup(SearchResultKind.liturgy, items);
    }

    // 2. Meetings
    if (f.enabled(Sections.meetings)) {
      final items = <_IndexedSearchEntry>[];
      for (final m in input.meetings) {
        if (!m.visible) continue;
        if (cairoNow != null && m.weekday != null && !isWithinValidityDates(m.validFrom, m.validUntil, cairoNow)) {
          continue;
        }
        final dayAr = weekdayName(m.weekday, arabic: true);
        final dayEn = weekdayName(m.weekday, arabic: false);
        final timeAr = formatRangeArabic(m.start, m.end);
        final timeEn = formatRangeLatin(m.start, m.end);
        items.add(_buildEntry(
          kind: SearchResultKind.meeting,
          id: m.id,
          titleAr: m.nameAr,
          titleEn: m.nameEn,
          subtitleAr: _joinParts([dayAr, timeAr, m.hallAr]),
          subtitleEn: _joinParts([dayEn, timeEn, m.hallEn]),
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
      addGroup(SearchResultKind.meeting, items);
    }

    // 3. Activities
    if (f.enabled(Sections.activities)) {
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
      addGroup(SearchResultKind.activity, items);
    }

    // 4. Facilities / Public services
    if (f.enabled(Sections.services)) {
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
      addGroup(SearchResultKind.facility, items);
    }

    // 5. Priests (gated separately for serving vs departed)
    if (f.enabled(Sections.priests) || f.enabled(Sections.departedPriests)) {
      final items = <_IndexedSearchEntry>[];
      for (final p in input.priests) {
        if (!p.visible) continue;
        final allowed = p.departed ? f.enabled(Sections.departedPriests) : f.enabled(Sections.priests);
        if (!allowed) continue;
        final rankAr = p.rank == 'hegumen' ? 'القمص' : 'القس';
        final rankEn = p.rank == 'hegumen' ? 'Hegumen' : 'Priest';
        final subAr = p.departed ? '$rankAr • متنيح' : rankAr;
        final subEn = p.departed ? '$rankEn • Departed' : rankEn;
        items.add(_buildEntry(
          kind: SearchResultKind.priest,
          id: p.id,
          titleAr: p.name,
          titleEn: p.nameEn,
          subtitleAr: subAr,
          subtitleEn: subEn,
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
      addGroup(SearchResultKind.priest, items);
    }

    // 6. Saints
    if (f.enabled(Sections.saints)) {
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
      addGroup(SearchResultKind.saint, items);
    }

    // 7. Milestones
    if (f.enabled(Sections.milestones)) {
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
      addGroup(SearchResultKind.milestone, items);
    }

    final customSectionsOn = f.enabled(Sections.customSections);
    final customPagesOn = f.enabled(Sections.customPages);
    final customIndex = (customSectionsOn || customPagesOn)
        ? CustomContentIndex.build(
            categories: customSectionsOn ? input.categories : const [],
            entries: customSectionsOn ? input.entries : const [],
            pages: customPagesOn ? input.pages : const [],
            now: input.now,
          )
        : null;

    // 8. Custom sections & their entries
    if (customSectionsOn) {
      final items = <_IndexedSearchEntry>[];
      for (final c in customIndex!.nonEmptyCategories) {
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

        for (final e in customIndex.entriesFor(c.id)) {
          items.add(_buildEntry(
            kind: SearchResultKind.customSection,
            id: 'entry-${e.id}',
            titleAr: e.titleAr,
            titleEn: e.titleEn,
            subtitleAr: c.nameAr,
            subtitleEn: c.nameEn.isNotEmpty ? c.nameEn : c.nameAr,
            extraSearchParts: [
              e.descAr,
              e.descEn,
              e.contactPhone,
              e.externalLabelAr,
              e.externalLabelEn,
              c.nameAr,
              c.nameEn,
            ],
            route: c.path,
          ));
        }
      }
      addGroup(SearchResultKind.customSection, items);
    }

    // 9. Custom pages
    if (customPagesOn) {
      final items = <_IndexedSearchEntry>[];
      for (final p in customIndex!.pages) {
        final blockTexts = <String>[];
        for (final b in p.blocks) {
          if (b.isEmpty ||
              !isPageBlockVisible(
                b,
                features: f,
                pageSlugs: customIndex.publicPageSlugs,
                categorySlugs: customIndex.publicCategorySlugs,
              )) {
            continue;
          }
          blockTexts.add(b.textAr.replaceAll(PageBlock.listSeparator, ' '));
          blockTexts.add(b.textEn.replaceAll(PageBlock.listSeparator, ' '));
          if (b.account.isNotEmpty) blockTexts.add(b.account);
          if (b.instapay.isNotEmpty) blockTexts.add(b.instapay);
          if (b.wallet.isNotEmpty) blockTexts.add(b.wallet);
        }
        items.add(_buildEntry(
          kind: SearchResultKind.customPage,
          id: p.id,
          titleAr: p.titleAr,
          titleEn: p.titleEn,
          subtitleAr: p.subtitleAr,
          subtitleEn: p.subtitleEn,
          extraSearchParts: blockTexts,
          route: p.path,
        ));
      }
      addGroup(SearchResultKind.customPage, items);
    }

    return SearchIndex._(List<_IndexedSearchGroup>.unmodifiable(groups));
  }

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
}

/// Searches already-loaded public collections in memory and returns non-empty
/// groups ordered by section type, honoring [SiteSearchInput.features] toggles.
List<SearchResultGroup> searchSite(String query, SiteSearchInput input) {
  if (searchTokens(query).isEmpty) return const [];
  return SearchIndex(input).query(query);
}
