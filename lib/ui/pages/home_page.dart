import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart';
import '../../domain/booking_policy.dart';
import '../../domain/custom_content.dart';
import '../../domain/daily_verse.dart';
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/reminders.dart' show isoDate;
import '../../domain/rules.dart' show normalizeDigits;
import '../../domain/season_verses.dart';
import '../../domain/share.dart';
import '../../state/contact_providers.dart' show contactSettingsProvider;
import '../../state/providers.dart';
import '../widgets/a11y.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/coptic_cross.dart' show ChurchSeal;
import '../widgets/home_deferred_slots.dart';
import '../widgets/item_image.dart';
import '../widgets/golden.dart';
import '../widgets/poster_system.dart';
import '../widgets/today_widgets.dart';
import '../widgets/custom_section_widgets.dart' show CustomPageCard, categoryIcon;
import '../widgets/app_release_section_slot.dart';

const Map<String, List<String>> _homeStrings = {
  'dir_donations': ['طرق التبرع والعطاء للكنيسة', 'Ways to give and support the church'],
};

class HomePage extends ConsumerWidget {
  @visibleForTesting
  final bool? isWebOverride;

  @visibleForTesting
  static void Function(Object storageKey)? debugOnDeferredSectionActivated;

  const HomePage({super.key, this.isWebOverride});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(_homeStrings);
    final settings = ref.watch(settingsProvider);
    final features = ref.watch(featuresProvider);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final isMobile = width < 600;
    final isWeb = isWebOverride ?? kIsWeb;
    final blocks = features.visibleHomeBlocks;

    // The verse of the day lives in the hero ([HeroVerse]). The top event of
    // the day (church event > feast / commemoration, ADR-040) leads the page.
    final children = <Widget>[
      KeyedSubtree(key: const ValueKey('home-topEvent'), child: _DeferredTopEvent(enabled: features.today.topEvent)),
    ];
    // The patrons teaser and featured custom pages (not admin-orderable yet:
    // a new home block needs a settings/features rules change) sit before the
    // first "discover" block.
    var featuredPlaced = false;
    var patronsPlaced = false;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      final isDiscovery = b == HomeBlocks.milestones || b == HomeBlocks.directory || b == HomeBlocks.map;
      if (!featuredPlaced && isDiscovery) {
        children.add(const KeyedSubtree(key: ValueKey('home-featuredPages'), child: _FeaturedPages()));
        featuredPlaced = true;
      }
      if (!patronsPlaced && isDiscovery) {
        children.add(const KeyedSubtree(key: ValueKey('home-patrons'), child: _PatronsTeaser()));
        patronsPlaced = true;
      }
      final next = i + 1 < blocks.length ? blocks[i + 1] : null;
      // On wide screens the next-liturgy card and the phones card share a row
      // when they are adjacent.
      if (wide &&
          ((b == HomeBlocks.nextMass && next == HomeBlocks.quickContacts) ||
              (b == HomeBlocks.quickContacts && next == HomeBlocks.nextMass))) {
        final first = b == HomeBlocks.nextMass;
        children.add(Padding(
          key: const ValueKey('home-nextMass+quickContacts'),
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              flex: first ? 3 : 2,
              child: first ? const _DeferredNextMassCard(wideLayout: false) : const _QuickContacts(),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: first ? 2 : 3,
              child: first ? const _QuickContacts() : const _DeferredNextMassCard(wideLayout: false),
            ),
          ]),
        ));
        i++;
        continue;
      }
      children.add(KeyedSubtree(key: ValueKey('home-$b'), child: _block(context, ref, b, settings, features)));
    }

    if (!featuredPlaced) {
      children.add(const KeyedSubtree(key: ValueKey('home-featuredPages'), child: _FeaturedPages()));
    }
    if (!patronsPlaced) children.add(const KeyedSubtree(key: ValueKey('home-patrons'), child: _PatronsTeaser()));
    final env = isWeb && isMobile && features.enabled(Sections.appRelease) && features.install.enabled
        ? ref.watch(installEnvProvider)
        : null;
    if (env != null &&
        detectInstallOs(userAgent: env.userAgent, platform: env.platform, maxTouchPoints: env.maxTouchPoints).os != InstallOs.ios) {
      children.add(
        KeyedSubtree(
          key: const ValueKey('home-appRelease'),
          child: _DeferredAppReleaseSection(isWebOverride: isWebOverride),
        ),
      );
    }
    return PageBody(
      header: _Hero(settings: settings, features: features),
      cacheExtent: 100,
      children: children,
    );
  }

  Widget _block(BuildContext context, WidgetRef ref, String b, AsyncValue<ChurchSettings> settings, FeatureSettings f) {
    switch (b) {
      case HomeBlocks.banner:
        return _DeferredAnnouncementBanner(features: f);
      case HomeBlocks.alerts:
        return const _DeferredAlertBanner();
      case HomeBlocks.nextMass:
        return const Padding(padding: EdgeInsets.only(bottom: 12), child: _DeferredNextMassCard());
      case HomeBlocks.quickContacts:
        return const Padding(padding: EdgeInsets.only(bottom: 12), child: _QuickContacts());
      case HomeBlocks.milestones:
        return const _MilestonesBlock();
      case HomeBlocks.directory:
        return _DirectoryBlock(features: f);
      case HomeBlocks.map:
        final s = settings.value;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _HomeSectionHeader(title: context.tr('location'), accent: context.tr('accentLocation')),
          if (s != null)
            _DeferredHomeSection(
              storageKey: 'map',
              placeholder: const PosterStateCard.loading(skeletonHeight: 300),
              builder: (_) => buildDeferredChurchMap(
                settings: s,
                loadingPlaceholder: const PosterStateCard.loading(skeletonHeight: 300),
              ),
            )
          else if (settings.hasError)
            _HomeErrorCard(
              key: const Key('homeMapError'),
              onRetry: () => ref.invalidate(settingsProvider),
            )
          else
            const PosterStateCard.loading(skeletonHeight: 300),
        ]);
    }
    return const SizedBox.shrink();
  }
}

/// Defers building [builder] (and attaching its Firestore listeners) until the
/// slot genuinely intersects the initial viewport or approaches the viewport
/// ([ViewportVisibility]) after the visitor scrolls. Renders [placeholder]
/// until activated and persists activation in [PageStorage].
class _DeferredHomeSection extends ConsumerStatefulWidget {
  final Object storageKey;
  final Widget placeholder;
  final WidgetBuilder builder;
  const _DeferredHomeSection({required this.storageKey, required this.placeholder, required this.builder});

  @override
  ConsumerState<_DeferredHomeSection> createState() => _DeferredHomeSectionState();
}

/// Frame-budgeted queue that activates at most one [_DeferredHomeSectionState]
/// per frame to avoid multi-section synchronous mount bursts mid-scroll.
/// Sections actually intersecting the viewport (`visibleViewportFraction > 0`)
/// take priority ahead of lead-only pre-warm slots, and lead-only slots wait
/// until active scrolling settles before draining one per frame.
class _DeferredSectionActivationQueue {
  static final List<_DeferredHomeSectionState> _pending = <_DeferredHomeSectionState>[];
  static bool _frameScheduled = false;
  static int _frameCallbackId = 0;
  static bool _drainedThisFrame = false;
  static bool _draining = false;
  static ValueNotifier<bool>? _scrollIdleNotifier;

