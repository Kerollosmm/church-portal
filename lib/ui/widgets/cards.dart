import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show formatWesternBidi;
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart' show customLinkTargets, isInternalAppLink, resolvePublicLink;
import '../../domain/features.dart';
import '../../domain/image_style.dart' show ImageStyles;
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/reminders.dart';
import '../../domain/rules.dart' show toWesternDigits;
import '../../domain/schedule.dart';
import '../../domain/schedule_snapshot.dart';
import '../../domain/share.dart';
import '../../domain/today.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import 'common.dart';
import 'deferred_action.dart';
import 'event_card_menu.dart' deferred as card_menu;
import 'item_image.dart';
import 'poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;
import 'program_details.dart';
import 'remind_me.dart';
import 'styled_image.dart';

export 'program_details.dart' show ProgramDetails, parallelSummary, parallelThenLine;
export 'styled_image.dart';

bool _sameCairoDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

DateTime _seasonSearchStart(DateTime now, Season? season) {
  final sStart = season?.startsAt;
  if (sStart != null && sStart.isAfter(now)) return sStart;
  return now;
}

bool _isPastSeasonEnd(DateTime t, Season? season) => season?.endsAt != null && !t.isBefore(season!.endsAt!);

bool _shouldAdvanceSeasonalWeek(DateTime candidate, DateTime effectiveNow, DateTime now, {required bool skipToday}) =>
    candidate.isBefore(effectiveNow) || (skipToday && _sameCairoDay(candidate, CairoTime.fromInstant(now)));

DateTime? _nextSeasonalWeeklyStart(Liturgy l, DateTime now, Season? season, {required bool skipToday}) {
  final effectiveNow = _seasonSearchStart(now, season);
  final base = CairoTime.fromInstant(effectiveNow);
  final daysAhead = ((l.weekday ?? 7) - base.weekday + 7) % 7;
  final minutes = l.startMinutes ?? 0;
  var t = CairoTime.at(base.year, base.month, base.day + daysAhead, minutes);
  if (_shouldAdvanceSeasonalWeek(t, effectiveNow, now, skipToday: skipToday)) {
    t = CairoTime.at(base.year, base.month, base.day + daysAhead + 7, minutes);
  }
  return _isPastSeasonEnd(t, season) ? null : t;
}

/// The occurrence a liturgy card's «ذكّرني» is for, or null when there is
/// none to remind of. [skipToday]: today's service is replaced by a season
/// service (the card's «لا يقام اليوم»): a dated service then has no
/// occurrence, a weekly one points at a later week. [heldOn] (the schedule
/// page's season-aware check, by Cairo start of day) skips weeks a season
/// replaces too; none held in the next 12 weeks = null.
/// When [season] is given for an undated seasonal liturgy, occurrences are
/// bounded to `[season.startsAt, season.endsAt)`.
DateTime? nextLiturgyOccurrence(
  Liturgy l,
  DateTime now, {
  bool skipToday = false,
  bool Function(DateTime day)? heldOn,
  Season? season,
}) {
  if (l.date != null) {
    if (skipToday) return null;
    final c = CairoTime.calendarDate(l.date!);
    return CairoTime.at(c.year, c.month, c.day, l.startMinutes ?? 0);
  }
  final weekday = l.weekday ?? 7;
  final isRegular = l.seasonKey == null;
  final cNow = CairoTime.fromInstant(now);
  var target = isRegular
      ? nextValidWeeklyStart(
          [weekday],
          l.startMinutes ?? 0,
          now,
          window: ValidityWindow(validFrom: l.validFrom, validUntil: l.validUntil),
        )
      : _nextSeasonalWeeklyStart(l, now, season, skipToday: skipToday);
  if (target == null) return null;
  if (skipToday && isRegular) {
    final tCal = CairoTime.calendarDate(target);
    if (tCal.year == cNow.year && tCal.month == cNow.month && tCal.day == cNow.day) {
      final nextDay = CairoTime.at(tCal.year, tCal.month, tCal.day + 1);
      target = nextValidWeeklyStart(
        [weekday],
        l.startMinutes ?? 0,
        nextDay,
        window: ValidityWindow(validFrom: l.validFrom, validUntil: l.validUntil),
      );
      if (target == null) return null;
    }
  }
  if (heldOn == null) return target;
  for (var w = 0; w < 12; w++) {
    if (isRegular && !isWithinValidityDates(l.validFrom, l.validUntil, target!)) return null;
    if (!isRegular && _isPastSeasonEnd(target!, season)) return null;
    if (heldOn(CairoTime.startOfDay(CairoTime.fromInstant(target!)))) return target;
    final tCal = CairoTime.calendarDate(target);
    target = CairoTime.at(tCal.year, tCal.month, tCal.day + 7, l.startMinutes ?? 0);
  }
  return null;
}

String _liturgyTimeText(BuildContext context, String start, String end) =>
    context.isAr ? formatRangeArabic(start, end) : formatRangeLatin(start, end);

String _liturgySharePath(Liturgy l) => l.seasonKey != null ? '/mass-schedule?season=1' : '/mass-schedule?season=0';

String _liturgyTargetPath(Liturgy l) => '${_liturgySharePath(l)}&highlight=${Uri.encodeQueryComponent(l.id)}';

class CompactShareButton extends StatelessWidget {
  final String title;
  final VoidCallback onTap;
  final Color? color;
  const CompactShareButton({super.key, required this.title, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: actionSemanticLabel(context.tr('share'), title),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: onTap,
        icon: Icon(Icons.share_rounded, size: 20, color: color ?? context.pal.muted),
      );
}

void shareCardText(BuildContext context, {required String title, required String text}) => shareOrCopy(
      context, title: title, shareText: text, copyText: text,
      copiedMessage: context.tr('copied'), copyFailedMessage: context.tr('linkCopyFailed', {'u': text}),
    );

/// Resolves the parish name for public share payloads from [settings]
/// (`ChurchSettings.nameAr` in Arabic, `nameEn` in English), falling back to
/// the localized `appShort` string when settings are absent or blank.
String shareParishName(BuildContext context, ChurchSettings? settings) {
  final raw = context.isAr
      ? (settings?.nameAr.trim() ?? '')
      : (settings?.nameEn.trim().isNotEmpty == true
          ? settings!.nameEn.trim()
          : (settings?.nameAr.trim() ?? ''));
  return raw.isNotEmpty ? raw : context.tr('appShort');
}

class CalendarExportData {
  final String uid, title, description, location, filename;
  final DateTime startsAt;
  final DateTime? endsAt, recurUntil;
  final bool recurringWeekly;
  const CalendarExportData({
    required this.uid, required this.title, required this.startsAt, this.endsAt,
    this.recurringWeekly = false, this.recurUntil, this.description = '', this.location = '', required this.filename,
  });
}

CalendarExportData liturgyCalendarData(BuildContext context, Liturgy l,
        {required ({DateTime startsAt, DateTime endsAt, DateTime? recurUntil}) schedule,
        required ({String location, String? path}) target}) =>
    CalendarExportData(
      uid: l.date == null ? 'liturgy-${l.id}@maximos-domadios' : 'liturgy-${l.id}-${isoDate(CairoTime.calendarDate(l.date!))}@maximos-domadios',
      title: context.pick(l.nameAr, l.nameEn), startsAt: schedule.startsAt, endsAt: schedule.endsAt, recurringWeekly: l.date == null,
      recurUntil: schedule.recurUntil, description: shareableUrlForPath(target.path ?? '/mass-schedule', english: !context.isAr),
      location: target.location, filename: safeIcsFilename('liturgy_${l.id}', fallback: 'liturgy'),
    );

/// Preloads the deferred event-card menu chunk outside `FakeAsync` test zones
/// so Dart VM deferred loading completes reliably across widget tests.
@visibleForTesting
Future<void> preloadEventCardMenuForTest() => card_menu.loadLibrary();

Future<void> showEventCardMenu(
  BuildContext context, {
  required String title,
  CalendarExportData? calendar,
  required VoidCallback onShare,
}) =>
    runDeferredAction(
      context: context,
      loadLibrary: card_menu.loadLibrary,
      source: 'event_card_menu',
      guardKey: 'event_card_menu',
      onLoaded: () => card_menu.showEventCardMenuSheet(
        context,
        title: title,
        calendar: calendar,
        onShare: onShare,
      ),
    );

bool _isMenuShortcut(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.contextMenu) return true;
  return key == LogicalKeyboardKey.f10 && HardwareKeyboard.instance.isShiftPressed;
}

