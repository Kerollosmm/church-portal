import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/features.dart';
import '../../domain/cairo_time.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/reminders.dart';
import '../../domain/schedule.dart' show ValidityWindow, isWithinValidityDates, nextValidWeeklyStart;
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';
import '../widgets/remind_me.dart';

const stageOrder = [
  'angels', 'primary', 'preparatory', 'secondary', //
  'youth', 'university', 'graduates', //
  'family', 'men', 'women', 'elderly',
];

const stageLabels = <String, List<String>>{
  'angels': ['الملائكة (حضانة وروضة)', 'Angels (kindergarten)'],
  'primary': ['ابتدائي', 'Primary'],
  'preparatory': ['إعدادي', 'Preparatory'],
  'secondary': ['ثانوي', 'Secondary'],
  'youth': ['الشباب', 'Youth'],
  'university': ['الجامعيون', 'University'],
  'graduates': ['الخريجون', 'Graduates'],
  'family': ['الأسرة', 'Family'],
  'men': ['الرجال', 'Men'],
  'women': ['السيدات', 'Women'],
  'elderly': ['كبار السن', 'Elderly'],
};

const _groups = <(List<String>, String, String, IconData)>[
  (['angels', 'primary', 'preparatory', 'secondary'], 'مدارس الأحد', 'Sunday school', Icons.child_care_rounded),
  (['youth', 'university', 'graduates'], 'الشباب والجامعة والخريجون', 'Youth, university & graduates', Icons.school_rounded),
  (['family', 'men', 'women', 'elderly'], 'اجتماعات خاصة', 'Special meetings', Icons.diversity_3_rounded),
];

/// Index of the stage group (Sunday school / youth / special meetings) a
/// meeting [stage] belongs to, or -1 for other stages. Detail pages use it
/// to suggest related meetings from the same group first.
int meetingGroupOf(String stage) => _groups.indexWhere((g) => g.$1.contains(stage));

class EducationPage extends ConsumerWidget {
  final String? highlightId;
  const EducationPage({super.key, this.highlightId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cairoDate = ref.watch(cairoDateProvider);
    final cairoNow = CairoTime.fromInstant(cairoDate);
    final meetings = ref.watch(meetingsProvider).value;
    // FR-E-03: meetings held today (Cairo calendar) get a "Today" badge.
    final todayWeekday = cairoNow.weekday;
    bool isCurrent(Meeting m) =>
        m.weekday == null || isWithinValidityDates(m.validFrom, m.validUntil, cairoNow);
    return PageBody(
      eager: (highlightId ?? '').isNotEmpty,
      header: CustomizablePageHeader(
        pageKey: CustomizablePages.education,
        title: context.tr('education'),
        subtitle: context.tr('dir_edu'),
        icon: Icons.school_rounded,
        lastUpdated: meetings == null ? null : latestUpdatedAt([for (final m in meetings) m.updatedAt]),
      ),
      children: [
        const PageIntro(pageKey: CustomizablePages.education),
        AsyncSection<List<Meeting>>(
          provider: meetingsProvider,
          retry: meetingsProvider,
          isEmpty: (d) => !d.any(isCurrent),
          loading: const SkeletonList(count: 6),
          builder: (context, meetings) {
            final sorted = [for (final m in meetings) if (isCurrent(m)) m]..sort((a, b) {
                final ia = stageOrder.indexOf(a.stage), ib = stageOrder.indexOf(b.stage);
                if (ia != ib) return ia.compareTo(ib);
                final o = a.order.compareTo(b.order);
                return o != 0 ? o : a.start.compareTo(b.start);
              });
            final children = <Widget>[
            ];
            for (final g in _groups) {
              final items = sorted.where((m) => g.$1.contains(m.stage)).toList();
              if (items.isEmpty) continue;
              children.add(SectionTitle(context.pick(g.$2, g.$3), icon: g.$4));
              for (var i = 0; i < items.length; i++) {
                children.add(HighlightTarget(
                  highlighted: highlightId != null && highlightId == items[i].id,
                  child: _TimelineItem(meeting: items[i], isLast: i == items.length - 1, todayWeekday: todayWeekday),
                ));
              }
            }
            final other = sorted.where((m) => !stageOrder.contains(m.stage)).toList();
            if (other.isNotEmpty) {
              children.add(SectionTitle(context.tr('otherStages'), icon: Icons.event_note));
              for (var i = 0; i < other.length; i++) {
                children.add(HighlightTarget(
                  highlighted: highlightId != null && highlightId == other[i].id,
                  child: _TimelineItem(meeting: other[i], isLast: i == other.length - 1, todayWeekday: todayWeekday),
                ));
              }
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
          },
        ),
      ],
    );
  }
}

class _TimelineItem extends ConsumerWidget {
  final Meeting meeting;
  final bool isLast;

  /// ISO weekday (1-7) of "today" in Cairo.
  final int todayWeekday;
  const _TimelineItem({required this.meeting, required this.isLast, required this.todayWeekday});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = meeting;
    final label = stageLabels[m.stage];
    final name = context.pick(m.nameAr, m.nameEn);
    final detail = cardDetailPath(DetailKind.meeting, m.id, m.details);
    // The meeting's own Facebook / WhatsApp links are "socials" (ADR-020).
    final socials = itemSocialsShown(m.details, ref.watch(featuresProvider));
    final remindsEnabled = ref.watch(pushSettingsProvider.select((p) => p.remindsFor(EventKey.meeting(m.id))));
    final nextStart = !remindsEnabled
        ? null
        : ref.watch(nowProvider.select((n) {
            final now = n.value ?? DateTime.now();
            final next = nextValidWeeklyStart(
              m.weekday == null ? const [] : [m.weekday!],
              parseHm(m.start),
              now,
              window: ValidityWindow(validFrom: m.validFrom, validUntil: m.validUntil),
            );
            return next != null && !next.isBefore(now) ? next : null;
          }));
    final showRemind = nextStart != null;
    return IntrinsicHeight(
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
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: DetailTapArea(
                path: detail,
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
                    if (m.weekday == todayWeekday) Pill(context.tr('today'), icon: Icons.today_rounded),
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
                        endsAt: calendarEndsAt(nextStart, startMinutes: parseHm(m.start)!, endMinutes: parseHm(m.end)),
                        recurring: true,
                        recurUntil: m.weekday != null ? m.validUntil : null,
                      ),
                    ),
                  if (detail != null) DetailsLink(path: detail, title: name, id: m.id),
                ]),
              ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