  static void enqueue(_DeferredHomeSectionState state) {
    if (state._active || !state.mounted) return;
    if (!_pending.contains(state)) _pending.add(state);
    if (!_draining) _scheduleDrain();
  }

  /// Claims the current frame's single-section activation budget for a section
  /// newly mounted by `SliverList` after the user has scrolled, provided no
  /// other section has activated this frame and no earlier section is waiting.
  static bool tryClaimFrameBudget() {
    if (_drainedThisFrame || _pending.isNotEmpty) return false;
    _drainedThisFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _drainedThisFrame = false);
    return true;
  }

  static void remove(_DeferredHomeSectionState state) {
    _pending.remove(state);
    if (_pending.isEmpty) {
      _detachScrollIdleListener();
      if (_frameScheduled) {
        SchedulerBinding.instance.cancelFrameCallbackWithId(_frameCallbackId);
        _frameScheduled = false;
      }
    }
  }

  static void _detachScrollIdleListener() {
    _scrollIdleNotifier?.removeListener(_onScrollIdleChanged);
    _scrollIdleNotifier = null;
  }

  static void _armScrollIdleListener(ValueNotifier<bool> notifier) {
    if (_scrollIdleNotifier == notifier) return;
    _detachScrollIdleListener();
    _scrollIdleNotifier = notifier;
    notifier.addListener(_onScrollIdleChanged);
  }

  static void _onScrollIdleChanged() {
    if (_scrollIdleNotifier?.value ?? false) return;
    _detachScrollIdleListener();
    if (_pending.isNotEmpty) _scheduleNextFrame();
  }

  static ValueNotifier<bool>? _activeScrollingNotifier() {
    for (final state in _pending) {
      final notifier = state.viewportScrollPosition?.isScrollingNotifier;
      if (notifier != null && notifier.value) return notifier;
    }
    return null;
  }

  static void _scheduleDrain() {
    if (_pending.isEmpty) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.transientCallbacks && !_drainedThisFrame) {
      _drainOne();
      return;
    }
    _scheduleNextFrame();
  }

  static void _drainOne() {
    _pending.removeWhere((s) => !s.mounted || s._active);
    if (_pending.isEmpty) {
      _detachScrollIdleListener();
      return;
    }

    if (_drainedThisFrame) {
      _scheduleNextFrameIfNeeded();
      return;
    }

    _draining = true;
    try {
      for (var i = 0; i < _pending.length; i++) {
        _pending[i].refreshViewportVisibilityIfStale();
      }
    } finally {
      _draining = false;
    }
    _pending.removeWhere((s) => !s.mounted || s._active);
    if (_pending.isEmpty) {
      _detachScrollIdleListener();
      return;
    }

    // Prioritize sections genuinely intersecting the viewport ahead of
    // lead-only pre-warm slots, picking the in-viewport section with the
    // lowest focal distance (with top-exit urgency from ViewportVisibility).
    var targetIndex = -1;
    var bestScore = double.infinity;
    for (var i = 0; i < _pending.length; i++) {
      final s = _pending[i];
      if (s.visibleViewportFraction <= 0) continue;
      if (targetIndex == -1 || s.viewportCenterDistance < bestScore) {
        targetIndex = i;
        bestScore = s.viewportCenterDistance;
      }
    }
    if (targetIndex == -1) {
      final scrollingNotifier = _activeScrollingNotifier();
      if (scrollingNotifier != null) {
        _armScrollIdleListener(scrollingNotifier);
        return;
      }
      targetIndex = 0;
    }

    _drainedThisFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _drainedThisFrame = false);
    final target = _pending.removeAt(targetIndex);
    target._commitActivation();

    _scheduleNextFrameIfNeeded();
  }

  static void _scheduleNextFrameIfNeeded() {
    if (_pending.isEmpty) {
      _detachScrollIdleListener();
      return;
    }
    if (_pending.any((s) => s.visibleViewportFraction > 0)) {
      _scheduleNextFrame();
      return;
    }
    final scrollingNotifier = _activeScrollingNotifier();
    if (scrollingNotifier != null) {
      _armScrollIdleListener(scrollingNotifier);
    } else {
      _scheduleNextFrame();
    }
  }

  static void _scheduleNextFrame() {
    if (_frameScheduled || _pending.isEmpty) return;
    _frameScheduled = true;
    _frameCallbackId = SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frameScheduled = false;
      _drainOne();
    });
  }
}

class _DeferredHomeSectionState extends ConsumerState<_DeferredHomeSection>
    with ViewportVisibility<_DeferredHomeSection> {
  static const double _scrollDeltaHysteresis = 2.0;

  bool _active = false;
  bool _restored = false;
  bool _userScrolled = false;

  @override
  double get viewportLead => 400;

  @override
  bool get shouldTrackViewportVisibility => !_active;

  bool _hasScrolledPastThreshold() {
    final pos = viewportScrollPosition;
    return pos != null && pos.hasPixels && pos.pixels.abs() >= _scrollDeltaHysteresis;
  }

  @override
  void didChangeDependencies() {
    if (!_restored) {
      _restored = true;
      if (PageStorage.maybeOf(context)?.readState(context, identifier: ('deferredHome', widget.storageKey)) == true) {
        _active = true;
      } else {
        final pos = Scrollable.maybeOf(context)?.position;
        if (pos != null && pos.hasPixels && pos.pixels.abs() >= _scrollDeltaHysteresis) {
          _userScrolled = true;
          if (_DeferredSectionActivationQueue.tryClaimFrameBudget()) {
            _active = true;
            PageStorage.maybeOf(context)?.writeState(context, true, identifier: ('deferredHome', widget.storageKey));
            HomePage.debugOnDeferredSectionActivated?.call(widget.storageKey);
          }
        }
      }
    }
    super.didChangeDependencies();
    if (_active) {
      detachViewportVisibility();
      return;
    }
    if (_hasScrolledPastThreshold()) {
      _userScrolled = true;
    }
  }

  @override
  void dispose() {
    _DeferredSectionActivationQueue.remove(this);
    super.dispose();
  }

  void _enqueueActivation() {
    if (_active || !mounted) return;
    _DeferredSectionActivationQueue.enqueue(this);
  }

  void _commitActivation() {
    if (_active || !mounted) return;
    _active = true;
    detachViewportVisibility();
    PageStorage.maybeOf(context)?.writeState(context, true, identifier: ('deferredHome', widget.storageKey));
    HomePage.debugOnDeferredSectionActivated?.call(widget.storageKey);
    setState(() {});
  }

  @override
  void onViewportVisibility(bool visible) {
    // Activation eligibility is evaluated in onViewportChecked() so both
    // initial visibility and subsequent scroll transitions share one path.
  }

  @override
  void onViewportChecked() {
    if (_active) return;
    if (!_userScrolled && _hasScrolledPastThreshold()) {
      _userScrolled = true;
    }
    // Before scrolling, only activate placeholders that genuinely intersect
    // the visible viewport (e.g. tall desktop displays), avoiding eager
    // activation of items merely sitting within [viewportLead] on first layout.
    if (!visibleInViewport) return;
    if (!_userScrolled) {
      if (visibleViewportFraction > 0) _commitActivation();
      return;
    }
    _enqueueActivation();
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: ValueKey('deferredHome-${widget.storageKey}'),
        child: _active ? widget.builder(context) : widget.placeholder,
      );
}

