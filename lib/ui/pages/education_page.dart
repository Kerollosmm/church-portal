import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/education_filter.dart';
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/reminders.dart';
import '../../domain/schedule.dart' show ValidityWindow, isHolyWeekDate, isMeetingsPausedAt, nextValidWeeklyStart;
import '../../domain/season_preset.dart' show PresetOption, SeasonPreset;
import '../../domain/share.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';
import '../widgets/poster_system.dart' show PosterFilterPill, PosterSurfaceCard, PosterSurfaceVariant;
import '../widgets/remind_me.dart';

export '../../domain/education_filter.dart' show meetingGroupOf, stageLabels, stageOrder;

IconData _groupIcon(String key) => switch (key) {
      'sundaySchool' => Icons.child_care_rounded,
      'youthGraduates' => Icons.school_rounded,
      'specialMeetings' => Icons.diversity_3_rounded,
      _ => Icons.event_note,
    };

String _filterLabel(BuildContext context, String key) {
  if (key == EducationFilterKeys.today) return context.tr('today');
  for (final group in educationStageGroups) {
    if (group.key == key) return context.pick(group.labelAr, group.labelEn);
  }
  return context.tr('otherStages');
}

SeasonPreset? _hideMeetingsPreset(FeatureSettings f) =>
    f.seasonPreset?.has(PresetOption.hideMeetings) == true ? f.seasonPreset : null;

class EducationPage extends ConsumerStatefulWidget {
  final String? initialFilter;
  final String? highlightId;
  const EducationPage({super.key, this.initialFilter, this.highlightId});

  @override
  ConsumerState<EducationPage> createState() => _EducationPageState();
}

class _EducationPageState extends ConsumerState<EducationPage> {
  String _filter = EducationFilterKeys.all;

  static String _parseFilter(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? EducationFilterKeys.all : trimmed;
  }

  @override
  void initState() {
    super.initState();
    _filter = _parseFilter(widget.initialFilter);
  }