bool _isActivateKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.space;

KeyEventResult _handleCardMenuKey(
  FocusNode node,
  KeyEvent event,
  VoidCallback onMenu, {
  required bool activateOnPrimaryFocus,
}) {
  if (event is! KeyDownEvent) return KeyEventResult.ignored;
  final key = event.logicalKey;
  if (_isMenuShortcut(key)) {
    onMenu();
    return KeyEventResult.handled;
  }
  if (activateOnPrimaryFocus && node.hasPrimaryFocus && _isActivateKey(key)) {
    onMenu();
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}

class EventCardLongPress extends StatelessWidget {
  final VoidCallback? onLongPress;
  final Widget child;
  const EventCardLongPress({super.key, required this.onLongPress, required this.child});
  @override
  Widget build(BuildContext context) {
    final cb = onLongPress;
    if (cb == null) return child;
    return Focus(
      onKeyEvent: (node, event) => _handleCardMenuKey(node, event, cb, activateOnPrimaryFocus: true),
      child: Semantics(
        onLongPress: cb,
        onLongPressHint: context.tr('cardActionsHint'),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onLongPress: cb,
          onSecondaryTap: cb,
          child: child,
        ),
      ),
    );
  }
}

/// Card for one liturgy on the schedule page.
class LiturgyCard extends ConsumerStatefulWidget {
  final Liturgy liturgy;
  final bool showWeekday;
  final bool showDate;

  /// Services held at the same time in another hall (ADR-041), e.g.
  /// «القاعة السفلية (شباب)»; '' = none.
  final String parallelText;

  /// A regular service a season supersedes TODAY ([regularSupersededOn]):
  /// marked «لا يُقام اليوم» so the weekly tab never contradicts the home
  /// card (ADR-050).
  final bool notHeldToday;

  /// Season-aware "is this service held on that day" for the reminder's
  /// next occurrence (Cairo start of day); null = every week.
  final bool Function(DateTime day)? heldOn;

  /// Optional explicit recurrence upper bound (e.g. parent season end date).
  final DateTime? recurUntil;

  /// Optional parent [Season] bounding undated seasonal occurrences to `[startsAt, endsAt)`.
  final Season? season;

  const LiturgyCard(
      {super.key,
      required this.liturgy,
      this.showWeekday = false,
      this.showDate = false,
      this.parallelText = '',
      this.notHeldToday = false,
      this.heldOn,
      this.notHeldOn = '',
      this.recurUntil,
      this.season});

  /// The days a listed season sample is not held (ADR-054), already
  /// formatted («٢٣ يونيو»); '' = none.
  final String notHeldOn;

  @override
  ConsumerState<LiturgyCard> createState() => _LiturgyCardState();
}

class _LiturgyCardState extends ConsumerState<LiturgyCard> {
  Liturgy? _cachedLiturgy;
  bool? _cachedNotHeldToday;
  bool Function(DateTime)? _cachedHeldOn;
  Season? _cachedSeason;
  DateTime? _cachedCairoDate;
  DateTime? _cachedOcc;

  IconData get _icon => switch (widget.liturgy.type) {
        'vespers' || 'praise' || 'vigil' => Icons.nightlight_round,
        _ when widget.liturgy.nameAr.contains('سهرة') || widget.liturgy.nameEn.toLowerCase().contains('vigil') => Icons.nightlight_round,
        'other' => Icons.menu_book_rounded,
        _ => Icons.church_rounded,
      };

  DateTime? _resolveOccurrence(Liturgy l, DateTime instant, DateTime cairoDate, Season? season) {
    final sameInputs = identical(_cachedLiturgy, l) &&
        _cachedNotHeldToday == widget.notHeldToday &&
        identical(_cachedHeldOn, widget.heldOn) &&
        identical(_cachedSeason, season) &&
        _cachedCairoDate == cairoDate;
    final occStillValid = l.date != null || _cachedOcc == null || !instant.isAfter(_cachedOcc!);
    if (sameInputs && occStillValid) return _cachedOcc;
    _cachedLiturgy = l;
    _cachedNotHeldToday = widget.notHeldToday;
    _cachedHeldOn = widget.heldOn;
    _cachedSeason = season;
    _cachedCairoDate = cairoDate;
    _cachedOcc = nextLiturgyOccurrence(l, instant, skipToday: widget.notHeldToday, heldOn: widget.heldOn, season: season);
    return _cachedOcc;
  }