class _DeferredTopEvent extends StatelessWidget {
  final bool enabled;
  const _DeferredTopEvent({required this.enabled});

  @override
  Widget build(BuildContext context) {
    if (!enabled) return const SizedBox.shrink();
    return const _DeferredHomeSection(
      storageKey: 'topEvent',
      placeholder: SizedBox(height: 1),
      builder: _buildContent,
    );
  }

  static Widget _buildContent(BuildContext _) => const TopEventCard();
}

class _DeferredAppReleaseSection extends StatelessWidget {
  final bool? isWebOverride;
  const _DeferredAppReleaseSection({this.isWebOverride});

  @override
  Widget build(BuildContext context) => _DeferredHomeSection(
        storageKey: 'appRelease',
        placeholder: const SizedBox(height: 160),
        builder: (_) => buildAppReleaseSectionSlot(isWebOverride: isWebOverride),
      );
}

class _DeferredAlertBanner extends StatelessWidget {
  const _DeferredAlertBanner();

  @override
  Widget build(BuildContext context) => const _DeferredHomeSection(
        storageKey: 'alerts',
        placeholder: SizedBox(height: 1),
        builder: _buildContent,
      );

  static Widget _buildContent(BuildContext _) => const AlertBanner();
}

class _HomeSectionHeader extends StatelessWidget {
  final String title;
  final String? accent;
  final Widget? trailing;
  const _HomeSectionHeader({required this.title, this.accent, this.trailing});

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Padding(
      padding: EdgeInsets.only(top: wide ? 40 : 28, bottom: Space.l),
      child: PosterSectionHeader(
        title: title,
        accent: accent,
        trailing: trailing,
        titleSize: wide ? 36 : 26,
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _HomeErrorCard extends StatelessWidget {
  final VoidCallback onRetry;
  const _HomeErrorCard({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onRetry,
        child: PosterStateCard.error(
          icon: Icons.refresh,
          message: context.tr('loadError'),
          retryLabel: context.tr('retry'),
          onRetry: onRetry,
        ),
      );
}

class _DeferredNextMassCard extends StatelessWidget {
  final bool? wideLayout;
  const _DeferredNextMassCard({this.wideLayout});

  @override
  Widget build(BuildContext context) => _DeferredHomeSection(
        storageKey: 'nextMass',
        placeholder: const PosterStateCard.loading(
          variant: PosterSurfaceVariant.espresso,
          skeletonHeight: 168,
        ),
        builder: (_) => _HomeNextServiceCard(wideLayout: wideLayout),
      );
}

class _HomeNextServiceCard extends ConsumerWidget {
  final bool? wideLayout;
  const _HomeNextServiceCard({this.wideLayout});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showSchedule = ref.watch(featuresProvider.select((f) => f.routeEnabled('/mass-schedule')));
    return NextMassCard(
      cardKey: const Key('homeNextServiceCard'),
      wideLayout: wideLayout,
      showFullScheduleLink: showSchedule,
    );
  }
}

class _DeferredAnnouncementBanner extends StatelessWidget {
  final FeatureSettings features;
  const _DeferredAnnouncementBanner({required this.features});

  @override
  Widget build(BuildContext context) {
    final rawLink = features.bannerLink.trim();
    final canonicalPath = isInternalAppLink(rawLink) ? canonicalRoute(rawLink) : null;
    final needsCustomStream = canonicalPath != null &&
        ((canonicalPath.startsWith('/page/') && features.enabled(Sections.customPages)) ||
            (canonicalPath.startsWith('/section/') && features.enabled(Sections.customSections)));
    if (!needsCustomStream) return _AnnouncementBanner(features: features);
    return _DeferredHomeSection(
      storageKey: 'banner',
      placeholder: const SizedBox(height: 1),
      builder: (_) => _AnnouncementBanner(features: features),
    );
  }
}

class _MilestonesBlock extends StatelessWidget {
  const _MilestonesBlock();

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HomeSectionHeader(title: context.tr('ourStory'), accent: context.tr('accentStory')),
          _DeferredHomeSection(
            storageKey: 'milestones',
            placeholder: const PosterStateCard.loading(lineCount: 3, skeletonHeight: 120),
            builder: (_) => AsyncSection<List<Milestone>>(
              provider: milestonesProvider,
              retry: milestonesProvider,
              isEmpty: (d) => d.isEmpty,
              loading: const PosterStateCard.loading(lineCount: 3, skeletonHeight: 120),
              builder: (context, items) => buildDeferredMilestoneGrid(
                items: items,
                gridBuilder: (children) => ResponsiveGrid(children: children),
                loadingPlaceholder: const PosterStateCard.loading(lineCount: 3, skeletonHeight: 120),
              ),
            ),
          ),
        ],
      );
}

class _HomeServiceTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final int? subtitleMaxLines;
  final VoidCallback onTap;
  const _HomeServiceTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.subtitleMaxLines,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final card = PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      elevated: false,
      padding: const EdgeInsets.all(Space.posterCard),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                gradient: pal.barGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: poster.gold.withValues(alpha: 0.28), width: kPosterBorderWidth),
              ),
              child: Icon(icon, color: pal.onBarAccent, size: 24),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: displayStyle(context, size: 21, color: pal.primary, height: 1.35)),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: subtitleMaxLines,
                    overflow: subtitleMaxLines != null ? TextOverflow.ellipsis : null,
                    style: TextStyle(color: poster.parchmentMuted, fontSize: 13.5, height: 1.55),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          ExcludeSemantics(
            child: Icon(Icons.chevron_right_rounded, size: 22, color: pal.primary),
          ),
        ],
      ),
    );
    return MergeSemantics(
      child: subtitleMaxLines != null
          ? ConstrainedBox(constraints: const BoxConstraints(minHeight: 112), child: card)
          : card,
    );
  }
}