  @override
  void didUpdateWidget(covariant EducationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialFilter != widget.initialFilter) {
      _filter = _parseFilter(widget.initialFilter);
    }
  }

  void _selectFilter(String key) {
    if (_filter == key) return;
    setState(() => _filter = key);
    replaceRouteQueryParams(context, {
      'filter': key == EducationFilterKeys.all ? null : key,
      'highlight': null,
    });
  }

  Widget _buildFilterChip(BuildContext context, String key, String label, String activeFilter) {
    final isSelected = activeFilter == key;
    return PosterFilterPill(
      key: Key('educationFilter-$key'),
      label: label,
      selected: isSelected,
      onTap: () => _selectFilter(key),
    );
  }

  Widget _buildFilterBar(BuildContext context, EducationFilterResult result) => Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            _buildFilterChip(context, EducationFilterKeys.all, context.tr('allCategories'), result.activeFilter),
            for (final key in result.availableFilters)
              _buildFilterChip(context, key, _filterLabel(context, key), result.activeFilter),
          ],
        ),
      );

  Widget _buildTimelineRow(List<Meeting> meetings, int i, int? todayWeekday) => HighlightTarget(
        highlighted: widget.highlightId != null && widget.highlightId == meetings[i].id,
        child: _TimelineItem(
          meeting: meetings[i],
          isLast: i == meetings.length - 1,
          todayWeekday: todayWeekday,
        ),
      );

  List<Widget> _buildSectionSlivers(
    BuildContext context,
    EducationSection section, {
    required int? todayWeekday,
    required double maxWidth,
    required bool eager,
  }) {
    final title = section.isOther ? context.tr('otherStages') : context.pick(section.labelAr, section.labelEn);
    final meetings = section.meetings;
    final Widget body;
    if (maxWidth >= 600) {
      body = SliverResponsiveGrid(
        key: Key('educationGrid-${section.key}'),
        maxWidth: maxWidth,
        minItemWidth: 300,
        maxColumns: 3,
        equalRowHeights: true,
        eager: eager,
        itemCount: meetings.length,
        itemBuilder: (context, i) => HighlightTarget(
          highlighted: widget.highlightId != null && widget.highlightId == meetings[i].id,
          child: _MeetingCard(meeting: meetings[i], todayWeekday: todayWeekday),
        ),
      );
    } else if (eager) {
      body = SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (var i = 0; i < meetings.length; i++) _buildTimelineRow(meetings, i, todayWeekday)],
        ),
      );
    } else {
      body = SliverList.builder(
        itemCount: meetings.length,
        itemBuilder: (_, i) => _buildTimelineRow(meetings, i, todayWeekday),
      );
    }
    return [
      SliverToBoxAdapter(
        child: SectionTitle(title, key: Key('educationHeader-${section.key}'), icon: _groupIcon(section.key)),
      ),
      body,
    ];
  }

  Widget _buildPausedNotice(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final text = context.pick(
      'الاجتماعات ومدارس الأحد متوقفة مؤقتًا خلال أسبوع الآلام، وتُستأنف بمشيئة الله في الأسبوع التالي.',
      'Sunday school & meetings are paused during Holy Week and will resume the following week.',
    );
    return PosterSurfaceCard(
      key: const Key('educationMeetingsPausedNotice'),
      variant: PosterSurfaceVariant.parchment,
      margin: const EdgeInsets.only(bottom: Space.m),
      padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.m),
      elevated: false,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(
          child: Icon(
            Icons.info_outline_rounded,
            color: pal.dark ? poster.gold : pal.primary,
            size: 20,
          ),
        ),
        const SizedBox(width: Space.s + 2),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: poster.parchmentInk, height: 1.55, fontWeight: FontWeight.w600),
          ),
        ),
      ]),
    );
  }

  List<Meeting>? _lastMeetings;
  DateTime? _lastCairoDate;
  String? _lastFilterKey;
  int? _lastTodayWeekday;
  bool _lastHasCurrentMeetings = false;
  EducationFilterResult? _lastFilterResult;

  ({bool hasCurrent, EducationFilterResult result}) _memoizedEducation(
    List<Meeting> list,
    DateTime cairoDate,
    DateTime cairoNow,
    int? todayWeekday,
  ) {
    if (!identical(list, _lastMeetings) ||
        _lastCairoDate != cairoDate ||
        _lastFilterKey != _filter ||
        _lastTodayWeekday != todayWeekday) {
      final current = list.where((m) => isMeetingCurrent(m, cairoNow)).toList();
      _lastMeetings = list;
      _lastCairoDate = cairoDate;
      _lastFilterKey = _filter;
      _lastTodayWeekday = todayWeekday;
      _lastHasCurrentMeetings = current.isNotEmpty;
      _lastFilterResult = filterEducationMeetings(
        current,
        todayWeekday: todayWeekday,
        selectedFilter: _filter,
      );
    }
    return (hasCurrent: _lastHasCurrentMeetings, result: _lastFilterResult!);
  }

  @override
  Widget build(BuildContext context) {
    final cairoDate = ref.watch(cairoDateProvider);
    final cairoNow = CairoTime.fromInstant(cairoDate);
    final meetingsAsync = ref.watch(meetingsProvider);
    final meetings = meetingsAsync.value;
    final holyWeek = isHolyWeekDate(cairoNow);
    // FR-E-03: meetings held today (Cairo calendar) get a "Today" badge, except during Holy Week when meetings pause.
    final int? todayWeekday = holyWeek ? null : cairoNow.weekday;
    final eager = (widget.highlightId ?? '').isNotEmpty;
    final computed = meetings != null ? _memoizedEducation(meetings, cairoDate, cairoNow, todayWeekday) : null;
    final linked = computed != null && !computed.hasCurrent
        ? linkedBuiltInState(ref, BuiltInSections.meetings)
        : (waiting: false, hasPages: false);
    return PageBody(
      eager: eager,
      header: CustomizablePageHeader(
        pageKey: CustomizablePages.education,
        title: context.tr('education'),
        subtitle: context.tr('dir_edu'),
        icon: Icons.school_rounded,
        lastUpdated: meetings == null ? null : latestUpdatedAt([for (final m in meetings) m.updatedAt]),
      ),
      sliverBuilder: (context, maxWidth) => [
        sliverBox(const PageIntro(pageKey: CustomizablePages.education), revealKey: 'education-intro'),
        if (holyWeek) SliverToBoxAdapter(child: _buildPausedNotice(context)),
        ...asyncSlivers<List<Meeting>>(
          value: meetingsAsync,
          linked: linked,
          onRetry: () => ref.invalidate(meetingsProvider),
          isEmpty: (_) => !(computed?.hasCurrent ?? false),
          loading: const SkeletonList(count: 6),
          data: (_) {
            final result = computed!.result;
            return [
              if (result.showFilterBar) SliverToBoxAdapter(child: _buildFilterBar(context, result)),
              for (final section in result.sections)
                ..._buildSectionSlivers(
                  context,
                  section,
                  todayWeekday: todayWeekday,
                  maxWidth: maxWidth,
                  eager: eager,
                ),
            ];
          },
        ),
      ],
    );
  }
}