  Widget _timeBadge(BuildContext context, String timeText) {
    final pal = context.pal;
    return Container(
      key: ValueKey('liturgyTime-${widget.liturgy.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: pal.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: pal.poster.goldBorder),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
        ExcludeSemantics(child: Icon(_icon, size: 16, color: pal.primary)),
        Flexible(
          child: Text(timeText, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: pal.primary, fontWeight: FontWeight.w800, fontSize: 13)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.liturgy;
    final cairoDate = ref.watch(cairoDateProvider);
    final effectiveSeason = widget.season ??
        (l.seasonKey != null && l.date == null
            ? resolveLiturgySeason(l, seasons: ref.watch(seasonsProvider).value ?? const [], now: cairoDate)
            : null);
    final nextState = ref.watch(nowProvider.select((n) {
      final instant = n.value ?? DateTime.now();
      final occ = _resolveOccurrence(l, instant, cairoDate, effectiveSeason);
      return (occ: occ, past: occ == null || occ.isBefore(instant));
    }));
    final title = context.pick(l.nameAr, l.nameEn);
    final timeText = _liturgyTimeText(context, l.start, l.end)
        .replaceAllMapped(RegExp(r'\d{1,2}:\d{2}'), (m) => formatWesternBidi(m[0]!));
    final next = nextState.occ;
    final isWeekly = l.date == null;
    final hasCalendar = next != null && l.startMinutes != null && (l.date != null || (l.weekday != null && l.weekday! >= 1 && l.weekday! <= 7));
    final effectiveRecurUntil = widget.recurUntil ??
        (l.seasonKey != null && isWeekly && next != null
            ? liturgyRecurUntil(l, season: effectiveSeason, seasons: ref.watch(seasonsProvider).value ?? const [], now: next)
            : l.calendarRecurUntil);
    void shareLiturgy() => shareCardText(
          context, title: title,
          text: formatScheduleShareText(
            title: title, day: l.date != null ? formatDate(CairoTime.calendarDate(l.date!), arabic: context.isAr) : weekdayLabel(context, l.weekday),
            time: _liturgyTimeText(context, l.start, l.end), location: servicePlace(context, ref.read(featuresProvider).programOptions, l),
            parishName: shareParishName(context, ref.read(settingsProvider).value),
            path: _liturgySharePath(l), highlightId: l.id, english: !context.isAr,
          ),
        );
    void openCardMenu() {
      final f = ref.read(featuresProvider);
      final settings = f.enabled(Sections.contactInfo) ? ref.read(settingsProvider).value : null;
      final cal = !hasCalendar ? null : liturgyCalendarData(
        context, l,
        schedule: (startsAt: next, endsAt: calendarEndsAt(next, startMinutes: l.startMinutes!, endMinutes: l.endMinutes), recurUntil: effectiveRecurUntil),
        target: (location: calendarLocation(context, settings, place: servicePlace(context, f.programOptions, l)), path: _liturgyTargetPath(l)),
      );
      showEventCardMenu(context, title: title, calendar: cal, onShare: shareLiturgy);
    }

    final pal = context.pal;
    final metaChips = [
      for (final (icon, text) in [
        (Icons.place_outlined, context.pick(l.placeAr, l.placeEn)),
        (Icons.people_outline, context.pick(l.audienceAr, l.audienceEn)),
        if (effectiveSeason != null) (Icons.auto_awesome_rounded, context.pick(effectiveSeason.nameAr, effectiveSeason.nameEn)),
      ])
        if (text.isNotEmpty)
          Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
            ExcludeSemantics(child: Icon(icon, size: 15, color: pal.muted)),
            Flexible(child: Text(text, style: TextStyle(color: pal.muted, fontSize: 13, fontWeight: FontWeight.w600))),
          ]),
    ];
    Pill statusPill(String text, Key key, {IconData icon = Icons.event_busy, int? maxLines = 2}) =>
        Pill(text, key: key, icon: icon, color: pal.muted, maxLines: maxLines);
    final pills = [
      if (widget.notHeldToday) statusPill(context.tr('notHeldToday'), const Key('notHeldToday')),
      if (widget.notHeldOn.isNotEmpty)
        statusPill(context.tr('notHeldOn', {'d': widget.notHeldOn}), const Key('notHeldOn'), maxLines: null),
      if (l.seasonKey == null && isWeekly && l.validUntil != null &&
          isWithinValidityDates(l.validFrom, l.validUntil, CairoTime.fromInstant(cairoDate)))
        statusPill(context.tr('validUntilPill', {'d': formatDate(CairoTime.calendarDate(l.validUntil!), arabic: context.isAr)}),
            ValueKey('validUntilPill-${l.id}'), icon: Icons.date_range_outlined),
    ];
    final meta = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
      if (pills.isNotEmpty) Wrap(spacing: 6, runSpacing: 4, children: pills),
      Text(title, style: TextStyle(color: pal.ink, fontWeight: FontWeight.w800, fontSize: 15)),
      if (metaChips.isNotEmpty) Wrap(spacing: 10, runSpacing: 4, children: metaChips),
      ProgramDetails(l.program, parallelText: widget.parallelText),
    ]);
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      if (next != null && !nextState.past)
        RemindMeButton(
          eventKey: EventKey.liturgy(l.id),
          occurrence: l.date != null ? isoDate(CairoTime.calendarDate(l.date!)) : null,
          title: {'ar': l.nameAr, 'en': l.nameEn},
          startsAt: next,
          endsAt: l.startMinutes == null ? null : calendarEndsAt(next, startMinutes: l.startMinutes!, endMinutes: l.endMinutes),
          recurring: isWeekly,
          recurUntil: effectiveRecurUntil,
        ),
      CompactShareButton(key: ValueKey('liturgyShare-${l.id}'), title: title, onTap: shareLiturgy),
    ]);
    final timeBadge = timeText.isEmpty ? null : _timeBadge(context, timeText);
    final isDesktop = MediaQuery.sizeOf(context).width >= 720;
    final card = PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      elevated: false,
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 14 : 12, vertical: 10),
      child: isDesktop
          ? Row(key: ValueKey('liturgyDesktopRow-${l.id}'), spacing: 12, children: [?timeBadge, Expanded(child: meta), actions])
          : Column(key: ValueKey('liturgyMobileLayout-${l.id}'), crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
              meta,
              LayoutBuilder(builder: (context, box) => box.maxWidth < 290 || MediaQuery.textScalerOf(context).scale(1) > 1.25
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
                      if (timeBadge != null) Align(alignment: AlignmentDirectional.centerStart, child: timeBadge),
                      Align(alignment: AlignmentDirectional.centerEnd, child: actions),
                    ])
                  : Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, spacing: 8, children: [
                      if (timeBadge != null) Flexible(child: timeBadge) else const SizedBox.shrink(),
                      actions,
                    ])),
            ]),
    );
    return EventCardLongPress(onLongPress: openCardMenu, child: card);
  }
}

/// "Next liturgy" smart card (unified dark-brown espresso poster card across
/// Home `/` and `/mass-schedule`).
class NextMassCard extends ConsumerWidget {
  final Key? cardKey;
  final bool showFullScheduleLink;
  final bool? wideLayout;

