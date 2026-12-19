import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../data/content_repository.dart';
import '../../data/error_reporting.dart';
import '../../domain/bidi.dart';
import '../../domain/custom_content.dart' show customLinkDependencies, isInternalAppLink, resolvePublicLink;
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';

const Map<String, List<String>> newsPageStrings = {
  'newsSubtitle': ['جميع إعلانات وتنويهات الكنيسة الحالية والسابقة مرتبة من الأحدث', 'All current and past parish announcements, newest first'],
  'newsFilterAll': ['الكل', 'All'],
  'newsFilterActive': ['الحالية', 'Current'],
  'newsFilterPast': ['السابقة', 'Past'],
  'newsStatusActive': ['حالي', 'Active'],
  'newsStatusUpcoming': ['قادم', 'Upcoming'],
  'newsStatusPast': ['سابق', 'Past'],
  'newsLoadMore': ['تحميل المزيد', 'Load more'],
  'newsLoadMoreError': ['تعذّر تحميل المزيد من الإعلانات', 'Could not load more announcements'],
  'newsEmpty': ['لا توجد أخبار أو إعلانات حاليًا', 'No parish announcements yet'],
  'newsFilteredEmpty': ['لا توجد إعلانات في هذا التصنيف حاليًا', 'No announcements match this filter'],
  'newsShowAll': ['عرض الكل', 'Show all'],
};

enum NewsFilter { all, active, past }

enum NewsItemStatus { active, upcoming, past }

/// Classifies an announcement at [now] as active, upcoming, or past/expired.
NewsItemStatus classifyAlertStatus(Alert a, DateTime now) {
  if (!a.active) return NewsItemStatus.past;
  final endsAt = a.endsAt;
  if (endsAt != null && now.isAfter(endsAt)) return NewsItemStatus.past;
  final startsAt = a.startsAt;
  if (startsAt != null && now.isBefore(startsAt)) return NewsItemStatus.upcoming;
  return NewsItemStatus.active;
}

/// Filters loaded announcements by [filter] relative to [now].
List<Alert> filterNewsItems(List<Alert> items, NewsFilter filter, DateTime now) {
  if (filter == NewsFilter.all) return items;
  return items.where((a) {
    final isPast = classifyAlertStatus(a, now) == NewsItemStatus.past;
    return filter == NewsFilter.past ? isPast : !isPast;
  }).toList();
}

/// Deferred public Parish News Archive page (`/news`, ADR-224).
class NewsPage extends ConsumerStatefulWidget {
  const NewsPage({super.key});

