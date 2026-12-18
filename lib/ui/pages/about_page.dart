import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/coptic_cross.dart';
import '../widgets/highlight_target.dart';
import '../widgets/milestone_card.dart';

class AboutPage extends ConsumerStatefulWidget {
  final String? highlightId;
  const AboutPage({super.key, this.highlightId});

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  final _historyKey = GlobalKey(), _milestonesKey = GlobalKey(), _saintsKey = GlobalKey(), _priestsKey = GlobalKey();

  void _jumpTo(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
  }

  List<(String, String, IconData, GlobalKey)> _jumpEntries(BuildContext context, FeatureSettings f) {
    final s = f.enabled(Sections.history) ? ref.watch(settingsProvider).value : null;
    final hasHistory = s != null &&
        (context.pick(s.bishopAr, s.bishopEn).trim().isNotEmpty || context.pick(s.historyAr, s.historyEn).trim().isNotEmpty || s.altars.isNotEmpty);
    final hasMilestones = f.showAboutMilestones && (ref.watch(milestonesProvider).value?.isNotEmpty ?? false);
    final hasSaints = f.enabled(Sections.saints) && (ref.watch(saintsProvider).value?.isNotEmpty ?? false);
    final showServing = f.enabled(Sections.priests), showDeparted = f.enabled(Sections.departedPriests);
    final priests = (showServing || showDeparted) ? (ref.watch(priestsProvider).value ?? const <Priest>[]) : const <Priest>[];
    final hasPriests = (showServing && priests.any((p) => !p.departed)) || (showDeparted && priests.any((p) => p.departed));
    return <(String, String, IconData, GlobalKey)>[
      if (hasHistory) ('history', context.tr('aboutJumpHistory'), Icons.history_edu_rounded, _historyKey),
      if (hasMilestones) ('milestones', context.tr('aboutJumpMilestones'), Icons.timeline_rounded, _milestonesKey),
      if (hasSaints) ('saints', context.tr('aboutJumpSaints'), Icons.auto_awesome_rounded, _saintsKey),
      if (hasPriests) ('priests', context.tr('aboutJumpPriests'), Icons.person_rounded, _priestsKey),
    ];
  }