  const NextMassCard({
    super.key,
    this.cardKey,
    this.showFullScheduleLink = true,
    this.wideLayout,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routePath = GoRouter.maybeOf(context)?.routerDelegate.currentConfiguration.uri.path;
    final showScheduleLink = showFullScheduleLink && routePath != '/mass-schedule';
    final lits = ref.watch(liturgiesProvider);
    final seasons = ref.watch(seasonsProvider);
    final waitingSeasons = ref.watch(seasonsGateWaitingProvider);
    final scheduleNow = ref.watch(seasonsScheduleNowProvider);

    Widget body;
    NextMassResult? result;
    if ((!lits.hasValue && lits.hasError) || (!seasons.hasValue && seasons.hasError)) {
      // Check error before isLoading: Riverpod 3 keeps isLoading true during
      // automatic retry backoff on AsyncError. Also avoid announcing a regular
      // mass as next once seasonsProvider has timed out/errored.
      body = ErrorState(onEspresso: true, onRetry: () {
        if (!lits.hasValue) ref.invalidate(liturgiesProvider);
        if (!seasons.hasValue) ref.invalidate(seasonsProvider);
      });
    } else if ((!lits.hasValue && lits.isLoading) || waitingSeasons) {
      body = const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SkeletonBox(height: 14, width: 120, onEspresso: true),
        SizedBox(height: 10),
        SkeletonBox(height: 22, width: 220, onEspresso: true),
        SizedBox(height: 8),
        SkeletonBox(height: 16, width: 180, onEspresso: true),
      ]);
    } else {
      final s = ref.watch(settingsProvider).value;
      final opts = ref.watch(featuresProvider.select((f) => f.programOptions));
      final loadedSeasons = seasons.value ?? const <Season>[];
      final scheduleIndex = ref.watch(scheduleIndexProvider);
      final nextMass = ref.watch(nextMassProvider);
      // The exact same resolver as the admin schedule preview (ADR-142).
      final presentation = resolveNextMassPresentation(
        ScheduleSource(liturgies: lits.value ?? const [], seasons: loadedSeasons, opts: opts),
        now: scheduleNow,
        index: scheduleIndex,
        precomputedResult: nextMass,
      );
      final r = presentation.result;
      result = r;
      // The «يُقام الآن» box names the services running at this moment in
      // the other halls (ADR-049 item 1: youth and children's Pascha beside
      // the main church's): no extra read, the card already holds them.
      final parallelText = toWesternDigits(parallelSummary(context, opts, presentation.nextParallelSameTime));
      final parallelThen = [
        for (final o in presentation.nextParallelThen)
          toWesternDigits(parallelThenLine(context, opts, o.liturgy, _hm(context, o.start))),
      ];
      final nowParallelText = toWesternDigits(parallelSummary(context, opts, presentation.nowParallel));
      final contactSettings = ref.watch(featuresProvider.select((f) => f.enabled(Sections.contactInfo))) ? s : null;
      body = _content(context, r, ref.watch(todaySettingsProvider), s?.lat, s?.lng, parallelText, opts,
          nowParallelText, parallelThen, loadedSeasons, contactSettings, s);
    }

    final pal = context.pal;
    // During a season that replaces the weekly schedule the card lists its
    // prayers (Pascha hours…), not only masses (ADR-043); it is also «الصلاة
    // القادمة» whenever the service it shows is not a mass (a revival night,
    // ADR-045).
    final shown = [result?.happeningNow, result?.next].whereType<LiturgyOccurrence>();
    final today = CairoTime.startOfDay(CairoTime.fromInstant(scheduleNow));
    final seasonal = activeSeasonsAt(seasons.value ?? const [], scheduleNow).any((s) => s.replacesOn(today)) ||
        shown.any((o) => o.liturgy.type != 'mass');

