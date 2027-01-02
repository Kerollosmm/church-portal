import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart' show isolateWesternNumeralsInText;
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart' show formatArabicProse;
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/coptic_cross.dart';
import '../widgets/highlight_target.dart';
import '../widgets/milestone_card.dart';
import '../widgets/poster_system.dart';

class AboutPage extends ConsumerStatefulWidget {
  final String? highlightId;
  const AboutPage({super.key, this.highlightId});

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  static const double _multiColBreakpoint = 560;
  static const double _altarMinHeight = 76;
  static const double _milestoneMinHeight = 144;
  static const double _saintMinHeight = 156;
  static const double _priestMinHeight = 156;

  final _historyKey = GlobalKey(), _milestonesKey = GlobalKey(), _saintsKey = GlobalKey(), _priestsKey = GlobalKey();
  bool _jumpEager = false;

  bool get _isEager => (widget.highlightId ?? '').isNotEmpty || _jumpEager;

  void _scrollToKey(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
  }

  void _jumpTo(GlobalKey key) {
    if (_isEager && key.currentContext != null) {
      _scrollToKey(key);
      return;
    }
    if (!_jumpEager) setState(() => _jumpEager = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToKey(key);
    });
  }

  List<(String, String, IconData, GlobalKey)> _jumpEntries(BuildContext context, FeatureSettings f) {
    final s = f.enabled(Sections.history) ? ref.watch(settingsProvider).value : null;
    final hasHistory = s != null &&
        (context.pick(s.bishopAr, s.bishopEn).trim().isNotEmpty || context.pick(s.historyAr, s.historyEn).trim().isNotEmpty || s.altars.isNotEmpty);
    final hasMilestones = f.showAboutMilestones && (ref.watch(milestonesProvider).value?.isNotEmpty ?? false);
    final hasSaints = f.enabled(Sections.saints) && (ref.watch(saintsProvider).value?.isNotEmpty ?? false);
    final showServing = f.enabled(Sections.priests), showDeparted = f.enabled(Sections.departedPriests);
    final priests = (showServing || showDeparted)
        ? (ref.watch(priestsProvider).value ?? const <Priest>[]).where((p) => !isTestOrDraftPriest(p)).toList()
        : const <Priest>[];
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
    final pal = context.pal;
    final poster = pal.poster;
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: poster.parchmentSurface,
      foregroundColor: poster.parchmentInk,
      side: BorderSide(color: poster.goldBorder, width: 1.2),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 14),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Center(
        child: Wrap(
          key: const Key('aboutSectionJumps'),
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final (id, label, icon, key) in jumps)
              OutlinedButton.icon(
                key: Key('aboutJump-$id'),
                style: style,
                onPressed: () => _jumpTo(key),
                icon: Icon(icon, size: 18, color: pal.primary),
                label: Text(label),
              ),
          ],
        ),
      ),
    );
  }

  Widget _withMinHeight(Widget child, double maxWidth, double minHeight) => maxWidth >= _multiColBreakpoint
      ? ConstrainedBox(constraints: BoxConstraints(minHeight: minHeight), child: child)
      : child;

  Widget _buildAltarCard(BuildContext context, Altar a, double maxWidth) {
    final pal = context.pal;
    final poster = pal.poster;
    final card = PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        CopticCross(
          size: 30,
          color: a.kind == 'main' ? pal.ornament : Color.lerp(pal.primary, pal.background, 0.15)!,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            formatArabicProse(context.pick(a.nameAr, a.nameEn), arabic: context.isAr),
            style: TextStyle(
              fontWeight: a.kind == 'main' ? FontWeight.w800 : FontWeight.w600,
              height: 1.5,
              color: poster.parchmentInk,
            ),
          ),
        ),
      ]),
    );
    return _withMinHeight(card, maxWidth, _altarMinHeight);
  }

  Widget _buildHistoryCard(BuildContext context, String bishop, String history) {
    final pal = context.pal;
    final poster = pal.poster;
    return SliverToBoxAdapter(
      child: HighlightTarget(
        highlighted: widget.highlightId == 'history',
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: PosterSurfaceCard(
              key: const Key('aboutHistoryCard'),
              variant: PosterSurfaceVariant.parchment,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (bishop.isNotEmpty)
                  IconLine(
                    Icons.workspace_premium_rounded,
                    '${context.tr('bishop')}: $bishop',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: pal.primary),
                  ),
                if (bishop.isNotEmpty && history.isNotEmpty) const SizedBox(height: 10),
                if (history.isNotEmpty)
                  for (final (idx, para) in splitHistoryParagraphs(history).indexed) ...[
                    if (idx > 0) const SizedBox(height: Space.s),
                    Text(
                      para,
                      style: TextStyle(height: 1.8, fontSize: 15.5, color: poster.parchmentInk),
                    ),
                  ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildHistorySlivers(BuildContext context, ChurchSettings s, double maxWidth) {
    final bishop = formatArabicProse(context.pick(s.bishopAr, s.bishopEn).trim(), arabic: context.isAr);
    final history = formatArabicProse(context.pick(s.historyAr, s.historyEn).trim(), arabic: context.isAr);
    return [
      if (bishop.isNotEmpty || history.isNotEmpty) _buildHistoryCard(context, bishop, history),
      if (s.altars.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: HighlightTarget(
            highlighted: widget.highlightId == 'altars',
            child: SectionTitle(context.tr('altars'), icon: Icons.local_fire_department_rounded),
          ),
        ),
        SliverResponsiveGrid(
          maxWidth: maxWidth,
          minItemWidth: 260,
          equalRowHeights: false,
          eager: _isEager,
          itemCount: s.altars.length,
          itemBuilder: (context, i) => _buildAltarCard(context, s.altars[i], maxWidth),
        ),
      ],
    ];
  }

  List<Widget> _buildMilestonesSlivers(
    BuildContext context,
    double maxWidth,
    ({bool waiting, bool hasPages}) linked,
  ) {
    final highlightId = widget.highlightId;
    return asyncSlivers<List<Milestone>>(
      value: ref.watch(milestonesProvider),
      linked: linked,
      onRetry: () => ref.invalidate(milestonesProvider),
      header: KeyedSubtree(
        key: _milestonesKey,
        child: SectionTitle(
          context.tr('churchMilestones'),
          key: const ValueKey('about-milestones'),
          icon: Icons.timeline_rounded,
        ),
      ),
      isEmpty: (d) => d.isEmpty,
      loading: const SkeletonList(count: 2, itemHeight: 120),
      data: (items) => [
        SliverResponsiveGrid(
          maxWidth: maxWidth,
          maxColumns: 2,
          minItemWidth: 340,
          equalRowHeights: false,
          eager: _isEager,
          itemCount: items.length,
          itemBuilder: (context, i) {
            final m = items[i];
            return HighlightTarget(
              highlighted: highlightId != null && highlightId == m.id,
              child: _withMinHeight(MilestoneCard(m, key: ValueKey('aboutCard-${m.id}')), maxWidth, _milestoneMinHeight),
            );
          },
        ),
      ],
    );
  }

  List<Widget> _buildSaintsSlivers(
    BuildContext context,
    double maxWidth,
    ({bool waiting, bool hasPages}) linked,
  ) {
    final highlightId = widget.highlightId;
    return asyncSlivers<List<Saint>>(
      value: ref.watch(saintsProvider),
      linked: linked,
      onRetry: () => ref.invalidate(saintsProvider),
      header: SectionTitle(context.tr('patronSaints'), key: _saintsKey, icon: Icons.auto_awesome_rounded),
      isEmpty: (d) => d.isEmpty,
      data: (saints) => [
        SliverResponsiveGrid(
          maxWidth: maxWidth,
          maxColumns: 2,
          minItemWidth: 340,
          equalRowHeights: false,
          eager: _isEager,
          itemCount: saints.length,
          itemBuilder: (context, i) {
            final s = saints[i];
            return HighlightTarget(
              highlighted: highlightId != null && highlightId == s.id,
              child: _withMinHeight(SaintCard(s, key: ValueKey('aboutCard-${s.id}')), maxWidth, _saintMinHeight),
            );
          },
        ),
      ],
    );
  }

  Widget _buildPriestGrid(List<Priest> priests, double maxWidth) {
    final highlightId = widget.highlightId;
    return SliverResponsiveGrid(
      maxWidth: maxWidth,
      equalRowHeights: false,
      eager: _isEager,
      itemCount: priests.length,
      itemBuilder: (context, i) {
        final p = priests[i];
        return HighlightTarget(
          highlighted: highlightId != null && highlightId == p.id,
          child: _withMinHeight(PriestCard(p, key: ValueKey('aboutCard-${p.id}')), maxWidth, _priestMinHeight),
        );
      },
    );
  }

  Widget _priestsTargetSliver(Widget child) => SliverToBoxAdapter(
        child: HighlightTarget(
          key: _priestsKey,
          highlighted: widget.highlightId == 'priests',
          child: child,
        ),
      );

  List<Widget> _buildPriestsSlivers(
    BuildContext context,
    FeatureSettings f,
    double maxWidth,
    ({bool waiting, bool hasPages}) linked,
  ) {
    final showServing = f.enabled(Sections.priests);
    final showDeparted = f.enabled(Sections.departedPriests);
    return ref.watch(priestsProvider).when(
          skipLoadingOnReload: true,
          loading: () => [_priestsTargetSliver(const SkeletonList())],
          error: (_, _) => [_priestsTargetSliver(ErrorState(onRetry: () => ref.invalidate(priestsProvider)))],
          data: (rawPriests) {
            final priests = rawPriests.where((p) => !isTestOrDraftPriest(p)).toList();
            final serving = showServing ? priests.where((p) => !p.departed).toList() : <Priest>[];
            final departed = showDeparted ? priests.where((p) => p.departed).toList() : <Priest>[];
            if (serving.isEmpty && departed.isEmpty && linked.waiting) {
              return [_priestsTargetSliver(const SkeletonList(count: 2))];
            }
            final showServingBlock = showServing && (serving.isNotEmpty || (!linked.hasPages && !linked.waiting));
            final departedTitle = SectionTitle(context.tr('departedPriests'), icon: Icons.local_florist_rounded);
            return [
              if (showServingBlock) ...[
                _priestsTargetSliver(SectionTitle(context.tr('priests'), icon: Icons.person_rounded)),
                if (serving.isEmpty)
                  const SliverToBoxAdapter(child: EmptyState())
                else
                  _buildPriestGrid(serving, maxWidth),
              ],
              if (departed.isNotEmpty) ...[
                if (showServingBlock)
                  SliverToBoxAdapter(child: departedTitle)
                else
                  _priestsTargetSliver(departedTitle),
                _buildPriestGrid(departed, maxWidth),
              ],
            ];
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(featuresProvider);
    final showServing = f.enabled(Sections.priests);
    final showDeparted = f.enabled(Sections.departedPriests);
    final linked = linkedBuiltInState(ref, BuiltInSections.about);
    final jumps = _jumpEntries(context, f);
    final settingsAsync = f.enabled(Sections.history) ? ref.watch(settingsProvider) : null;
    return PageBody(
      eager: _isEager,
      header: CustomizablePageHeader(
        pageKey: CustomizablePages.about,
        title: context.tr('about'),
        subtitle: context.tr('dir_about'),
        icon: Icons.church_rounded,
      ),
      sliverBuilder: (context, maxWidth) => [
        if (_isEager) ...[
          sliverBox(const PageIntro(pageKey: CustomizablePages.about), revealKey: 'about-intro'),
          if (jumps.length >= 2) sliverBox(_buildJumpChips(jumps), revealKey: 'about-jumps'),
        ] else
          SliverList.list(children: [
            const PageIntro(pageKey: CustomizablePages.about),
            if (jumps.length >= 2) _buildJumpChips(jumps),
          ]),
        if (settingsAsync != null)
          ...asyncSlivers<ChurchSettings>(
            value: settingsAsync,
            linked: linked,
            onRetry: () => ref.invalidate(settingsProvider),
            header: SectionTitle(context.tr('history'), key: _historyKey, icon: Icons.history_edu_rounded),
            isEmpty: (s) =>
                context.pick(s.bishopAr, s.bishopEn).trim().isEmpty &&
                context.pick(s.historyAr, s.historyEn).trim().isEmpty &&
                s.altars.isEmpty,
            loading: const SkeletonBox(height: 160, radius: 16),
            data: (s) => _buildHistorySlivers(context, s, maxWidth),
          ),
        // Church milestones (ADR-052): the same cards as Home "Our story",
        // from the same milestonesProvider (no extra listener).
        if (f.showAboutMilestones) ..._buildMilestonesSlivers(context, maxWidth, linked),
        if (f.enabled(Sections.saints)) ..._buildSaintsSlivers(context, maxWidth, linked),
        if (showServing || showDeparted) ..._buildPriestsSlivers(context, f, maxWidth, linked),
      ],
    );
  }
}

class PriestCard extends StatelessWidget {
  final Priest p;
  const PriestCard(this.p, {super.key});

  static final RegExp _yearRe = RegExp(r'\b(19|20)\d{2}\b');
  static final RegExp _sentenceSplitRe = RegExp(r'(?<=[.؟!])\s+');

  /// Trims a redundant leading ordination sentence from [bio] when the same
  /// ordination year is already displayed in the card metadata row (P2.2).
  static String _trimRedundantOrdination(String bio, String ordinationDate) {
    final trimmed = bio.trim();
    if (trimmed.isEmpty || ordinationDate.trim().isEmpty) return trimmed;
    final yearMatch = _yearRe.firstMatch(ordinationDate);
    if (yearMatch == null) return trimmed;
    final year = yearMatch.group(0)!;
    final sentences = trimmed.split(_sentenceSplitRe);
    if (sentences.length >= 2 &&
        (sentences.first.contains('سيم') || sentences.first.contains('رُسِم') || sentences.first.toLowerCase().contains('ordained')) &&
        sentences.first.contains(year)) {
      return sentences.skip(1).join(' ').trim();
    }
    return trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final name = formatArabicProse(
      context.isAr ? p.name : (p.nameEn.isNotEmpty ? p.nameEn : p.name),
      arabic: context.isAr,
    );
    final detail = cardDetailPath(DetailKind.priest, p.id, p.details, hasContent: itemHasDetailOnlyContent(p));
    final rawBio = _trimRedundantOrdination(context.pick(p.bioAr, p.bioEn), p.ordinationDate);
    final bio = formatArabicProse(rawBio, arabic: context.isAr);
    final hasDates = p.ordinationDate.isNotEmpty || p.hegumenDate.isNotEmpty || (p.departed && p.departedDate.isNotEmpty);
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: Container(
        color: p.departed ? pal.surfaceAlt.withValues(alpha: 0.45) : null,
        child: DetailTapArea(
          path: detail,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  CardCover(
                    collection: 'priests',
                    itemStyle: p.imageStyle,
                    image: p.displayImage,
                    label: name,
                    enlargeOnTap: detail == null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Top header row: portrait + Name & Rank (P0.6 — eliminates L-shaped void).
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            CardLead(
                              collection: 'priests',
                              itemStyle: p.imageStyle,
                              image: p.displayImage,
                              size: 64,
                              label: name,
                              enlargeOnTap: detail == null,
                              placeholder: Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: poster.goldBorder, width: 1.5),
                                ),
                                child: CircleAvatar(
                                  radius: 30,
                                  backgroundColor: p.departed
                                      ? pal.surface
                                      : pal.ornament.withValues(alpha: pal.dark ? 0.22 : 0.16),
                                  child: Icon(Icons.person, size: 30, color: pal.primary),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15.5,
                                      height: 1.3,
                                      color: poster.parchmentInk,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    context.tr(p.rank == 'hegumen' ? 'hegumen' : 'priest'),
                                    style: TextStyle(color: pal.goldText, fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        // Full-width metadata & bio underneath (no L-shaped void).
                        if (hasDates) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              if (p.ordinationDate.isNotEmpty)
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.event_outlined, size: 15, color: pal.goldText),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      '${context.tr('ordained')}: ${isolateWesternNumeralsInText(formatLooseDate(p.ordinationDate, arabic: context.isAr), isRtl: context.isAr)}',
                                      style: TextStyle(color: poster.parchmentMuted, fontSize: 13, height: 1.35),
                                    ),
                                  ),
                                ]),
                              if (p.hegumenDate.isNotEmpty)
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.workspace_premium_outlined, size: 15, color: pal.goldText),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      '${context.tr('hegumenSince')}: ${isolateWesternNumeralsInText(formatLooseDate(p.hegumenDate, arabic: context.isAr), isRtl: context.isAr)}',
                                      style: TextStyle(color: poster.parchmentMuted, fontSize: 13, height: 1.35),
                                    ),
                                  ),
                                ]),
                              if (p.departed && p.departedDate.isNotEmpty)
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.local_florist_outlined, size: 15, color: pal.goldText),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      '${context.tr('departedOn')}: ${isolateWesternNumeralsInText(formatLooseDate(p.departedDate, arabic: context.isAr), isRtl: context.isAr)}',
                                      style: TextStyle(color: poster.parchmentMuted, fontSize: 13, height: 1.35),
                                    ),
                                  ),
                                ]),
                            ],
                          ),
                        ],
                        if (bio.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              bio,
                              style: TextStyle(color: poster.parchmentMuted, fontSize: 13.5, height: 1.5),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (detail != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                  child: DetailsLink(path: detail, title: name, id: p.id),
                )
              else
                const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    );
  }
}