class _DirectoryBlock extends ConsumerWidget {
  final FeatureSettings features;
  const _DirectoryBlock({required this.features});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(_homeStrings);
    final showAsk = ref.watch(assistantVisibleProvider);
    final builtIn = [
      for (final d in _directory)
        if (features.routeEnabled(d.path))
          _HomeServiceTile(
            key: d.path == '/donations' ? const Key('homeDirectoryDonationsCard') : null,
            icon: d.icon,
            title: context.tr(d.title),
            subtitle: context.tr(d.subtitle),
            subtitleMaxLines: 2,
            onTap: () => context.go(d.path),
          ),
    ];
    final askCard = showAsk
        ? _HomeServiceTile(
            icon: Icons.auto_awesome_rounded,
            title: context.tr('ask'),
            subtitle: context.tr('dir_ask'),
            subtitleMaxLines: 2,
            onTap: () => context.go('/ask'),
          )
        : null;
    final staticCards = [...builtIn, ?askCard];
    if (!features.enabled(Sections.customSections)) {
      return _section(context, staticCards);
    }
    return _DeferredHomeSection(
      storageKey: 'directory',
      placeholder: _section(context, staticCards),
      builder: (_) => _DirectoryWithCustom(features: features, builtIn: builtIn, askCard: askCard),
    );
  }

  static Widget _section(BuildContext context, List<Widget> cards) {
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HomeSectionHeader(title: context.tr('directory'), accent: context.tr('accentServices')),
        ResponsiveGrid(alignment: WrapAlignment.center, children: cards),
      ],
    );
  }
}

class _DirectoryWithCustom extends ConsumerWidget {
  final FeatureSettings features;
  final List<Widget> builtIn;
  final Widget? askCard;
  const _DirectoryWithCustom({required this.features, required this.builtIn, this.askCard});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customCats = ref.watch(publicNonEmptyCategoriesProvider).value ?? const <CustomCategory>[];
    final cards = [
      ...builtIn,
      for (final c in customCats)
        _HomeServiceTile(
          key: ValueKey('dir-cat-${c.slug}'),
          icon: categoryIcon(c.icon),
          title: context.pick(c.nameAr, c.nameEn),
          subtitle: context.pick(c.introAr.trim(), c.introEn.trim()),
          subtitleMaxLines: 2,
          onTap: () => context.go(c.path),
        ),
      ?askCard,
    ];
    return _DirectoryBlock._section(context, cards);
  }
}

class _FeaturedPages extends ConsumerWidget {
  const _FeaturedPages();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(featuresProvider);
    if (!f.enabled(Sections.customPages)) return const SizedBox.shrink();
    return const _DeferredHomeSection(
      storageKey: 'featuredPages',
      placeholder: SizedBox(height: 1),
      builder: _buildContent,
    );
  }

  static Widget _buildContent(BuildContext _) => const _FeaturedPagesContent();
}

class _FeaturedPagesContent extends ConsumerWidget {
  const _FeaturedPagesContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pages = featuredPages(ref.watch(customPagesProvider).value ?? const []);
    if (pages.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HomeSectionHeader(title: context.tr('featuredPagesTitle')),
          if (pages.length == 1)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: CustomPageCard(
                  key: Key('featuredPage-${pages.first.slug}'),
                  page: pages.first,
                ),
              ),
            )
          else
            ResponsiveGrid(children: [
              for (final p in pages) CustomPageCard(key: Key('featuredPage-${p.slug}'), page: p),
            ]),
        ],
      ),
    );
  }
}

class _DirEntry {
  final IconData icon;
  final String title, subtitle, path;
  const _DirEntry(this.icon, this.title, this.subtitle, this.path);
}

const _directory = [
  _DirEntry(Icons.menu_book_rounded, 'readings', 'dir_readings', '/readings'),
  _DirEntry(Icons.access_time_filled_rounded, 'massSchedule', 'dir_mass', '/mass-schedule'),
  _DirEntry(Icons.school_rounded, 'education', 'dir_edu', '/church-education'),
  _DirEntry(Icons.groups_rounded, 'activities', 'dir_act', '/church-activities'),
  _DirEntry(Icons.volunteer_activism_rounded, 'publicServices', 'dir_services', '/public-services'),
  _DirEntry(Icons.card_giftcard_rounded, 'donations', 'dir_donations', '/donations'),
  _DirEntry(Icons.church_rounded, 'about', 'dir_about', '/about'),
  _DirEntry(Icons.call_rounded, 'contact', 'dir_contact', '/contact'),
];

