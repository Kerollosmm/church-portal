import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/content_ready.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/motion_env.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show isolateWesternNumeralsInText;
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart' show isInternalAppLink, resolvePublicLink;
import '../../domain/features.dart' show Sections;
import '../../domain/models.dart' show parseHm;
import '../../domain/reminders.dart';
import '../../domain/season_mode.dart';
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../domain/today.dart';
import '../../state/providers.dart';
import 'a11y.dart' show isMotionPausedFor, motionToggleLabel, toggleUserMotionPaused, userMotionPaused;
import 'cards.dart'
    show CalendarExportData, CompactShareButton, EventCardLongPress, WhatsAppShareAction, actionSemanticLabel, calendarEndsAt, calendarLocation, liturgyCalendarData, safeIcsFilename, shareCardText, shareParishName, showEventCardMenu, watchCustomLinkSlugs;
import 'common.dart';
import 'golden.dart' show heroAmbientLoopAllowed;
import 'poster_system.dart' show FocusRingInkWell, PosterSurfaceCard, PosterSurfaceVariant;
import 'program_details.dart';
import 'remind_me.dart';

/// Top utility bar above the app bar (ADR-044): the Coptic date of the
/// liturgical day (ADR-039) at the start and, while the church is streaming
/// (ADR-040), a compact live badge at the end. Every colour comes from the
/// occasion palette (ADR-043): the title-band roles ([OccasionColors.bar],
/// [OccasionColors.onBar]) and the live roles, so Holy Week turns it charcoal
/// with a crimson badge like the rest of the site.
/// Shown on every page or on Home only (settings/features.copticStrip); the
/// badge follows the live switch (settings/features.live*), hidden by default
/// while the red [LiveStreamBanner] (which already carries «شاهد البث») shows
/// (settings/features.liveBadgeHideOnHome, default on). The badge opens the
/// stream like the banner's button when explicitly enabled.
class TopUtilityBar extends ConsumerWidget {
  final String location;
  const TopUtilityBar({super.key, required this.location});

  static bool shownOn(String mode, String location) =>
      mode == CopticStripModes.all || (mode == CopticStripModes.home && location == '/');

  /// Text in the bar scales up to 200 %; the bar grows with it (including a
  /// two-line allowance on narrow or scaled viewports) so text never clips.
  static const maxTextScale = 2.0;

  static bool _allowTwoLines(BuildContext context, double scale) =>
      MediaQuery.sizeOf(context).width < 600 || scale >= 1.35;