    final poster = pal.poster;
    final goldInk = espressoGoldInk(pal);
    final compactHeader = MediaQuery.sizeOf(context).width < 420 || MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.5;
    final headerTitle = Row(mainAxisSize: MainAxisSize.min, children: [
      ExcludeSemantics(child: Icon(Icons.access_time_filled_rounded, color: goldInk, size: 22)),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          context.tr(seasonal ? 'nextPrayer' : 'nextMass'),
          style: displayStyle(context, size: 22, color: poster.espressoInk, height: 1.3),
        ),
      ),
    ]);
    final scheduleBtn = showScheduleLink
        ? OutlinedButton.icon(
            key: const Key('nextMassFullScheduleLink'),
            onPressed: () => context.go('/mass-schedule'),
            style: OutlinedButton.styleFrom(
              foregroundColor: goldInk,
              backgroundColor: espressoTintSurface(pal, 0.14),
              side: BorderSide(color: goldInk.withValues(alpha: 0.78), width: 1.3),
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            iconAlignment: IconAlignment.end,
            icon: ExcludeSemantics(child: Icon(Icons.arrow_forward_rounded, size: 17, color: goldInk)),
            label: Text(context.tr('fullSchedule')),
          )
        : null;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return PosterSurfaceCard(
      key: cardKey,
      variant: PosterSurfaceVariant.espresso,
      padding: EdgeInsets.all(narrow ? Space.m : Space.l),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compactHeader)
            Wrap(
              key: const Key('nextMassPosterHeader'),
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [headerTitle, ?scheduleBtn],
            )
          else
            Row(
              key: const Key('nextMassPosterHeader'),
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: headerTitle),
                if (scheduleBtn != null) ...[const SizedBox(width: 12), scheduleBtn],
              ],
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 14),
            child: ExcludeSemantics(
              child: SizedBox(
                key: const Key('nextMassGoldDivider'),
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
          body,
        ],
      ),
    );
  }

  /// [t] (a Cairo instant) as «03:30 ص» / "03:30 AM".
  static String _hm(BuildContext context, DateTime t) {
    final c = CairoTime.fromInstant(t);
    final hm = '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
    return context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);
  }

  Widget _espressoPill(
    BuildContext context,
    String text, {
    Key? key,
    IconData? icon,
    int? maxLines = 2,
    bool balanced = false,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final goldInk = espressoGoldInk(pal);
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
      decoration: BoxDecoration(
        color: espressoTintSurface(pal),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: goldInk.withValues(alpha: 0.52)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            ExcludeSemantics(child: Icon(icon, size: 14, color: goldInk)),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: balanced
                ? BalancedText(
                    text,
                    maxLines: maxLines,
                    style: TextStyle(color: poster.espressoInk, fontWeight: FontWeight.w700, fontSize: 12),
                  )
                : Text(
                    text,
                    maxLines: maxLines,
                    overflow: maxLines == null ? null : TextOverflow.ellipsis,
                    style: TextStyle(color: poster.espressoInk, fontWeight: FontWeight.w700, fontSize: 12),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, NextMassResult r, TodaySettings today, double? lat, double? lng,
      [String parallelText = '',
      ProgramOptions opts = ProgramOptions.defaults,
      String nowParallelText = '',
      List<String> parallelThen = const [],
      List<Season> allSeasons = const [],
      ChurchSettings? contactSettings,
      ChurchSettings? parishSettings]) {
    if (r.isEmpty) return EmptyState(message: context.tr('noUpcoming'), icon: Icons.event_busy, onEspresso: true);
    final pal = context.pal;
    final poster = pal.poster;
    final goldInk = espressoGoldInk(pal);
    final children = <Widget>[];
    final seasonChip = r.activeSeasons.isNotEmpty
        ? _espressoPill(
            context,
            toWesternDigits(seasonModeCardLabel(r.activeSeasons, arabic: context.isAr)),
            key: const Key('seasonActivePill'),
            icon: Icons.auto_awesome,
            maxLines: null, // every active season name must stay readable
            balanced: true,
          )
        : null;
    if (seasonChip != null && r.next == null) {
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: seasonChip,
      ));
    }
    final useWideRow = wideLayout ?? (MediaQuery.sizeOf(context).width >= 600);
    if (r.happeningNow != null) {
      final o = r.happeningNow!;
      // Without a free-text place the line already names the venue: no pill.
      final lineHasVenue = context.pick(o.liturgy.placeAr, o.liturgy.placeEn).trim().isEmpty;
      final nowPill = _espressoPill(
        context,
        context.tr('happeningNow'),
        key: const Key('happeningNowPill'),
        icon: Icons.circle,
      );
      final nowLine = Text(
        toWesternDigits(serviceWithPlace(context, opts, o.liturgy)),
        key: const Key('happeningNowLine'),
        style: TextStyle(fontWeight: FontWeight.w700, color: poster.espressoInk),
      );
      // When it ends («حتى 03:30 ص»), in the app's 12-hour ص/م format
      // with Western digits (0–9); a service without an end time runs its
      // default 120 minutes, as the card counts it.
      final nowUntil = Text(
        toWesternDigits(context.tr('untilTime', {'t': _hm(context, o.end)})),
        key: const Key('happeningNowUntil'),
        style: TextStyle(color: goldInk, fontWeight: FontWeight.w700),
      );
      children.add(Container(
        key: const Key('happeningNowBox'),
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: espressoTintSurface(pal, 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: goldInk.withValues(alpha: 0.45)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (useWideRow)
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [nowPill, nowLine, nowUntil],
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [nowPill, nowLine],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 6),
              child: nowUntil,
            ),
          ],
          // While it runs (18:30–21:30 on a revival night, exactly when
          // visitors open the site) the programme stays: speaker, topic,
          // choir, audience and the PDF button (ADR-045, revival sim B2).
          ProgramDetails(
            o.liturgy.program,
            showVenue: !lineHasVenue,
            parallelText: nowParallelText,
            onEspresso: true,
            westernDigits: true,
          ),
        ]),
      ));
    }
    final n = r.next;
    if (n != null) {
      final dayLabel = switch (n.dayOffset) {
        0 => context.tr('today'),
        1 => context.tr('tomorrow'),
        _ => toWesternDigits(context.inDays(n.dayOffset)),
      };
      // A service after the liturgical day's start (18:00 by default)
      // belongs to the next day: «الليلة • ليلة الخميس» (ADR-039).
      final eve = today.isEveService(n.start, lat: lat, lng: lng);
      final dayPillText = toWesternDigits(
        eve
            ? '${n.dayOffset == 0 ? context.tr('tonight') : dayLabel} • ${context.tr('eveOf', {'d': weekdayLabel(context, CairoTime.at(n.start.year, n.start.month, n.start.day + 1).weekday)})}'
            : '$dayLabel • ${weekdayLabel(context, n.start.weekday)}',
      );
      final iconLineStyle = TextStyle(color: poster.espressoMuted, height: 1.4);
      final infoColumn = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  ?seasonChip,
                  _espressoPill(context, dayPillText),
                  if (n.dayOffset == 0) _NextMassCountdownPill(start: n.start, westernDigits: true),
                ]),
                const SizedBox(height: 10),
                Text(
                  toWesternDigits(context.pick(n.liturgy.nameAr, n.liturgy.nameEn)),
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: poster.espressoInk,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 4),
                TimeRangeText(
                  n.liturgy.start,
                  n.liturgy.end,
                  large: true,
                  arabicIndic: false,
                  color: goldInk,
                ),
                const SizedBox(height: 6),
                IconLine(Icons.place_outlined, toWesternDigits(context.pick(n.liturgy.placeAr, n.liturgy.placeEn)),
                    style: iconLineStyle, iconColor: goldInk),
                IconLine(Icons.people_outline, toWesternDigits(context.pick(n.liturgy.audienceAr, n.liturgy.audienceEn)),
                    style: iconLineStyle, iconColor: goldInk),
              ],
            ),
          ),
          ProgramDetails(
            n.liturgy.program,
            parallelText: parallelText,
            parallelThen: parallelThen,
            onEspresso: true,
            westernDigits: true,
          ),
        ],
      );
      final isWeekly = n.liturgy.date == null;
      final recurUntil = liturgyRecurUntil(n.liturgy, seasons: allSeasons, now: n.start);
      final liturgyTitle = context.pick(n.liturgy.nameAr, n.liturgy.nameEn);
      final placeText = servicePlace(context, opts, n.liturgy);
      final shareTitle = '${context.tr(n.liturgy.type == 'mass' ? 'nextMass' : 'nextPrayer')} — $liturgyTitle';
      final sharePath = _liturgySharePath(n.liturgy);
      final parishName = shareParishName(context, parishSettings ?? contactSettings);
      final shareText = formatScheduleShareText(
        title: shareTitle, day: '$dayLabel • ${weekdayLabel(context, n.start.weekday)}',
        time: _liturgyTimeText(context, n.liturgy.start, n.liturgy.end), location: placeText,
        parishName: parishName,
        path: sharePath, highlightId: n.liturgy.id, english: !context.isAr,
      );
      final calendarData = liturgyCalendarData(
        context, n.liturgy,
        schedule: (startsAt: n.start, endsAt: n.end, recurUntil: recurUntil),
        target: (location: calendarLocation(context, contactSettings, place: placeText), path: _liturgyTargetPath(n.liturgy)),
      );
      final actionItems = <Widget>[
        RemindMeButton(
          eventKey: EventKey.liturgy(n.liturgy.id),
          occurrence: isWeekly ? null : isoDate(CairoTime.calendarDate(n.liturgy.date!)),
          title: {'ar': n.liturgy.nameAr, 'en': n.liturgy.nameEn},
          startsAt: n.start,
          endsAt: n.end,
          recurring: isWeekly,
          recurUntil: recurUntil,
          onEspresso: true,
        ),
        OutlinedButton.icon(
          key: const Key('nextMassWhatsappShare'),
          onPressed: () => openUrl(
            whatsappShareUri(
              title: shareTitle,
              text: shareText,
              parishName: parishName,
              path: sharePath,
              english: !context.isAr,
            ).toString(),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: espressoTintSurface(pal, 0.16),
            foregroundColor: poster.espressoInk,
            side: BorderSide(color: goldInk.withValues(alpha: 0.65), width: 1.2),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13),
          ),
          icon: ExcludeSemantics(
            child: Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(color: whatsappGreen, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: const Icon(
                Icons.chat_rounded,
                size: 14,
                color: Colors.white, // palette-exempt: white icon on darkened WhatsApp brand badge
              ),
            ),
          ),
          label: Text(context.tr('shareWhatsapp')),
        ),
      ];
      // Avoid LayoutBuilder here so NextMassCard works inside HomePage's
      // IntrinsicHeight row on desktop while still laying out side-by-side
      // when wide.
      if (useWideRow) {
        children.add(Row(
          key: const Key('nextMassWideRow'),
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(flex: 3, child: infoColumn),
            const SizedBox(width: 20),
            Expanded(
              flex: 2,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actionItems,
              ),
            ),
          ],
        ));
      } else {
        children.add(Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            infoColumn,
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actionItems,
              ),
            ),
          ],
        ));
      }
      return EventCardLongPress(
        onLongPress: () => showEventCardMenu(
          context,
          title: liturgyTitle,
          calendar: calendarData,
          onShare: () => shareCardText(context, title: shareTitle, text: shareText),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }
}

