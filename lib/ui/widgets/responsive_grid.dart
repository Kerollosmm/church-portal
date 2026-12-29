import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Columns for a grid [width] wide: phone 1, tablet 2, desktop 3 (the
/// breakpoints are on the grid's own width, so a grid inside a narrower
/// panel follows its panel), capped at [maxColumns].
int gridColumns(double width, {int maxColumns = 3}) {
  final cols = width < 560 ? 1 : (width < 900 ? 2 : 3);
  return cols.clamp(1, maxColumns);
}

({int cols, double itemWidth}) _gridLayout(
  double maxWidth, {
  required double minItemWidth,
  required double spacing,
  required int maxColumns,
}) {
  var cols = gridColumns(maxWidth, maxColumns: maxColumns);
  while (cols > 1 && (maxWidth - spacing * (cols - 1)) / cols < minItemWidth) {
    cols--;
  }
  final itemWidth = ((maxWidth - spacing * (cols - 1)) / cols).floorToDouble();
  return (cols: cols, itemWidth: itemWidth);
}

Widget _buildEqualHeightRow(
  List<Widget> slice,
  int cols,
  double itemWidth, {
  required double spacing,
  required WrapAlignment alignment,
}) {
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

MainAxisAlignment _mainAxisAlignment(WrapAlignment alignment) => switch (alignment) {
      WrapAlignment.start => MainAxisAlignment.start,
      WrapAlignment.end => MainAxisAlignment.end,
      WrapAlignment.center => MainAxisAlignment.center,
      WrapAlignment.spaceBetween => MainAxisAlignment.spaceBetween,
      WrapAlignment.spaceAround => MainAxisAlignment.spaceAround,
      WrapAlignment.spaceEvenly => MainAxisAlignment.spaceEvenly,
    };

bool _isSpreadAlignment(WrapAlignment alignment) =>
    alignment == WrapAlignment.spaceBetween ||
    alignment == WrapAlignment.spaceAround ||
    alignment == WrapAlignment.spaceEvenly;

Widget _buildNaturalRow(
  List<Widget> slice,
  double itemWidth, {
  required double spacing,
  required WrapAlignment alignment,
}) {
  final spread = _isSpreadAlignment(alignment);
  return Row(
    mainAxisAlignment: _mainAxisAlignment(alignment),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var j = 0; j < slice.length; j++) ...[
        if (j > 0 && !spread) SizedBox(width: spacing),
        SizedBox(width: itemWidth, child: slice[j]),
      ],
    ],
  );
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

  Widget _buildEqualHeightGrid(double? width, int cols, double itemWidth) {
    if (cols <= 1) return _buildSingleColumn(width);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += cols) {
      final end = (i + cols) > children.length ? children.length : i + cols;
      if (rows.isNotEmpty) rows.add(SizedBox(height: spacing));
      rows.add(_buildEqualHeightRow(
        children.sublist(i, end),
        cols,
        itemWidth,
        spacing: spacing,
        alignment: alignment,
      ));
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
        final (:cols, :itemWidth) = _gridLayout(
          c.maxWidth,
          minItemWidth: minItemWidth,
          spacing: spacing,
          maxColumns: maxColumns,
        );
        final fullWidth = c.maxWidth.isFinite ? c.maxWidth : null;
        if (equalRowHeights && children.isNotEmpty) {
          return _buildEqualHeightGrid(fullWidth, cols, itemWidth);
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
            children: [for (final ch in children) SizedBox(width: itemWidth, child: ch)],
          ),
        );
      },
    );
  }
}

/// Sliver equivalent of [ResponsiveGrid] that emits one horizontal row per
/// [SliverList.builder] index so off-screen card rows stay unmounted until
/// scrolled into the viewport + cacheExtent. Falls back to an eager
/// [SliverToBoxAdapter] when [eager] is true (e.g. `?highlight=<id>`).
class SliverResponsiveGrid extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double maxWidth;
  final double minItemWidth;
  final double spacing;
  final int maxColumns;
  final WrapAlignment alignment;
  final bool equalRowHeights;
  final bool eager;

  const SliverResponsiveGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.maxWidth,
    this.minItemWidth = 260,
    this.spacing = Space.grid,
    this.maxColumns = 3,
    this.alignment = WrapAlignment.start,
    this.equalRowHeights = false,
    this.eager = false,
  });

  Widget _buildRow(BuildContext context, int rowIndex, int cols, double itemWidth) {
    final start = rowIndex * cols;
    final end = (start + cols) > itemCount ? itemCount : start + cols;
    final slice = [for (var i = start; i < end; i++) itemBuilder(context, i)];
    final Widget row;
    if (cols <= 1) {
      row = slice.first;
    } else if (equalRowHeights) {
      row = _buildEqualHeightRow(slice, cols, itemWidth, spacing: spacing, alignment: alignment);
    } else {
      row = _buildNaturalRow(slice, itemWidth, spacing: spacing, alignment: alignment);
    }
    return rowIndex > 0 ? Padding(padding: EdgeInsets.only(top: spacing), child: row) : row;
  }

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final (:cols, :itemWidth) = _gridLayout(
      maxWidth,
      minItemWidth: minItemWidth,
      spacing: spacing,
      maxColumns: maxColumns,
    );
    final rowCount = (itemCount + cols - 1) ~/ cols;
    if (eager) {
      return SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (var r = 0; r < rowCount; r++) _buildRow(context, r, cols, itemWidth)],
        ),
      );
    }
    return SliverList.builder(
      itemCount: rowCount,
      itemBuilder: (context, r) => _buildRow(context, r, cols, itemWidth),
    );
  }
}