  @override
  ConsumerState<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends ConsumerState<NewsPage> {
  static final int _alertsStreamCap = publicCollectionLimits['alerts'] ?? 50;

  final List<Alert> _items = [];
  List<Alert>? _localArchive;
  int _localOffset = 0;
  Object? _lastDoc;
  bool _hasMore = false, _loading = true, _loadingMore = false, _error = false, _loadMoreError = false;
  NewsFilter _filter = NewsFilter.all;

  @override
  void initState() {
    super.initState();
    registerStrings(newsPageStrings);
    if (!_tryLoadFromAlertsProvider()) {
      _loadInitial(reset: false);
    }
  }

  /// Reuses the already-warm [alertsProvider] stream when it holds live data
  /// strictly below the 50-doc stream cap, avoiding a full-collection `.get()`.
  bool _tryLoadFromAlertsProvider() {
    final alertsState = ref.read(alertsProvider);
    if (!alertsState.hasValue || alertsState.hasError) return false;
    final live = alertsState.value!;
    if (live.length >= _alertsStreamCap) return false;
    final sorted = live.where((a) => a.visible).toList()..sort(compareNewsAlerts);
    final end = sorted.length < newsArchivePageSize ? sorted.length : newsArchivePageSize;
    _localArchive = sorted;
    _localOffset = end;
    _items
      ..clear()
      ..addAll(sorted.sublist(0, end));
    _lastDoc = null;
    _hasMore = end < sorted.length;
    _loading = false;
    _error = false;
    _loadMoreError = false;
    return true;
  }

  Future<void> _loadInitial({bool reset = true}) async {
    _localArchive = null;
    _localOffset = 0;
    if (reset) setState(() => _loading = !(_error = _loadMoreError = false));
    try {
      final page = await ref.read(repositoryProvider).newsArchivePage(limit: newsArchivePageSize);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _lastDoc = page.lastDoc;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'news:initial');
      if (mounted) setState(() => _loading = !(_error = true));
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final local = _localArchive;
    if (local != null) {
      final end = _localOffset + newsArchivePageSize < local.length ? _localOffset + newsArchivePageSize : local.length;
      setState(() {
        _items.addAll(local.sublist(_localOffset, end));
        _localOffset = end;
        _hasMore = end < local.length;
      });
      return;
    }
    setState(() {
      _loadingMore = true;
      _loadMoreError = false;
    });
    try {
      final page = await ref.read(repositoryProvider).newsArchivePage(limit: newsArchivePageSize, startAfter: _lastDoc);
      if (!mounted) return;
      final existing = {for (final a in _items) a.id};
      setState(() {
        _items.addAll(page.items.where((a) => existing.add(a.id)));
        _lastDoc = page.lastDoc;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'news:more');
      if (mounted) setState(() => _loadingMore = !(_loadMoreError = true));
    }
  }

  Widget _buildFilterBar(BuildContext context) {
    final pal = context.pal;
    const options = [(NewsFilter.all, 'newsFilterAll', 'all'), (NewsFilter.active, 'newsFilterActive', 'active'), (NewsFilter.past, 'newsFilterPast', 'past')];
    return Padding(
      padding: const EdgeInsets.only(top: Space.s, bottom: Space.m),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final opt in options)
          ChoiceChip(
            key: Key('newsFilter-${opt.$3}'),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            label: Text(context.tr(opt.$2)),
            selected: _filter == opt.$1,
            labelStyle: TextStyle(color: _filter == opt.$1 ? pal.onBar : pal.primary, fontWeight: FontWeight.w700),
            onSelected: (_) => setState(() => _filter = opt.$1),
          ),
      ]),
    );
  }

  Widget _buildFooter(BuildContext context) {
    if (_loadMoreError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.m),
        child: Column(children: [
          Text(context.tr('newsLoadMoreError'), style: TextStyle(color: context.pal.alert)),
          const SizedBox(height: Space.s),
          OutlinedButton.icon(
            key: const Key('newsLoadMoreRetry'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _loadMore,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(context.tr('retry')),
          ),
        ]),
      );
    }
    if (!_hasMore) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.m),
      child: Center(
        child: OutlinedButton.icon(
          key: const Key('newsLoadMoreButton'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _loadingMore ? null : _loadMore,
          icon: _loadingMore ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.expand_more_rounded),
          label: Text(context.tr('newsLoadMore')),
        ),
      ),
    );
  }

  List<Widget> _buildBody(BuildContext context, FeatureSettings features, DateTime now) {
    if (_loading) return const [SkeletonList(count: 4, itemHeight: 132)];
    if (_error) {
      return [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              key: const Key('newsErrorCard'),
              color: context.pal.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kPanelRadius),
                side: BorderSide(color: context.pal.ornamentLine),
              ),
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: ErrorState(key: const Key('newsErrorState'), onRetry: _loadInitial),
              ),
            ),
          ),
        ),
      ];
    }
    if (_items.isEmpty) {
      return [EmptyState(key: const Key('newsEmptyState'), icon: Icons.campaign_outlined, message: context.tr('newsEmpty'))];
    }
    final filtered = filterNewsItems(_items, _filter, now);
    final deps = customLinkDependencies([for (final a in filtered) a.link]);
    final pages = deps.pages && features.enabled(Sections.customPages)
        ? ref.watch(customPagesProvider).value
        : null;
    final categories = deps.categories && features.enabled(Sections.customSections)
        ? ref.watch(categoriesProvider).value
        : null;
    final pageSlugs = pages == null ? null : {for (final p in pages) p.slug};
    final categorySlugs = categories == null ? null : {for (final c in categories) c.slug};
    return [
      _buildFilterBar(context),
      if (filtered.isEmpty)
        EmptyState(
          key: const Key('newsFilteredEmpty'),
          icon: Icons.filter_list_off_rounded,
          message: context.tr('newsFilteredEmpty'),
          action: OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => setState(() => _filter = NewsFilter.all),
            child: Text(context.tr('newsShowAll')),
          ),
        )
      else
        for (final alert in filtered)
          _NewsCard(
            alert: alert,
            status: classifyAlertStatus(alert, now),
            resolvedLink: resolvePublicLink(
              alert.link ?? '',
              features: features,
              pageSlugs: pageSlugs,
              categorySlugs: categorySlugs,
            ),
          ),
      _buildFooter(context),
    ];
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(newsPageStrings);
    final features = ref.watch(featuresProvider);
    final now = ref.watch(nowProvider).value ?? DateTime.now();
    return PageBody(
      header: PageHeader(
        title: context.tr('news'),
        subtitle: context.tr('newsSubtitle'),
        icon: Icons.campaign_rounded,
        lastUpdated: latestUpdatedAt([for (final a in _items) a.updatedAt ?? a.startsAt]),
      ),
      children: _buildBody(context, features, now),
    );
  }
}

