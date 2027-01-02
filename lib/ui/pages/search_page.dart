import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show formatWesternBidi, isolateWesternNumeralsInText;
import '../../domain/features.dart';
import '../../domain/site_search.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import '../widgets/poster_system.dart';

/// Snapshot of the pre-normalized [SearchIndex], active feature toggles, and
/// per-collection stream readiness phases watched by `/search`.
typedef SearchIndexSnapshot = ({
  SearchIndex index,
  FeatureSettings features,
  SearchSourceStates sources,
});

SearchSourcePhase _searchSourcePhaseOf(AsyncValue<Object?> value) {
  if (value.hasValue) return SearchSourcePhase.ready;
  // Manual ref.invalidate on a settled AsyncError sets isRefreshing=true so
  // Retry immediately shows loading feedback; otherwise check hasError before
  // isLoading because Riverpod 3 keeps isLoading true during automatic retry
  // backoff on AsyncError.
  if (value.isRefreshing) return SearchSourcePhase.loading;
  if (value.hasError) return SearchSourcePhase.error;
  if (value.isLoading) return SearchSourcePhase.loading;
  return SearchSourcePhase.loading;
}

List<T> _watchListIf<T>(Ref ref, bool enabled, ProviderListenable<AsyncValue<List<T>>> provider) =>
    enabled ? (ref.watch(provider).value ?? const []) : const [];

/// Memoized pre-normalized search index across all enabled public collections.
///
/// Lives in the deferred `/search` chunk (ADR-201) so `domain/site_search.dart`
/// stays out of `main.dart.js`. Rebuilds only when an enabled collection,
/// feature toggle, Cairo date, season boundary, alert boundary, or custom
/// content schedule boundary changes — never on idle 30-second ticks or per
/// keystroke, and never subscribing to providers for disabled sections.
final siteSearchIndexProvider = Provider<SearchIndex>((ref) {
  final features = ref.watch(featuresProvider);
  final scheduleOn = features.enabled(Sections.schedule);
  final priestsOn = features.enabled(Sections.priests) || features.enabled(Sections.departedPriests);
  final alertsOn = features.enabled(Sections.alerts);
  final customSectionsOn = features.enabled(Sections.customSections);
  final customPagesOn = features.enabled(Sections.customPages);

  ref.watch(cairoDateProvider);
  if (scheduleOn) ref.watch(seasonsScheduleNowProvider);
  if (alertsOn) ref.watch(alertsScheduleNowProvider);
  if (customPagesOn) ref.watch(customPagesScheduleNowProvider);
  if (customSectionsOn) ref.watch(customEntriesScheduleNowProvider);
  final now = ref.read(nowProvider).value ?? DateTime.now();

  return SearchIndex(SiteSearchInput(
    features: features,
    now: now,
    liturgies: _watchListIf(ref, scheduleOn, liturgiesProvider),
    seasons: _watchListIf(ref, scheduleOn, seasonsProvider),
    meetings: _watchListIf(ref, features.enabled(Sections.meetings), meetingsProvider),
    activities: _watchListIf(ref, features.enabled(Sections.activities), activitiesProvider),
    facilities: _watchListIf(ref, features.enabled(Sections.services), facilitiesProvider),
    priests: _watchListIf(ref, priestsOn, priestsProvider),
    saints: _watchListIf(ref, features.enabled(Sections.saints), saintsProvider),
    milestones: _watchListIf(ref, features.enabled(Sections.milestones), milestonesProvider),
    alerts: _watchListIf(ref, alertsOn, alertsProvider),
    settings: (features.enabled(Sections.contactInfo) || features.enabled(Sections.history))
        ? ref.watch(settingsProvider).value
        : null,
    categories: _watchListIf(ref, customSectionsOn, categoriesProvider),
    entries: _watchListIf(ref, customSectionsOn, entriesProvider),
    pages: _watchListIf(ref, customPagesOn, customPagesProvider),
  ));
});