/// Admin-written announcement (settings/features banner fields).
class _AnnouncementBanner extends ConsumerWidget {
  final FeatureSettings features;
  const _AnnouncementBanner({required this.features});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = localProseDigits(context, context.pick(features.bannerAr, features.bannerEn));
    final rawLink = features.bannerLink.trim();
    final slugs = watchCustomLinkSlugs(ref, features, [rawLink]);
    final link = resolvePublicLink(
          rawLink,
          features: features,
          pageSlugs: slugs.pageSlugs,
          categorySlugs: slugs.categorySlugs,
        ) ??
        '';
    final pal = context.pal;
    final poster = pal.poster;
    final primary = pal.primary;
    final action = link.isEmpty
        ? null
        : OutlinedButton.icon(
            onPressed: () => isInternalAppLink(link) ? context.go(link) : openUrl(link),
            style: OutlinedButton.styleFrom(
              foregroundColor: primary,
              backgroundColor: poster.parchmentSurface,
              side: BorderSide(color: poster.goldBorder, width: 1.2),
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            iconAlignment: IconAlignment.end,
            icon: const ExcludeSemantics(child: Icon(Icons.arrow_forward_rounded, size: 17)),
            label: Semantics(
              label: actionSemanticLabel(context.tr('learnMore'), text),
              child: ExcludeSemantics(child: Text(context.tr('learnMore'))),
            ),
          );
    final headerRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ExcludeSemantics(child: Icon(Icons.campaign_outlined, color: primary)),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(fontWeight: FontWeight.w700, height: 1.6, color: poster.parchmentInk))),
      ],
    );
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          PositionedDirectional(
            top: 0,
            bottom: 0,
            start: 0,
            width: 5,
            child: ColoredBox(color: primary),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(21, 12, 16, 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final stack = action != null &&
                    (constraints.maxWidth < 420 || MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.4);
                if (stack) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerRow,
                      const SizedBox(height: 8),
                      Align(alignment: AlignmentDirectional.centerEnd, child: action),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: headerRow),
                    if (action != null) ...[const SizedBox(width: 14), action],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The golden-hour hero (the posters' first panel): the painting of the
/// church in the heavenly clouds — slow Ken Burns, drifting gold haze,
/// shimmering sun rays and the muted cloud loop on desktop web —
/// crossfading in over its poster frame. Phones keep that poster still
/// (no clip, no continuous light or cloud motion). With the red calligraphic welcome, the heavy maroon
/// name on a cream scrim, the optional subtitle / address ribbon, the verse
/// of the day and the CTAs.
class _Hero extends ConsumerWidget {
  final AsyncValue<ChurchSettings> settings;
  final FeatureSettings features;
  const _Hero({required this.settings, required this.features});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = settings.value;
    final hasError = s == null && settings.hasError;
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 900;
    final narrow = w < 600;
    final f = features;
    final readingsIso = isoDate(ref.watch(liturgicalDayProvider.select((d) => d.date)));
    final title = s == null ? '' : context.pick(f.heroTitleAr, f.heroTitleEn);
    final subtitle = s == null ? '' : context.pick(f.heroSubtitleAr, f.heroSubtitleEn);
    final pad = narrow ? 16.0 : (wide ? 40.0 : 24.0);
    final address = s == null ? '' : context.pick(s.addressAr, s.addressEn);
    final heroLine = subtitle.isNotEmpty ? subtitle : (f.heroShowAddress ? address : '');

    final text = Column(crossAxisAlignment: CrossAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
      if (hasError)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: _HomeErrorCard(
            key: const Key('heroError'),
            onRetry: () => ref.invalidate(settingsProvider),
          ),
        )
      else if (s == null)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: const PosterStateCard.loading(lineCount: 2),
        )
      else ...[
        TextScrim(
          opacity: 0.84,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: narrow ? 8 : 36, vertical: 12),
            child: PosterHeading(
              title.isNotEmpty ? title : context.pick(s.nameAr, s.nameEn),
              key: const Key('heroTitle'),
              accent: context.tr('heroAccent'),
              size: wide ? 56 : (narrow ? (w < 360 ? 30 : 34) : 44),
              glow: true,
            ),
          ),
        ),
        // The admin's hero subtitle as a ribbon; the address only when the
        // admin switches it on (features.heroShowAddress, default off): it
        // lives on the contact page, in the footer and on the map.
        if (heroLine.isNotEmpty) ...[
          const SizedBox(height: 8),
          TitleRibbon(heroLine, key: const Key('heroRibbon'), icon: subtitle.isNotEmpty ? null : Icons.place_outlined),
        ],
      ],
      SizedBox(height: narrow ? 14 : 20),
      _buildHeroCtaCluster(context, f: f, readingsIso: readingsIso),
      if (s != null) ...[
        SizedBox(height: narrow ? 14 : 18),
        // Verse of the day (settings/features.dailyVerse, ADR-024 / ADR-172):
        // placed below the primary CTAs so post-idle hydration fades in
        // smoothly without shifting any interactive button above it.
        const HeroVerse(),
      ],
    ]);

    final sealDpr = math.min(MediaQuery.devicePixelRatioOf(context), kHeroMaxDpr);
    final heroSealCacheW = (72 * sealDpr).round().clamp(1, ChurchSeal.pixelWidth);
    final hasNavbarSeal = Scaffold.maybeOf(context)?.hasAppBar ?? false;

    return ConstrainedBox(
      key: const Key('homeHero'),
      // Room under the content for the church rising from the mist; compact on
      // narrow mobile viewports so TopEventCard / NextMassCard surface above
      // or peeking at the initial fold.
      constraints: BoxConstraints(minHeight: wide ? 780 : (narrow ? 460 : 760)),
      child: Stack(children: [
        Positioned.fill(
          child: HeroStage(
            image: ArtAssets.heroForWidth(w),
            alignment: Alignment.bottomCenter,
            motion: ref.watch(effectiveHeroMotionProvider),
            tint: f.heroSeasonTint,
            video: ArtAssets.heroVideo,
            poster: narrow ? ArtAssets.heroPosterTall : ArtAssets.heroPoster,
          ),
        ),
        if (wide && !hasNavbarSeal)
          PositionedDirectional(
            top: 20,
            end: 24,
            child: PosterSealMedallion(
              key: const Key('homeHeroSeal'),
              size: 72,
              image: const AssetImage(ChurchSeal.asset),
              slotCacheWidth: heroSealCacheW,
              decorative: true,
            ),
          ),
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, wide ? 32 : (narrow ? 20 : 36), pad, wide ? 120 : (narrow ? 40 : 120)),
              child: SizedBox(width: double.infinity, child: text),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _buildHeroCtaCluster(
    BuildContext context, {
    required FeatureSettings f,
    required String readingsIso,
  }) {
    final primaryButtons = _buildPrimaryHeroCtas(context, f: f, readingsIso: readingsIso);
    final secondaryLinks = _buildSecondaryHeroLinks(context, f: f);
    return Column(
      key: const Key('heroCtaCluster'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (primaryButtons.isNotEmpty)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: primaryButtons,
          ),
        if (primaryButtons.isNotEmpty && secondaryLinks.isNotEmpty) const SizedBox(height: 6),
        if (secondaryLinks.isNotEmpty)
          TextScrim(
            opacity: 0.78,
            bleed: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 16,
              runSpacing: 4,
              children: secondaryLinks,
            ),
          ),
      ],
    );
  }

  List<Widget> _buildPrimaryHeroCtas(
    BuildContext context, {
    required FeatureSettings f,
    required String readingsIso,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final hasNavbar = Scaffold.maybeOf(context)?.hasAppBar ?? false;
    final readingsStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: poster.parchmentSurface.withValues(alpha: pal.dark ? 0.92 : 0.94),
      foregroundColor: poster.parchmentInk,
      side: BorderSide(color: poster.goldBorder, width: 1.3),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 14.5),
    );
    return <Widget>[
      if (f.routeEnabled('/mass-schedule'))
        FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            shape: const StadiumBorder(),
          ),
          onPressed: () => context.go('/mass-schedule'),
          icon: const Icon(Icons.access_time_filled_rounded, size: 20),
          label: Text(hasNavbar
              ? context.pick('جدول الصلوات اليوم', "Today's prayer schedule")
              : context.tr('massSchedule')),
        ),
      if (f.routeEnabled('/readings'))
        OutlinedButton.icon(
          key: const Key('heroReadingsButton'),
          style: readingsStyle,
          onPressed: () => context.go('/readings/$readingsIso'),
          icon: Icon(Icons.menu_book_rounded, size: 20, color: pal.primary),
          label: Text(context.tr('readings')),
        ),
    ];
  }

  List<Widget> _buildSecondaryHeroLinks(BuildContext context, {required FeatureSettings f}) {
    final pal = context.pal;
    final quietLinkStyle = TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: pal.primary,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 14),
    );
    return <Widget>[
      if (f.routeEnabled('/donations'))
        TextButton.icon(
          key: const Key('heroDonationsButton'),
          style: quietLinkStyle,
          onPressed: () => context.go('/donations'),
          icon: Icon(Icons.card_giftcard_rounded, size: 18, color: pal.primary),
          label: Text(context.tr('donations')),
        ),
      if (f.routeEnabled('/about'))
        TextButton.icon(
          style: quietLinkStyle,
          onPressed: () => context.go('/about'),
          icon: Icon(Icons.church_outlined, size: 18, color: pal.primary),
          label: Text(context.tr('aboutChurchCta')),
        )
      else if (f.routeEnabled('/contact'))
        TextButton.icon(
          style: quietLinkStyle,
          onPressed: () => context.go('/contact'),
          icon: Icon(Icons.call_rounded, size: 18, color: pal.primary),
          label: Text(context.tr('contact')),
        ),
    ];
  }
}

/// Patron saints (UX standard: "who the church is" before "what it offers"),
/// as a poster card: the Nile at sunset with the painted patrons on either
/// side (decoration), «شفعاء كنيستنا», and one panel per saint with the
/// saint's own icon (when uploaded) in a gold halo, two lines of the life and
/// a link to the saint's page.
class _PatronsTeaser extends ConsumerWidget {
  const _PatronsTeaser();

