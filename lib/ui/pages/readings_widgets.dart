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
  final ValueChanged<ReadingsOutlineEntry> onSelect;

  const ReadingsSectionJumpBarDelegate({
    required this.entries,
    required this.activeId,
    required this.pal,
    required this.isAr,
    required this.semanticsLabel,
    required this.extent,
    required this.maxWidth,
    required this.onSelect,
  });

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  Widget _buildChip(ReadingsOutlineEntry entry) {
    final selected = entry.id == activeId;
    return Semantics(
      button: true,
      selected: selected,
      child: Center(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('jumpChip_${entry.id}'),
            borderRadius: BorderRadius.circular(999),
            onTap: () => onSelect(entry),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Center(
                widthFactor: 1.0,
                child: Container(
                  decoration: ShapeDecoration(
                    color: selected ? pal.primary : pal.surface,
                    shape: StadiumBorder(
                      side: BorderSide(color: selected ? pal.primary : pal.hairline),
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  child: Text(
                    entry.label(isAr),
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
    );
  }

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.0),
      ),
      child: Semantics(
        container: true,
        label: semanticsLabel,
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
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) => _buildChip(entries[index]),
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
      semanticsLabel != oldDelegate.semanticsLabel;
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

  Widget _buildItalicNote(String note) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        note,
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
                if (intro.isNotEmpty) _buildItalicNote(intro),
                if (text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.6,
                        color: pal.ink,
                      ),
                    ),
                  ),
                if (conclusion.isNotEmpty) _buildItalicNote(conclusion),
              ],
            ),
          ),
          if (hasCopyableBody) _buildCopyButton(),
        ],
      ),
    );
  }
}