/// Watches [siteSearchIndexProvider] for the memoized index and only
/// subscribes to collection streams for enabled sections when computing
/// [SearchSourceStates] for progressive loading UI.
final searchIndexProvider = Provider<SearchIndexSnapshot>((ref) {
  final features = ref.watch(featuresProvider);
  final index = ref.watch(siteSearchIndexProvider);

  final scheduleOn = features.enabled(Sections.schedule);
  final priestsOn = features.enabled(Sections.priests) || features.enabled(Sections.departedPriests);
  final alertsOn = features.enabled(Sections.alerts);
  final churchInfoOn = features.enabled(Sections.contactInfo) || features.enabled(Sections.history);
  final customSectionsOn = features.enabled(Sections.customSections);
  final customPagesOn = features.enabled(Sections.customPages);

  SearchSourcePhase phase(bool enabled, ProviderListenable<AsyncValue<Object?>> provider) =>
      enabled ? _searchSourcePhaseOf(ref.watch(provider)) : SearchSourcePhase.ready;

  final sources = SearchSourceStates(
    liturgies: phase(scheduleOn, liturgiesProvider),
    seasons: phase(scheduleOn, seasonsProvider),
    meetings: phase(features.enabled(Sections.meetings), meetingsProvider),
    activities: phase(features.enabled(Sections.activities), activitiesProvider),
    facilities: phase(features.enabled(Sections.services), facilitiesProvider),
    priests: phase(priestsOn, priestsProvider),
    saints: phase(features.enabled(Sections.saints), saintsProvider),
    milestones: phase(features.enabled(Sections.milestones), milestonesProvider),
    alerts: phase(alertsOn, alertsProvider),
    settings: phase(churchInfoOn, settingsProvider),
    categories: phase(customSectionsOn, categoriesProvider),
    entries: phase(customSectionsOn, entriesProvider),
    pages: phase(customPagesOn, customPagesProvider),
  );

  return (index: index, features: features, sources: sources);
});

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> searchPageStrings = {
  'searchHint': ['ابحث عن اجتماع أو خدمة أو صفحة…', 'Search for a meeting, service, or page…'],
  'searchEmptyHint': [
    'اكتب كلمة للبحث عن القداسات أو الاجتماعات أو الخدمات أو الصفحات.',
    'Type a word to search liturgies, meetings, services, or pages.',
  ],
  'searchNoResults': ['لا توجد نتائج مطابقة.', 'No matching results.'],
  'searchSearching': ['جارٍ البحث…', 'Searching…'],
  'searchLoadingMore': ['جارٍ تحميل باقي أقسام الكنيسة…', 'Loading more church sections…'],
  'searchPartialError': ['تعذّر تحميل بعض أقسام الكنيسة حاليًا.', 'Some church sections could not load right now.'],
  'searchKindLiturgy': ['القداسات والصلوات', 'Liturgies & services'],
  'searchKindMeeting': ['الاجتماعات', 'Meetings'],
  'searchKindActivity': ['الأنشطة', 'Activities'],
  'searchKindFacility': ['الخدمات', 'Services'],
  'searchKindPriest': ['الآباء الكهنة', 'Priests'],
  'searchKindSaint': ['الشفعاء', 'Patron saints'],
  'searchKindMilestone': ['المحطات', 'Milestones'],
  'searchKindAlert': ['الإعلانات والتنبيهات', 'Announcements'],
  'searchKindChurchInfo': ['بيانات الكنيسة', 'Church info'],
  'searchKindSection': ['الأقسام', 'Sections'],
  'searchKindPage': ['الصفحات', 'Pages'],
  'searchClear': ['مسح', 'Clear'],
  'searchFilterAll': ['الكل', 'All'],
  'searchSuggestionsTitle': ['اقتراحات سريعة', 'Quick searches'],
  'searchEmptyAction': ['جرّب بحثًا آخر أو اختر من الاقتراحات:', 'Try another word or pick a quick search:'],
  'searchSuggestMass': ['قداس', 'Mass'],
  'searchSuggestMeeting': ['اجتماع', 'Meeting'],
  'searchSuggestChoir': ['كورال', 'Choir'],
  'searchSuggestNursery': ['حضانة', 'Nursery'],
  'searchSuggestPriest': ['القس', 'Priest'],
  'searchSuggestAddress': ['عنوان', 'Address'],
  'searchCountOne': ['نتيجة واحدة مطابقة', '1 matching result'],
  'searchCountTwo': ['نتيجتان مطابقتان', '2 matching results'],
  'searchCountFew': ['{n} نتائج مطابقة', '{n} matching results'],
  'searchCountMany': ['{n} نتيجة مطابقة', '{n} matching results'],
};

