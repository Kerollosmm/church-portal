import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/features.dart';
import '../../domain/site_search.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> searchPageStrings = {
  'searchHint': ['ابحث عن اجتماع أو خدمة أو صفحة…', 'Search for a meeting, service, or page…'],
  'searchEmptyHint': [
    'اكتب كلمة للبحث عن القداسات أو الاجتماعات أو الخدمات أو الصفحات.',
    'Type a word to search liturgies, meetings, services, or pages.',
  ],
  'searchNoResults': ['لا توجد نتائج مطابقة.', 'No matching results.'],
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
  'searchKindSection': ['الأقسام', 'Sections'],
  'searchKindPage': ['الصفحات', 'Pages'],
  'searchClear': ['مسح', 'Clear'],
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
      SearchResultKind.customSection => 'searchKindSection',
      SearchResultKind.customPage => 'searchKindPage',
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

  @override
  void initState() {
    super.initState();
    registerStrings(searchPageStrings);
    _query = widget.initialQuery;
    _controller = TextEditingController(text: widget.initialQuery);
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialQuery != widget.initialQuery && widget.initialQuery != _controller.text) {
      _debounce?.cancel();
      _controller.text = widget.initialQuery;
      _query = widget.initialQuery;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit(String value, {required bool updateRoute}) {
    if (!mounted) return;
    setState(() => _query = value);
    if (!updateRoute) return;
    final trimmed = value.trim();
    final path = trimmed.isEmpty ? '/search' : '/search?q=${Uri.encodeQueryComponent(trimmed)}';
    final current = GoRouter.of(context).routeInformationProvider.value.uri;
    final target = Uri.parse(path);
    if (current.path == target.path && current.query == target.query) return;
    context.go(path);
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => _commit(value, updateRoute: true));
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    _focus.requestFocus();
    _commit('', updateRoute: true);
  }

  static SearchSourcePhase _phaseOf(AsyncValue<Object?>? value) {
    if (value == null || value.hasValue) return SearchSourcePhase.ready;
    if (value.isLoading) return SearchSourcePhase.loading;
    if (value.hasError) return SearchSourcePhase.error;
    return SearchSourcePhase.loading;
  }

  ({SiteSearchInput input, SearchSourceStates sources}) _watchSearchData() {
    final features = ref.watch(featuresProvider);
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    final scheduleOn = features.enabled(Sections.schedule);
    final priestsOn = features.enabled(Sections.priests) || features.enabled(Sections.departedPriests);
    final customSectionsOn = features.enabled(Sections.customSections);

    final liturgies = scheduleOn ? ref.watch(liturgiesProvider) : null;
    final seasons = scheduleOn ? ref.watch(seasonsProvider) : null;
    final meetings = features.enabled(Sections.meetings) ? ref.watch(meetingsProvider) : null;
    final activities = features.enabled(Sections.activities) ? ref.watch(activitiesProvider) : null;
    final facilities = features.enabled(Sections.services) ? ref.watch(facilitiesProvider) : null;
    final priests = priestsOn ? ref.watch(priestsProvider) : null;
    final saints = features.enabled(Sections.saints) ? ref.watch(saintsProvider) : null;
    final milestones = features.enabled(Sections.milestones) ? ref.watch(milestonesProvider) : null;
    final alerts = features.enabled(Sections.alerts) ? ref.watch(alertsProvider) : null;
    final categories = customSectionsOn ? ref.watch(categoriesProvider) : null;
    final entries = customSectionsOn ? ref.watch(entriesProvider) : null;
    final pages = features.enabled(Sections.customPages) ? ref.watch(customPagesProvider) : null;

    return (
      input: SiteSearchInput(
        features: features,
        now: now,
        liturgies: liturgies?.value ?? const [],
        seasons: seasons?.value ?? const [],
        meetings: meetings?.value ?? const [],
        activities: activities?.value ?? const [],
        facilities: facilities?.value ?? const [],
        priests: priests?.value ?? const [],
        saints: saints?.value ?? const [],
        milestones: milestones?.value ?? const [],
        alerts: alerts?.value ?? const [],
        categories: categories?.value ?? const [],
        entries: entries?.value ?? const [],
        pages: pages?.value ?? const [],
      ),
      sources: SearchSourceStates(
        liturgies: _phaseOf(liturgies),
        seasons: _phaseOf(seasons),
        meetings: _phaseOf(meetings),
        activities: _phaseOf(activities),
        facilities: _phaseOf(facilities),
        priests: _phaseOf(priests),
        saints: _phaseOf(saints),
        milestones: _phaseOf(milestones),
        alerts: _phaseOf(alerts),
        categories: _phaseOf(categories),
        entries: _phaseOf(entries),
        pages: _phaseOf(pages),
      ),
    );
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
          child: Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.pal.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('searchLoadingMore'),
                  style: TextStyle(color: context.pal.muted, fontSize: 14, height: 1.4),
                ),
              ),
            ],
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
        child: DecoratedBox(
          key: const Key('site-search-partial-error'),
          decoration: BoxDecoration(
            color: context.pal.surfaceAlt,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: context.pal.hairline),
          ),
          child: Padding(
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(searchPageStrings);
    setDocumentRouteMeta(path: '/search', indexable: false);
    final q = _query.trim();
    final hasQuery = q.isNotEmpty;

    final List<SearchResultGroup> groups;
    final SearchViewState viewState;
    FeatureSettings? features;
    SearchSourceStates? sources;
    if (!hasQuery) {
      groups = const <SearchResultGroup>[];
      viewState = const SearchViewState(kind: SearchViewKind.idle);
    } else {
      final watched = _watchSearchData();
      features = watched.input.features;
      sources = watched.sources;
      groups = searchSite(_query, watched.input);
      viewState = resolveSearchViewState(
        hasQuery: true,
        groups: groups,
        features: features,
        sources: sources,
      );
    }

    return PageBody(
      header: PageHeader(title: context.tr('search'), icon: Icons.search_rounded),
      children: [
        TextField(
          key: const Key('site-search-field'),
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          textInputAction: TextInputAction.search,
          autocorrect: false,
          decoration: InputDecoration(
            hintText: context.tr('searchHint'),
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: q.isEmpty
                ? null
                : IconButton(
                    key: const Key('site-search-clear'),
                    tooltip: context.tr('searchClear'),
                    style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: _clear,
                    icon: const Icon(Icons.close_rounded),
                  ),
          ),
          onChanged: _onChanged,
          onSubmitted: (v) {
            _debounce?.cancel();
            _commit(v, updateRoute: true);
          },
        ),
        const SizedBox(height: 16),
        switch (viewState.kind) {
          SearchViewKind.idle => Text(
              context.tr('searchEmptyHint'),
              style: TextStyle(color: context.pal.muted, height: 1.6),
            ),
          SearchViewKind.loading => const SkeletonList(key: Key('site-search-loading')),
          SearchViewKind.error => ErrorState(
              key: const Key('site-search-error'),
              onRetry: () => _retryFailedSources(features!, sources!),
            ),
          SearchViewKind.empty => Text(
              context.tr('searchNoResults'),
              key: const Key('site-search-empty'),
              style: TextStyle(color: context.pal.muted, height: 1.6),
            ),
          SearchViewKind.results => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in groups) ...[
                  SectionTitle(searchKindLabel(context, g.kind), key: ValueKey('search-group-${g.kind.name}')),
                  for (final r in g.items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: ListTile(
                        key: ValueKey('search-hit-${r.kind.name}-${r.id}'),
                        minTileHeight: 48,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                        title: Text(context.pick(r.titleAr, r.titleEn), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: context.pick(r.subtitleAr, r.subtitleEn).trim().isEmpty
                            ? null
                            : Text(context.pick(r.subtitleAr, r.subtitleEn), maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: Icon(Icons.chevron_right_rounded, color: context.pal.muted),
                        onTap: () => context.go(r.route),
                      ),
                    ),
                ],
                if (viewState.hasLoadingSources) _buildPartialLoadingNotice(context),
                if (viewState.hasFailedSources) _buildPartialErrorBanner(context, features!, sources!),
              ],
            ),
        },
      ],
    );
  }
}