  static const _skeleton = Padding(
    key: Key('patronsBandSkeleton'),
    padding: EdgeInsets.only(top: 28),
    child: PosterStateCard.loading(lineCount: 3, skeletonHeight: 200),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(featuresProvider);
    if (!f.enabled(Sections.saints) || !f.routeEnabled('/about')) return const SizedBox.shrink();
    return const _DeferredHomeSection(
      storageKey: 'patrons',
      placeholder: _skeleton,
      builder: _buildContent,
    );
  }

  static Widget _buildContent(BuildContext _) => const _PatronsTeaserContent();
}

class _PatronsTeaserContent extends ConsumerWidget {
  const _PatronsTeaserContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(featuresProvider);
    final saintsAsync = ref.watch(saintsProvider);
    if (saintsAsync.isLoading && !saintsAsync.hasValue) return _PatronsTeaser._skeleton;
    final saints = saintsAsync.value ?? const <Saint>[];
    if (saints.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 1000;
    final narrow = w < 600;
    final halo = narrow ? 92.0 : 128.0;

    Widget saintPanel(Saint saint) {
      final name = context.pick(saint.nameAr, saint.nameEn);
      final hasBio = saint.bioAr.trim().isNotEmpty || saint.bioEn.trim().isNotEmpty;
      final path = cardDetailPath(
        DetailKind.saint,
        saint.id,
        saint.details,
        hasContent: hasBio || itemDetailsHasDetailOnlyContent(saint.details),
      );
      final hasAdminImage = f.showImages && saint.image != null;
      final painting = hasAdminImage ? null : ArtAssets.paintingForSaint(saint.id);
      final compact = w < 440;
      final portrait = HaloPortrait(
        size: halo,
        child: ItemImage(
          image: hasAdminImage ? saint.image : null,
          size: halo,
          circle: true,
          enlargeOnTap: false,
          alignment: kPortraitAlignment,
          label: name,
          // No uploaded icon: the painted patron (decorative) or a cross.
          placeholder: painting == null
              ? const HaloCrossFill()
              : Image.asset(
                  painting,
                  fit: BoxFit.cover,
                  alignment: kPortraitAlignment,
                  excludeFromSemantics: true,
                  // Width only: both axes would decode the 720×894 portrait
                  // into a square and squash the face before the crop.
                  cacheWidth: (halo * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 720),
                ),
        ),
      );
      final details = Column(
        crossAxisAlignment: compact ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Column(
              crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  textAlign: compact ? TextAlign.center : TextAlign.start,
                  style: displayStyle(context, size: narrow ? 20 : 24, color: context.pal.primary),
                ),
                const SizedBox(height: 2),
                Text(
                  context.pick(saint.bioAr, saint.bioEn),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.pal.ink, fontSize: 14, height: 1.7),
                ),
              ],
            ),
          ),
          if (path != null) DetailsLink(path: path, title: name, id: saint.id),
        ],
      );
      return PosterSurfaceCard(
        key: ValueKey('homePatron-${saint.id}'),
        variant: PosterSurfaceVariant.parchment,
        elevated: false,
        padding: EdgeInsets.zero,
        child: DetailTapArea(
          path: path,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [portrait, const SizedBox(height: 12), details],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [portrait, const SizedBox(width: 16), Expanded(child: details)],
                  ),
          ),
        ),
      );
    }

    final showPaintedMoses = !saints.any((s) => s.id == 'moses-black' && f.showImages && s.image != null);
    final showPaintedMaximus = !saints.any((s) => s.id == 'maximus-domadius' && f.showImages && s.image != null);
    final panels = ResponsiveGrid(
      maxColumns: 2,
      minItemWidth: 380,
      spacing: 18,
      equalRowHeights: true,
      children: [for (final s in saints.take(2)) saintPanel(s)],
    );
    final pal = context.pal;

    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(color: pal.shadow(0.14), blurRadius: 24, offset: const Offset(0, 8), spreadRadius: -8),
          ],
        ),
        child: ClipRRect(
          key: const Key('patronsBand'),
          borderRadius: BorderRadius.circular(28),
          child: Stack(children: [
            // Lazy: the band is below the fold on every screen.
            Positioned.fill(
              child: LazyArt(
                placeholder: ColoredBox(color: pal.surfaceAlt),
                builder: (_) => ExcludeSemantics(
                  child: sceneArt(
                    context,
                    Image.asset(
                      ArtAssets.nile,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, 0.2),
                      cacheWidth: heroCacheWidth(context, ArtAssets.nile),
                    ),
                  ),
                ),
              ),
            ),
            // Soft top/bottom mist fade so the Nile band dissolves gently into the page canvas.
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    key: const Key('patronsBandEdgeFade'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          pal.background.withValues(alpha: 0.72),
                          pal.background.withValues(alpha: 0.0),
                          pal.background.withValues(alpha: 0.0),
                          pal.background.withValues(alpha: 0.62),
                        ],
                        stops: const [0.0, 0.16, 0.84, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (wide && showPaintedMoses)
              PositionedDirectional(
                start: -10,
                bottom: 0,
                width: 230,
                child: LazyArt(
                  placeholder: const SizedBox(height: 280),
                  builder: (_) => _PaintedPatron(ArtAssets.saintMoses),
                ),
              ),
            if (wide && showPaintedMaximus)
              PositionedDirectional(
                end: -10,
                bottom: 0,
                width: 230,
                child: LazyArt(
                  placeholder: const SizedBox(height: 280),
                  builder: (_) => _PaintedPatron(ArtAssets.saintMaximusDomadius),
                ),
              ),
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                wide && showPaintedMoses ? 190 : (narrow ? 12 : 24),
                0,
                wide && showPaintedMaximus ? 190 : (narrow ? 12 : 24),
                28,
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextScrim(
                  opacity: 0.8,
                  bleed: const EdgeInsets.symmetric(horizontal: 56, vertical: 28),
                  child: _HomeSectionHeader(
                    title: context.tr('patronsOfOurChurch'),
                    accent: context.tr('accentPatrons'),
                    trailing: OutlinedButton.icon(
                      onPressed: () => context.go('/about'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        backgroundColor: pal.poster.parchmentSurface,
                        foregroundColor: pal.primary,
                        side: BorderSide(color: pal.poster.goldBorder, width: 1.3),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      iconAlignment: IconAlignment.end,
                      icon: const ExcludeSemantics(child: Icon(Icons.arrow_forward_rounded, size: 17)),
                      label: Text(context.tr('aboutChurchCta')),
                    ),
                  ),
                ),
                panels,
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A painted patron at the side of the patrons band, its edges dissolving
/// into the scene. Decorative (AI painting, not a real icon).
class _PaintedPatron extends StatelessWidget {
  final String asset;
  const _PaintedPatron(this.asset);

  @override
  Widget build(BuildContext context) {
    final scrim = context.pal.surfaceAlt;
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 4 / 5,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              asset,
              fit: BoxFit.cover,
              cacheWidth: slotCacheWidth(context, asset, 230),
            ),
            IgnorePointer(
              child: DecoratedBox(
                key: const Key('paintedPatronFade'),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    radius: 0.62,
                    colors: [
                      scrim.withValues(alpha: 0),
                      scrim.withValues(alpha: 0),
                      scrim,
                    ],
                    stops: const [0, 0.6, 1],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickContacts extends ConsumerWidget {
  const _QuickContacts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncSection<ChurchSettings>(
      provider: settingsProvider,
      retry: settingsProvider,
      loading: const PosterStateCard.loading(skeletonHeight: 168),
      builder: (context, s) {
        final pal = context.pal;
        final poster = pal.poster;
        final narrow = MediaQuery.sizeOf(context).width < 600;
        final features = ref.watch(featuresProvider);
        final contactEnabled = features.routeEnabled('/contact');
        final contactFormEnabled = contactEnabled && features.enabled(Sections.contactForm);
        final effectiveContact = contactFormEnabled
            ? effectiveContactSettings(
                stored: ref.watch(contactSettingsProvider).value,
                weddingBookingOff: features.weddingBookingOff,
                seasons: ref.watch(seasonsProvider).value ?? const <Season>[],
                now: ref.watch(seasonsScheduleNowProvider),
              )
            : null;
        final hallBookingEnabled =
            effectiveContact != null && effectiveContact.visible.any((c) => c.isBooking);
        final actionStyle = OutlinedButton.styleFrom(
          foregroundColor: pal.primary,
          backgroundColor: pal.dark ? pal.primary.withValues(alpha: 0.14) : poster.parchmentSurface,
          side: BorderSide(color: poster.goldBorder, width: 1.2),
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
        );
        return PosterSurfaceCard(
          key: const Key('homeQuickContactsCard'),
          variant: PosterSurfaceVariant.parchment,
          padding: EdgeInsets.all(narrow ? Space.m : Space.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    ExcludeSemantics(child: Icon(Icons.call_rounded, color: pal.primary, size: 22)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        context.tr('phones'),
                        style: displayStyle(context, size: 22, color: pal.primary, height: 1.3),
                      ),
                    ),
                  ]),
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 14),
                    child: ExcludeSemantics(
                      child: SizedBox(
                        key: const Key('quickContactsGoldDivider'),
                        height: 1,
                        width: double.infinity,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: AlignmentDirectional.centerStart,
                              end: AlignmentDirectional.centerEnd,
                              colors: [
                                poster.gold.withValues(alpha: 0.0),
                                poster.gold.withValues(alpha: 0.62),
                                poster.gold.withValues(alpha: 0.0),
                              ],
                              stops: const [0.0, 0.5, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  for (final p in s.phones.take(3)) PhoneRow(phone: p),
                ],
              ),
              if (contactEnabled)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (hallBookingEnabled)
                          FilledButton.icon(
                            key: const Key('quickBookHallButton'),
                            onPressed: () => context.go('/contact?category=halls'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              tapTargetSize: MaterialTapTargetSize.padded,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                fontFamily: AppFonts.body,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            icon: const ExcludeSemantics(child: Icon(Icons.event_available_rounded, size: 17)),
                            label: Text(context.tr('bookHall')),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => context.go('/contact'),
                          style: actionStyle,
                          iconAlignment: IconAlignment.end,
                          icon: const ExcludeSemantics(child: Icon(Icons.arrow_forward_rounded, size: 17)),
                          label: Text(context.tr('contact')),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Phone line with call (+ WhatsApp for mobiles) buttons.
class PhoneRow extends StatelessWidget {
  final PhoneEntry phone;

  /// Names the line in the buttons' tooltips / screen-reader labels
  /// ("Call — Church office 0100…"); defaults to the phone's label + number.
  final String? semanticLabel;
  const PhoneRow({super.key, required this.phone, this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    final normalizedNumber = normalizeDigits(phone.number);
    final target = semanticLabel ?? '${context.pick(phone.labelAr, phone.labelEn)} $normalizedNumber'.trim();
    // Avoid LayoutBuilder here so PhoneRow stays compatible with callers that
    // measure intrinsic dimensions (e.g. responsive grids on desktop).
    final width = MediaQuery.sizeOf(context).width;
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final isWide = width >= 900;
    final stacked = width < 360 || (width < 440 && textScale >= 1.35);
    final numberBlock = MergeSemantics(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          context.pick(phone.labelAr, phone.labelEn),
          style: TextStyle(color: context.pal.poster.parchmentMuted, fontSize: 13),
        ),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            normalizedNumber,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: 0.5),
          ),
        ),
      ]),
    );
    final btnStyle = IconButton.styleFrom(
      side: BorderSide(color: context.pal.poster.goldBorder, width: 1.0),
    );
    final callBtn = IconButton.filledTonal(
      tooltip: actionSemanticLabel(context.tr('call'), target),
      style: btnStyle,
      onPressed: () => callPhone(phone.number),
      icon: Icon(Icons.call, color: context.pal.primary),
    );
    final waBtn = phone.isMobile
        ? IconButton.filledTonal(
            tooltip: actionSemanticLabel(context.tr('whatsapp'), target),
            style: btnStyle,
            onPressed: () => openWhatsApp(phone.number),
            icon: const Icon(Icons.chat_rounded, color: whatsappGreen),
          )
        : null;
    final Widget layout;
    if (isWide) {
      layout = Align(
        alignment: AlignmentDirectional.centerStart,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: numberBlock),
          const SizedBox(width: 20),
          callBtn,
          if (waBtn != null) ...[const SizedBox(width: 4), waBtn],
        ]),
      );
    } else if (stacked) {
      layout = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        numberBlock,
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          callBtn,
          if (waBtn != null) ...[const SizedBox(width: 8), waBtn],
        ]),
      ]);
    } else {
      layout = Row(children: [
        Expanded(child: numberBlock),
        callBtn,
        ?waBtn,
      ]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: layout,
    );
  }
}