String searchKindLabel(BuildContext context, SearchResultKind kind) => context.tr(switch (kind) {
      SearchResultKind.liturgy => 'searchKindLiturgy',
      SearchResultKind.meeting => 'searchKindMeeting',
      SearchResultKind.activity => 'searchKindActivity',
      SearchResultKind.facility => 'searchKindFacility',
      SearchResultKind.priest => 'searchKindPriest',
      SearchResultKind.saint => 'searchKindSaint',
      SearchResultKind.milestone => 'searchKindMilestone',
      SearchResultKind.alert => 'searchKindAlert',
      SearchResultKind.churchInfo => 'searchKindChurchInfo',
      SearchResultKind.customSection => 'searchKindSection',
      SearchResultKind.customPage => 'searchKindPage',
    });

String _totalCountLabel(BuildContext context, int count) {
  final n = localDigits(context, '$count');
  if (count == 1) return context.tr('searchCountOne', {'n': n});
  if (count == 2) return context.tr('searchCountTwo', {'n': n});
  if (count <= 10) return context.tr('searchCountFew', {'n': n});
  return context.tr('searchCountMany', {'n': n});
}

/// 760px inner search column + 24px * 2 desktop horizontal padding in [PageBody].
const double _kSearchMaxContentWidth = 808;

sealed class _SearchResultRow {
  const _SearchResultRow();
}

final class _SearchGroupHeaderRow extends _SearchResultRow {
  final SearchResultKind kind;
  final int count;
  const _SearchGroupHeaderRow({required this.kind, required this.count});
}

final class _SearchHitRow extends _SearchResultRow {
  final SearchResult result;
  const _SearchHitRow(this.result);
}

typedef _SearchBodyContext = ({
  SearchViewState viewState,
  List<_SearchResultRow> rows,
  FeatureSettings features,
  SearchSourceStates? sources,
});

/// Client-side public site search over already-loaded collections (this file
/// is a deferred chunk, fetched only on `/search`).
class SearchPage extends ConsumerStatefulWidget {
  final String initialQuery;
  const SearchPage({super.key, this.initialQuery = ''});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  Timer? _debounce;
  late String _query;
  late bool _hasInput;
  SearchResultKind? _selectedKind;

  SearchIndex? _cachedIndex;
  String? _cachedQuery;
  List<SearchResultGroup> _cachedGroups = const <SearchResultGroup>[];
  int _cachedTotalHits = 0;

  List<SearchResultGroup>? _cachedRowsGroups;
  SearchResultKind? _cachedRowsKind;
  List<_SearchResultRow> _cachedRows = const <_SearchResultRow>[];
  int _cachedVisibleHits = 0;