class SaintCard extends ConsumerWidget {
  final Saint s;
  const SaintCard(this.s, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final poster = pal.poster;
    final name = formatArabicProse(context.pick(s.nameAr, s.nameEn), arabic: context.isAr);
    final detail = cardDetailPath(DetailKind.saint, s.id, s.details, hasContent: itemHasDetailOnlyContent(s));
    final feast = formatArabicProse(context.pick(s.feastCopticAr, s.feastCopticEn), arabic: context.isAr);
    final gregorian = formatArabicProse(context.pick(s.feastGregorianAr, s.feastGregorian), arabic: context.isAr);
    final bio = formatArabicProse(context.pick(s.bioAr, s.bioEn), arabic: context.isAr);
    final combinedFeast = [
      if (feast.isNotEmpty) '${context.tr('feast')}: $feast',
      if (gregorian.isNotEmpty) gregorian,
    ].join(' · ');
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: DetailTapArea(
        path: detail,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                CardCover(collection: 'saints', itemStyle: s.imageStyle, image: s.image, label: name, enlargeOnTap: detail == null),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.card, Space.card, Space.card, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(children: [
                        // No image: nothing here, the card keeps its text-only look.
                        CardLead(
                          collection: 'saints',
                          itemStyle: s.imageStyle,
                          image: s.image,
                          size: 68,
                          label: name,
                          enlargeOnTap: detail == null,
                        ),
                        Expanded(
                          child: Text(
                            name,
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17.5, color: pal.primary, height: 1.35),
                          ),
                        ),
                      ]),
                      if (combinedFeast.isNotEmpty) ...[
                        const SizedBox(height: Space.s),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: pal.ornament.withValues(alpha: pal.dark ? 0.22 : 0.16),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: poster.goldBorder),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeSemantics(child: Icon(Icons.event_rounded, size: 16, color: pal.goldText)),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  combinedFeast,
                                  style: TextStyle(
                                    color: poster.parchmentInk,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (bio.isNotEmpty) ...[
                        const SizedBox(height: Space.m),
                        Text(
                          bio,
                          style: TextStyle(
                            height: 1.75,
                            fontSize: 15,
                            color: poster.parchmentInk,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.card, Space.s, Space.card, Space.card),
                child: DetailsLink(path: detail, title: name, id: s.id),
              )
            else
              const SizedBox(height: Space.card),
          ],
        ),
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

  final sentences = trimmed
      .split(RegExp(r'(?<=[.؟!])(?<!\b(?:H\.G|H\.H|St|Sts|Fr|Dr|Mr|Mrs|Ms)\.)\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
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
