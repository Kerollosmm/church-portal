import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart';
import '../../domain/daily_verse.dart';
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/reminders.dart' show EventKey, isoDate;
import '../../domain/schedule.dart';
import '../../domain/schedule_snapshot.dart';
import '../../domain/season_verses.dart';
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/a11y.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/item_image.dart';
import '../widgets/map_embed.dart';
import '../widgets/milestone_card.dart';
import '../widgets/golden.dart';
import '../widgets/poster_system.dart';
import '../widgets/program_details.dart' show servicePlace, serviceWithPlace;
import '../widgets/remind_me.dart';
import '../widgets/today_widgets.dart';
import '../widgets/custom_section_widgets.dart' show CustomPageCard, categoryIcon;

const Map<String, List<String>> _homeStrings = {
  'dir_donations': ['طرق التبرع والعطاء للكنيسة', 'Ways to give and support the church'],
};

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(_homeStrings);
    final settings = ref.watch(settingsProvider);
    final features = ref.watch(featuresProvider);
    final wide = MediaQuery.sizeOf(context).width >= 900;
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
        final pairedMassWide = MediaQuery.sizeOf(context).width >= 1100;
        children.add(Padding(
          key: const ValueKey('home-nextMass+quickContacts'),
          padding: const EdgeInsets.only(bottom: 12),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                flex: first ? 3 : 2,
                child: first ? _DeferredNextMassCard(wideLayout: pairedMassWide) : const _QuickContacts(),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: first ? 2 : 3,
                child: first ? const _QuickContacts() : _DeferredNextMassCard(wideLayout: pairedMassWide),
              ),
            ]),
          ),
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
        void retryMap() => ref.invalidate(settingsProvider);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PosterSectionHeader(title: context.tr('location'), accent: context.tr('accentLocation')),
          const SizedBox(height: Space.m),
          if (s != null)
            ChurchMap(settings: s)
          else if (settings.hasError)
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              onTap: retryMap,
              child: PosterStateCard.error(
                key: const Key('homeMapError'),
                message: context.tr('loadFailed'),
                icon: Icons.refresh,
                retryLabel: context.tr('retry'),
                onRetry: retryMap,
              ),
            )
          else
            const PosterStateCard.loading(lineCount: 3, skeletonHeight: 280),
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