  @override
  void initState() {
    super.initState();
    registerStrings(searchPageStrings);
    _query = widget.initialQuery;
    _hasInput = widget.initialQuery.isNotEmpty;
    _controller = TextEditingController(text: widget.initialQuery);
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialQuery != widget.initialQuery && widget.initialQuery != _controller.text.trim()) {
      _debounce?.cancel();
      _controller.text = widget.initialQuery;
      _query = widget.initialQuery;
      _hasInput = widget.initialQuery.isNotEmpty;
      _selectedKind = null;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _clearQueryCache();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _clearQueryCache() {
    _cachedIndex = null;
    _cachedQuery = null;
    _cachedGroups = const <SearchResultGroup>[];
    _cachedTotalHits = 0;
    _cachedRowsGroups = null;
    _cachedRowsKind = null;
    _cachedRows = const <_SearchResultRow>[];
    _cachedVisibleHits = 0;
  }

  ({List<SearchResultGroup> groups, int totalHits}) _resolveQuery(SearchIndex index, String query) {
    if (identical(_cachedIndex, index) && _cachedQuery == query) {
      return (groups: _cachedGroups, totalHits: _cachedTotalHits);
    }
    final groups = index.query(query);
    var totalHits = 0;
    for (final g in groups) {
      totalHits += g.items.length;
    }
    _cachedIndex = index;
    _cachedQuery = query;
    _cachedGroups = groups;
    _cachedTotalHits = totalHits;
    return (groups: groups, totalHits: totalHits);
  }

  ({List<_SearchResultRow> rows, int visibleHits}) _resolveResultRows(
    List<SearchResultGroup> groups,
    SearchResultKind? effectiveKind,
  ) {
    if (identical(_cachedRowsGroups, groups) && _cachedRowsKind == effectiveKind) {
      return (rows: _cachedRows, visibleHits: _cachedVisibleHits);
    }
    final rows = <_SearchResultRow>[];
    var visibleHits = 0;
    for (final g in groups) {
      if (effectiveKind != null && g.kind != effectiveKind) continue;
      rows.add(_SearchGroupHeaderRow(kind: g.kind, count: g.items.length));
      for (final r in g.items) {
        rows.add(_SearchHitRow(r));
      }
      visibleHits += g.items.length;
    }
    _cachedRowsGroups = groups;
    _cachedRowsKind = effectiveKind;
    _cachedRows = rows;
    _cachedVisibleHits = visibleHits;
    return (rows: rows, visibleHits: visibleHits);
  }

  void _commit(String value, {required bool updateRoute}) {
    if (!mounted) return;
    setState(() {
      if (_query.trim() != value.trim()) _selectedKind = null;
      _query = value;
    });
    if (!updateRoute) return;
    final current = GoRouter.of(context).routeInformationProvider.value.uri;
    final qp = Map<String, String>.from(current.queryParameters);
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      qp.remove('q');
    } else {
      qp['q'] = trimmed;
    }
    final target = Uri(
      path: '/search',
      queryParameters: qp.isEmpty ? null : qp,
    );
    if (current.path == target.path && current.query == target.query) return;
    Router.neglect(context, () => context.replace(target.toString()));
  }

  void _onChanged(String value) {
    final hasText = value.isNotEmpty;
    if (_hasInput != hasText) {
      setState(() => _hasInput = hasText);
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => _commit(value, updateRoute: true));
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    _hasInput = false;
    _selectedKind = null;
    _focus.requestFocus();
    _commit('', updateRoute: true);
  }

  void _applySuggestion(String term) {
    _debounce?.cancel();
    _controller.value = TextEditingValue(
      text: term,
      selection: TextSelection.collapsed(offset: term.length),
    );
    _hasInput = term.isNotEmpty;
    _selectedKind = null;
    _commit(term, updateRoute: true);
  }

  void _retryFailedSources(FeatureSettings features, SearchSourceStates sources) {
    for (final source in sources.failedEnabledSources(features)) {
      switch (source) {
        case SearchSource.liturgies:
          ref.invalidate(liturgiesProvider);
        case SearchSource.seasons:
          ref.invalidate(seasonsProvider);
        case SearchSource.meetings:
          ref.invalidate(meetingsProvider);
        case SearchSource.activities:
          ref.invalidate(activitiesProvider);
        case SearchSource.facilities:
          ref.invalidate(facilitiesProvider);
        case SearchSource.priests:
          ref.invalidate(priestsProvider);
        case SearchSource.saints:
          ref.invalidate(saintsProvider);
        case SearchSource.milestones:
          ref.invalidate(milestonesProvider);
        case SearchSource.alerts:
          ref.invalidate(alertsProvider);
        case SearchSource.settings:
          ref.invalidate(settingsProvider);
        case SearchSource.categories:
          ref.invalidate(rawCategoriesProvider);
        case SearchSource.entries:
          ref.invalidate(entriesProvider);
        case SearchSource.pages:
          ref.invalidate(rawPagesProvider);
      }
    }
  }