  /// The bar's height for the visitor's text size: 48 px at 100 % (48dp touch
  /// target), growing cleanly up to 200 % with two-line allowance when narrow
  /// or scaled so [AppShell] positions the AppBar and SealTab without overlap.
  static double heightFor(BuildContext context) {
    final scaledFont = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxTextScale).scale(13);
    final scale = scaledFont / 13;
    final lines = _allowTwoLines(context, scale) ? 2 : 1;
    final needed = lines * (scaledFont * 1.3) + 12.0;
    return needed < 48.0 ? 48.0 : needed.ceilToDouble();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featuresReadyProvider)) return const SizedBox.shrink();
    final t = ref.watch(todaySettingsProvider);
    final showDate = shownOn(t.copticStrip, location);
    final liveActive = ref.watch(nowProvider.select((n) => t.liveBadgeOn(n.value ?? DateTime.now(), location)));
    if (!showDate && !liveActive) return const SizedBox.shrink();

    final day = ref.watch(liturgicalDayProvider);
    final label = day.label(arabic: context.isAr);
    final readingsEnabled = ref.watch(featuresProvider.select((f) => f.routeEnabled('/readings')));
    final readingsPath = '/readings/${isoDate(day.date)}';
    final VoidCallback? openReadings = readingsEnabled ? () => context.go(readingsPath) : null;
    final pal = context.pal;
    final clampedScale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxTextScale).scale(13) / 13;
    final allowTwoLines = _allowTwoLines(context, clampedScale);

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxTextScale,
      child: Container(
        key: const Key('copticDateStrip'),
        width: double.infinity,
        height: heightFor(context),
        decoration: BoxDecoration(
          gradient: pal.barGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter),
        ),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: pal.barEdge ?? pal.ornamentLine)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The date takes the free width; the badge keeps its own (≤ 150 px).
                Expanded(
                  child: showDate
                      ? Semantics(
                          container: true,
                          button: readingsEnabled,
                          link: readingsEnabled,
                          linkUrl: readingsEnabled ? Uri.parse(readingsPath) : null,
                          onTap: openReadings,
                          label: readingsEnabled
                              ? '${context.tr('copticDate')}: $label — ${context.tr('readReadings')}'
                              : '${context.tr('copticDate')}: $label',
                          excludeSemantics: true,
                          child: Material(
                            type: MaterialType.transparency,
                            child: FocusRingInkWell(
                              inkWellKey: readingsEnabled ? const Key('copticDateLink') : null,
                              canRequestFocus: readingsEnabled,
                              onTap: openReadings,
                              borderRadius: BorderRadius.circular(8),
                              focusBorderColor: pal.onBarAccent,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                child: Center(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.event_note_rounded, size: 14, color: pal.onBarAccent),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          label,
                                          key: const Key('copticDateLabel'),
                                          maxLines: allowTwoLines ? 2 : 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 13,
                                            height: 1.25,
                                            fontWeight: FontWeight.w600,
                                            color: pal.onBar,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (liveActive) ...[
                  const SizedBox(width: 8),
                  _LiveBadge(settings: t),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compatibility alias so existing code and tests referring to CopticDateStrip continue working.
typedef CopticDateStrip = TopUtilityBar;

/// The live badge in [TopUtilityBar]: the admin's live label (or «مباشر»),
/// ≤ 150 px with an ellipsis, in the theme's live colours.
class _LiveBadge extends StatelessWidget {
  final TodaySettings settings;
  const _LiveBadge({required this.settings});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final custom = settings.liveLabelFor(arabic: context.isAr);
    final fullLabel = custom.isEmpty ? context.tr('liveBadge') : custom;
    final label = (narrow || custom.isEmpty) ? context.tr('liveBadge') : custom;
    final red = context.pal.live, onRed = context.pal.onLive;
    void open() => openUrl(settings.liveUrl);
    return Semantics(
      container: true,
      button: true,
      label: '$fullLabel — ${context.tr('watchLive')}',
      child: Material(
        color: Colors.transparent,
        child: FocusRingInkWell(
          inkWellKey: const Key('topBarLiveBadge'),
          onTap: open,
          borderRadius: BorderRadius.circular(999),
          focusBorderColor: context.pal.onBarAccent,
          child: ExcludeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Center(
                widthFactor: 1.0,
                child: Container(
                  constraints: BoxConstraints(minWidth: 48, minHeight: 24, maxWidth: narrow ? 150 : 220),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: red,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: onRed.withValues(alpha: 0.4), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const _PulseDot(size: 7, maxDuration: Duration(seconds: 4)),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: onRed, fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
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

/// Whether [_PulseDot] is environmentally eligible to animate (desktop/tablet
/// width >= 600 px, non-mobile OS, and not under Save-Data).
bool _pulseDotAllowed(BuildContext context) =>
    !MotionEnv.saveData &&
    heroAmbientLoopAllowed(
      platform: Theme.of(context).platform,
      width: MediaQuery.sizeOf(context).width,
    );

/// «بث مباشر الآن من الكنيسة» (ADR-040): shown at the top of Home (`'/'`)
/// while the admin's live switch is on (and before its optional switch-off
/// time); one tap opens the stream. Non-Home routes show only the compact
/// [TopUtilityBar] live badge.
class LiveStreamBanner extends ConsumerWidget {
  final String location;
  final bool? showMotionToggle;
  const LiveStreamBanner({
    super.key,
    this.location = '/',
    this.showMotionToggle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(todaySettingsProvider);
    final liveActive = ref.watch(nowProvider.select((n) => t.liveBannerOn(n.value ?? DateTime.now(), location)));
    if (!liveActive) return const SizedBox.shrink();
    final custom = t.liveLabelFor(arabic: context.isAr);
    final label = custom.isEmpty ? context.tr('liveNow') : custom;
    // The theme's live colours (red; deep crimson on Holy Week — ADR-043).
    final red = context.pal.live, onRed = context.pal.onLive;
    final showToggle = _pulseDotAllowed(context) && (showMotionToggle ?? true);
    return Material(
      color: red,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: _LiveBannerLink(
              label: label,
              url: t.liveUrl,
              hasTrailingToggle: showToggle,
            ),
          ),
          if (showToggle) _LiveStreamMotionToggle(foreground: onRed),
        ],
      ),
    );
  }
}

class _LiveBannerLink extends StatelessWidget {
  final String label;
  final String url;
  final bool hasTrailingToggle;
  const _LiveBannerLink({
    required this.label,
    required this.url,
    required this.hasTrailingToggle,
  });

  @override
  Widget build(BuildContext context) {
    final red = context.pal.live, onRed = context.pal.onLive;
    return Semantics(
      container: true,
      button: true,
      label: '$label — ${context.tr('watchLive')}',
      child: FocusRingInkWell(
        inkWellKey: const Key('liveStreamBanner'),
        onTap: () => openUrl(url),
        focusBorderColor: onRed,
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: hasTrailingToggle
                  ? const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8)
                  : const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const _PulseDot(),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: onRed, fontWeight: FontWeight.w800, fontSize: 14.5)),
                      ),
                    ]),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: onRed, borderRadius: BorderRadius.circular(999)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.play_arrow_rounded, size: 18, color: red),
                        Flexible(
                          child: Text(context.tr('watchLive'),
                              style: TextStyle(color: red, fontWeight: FontWeight.w800, fontSize: 13)),
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 48x48dp keyboard-focusable pause/play toggle inside [LiveStreamBanner]
/// wired to [userMotionPaused] (WCAG 2.2 SC 2.2.2 Pause, Stop, Hide).
class _LiveStreamMotionToggle extends StatelessWidget {
  final Color foreground;
  const _LiveStreamMotionToggle({required this.foreground});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: userMotionPaused,
      builder: (context, userPaused, _) {
        final paused = isMotionPausedFor(context, userPaused);
        final label = motionToggleLabel(context, paused: paused);
        return IconButton(
          key: const Key('liveStreamMotionToggle'),
          tooltip: label,
          onPressed: toggleUserMotionPaused,
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            foregroundColor: foreground,
          ),
          icon: Icon(
            paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            size: 22,
            semanticLabel: label,
          ),
        );
      },
    );
  }
}

/// The pulsing "on air" dot (auto-paused under reduced motion while allowing
/// manual toggle via [userMotionPaused], and optionally bounded by
/// [maxDuration] for compact badges without a dedicated pause control).
class _PulseDot extends StatefulWidget {
  final double size;
  final Duration? maxDuration;
  const _PulseDot({this.size = 12, this.maxDuration});

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  final _waiter = ContentReadyWaiter();
  Timer? _boundTimer;
  bool _boundCompleted = false;

  void _onBoundElapsed() {
    _boundTimer = null;
    _boundCompleted = true;
    if (!mounted) return;
    if (_c.isAnimating) _c.stop();
    _c.value = 1;
  }

  void _sync() {
    if (!mounted) return;
    final envBlocked = MotionEnv.isTest || !_pulseDotAllowed(context);
    final paused = isMotionPausedFor(context, userMotionPaused.value);
    final suppressed = envBlocked || paused || _boundCompleted;
    final waitForIdle = ContentReady.isWeb && !ContentReady.idle;
    if (suppressed || waitForIdle) {
      _boundTimer?.cancel();
      _boundTimer = null;
      if (_c.isAnimating) _c.stop();
      _c.value = 1;
      if (!suppressed && waitForIdle) {
        _waiter.waitOnce(
          () => ContentReady.whenIdlePriority(IdlePriority.ambient),
          isMounted: () => mounted,
          onReady: _sync,
        );
      }
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
      if (widget.maxDuration != null) {
        _boundTimer ??= Timer(widget.maxDuration!, _onBoundElapsed);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    userMotionPaused.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _PulseDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.maxDuration != widget.maxDuration) {
      _boundTimer?.cancel();
      _boundTimer = null;
      _boundCompleted = false;
      _sync();
    }
  }

  @override
  void dispose() {
    _boundTimer?.cancel();
    _boundTimer = null;
    userMotionPaused.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: FadeTransition(
          opacity: Tween<double>(begin: 0.35, end: 1).animate(_c),
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(color: context.pal.onLive, shape: BoxShape.circle),
          ),
        ),
      );
}

/// The top event of the day on Home (ADR-040): the admin's church event,
/// else today's / tonight's programme service of an active season (speaker,
/// topic, choir and its PDF button; ADR-045), else the day's feast /
/// commemoration (Katameros, else the computed list).
class TopEventCard extends ConsumerWidget {
  const TopEventCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(topEventProvider);
    if (e == null) return const SizedBox.shrink();
    final title = context.pick(e.titleAr, e.titleEn).trim();
    if (title.isEmpty) return const SizedBox.shrink();
    final primary = context.pal.primary;
    final kicker = switch (e.kind) {
      TopEventKind.church => context.tr('todayEvent'),
      TopEventKind.service => context.tr(e.tonight ? 'tonightProgramme' : 'todayProgramme'),
      TopEventKind.feast => context.tr('todayFeast'),
      TopEventKind.commemoration => context.tr('todayCommemoration'),
    };
    final features = ref.watch(featuresProvider);
    final readingsEnabled = features.routeEnabled('/readings');
    final readingsIso = isoDate(ref.watch(liturgicalDayProvider.select((d) => d.date)));
    final contactSettings = features.enabled(Sections.contactInfo) ? ref.watch(settingsProvider).value : null;
    final ev = e.event;
    final lines = context.isAr || e.linesEn.isEmpty ? e.linesAr : e.linesEn;
    final slugs = watchCustomLinkSlugs(ref, features, [ev?.link]);
    final link = resolvePublicLink(
          ev?.link ?? '',
          features: features,
          pageSlugs: slugs.pageSlugs,
          categorySlugs: slugs.categorySlugs,
        ) ??
        '';
    final internal = link.isNotEmpty && isInternalAppLink(link);
    final topSharePath = e.service != null
        ? (e.service!.liturgy.seasonKey != null ? '/mass-schedule?season=1' : '/mass-schedule?season=0')
        : (ev != null && link.isNotEmpty && internal ? link : (ev == null && readingsEnabled ? '/readings/$readingsIso' : '/'));
    String topEventShareText() {
      String rng(String s, String end) => context.isAr ? formatRangeArabic(s, end) : formatRangeLatin(s, end);
      final parishName = shareParishName(context, ref.read(settingsProvider).value);
      final svc = e.service;
      return svc != null
          ? formatScheduleShareText(
              title: title,
              day: weekdayLabel(context, svc.start.weekday),
              time: rng(svc.liturgy.start, svc.liturgy.end),
              location: servicePlace(context, features.programOptions, svc.liturgy),
              parishName: parishName,
              path: topSharePath,
              highlightId: svc.liturgy.id,
              english: !context.isAr,
            )
          : formatEventShareText(
              title: title,
              date: formatDate(
                ev != null ? ev.reminderDay(ref.read(nowProvider).value ?? DateTime.now()) : ref.read(liturgicalDayProvider).date,
                arabic: context.isAr,
              ),
              time: ev != null ? rng(ev.start, ev.end) : '',
              location: calendarLocation(context, contactSettings),
              parishName: parishName,
              path: topSharePath,
              english: !context.isAr,
            );
    }
    void shareTopEvent() => shareCardText(context, title: title, text: topEventShareText());

    Widget actionWrap(List<Widget> actions, {double spacing = 8}) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: spacing, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
        );
    String formatBidiProse(String raw) =>
        isolateWesternNumeralsInText(localProseDigits(context, raw), isRtl: context.isAr);
    final displayTitle = formatBidiProse(title);
    final children = <Widget>[
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kicker, style: TextStyle(color: context.pal.goldText, fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 4),
            Text(displayTitle, key: const Key('topEventTitle'), style: displayStyle(context, size: 22, color: primary, height: 1.4)),
          ]),
        ),
        Row(mainAxisSize: MainAxisSize.min, children: [
          WhatsAppShareAction.icon(
            key: const Key('topEventWhatsappShare'),
            title: title,
            path: topSharePath,
            textBuilder: topEventShareText,
          ),
          CompactShareButton(key: const Key('topEventShareButton'), title: title, onTap: shareTopEvent),
        ]),
      ]),
    ];
    CalendarExportData? calendarData;
    if (ev != null) {
      final speaker = context.pick(ev.speakerAr, ev.speakerEn).trim();
      final topic = context.pick(ev.topicAr, ev.topicEn).trim();
      final note = context.pick(ev.noteAr, ev.noteEn).trim();
      if (ev.start.isNotEmpty) {
        children.add(Padding(padding: const EdgeInsets.only(top: 6), child: TimeRangeText(ev.start, ev.end)));
      }
      if (speaker.isNotEmpty) {
        children.add(IconLine(Icons.record_voice_over_outlined, '${context.tr('speakerLabel')}: ${formatBidiProse(speaker)}'));
      }
      if (topic.isNotEmpty) children.add(IconLine(Icons.menu_book_outlined, '${context.tr('topicLabel')}: ${formatBidiProse(topic)}'));
      if (note.isNotEmpty) {
        children.add(Padding(padding: const EdgeInsets.only(top: 4), child: Text(formatBidiProse(note), style: const TextStyle(height: 1.6))));
      }
      // The event's programme / PDF with its own labelled button (ADR-045).
      if (ev.attachmentUrl.isNotEmpty) {
        final label = context.pick(ev.attachmentLabelAr, ev.attachmentLabelEn).trim();
        children.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: OutlinedButton.icon(
            key: const Key('topEventPdf'),
            onPressed: () => openUrl(ev.attachmentUrl),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: Text(label.isNotEmpty ? label : context.tr('programPdf')),
          ),
        ));
      }
      if (link.isNotEmpty) {
        final learnMore = context.tr('learnMore');
        children.add(Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => internal ? context.go(link) : openUrl(link),
            child: Semantics(
              label: actionSemanticLabel(learnMore, title),
              child: ExcludeSemantics(child: Text(learnMore)),
            ),
          ),
        ));
      }
      if (ev.start.isNotEmpty) {
        final m = parseHm(ev.start) ?? 0;
        // The occurrence the card shows: an overnight one that started
        // yesterday (then already past: no button), today, or tomorrow.
        final day = ref.watch(nowProvider.select((n) => ev.reminderDay(n.value ?? DateTime.now())));
        final startsAt = CairoTime.at(day.year, day.month, day.day, m);
        final endsAt = calendarEndsAt(startsAt, startMinutes: m, endMinutes: parseHm(ev.end));
        calendarData = CalendarExportData(
          uid: 'event-${ev.id}-${isoDate(day)}@maximos-domadios', title: title, startsAt: startsAt, endsAt: endsAt,
          description: canonicalShareUrl(path: link.isNotEmpty && internal ? link : '/', english: !context.isAr),
          location: calendarLocation(context, contactSettings), filename: safeIcsFilename('event_${ev.id}', fallback: 'event'),
        );
        children.add(actionWrap([
          RemindMeButton(
            eventKey: EventKey.dayEvent(ev.id),
            // A multi-day event: one reminder per day.
            occurrence: isoDate(day),
            title: {'ar': ev.titleAr.isNotEmpty ? ev.titleAr : e.titleAr, 'en': ev.titleEn.isNotEmpty ? ev.titleEn : e.titleEn},
            startsAt: startsAt,
            endsAt: parseHm(ev.end) == null ? null : endsAt,
            recurring: false,
            location: calendarData.location,
            description: calendarData.description,
          ),
        ]));
      }
    } else if (e.service case final o?) {
      // Today's / tonight's programme service (ADR-045): its time, then the
      // programme (speaker, topic, choir, venue, audience, PDF button).
      final isWeekly = o.liturgy.date == null;
      final recurUntil = liturgyRecurUntil(o.liturgy, seasons: ref.watch(seasonsProvider).value ?? const [], now: o.start);
      final servicePath = o.liturgy.seasonKey != null
          ? '/mass-schedule?season=1&highlight=${Uri.encodeQueryComponent(o.liturgy.id)}'
          : '/mass-schedule?season=0&highlight=${Uri.encodeQueryComponent(o.liturgy.id)}';
      calendarData = liturgyCalendarData(
        context, o.liturgy,
        schedule: (startsAt: o.start, endsAt: o.end, recurUntil: recurUntil),
        target: (location: calendarLocation(context, contactSettings, place: servicePlace(context, features.programOptions, o.liturgy)), path: servicePath),
      );
      children.add(Padding(padding: const EdgeInsets.only(top: 6), child: TimeRangeText(o.liturgy.start, o.liturgy.end)));
      children.add(KeyedSubtree(key: const Key('topEventProgramme'), child: ProgramDetails(o.liturgy.program)));
      children.add(actionWrap([
        RemindMeButton(
          eventKey: EventKey.liturgy(o.liturgy.id),
          // Same identity as the next-service card: dated services by
          // their date, weekly ones without (one reminder for the service).
          occurrence: isWeekly ? null : isoDate(CairoTime.calendarDate(o.liturgy.date!)),
          title: {'ar': o.liturgy.nameAr, 'en': o.liturgy.nameEn},
          startsAt: o.start,
          endsAt: o.end,
          recurring: isWeekly,
          recurUntil: recurUntil,
          location: calendarData.location,
          description: calendarData.description,
        ),
      ]));
    } else {
      for (final l in lines.where((l) => l.trim().isNotEmpty && l.trim() != title)) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('• ${formatBidiProse(l)}', style: TextStyle(color: context.pal.ink, height: 1.5)),
        ));
      }
      if (readingsEnabled) {
        final readingBtnStyle = TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
          foregroundColor: primary,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
        );
        children.add(actionWrap([
          if (e.kind == TopEventKind.commemoration)
            TextButton.icon(
              key: const Key('readSynaxariumButton'),
              onPressed: () => context.go('/readings/$readingsIso?tab=synaxarium'),
              style: readingBtnStyle,
              icon: const Icon(Icons.auto_stories_rounded, size: 16),
              label: Text(context.tr('readSynaxarium')),
            ),
          TextButton.icon(
            key: const Key('readKatamerosButton'),
            onPressed: () => context.go('/readings/$readingsIso'),
            style: readingBtnStyle,
            icon: const Icon(Icons.menu_book_rounded, size: 16),
            label: Text(context.tr('readReadings')),
          ),
        ], spacing: 12));
      }
    }
    final card = PosterSurfaceCard(
      key: const Key('topEventCard'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(
          child: Icon(
              switch (e.kind) {
                TopEventKind.church => Icons.campaign_rounded,
                TopEventKind.service => Icons.event_note_rounded,
                _ => Icons.auto_awesome_rounded,
              },
              color: primary),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)),
      ]),
    );
    return EventCardLongPress(
      onLongPress: () => showEventCardMenu(context, title: title, calendar: calendarData, onShare: shareTopEvent),
      child: card,
    );
  }
}