/// Isolated minute-level countdown pill rendered only when the next service is
/// today (`dayOffset == 0`), keeping [NextMassCard] free of 30s clock rebuilds.
class _NextMassCountdownPill extends ConsumerWidget {
  final DateTime start;
  final bool westernDigits;
  const _NextMassCountdownPill({required this.start, this.westernDigits = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mins = ref.watch(
      nowProvider.select((n) => start.difference(n.value ?? DateTime.now()).inMinutes),
    );
    if (mins < 0) return const SizedBox.shrink();
    final h = mins ~/ 60, m = mins % 60;
    String fmtNum(int v) => westernDigits ? '$v' : localDigits(context, '$v');
    final t = h > 0
        ? '${fmtNum(h)} ${context.tr('hoursShort')} ${fmtNum(m)} ${context.tr('minutesShort')}'
        : '${fmtNum(m)} ${context.tr('minutesShort')}';
    final label = context.tr('startsIn', {'t': t});
    final pal = context.pal;
    final poster = pal.poster;
    final goldInk = espressoGoldInk(pal);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
      decoration: BoxDecoration(
        color: espressoTintSurface(pal),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: goldInk.withValues(alpha: 0.52)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Icon(Icons.timer_outlined, size: 14, color: goldInk)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: poster.espressoInk, fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Conditionally watches [customPagesProvider] and
/// [publicNonEmptyCategoriesProvider] only when [rawLinks] contains a canonical
/// `/page/` or `/section/` target and the corresponding section toggle is
/// enabled. Returns `null` for each set when not needed or while loading
/// (preserving optimistic non-flickering behavior).
({Set<String>? pageSlugs, Set<String>? categorySlugs}) watchCustomLinkSlugs(
  WidgetRef ref,
  FeatureSettings features,
  Iterable<String?> rawLinks,
) {
  final needs = customLinkTargets(rawLinks);
  final pages = needs.pages && features.enabled(Sections.customPages)
      ? ref.watch(customPagesProvider).value
      : null;
  final categories = needs.categories && features.enabled(Sections.customSections)
      ? ref.watch(publicNonEmptyCategoriesProvider).value
      : null;
  return (
    pageSlugs: pages == null ? null : {for (final p in pages) p.slug},
    categorySlugs: categories == null ? null : {for (final c in categories) c.slug},
  );
}

/// Urgent alert banner — renders nothing unless an alert is visible now.
/// Shows the two highest-priority alerts, with a toggle for the rest.
class AlertBanner extends ConsumerStatefulWidget {
  const AlertBanner({super.key});

  @override
  ConsumerState<AlertBanner> createState() => _AlertBannerState();
}

class _AlertBannerState extends ConsumerState<AlertBanner> {
  static const _collapsedCount = 2;
  static const _expandedStorageId = ValueKey<String>('alertBannerExpanded');
  bool _expanded = false;
  bool _restored = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_restored) {
      _restored = true;
      _expanded = PageStorage.maybeOf(context)?.readState(context, identifier: _expandedStorageId) == true;
    }
  }

  void _toggleExpanded() {
    final next = !_expanded;
    PageStorage.maybeOf(context)?.writeState(context, next, identifier: _expandedStorageId);
    setState(() => _expanded = next);
  }

  // In-app routes start with a single '/'; '//host/...' is an external
  // protocol-relative link.
  Widget _learnMore(BuildContext context, String link, String title) {
    final label = context.tr('learnMore');
    final pal = context.pal;
    final fg = pal.dark ? pal.alert : pal.primary;
    return OutlinedButton.icon(
      onPressed: () => isInternalAppLink(link) ? context.go(link) : openUrl(link),
      // The notice box stays light on every theme: a light (dark-theme)
      // primary would vanish on it.
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: pal.alert.withValues(alpha: 0.08),
        side: BorderSide(color: pal.alert.withValues(alpha: 0.45), width: 1.2),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
      iconAlignment: IconAlignment.end,
      icon: const ExcludeSemantics(child: Icon(Icons.arrow_forward_rounded, size: 17)),
      label: Semantics(
        label: actionSemanticLabel(label, title),
        child: ExcludeSemantics(child: Text(label)),
      ),
    );
  }

  bool _hasTopCover(Alert a, FeatureSettings f) =>
      f.showImages && a.image != null && f.imageStyleFor('alerts', a.imageStyle) != ImageStyles.avatar;

  Widget _buildAlertCard(BuildContext context, Alert a, String? resolvedLink, {required bool compact}) {
    final title = localProseDigits(context, context.pick(a.titleAr, a.titleEn));
    final body = localProseDigits(context, context.pick(a.bodyAr, a.bodyEn));
    final pal = context.pal;
    final poster = pal.poster;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Color.alphaBlend(pal.alert.withValues(alpha: pal.dark ? 0.14 : 0.05), poster.parchmentSurface),
        borderRadius: BorderRadius.circular(kPosterRadius),
        border: Border.all(color: poster.goldBorder),
        boxShadow: pal.panelShadow,
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Inner accent stripe clipped cleanly to the rounded container
            // corners instead of BorderDirectional+borderRadius (P1.2).
            Container(width: 5, color: pal.alert),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // Card / banner style: the picture across the top (ADR-023).
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: CardCover(collection: 'alerts', itemStyle: a.imageStyle, image: a.image, label: title),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      if (!compact || a.image != null)
                        CardLead(
                          collection: 'alerts',
                          itemStyle: a.imageStyle,
                          image: a.image,
                          size: 56,
                          label: title,
                          placeholder: Icon(Icons.campaign_rounded, color: pal.alert),
                        ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (compact && a.image == null)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: ExcludeSemantics(
                                      child: Icon(Icons.campaign_rounded, size: 18, color: pal.alert),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: pal.alert)),
                                  ),
                                ],
                              )
                            else
                              Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: pal.alert)),
                            if (body.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(body, style: TextStyle(height: 1.5, color: pal.ink)),
                              ),
                            if (resolvedLink != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Align(
                                  alignment: compact ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                                  child: _learnMore(context, resolvedLink, title),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _singleAlertSlot(
    BuildContext context,
    Alert a,
    String? resolvedLink, {
    required bool wide,
    required bool compact,
  }) {
    final card = _buildAlertCard(context, a, resolvedLink, compact: compact);
    final title = context.pick(a.titleAr, a.titleEn);
    final body = context.pick(a.bodyAr, a.bodyEn);
    final centerShort = wide && resolvedLink == null && title.length + body.length <= 120;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: centerShort
          ? Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: card))
          : card,
    );
  }

  List<Widget> _buildAlertRows(
    BuildContext context,
    List<(Alert alert, String? link)> entries,
    FeatureSettings features, {
    required bool wide,
    required bool compact,
  }) {
    final rows = <Widget>[];
    var i = 0;
    while (i < entries.length) {
      final current = entries[i];
      if (!wide || _hasTopCover(current.$1, features)) {
        rows.add(_singleAlertSlot(context, current.$1, current.$2, wide: false, compact: compact));
        i++;
        continue;
      }
      final hasPair = i + 1 < entries.length && !_hasTopCover(entries[i + 1].$1, features);
      if (hasPair) {
        final next = entries[i + 1];
        rows.add(Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildAlertCard(context, current.$1, current.$2, compact: compact)),
                const SizedBox(width: 16),
                Expanded(child: _buildAlertCard(context, next.$1, next.$2, compact: compact)),
              ],
            ),
          ),
        ));
        i += 2;
      } else {
        rows.add(_singleAlertSlot(context, current.$1, current.$2, wide: true, compact: compact));
        i++;
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final features = ref.watch(featuresProvider);
    if (!features.enabled(Sections.alerts)) return const SizedBox.shrink();
    final visible = ref.watch(visibleAlertsProvider);
    if (visible.isEmpty) return const SizedBox.shrink();
    final displayed = _expanded ? visible : visible.take(_collapsedCount).toList();
    final slugs = watchCustomLinkSlugs(ref, features, [for (final a in displayed) a.link]);
    final hidden = visible.length - _collapsedCount;
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final compact = size.width < 600 || textScale >= 1.5;
    final wide = size.width >= 900 && textScale < 1.4;
    final entries = <(Alert, String?)>[
      for (final a in displayed)
        (
          a,
          resolvePublicLink(
            a.link ?? '',
            features: features,
            pageSlugs: slugs.pageSlugs,
            categorySlugs: slugs.categorySlugs,
          ),
        ),
    ];
    return Column(children: [
      ..._buildAlertRows(context, entries, features, wide: wide, compact: compact),
      if (hidden > 0 || features.routeEnabled('/news'))
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (hidden > 0)
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _toggleExpanded,
                icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                label: Text(_expanded
                    ? context.tr('showFewerAlerts')
                    : context.tr('showAllAlerts', {'n': localDigits(context, '${visible.length}')})),
              ),
            if (features.routeEnabled('/news'))
              TextButton.icon(
                key: const Key('alertBannerNewsLink'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => context.go('/news'),
                icon: const Icon(Icons.campaign_rounded, size: 18),
                label: Text(context.tr('viewNewsArchive')),
              ),
          ],
        ),
    ]);
  }
}

