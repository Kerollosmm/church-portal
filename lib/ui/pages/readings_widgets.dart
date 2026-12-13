import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/readings.dart';

/// Pinned horizontal jump bar for Katameros liturgical sections and key sub-readings.
class ReadingsSectionJumpBarDelegate extends SliverPersistentHeaderDelegate {
  final List<ReadingsOutlineEntry> entries;
  final String activeId;
  final OccasionColors pal;
  final bool isAr;
  final String semanticsLabel;
  final double extent;
  final double maxWidth;
  final GlobalKey? barKey;
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const ReadingsSectionJumpBarDelegate({
    required this.entries,
    required this.activeId,
    required this.pal,
    required this.isAr,
    required this.semanticsLabel,
    required this.extent,
    required this.maxWidth,
    this.barKey,
    required this.onSelect,
  });

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0),
      ),
      child: Semantics(
        container: true,
        label: semanticsLabel,
        child: KeyedSubtree(
          key: barKey,
          child: Container(
            key: const Key('readingsJumpBar'),
            height: extent,
            decoration: BoxDecoration(
              color: pal.background,
              border: Border(
                bottom: BorderSide(
                  color: overlapsContent ? pal.hairline : Colors.transparent,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: SizedBox(
                  width: double.infinity,
                  child: _ReadingsJumpBarStrip(
                    entries: entries,
                    activeId: activeId,
                    pal: pal,
                    isAr: isAr,
                    onSelect: onSelect,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(ReadingsSectionJumpBarDelegate oldDelegate) =>
      entries != oldDelegate.entries ||
      activeId != oldDelegate.activeId ||
      pal != oldDelegate.pal ||
      isAr != oldDelegate.isAr ||
      extent != oldDelegate.extent ||
      maxWidth != oldDelegate.maxWidth ||
      barKey != oldDelegate.barKey ||
      semanticsLabel != oldDelegate.semanticsLabel;
}

class _ReadingsJumpBarStrip extends StatefulWidget {
  final List<ReadingsOutlineEntry> entries;
  final String activeId;
  final OccasionColors pal;
  final bool isAr;
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const _ReadingsJumpBarStrip({
    required this.entries,
    required this.activeId,
    required this.pal,
    required this.isAr,
    required this.onSelect,
  });

  @override
  State<_ReadingsJumpBarStrip> createState() => _ReadingsJumpBarStripState();
}

class _ReadingsJumpBarStripState extends State<_ReadingsJumpBarStrip> {
  final ScrollController _chipScrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _chipKeys = {};
  bool _showEndFade = false;

  @override
  void initState() {
    super.initState();
    _chipScrollController.addListener(_updateEndFade);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateEndFade();
      _scrollActiveChipIntoView(animate: false);
    });
  }

  @override
  void didUpdateWidget(_ReadingsJumpBarStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final activeChanged = oldWidget.activeId != widget.activeId;
    final entriesChanged = oldWidget.entries != widget.entries;
    if (!activeChanged && !entriesChanged) return;
    if (entriesChanged) {
      final validIds = {for (final e in widget.entries) e.id};
      _chipKeys.removeWhere((k, _) => !validIds.contains(k));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateEndFade();
      if (activeChanged) {
        _scrollActiveChipIntoView(animate: true);
      }
    });
  }

  @override
  void dispose() {
    _chipScrollController.removeListener(_updateEndFade);
    _chipScrollController.dispose();
    super.dispose();
  }

  GlobalKey _keyForChip(String id) => _chipKeys.putIfAbsent(id, GlobalKey.new);

  void _updateEndFade() {
    if (!mounted || !_chipScrollController.hasClients) return;
    final pos = _chipScrollController.position;
    final canScrollEnd = pos.maxScrollExtent > 2.0 && pos.pixels < pos.maxScrollExtent - 2.0;
    if (canScrollEnd != _showEndFade) {
      setState(() => _showEndFade = canScrollEnd);
    }
  }

  void _scrollActiveChipIntoView({required bool animate}) {
    if (!mounted || !_chipScrollController.hasClients) return;
    final pos = _chipScrollController.position;
    if (pos.maxScrollExtent <= 0) return;
    final chipBox = _chipKeys[widget.activeId]?.currentContext?.findRenderObject() as RenderBox?;
    final listBox = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (chipBox == null || listBox == null || !chipBox.attached || !listBox.attached) return;

    final chipOrigin = chipBox.localToGlobal(Offset.zero, ancestor: listBox);
    final chipCenter = chipOrigin.dx + chipBox.size.width / 2;
    final viewportCenter = listBox.size.width / 2;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final delta = isRtl ? (viewportCenter - chipCenter) : (chipCenter - viewportCenter);
    final target = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((target - pos.pixels).abs() <= 1.0) return;

    if (animate) {
      _chipScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else {
      _chipScrollController.jumpTo(target);
    }
  }

  Widget _buildChip(ReadingsOutlineEntry entry) {
    final selected = entry.id == widget.activeId;
    final pal = widget.pal;
    return Semantics(
      button: true,
      selected: selected,
      child: KeyedSubtree(
        key: _keyForChip(entry.id),
        child: Center(
          child: Material(
            color: selected ? pal.primary : pal.surface,
            shape: StadiumBorder(
              side: BorderSide(color: selected ? pal.primary : pal.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('jumpChip_${entry.id}'),
              onTap: () => widget.onSelect(entry),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                  child: Center(
                    widthFactor: 1.0,
                    child: Text(
                      entry.label(widget.isAr),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected ? pal.onPrimary : pal.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    return Stack(
      key: _viewportKey,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _updateEndFade();
            return false;
          },
          child: SingleChildScrollView(
            key: const Key('readingsJumpBarScroll'),
            controller: _chipScrollController,
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.entries.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  _buildChip(widget.entries[i]),
                ],
              ],
            ),
          ),
        ),
        if (_showEndFade)
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: 0,
            width: 32,
            child: IgnorePointer(
              child: DecoratedBox(
                key: const Key('readingsJumpBarEndFade'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerEnd,
                    end: AlignmentDirectional.centerStart,
                    colors: [
                      pal.background,
                      pal.background.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Card displaying a single Katameros reading passage with optional copy action.
class ReadingPassageCard extends StatelessWidget {
  final ReadingItem item;
  final String formattedRef;
  final OccasionColors pal;
  final bool isAr;
  final Key copyKey;
  final String copyLabel;
  final VoidCallback onCopy;

  const ReadingPassageCard({
    super.key,
    required this.item,
    required this.formattedRef,
    required this.pal,
    required this.isAr,
    required this.copyKey,
    required this.copyLabel,
    required this.onCopy,
  });

  Widget _buildHeader() {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          header: true,
          child: Text(
            item.title(isAr),
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.bold,
              color: pal.primary,
            ),
          ),
        ),
        if (formattedRef.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: pal.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: pal.hairline),
            ),
            child: Text(
              formattedRef,
              textDirection: item.isReferenceRtl(isAr) ? TextDirection.rtl : TextDirection.ltr,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: pal.ink,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildItalicNote(String note, {required bool isRtl}) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        note,
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        style: TextStyle(
          fontSize: 13,
          fontStyle: FontStyle.italic,
          color: pal.muted,
          height: 1.4,
        ),
      ),
    );
  }

  Widget _buildCopyButton() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton.icon(
          key: copyKey,
          style: TextButton.styleFrom(
            foregroundColor: pal.primary,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: Text(copyLabel),
          onPressed: onCopy,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ref = item.reference(isAr);
    final intro = item.intro(isAr);
    final text = item.text(isAr);
    final conclusion = item.conclusion(isAr);
    final hasCopyableBody =
        intro.isNotEmpty || text.isNotEmpty || conclusion.isNotEmpty || ref.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.panel,
        borderRadius: BorderRadius.circular(kPanelRadius),
        border: Border.all(color: pal.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(),
                if (intro.isNotEmpty) _buildItalicNote(intro, isRtl: item.isIntroRtl(isAr)),
                if (text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      text,
                      textDirection: item.isTextRtl(isAr) ? TextDirection.rtl : TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.6,
                        color: pal.ink,
                      ),
                    ),
                  ),
                if (conclusion.isNotEmpty) _buildItalicNote(conclusion, isRtl: item.isConclusionRtl(isAr)),
              ],
            ),
          ),
          if (hasCopyableBody) _buildCopyButton(),
        ],
      ),
    );
  }
}