/// "Verse of the day" (settings/features.dailyVerse, ADR-024) in the hero,
/// set straight on the hero like the title (no panel): Ruqaa verse in ink
/// between « », reference in gold (the fixed settings verse's typography
/// before PR #17), on the title's kind of soft radial glow plus a halo of
/// the scene colour around every glyph ([HaloText], like the title's halo) —
/// no box. Both colours are checked ≥ 4.5:1 on every theme (`verseGrounds`). Today's Cairo verse or the
/// admin's fixed one. Nothing while the section ([Sections.dailyVerse]) is
/// off, before settings/features arrives (no flash) or while the bundled
/// list loads.
/// Text with a halo of the scene colour [ground] hugging every glyph: a solid
/// outline ([outline] px each side, painted under the text by an unlabelled
/// copy) that fades out through soft shadows — like the hero title's halo, no
/// box. The hero verse's colours are checked on the scene colour at
/// [ThemePalette.verseScrimAlpha] (`verseGrounds`); the halo keeps at least
/// that ground beside every stroke even where the radial glow fades (tested
/// over black and white frames in `test/golden_hour_test.dart`).
class HaloText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final Color ground;
  final double outline;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  const HaloText(this.text,
      {super.key, required this.style, required this.ground, this.outline = 3.0, this.textAlign, this.textDirection});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final halo = base.copyWith(
      color: null,
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outline * 2
        ..strokeJoin = StrokeJoin.round
        ..color = ground,
      shadows: [
        Shadow(color: ground.withValues(alpha: 0.9), blurRadius: 8),
        Shadow(color: ground.withValues(alpha: 0.7), blurRadius: 18),
      ],
    );
    final dir = textDirection ?? Directionality.of(context);
    return Stack(children: [
      Positioned.fill(
        child: ExcludeSemantics(
          child: RichText(
            text: TextSpan(text: text, style: halo),
            textAlign: textAlign ?? TextAlign.start,
            textDirection: dir,
            textScaler: MediaQuery.textScalerOf(context),
          ),
        ),
      ),
      Text(text, style: style, textAlign: textAlign, textDirection: dir),
    ]);
  }
}