/// Square-ish directory card with icon + description + "Learn more".
class DirectoryCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final int? subtitleMaxLines;
  final VoidCallback onTap;
  const DirectoryCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.subtitleMaxLines,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = context.pal.primary;
    return MergeSemantics(
      child: PosterSurfaceCard(
        variant: PosterSurfaceVariant.parchment,
        padding: EdgeInsets.zero,
        onTap: onTap,
        child: EdgeAccent(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Maroon badge (follows the admin colour preset).
              ExcludeSemantics(
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: context.pal.barGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: context.pal.onBarAccent, size: 24),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: displayStyle(context, size: 21, color: primary, height: 1.35)),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: subtitleMaxLines,
                      overflow: subtitleMaxLines != null ? TextOverflow.ellipsis : null,
                      style: TextStyle(color: context.pal.muted, fontSize: 13.5, height: 1.55),
                    ),
                  ],
                  const SizedBox(height: 6),
                  // Flexible: "Learn more" wraps instead of overflowing at 320 px / 200% text.
                  Row(children: [
                    Flexible(
                      child: Text(context.tr('learnMore'),
                          style: TextStyle(
                              color: context.pal.primary, fontWeight: FontWeight.w700, fontSize: 13)),
                    ),
                    const SizedBox(width: 4),
                    ExcludeSemantics(
                      child: Icon(Icons.arrow_forward_rounded, size: 16, color: context.pal.primary),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Small round action buttons (call / WhatsApp / Facebook...).
class ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool loading;

  /// What screen readers announce instead of the short [label], naming the
  /// target (e.g. "Call — Youth meeting"), so repeated "Call" buttons on a
  /// page can be told apart.
  final String? semanticLabel;
  const ActionChipButton({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
    this.loading = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final fg = color.computeLuminance() > 0.25
        ? context.pal.onPrimary
        : Colors.white; // palette-exempt: white on darkened brand / band fills (≥ 4.5:1 by construction)
    final s = semanticLabel;
    final hasCustomLabel = s != null && s.isNotEmpty;
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: color,
        // Brand fills are dark (white text); a light fill (Holy Week's
        // silver primary) gets the theme's dark text.
        foregroundColor: fg,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13),
      ),
      onPressed: loading ? () {} : onTap,
      icon: ExcludeSemantics(child: loading ? DeferredActionSpinner(color: fg) : Icon(icon, size: 18)),
      label: hasCustomLabel
          ? Semantics(label: s, child: ExcludeSemantics(child: Text(label)))
          : Text(label),
    );
  }
}

/// "Call — Youth meeting": an action label plus the item it acts on.
String actionSemanticLabel(String action, String target) => target.isEmpty ? action : '$action — $target';

/// End instant in Cairo wall time for an event starting at [start], rolling
/// overnight ends (`endMinutes <= startMinutes`) into the next day and
/// defaulting to +60 minutes when [endMinutes] is null.
DateTime calendarEndsAt(DateTime start, {required int startMinutes, int? endMinutes}) {
  var em = endMinutes ?? (startMinutes + 60);
  if (em <= startMinutes) em += 24 * 60;
  final c = CairoTime.fromInstant(start);
  return CairoTime.at(c.year, c.month, c.day, em);
}

/// Sanitizes [raw] into a safe `<name>.ics` filename.
String safeIcsFilename(String raw, {String fallback = 'event'}) {
  final safe = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  return '${safe.isEmpty ? fallback : safe}.ics';
}

/// Formatted event location combining an optional in-church [place] and the
/// church's name and address when [settings] is available.
String calendarLocation(BuildContext context, ChurchSettings? settings, {String place = ''}) {
  final parts = <String>[
    if (place.trim().isNotEmpty) place.trim(),
    if (settings != null) ...[
      context.pick(settings.nameAr, settings.nameEn).trim(),
      context.pick(settings.addressAr, settings.addressEn).trim(),
    ],
  ];
  return parts.where((x) => x.isNotEmpty).join(context.isAr ? '، ' : ', ');
}

/// Share button opening the native share sheet (`navigator.share` / Android
/// `ACTION_SEND`) when supported, falling back cleanly to clipboard copy with
/// SnackBar confirmation (used on detail pages, custom pages, and sections).
class ShareLinkButton extends StatelessWidget {
  final String url;
  final String title;
  const ShareLinkButton({super.key, required this.url, required this.title});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final label = context.tr('shareLink');
    final sLabel = actionSemanticLabel(label, title);
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        backgroundColor: pal.poster.parchmentSurface,
        foregroundColor: pal.poster.parchmentInk,
        side: BorderSide(color: pal.poster.goldBorder, width: 1.2),
        shape: const StadiumBorder(),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13),
      ),
      onPressed: () {
        final cleanTitle = title.trim();
        shareOrCopy(
          context,
          title: cleanTitle,
          shareText: cleanTitle.isEmpty ? url : '$cleanTitle\n$url',
          shareUrl: url,
          copyText: url,
          copiedMessage: context.tr('linkCopied'),
          copyFailedMessage: context.tr('linkCopyFailed', {'u': url}),
        );
      },
      icon: const ExcludeSemantics(child: Icon(Icons.share_rounded, size: 18)),
      label: Semantics(label: sLabel, child: ExcludeSemantics(child: Text(label))),
    );
  }
}