  Widget _buildPartialLoadingNotice(BuildContext context) => Semantics(
        liveRegion: true,
        child: Padding(
          key: const Key('site-search-loading-more'),
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: PosterStatusBadge(
              label: context.tr('searchLoadingMore'),
              icon: Icons.hourglass_top_rounded,
              tone: PosterBadgeTone.gold,
            ),
          ),
        ),
      );

  Widget _buildPartialErrorBanner(
    BuildContext context,
    FeatureSettings features,
    SearchSourceStates sources,
  ) {
    final retryButton = TextButton.icon(
      key: const Key('site-search-partial-retry'),
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: context.pal.primary,
      ),
      onPressed: () => _retryFailedSources(features, sources),
      icon: const Icon(Icons.refresh, size: 18),
      label: Text(context.tr('retry')),
    );
    final messageRow = Row(
      children: [
        Icon(Icons.cloud_off_rounded, size: 20, color: context.pal.alert),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            context.tr('searchPartialError'),
            style: TextStyle(color: context.pal.muted, fontSize: 14, height: 1.4),
          ),
        ),
      ],
    );
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: PosterSurfaceCard(
          key: const Key('site-search-partial-error'),
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 360) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    messageRow,
                    Align(alignment: AlignmentDirectional.centerEnd, child: retryButton),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: messageRow),
                  const SizedBox(width: 8),
                  retryButton,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildResultTile(BuildContext context, SearchResult r) {
    final largeText = MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.5;
    final title = isolateWesternNumeralsInText(context.pick(r.titleAr, r.titleEn), isRtl: context.isAr);
    final sub = isolateWesternNumeralsInText(context.pick(r.subtitleAr, r.subtitleEn).trim(), isRtl: context.isAr);
    final snippet = isolateWesternNumeralsInText(context.pick(r.matchSnippetAr, r.matchSnippetEn).trim(), isRtl: context.isAr);
    Widget? subtitle;
    if (sub.isNotEmpty || snippet.isNotEmpty) {
      subtitle = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sub.isNotEmpty) Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (snippet.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: sub.isNotEmpty ? 2 : 0),
              child: Text(
                snippet,
                key: ValueKey('search-snippet-${r.kind.name}-${r.id}'),
                maxLines: largeText ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, height: 1.35, fontStyle: FontStyle.italic, color: context.pal.muted),
              ),
            ),
        ],
      );
    }
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(bottom: Space.s),
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          key: ValueKey('search-hit-${r.kind.name}-${r.id}'),
          minTileHeight: 48,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          title: Text(
            title,
            maxLines: largeText ? 3 : 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: subtitle,
          trailing: Icon(Icons.chevron_right_rounded, color: context.pal.muted),
          onTap: () => context.go(r.route),
        ),
      ),
    );
  }

  Widget _buildResultRow(BuildContext context, _SearchResultRow row) => switch (row) {
        _SearchGroupHeaderRow(:final kind, :final count) => Padding(
            padding: const EdgeInsets.only(top: Space.m, bottom: Space.s),
            child: PosterSectionHeader(
              key: ValueKey('search-group-${kind.name}'),
              title:
                  '${searchKindLabel(context, kind)} (${context.isAr ? formatWesternBidi('$count') : localDigits(context, '$count')})',
              titleSize: 21,
            ),
          ),
        _SearchHitRow(:final result) => _buildResultTile(context, result),
      };

  List<(String id, String key)> _enabledSuggestions(FeatureSettings features) => [
        if (features.enabled(Sections.schedule)) ('mass', 'searchSuggestMass'),
        if (features.enabled(Sections.meetings)) ('meeting', 'searchSuggestMeeting'),
        if (features.enabled(Sections.activities)) ('choir', 'searchSuggestChoir'),
        if (features.enabled(Sections.services)) ('nursery', 'searchSuggestNursery'),
        if (features.enabled(Sections.priests) || features.enabled(Sections.departedPriests))
          ('priest', 'searchSuggestPriest'),
        if (features.enabled(Sections.contactInfo)) ('address', 'searchSuggestAddress'),
      ];

  Widget _buildQuickSuggestions(BuildContext context, FeatureSettings features, {String? promptKey}) {
    final items = _enabledSuggestions(features);
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('site-search-suggestions'),
      children: [
        if (promptKey != null) ...[
          Text(
            context.tr(promptKey),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.pal.muted, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: Space.m),
        ],
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          alignment: WrapAlignment.center,
          children: [
            for (final (id, key) in items)
              PosterDateTab(
                key: ValueKey('search-suggestion-$id'),
                label: context.tr(key),
                selected: false,
                isolateBidi: false,
                onTap: () => _applySuggestion(context.tr(key)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildGroupFilterBar(
    BuildContext context,
    List<SearchResultGroup> groups,
    int totalHits,
    SearchResultKind? effectiveKind,
  ) {
    if (groups.length < 2) return const SizedBox.shrink();
    Widget chip({
      required Key key,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) =>
        PosterDateTab(
          key: key,
          label: label,
          selected: selected,
          isolateBidi: false,
          onTap: onTap,
        );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        key: const Key('site-search-group-filters'),
        spacing: 8,
        runSpacing: 8,
        children: [
          chip(
            key: const Key('search-filter-all'),
            label: '${context.tr('searchFilterAll')} (${context.isAr ? formatWesternBidi('$totalHits') : localDigits(context, '$totalHits')})',
            selected: effectiveKind == null,
            onTap: () => setState(() => _selectedKind = null),
          ),
          for (final g in groups)
            chip(
              key: ValueKey('search-filter-${g.kind.name}'),
              label: '${searchKindLabel(context, g.kind)} (${context.isAr ? formatWesternBidi('${g.items.length}') : localDigits(context, '${g.items.length}')})',
              selected: effectiveKind == g.kind,
              onTap: () => setState(() => _selectedKind = g.kind),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    final autofocusSearch = widget.initialQuery.trim().isEmpty && MediaQuery.sizeOf(context).width >= 600;
    return Semantics(
      label: context.tr('search'),
      child: ListenableBuilder(
        listenable: _focus,
        builder: (context, child) {
          final focused = _focus.hasFocus;
          final focusColor = context.pal.dark ? context.pal.primary : context.pal.poster.activeTabBorder;
          return DecoratedBox(
            key: const Key('site-search-bar-focus-ring'),
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(kPosterRadius),
              border: focused ? Border.all(color: focusColor, width: 2) : null,
            ),
            child: child,
          );
        },
        child: PosterSurfaceCard(
          key: const Key('site-search-bar-container'),
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: TextField(
            key: const Key('site-search-field'),
            controller: _controller,
            focusNode: _focus,
            autofocus: autofocusSearch,
            textAlignVertical: TextAlignVertical.center,
            textInputAction: TextInputAction.search,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: context.tr('search'),
              floatingLabelBehavior: FloatingLabelBehavior.never,
              hintText: context.tr('searchHint'),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
              contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 14),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _controller.text.isNotEmpty
                  ? IconButton(
                      key: const Key('site-search-clear'),
                      tooltip: context.tr('searchClear'),
                      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: _clear,
                      icon: const Icon(Icons.close_rounded),
                    )
                  : null,
            ),
            onChanged: _onChanged,
            onSubmitted: (v) {
              _debounce?.cancel();
              _commit(v, updateRoute: true);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildNonResultBody(BuildContext context, _SearchBodyContext body) => switch (body.viewState.kind) {
        SearchViewKind.idle => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PosterStateCard.empty(
                key: const Key('site-search-idle'),
                icon: Icons.search_rounded,
                message: context.tr('searchEmptyHint'),
              ),
              const SizedBox(height: Space.m),
              _buildQuickSuggestions(context, body.features, promptKey: 'searchSuggestionsTitle'),
            ],
          ),
        SearchViewKind.loading => Semantics(
            liveRegion: true,
            child: PosterStateCard.loading(
              key: const Key('site-search-loading'),
              lineCount: 4,
              semanticLabel: context.tr('searchSearching'),
            ),
          ),
        SearchViewKind.error => Semantics(
            liveRegion: true,
            child: PosterStateCard.error(
              key: const Key('site-search-error'),
              message: context.tr('loadError'),
              retryLabel: context.tr('retry'),
              onRetry: () => _retryFailedSources(body.features, body.sources!),
            ),
          ),
        SearchViewKind.empty => Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PosterStateCard.empty(
                  key: const Key('site-search-empty'),
                  icon: Icons.search_off_rounded,
                  message: context.tr('searchNoResults'),
                ),
                const SizedBox(height: Space.m),
                _buildQuickSuggestions(context, body.features, promptKey: 'searchEmptyAction'),
              ],
            ),
          ),
        SearchViewKind.results => const SizedBox.shrink(),
      };

  List<Widget> _buildStateSlivers(BuildContext context, _SearchBodyContext body) {
    if (body.viewState.kind == SearchViewKind.results) {
      return [
        SliverList.builder(
          itemCount: body.rows.length,
          itemBuilder: (context, index) => _buildResultRow(context, body.rows[index]),
        ),
        if (body.viewState.hasLoadingSources) SliverToBoxAdapter(child: _buildPartialLoadingNotice(context)),
        if (body.viewState.hasFailedSources)
          SliverToBoxAdapter(child: _buildPartialErrorBanner(context, body.features, body.sources!)),
      ];
    }
    return [SliverToBoxAdapter(child: _buildNonResultBody(context, body))];
  }

  Widget _buildTotalCountSliver(BuildContext context, int visibleHits) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Semantics(
            liveRegion: true,
            child: Text(
              _totalCountLabel(context, visibleHits),
              key: const Key('site-search-total-count'),
              style: TextStyle(color: context.pal.muted, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    registerStrings(searchPageStrings);
    setDocumentRouteMeta(path: '/search', indexable: false, title: context.documentTitle(context.tr('search')));
    final hasQuery = _query.trim().isNotEmpty;

    final List<SearchResultGroup> groups;
    final int totalHits;
    final SearchViewState viewState;
    final FeatureSettings features;
    SearchSourceStates? sources;
    if (!hasQuery) {
      _clearQueryCache();
      features = ref.watch(featuresProvider);
      groups = const <SearchResultGroup>[];
      totalHits = 0;
      viewState = const SearchViewState(kind: SearchViewKind.idle);
    } else {
      final snapshot = ref.watch(searchIndexProvider);
      features = snapshot.features;
      sources = snapshot.sources;
      final resolved = _resolveQuery(snapshot.index, _query);
      groups = resolved.groups;
      totalHits = resolved.totalHits;
      viewState = resolveSearchViewState(
        hasQuery: true,
        groups: groups,
        features: features,
        sources: sources,
      );
    }
    if (_selectedKind != null && !groups.any((g) => g.kind == _selectedKind)) {
      _selectedKind = null;
    }
    final effectiveKind = groups.length >= 2 ? _selectedKind : null;
    final (:rows, :visibleHits) =
        hasQuery ? _resolveResultRows(groups, effectiveKind) : (rows: const <_SearchResultRow>[], visibleHits: 0);

    return PageBody(
      header: PageHeader(title: context.tr('search'), icon: Icons.search_rounded),
      maxContentWidth: _kSearchMaxContentWidth,
      sliverBuilder: (context, _) => [
        SliverToBoxAdapter(child: _buildSearchBar(context)),
        if (viewState.kind == SearchViewKind.results) ...[
          _buildTotalCountSliver(context, visibleHits),
          if (groups.length >= 2)
            SliverToBoxAdapter(child: _buildGroupFilterBar(context, groups, totalHits, effectiveKind)),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ..._buildStateSlivers(
          context,
          (viewState: viewState, rows: rows, features: features, sources: sources),
        ),
      ],
    );
  }
}