class HeroVerse extends ConsumerWidget {
  const HeroVerse({super.key});

  static Widget _loadingSlot(BuildContext context) =>
      SizedBox(key: const Key('heroVerseLoading'), height: MediaQuery.sizeOf(context).width < 600 ? 148 : 152);

  static ({Verse? verse, bool loading}) _resolveVerse(
    WidgetRef ref,
    FeatureSettings features,
    DateTime liturgicalDate,
  ) {
    final hasFixedVerse =
        features.dailyVerse.mode == DailyVerseConfig.fixed && features.dailyVerse.textAr.trim().isNotEmpty;
    if (hasFixedVerse) {
      return (
        verse: resolveSeasonalVerse(features.dailyVerse, const [], liturgicalDate, day: liturgicalDate),
        loading: false,
      );
    }
    // Season verse set (ADR-042): read only when an admin set season verses.
    // Hold the verse until seasons settle so the general verse never flashes
    // and the bundled asset is never fetched when a season set applies.
    final seasons = features.seasonVerses.isEmpty ? null : ref.watch(seasonsProvider);
    if (seasons != null && !seasons.hasValue && !seasons.hasError) {
      return (verse: null, loading: true);
    }
    final seasonSet = seasons == null
        ? const <Verse>[]
        : features.seasonVerses.activeSetForLiturgicalDate(seasons.value ?? const <Season>[], liturgicalDate);
    if (seasonSet.isNotEmpty) {
      return (
        verse: resolveSeasonalVerse(features.dailyVerse, const [], liturgicalDate,
            day: liturgicalDate, seasonSet: seasonSet),
        loading: false,
      );
    }
    final verseState = ref.watch(dailyVerseForDayProvider(dayOfYear(liturgicalDate)));
    return (verse: verseState.value, loading: !verseState.hasValue && !verseState.hasError);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featuresReadyProvider)) return const SizedBox.shrink();
    final features = ref.watch(featuresProvider);
    if (!features.enabled(Sections.dailyVerse)) return const SizedBox.shrink();
    final liturgicalDate = ref.watch(liturgicalDayProvider.select((d) => d.date));
    final resolved = _resolveVerse(ref, features, liturgicalDate);
    final verse = resolved.verse;
    if (verse == null) {
      // Hold an unobtrusive slot while seasons or bundled verses load,
      // avoiding a CTA button jump.
      return resolved.loading ? _loadingSlot(context) : const SizedBox.shrink();
    }
    final narrow = MediaQuery.sizeOf(context).width < 600;
    // ADR-047: English text on the English site when the verse has it, else
    // the Arabic text with its Arabic reference (never mixed).
    final shown = verse.display(english: !context.isAr);
    final reference = shown.ref;
    final readingsEnabled = features.routeEnabled('/readings');
    final readingsPath = '/readings/${isoDate(liturgicalDate)}?tab=verse';
    String buildShareText() => formatVerseShareText(
          verse: shown.text,
          ref: reference,
          parishName: shareParishName(context, ref.read(settingsProvider).value),
          path: readingsEnabled ? readingsPath : '/',
          english: !context.isAr,
        );

    final verseContent = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: PosterSurfaceCard(
        key: const Key('heroVerse'),
        variant: PosterSurfaceVariant.parchment,
        radius: 24,
        padding: EdgeInsets.symmetric(horizontal: narrow ? 14 : 28, vertical: narrow ? 14 : 18),
        child: Semantics(
          container: true,
          label: context.tr('dailyVerse'),
          child: Column(children: [
            Semantics(
              attributedLabel: !context.isAr && shown.rtl
                  ? localizedAttributedString('«${shown.text}»', locale: const Locale('ar'))
                  : null,
              child: Text(shown.rtl ? '«${shown.text}»' : '“${shown.text}”',
                  key: const Key('dailyVerseText'),
                  textAlign: TextAlign.center,
                  textDirection: shown.rtl ? TextDirection.rtl : TextDirection.ltr,
                  style: TextStyle(
                      fontFamily: AppFonts.body,
                      fontWeight: FontWeight.w600,
                      fontSize: shown.rtl ? (narrow ? 19 : 24) : (narrow ? 18 : 22),
                      color: context.pal.poster.parchmentInk,
                      height: shown.rtl ? 1.8 : 1.5)),
            ),
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: SizedBox(
                  key: const Key('heroVerseDivider'),
                  width: 48,
                  height: 1,
                  child: ColoredBox(color: context.pal.poster.goldBorder),
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                if (reference.isNotEmpty)
                  () {
                    final refRtl = shown.rtl || reference != verse.refEn.trim();
                    final displayRef = formatBidiScriptureRef(
                      refRtl ? localProseDigits(context, reference) : reference,
                      isRtl: refRtl,
                    );
                    return Semantics(
                      attributedLabel: !context.isAr && refRtl
                          ? localizedAttributedString(reference, locale: const Locale('ar'))
                          : null,
                      child: Text(displayRef,
                          key: const Key('dailyVerseRef'),
                          textDirection: refRtl ? TextDirection.rtl : TextDirection.ltr,
                          style: TextStyle(color: context.pal.goldText, fontSize: 13, fontWeight: FontWeight.w700)),
                    );
                  }(),
                WhatsAppShareAction.icon(
                  key: const Key('heroVerseWhatsappShare'),
                  title: context.tr('dailyVerse'),
                  path: readingsEnabled ? readingsPath : '/',
                  textBuilder: buildShareText,
                ),
                CompactShareButton(
                  key: const Key('heroVerseShareButton'),
                  title: context.tr('dailyVerse'),
                  color: context.pal.primary,
                  onTap: () => shareCardText(
                    context,
                    title: context.tr('dailyVerse'),
                    text: buildShareText(),
                  ),
                ),
              ],
            ),
          ]),
        ),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return verseContent;
    return _HeroVerseFade(child: verseContent);
  }
}

class _HeroVerseFade extends StatefulWidget {
  final Widget child;
  const _HeroVerseFade({required this.child});

  @override
  State<_HeroVerseFade> createState() => _HeroVerseFadeState();
}

class _HeroVerseFadeState extends State<_HeroVerseFade> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addStatusListener(_onStatus);
  late final CurvedAnimation _opacity = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
  bool _done = false;
  bool _started = false;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_done && mounted) {
      setState(() => _done = true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _done = true;
      _controller.value = 1;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}