class _NewsCard extends StatelessWidget {
  final Alert alert;
  final NewsItemStatus status;
  final String? resolvedLink;
  const _NewsCard({required this.alert, required this.status, required this.resolvedLink});

  (String, Color) _statusBadge(BuildContext context) => switch (status) {
        NewsItemStatus.active => (context.tr('newsStatusActive'), context.pal.alert),
        NewsItemStatus.upcoming => (context.tr('newsStatusUpcoming'), context.pal.primary),
        NewsItemStatus.past => (context.tr('newsStatusPast'), context.pal.muted),
      };

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(alert.titleAr, alert.titleEn);
    final body = isolatePhoneNumbersInText(context.pick(alert.bodyAr, alert.bodyEn), isRtl: context.isAr);
    final date = alert.updatedAt ?? alert.startsAt ?? alert.endsAt;
    final (badgeText, badgeColor) = _statusBadge(context);
    final isPast = status == NewsItemStatus.past;

    return Container(
      key: Key('newsCard-${alert.id}'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: Space.m),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isPast ? pal.surface : pal.alertGround,
        borderRadius: BorderRadius.circular(14),
        border: BorderDirectional(start: BorderSide(color: isPast ? pal.muted : pal.alert, width: 5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: CardCover(collection: 'alerts', itemStyle: alert.imageStyle, image: alert.image, label: title),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardLead(
              collection: 'alerts',
              itemStyle: alert.imageStyle,
              image: alert.image,
              size: 48,
              label: title,
              placeholder: Icon(Icons.campaign_rounded, color: badgeColor),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: pal.dark ? 0.22 : 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(badgeText, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: badgeColor)),
                  ),
                  if (date != null) Text(formatDate(date, arabic: context.isAr), style: TextStyle(fontSize: 12, color: pal.muted)),
                ]),
                const SizedBox(height: 6),
                Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: isPast ? pal.ink : pal.alert)),
                if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(body, style: TextStyle(height: 1.5, color: pal.ink))),
                if (resolvedLink case final link?)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: pal.dark && !isPast ? pal.alert : null),
                      onPressed: () => isInternalAppLink(link) ? context.go(link) : openUrl(link),
                      child: Semantics(label: actionSemanticLabel(context.tr('learnMore'), title), child: ExcludeSemantics(child: Text(context.tr('learnMore')))),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}
