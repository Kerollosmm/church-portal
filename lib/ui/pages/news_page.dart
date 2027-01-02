import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../data/content_repository.dart' show publicCollectionLimits;
import '../../data/error_reporting.dart';
import '../../data/news_archive_service.dart';
import '../../domain/bidi.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart' show isInternalAppLink, resolvePublicLink;
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/poster_system.dart';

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
  if (!a.active || a.hasInvalidEndsAt) return NewsItemStatus.past;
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
  bool _tryLoadFromAlertsProvider({bool notify = false}) {
    final alertsState = ref.read(alertsProvider);
    if (!alertsState.hasValue || alertsState.hasError) return false;
    final live = alertsState.value!;
    if (live.length >= _alertsStreamCap) return false;
    final currentNow = ref.read(nowProvider).value ?? CairoTime.now();
    void apply() {
      final sorted = live.where((a) => a.visible).toList()
        ..sort((a, b) => compareNewsAlertsAt(a, b, currentNow));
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
    }
    if (notify) {
      if (mounted) setState(apply);
    } else {
      apply();
    }
    return true;
  }

  void _reportError(Object error, StackTrace stack, {required String section}) {
    final offline = mounted && !(ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline);
    if (!offline && !isNewsConnectivityError(error)) {
      ErrorReporting.capture(error, stack, section: section);
    }
  }

  Future<void> _loadInitial({bool reset = true}) async {
    if (reset && _tryLoadFromAlertsProvider(notify: true)) return;
    _localArchive = null;
    _localOffset = 0;
    if (reset) setState(() => _loading = !(_error = _loadMoreError = false));
    try {
      final page = await ref.read(newsArchiveServiceProvider).newsArchivePage(limit: newsArchivePageSize);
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
      _reportError(e, st, section: 'news:initial');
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
      final page = await ref.read(newsArchiveServiceProvider).newsArchivePage(limit: newsArchivePageSize, startAfter: _lastDoc);
      if (!mounted) return;
      final existing = {for (final a in _items) a.id};
      setState(() {
        _items.addAll(page.items.where((a) => existing.add(a.id)));
        _lastDoc = page.lastDoc;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (e, st) {
      _reportError(e, st, section: 'news:more');
      if (mounted) setState(() => _loadingMore = !(_loadMoreError = true));
    }
  }

  Widget _buildFilterBar(BuildContext context) {
    const options = [(NewsFilter.all, 'newsFilterAll', 'all'), (NewsFilter.active, 'newsFilterActive', 'active'), (NewsFilter.past, 'newsFilterPast', 'past')];
    return Padding(
      padding: const EdgeInsets.only(top: Space.s, bottom: Space.m),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final opt in options)
          PosterDateTab(
            key: Key('newsFilter-${opt.$3}'),
            label: context.tr(opt.$2),
            selected: _filter == opt.$1,
            isolateBidi: false,
            onTap: () => setState(() => _filter = opt.$1),
          ),
      ]),
    );
  }

  Widget _buildFooter(BuildContext context) {
    if (_loadMoreError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.m),
        child: PosterStateCard.error(
          key: const Key('newsLoadMoreErrorState'),
          message: context.tr('newsLoadMoreError'),
          retryLabel: context.tr('retry'),
          onRetry: _loadMore,
        ),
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
          icon: Icon(_loadingMore ? Icons.hourglass_top_rounded : Icons.expand_more_rounded),
          label: Text(context.tr('newsLoadMore')),
        ),
      ),
    );
  }

  List<Widget> _buildBody(BuildContext context, FeatureSettings features, DateTime now, String parishName) {
    if (_loading) {
      return const [
        PosterStateCard.loading(lineCount: 4, skeletonHeight: 132),
        SizedBox(height: Space.m),
        PosterStateCard.loading(lineCount: 3, skeletonHeight: 112),
      ];
    }
    if (_error) {
      return [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: KeyedSubtree(
              key: const Key('newsErrorCard'),
              child: PosterStateCard.error(
                key: const Key('newsErrorState'),
                message: context.tr('loadError'),
                retryLabel: context.tr('retry'),
                onRetry: _loadInitial,
              ),
            ),
          ),
        ),
      ];
    }
    if (_items.isEmpty) {
      return [
        PosterStateCard.empty(
          key: const Key('newsEmptyState'),
          icon: Icons.campaign_outlined,
          message: context.tr('newsEmpty'),
        ),
      ];
    }
    final filtered = List<Alert>.from(filterNewsItems(_items, _filter, now))
      ..sort((a, b) => compareNewsAlertsAt(a, b, now));
    final slugs = filtered.isEmpty
        ? (pageSlugs: null, categorySlugs: null)
        : watchCustomLinkSlugs(ref, features, [for (final a in filtered) a.link]);
    return [
      _buildFilterBar(context),
      if (filtered.isEmpty)
        PosterStateCard.empty(
          key: const Key('newsFilteredEmpty'),
          icon: Icons.filter_list_off_rounded,
          message: context.tr('newsFilteredEmpty'),
          actionLabel: context.tr('newsShowAll'),
          onAction: () => setState(() => _filter = NewsFilter.all),
        )
      else
        for (final alert in filtered)
          _NewsCard(
            alert: alert,
            status: classifyAlertStatus(alert, now),
            parishName: parishName,
            resolvedLink: resolvePublicLink(
              alert.link ?? '',
              features: features,
              pageSlugs: slugs.pageSlugs,
              categorySlugs: slugs.categorySlugs,
            ),
          ),
      _buildFooter(context),
    ];
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(newsPageStrings);
    final features = ref.watch(featuresProvider);
    ref.watch(nowProvider.select((n) => (
          hasValue: n.hasValue,
          key: alertsScheduleStateKey(_items, n.value ?? DateTime.now()),
        )));
    final now = ref.read(nowProvider).value ?? DateTime.now();
    final parishName = shareParishName(context, ref.watch(settingsProvider.select((s) => s.value)));
    return PageBody(
      header: PageHeader(
        title: context.tr('news'),
        subtitle: context.tr('newsSubtitle'),
        icon: Icons.campaign_rounded,
        lastUpdated: latestUpdatedAt([for (final a in _items) a.updatedAt ?? a.startsAt]),
      ),
      children: _buildBody(context, features, now, parishName),
    );
  }
}