class _TimelineItem extends StatelessWidget {
  final Meeting meeting;
  final bool isLast;

  /// ISO weekday (1-7) of "today" in Cairo, or null when meetings are paused (Holy Week).
  final int? todayWeekday;
  const _TimelineItem({required this.meeting, required this.isLast, required this.todayWeekday});

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ExcludeSemantics(
            child: SizedBox(
              width: 28,
              child: Column(children: [
                const SizedBox(height: 18),
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: context.pal.ornament,
                    shape: BoxShape.circle,
                    border: Border.all(color: context.pal.primary, width: 2),
                  ),
                ),
                if (!isLast) Expanded(child: Container(width: 2, color: context.pal.ornament.withValues(alpha: 0.5))),
              ]),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _MeetingCard(meeting: meeting, todayWeekday: todayWeekday),
            ),
          ),
        ]),
      );
}

class _MeetingCard extends ConsumerWidget {
  final Meeting meeting;

  /// ISO weekday (1-7) of "today" in Cairo, or null when meetings are paused (Holy Week).
  final int? todayWeekday;
  const _MeetingCard({required this.meeting, required this.todayWeekday});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = meeting;
    final label = stageLabels[m.stage];
    final name = context.pick(m.nameAr, m.nameEn);
    final detail = cardDetailPath(DetailKind.meeting, m.id, m.details, hasContent: itemHasDetailOnlyContent(m));
    // The meeting's own Facebook / WhatsApp links are "socials" (ADR-020).
    final socials = ref.watch(featuresProvider.select((f) => itemSocialsShown(m.details, f)));
    final startMin = parseHm(m.start);
    final hasWeeklySchedule = m.weekday != null && m.weekday! >= 1 && m.weekday! <= 7 && startMin != null;
    final remindsEnabled = ref.watch(pushSettingsProvider.select((p) => p.remindsFor(EventKey.meeting(m.id))));
    final pausePreset = ref.watch(featuresProvider.select(_hideMeetingsPreset));
    final nextStart = !hasWeeklySchedule
        ? null
        : ref.watch(nowProvider.select((n) {
            final now = n.value ?? DateTime.now();
            final next = nextValidWeeklyStart(
              [m.weekday!],
              startMin,
              now,
              window: ValidityWindow(validFrom: m.validFrom, validUntil: m.validUntil),
              isAllowed: (t) => !isMeetingsPausedAt(t, preset: pausePreset),
            );
            return next != null && !next.isBefore(now) ? next : null;
          }));
    final showRemind = remindsEnabled && nextStart != null;
    final showCalendar = nextStart != null;
    final contactInfoOn = showCalendar && ref.watch(sectionEnabled(Sections.contactInfo));
    final settings = contactInfoOn ? ref.watch(settingsProvider).value : null;
    final calendarData = !showCalendar ? null : CalendarExportData(
      uid: 'meeting-${m.id}@maximos-domadios', title: name, startsAt: nextStart,
      endsAt: calendarEndsAt(nextStart, startMinutes: startMin!, endMinutes: parseHm(m.end)), recurringWeekly: true, recurUntil: m.validUntil,
      description: detail != null ? absoluteDetailUrl(kCanonicalOrigin, DetailKind.meeting, m.id, english: !context.isAr) : shareableUrlForPath('/church-education', english: !context.isAr),
      location: calendarLocation(context, settings, place: context.pick(m.hallAr, m.hallEn)), filename: safeIcsFilename('meeting_${m.id}', fallback: 'meeting'),
    );
    void shareMeeting() => shareCardText(
      context, title: name,
      text: formatScheduleShareText(
        title: name, day: weekdayLabel(context, m.weekday), time: context.isAr ? formatRangeArabic(m.start, m.end) : formatRangeLatin(m.start, m.end),
        location: context.pick(m.hallAr, m.hallEn),
        parishName: shareParishName(context, ref.read(settingsProvider).value),
        path: detail ?? '/church-education', highlightId: detail == null ? m.id : null, english: !context.isAr,
      ),
    );
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: DetailTapArea(
        path: detail,
        onLongPress: () => showEventCardMenu(context, title: name, calendar: calendarData, onShare: shareMeeting),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardCover(
              collection: 'meetings', itemStyle: m.imageStyle, image: m.image, label: name, enlargeOnTap: detail == null),
          Padding(
            padding: const EdgeInsets.all(Space.card),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Wrap (not Row + Spacer): long stage names and the badges move
              // to the next line on narrow screens instead of overflowing.
              Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (label != null) Pill(context.pick(label[0], label[1]), color: context.pal.primary),
                if (todayWeekday != null && m.weekday == todayWeekday) Pill(context.tr('today'), icon: Icons.today_rounded),
              ]),
              const SizedBox(height: Space.s),
              Row(children: [
                CardLead(
                    collection: 'meetings', itemStyle: m.imageStyle, image: m.image, label: name, enlargeOnTap: detail == null),
                Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              ]),
              if (m.weekday != null || m.start.isNotEmpty) const SizedBox(height: Space.s),
              if (m.weekday != null)
                Text(weekdayLabel(context, m.weekday),
                    style: TextStyle(color: context.pal.goldText, fontWeight: FontWeight.w800)),
              TimeRangeText(m.start, m.end),
              const SizedBox(height: Space.xs),
              IconLine(Icons.meeting_room_outlined, context.pick(m.hallAr, m.hallEn)),
              IconLine(Icons.info_outline, m.notes),
              // Speaker, topic, venue, audience, PDF link (ADR-041); the
              // venue pill only when no free-text hall is shown.
              ProgramDetails(m.program, showVenue: m.hallAr.isEmpty && m.hallEn.isEmpty),
              if (socials && (m.facebookUrl.isNotEmpty || m.whatsappUrl.isNotEmpty)) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (m.facebookUrl.isNotEmpty)
                    ActionChipButton(
                        icon: Icons.facebook,
                        label: context.tr('facebook'),
                        semanticLabel: actionSemanticLabel(context.tr('facebook'), name),
                        color: facebookBlue,
                        onTap: () => openUrl(m.facebookUrl)),
                  if (m.whatsappUrl.isNotEmpty)
                    ActionChipButton(
                        icon: Icons.chat_rounded,
                        label: context.tr('whatsapp'),
                        semanticLabel: actionSemanticLabel(context.tr('whatsapp'), name),
                        color: whatsappGreen,
                        onTap: () => openUrl(m.whatsappUrl)),
                ]),
              ],
              if (showRemind)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: RemindMeButton(
                    eventKey: EventKey.meeting(m.id),
                    title: {'ar': m.nameAr, 'en': m.nameEn},
                    startsAt: nextStart,
                    endsAt: calendarEndsAt(nextStart, startMinutes: startMin!, endMinutes: parseHm(m.end)),
                    recurring: true,
                    recurUntil: m.validUntil,
                    location: calendarData?.location ?? '',
                    description: calendarData?.description ?? '',
                  ),
                ),
              if (detail != null) DetailsLink(path: detail, title: name, id: m.id),
            ]),
          ),
        ]),
      ),
    );
  }
}