  Widget _buildJumpChips(List<(String, String, IconData, GlobalKey)> jumps) {
    if (jumps.length < 2) return const SizedBox.shrink();
    final style = OutlinedButton.styleFrom(minimumSize: const Size(48, 48));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        key: const Key('aboutSectionJumps'), spacing: 8, runSpacing: 8,
        children: [
          for (final (id, label, icon, key) in jumps)
            OutlinedButton.icon(key: Key('aboutJump-$id'), style: style, onPressed: () => _jumpTo(key), icon: Icon(icon, size: 18), label: Text(label)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final highlightId = widget.highlightId;
    final f = ref.watch(featuresProvider);
    final showServing = f.enabled(Sections.priests);
    final showDeparted = f.enabled(Sections.departedPriests);
    final linked = linkedBuiltInState(ref, BuiltInSections.about);
    final waitingForPages = linked.waiting;
    final hasLinkedPages = linked.hasPages;
    final jumps = _jumpEntries(context, f);
    return PageBody(
      eager: (highlightId ?? '').isNotEmpty || jumps.length >= 2,
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.about,
          title: context.tr('about'), subtitle: context.tr('dir_about'), icon: Icons.church_rounded),
      children: [
        const PageIntro(pageKey: CustomizablePages.about),
        _buildJumpChips(jumps),
        if (f.enabled(Sections.history))
          AsyncSection<ChurchSettings>(
            key: _historyKey,
            provider: settingsProvider,
            retry: settingsProvider,
            header: SectionTitle(context.tr('history'), icon: Icons.history_edu_rounded),
            isEmpty: (s) =>
                context.pick(s.bishopAr, s.bishopEn).trim().isEmpty &&
                context.pick(s.historyAr, s.historyEn).trim().isEmpty &&
                s.altars.isEmpty,
            loading: const SkeletonBox(height: 160, radius: 16),
            builder: (context, s) {
              final bishop = context.pick(s.bishopAr, s.bishopEn).trim();
              final history = context.pick(s.historyAr, s.historyEn).trim();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (bishop.isNotEmpty || history.isNotEmpty)
                  HighlightTarget(
                    highlighted: highlightId == 'history',
                    child: Card(
                      key: const Key('aboutHistoryCard'),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (bishop.isNotEmpty)
                            IconLine(Icons.workspace_premium_rounded, '${context.tr('bishop')}: $bishop',
                                style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.primary)),
                          if (bishop.isNotEmpty && history.isNotEmpty) const SizedBox(height: 8),
                          if (history.isNotEmpty)
                            for (final (idx, para) in splitHistoryParagraphs(history).indexed) ...[
                              if (idx > 0) const SizedBox(height: Space.m),
                              Text(para, style: const TextStyle(height: 1.9, fontSize: 15)),
                            ],
                        ]),
                      ),
                    ),
                  ),
                if (s.altars.isNotEmpty) SectionTitle(context.tr('altars'), icon: Icons.local_fire_department_rounded),
                if (s.altars.isNotEmpty)
                  HighlightTarget(
                    highlighted: highlightId == 'altars',
                    child: ResponsiveGrid(minItemWidth: 260, children: [
                      for (final a in s.altars)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(children: [
                              CopticCross(
                                  size: 30,
                                  color: a.kind == 'main'
                                      ? context.pal.ornament
                                      : Color.lerp(context.pal.primary, context.pal.background, 0.15)!),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(context.pick(a.nameAr, a.nameEn),
                                    style: TextStyle(
                                        fontWeight: a.kind == 'main' ? FontWeight.w800 : FontWeight.w600, height: 1.5)),
                              ),
                            ]),
                          ),
                        ),
                    ]),
                  ),
              ]);
            },
          ),
        // Church milestones (ADR-052): the same cards as Home "Our story",
        // from the same milestonesProvider (no extra listener).
        if (f.showAboutMilestones)
          AsyncSection<List<Milestone>>(
            key: _milestonesKey,
            provider: milestonesProvider,
            retry: milestonesProvider,
            header: SectionTitle(context.tr('churchMilestones'),
                key: const ValueKey('about-milestones'), icon: Icons.timeline_rounded),
            isEmpty: (d) => d.isEmpty,
            loading: const SkeletonList(count: 2, itemHeight: 120),
            builder: (context, items) => ResponsiveGrid(
              maxColumns: 2,
              minItemWidth: 340,
              equalRowHeights: true,
              children: [
                for (final m in items)
                  HighlightTarget(
                    highlighted: highlightId != null && highlightId == m.id,
                    child: MilestoneCard(m, key: ValueKey('aboutCard-${m.id}')),
                  ),
              ],
            ),
          ),
        if (f.enabled(Sections.saints))
          AsyncSection<List<Saint>>(
            key: _saintsKey,
            provider: saintsProvider,
            retry: saintsProvider,
            header: SectionTitle(context.tr('patronSaints'), icon: Icons.auto_awesome_rounded),
            isEmpty: (d) => d.isEmpty,
            builder: (context, saints) => ResponsiveGrid(maxColumns: 2, minItemWidth: 340, children: [
              for (final s in saints)
                HighlightTarget(
                  highlighted: highlightId != null && highlightId == s.id,
                  child: SaintCard(s, key: ValueKey('aboutCard-${s.id}')),
                ),
            ]),
          ),
        if (showServing || showDeparted)
          HighlightTarget(
            key: _priestsKey,
            highlighted: highlightId == 'priests',
            child: AsyncSection<List<Priest>>(
              provider: priestsProvider,
              retry: priestsProvider,
              builder: (context, priests) {
                final serving = showServing ? priests.where((p) => !p.departed).toList() : <Priest>[];
                final departed = showDeparted ? priests.where((p) => p.departed).toList() : <Priest>[];
                if (serving.isEmpty && departed.isEmpty && waitingForPages) return const SkeletonList(count: 2);
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (showServing && (serving.isNotEmpty || (!hasLinkedPages && !waitingForPages))) ...[
                    SectionTitle(context.tr('priests'), icon: Icons.person_rounded),
                    if (serving.isEmpty)
                      const EmptyState()
                    else
                      ResponsiveGrid(children: [
                        for (final p in serving)
                          HighlightTarget(
                            highlighted: highlightId != null && highlightId == p.id,
                            child: PriestCard(p, key: ValueKey('aboutCard-${p.id}')),
                          ),
                      ]),
                  ],
                  if (departed.isNotEmpty) ...[
                    SectionTitle(context.tr('departedPriests'), icon: Icons.local_florist_rounded),
                    ResponsiveGrid(children: [
                      for (final p in departed)
                        HighlightTarget(
                          highlighted: highlightId != null && highlightId == p.id,
                          child: PriestCard(p, key: ValueKey('aboutCard-${p.id}')),
                        ),
                    ]),
                  ],
                ]);
              },
            ),
          ),
      ],
    );
  }
}

class PriestCard extends StatelessWidget {
  final Priest p;
  const PriestCard(this.p, {super.key});