class _NewsCard extends StatelessWidget {
  final Alert alert;
  final NewsItemStatus status;
  final String parishName;
  final String? resolvedLink;
  const _NewsCard({
    required this.alert,
    required this.status,
    required this.parishName,
    required this.resolvedLink,
  });

  (String, Color, PosterBadgeTone) _statusBadge(BuildContext context) => switch (status) {
        NewsItemStatus.active => (context.tr('newsStatusActive'), context.pal.alert, PosterBadgeTone.alert),
        NewsItemStatus.upcoming => (context.tr('newsStatusUpcoming'), context.pal.primary, PosterBadgeTone.gold),
        NewsItemStatus.past => (context.tr('newsStatusPast'), context.pal.muted, PosterBadgeTone.parchment),
      };

  Widget _buildMetaBadges(BuildContext context, {required String badgeText, required PosterBadgeTone badgeTone, required DateTime? date}) =>
      Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        PosterStatusBadge(label: badgeText, tone: badgeTone),
        if (date != null)
          Text(
            isolateWesternNumeralsInText(formatDate(date, arabic: context.isAr), isRtl: context.isAr),
            style: TextStyle(fontSize: 13, color: context.pal.muted),
          ),
      ]);

  List<Widget> _buildShareButtons(
    BuildContext context, {
    required ({String raw, String display}) titles,
    required String sharePath,
    required String Function() newsShareText,
  }) =>
      [
        WhatsAppShareAction.icon(
          key: ValueKey('newsWhatsappShare-${alert.id}'),
          title: titles.raw,
          path: sharePath,
          parishName: parishName,
          textBuilder: newsShareText,
        ),
        CompactShareButton(
          key: ValueKey('newsShare-${alert.id}'),
          title: titles.display,
          onTap: () => shareCardText(context, title: titles.raw, text: newsShareText()),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final rawTitle = context.pick(alert.titleAr, alert.titleEn);
    final rawBody = context.pick(alert.bodyAr, alert.bodyEn);
    final title = isolateWesternNumeralsInText(rawTitle, isRtl: context.isAr);
    final body = isolateWesternNumeralsInText(rawBody, isRtl: context.isAr);
    final date = alert.updatedAt ?? alert.startsAt ?? alert.endsAt;
    final (badgeText, badgeColor, badgeTone) = _statusBadge(context);
    final isPast = status == NewsItemStatus.past;
    final link = resolvedLink;
    final sharePath = link != null && isInternalAppLink(link) ? link : '/news';
    String newsShareText() => formatNewsShareText(
          title: rawTitle,
          body: rawBody,
          parishName: parishName,
          path: sharePath,
          english: !context.isAr,
        );
    final width = MediaQuery.sizeOf(context).width;
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final compactActions = width < 440 || textScale >= 1.35;
    final lead = CardLead(
      collection: 'alerts',
      itemStyle: alert.imageStyle,
      image: alert.image,
      size: 48,
      label: title,
      placeholder: Icon(Icons.campaign_rounded, color: badgeColor),
    );
    final metaBadges = _buildMetaBadges(context, badgeText: badgeText, badgeTone: badgeTone, date: date);
    final shareButtons = _buildShareButtons(
      context,
      titles: (raw: rawTitle, display: title),
      sharePath: sharePath,
      newsShareText: newsShareText,
    );
    final titleWidget = Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: isPast ? pal.ink : pal.alert));
    final bodyWidget = body.isNotEmpty
        ? Padding(padding: const EdgeInsets.only(top: 4), child: Text(body, style: TextStyle(height: 1.5, color: pal.ink)))
        : null;
    final learnMore = link != null ? _NewsLearnMoreButton(key: Key('newsLearnMore-${alert.id}'), link: link, title: title) : null;

    return PosterSurfaceCard(
      key: Key('newsCard-${alert.id}'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(bottom: Space.m),
      padding: EdgeInsets.zero,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isPast ? Colors.transparent : pal.alertGround.withValues(alpha: 0.45),
          border: BorderDirectional(start: BorderSide(color: isPast ? pal.poster.goldBorder : pal.alert, width: 4)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: CardCover(collection: 'alerts', itemStyle: alert.imageStyle, image: alert.image, label: title),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: compactActions
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.center, children: [lead, Expanded(child: metaBadges)]),
                    const SizedBox(height: 8),
                    titleWidget,
                    ?bodyWidget,
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(top: BorderSide(color: pal.poster.goldBorder.withValues(alpha: 0.35))),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(top: Space.s),
                          child: Wrap(
                            alignment: learnMore != null ? WrapAlignment.spaceBetween : WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ?learnMore,
                              Row(mainAxisSize: MainAxisSize.min, children: shareButtons),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ])
                : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    lead,
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [Expanded(child: metaBadges), ...shareButtons]),
                        const SizedBox(height: 2),
                        titleWidget,
                        ?bodyWidget,
                        if (learnMore != null)
                          Padding(
                            padding: const EdgeInsets.only(top: Space.s),
                            child: Align(alignment: AlignmentDirectional.centerEnd, child: learnMore),
                          ),
                      ]),
                    ),
                  ]),
          ),
        ]),
      ),
    );
  }
}

class _NewsLearnMoreButton extends StatelessWidget {
  final String link;
  final String title;
  const _NewsLearnMoreButton({super.key, required this.link, required this.title});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final label = context.tr('learnMore');
    final bg = poster.parchmentSurface;
    final fg = readableOn(pal.primary, [bg]);
    return OutlinedButton.icon(
      onPressed: () => isInternalAppLink(link) ? context.go(link) : openUrl(link),
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: bg,
        side: BorderSide(color: poster.goldBorder.withValues(alpha: 0.85), width: 1.2),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
      iconAlignment: IconAlignment.end,
      icon: const ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, size: 18)),
      label: Semantics(
        label: actionSemanticLabel(label, title),
        child: ExcludeSemantics(child: Text(label)),
      ),
    );
  }
}
