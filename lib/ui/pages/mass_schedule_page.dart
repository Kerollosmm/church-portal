import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show formatWesternBidi;
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/cairo_time.dart';
import '../../domain/models.dart';
import '../../domain/schedule.dart';
import '../../domain/season_mode_banner.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';
import '../widgets/poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

const Map<String, List<String>> massSchedulePageStrings = {
  'allAudiences': ['كل الفئات', 'Everyone'],
  'showAllAudiences': ['إظهار كل الفئات', 'Show all audiences'],
  'noAudienceServices': ['لا توجد مواعيد مطابقة لهذه الفئة في هذا الموسم', 'No services match this audience in this season'],
  'friday': ['الجمعة', 'Friday'],
  'sunday': ['الأحد', 'Sunday'],
  'wednesday': ['الأربعاء', 'Wednesday'],
  'saturday': ['السبت', 'Saturday'],
  'otherDays': ['باقي الأيام', 'Other days'],
  'vespersPraise': ['صلوات العشية والتسبحة', 'Vespers & Midnight Praise'],
  'churchSeasons': ['المواسم الكنسية', 'Liturgical seasons'],
  'regularSchedule': ['الجدول الأسبوعي', 'Weekly schedule'],
  'viewWeeklySchedule': ['عرض الجدول الأسبوعي', 'View weekly schedule'],
  'activeNow': ['مُفعّل الآن', 'Active now'],
  'noCurrentSeasons': ['لا توجد مواسم حالية', 'No current seasons'],
  'nextSeasonLine': ['الموسم القادم: {name} — يبدأ {date}', 'Next season: {name} — starts {date}'],
  'seasonPendingBody': ['لم تُضَف مواعيد هذا الموسم بعد؛ يُرجى المراجعة لاحقًا أو الاطلاع على الجدول الأسبوعي والمناسبات القادمة.', 'Services for this season have not been posted yet. Check back soon or view the weekly schedule and upcoming special services.'],
  'seasonPendingFullPauseBody': ['تتوقف القداسات الأسبوعية المعتادة خلال هذا الموسم ولم تُنشر مواعيد صلواته بعد؛ يُرجى المراجعة لاحقًا أو التواصل مع الكنيسة.', 'Regular weekly masses are paused during this season and seasonal service times have not been posted yet. Check back soon or contact the church.'],
  'specialServices': ['صلوات ومناسبات كنسية قادمة', 'Upcoming special liturgical services'],
  'seasonRunsAlongsideRegular': [
    'جدول موسمي إضافي — لا يلغي القداسات الأسبوعية المعتادة',
    'Additive seasonal schedule — regular weekly masses continue',
  ],
  'seasonRunsAlongsideException': [
    'جدول موسمي إضافي — يستثني فقط المواعيد التي تحلّ محلّها صلاة موسمية',
    'Additive seasonal schedule — some regular services are replaced',
  ],
  'regularScheduleContinuesHint': [
    'تستمر القداسات الأسبوعية المعتادة طوال الأسبوع إلى جانب صلوات الموسم أعلاه.',
    'Regular weekly masses continue throughout the week alongside the active seasonal services above.',
  ],
  'regularScheduleExceptedHint': [
    'تستمر القداسات الأسبوعية المعتادة إلى جانب صلوات الموسم أعلاه، باستثناء المواعيد الموضّح عدم إقامتها.',
    'Regular weekly masses continue alongside the active seasonal services above, except for times replaced by seasonal services.',
  ],
};

final RegExp _scheduleNumericTokenRe = RegExp(r'[0-9٠-٩۰-۹]+(?:[:./\-][0-9٠-٩۰-۹]+)*');