  @override
  Widget build(BuildContext context) {
    final name = context.isAr ? p.name : (p.nameEn.isNotEmpty ? p.nameEn : p.name);
    final detail = cardDetailPath(DetailKind.priest, p.id, p.details, hasContent: itemHasDetailOnlyContent(p));
    return Card(
      clipBehavior: Clip.antiAlias,
      color: p.departed ? context.pal.surfaceAlt : context.pal.surface,
      child: DetailTapArea(
        path: detail,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardCover(
              collection: 'priests', itemStyle: p.imageStyle, image: p.displayImage, label: name, enlargeOnTap: detail == null),
          Padding(
        padding: const EdgeInsets.all(Space.card),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardLead(
            collection: 'priests',
            itemStyle: p.imageStyle,
            image: p.displayImage,
            size: 72,
            label: name,
            enlargeOnTap: detail == null,
            placeholder: CircleAvatar(
              radius: 34,
              backgroundColor: p.departed ? context.pal.surface : context.pal.surfaceAlt,
              child: Icon(Icons.person, size: 36, color: context.pal.primary),
            ),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, height: 1.4)),
              Text(context.tr(p.rank == 'hegumen' ? 'hegumen' : 'priest'),
                  style: TextStyle(color: context.pal.goldText, fontWeight: FontWeight.w700, fontSize: 12)),
              if (p.ordinationDate.isNotEmpty || p.hegumenDate.isNotEmpty || (p.departed && p.departedDate.isNotEmpty))
                const SizedBox(height: Space.xs),
              if (p.ordinationDate.isNotEmpty)
                IconLine(Icons.event_outlined,
                    '${context.tr('ordained')}: ${formatLooseDate(p.ordinationDate, arabic: context.isAr)}'),
              if (p.hegumenDate.isNotEmpty)
                IconLine(Icons.workspace_premium_outlined,
                    '${context.tr('hegumenSince')}: ${formatLooseDate(p.hegumenDate, arabic: context.isAr)}'),
              if (p.departed && p.departedDate.isNotEmpty)
                IconLine(Icons.local_florist_outlined,
                    '${context.tr('departedOn')}: ${formatLooseDate(p.departedDate, arabic: context.isAr)}'),
              if (context.pick(p.bioAr, p.bioEn).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(context.pick(p.bioAr, p.bioEn),
                      style: TextStyle(color: context.pal.muted, fontSize: 13, height: 1.6)),
                ),
              if (detail != null) DetailsLink(path: detail, title: name, id: p.id),
            ]),
          ),
        ]),
      ),
        ]),
      ),
    );
  }
}

class SaintCard extends ConsumerWidget {
  final Saint s;
  const SaintCard(this.s, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = context.pick(s.nameAr, s.nameEn);
    final detail = cardDetailPath(DetailKind.saint, s.id, s.details, hasContent: itemHasDetailOnlyContent(s));
    final feast = context.pick(s.feastCopticAr, s.feastCopticEn);
    final gregorian = context.pick(s.feastGregorianAr, s.feastGregorian);
    final bio = context.pick(s.bioAr, s.bioEn);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: DetailTapArea(
        path: detail,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardCover(collection: 'saints', itemStyle: s.imageStyle, image: s.image, label: name, enlargeOnTap: detail == null),
          Padding(
          padding: const EdgeInsets.all(Space.card),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              // No image: nothing here, the card keeps its text-only look.
              CardLead(
                collection: 'saints',
                itemStyle: s.imageStyle,
                image: s.image,
                size: 64,
                label: name,
                enlargeOnTap: detail == null,
              ),
              Expanded(
                child: Text(name,
                    style: TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary)),
              ),
            ]),
            if (feast.isNotEmpty || gregorian.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              Wrap(spacing: 6, runSpacing: 6, children: [
                if (feast.isNotEmpty)
                  Pill('${context.tr('feast')}: $feast', color: context.pal.primary, icon: Icons.event),
                if (gregorian.isNotEmpty) Pill(gregorian, color: context.pal.muted),
              ]),
            ],
            if (bio.isNotEmpty) ...[
              const SizedBox(height: Space.m),
              Text(bio, style: const TextStyle(height: 1.8)),
            ],
            if (detail != null) DetailsLink(path: detail, title: name, id: s.id),
          ]),
        ),
        ]),
      ),
    );
  }
}

/// Splits church history text into 2–3 balanced paragraphs for readability.
/// Preserves explicit blank-line (`\n\n`) breaks when already authored, and
/// splits long single-paragraph text (> 220 chars) on sentence boundaries.
List<String> splitHistoryParagraphs(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const [];
  final explicit = trimmed
      .split(RegExp(r'\n\s*\n+'))
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (explicit.length >= 2 || trimmed.length <= 220) return explicit;

  final sentences = <String>[];
  final re = RegExp(r'[^.؟!]+[.؟!]+(?:\s+|$)|[^.؟!]+$');
  for (final m in re.allMatches(trimmed)) {
    final s = m.group(0)!.trim();
    if (s.isNotEmpty) sentences.add(s);
  }
  if (sentences.length < 2) return [trimmed];

  final targetCount = trimmed.length >= 420 && sentences.length >= 3 ? 3 : 2;
  final targetLen = (trimmed.length / targetCount).ceil();
  final paragraphs = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < sentences.length; i++) {
    final s = sentences[i];
    if (buf.isNotEmpty) buf.write(' ');
    buf.write(s);
    final remaining = sentences.length - 1 - i;
    final slotsLeft = targetCount - paragraphs.length - 1;
    if (slotsLeft > 0 && (buf.length >= targetLen || remaining == slotsLeft)) {
      paragraphs.add(buf.toString());
      buf.clear();
    }
  }
  if (buf.isNotEmpty) paragraphs.add(buf.toString());
  return paragraphs;
}