class _DeferredHomeSectionState extends ConsumerState<_DeferredHomeSection>
    with ViewportVisibility<_DeferredHomeSection> {
  bool _active = false;
  bool _restored = false;
  ScrollPosition? _scrollPosition;
  bool _userScrolled = false;

  @override
  double get viewportLead => 400;

  @override
  bool get shouldTrackViewportVisibility => !_active;

  void _detachScrollListeners() {
    detachViewportVisibility();
    _scrollPosition?.removeListener(_onScroll);
    _scrollPosition = null;
  }

  @override
  void didChangeDependencies() {
    if (!_restored) {
      _restored = true;
      if (PageStorage.maybeOf(context)?.readState(context, identifier: ('deferredHome', widget.storageKey)) == true) {
        _active = true;
      }
    }
    super.didChangeDependencies();
    if (_active) {
      _detachScrollListeners();
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (position != null && position.hasPixels && position.pixels != 0) {
      _userScrolled = true;
    }
    if (position == _scrollPosition) return;
    _scrollPosition?.removeListener(_onScroll);
    _scrollPosition = position;
    _scrollPosition?.addListener(_onScroll);
  }

  @override
  void dispose() {
    _detachScrollListeners();
    super.dispose();
  }

  void _onScroll() {
    if (_active) return;
    if ((_scrollPosition?.pixels ?? 0) != 0) {
      _userScrolled = true;
      if (visibleInViewport && !_active) _activate();
    }
  }

  bool _isInInitialViewport() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return false;
    final top = box.localToGlobal(Offset.zero).dy;
    final screen = MediaQuery.sizeOf(context).height;
    return top < screen && top + box.size.height > 0;
  }

  void _activate() {
    if (_active || !mounted) return;
    _active = true;
    _detachScrollListeners();
    PageStorage.maybeOf(context)?.writeState(context, true, identifier: ('deferredHome', widget.storageKey));
    setState(() {});
  }

  @override
  void onViewportVisibility(bool visible) {
    // Before scrolling, only activate placeholders that genuinely intersect
    // the visible viewport (e.g. tall desktop displays), avoiding eager
    // activation of items merely sitting within [viewportLead] on first layout.
    if (visible && (_userScrolled || _isInInitialViewport())) _activate();
  }

  @override
  Widget build(BuildContext context) => _active ? widget.builder(context) : widget.placeholder;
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

class _DeferredNextMassCard extends StatelessWidget {
  final bool? wideLayout;
  const _DeferredNextMassCard({this.wideLayout});

  @override
  Widget build(BuildContext context) => _DeferredHomeSection(
        storageKey: 'nextMass',
        placeholder: const PosterStateCard.loading(
          variant: PosterSurfaceVariant.espresso,
          lineCount: 3,
          skeletonHeight: 160,
        ),
        builder: (_) => _HomeNextServiceCard(wideLayout: wideLayout),
      );
}

class _HomeNextServiceCard extends ConsumerWidget {
  final bool? wideLayout;
  const _HomeNextServiceCard({this.wideLayout});

  static String _hm(BuildContext context, DateTime t) {
    final c = CairoTime.fromInstant(t);
    final hm = '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
    return context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lits = ref.watch(liturgiesProvider);
    final seasons = ref.watch(seasonsProvider);
    final waitingSeasons = ref.watch(seasonsGateWaitingProvider);
    final scheduleNow = ref.watch(seasonsScheduleNowProvider);

    if ((!lits.hasValue && lits.hasError) || (!seasons.hasValue && seasons.hasError)) {
      return PosterStateCard.error(
        key: const Key('homeNextServiceError'),
        variant: PosterSurfaceVariant.espresso,
        message: context.tr('loadFailed'),
        retryLabel: context.tr('retry'),
        onRetry: () {
          if (!lits.hasValue) ref.invalidate(liturgiesProvider);
          if (!seasons.hasValue) ref.invalidate(seasonsProvider);
        },
      );
    }
    if ((!lits.hasValue && lits.isLoading) || waitingSeasons) {
      return const PosterStateCard.loading(
        key: Key('homeNextServiceLoading'),
        variant: PosterSurfaceVariant.espresso,
        lineCount: 3,
        skeletonHeight: 160,
      );
    }
    final s = ref.watch(settingsProvider).value;
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    final loadedSeasons = seasons.value ?? const <Season>[];
    final presentation = resolveNextMassPresentation(
      ScheduleSource(liturgies: lits.value ?? const [], seasons: loadedSeasons, opts: opts),
      now: scheduleNow,
      index: ref.watch(scheduleIndexProvider),
      precomputedResult: ref.watch(nextMassProvider),
    );
    final r = presentation.result;
    if (r.isEmpty) {
      return PosterStateCard.empty(
        key: const Key('homeNextServiceEmpty'),
        variant: PosterSurfaceVariant.espresso,
        message: context.tr('noUpcoming'),
        icon: Icons.event_busy,
      );
    }
    final shown = [r.happeningNow, r.next].whereType<LiturgyOccurrence>();
    final todayDay = CairoTime.startOfDay(CairoTime.fromInstant(scheduleNow));
    final seasonal = activeSeasonsAt(loadedSeasons, scheduleNow).any((se) => se.replacesOn(todayDay)) ||
        shown.any((o) => o.liturgy.type != 'mass');
    final contactSettings = ref.watch(featuresProvider.select((f) => f.enabled(Sections.contactInfo))) ? s : null;
    final body = _buildLoadedBody(
      context,
      ref,
      (
        result: r,
        presentation: presentation,
        opts: opts,
        seasons: loadedSeasons,
        settings: s,
        contactSettings: contactSettings,
        seasonal: seasonal,
      ),
    );
    return PosterSurfaceCard(
      key: const Key('homeNextServiceCard'),
      variant: PosterSurfaceVariant.espresso,
      padding: const EdgeInsets.all(Space.posterCard),
      child: body,
    );
  }

  Widget _buildLoadedBody(
    BuildContext context,
    WidgetRef ref,
    ({
      NextMassResult result,
      NextMassPresentation presentation,
      ProgramOptions opts,
      List<Season> seasons,
      ChurchSettings? settings,
      ChurchSettings? contactSettings,
      bool seasonal,
    }) data,
  ) {
    final poster = context.pal.poster;
    final r = data.result;
    final children = <Widget>[
      PosterSectionHeader(
        title: context.tr(data.seasonal ? 'nextPrayer' : 'nextMass'),
        titleSize: 22,
        onEspresso: true,
        trailing: TextButton.icon(
          key: const Key('homeFullScheduleCta'),
          onPressed: () => context.go('/mass-schedule'),
          style: TextButton.styleFrom(
            foregroundColor: poster.gold,
            minimumSize: const Size(48, 48),
          ),
          icon: const Icon(Icons.calendar_month_rounded, size: 18),
          label: Text(context.tr('fullSchedule')),
        ),
      ),
      const SizedBox(height: Space.m),
    ];
    if (r.activeSeasons.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: PosterStatusBadge(
          label: seasonModeCardLabel(r.activeSeasons, arabic: context.isAr),
          icon: Icons.auto_awesome,
          tone: PosterBadgeTone.gold,
        ),
      ));
    }
    if (r.happeningNow != null) {
      children.add(_buildHappeningNow(context, r.happeningNow!, data.opts, data.presentation.nowParallel));
    }
    if (r.next != null) {
      return _buildNextOccurrence(context, ref, children, data);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children);
  }

  Widget _buildHappeningNow(
    BuildContext context,
    LiturgyOccurrence occ,
    ProgramOptions opts,
    List<Liturgy> nowParallel,
  ) {
    final poster = context.pal.poster;
    final lineHasVenue = context.pick(occ.liturgy.placeAr, occ.liturgy.placeEn).trim().isEmpty;
    final nowParallelText = parallelSummary(context, opts, nowParallel);
    return Container(
      key: const Key('happeningNowBox'),
      padding: const EdgeInsets.all(10),
      margin: const EdgeInsets.only(bottom: Space.m),
      decoration: BoxDecoration(
        color: poster.maroonSurface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: poster.gold.withValues(alpha: 0.45), width: kPosterBorderWidth),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PosterStatusBadge(label: context.tr('happeningNow'), icon: Icons.circle, tone: PosterBadgeTone.success),
            Text(
              serviceWithPlace(context, opts, occ.liturgy),
              key: const Key('happeningNowLine'),
              style: TextStyle(fontWeight: FontWeight.w700, color: poster.espressoInk),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 6),
          child: Text(
            context.tr('untilTime', {'t': _hm(context, occ.end)}),
            key: const Key('happeningNowUntil'),
            style: TextStyle(color: poster.gold, fontWeight: FontWeight.w700),
          ),
        ),
        ProgramDetails(occ.liturgy.program, showVenue: !lineHasVenue, parallelText: nowParallelText),
      ]),
    );
  }

  Widget _buildNextOccurrence(
    BuildContext context,
    WidgetRef ref,
    List<Widget> children,
    ({
      NextMassResult result,
      NextMassPresentation presentation,
      ProgramOptions opts,
      List<Season> seasons,
      ChurchSettings? settings,
      ChurchSettings? contactSettings,
      bool seasonal,
    }) data,
  ) {
    final n = data.result.next!;
    final dayLabel = switch (n.dayOffset) {
      0 => context.tr('today'),
      1 => context.tr('tomorrow'),
      _ => context.inDays(n.dayOffset),
    };
    final timeRaw = context.isAr
        ? formatRangeArabic(n.liturgy.start, n.liturgy.end)
        : formatRangeLatin(n.liturgy.start, n.liturgy.end);
    final liturgyTitle = context.pick(n.liturgy.nameAr, n.liturgy.nameEn);
    final placeText = servicePlace(context, data.opts, n.liturgy);
    final recurUntil = liturgyRecurUntil(n.liturgy, seasons: data.seasons, now: n.start);
    final sharePath = n.liturgy.seasonKey != null ? '/mass-schedule?season=1' : '/mass-schedule?season=0';
    final shareTitle = '${context.tr(n.liturgy.type == 'mass' ? 'nextMass' : 'nextPrayer')} — $liturgyTitle';
    final shareText = formatScheduleShareText(
      title: shareTitle,
      day: '$dayLabel • ${weekdayLabel(context, n.start.weekday)}',
      time: timeRaw,
      location: placeText,
      path: sharePath,
      highlightId: n.liturgy.id,
      english: !context.isAr,
    );
    final calendarData = liturgyCalendarData(
      context,
      n.liturgy,
      schedule: (startsAt: n.start, endsAt: n.end, recurUntil: recurUntil),
      target: (
        location: calendarLocation(context, data.contactSettings, place: placeText),
        path: '$sharePath&highlight=${Uri.encodeQueryComponent(n.liturgy.id)}',
      ),
    );
    final infoColumn = _buildNextInfoColumn(
      context,
      ref,
      (occ: n, dayLabel: dayLabel, timeRaw: timeRaw, liturgyTitle: liturgyTitle, settings: data.settings),
    );
    final actions = _buildNextActions(
      context,
      (occ: n, recurUntil: recurUntil, shareTitle: shareTitle, shareText: shareText, sharePath: sharePath),
    );
    final useWideRow = wideLayout ?? (MediaQuery.sizeOf(context).width >= 600);
    children.add(_buildNextRowOrStack(infoColumn, actions, wide: useWideRow));
    return EventCardLongPress(
      onLongPress: () => showEventCardMenu(
        context,
        title: liturgyTitle,
        calendar: calendarData,
        onShare: () => shareCardText(context, title: shareTitle, text: shareText),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Widget _buildNextInfoColumn(
    BuildContext context,
    WidgetRef ref,
    ({LiturgyOccurrence occ, String dayLabel, String timeRaw, String liturgyTitle, ChurchSettings? settings}) info,
  ) {
    final poster = context.pal.poster;
    final n = info.occ;
    final today = ref.watch(todaySettingsProvider);
    final eve = today.isEveService(n.start, lat: info.settings?.lat, lng: info.settings?.lng);
    final weekdayText = eve
        ? context.tr('eveOf', {'d': weekdayLabel(context, CairoTime.at(n.start.year, n.start.month, n.start.day + 1).weekday)})
        : weekdayLabel(context, n.start.weekday);
    final tabPrimary = eve && n.dayOffset == 0 ? context.tr('tonight') : info.dayLabel;
    final place = context.pick(n.liturgy.placeAr, n.liturgy.placeEn);
    final audience = context.pick(n.liturgy.audienceAr, n.liturgy.audienceEn);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PosterDateTab(
          key: const Key('homeNextServiceDateTab'),
          label: tabPrimary,
          secondaryLabel: weekdayText,
          selected: true,
          isolateBidi: false,
          onTap: () => context.go('/mass-schedule'),
        ),
        const SizedBox(height: Space.m),
        Text(
          info.liturgyTitle,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: poster.espressoInk),
        ),
        if (info.timeRaw.isNotEmpty) ...[
          const SizedBox(height: Space.xs),
          Text(
            posterIsolateBidi(info.timeRaw),
            textDirection: context.isAr ? TextDirection.rtl : TextDirection.ltr,
            style: displayStyle(context, size: 26, color: poster.gold, height: 1.3),
          ),
        ],
        if (place.isNotEmpty) ...[
          const SizedBox(height: Space.xs),
          Text(place, style: TextStyle(color: poster.espressoMuted, fontSize: 14, height: 1.5)),
        ],
        if (audience.isNotEmpty)
          Text(audience, style: TextStyle(color: poster.espressoMuted, fontSize: 13.5, height: 1.5)),
      ],
    );
  }

  List<Widget> _buildNextActions(
    BuildContext context,
    ({LiturgyOccurrence occ, DateTime? recurUntil, String shareTitle, String shareText, String sharePath}) info,
  ) {
    final poster = context.pal.poster;
    final n = info.occ;
    final isWeekly = n.liturgy.date == null;
    return [
      RemindMeButton(
        eventKey: EventKey.liturgy(n.liturgy.id),
        occurrence: isWeekly ? null : isoDate(CairoTime.calendarDate(n.liturgy.date!)),
        title: {'ar': n.liturgy.nameAr, 'en': n.liturgy.nameEn},
        startsAt: n.start,
        endsAt: n.end,
        recurring: isWeekly,
        recurUntil: info.recurUntil,
      ),
      OutlinedButton.icon(
        key: const Key('nextMassWhatsappShare'),
        style: OutlinedButton.styleFrom(
          backgroundColor: poster.espressoSurface,
          foregroundColor: poster.espressoInk,
          side: BorderSide(color: poster.gold, width: kPosterBorderWidth),
          minimumSize: const Size(48, 48),
        ),
        onPressed: () => openUrl(
          whatsappShareUri(
            title: info.shareTitle,
            text: info.shareText,
            path: info.sharePath,
            english: !context.isAr,
          ).toString(),
        ),
        icon: const Icon(Icons.chat_rounded, size: 18),
        label: Text(context.tr('shareWhatsapp')),
      ),
    ];
  }

  Widget _buildNextRowOrStack(Widget infoColumn, List<Widget> actions, {required bool wide}) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          infoColumn,
          const SizedBox(height: Space.m),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      );
    }
    return Row(
      key: const Key('nextMassWideRow'),
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: infoColumn),
        const SizedBox(width: 16),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: actions),
        ),
      ],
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
          PosterSectionHeader(title: context.tr('ourStory'), accent: context.tr('accentStory')),
          const SizedBox(height: Space.m),
          _DeferredHomeSection(
            storageKey: 'milestones',
            placeholder: const PosterStateCard.loading(lineCount: 4, skeletonHeight: 280),
            builder: (_) => AsyncSection<List<Milestone>>(
              provider: milestonesProvider,
              retry: milestonesProvider,
              isEmpty: (d) => d.isEmpty,
              loading: const PosterStateCard.loading(lineCount: 4, skeletonHeight: 280),
              builder: (context, items) => ResponsiveGrid(
                children: [for (final m in items) MilestoneCard(m, key: ValueKey('homeMilestone-${m.id}'))],
              ),
            ),
          ),
        ],
      );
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
          DirectoryCard(
            key: d.path == '/donations' ? const Key('homeDirectoryDonationsCard') : null,
            icon: d.icon,
            title: context.tr(d.title),
            subtitle: context.tr(d.subtitle),
            onTap: () => context.go(d.path),
          ),
    ];
    final askCard = showAsk
        ? DirectoryCard(
            icon: Icons.auto_awesome_rounded,
            title: context.tr('ask'),
            subtitle: context.tr('dir_ask'),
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
    final poster = context.pal.poster;
    final tileTheme = Theme.of(context).copyWith(
      cardTheme: CardThemeData(
        color: poster.parchmentTranslucent,
        elevation: 0,
        shadowColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kPosterRadius),
          side: BorderSide(
            color: poster.goldBorder.withValues(alpha: 0.55),
            width: kPosterBorderWidth,
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PosterSectionHeader(
          title: context.tr('directory'),
          accent: context.tr('accentServices'),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: Space.m),
        Theme(
          data: tileTheme,
          child: ResponsiveGrid(alignment: WrapAlignment.center, children: cards),
        ),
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
    final customNow = ref.watch(customScheduleNowProvider);
    final customCats = publicNonEmptyCategories(
      ref.watch(categoriesProvider).value ?? const [],
      ref.watch(entriesProvider).value ?? const [],
      features.enabled(Sections.customPages) ? (ref.watch(customPagesProvider).value ?? const []) : const [],
      now: customNow,
    );
    final cards = [
      ...builtIn,
      for (final c in customCats)
        DirectoryCard(
          key: ValueKey('dir-cat-${c.slug}'),
          icon: categoryIcon(c.icon),
          title: context.pick(c.nameAr, c.nameEn),
          subtitle: context.pick(c.introAr.trim(), c.introEn.trim()),
          subtitleMaxLines: 3,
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
          PosterSectionHeader(title: context.tr('featuredPagesTitle')),
          const SizedBox(height: Space.m),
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
    final text = context.pick(features.bannerAr, features.bannerEn);
    final rawLink = features.bannerLink.trim();
    final canonicalPath = isInternalAppLink(rawLink) ? canonicalRoute(rawLink) : null;
    final pages = canonicalPath != null &&
            canonicalPath.startsWith('/page/') &&
            features.enabled(Sections.customPages)
        ? ref.watch(customPagesProvider).value
        : null;
    final categories = canonicalPath != null &&
            canonicalPath.startsWith('/section/') &&
            features.enabled(Sections.customSections)
        ? ref.watch(categoriesProvider).value
        : null;
    final link = resolvePublicLink(
          rawLink,
          features: features,
          pages: pages,
          categories: categories,
        ) ??
        '';
    final primary = context.pal.primary;
    final action = link.isEmpty
        ? null
        : TextButton(
            onPressed: () => isInternalAppLink(link) ? context.go(link) : openUrl(link),
            child: Semantics(
              label: actionSemanticLabel(context.tr('learnMore'), text),
              child: ExcludeSemantics(child: Text(context.tr('learnMore'))),
            ),
          );
    final headerRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(child: Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.campaign_outlined, color: primary))),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.6))),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: context.pal.ornament.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(kBannerRadius),
        border: Border.all(color: context.pal.ornament.withValues(alpha: 0.6)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stack = action != null &&
              (constraints.maxWidth < 420 || MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.4);
          if (stack) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerRow,
                const SizedBox(height: 4),
                Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ],
            );
          }
          return Row(children: [
            Expanded(child: headerRow),
            if (action != null) ...[const SizedBox(width: 8), action],
          ]);
        },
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
    ref.watch(activeThemeProvider);
    final w = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final wide = w >= 900;
    final narrow = w < 600;
    final pal = context.pal;
    final pad = narrow ? 16.0 : (wide ? 40.0 : 24.0);
    final churchAsset = ArtAssets.churchHeroForWidth(w);
    final sealAsset = ArtAssets.sealForSlot(72, dpr: dpr);
    return ConstrainedBox(
      key: const Key('homeHero'),
      constraints: BoxConstraints(minHeight: wide ? 780 : (narrow ? 680 : 740)),
      child: ColoredBox(
        color: pal.poster.espressoSurface,
        child: Stack(children: [
          ..._buildHeroBackdrop(context, churchAsset, wide: wide, narrow: narrow),
          if (wide)
            PositionedDirectional(
              top: 20,
              end: 24,
              child: PosterSealMedallion(
                key: const Key('homeHeroSeal'),
                size: 72,
                image: AssetImage(sealAsset),
                slotCacheWidth: slotCacheWidth(context, sealAsset, 72, maxDpr: 2.0),
              ),
            ),
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, wide ? 48 : 40, pad, wide ? 240 : 200),
                child: SizedBox(
                  width: double.infinity,
                  child: _buildHeroForeground(context, ref, wide: wide, narrow: narrow),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  List<Widget> _buildHeroBackdrop(
    BuildContext context,
    String churchAsset, {
    required bool wide,
    required bool narrow,
  }) {
    final pal = context.pal;
    return [
      Positioned.fill(
        child: ExcludeSemantics(
          child: DecoratedBox(
            key: const Key('heroWarmthBackdrop'),
            decoration: BoxDecoration(
              gradient: heroGoldenPosterGradient(pal, includeSeasonTint: features.heroSeasonTint),
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: ExcludeSemantics(
          child: Padding(
            padding: EdgeInsets.only(top: wide ? 110 : (narrow ? 120 : 112)),
            child: sceneArt(
              context,
              Image.asset(
                churchAsset,
                key: const Key('heroStill'),
                fit: BoxFit.contain,
                alignment: Alignment.bottomCenter,
                gaplessPlayback: true,
                cacheWidth: heroCacheWidth(context, churchAsset),
              ),
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: DecoratedBox(
              key: const Key('heroBottomFade'),
              decoration: BoxDecoration(gradient: bottomFadeScrimGradient(pal.background)),
            ),
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: wide ? 112 : 84,
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: CustomPaint(
              key: const Key('heroMistArc'),
              painter: HeroMistArcPainter(mistColor: pal.background),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildHeroForeground(
    BuildContext context,
    WidgetRef ref, {
    required bool wide,
    required bool narrow,
  }) {
    final s = settings.value;
    final hasError = s == null && settings.hasError;
    final f = features;
    final readingsIso = isoDate(ref.watch(liturgicalDayProvider.select((d) => d.date)));
    final title = s == null ? '' : context.pick(f.heroTitleAr, f.heroTitleEn);
    final subtitle = s == null ? '' : context.pick(f.heroSubtitleAr, f.heroSubtitleEn);
    final address = s == null ? '' : context.pick(s.addressAr, s.addressEn);
    final heroLine = subtitle.isNotEmpty ? subtitle : (f.heroShowAddress ? address : '');
    return Column(crossAxisAlignment: CrossAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
      if (hasError)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: PosterStateCard.error(
            key: const Key('heroError'),
            variant: PosterSurfaceVariant.espresso,
            message: context.tr('loadFailed'),
            retryLabel: context.tr('retry'),
            onRetry: () => ref.invalidate(settingsProvider),
          ),
        )
      else if (s == null)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: const PosterStateCard.loading(variant: PosterSurfaceVariant.espresso, lineCount: 2),
        )
      else ...[
        PosterSectionHeader(
          key: const Key('heroTitle'),
          title: title.isNotEmpty ? title : context.pick(s.nameAr, s.nameEn),
          accent: context.tr('heroAccent'),
          titleSize: wide ? 44 : (narrow ? 30 : 38),
          textAlign: TextAlign.center,
          onEspresso: true,
        ),
        if (heroLine.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          TitleRibbon(heroLine, key: const Key('heroRibbon'), icon: subtitle.isNotEmpty ? null : Icons.place_outlined),
        ],
      ],
      const SizedBox(height: Space.l),
      _buildCtaCluster(context, f, readingsIso),
      if (s != null) ...[
        const SizedBox(height: Space.xl),
        const HeroVerse(),
      ],
    ]);
  }

  Widget _buildCtaCluster(BuildContext context, FeatureSettings f, String readingsIso) {
    final poster = context.pal.poster;
    final primaryStyle = FilledButton.styleFrom(
      backgroundColor: poster.parchmentSurface,
      foregroundColor: poster.parchmentInk,
      minimumSize: const Size(48, 48),
      side: BorderSide(color: poster.gold, width: kPosterBorderWidth),
    );
    final secondaryStyle = OutlinedButton.styleFrom(
      backgroundColor: poster.espressoTranslucent,
      foregroundColor: poster.espressoInk,
      minimumSize: const Size(48, 48),
      side: BorderSide(color: poster.gold.withValues(alpha: 0.8), width: kPosterBorderWidth),
    );
    return Wrap(
      key: const Key('heroCtaCluster'),
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        if (f.routeEnabled('/mass-schedule'))
          FilledButton.icon(
            style: primaryStyle,
            onPressed: () => context.go('/mass-schedule'),
            icon: const Icon(Icons.access_time_filled_rounded, size: 20),
            label: Text(context.tr('massSchedule')),
          ),
        if (f.routeEnabled('/readings'))
          OutlinedButton.icon(
            key: const Key('heroReadingsButton'),
            style: secondaryStyle,
            onPressed: () => context.go('/readings/$readingsIso'),
            icon: const Icon(Icons.menu_book_rounded, size: 20),
            label: Text(context.tr('readings')),
          ),
        if (f.routeEnabled('/donations'))
          OutlinedButton.icon(
            key: const Key('heroDonationsButton'),
            style: secondaryStyle,
            onPressed: () => context.go('/donations'),
            icon: const Icon(Icons.card_giftcard_rounded, size: 20),
            label: Text(context.tr('donations')),
          ),
        if (f.routeEnabled('/about'))
          OutlinedButton.icon(
            style: secondaryStyle,
            onPressed: () => context.go('/about'),
            icon: const Icon(Icons.church_outlined, size: 20),
            label: Text(context.tr('aboutChurchCta')),
          )
        else if (f.routeEnabled('/contact'))
          OutlinedButton.icon(
            style: secondaryStyle,
            onPressed: () => context.go('/contact'),
            icon: const Icon(Icons.call_rounded, size: 20),
            label: Text(context.tr('contact')),
          ),
      ],
    );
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
    child: PosterStateCard.loading(lineCount: 3, skeletonHeight: 180),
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
        hasContent: hasBio || itemHasDetailOnlyContent(saint),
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
    final panels = ResponsiveGrid(maxColumns: 2, minItemWidth: 380, spacing: 18, children: [for (final s in saints.take(2)) saintPanel(s)]);

    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: ClipRRect(
        key: const Key('patronsBand'),
        borderRadius: BorderRadius.circular(28),
        child: Stack(children: [
          // Lazy: the band is below the fold on every screen.
          Positioned.fill(
            child: LazyArt(
              placeholder: ColoredBox(color: context.pal.surfaceAlt),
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
            // Top room so the title glow fades out before the band's edge.
            padding: EdgeInsetsDirectional.fromSTEB(
              wide && showPaintedMoses ? 190 : (narrow ? 12 : 24),
              36,
              wide && showPaintedMaximus ? 190 : (narrow ? 12 : 24),
              28,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PosterSurfaceCard(
                variant: PosterSurfaceVariant.parchment,
                padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.m),
                child: PosterSectionHeader(
                  title: context.tr('patronsOfOurChurch'),
                  accent: context.tr('accentPatrons'),
                  trailing: TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: () => context.go('/about'),
                    child: Text(context.tr('aboutChurchCta')),
                  ),
                ),
              ),
              const SizedBox(height: Space.m),
              panels,
            ]),
          ),
        ]),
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
      loading: const PosterStateCard.loading(lineCount: 3, skeletonHeight: 160),
      builder: (context, s) => PosterSurfaceCard(
        variant: PosterSurfaceVariant.parchment,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PosterSectionHeader(title: context.tr('phones'), titleSize: 20),
          const SizedBox(height: Space.s),
          for (final p in s.phones.take(3)) PhoneRow(phone: p),
          const SizedBox(height: 6),
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => context.go('/contact'),
            icon: const Icon(Icons.more_horiz),
            label: Text(context.tr('contact')),
          ),
        ]),
      ),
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
    final target = semanticLabel ?? '${context.pick(phone.labelAr, phone.labelEn)} ${phone.number}'.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.pick(phone.labelAr, phone.labelEn), style: TextStyle(color: context.pal.muted, fontSize: 12)),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(phone.number, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: 0.5)),
              ),
            ]),
          ),
        ),
        IconButton.filledTonal(
          tooltip: actionSemanticLabel(context.tr('call'), target),
          onPressed: () => callPhone(phone.number),
          icon: Icon(Icons.call, color: context.pal.primary),
        ),
        if (phone.isMobile)
          IconButton.filledTonal(
            tooltip: actionSemanticLabel(context.tr('whatsapp'), target),
            onPressed: () => openWhatsApp(phone.number),
            icon: const Icon(Icons.chat_rounded, color: whatsappGreen),
          ),
      ]),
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

  static Widget _loadingSlot(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: PosterStateCard.loading(
        key: const Key('heroVerseLoading'),
        variant: PosterSurfaceVariant.parchment,
        lineCount: 2,
        skeletonHeight: narrow ? 96 : 76,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featuresReadyProvider)) return const SizedBox.shrink();
    final features = ref.watch(featuresProvider);
    if (!features.enabled(Sections.dailyVerse)) return const SizedBox.shrink();
    final versesState = ref.watch(dailyVersesProvider);
    final verses = versesState.value ?? const <Verse>[];
    final cairoDate = ref.watch(cairoDateProvider);
    // Season verse set (ADR-042): read only when an admin set season verses.
    // The seasons stream is usually already open for the next-service card;
    // when that card is hidden (or the schedule is off) this opens the one
    // seasons listener itself (CodeRabbit review on PR #33).
    final seasons = features.seasonVerses.isEmpty ? null : ref.watch(seasonsProvider);
    // Hold the verse until the seasons settle, so the general verse never
    // flashes before the season's (CodeRabbit review on PR #33), while keeping
    // the 88 px loading slot so CTAs do not jump when seasons settle (PR 6G).
    if (seasons != null && !seasons.hasValue && !seasons.hasError) {
      return _loadingSlot(context);
    }
    final seasonList = seasons?.value ?? const <Season>[];
    final liturgicalDate = ref.watch(liturgicalDayProvider.select((d) => d.date));
    final seasonSet = seasons == null
        ? const <Verse>[]
        : features.seasonVerses.activeSetForLiturgicalDate(seasonList, liturgicalDate);
    final verse = resolveSeasonalVerse(features.dailyVerse, verses, cairoDate,
        day: liturgicalDate, seasonSet: seasonSet);
    if (verse == null) {
      // Hold an unobtrusive slot while bundled verses parse after PR 6G un-gated
      // the splash screen on dailyVersesProvider, avoiding a CTA button jump.
      if (!versesState.hasValue && !versesState.hasError) {
        return _loadingSlot(context);
      }
      return const SizedBox.shrink();
    }
    final narrow = MediaQuery.sizeOf(context).width < 600;
    // ADR-047: English text on the English site when the verse has it, else
    // the Arabic text with its Arabic reference (never mixed).
    final shown = verse.display(english: !context.isAr);
    final reference = shown.ref;
    final readingsEnabled = features.routeEnabled('/readings');
    final readingsPath = '/readings/${isoDate(liturgicalDate)}?tab=verse';

    final poster = context.pal.poster;
    final verseContent = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: PosterSurfaceCard(
        key: const Key('heroVerse'),
        variant: PosterSurfaceVariant.parchment,
        padding: EdgeInsets.symmetric(horizontal: narrow ? 14 : 24, vertical: 14),
        child: Semantics(
          container: true,
          label: context.tr('dailyVerse'),
          child: Column(children: [
            Semantics(
              attributedLabel: !context.isAr && shown.rtl
                  ? localizedAttributedString('«${shown.text}»', locale: const Locale('ar'))
                  : null,
              child: Text(
                shown.rtl ? '«${shown.text}»' : '“${shown.text}”',
                key: const Key('dailyVerseText'),
                textAlign: TextAlign.center,
                textDirection: shown.rtl ? TextDirection.rtl : TextDirection.ltr,
                style: AppFonts.script(
                  size: shown.rtl ? (narrow ? 20 : 24) : (narrow ? 18 : 22),
                  color: poster.parchmentInk,
                  height: shown.rtl ? 1.8 : 1.5,
                ),
              ),
            ),
            if (reference.isNotEmpty) ...[
              const SizedBox(height: Space.xs),
              () {
                final refRtl = shown.rtl || reference != verse.refEn.trim();
                final displayRef = formatBidiScriptureRef(reference, isRtl: refRtl);
                return Semantics(
                  attributedLabel: !context.isAr && refRtl
                      ? localizedAttributedString(reference, locale: const Locale('ar'))
                      : null,
                  child: Text(
                    displayRef,
                    key: const Key('dailyVerseRef'),
                    textAlign: TextAlign.center,
                    textDirection: refRtl ? TextDirection.rtl : TextDirection.ltr,
                    style: TextStyle(color: context.pal.goldText, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                );
              }(),
            ],
            const SizedBox(height: Space.xs),
            Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              if (readingsEnabled)
                Flexible(
                  child: TextButton.icon(
                    key: const Key('heroVerseReadingsLink'),
                    onPressed: () => context.go(readingsPath),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: context.pal.primary),
                    icon: const Icon(Icons.menu_book_rounded, size: 16),
                    label: Text(context.tr('readReadings'), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              CompactShareButton(
                key: const Key('heroVerseShareButton'),
                title: context.tr('dailyVerse'),
                color: context.pal.primary,
                onTap: () => shareCardText(
                  context,
                  title: context.tr('dailyVerse'),
                  text: formatVerseShareText(
                    verse: shown.text,
                    ref: reference,
                    path: readingsEnabled ? readingsPath : '/',
                    english: !context.isAr,
                  ),
                ),
              ),
            ]),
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
