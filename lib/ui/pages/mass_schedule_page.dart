import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/cairo_time.dart';
import '../../domain/models.dart';
import '../../domain/schedule.dart';
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';
import '../widgets/poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

class MassSchedulePage extends ConsumerStatefulWidget {
  final String? initialDay;
  final String? initialSeason;
  final String? highlightId;

  const MassSchedulePage({super.key, this.initialDay, this.initialSeason, this.highlightId});

  @override
  ConsumerState<MassSchedulePage> createState() => _MassSchedulePageState();
}

class _MassSchedulePageState extends ConsumerState<MassSchedulePage> {
  ScheduleTab _tab = ScheduleTab.all;
  bool _seasons = false;
  bool _seasonDefaultApplied = false;

  /// Audience filter of the seasonal lists (ADR-041); '' = everyone.
  String _audience = '';

  @override
  void initState() {
    super.initState();
    _applyRouteParams();
    _syncInitialSeasonDefault();
  }

  @override
  void didUpdateWidget(covariant MassSchedulePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialDay != widget.initialDay || oldWidget.initialSeason != widget.initialSeason) {
      _applyRouteParams();
      _syncInitialSeasonDefault();
    }
  }

  void _applyRouteParams() {
    final parsedDay = tryParseScheduleTabQuery(widget.initialDay);
    final parsedSeason = parseScheduleSeasonQuery(widget.initialSeason);
    _tab = parsedDay ?? ScheduleTab.all;
    _seasons = parsedSeason ?? false;
    _audience = '';
    _seasonDefaultApplied = parsedDay != null || parsedSeason != null;
  }

  bool _hasActiveReplacingSeason(List<Season> seasons, DateTime now) {
    final today = CairoTime.startOfDay(CairoTime.fromInstant(now));
    return activeSeasonsAt(seasons, now).any((s) => s.replacesOn(today));
  }

  void _syncInitialSeasonDefault() {
    final seasonList = ref.read(seasonsProvider).value;
    final now = ref.read(nowProvider).value;
    if (_seasonDefaultApplied || seasonList == null || now == null) return;
    _seasonDefaultApplied = true;
    if (_hasActiveReplacingSeason(seasonList, now)) {
      _seasons = true;
    }
  }

  void _tryApplySeasonDefault() {
    final seasonList = ref.read(seasonsProvider).value;
    final now = ref.read(nowProvider).value;
    if (_seasonDefaultApplied || seasonList == null || now == null) return;
    final openSeasons = _hasActiveReplacingSeason(seasonList, now);
    setState(() {
      _seasonDefaultApplied = true;
      if (openSeasons) _seasons = true;
    });
  }

  void _syncScheduleUrl({required bool seasonal, required ScheduleTab tab}) {
    final seasons = ref.read(seasonsProvider).value ?? const <Season>[];
    final now = ref.read(nowProvider).value ?? DateTime.now();
    final seasonParam = seasonal
        ? '1'
        : (tab == ScheduleTab.all && _hasActiveReplacingSeason(seasons, now) ? '0' : null);
    final dayParam = seasonal || tab == ScheduleTab.all ? null : scheduleTabQuerySlug(tab);
    replaceRouteQueryParams(context, {'season': seasonParam, 'day': dayParam, 'highlight': null});
  }

  void _selectMode(bool seasonal) {
    if (_seasons == seasonal && _seasonDefaultApplied) return;
    setState(() {
      _seasons = seasonal;
      // The audience chips live in the seasonal view only: never
      // leave a hidden filter on (Sentry review).
      _audience = '';
      // The visitor chose: never override it with the season default.
      _seasonDefaultApplied = true;
    });
    _syncScheduleUrl(seasonal: seasonal, tab: _tab);
  }

  void _selectTab(ScheduleTab t) {
    if (_tab == t) return;
    setState(() => _tab = t);
    _syncScheduleUrl(seasonal: _seasons, tab: t);
  }

  Widget _scheduleModeToggle(BuildContext context) {
    final pal = context.pal;
    final button = SizedBox(
      width: double.infinity,
      child: SegmentedButton<bool>(
        key: const Key('scheduleModeToggle'),
        showSelectedIcon: true,
        selectedIcon: const Icon(Icons.check_rounded, size: 18),
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? (pal.barEdge ?? pal.bar) : pal.surface,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? pal.onBar : pal.primary,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? BorderSide(color: pal.selectedChipBorder, width: 1.6)
                : BorderSide(color: pal.poster.goldBorder, width: 1.2),
          ),
          textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w800)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6, vertical: 10)),
          minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
        ),
        segments: [
          ButtonSegment<bool>(
            value: false,
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                context.tr('regularSchedule'),
                key: const Key('scheduleModeWeekly'),
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
              ),
            ),
          ),
          ButtonSegment<bool>(
            value: true,
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                context.tr('churchSeasons'),
                key: const Key('scheduleModeSeasons'),
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
        selected: {_seasons},
        onSelectionChanged: (selection) => _selectMode(selection.first),
      ),
    );
    if (MediaQuery.sizeOf(context).width >= 600) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: button,
        ),
      );
    }
    return button;
  }

  ScheduleIndex? _heldOnIndex;
  DateTime? _heldOnNow;
  final Map<String, bool Function(DateTime)> _heldOnCache = {};

  bool Function(DateTime) _stableHeldOn(
    Liturgy l, {
    required List<Liturgy> all,
    required List<Season> seasons,
    required DateTime now,
    required ScheduleIndex scheduleIndex,
  }) {
    if (!identical(_heldOnIndex, scheduleIndex) || _heldOnNow != now) {
      _heldOnIndex = scheduleIndex;
      _heldOnNow = now;
      _heldOnCache.clear();
    }
    return _heldOnCache.putIfAbsent(
      l.id,
      () => (day) => !regularSupersededOn(
            liturgies: all,
            seasons: seasons,
            day: CairoTime.fromInstant(day),
            now: now,
            index: scheduleIndex,
          ).any((x) => x.id == l.id),
    );
  }

  Widget _liturgyItem(Liturgy l, Widget card) => HighlightTarget(
        key: ValueKey('liturgy-${l.id}'),
        highlighted: widget.highlightId != null && widget.highlightId == l.id,
        child: card,
      );

  static const _displayScheduleTabs = [
    ScheduleTab.all,
    ScheduleTab.saturday,
    ScheduleTab.sunday,
    ScheduleTab.wednesday,
    ScheduleTab.friday,
    ScheduleTab.other,
  ];

  String _tabLabel(ScheduleTab t) => switch (t) {
        ScheduleTab.all => context.tr('allCategories'),
        ScheduleTab.friday => context.tr('friday'),
        ScheduleTab.sunday => context.tr('sunday'),
        ScheduleTab.wednesday => context.tr('wednesday'),
        ScheduleTab.saturday => context.tr('saturday'),
        ScheduleTab.other => context.tr('otherDays'),
      };

  @override
  Widget build(BuildContext context) {
    // Open the seasonal view by default once seasons and clock resolve while a
    // season that REPLACES the regular schedule is in effect (ADR-172: reactive
    // listeners so state never mutates during build).
    ref.listen<AsyncValue<List<Season>>>(seasonsProvider, (_, _) => _tryApplySeasonDefault());
    ref.listen<AsyncValue<DateTime>>(nowProvider, (_, _) => _tryApplySeasonDefault());
    final lits = ref.watch(liturgiesProvider);
    final seasons = ref.watch(seasonsProvider);
    final waitingSeasons = ref.watch(seasonsGateWaitingProvider);
    final now = ref.watch(seasonsScheduleNowProvider);

    final loadedLits = lits.value;
    final loadedSeasons = seasons.value;
    final allLits = loadedLits ?? const <Liturgy>[];
    final allSeasons = loadedSeasons ?? const <Season>[];
    final scheduleIndex = ref.watch(scheduleIndexProvider);
    final primaryEmpty = loadedLits != null && loadedSeasons != null && loadedLits.isEmpty && loadedSeasons.isEmpty;
    final linked = linkedBuiltInState(ref, BuiltInSections.schedule);
    final waitingForPages = primaryEmpty && linked.waiting;
    final suppressEmpty = primaryEmpty && linked.hasPages;

    final noNextMass = ref.watch(nextMassProvider.select((r) => r.next == null));
    final showScheduleShareFallback = !waitingSeasons &&
        !suppressEmpty &&
        !waitingForPages &&
        lits.hasValue &&
        ((!seasons.hasValue && seasons.hasError) || noNextMass);

    return PageBody(
      eager: (widget.highlightId ?? '').isNotEmpty,
      header: CustomizablePageHeader(
        pageKey: CustomizablePages.schedule,
        title: context.tr('massSchedule'),
        subtitle: context.tr('dir_mass'),
        icon: Icons.access_time_filled_rounded,
        lastUpdated: latestUpdatedAt([
          for (final l in allLits) l.updatedAt,
          for (final s in allSeasons) s.updatedAt,
        ]),
      ),
      children: [
        const PageIntro(pageKey: CustomizablePages.schedule),
        if (!suppressEmpty && !waitingForPages) ...[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const NextMassCard(showFullScheduleLink: false),
                  if (showScheduleShareFallback) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: ActionChipButton(
                        key: const Key('scheduleWhatsappShare'),
                        icon: Icons.chat_rounded,
                        label: context.tr('shareWhatsapp'),
                        color: whatsappGreen,
                        onTap: () => openUrl(
                          whatsappShareUri(
                            title: context.tr('massSchedule'),
                            path: '/mass-schedule',
                            english: !context.isAr,
                          ).toString(),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _scheduleModeToggle(context),
                ],
              ),
            ),
          ),
        ],
        // Check error before isLoading: Riverpod 3 keeps isLoading true during
        // automatic retry backoff on AsyncError.
        if (lits.hasError && !lits.hasValue)
          ErrorState(onRetry: () => ref.invalidate(liturgiesProvider))
        else if ((!lits.hasValue && lits.isLoading) ||
            waitingSeasons ||
            (_seasons && !seasons.hasValue && !seasons.hasError && seasons.isLoading) ||
            waitingForPages)
          const Padding(padding: EdgeInsets.only(top: 16), child: SkeletonList(count: 4))
        else if (_seasons && seasons.hasError && !seasons.hasValue)
          ErrorState(onRetry: () => ref.invalidate(seasonsProvider))
        else if (!suppressEmpty && _seasons)
          ..._seasonal(context, allSeasons, allLits, now, scheduleIndex)
        else if (!suppressEmpty) ...[
          if (!seasons.hasValue && seasons.hasError) _seasonsErrorNotice(context),
          ..._weekly(context, allLits, allSeasons, now, scheduleIndex),
        ],
        const SizedBox(height: 16),
        const AlertBanner(),
      ],
    );
  }

  Widget _seasonsErrorNotice(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: PosterSurfaceCard(
          key: const Key('seasonsErrorNotice'),
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: LayoutBuilder(
              builder: (context, constraints) {
                final retryBtn = TextButton.icon(
                  onPressed: () => ref.invalidate(seasonsProvider),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(context.tr('retry')),
                );
                final msgRow = Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: context.pal.alert, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        context.tr('loadError'),
                        style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth < 340) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      msgRow,
                      const SizedBox(height: 4),
                      Align(alignment: AlignmentDirectional.centerEnd, child: retryBtn),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: msgRow),
                    const SizedBox(width: 8),
                    retryBtn,
                  ],
                );
              },
          ),
        ),
      );

  List<Widget> _weekly(
    BuildContext context,
    List<Liturgy> all,
    List<Season> seasons,
    DateTime now,
    ScheduleIndex scheduleIndex,
  ) {
    final list = regularLiturgiesForTab(all, _tab, now: now);
    final vespers = vespersAndPraiseForTab(all, _tab, now: now);
    final special = upcomingSpecialLiturgies(all, now);
    // Additive seasons in effect now (e.g. an evening revival): the weekly
    // view stays open, so their services (and feast liturgy) are listed here.
    final revivals = seasonalSchedule(
      seasons.where((s) => !s.replacesRegular && isSeasonActiveAt(s, now)),
      all,
      context: seasons,
      now: now,
      index: scheduleIndex,
    );
    final showWeekday = _tab == ScheduleTab.all || _tab == ScheduleTab.other;
    // Regular services a season supersedes today: the same function as the
    // home card, so the tab marks them «لا يُقام اليوم» (ADR-050).
    final today = CairoTime.startOfDay(CairoTime.fromInstant(now));
    final notToday = {
      for (final l in regularSupersededOn(liturgies: all, seasons: seasons, day: today, now: now, index: scheduleIndex))
        l.id,
    };
    // A dated one-off (a special service or vespers) superseded today is
    // marked too; [regularSupersededOn] only names one dated today
    // (CodeRabbit on PR #45).
    bool offToday(Liturgy l) => notToday.contains(l.id) && (l.date != null || l.weekday == today.weekday);
    // Services at the same time in another hall, across every list shown
    // (ADR-041; Codex / CodeRabbit review on PR #32). A service not held
    // today never pairs, so its hall cannot leak into a held one's line
    // (ADR-142).
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    final shown = <String, Liturgy>{
      for (final l in [...revivals.values.expand((l) => l), ...special, ...list, ...vespers]) l.id: l,
    };
    final parallel = parallelServices(shown.values.where((l) => !offToday(l)), opts);
    String parallelOf(Liturgy l) => parallelSummary(context, opts, parallel[l.id] ?? const []);
    // The reminder's next occurrence skips weeks a season replaces too.
    bool Function(DateTime) heldOn(Liturgy l) => _stableHeldOn(
          l,
          all: all,
          seasons: seasons,
          now: now,
          scheduleIndex: scheduleIndex,
        );
    return [
      for (final e in revivals.entries) ...[
        SectionTitle(
          context.pick(e.key.nameAr, e.key.nameEn),
          icon: Icons.auto_awesome_rounded,
          trailing: Pill(context.tr('activeNow'), icon: Icons.circle),
        ),
        Padding(padding: const EdgeInsets.only(bottom: Space.s), child: ProgramDetails(e.key.program)),
        // No audience chips in this view: never filter (Sentry review).
        ..._seasonCards(context, e.value, parallel,
            season: e.key, all: all, seasons: seasons, now: now, scheduleIndex: scheduleIndex),
      ],
      // One-off dated services outside any season (e.g. a feast or New
      // Year's Eve), which the weekly tabs cannot show.
      if (special.isNotEmpty) ...[
        SectionTitle(context.tr('specialServices'), icon: Icons.event_available_rounded),
        ResponsiveGrid(children: [
          for (final l in special)
            _liturgyItem(
              l,
              LiturgyCard(
                liturgy: l,
                showDate: true,
                parallelText: parallelOf(l),
                notHeldToday: offToday(l),
                heldOn: l.date == null ? heldOn(l) : null,
              ),
            ),
        ]),
      ],
      if (revivals.isNotEmpty || special.isNotEmpty)
        SectionTitle(context.tr('regularSchedule'), icon: Icons.calendar_month_rounded)
      else
        const SizedBox(height: 14),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final t in _displayScheduleTabs)
            ChoiceChip(
              label: Text(_tabLabel(t)),
              selected: _tab == t,
              labelStyle: TextStyle(
                  color: _tab == t ? context.pal.onBar : context.pal.primary, fontWeight: FontWeight.w700),
              onSelected: (_) => _selectTab(t),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (list.isEmpty)
        const EmptyState(icon: Icons.event_busy)
      else
        ResponsiveGrid(children: [
          for (final l in list)
            _liturgyItem(
              l,
              LiturgyCard(
                liturgy: l,
                showWeekday: showWeekday,
                parallelText: parallelOf(l),
                notHeldToday: offToday(l),
                heldOn: l.date == null ? heldOn(l) : null,
              ),
            ),
        ]),
      if (vespers.isNotEmpty) ...[
        SectionTitle(context.tr('vespersPraise'), icon: Icons.nightlight_round),
        ResponsiveGrid(children: [
          for (final l in vespers)
            _liturgyItem(
              l,
              LiturgyCard(
                  liturgy: l,
                  showWeekday: true,
                  showDate: true,
                  parallelText: parallelOf(l),
                  notHeldToday: offToday(l),
                  heldOn: l.date == null ? heldOn(l) : null),
            ),
        ]),
      ],
    ];
  }

  void _switchToWeekly() => _selectMode(false);

  List<MapEntry<Season, List<Liturgy>>> _listedSeasonalEntries(
    List<Season> seasons,
    Map<Season, List<Liturgy>> grouped,
    DateTime now,
  ) {
    final active = [for (final e in grouped.entries) if (isSeasonActiveAt(e.key, now)) e];
    final upcoming = [
      for (final e in grouped.entries) if (!isSeasonActiveAt(e.key, now)) e,
      for (final s in announcedSeasonsAt(seasons, now))
        if (!grouped.containsKey(s) && !isSeasonActiveAt(s, now)) MapEntry(s, const <Liturgy>[]),
    ]..sort((a, b) => (a.key.startsAt ?? DateTime(9999)).compareTo(b.key.startsAt ?? DateTime(9999)));
    return [...active, ...upcoming];
  }

  List<Widget> _seasonal(
    BuildContext context,
    List<Season> seasons,
    List<Liturgy> all,
    DateTime now,
    ScheduleIndex scheduleIndex,
  ) {
    // A season that ended before today is no longer listed (ADR-054).
    final grouped = seasonalSchedule(seasons, all, now: now, index: scheduleIndex);
    final activeNow = activeSeasonsAt(seasons, now);
    final activeEmpty = [for (final s in activeNow) if (!grouped.containsKey(s)) s];
    final entries = _listedSeasonalEntries(seasons, grouped, now);
    final special = upcomingSpecialLiturgies(all, now);
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    final allSeasonal = grouped.values.expand((l) => l).toList();
    // One map for every season shown, but two disjoint seasons never pair
    // their undated weekly services (ADR-142).
    final parallel = parallelSeasonalServices(grouped, opts);
    // The chosen audience applies only while its chip is shown (CodeRabbit).
    final keys = _audienceKeys(opts, allSeasonal);
    final audience = keys.length >= 2 && keys.contains(_audience) ? _audience : '';
    final showImages = ref.watch(featuresProvider.select((f) => f.showImages));
    final hasAnyContent = entries.isNotEmpty || activeEmpty.isNotEmpty || special.isNotEmpty;
    if (activeNow.isEmpty && !hasAnyContent) {
      return [_noCurrentSeasons(context, seasons, now)];
    }

    final out = <Widget>[];
    if (activeNow.isNotEmpty) {
      out.add(_seasonModeBanner(context, activeNow));
    }
    if (activeEmpty.isNotEmpty) {
      out.add(KeyedSubtree(
        key: const Key('seasonPendingNotice'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final s in activeEmpty) _seasonPendingCard(context, s)],
        ),
      ));
    }
    out.addAll(_audienceFilter(context, keys, audience));

    // Seasons in effect now come first, then the others in date order.
    for (final e in entries) {
      final s = e.key;
      final active = isSeasonActiveAt(s, now);
      final range = formatSeasonDateRange(s, arabic: context.isAr);
      out.add(SectionTitle(
        context.pick(s.nameAr, s.nameEn),
        icon: Icons.auto_awesome_rounded,
        trailing: active ? Pill(context.tr('activeNow'), icon: Icons.circle) : null,
      ));
      final hasImage = s.image != null && showImages;
      final name = context.pick(s.nameAr, s.nameEn);
      final seasonStyle = ref.watch(featuresProvider).imageStyleFor('seasons', s.imageStyle);
      // Optional season / revival picture, in its display style (ADR-023);
      // nothing when there is none.
      if (hasImage && seasonStyle != ImageStyles.avatar) {
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: seasonStyle == ImageStyles.banner ? double.infinity : 560),
            child: DetailCover(key: const Key('seasonCover'), style: seasonStyle, image: s.image!, label: name),
          ),
        ));
      }
      if (range.isNotEmpty || (hasImage && seasonStyle == ImageStyles.avatar)) {
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: Row(children: [
            CardLead(collection: 'seasons', itemStyle: s.imageStyle, image: s.image, size: 72, label: name),
            if (range.isNotEmpty) Expanded(child: IconLine(Icons.date_range_rounded, range)),
          ]),
        ));
      }
      if (!s.program.isEmpty) {
        out.add(Padding(padding: const EdgeInsets.only(bottom: Space.m), child: ProgramDetails(s.program)));
      }
      if (e.value.isNotEmpty) {
        out.addAll(_seasonCards(context, e.value, parallel,
            audience: audience, season: s, all: all, seasons: seasons, now: now, scheduleIndex: scheduleIndex));
      }
    }

    if (special.isNotEmpty) {
      final specialParallel = parallelServices(special, opts);
      out.add(SectionTitle(context.tr('specialServices'), icon: Icons.event_available_rounded));
      out.add(ResponsiveGrid(children: [
        for (final l in special)
          _liturgyItem(
            l,
            LiturgyCard(
              liturgy: l,
              showDate: true,
              parallelText: parallelSummary(context, opts, specialParallel[l.id] ?? const []),
            ),
          ),
      ]));
    }

    if (activeNow.isEmpty) {
      out.add(_compactNoCurrentSeasons(context, seasons, now));
    }
    return out;
  }

  Widget _seasonModeBanner(BuildContext context, List<Season> activeSeasons) {
    final pal = context.pal;
    final mode = classifyActiveSeasonsMode(activeSeasons);
    final showWeeklyLink = mode != SeasonMode.fullPause;
    return Container(
      key: const Key('seasonModeBanner'),
      margin: const EdgeInsets.only(top: Space.m),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: BorderDirectional(start: BorderSide(color: pal.primary, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            seasonModeBannerText(activeSeasons, arabic: context.isAr),
            style: TextStyle(color: pal.ink, height: 1.55, fontWeight: FontWeight.w600),
          ),
          if (showWeeklyLink) ...[
            const SizedBox(height: 6),
            TextButton(
              key: const Key('seasonModeWeeklyLink'),
              onPressed: _switchToWeekly,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                foregroundColor: pal.primary,
              ),
              child: Text(
                context.tr('viewWeeklySchedule'),
                style: const TextStyle(fontWeight: FontWeight.w800, decoration: TextDecoration.underline),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _seasonPendingCard(BuildContext context, Season s) {
    final pal = context.pal;
    final range = formatSeasonDateRange(s, arabic: context.isAr);
    return PosterSurfaceCard(
      key: ValueKey('seasonPendingNotice-${s.id}'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(top: Space.m),
      padding: const EdgeInsets.all(16),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.auto_awesome_rounded, color: pal.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.pick(s.nameAr, s.nameEn),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ]),
            if (range.isNotEmpty) ...[
              const SizedBox(height: 6),
              IconLine(Icons.date_range_rounded, range),
            ],
            if (!s.program.isEmpty) ...[
              const SizedBox(height: 6),
              ProgramDetails(s.program),
            ],
            const SizedBox(height: 8),
            Text(context.tr('seasonPendingBody'), style: TextStyle(color: pal.ink, height: 1.55)),
            const SizedBox(height: 8),
            TextButton.icon(
              key: ValueKey('seasonPendingWeeklyLink-${s.id}'),
              onPressed: _switchToWeekly,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.calendar_month_rounded, size: 18),
              label: Text(context.tr('viewWeeklySchedule')),
            ),
          ],
      ),
    );
  }

  String? _nextSeasonDetail(BuildContext context, List<Season> seasons, DateTime now) {
    final next = nextUpcomingSeason(seasons, now);
    if (next == null) return null;
    final start = CairoTime.calendarDate(next.startsAt!);
    final today = CairoTime.fromInstant(now);
    final date = start.year == today.year
        ? formatDayMonth(start, arabic: context.isAr)
        : formatDate(start, arabic: context.isAr);
    return context.tr('nextSeasonLine', {'name': context.pick(next.nameAr, next.nameEn), 'date': date});
  }

  /// «لا توجد مواسم حالية» + «الموسم القادم: … — يبدأ ٢٥ نوفمبر» (ADR-055).
  Widget _noCurrentSeasons(BuildContext context, List<Season> seasons, DateTime now) => EmptyState(
        key: const Key('noCurrentSeasons'),
        icon: Icons.event_available_rounded,
        message: context.tr('noCurrentSeasons'),
        detail: _nextSeasonDetail(context, seasons, now),
      );

  /// Compact inline notice shown below upcoming seasons / special services
  /// when no season is active today (ADR-173).
  Widget _compactNoCurrentSeasons(BuildContext context, List<Season> seasons, DateTime now) {
    final pal = context.pal;
    final detail = _nextSeasonDetail(context, seasons, now);
    return Container(
      key: const Key('noCurrentSeasons'),
      margin: const EdgeInsets.only(top: Space.l),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.ornamentLine),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.event_available_rounded, color: pal.muted, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('noCurrentSeasons'),
                  style: TextStyle(color: pal.ink, fontWeight: FontWeight.w700)),
              if (detail != null) ...[
                const SizedBox(height: 2),
                Text(detail, style: TextStyle(color: pal.muted, fontSize: 13)),
              ],
            ],
          ),
        ),
      ]),
    );
  }

  /// The audience keys the seasonal services use that resolve to a label.
  static Set<String> _audienceKeys(ProgramOptions opts, Iterable<Liturgy> all) =>
      {for (final l in all) if (opts.audience(l.program.audience) != null) opts.audienceKey(l.program.audience)};

  /// Audience chips (ADR-041) when the seasonal services name two or more
  /// audiences (e.g. everyone / youth / children in parallel halls).
  List<Widget> _audienceFilter(BuildContext context, Set<String> keys, String selected) {
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    if (keys.length < 2) return const [];
    Widget chip(String key, String label) => ChoiceChip(
          key: Key('audience-$key'),
          label: Text(label),
          selected: selected == key,
          labelStyle: TextStyle(
              color: selected == key ? context.pal.onBar : context.pal.primary,
              fontWeight: FontWeight.w700),
          onSelected: (_) => setState(() => _audience = key),
        );
    return [
      const SizedBox(height: Space.m),
      Wrap(
        key: const Key('seasonalAudienceChips'),
        spacing: 8,
        runSpacing: 8,
        children: [
          chip('', context.tr('allAudiences')),
          for (final o in ProgramOptions.withUsed(opts.audiences, keys, opts.audience))
            if (keys.contains(o.key)) chip(o.key, context.pick(o.labelAr, o.labelEn)),
        ],
      ),
    ];
  }

  /// A season's services, filtered by [audience] (a service without an
  /// audience is for everyone), each with the services held at the same
  /// time in another hall ([parallel], ADR-041).
  ///
  /// A sample still listed but not held on some days, because another
  /// season's real service takes its time, says so on its card («لا يُقام
  /// ٢٣ يونيو», ADR-054); past days are not named.
  List<Widget> _seasonCards(BuildContext context, List<Liturgy> list, Map<String, List<Liturgy>> parallel,
      {String audience = '',
      Season? season,
      List<Liturgy> all = const [],
      List<Season> seasons = const [],
      DateTime? now,
      ScheduleIndex? scheduleIndex}) {
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    final shown = audience.isEmpty
        ? list
        : [for (final l in list) if (audienceMatches(l, audience, opts)) l];
    if (shown.isEmpty) {
      if (audience.isEmpty) return const [EmptyState(icon: Icons.event_busy)];
      return [
        EmptyState(
          key: Key('emptyAudienceState-${season?.id ?? 'season'}'),
          icon: Icons.event_busy,
          message: context.tr('noAudienceServices'),
          action: OutlinedButton.icon(
            key: Key('resetAudienceFilter-${season?.id ?? 'season'}'),
            onPressed: () => setState(() => _audience = ''),
            icon: const Icon(Icons.filter_alt_off_rounded, size: 18),
            label: Text(context.tr('showAllAudiences')),
          ),
        ),
      ];
    }
    return [
      ResponsiveGrid(children: [
        for (final l in shown)
          _liturgyItem(
            l,
            LiturgyCard(
              liturgy: l,
              showDate: true,
              season: season,
              parallelText: parallelSummary(context, opts, parallel[l.id] ?? const []),
              recurUntil: liturgyRecurUntil(l, season: season, seasons: seasons, now: now),
              notHeldOn: season == null
                  ? ''
                  : seasonListExceptions(l, season, all, seasons: seasons, from: now, index: scheduleIndex)
                      .map((x) => formatDayMonth(x.date, arabic: context.isAr))
                      .join(context.isAr ? '، ' : ', '),
            ),
          ),
      ]),
    ];
  }
}

/// [l] shows under the audience chip [audience] (ADR-041): its own audience,
/// or none / an unknown key (no chip of its own) = for everyone (Sentry review).
bool audienceMatches(Liturgy l, String audience, ProgramOptions opts) {
  final a = l.program.audience;
  // `kids` and `children` are one audience (ADR-043).
  return audience.isEmpty || a.isEmpty || opts.audienceKey(a) == audience || opts.audience(a) == null;
}