/// "Add to calendar" action chip: triggers deferred `.ics` download on web or
/// opens Google Calendar on native platforms.
class AddToCalendarButton extends StatefulWidget {
  final String uid;
  final String title;
  final DateTime startsAt;
  final DateTime? endsAt;
  final bool recurringWeekly;
  final DateTime? recurUntil;
  final String description;
  final String location;
  final String filename;

  const AddToCalendarButton({
    super.key,
    required this.uid,
    required this.title,
    required this.startsAt,
    this.endsAt,
    this.recurringWeekly = false,
    this.recurUntil,
    this.description = '',
    this.location = '',
    required this.filename,
  });

  @override
  State<AddToCalendarButton> createState() => _AddToCalendarButtonState();
}

class _AddToCalendarButtonState extends State<AddToCalendarButton> {
  final _actionHandle = DeferredActionHandle();
  bool _loading = false;

  @override
  void dispose() {
    _actionHandle.dispose();
    super.dispose();
  }

  void _export() {
    if (_loading) return;
    exportCalendarEventDeferred(
      context: context,
      uid: widget.uid,
      title: widget.title,
      startsAt: widget.startsAt,
      endsAt: widget.endsAt,
      recurringWeekly: widget.recurringWeekly,
      recurUntil: widget.recurUntil,
      description: widget.description,
      location: widget.location,
      filename: widget.filename,
      handle: _actionHandle,
      onLoadingChanged: (loading) {
        if (mounted) setState(() => _loading = loading);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.recurringWeekly && widget.recurUntil != null
        ? context.tr('addToCalendarUntil', {
            'd': formatDayMonth(CairoTime.calendarDate(widget.recurUntil!), arabic: context.isAr),
          })
        : context.tr('addToCalendar');
    return ActionChipButton(
      icon: Icons.event_available_rounded,
      label: label,
      semanticLabel: actionSemanticLabel(label, widget.title),
      color: context.pal.bar,
      loading: _loading,
      onTap: _export,
    );
  }
}

// Darkened brand fills so white button text meets WCAG AA (>= 4.5:1).
// Third-party brand colours, not theme colours (palette-exempt).
const whatsappGreen = Color(0xFF1F7A4C); // palette-exempt: WhatsApp brand (harmonized)
const facebookBlue = Color(0xFF145DBF); // palette-exempt: Facebook brand
const youtubeRed = Color(0xFFD32F2F); // palette-exempt: YouTube brand
const instagramPink = Color(0xFFC13584); // palette-exempt: Instagram brand

/// Detail page of an item card, or null when an admin switched it off
/// (explicit `detailsEnabled: false`; missing = on since PR #14) or the item
/// lacks detail content ([hasContent] false, PR 7.4). The card then has no
/// Details link and no card tap.
String? cardDetailPath(DetailKind kind, String id, ItemDetails details, {bool hasContent = true}) =>
    (hasContent && details.detailsEnabled) ? detailPathFor(kind, id) : null;

/// Makes a card surface open [path] on tap (null = [child] unchanged).
/// Pointer-only: inner buttons still win their own taps, and screen readers
/// use the labelled [DetailsLink] instead of one big nested button.
class DetailTapArea extends StatelessWidget {
  final String? path;
  final VoidCallback? onLongPress;
  final Widget child;
  const DetailTapArea({super.key, required this.path, this.onLongPress, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = path;
    final lp = onLongPress;
    if (p == null && lp == null) return child;
    final primary = context.pal.primary;
    final ink = Material(
      type: MaterialType.transparency,
      child: InkWell(
        excludeFromSemantics: true,
        canRequestFocus: p != null,
        onTap: p == null ? null : () => context.go(p),
        onLongPress: lp,
        onSecondaryTap: lp,
        splashColor: primary.withValues(alpha: 0.12),
        highlightColor: primary.withValues(alpha: 0.06),
        hoverColor: primary.withValues(alpha: 0.04),
        child: child,
      ),
    );
    if (lp == null) return ink;
    return Focus(
      canRequestFocus: p == null,
      onKeyEvent: (node, event) => _handleCardMenuKey(node, event, lp, activateOnPrimaryFocus: p == null),
      child: Semantics(onLongPress: lp, onLongPressHint: context.tr('cardActionsHint'), child: ink),
    );
  }
}

/// "التفاصيل / Details ›" link at the end of a card whose detail page is on.
class DetailsLink extends StatelessWidget {
  final String path;

  /// Item title, announced with the action ("Details — Youth meeting").
  final String title;

  /// Item id (key `detailsLink-<id>` for tests / automation).
  final String id;
  const DetailsLink({super.key, required this.path, required this.title, required this.id});

  @override
  Widget build(BuildContext context) {
    final label = context.tr('details');
    final pal = context.pal;
    final poster = pal.poster;
    final primary = pal.primary;
    void open() => context.go(path);
    return Align(
      key: const Key('detailsLink'),
      alignment: AlignmentDirectional.centerEnd,
      child: Semantics(
        container: true,
        link: true,
        linkUrl: Uri.tryParse(path),
        label: actionSemanticLabel(label, title),
        child: Material(
          color: pal.dark ? primary.withValues(alpha: 0.16) : poster.parchmentSurface,
          shape: StadiumBorder(side: BorderSide(color: poster.goldBorder, width: 1.2)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('detailsLink-$id'),
            onTap: open,
            borderRadius: BorderRadius.circular(999),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: primary)),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.arrow_forward_rounded, size: 17, color: primary),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Optional card image leading a title row: nothing at all (no gap) when the
/// item has no image or images are switched off, so such cards look exactly
/// as before.
class CardImageLead extends ConsumerWidget {
  final MediaImage image;
  final String label;
  final bool enlargeOnTap;
  final double size;
  const CardImageLead(
      {super.key, required this.image, required this.label, this.enlargeOnTap = true, this.size = 56});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featuresProvider.select((f) => f.showImages))) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 12),
      child: ItemImage(
        image: image,
        size: size,
        circle: false,
        label: label,
        enlargeOnTap: enlargeOnTap,
        placeholder: SizedBox.square(dimension: size),
      ),
    );
  }
}

/// Start-edge accent bar (3 px, primary) for listing cards: the UX standard's
/// "accent edge", drawn inside the card's clip so the card keeps its radius.
class EdgeAccent extends StatelessWidget {
  final Widget child;
  final Color? color;
  const EdgeAccent({super.key, required this.child, this.color});

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: color ?? context.pal.primary, width: 3)),
        ),
        child: child,
      );
}
