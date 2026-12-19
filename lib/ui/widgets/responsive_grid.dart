import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Columns for a grid [width] wide: phone 1, tablet 2, desktop 3 (the
/// breakpoints are on the grid's own width, so a grid inside a narrower
/// panel follows its panel), capped at [maxColumns].
int gridColumns(double width, {int maxColumns = 3}) {
  final cols = width < 560 ? 1 : (width < 900 ? 2 : 3);
  return cols.clamp(1, maxColumns);
}

/// Responsive grid of cards: 1 column on phones, 2 on tablets, 3 on desktop
/// (see [gridColumns]). Cards keep their own height by default (they size to
/// their content: nothing is stretched to fill a row) and start at the reading
/// edge (right in Arabic). Set [equalRowHeights] to stretch cards within each
/// row to the tallest card in that row. [minItemWidth] only lowers the column
/// count when cards would get narrower than it (e.g. wide saint panels).
class ResponsiveGrid extends StatelessWidget {
  final List<Widget> children;
  final double minItemWidth;
  final double spacing;
  final int maxColumns;
  final WrapAlignment alignment;
  final bool equalRowHeights;

  const ResponsiveGrid({
    super.key,
    required this.children,
    this.minItemWidth = 260,
    this.spacing = Space.grid,
    this.maxColumns = 3,
    this.alignment = WrapAlignment.start,
    this.equalRowHeights = false,
  });

  Widget _buildSingleColumn(double? width) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: spacing),
              children[i],
            ],
          ],
        ),
      );

  Widget _buildEqualHeightRow(List<Widget> slice, int cols, double itemWidth) {
    if (slice.length < cols && alignment == WrapAlignment.center) {
      return IntrinsicHeight(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var j = 0; j < slice.length; j++) ...[
              if (j > 0) SizedBox(width: spacing),
              SizedBox(width: itemWidth, child: slice[j]),
            ],
          ],
        ),
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var j = 0; j < cols; j++) ...[
            if (j > 0) SizedBox(width: spacing),
            Expanded(child: j < slice.length ? slice[j] : const SizedBox.shrink()),
          ],
        ],
      ),
    );
  }

  Widget _buildEqualHeightGrid(double? width, int cols, double itemWidth) {
    if (cols <= 1) return _buildSingleColumn(width);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += cols) {
      final end = (i + cols) > children.length ? children.length : i + cols;
      if (rows.isNotEmpty) rows.add(SizedBox(height: spacing));
      rows.add(_buildEqualHeightRow(children.sublist(i, end), cols, itemWidth));
    }
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        var cols = gridColumns(c.maxWidth, maxColumns: maxColumns);
        while (cols > 1 && (c.maxWidth - spacing * (cols - 1)) / cols < minItemWidth) {
          cols--;
        }
        final w = ((c.maxWidth - spacing * (cols - 1)) / cols).floorToDouble();
        final fullWidth = c.maxWidth.isFinite ? c.maxWidth : null;
        if (equalRowHeights && children.isNotEmpty) {
          return _buildEqualHeightGrid(fullWidth, cols, w);
        }
        // Full width even under loose constraints, so runs start at the
        // reading edge (right in Arabic) instead of shrink-wrapping left.
        return SizedBox(
          width: fullWidth,
          child: Wrap(
            spacing: spacing,
            runSpacing: spacing,
            alignment: alignment,
            crossAxisAlignment: WrapCrossAlignment.start,
            children: [for (final ch in children) SizedBox(width: w, child: ch)],
          ),
        );
      },
    );
  }
}