String _westernBidiScheduleText(String text) =>
    text.replaceAllMapped(_scheduleNumericTokenRe, (m) => formatWesternBidi(m[0]!));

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
    _applySeasonDefault(notify: false);
  }

  @override
  void didUpdateWidget(covariant MassSchedulePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialDay != widget.initialDay || oldWidget.initialSeason != widget.initialSeason) {
      _applyRouteParams();
      _applySeasonDefault(notify: false);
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

  void _applySeasonDefault({required bool notify}) {
    final seasonList = ref.read(seasonsProvider).value;
    final now = ref.read(nowProvider).value;
    if (_seasonDefaultApplied || seasonList == null || now == null) return;
    final openSeasons = _hasActiveReplacingSeason(seasonList, now);
    void apply() {
      _seasonDefaultApplied = true;
      if (openSeasons) _seasons = true;
    }
    notify ? setState(apply) : apply();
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
    ButtonSegment<bool> segment(bool value, String keyName, String labelKey) => ButtonSegment<bool>(
          value: value,
          label: Text(
            context.tr(labelKey),
            key: Key(keyName),
            softWrap: true,
            textAlign: TextAlign.center,
          ),
        );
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
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w800, height: 1.3),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6, vertical: 10)),
          minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
        ),
        segments: [
          segment(false, 'scheduleModeWeekly', 'regularSchedule'),
          segment(true, 'scheduleModeSeasons', 'churchSeasons'),
        ],
        selected: {_seasons},
        onSelectionChanged: (selection) => _selectMode(selection.first),
      ),
    );
    return MediaQuery.sizeOf(context).width >= 600
        ? Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: button))
        : button;
  }

  ScheduleIndex? _heldOnIndex;
  DateTime? _heldOnNow;
  final Map<String, bool Function(DateTime)> _heldOnCache = {};
  final Map<String, bool Function(DateTime)> _seasonalHeldOnCache = {};
  SeasonalSuppressionContext? _seasonalSuppression;

  void _syncHeldOnCaches(ScheduleIndex? scheduleIndex, DateTime? now) {
    if (!identical(_heldOnIndex, scheduleIndex) || _heldOnNow != now) {
      _heldOnIndex = scheduleIndex;
      _heldOnNow = now;
      _heldOnCache.clear();
      _seasonalHeldOnCache.clear();
      _seasonalSuppression = null;
    }
  }

  bool Function(DateTime) _stableHeldOn(
    Liturgy l, {
    required List<Liturgy> all,
    required List<Season> seasons,
    required DateTime now,
    required ScheduleIndex scheduleIndex,
  }) {
    _syncHeldOnCaches(scheduleIndex, now);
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

  SeasonalSuppressionContext _suppressionContext(
    List<Liturgy> all,
    List<Season> seasons,
    DateTime? now,
    ScheduleIndex? scheduleIndex,
  ) {
    if (scheduleIndex == null) {
      return SeasonalSuppressionContext(all: all, seasons: seasons, now: now);
    }
    _syncHeldOnCaches(scheduleIndex, now);
    return _seasonalSuppression ??= SeasonalSuppressionContext(
      all: all,
      seasons: seasons,
      now: now,
      index: scheduleIndex,
    );
  }

  bool Function(DateTime) _stableSeasonalHeldOn(
    Liturgy l,
    Season season,
    SeasonalSuppressionContext suppression,
    bool cacheable,
  ) {
    bool check(DateTime day) => seasonalServiceHeldOn(l, season, CairoTime.fromInstant(day), context: suppression);
    if (!cacheable) return check;
    return _seasonalHeldOnCache.putIfAbsent('${season.id}:${l.id}', () => check);
  }

  ScheduleIndex? _exceptionsIndex;
  DateTime? _exceptionsNow;
  final Map<(String, String, bool), String> _notHeldOnCache = {};

  String _cachedNotHeldOn(
    Liturgy l,
    Season season, {
    required _SeasonCardContext ctx,
    required bool isAr,
  }) {
    String compute() => _westernBidiScheduleText(
          seasonListExceptions(l, season, ctx.all, seasons: ctx.seasons, from: ctx.now, index: ctx.scheduleIndex)
              .map((x) => formatDayMonth(x.date, arabic: isAr))
              .join(isAr ? '، ' : ', '),
        );
    if (ctx.scheduleIndex == null) return compute();
    if (!identical(_exceptionsIndex, ctx.scheduleIndex) || _exceptionsNow != ctx.now) {
      _exceptionsIndex = ctx.scheduleIndex;
      _exceptionsNow = ctx.now;
      _notHeldOnCache.clear();
    }
    return _notHeldOnCache.putIfAbsent((season.id, l.id, isAr), compute);
  }

  Widget _liturgyItem(Liturgy l, Widget card) => HighlightTarget(
        key: ValueKey('liturgy-${l.id}'),
        highlighted: widget.highlightId != null && widget.highlightId == l.id,
        child: card,
      );

  static int _dayRank(DateTime? d, int? weekday, DateTime today) {
    if (d != null) {
      final diff = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
      return diff < 0 ? 100000 + diff : diff;
    }
    return weekday != null ? (weekday - today.weekday + 7) % 7 : 999999;
  }

  List<_ScheduleRow> _buildScheduleRows(
    BuildContext context,
    DateTime now,
    List<Liturgy> items, {
    required bool groupByDay,
  }) {
    if (!groupByDay) return [for (final l in items) _LiturgyCardRow(l)];
    final today = CairoTime.startOfDay(CairoTime.fromInstant(now));
    final groups = <DateTime?, ({int rank, DateTime? dated, int? weekday, List<Liturgy> items})>{};
    for (final l in items) {
      final d = l.date == null ? null : CairoTime.calendarDate(l.date!);
      final rank = _dayRank(d, l.weekday, today);
      final groupDate = d != null
          ? DateTime.utc(d.year, d.month, d.day)
          : (l.weekday != null ? DateTime.utc(today.year, today.month, today.day + rank) : null);
      final existing = groups[groupDate];
      if (existing == null) {
        groups[groupDate] = (rank: rank, dated: d, weekday: l.weekday, items: [l]);
      } else {
        existing.items.add(l);
        if (d != null && existing.dated == null) {
          groups[groupDate] = (rank: existing.rank, dated: d, weekday: existing.weekday, items: existing.items);
        }
      }
    }
    final ordered = groups.values.toList()..sort((a, b) => a.rank.compareTo(b.rank));
    final rows = <_ScheduleRow>[];
    for (final g in ordered) {
      if (g.items.length > 1) {
        g.items.sort((a, b) {
          final t = (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0);
          return t != 0 ? t : a.order.compareTo(b.order);
        });
      }
      final d = g.dated;
      final key = d != null ? 'd-${d.year}-${d.month}-${d.day}' : (g.weekday != null ? 'w-${g.weekday}' : '');
      final label = d != null
          ? '${weekdayLabel(context, d.weekday)} • ${_westernBidiScheduleText(formatDate(d, arabic: context.isAr))}'
          : weekdayLabel(context, g.weekday);
      if (label.isNotEmpty) {
        rows.add(_DayHeaderRow(keySuffix: key, label: label, isToday: g.rank == 0));
      }
      for (final l in g.items) {
        rows.add(_LiturgyCardRow(l));
      }
    }
    return rows;
  }

  Widget _dayHeaderWidget(BuildContext context, _DayHeaderRow row) {
    final pal = context.pal;
    return Padding(
      key: ValueKey('scheduleDay-${row.keySuffix}'),
      padding: const EdgeInsets.only(top: Space.s),
      child: Row(spacing: Space.s, children: [
        Container(width: 4, height: 18, decoration: BoxDecoration(color: pal.primary, borderRadius: BorderRadius.circular(2))),
        Flexible(child: Text(row.label, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800, fontSize: 15))),
        if (row.isToday) Pill(context.tr('today'), key: const Key('scheduleTodayBadge'), color: pal.primary),
      ]),
    );
  }

  Widget _buildScheduleRow(
    BuildContext context,
    _ScheduleRow row,
    Widget Function(Liturgy) cardBuilder,
  ) =>
      switch (row) {
        _DayHeaderRow() => _dayHeaderWidget(context, row),
        _LiturgyCardRow(:final liturgy) => _liturgyItem(liturgy, cardBuilder(liturgy)),
      };

  Widget _groupedLiturgiesBox(
    BuildContext context,
    List<_ScheduleRow> rows, {
    required Widget Function(Liturgy) cardBuilder,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.s,
        children: [for (final row in rows) _buildScheduleRow(context, row, cardBuilder)],
      );

  Key _rowKey(_ScheduleRow row) => switch (row) {
        _DayHeaderRow(:final keySuffix) => ValueKey('row-day-$keySuffix'),
        _LiturgyCardRow(:final liturgy) => ValueKey('row-liturgy-${liturgy.id}'),
      };

  Widget _groupedLiturgiesSliver(
    BuildContext context,
    List<_ScheduleRow> rows, {
    required bool eager,
    required Widget Function(Liturgy) cardBuilder,
  }) {
    if (rows.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
    if (eager) {
      return SliverToBoxAdapter(child: _groupedLiturgiesBox(context, rows, cardBuilder: cardBuilder));
    }
    final rowKeys = [for (final row in rows) _rowKey(row)];
    final indexByKey = <Key, int>{for (var i = 0; i < rowKeys.length; i++) rowKeys[i]: i};
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => Padding(
          key: rowKeys[index],
          padding: index == 0 ? EdgeInsets.zero : const EdgeInsets.only(top: Space.s),
          child: _buildScheduleRow(context, rows[index], cardBuilder),
        ),
        childCount: rows.length,
        findChildIndexCallback: (key) => indexByKey[key],
      ),
    );
  }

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

  static List<Widget> _flattenEagerSlivers(List<Widget> slivers) {
    final boxes = <Widget>[];
    for (final s in slivers) {
      if (s is! SliverToBoxAdapter) return slivers;
      if (s.child != null) boxes.add(s.child!);
    }
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: boxes,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(massSchedulePageStrings);
    // Open the seasonal view by default once seasons and clock resolve while a
    // season that REPLACES the regular schedule is in effect (ADR-172: reactive
    // listeners so state never mutates during build).
    ref.listen<AsyncValue<List<Season>>>(seasonsProvider, (_, _) => _applySeasonDefault(notify: true));
    ref.listen<AsyncValue<DateTime>>(nowProvider, (_, _) => _applySeasonDefault(notify: true));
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
    final parishSettings = ref.watch(settingsProvider.select((s) => s.value));
    final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
    final showImages = _seasons ? ref.watch(featuresProvider.select((f) => f.showImages)) : false;
    final seasonSectionImageStyle =
        _seasons ? ref.watch(featuresProvider.select((f) => f.imageStyles['seasons'])) : null;
    final pendingRoute = _seasons
        ? ref.watch(featuresProvider.select(
            (f) => f.routeEnabled('/contact') ? '/contact' : (f.routeEnabled('/ask') ? '/ask' : null),
          ))
        : null;
    final seasonalPrefs = (
      opts: opts,
      showImages: showImages,
      seasonSectionImageStyle: seasonSectionImageStyle,
      pendingRoute: pendingRoute,
    );

    final showScheduleHeaderShare = !waitingSeasons && !suppressEmpty && !waitingForPages && lits.hasValue;
    final activeSharePath = _seasons
        ? '/mass-schedule?season=1'
        : (_tab == ScheduleTab.all
            ? (_hasActiveReplacingSeason(allSeasons, now) ? '/mass-schedule?season=0' : '/mass-schedule')
            : '/mass-schedule?day=${scheduleTabQuerySlug(_tab)}');
    final activeShareTitle = _seasons
        ? '${context.tr('massSchedule')} — ${context.tr('churchSeasons')}'
        : (_tab == ScheduleTab.all
            ? context.tr('massSchedule')
            : '${context.tr('massSchedule')} — ${_tabLabel(_tab)}');

    final eager = (widget.highlightId ?? '').isNotEmpty;

    return PageBody(
      eager: eager,
      maxContentWidth: 928,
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
      sliverBuilder: (context, _) {
        final slivers = <Widget>[
          sliverBox(const PageIntro(pageKey: CustomizablePages.schedule)),
          if (!suppressEmpty && !waitingForPages)
            sliverBox(
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const NextMassCard(showFullScheduleLink: false),
                      if (showScheduleHeaderShare) ...[
                        const SizedBox(height: 10),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: WhatsAppShareAction(
                            key: const Key('scheduleWhatsappShare'),
                            title: activeShareTitle,
                            path: activeSharePath,
                            parishName: shareParishName(context, parishSettings),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      _scheduleModeToggle(context),
                    ],
                  ),
                ),
              ),
            ),
          // Check error before isLoading: Riverpod 3 keeps isLoading true during
          // automatic retry backoff on AsyncError.
          if (lits.hasError && !lits.hasValue)
            sliverBox(ErrorState(onRetry: () => ref.invalidate(liturgiesProvider)))
          else if ((!lits.hasValue && lits.isLoading) ||
              waitingSeasons ||
              (_seasons && !seasons.hasValue && !seasons.hasError && seasons.isLoading) ||
              waitingForPages)
            sliverBox(const Padding(padding: EdgeInsets.only(top: 16), child: SkeletonList(count: 4)))
          else if (_seasons && seasons.hasError && !seasons.hasValue)
            sliverBox(ErrorState(onRetry: () => ref.invalidate(seasonsProvider)))
          else if (!suppressEmpty && _seasons)
            ..._seasonal(context, allSeasons, allLits, now, scheduleIndex, prefs: seasonalPrefs, eager: eager)
          else if (!suppressEmpty) ...[
            if (!seasons.hasValue && seasons.hasError) sliverBox(_seasonsErrorNotice(context)),
            ..._weekly(context, allLits, allSeasons, now, scheduleIndex, opts: opts, eager: eager),
          ],
          sliverBox(const SizedBox(height: 16)),
          sliverBox(const AlertBanner()),
        ];
        return eager ? _flattenEagerSlivers(slivers) : slivers;
      },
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
    ScheduleIndex scheduleIndex, {
    required ProgramOptions opts,
    required bool eager,
  }) {
    final list = regularLiturgiesForTab(all, _tab, now: now);
    final vespers = vespersAndPraiseForTab(all, _tab, now: now);
    final special = upcomingSpecialLiturgies(all, now);
    // Additive seasons in effect now (e.g. Kiahk or an evening revival): the
    // weekly view stays open, so their services are clearly separated above
    // the continuing regular schedule (ADR-050).
    final activeNow = activeSeasonsAt(seasons, now);
    final revivals = seasonalSchedule(
      seasons.where((s) => !s.replacesRegular && isSeasonActiveAt(s, now)),
      all,
      context: seasons,
      now: now,
      index: scheduleIndex,
    );
    final combinedMode = classifyActiveSeasonsMode(activeNow);
    final isPureAdditive = combinedMode == SeasonMode.additive;
    final activeHasExceptions = isPureAdditive &&
        revivals.isNotEmpty &&
        seasonsSupersedeRegularOccurrences(liturgies: all, seasons: activeNow, now: now, index: scheduleIndex);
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
    final shown = <String, Liturgy>{
      for (final l in [...revivals.values.expand((l) => l), ...special, ...list, ...vespers]) l.id: l,
    };
    final parallel = parallelServices(shown.values.where((l) => !offToday(l)), opts);
    // The reminder's next occurrence skips weeks a season replaces too.
    Widget weeklyCard(Liturgy l) => LiturgyCard(
          liturgy: l,
          parallelText: parallelSummary(context, opts, parallel[l.id] ?? const []),
          notHeldToday: offToday(l),
          heldOn: l.date == null
              ? _stableHeldOn(l, all: all, seasons: seasons, now: now, scheduleIndex: scheduleIndex)
              : null,
        );
    final seasonCtx = (all: all, seasons: seasons, now: now, scheduleIndex: scheduleIndex, parallel: parallel, opts: opts);
    return [
      if (activeNow.isNotEmpty) sliverBox(_seasonModeBanner(context, activeNow, onWeekly: true)),
      for (final e in revivals.entries)
        sliverBox(
          PosterSurfaceCard(
            key: ValueKey('activeAdditiveSeasonCard-${e.key.id}'),
            variant: PosterSurfaceVariant.parchment,
            margin: const EdgeInsets.only(top: Space.m),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionTitle(
                  context.pick(e.key.nameAr, e.key.nameEn),
                  icon: Icons.auto_awesome_rounded,
                  trailing: Pill(context.tr('activeNow'), icon: Icons.circle),
                  compact: true,
                ),
                if (formatSeasonDateRange(e.key, arabic: context.isAr).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: IconLine(
                      Icons.date_range_rounded,
                      _westernBidiScheduleText(formatSeasonDateRange(e.key, arabic: context.isAr)),
                    ),
                  ),
                if (isPureAdditive && classifySeasonMode(e.key) == SeasonMode.additive)
                  if (activeHasExceptions &&
                      seasonsSupersedeRegularOccurrences(
                        liturgies: all,
                        seasons: [e.key],
                        now: now,
                        index: scheduleIndex,
                      ))
                    Padding(
                      key: ValueKey('additiveSeasonExceptionNote-${e.key.id}'),
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: IconLine(Icons.info_outline_rounded, context.tr('seasonRunsAlongsideException')),
                    )
                  else
                    Padding(
                      key: ValueKey('additiveSeasonNote-${e.key.id}'),
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: IconLine(Icons.info_outline_rounded, context.tr('seasonRunsAlongsideRegular')),
                    ),
                if (!e.key.program.isEmpty)
                  Padding(padding: const EdgeInsets.only(bottom: Space.s), child: ProgramDetails(e.key.program)),
                // No audience chips in this view: never filter (Sentry review).
                ..._seasonCardsBox(context, e.value, seasonCtx, season: e.key),
              ],
            ),
          ),
        ),
      // One-off dated services outside any season (e.g. a feast or New
      // Year's Eve), which the weekly tabs cannot show.
      if (special.isNotEmpty) ...[
        sliverBox(SectionTitle(context.tr('specialServices'), icon: Icons.event_available_rounded)),
        _groupedLiturgiesSliver(
          context,
          _buildScheduleRows(context, now, special, groupByDay: true),
          eager: eager,
          cardBuilder: weeklyCard,
        ),
      ],
      if (revivals.isNotEmpty)
        sliverBox(
          Padding(
            padding: const EdgeInsets.only(top: Space.l),
            child: Divider(height: 1, thickness: 1, color: context.pal.ornamentLine),
          ),
        ),
      if (revivals.isNotEmpty || special.isNotEmpty)
        sliverBox(
          SectionTitle(
            context.tr('regularSchedule'),
            key: const Key('regularScheduleSection'),
            icon: Icons.calendar_month_rounded,
            compact: revivals.isNotEmpty,
          ),
        )
      else
        sliverBox(const SizedBox(height: 14)),
      if (revivals.isNotEmpty && isPureAdditive)
        sliverBox(
          Padding(
            key: Key(activeHasExceptions ? 'regularScheduleExceptedHint' : 'regularScheduleContinuesHint'),
            padding: const EdgeInsets.only(bottom: Space.m),
            child: IconLine(
              Icons.calendar_today_rounded,
              context.tr(activeHasExceptions ? 'regularScheduleExceptedHint' : 'regularScheduleContinuesHint'),
            ),
          ),
        ),
      sliverBox(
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
      ),
      sliverBox(const SizedBox(height: 12)),
      if (list.isEmpty)
        sliverBox(const EmptyState(icon: Icons.event_busy))
      else
        _groupedLiturgiesSliver(
          context,
          _buildScheduleRows(context, now, list, groupByDay: showWeekday),
          eager: eager,
          cardBuilder: weeklyCard,
        ),
      if (vespers.isNotEmpty) ...[
        sliverBox(SectionTitle(context.tr('vespersPraise'), icon: Icons.nightlight_round)),
        _groupedLiturgiesSliver(
          context,
          _buildScheduleRows(context, now, vespers, groupByDay: showWeekday || vespers.any((l) => l.date != null)),
          eager: eager,
          cardBuilder: weeklyCard,
        ),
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
    ScheduleIndex scheduleIndex, {
    required _SeasonalPrefs prefs,
    required bool eager,
  }) {
    final opts = prefs.opts;
    final showImages = prefs.showImages;
    final seasonSectionImageStyle = prefs.seasonSectionImageStyle;
    // A season that ended before today is no longer listed (ADR-054).
    final grouped = seasonalSchedule(seasons, all, now: now, index: scheduleIndex);
    final activeNow = activeSeasonsAt(seasons, now);
    final activeEmpty = [for (final s in activeNow) if (!grouped.containsKey(s)) s];
    final entries = _listedSeasonalEntries(seasons, grouped, now);
    final special = upcomingSpecialLiturgies(all, now);
    final allSeasonal = grouped.values.expand((l) => l).toList();
    // One map for every season shown, but two disjoint seasons never pair
    // their undated weekly services (ADR-142).
    final parallel = parallelSeasonalServices(grouped, opts);
    // The chosen audience applies only while its chip is shown (CodeRabbit).
    final keys = _audienceKeys(opts, allSeasonal);
    final audience = keys.length >= 2 && keys.contains(_audience) ? _audience : '';
    final hasAnyContent = entries.isNotEmpty || activeEmpty.isNotEmpty || special.isNotEmpty;
    if (activeNow.isEmpty && !hasAnyContent) {
      return [sliverBox(_noCurrentSeasons(context, seasons, now))];
    }

    final out = <Widget>[];
    final activeMode = classifyActiveSeasonsMode(activeNow);
    if (activeNow.isNotEmpty) {
      out.add(sliverBox(_seasonModeBanner(context, activeNow)));
    }
    if (activeEmpty.isNotEmpty) {
      out.add(sliverBox(KeyedSubtree(
        key: const Key('seasonPendingNotice'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final s in activeEmpty)
              _seasonPendingCard(context, s, mode: activeMode!, pendingRoute: prefs.pendingRoute),
          ],
        ),
      )));
    }
    out.addAll(_audienceFilter(context, keys, audience, opts: opts));

    final seasonCtx = (all: all, seasons: seasons, now: now, scheduleIndex: scheduleIndex, parallel: parallel, opts: opts);
    // Seasons in effect now come first, then the others in date order.
    for (final e in entries) {
      final s = e.key;
      final active = isSeasonActiveAt(s, now);
      final range = _westernBidiScheduleText(formatSeasonDateRange(s, arabic: context.isAr));
      out.add(sliverBox(SectionTitle(
        context.pick(s.nameAr, s.nameEn),
        icon: Icons.auto_awesome_rounded,
        trailing: active ? Pill(context.tr('activeNow'), icon: Icons.circle) : null,
      )));
      final hasImage = s.image != null && showImages;
      final name = context.pick(s.nameAr, s.nameEn);
      final seasonStyle = ImageStyles.resolve('seasons', itemStyle: s.imageStyle, sectionStyle: seasonSectionImageStyle);
      // Optional season / revival picture, in its display style (ADR-023);
      // nothing when there is none.
      if (hasImage && seasonStyle != ImageStyles.avatar) {
        out.add(sliverBox(Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: seasonStyle == ImageStyles.banner ? double.infinity : 560),
            child: DetailCover(key: const Key('seasonCover'), style: seasonStyle, image: s.image!, label: name),
          ),
        )));
      }
      if (range.isNotEmpty || (hasImage && seasonStyle == ImageStyles.avatar)) {
        out.add(sliverBox(Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: Row(children: [
            CardLead(collection: 'seasons', itemStyle: s.imageStyle, image: s.image, size: 72, label: name),
            if (range.isNotEmpty) Expanded(child: IconLine(Icons.date_range_rounded, range)),
          ]),
        )));
      }
      if (!s.program.isEmpty) {
        out.add(sliverBox(Padding(padding: const EdgeInsets.only(bottom: Space.m), child: ProgramDetails(s.program))));
      }
      if (e.value.isNotEmpty) {
        out.addAll(_seasonCardSlivers(
          context,
          e.value,
          seasonCtx,
          spec: (audience: audience, season: s, eager: eager),
        ));
      }
    }

    if (special.isNotEmpty) {
      final today = CairoTime.startOfDay(CairoTime.fromInstant(now));
      final notToday = {
        for (final l in regularSupersededOn(liturgies: all, seasons: seasons, day: today, now: now, index: scheduleIndex))
          l.id,
      };
      final specialParallel = parallelServices(special.where((l) => !notToday.contains(l.id)), opts);
      out.add(sliverBox(SectionTitle(context.tr('specialServices'), icon: Icons.event_available_rounded)));
      out.add(_groupedLiturgiesSliver(
        context,
        _buildScheduleRows(context, now, special, groupByDay: true),
        eager: eager,
        cardBuilder: (l) => LiturgyCard(
          liturgy: l,
          parallelText: parallelSummary(context, opts, specialParallel[l.id] ?? const []),
          notHeldToday: notToday.contains(l.id),
        ),
      ));
    }

    if (activeNow.isEmpty) {
      out.add(sliverBox(_compactNoCurrentSeasons(context, seasons, now)));
    }
    return out;
  }

  Widget _seasonModeBanner(BuildContext context, List<Season> activeSeasons, {bool onWeekly = false}) {
    final pal = context.pal;
    final mode = classifyActiveSeasonsMode(activeSeasons);
    final showWeeklyLink = !onWeekly && mode != SeasonMode.fullPause;
    return PosterSurfaceCard(
      key: const Key('seasonModeBanner'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(top: Space.m),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _westernBidiScheduleText(seasonModeBannerText(activeSeasons, arabic: context.isAr)),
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

  Widget? _pendingCardAction(BuildContext context, Season s, {required SeasonMode mode, String? pendingRoute}) {
    if (mode != SeasonMode.fullPause) {
      return TextButton.icon(
        key: ValueKey('seasonPendingWeeklyLink-${s.id}'),
        onPressed: _switchToWeekly,
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: const Icon(Icons.calendar_month_rounded, size: 18),
        label: Text(context.tr('viewWeeklySchedule')),
      );
    }
    if (pendingRoute == null) return null;
    final isContact = pendingRoute == '/contact';
    return TextButton.icon(
      key: ValueKey('${isContact ? 'seasonPendingContactLink' : 'seasonPendingAskLink'}-${s.id}'),
      onPressed: () => GoRouter.maybeOf(context)?.go(pendingRoute),
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: Icon(isContact ? Icons.contact_phone_rounded : Icons.forum_rounded, size: 18),
      label: Text(context.tr(isContact ? 'contact' : 'ask')),
    );
  }

  Widget _seasonPendingCard(BuildContext context, Season s, {required SeasonMode mode, String? pendingRoute}) {
    final pal = context.pal;
    final range = _westernBidiScheduleText(formatSeasonDateRange(s, arabic: context.isAr));
    final bodyKey = mode == SeasonMode.fullPause ? 'seasonPendingFullPauseBody' : 'seasonPendingBody';
    final action = _pendingCardAction(context, s, mode: mode, pendingRoute: pendingRoute);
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
            Text(context.tr(bodyKey), style: TextStyle(color: pal.ink, height: 1.55)),
            if (action != null) ...[
              const SizedBox(height: 8),
              action,
            ],
          ],
      ),
    );
  }

  String? _nextSeasonDetail(BuildContext context, List<Season> seasons, DateTime now) {
    final next = nextUpcomingSeason(seasons, now);
    if (next == null) return null;
    final start = CairoTime.calendarDate(next.startsAt!);
    final today = CairoTime.fromInstant(now);
    final date = _westernBidiScheduleText(
      start.year == today.year
          ? formatDayMonth(start, arabic: context.isAr)
          : formatDate(start, arabic: context.isAr),
    );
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
    return PosterSurfaceCard(
      key: const Key('noCurrentSeasons'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(top: Space.l),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
  List<Widget> _audienceFilter(
    BuildContext context,
    Set<String> keys,
    String selected, {
    required ProgramOptions opts,
  }) {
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
      sliverBox(
        Padding(
          padding: const EdgeInsets.only(top: Space.m),
          child: Wrap(
            key: const Key('seasonalAudienceChips'),
            spacing: 8,
            runSpacing: 8,
            children: [
              chip('', context.tr('allAudiences')),
              for (final o in ProgramOptions.withUsed(opts.audiences, keys, opts.audience))
                if (keys.contains(o.key)) chip(o.key, context.pick(o.labelAr, o.labelEn)),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _emptyAudienceState(BuildContext context, Season? season, String audience) {
    if (audience.isEmpty) return const EmptyState(icon: Icons.event_busy);
    return EmptyState(
      key: Key('emptyAudienceState-${season?.id ?? 'season'}'),
      icon: Icons.event_busy,
      message: context.tr('noAudienceServices'),
      action: OutlinedButton.icon(
        key: Key('resetAudienceFilter-${season?.id ?? 'season'}'),
        onPressed: () => setState(() => _audience = ''),
        icon: const Icon(Icons.filter_alt_off_rounded, size: 18),
        label: Text(context.tr('showAllAudiences')),
      ),
    );
  }

  Widget Function(Liturgy) _seasonCardBuilder(
    BuildContext context,
    _SeasonCardContext ctx, {
    Season? season,
  }) {
    final suppression = season == null ? null : _suppressionContext(ctx.all, ctx.seasons, ctx.now, ctx.scheduleIndex);
    final today = ctx.now == null ? null : CairoTime.startOfDay(CairoTime.fromInstant(ctx.now!));
    final seasonActiveToday = season != null && ctx.now != null && isSeasonActiveAt(season, ctx.now!);
    final isAr = context.isAr;
    return (l) {
      final offToday = seasonActiveToday &&
          l.date == null &&
          l.weekday == today!.weekday &&
          !seasonalServiceHeldOn(l, season, today, context: suppression!);
      return LiturgyCard(
        liturgy: l,
        season: season,
        parallelText: parallelSummary(context, ctx.opts, ctx.parallel[l.id] ?? const []),
        notHeldToday: offToday,
        heldOn: season != null && l.date == null
            ? _stableSeasonalHeldOn(l, season, suppression!, ctx.scheduleIndex != null)
            : null,
        recurUntil: liturgyRecurUntil(l, season: season, seasons: ctx.seasons, now: ctx.now),
        notHeldOn: season == null ? '' : _cachedNotHeldOn(l, season, ctx: ctx, isAr: isAr),
      );
    };
  }

  /// A season's services rendered as box widgets (for bounded additive cards).
  List<Widget> _seasonCardsBox(
    BuildContext context,
    List<Liturgy> list,
    _SeasonCardContext ctx, {
    Season? season,
  }) {
    if (list.isEmpty) return const [EmptyState(icon: Icons.event_busy)];
    final rows = _buildScheduleRows(
      context,
      ctx.now ?? DateTime.now(),
      list,
      groupByDay: list.any((l) => l.date != null || l.weekday != null),
    );
    return [_groupedLiturgiesBox(context, rows, cardBuilder: _seasonCardBuilder(context, ctx, season: season))];
  }

  /// A season's services, filtered by [spec.audience] (a service without an
  /// audience is for everyone), each with the services held at the same
  /// time in another hall ([ctx.parallel], ADR-041).
  ///
  /// A sample still listed but not held on some days, because another
  /// season's real service takes its time, says so on its card («لا يُقام
  /// ٢٣ يونيو», ADR-054); past days are not named.
  List<Widget> _seasonCardSlivers(
    BuildContext context,
    List<Liturgy> list,
    _SeasonCardContext ctx, {
    required _SeasonSliverSpec spec,
  }) {
    final shown = spec.audience.isEmpty
        ? list
        : [for (final l in list) if (audienceMatches(l, spec.audience, ctx.opts)) l];
    if (shown.isEmpty) return [sliverBox(_emptyAudienceState(context, spec.season, spec.audience))];
    final rows = _buildScheduleRows(
      context,
      ctx.now ?? DateTime.now(),
      shown,
      groupByDay: shown.any((l) => l.date != null || l.weekday != null),
    );
    return [
      _groupedLiturgiesSliver(
        context,
        rows,
        eager: spec.eager,
        cardBuilder: _seasonCardBuilder(context, ctx, season: spec.season),
      ),
    ];
  }
}

typedef _SeasonalPrefs = ({
  ProgramOptions opts,
  bool showImages,
  String? seasonSectionImageStyle,
  String? pendingRoute,
});

typedef _SeasonSliverSpec = ({
  String audience,
  Season? season,
  bool eager,
});

typedef _SeasonCardContext = ({
  List<Liturgy> all,
  List<Season> seasons,
  DateTime? now,
  ScheduleIndex? scheduleIndex,
  Map<String, List<Liturgy>> parallel,
  ProgramOptions opts,
});

sealed class _ScheduleRow {
  const _ScheduleRow();
}

final class _DayHeaderRow extends _ScheduleRow {
  final String keySuffix;
  final String label;
  final bool isToday;
  const _DayHeaderRow({required this.keySuffix, required this.label, required this.isToday});
}

final class _LiturgyCardRow extends _ScheduleRow {
  final Liturgy liturgy;
  const _LiturgyCardRow(this.liturgy);
}

/// [l] shows under the audience chip [audience] (ADR-041): its own audience,
/// or none / an unknown key (no chip of its own) = for everyone (Sentry review).
bool audienceMatches(Liturgy l, String audience, ProgramOptions opts) {
  final a = l.program.audience;
  // `kids` and `children` are one audience (ADR-043).
  return audience.isEmpty || a.isEmpty || opts.audienceKey(a) == audience || opts.audience(a) == null;
}
