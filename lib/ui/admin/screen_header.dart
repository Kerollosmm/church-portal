import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Shared centered max-width for single-column admin list and settings pages.
const double kAdminMaxWidth = 800;

/// Wider centered max-width for admin list pages that display a 2–3 column desktop grid.
const double kAdminGridMaxWidth = 1160;

/// Computes equal horizontal padding so content inside a full-width scroll
/// view is centered at [maxWidth] while keeping pointer/wheel scrolling and
/// the scrollbar at the full viewport edges.
double adminHorizontalInset(double viewportWidth, {double maxWidth = kAdminMaxWidth}) =>
    viewportWidth > maxWidth ? (viewportWidth - maxWidth) / 2 : 0;

/// Full-width [CustomScrollView] that centers each sliver at [maxWidth] via
/// horizontal [SliverPadding], so scrolling over the side margins works and the
/// scrollbar stays at the window edge.
class AdminCenteredScrollView extends StatelessWidget {
  final List<Widget> slivers;
  final double maxWidth;
  const AdminCenteredScrollView({
    super.key,
    required this.slivers,
    this.maxWidth = kAdminMaxWidth,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final inset = adminHorizontalInset(constraints.maxWidth, maxWidth: maxWidth);
          final padded = inset > 0
              ? [
                  for (final s in slivers)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      sliver: s,
                    ),
                ]
              : slivers;
          return CustomScrollView(slivers: padded);
        },
      );
}

/// Centers a non-scroll admin box widget at [maxWidth] so wide desktop
/// viewports do not leave an awkward empty gap between leading text and
/// trailing actions. For scroll views, use [AdminCenteredScrollView] or
/// [adminHorizontalInset] so the scroll area spans the full viewport width.
class AdminMaxWidth extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const AdminMaxWidth({
    super.key,
    required this.child,
    this.maxWidth = kAdminMaxWidth,
  });

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

/// Screen title + one-line help header shown at the top of every admin screen (P2-19).
class AdminScreenHeader extends StatelessWidget {
  final String title;
  final String help;
  final EdgeInsetsGeometry padding;
  final Widget? trailing;

  const AdminScreenHeader({
    super.key,
    required this.title,
    this.help = '',
    this.padding = EdgeInsets.zero,
    this.trailing,
  });

  Widget _titleColumn(BuildContext context) {
    final pal = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title.isNotEmpty) ...[
          Text(
            title,
            key: const Key('screen-title'),
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: pal.primary,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              width: 48,
              height: 2,
              decoration: BoxDecoration(
                color: pal.ornament.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
        if (help.isNotEmpty) ...[
          if (title.isNotEmpty) const SizedBox(height: 6),
          Text(
            help,
            key: const Key('screen-help'),
            style: TextStyle(color: pal.muted, height: 1.45),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasText = title.isNotEmpty || help.isNotEmpty;
    if (!hasText && trailing == null) return const SizedBox.shrink();
    if (!hasText) {
      return Padding(
        padding: padding,
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: trailing,
        ),
      );
    }
    final textBlock = _titleColumn(context);
    if (trailing == null) {
      return Padding(padding: padding, child: textBlock);
    }
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 360 || textScale >= 1.4) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                textBlock,
                const SizedBox(height: 10),
                Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: textBlock),
              const SizedBox(width: 12),
              trailing!,
            ],
          );
        },
      ),
    );
  }
}

/// Toolbar action to enter bulk selection mode with a 48 px hit target.
class BulkSelectButton extends StatelessWidget {
  final VoidCallback? onPressed;
  const BulkSelectButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final label = context.tr('selectItems');
    return IconButton(
      tooltip: label,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      icon: const Icon(Icons.checklist_rounded),
      onPressed: onPressed,
    );
  }
}

/// Accessible 48×48 checkbox for bulk-selectable rows.
class BulkRowCheckbox extends StatelessWidget {
  final bool value;
  final String semanticLabel;
  final ValueChanged<bool?>? onChanged;
  const BulkRowCheckbox({
    super.key,
    required this.value,
    required this.semanticLabel,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Checkbox(
            value: value,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            semanticLabel: semanticLabel,
            onChanged: onChanged,
          ),
        ),
      );
}

/// Pinned action bar shown while bulk selection mode is active.
class BulkSelectionBar extends StatelessWidget {
  final int selectedCount;
  final int totalCount;
  final bool busy;
  final FocusNode? selectAllFocusNode;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onCancel;
  final List<Widget> actions;

  const BulkSelectionBar({
    super.key,
    required this.selectedCount,
    required this.totalCount,
    required this.busy,
    this.selectAllFocusNode,
    required this.onToggleSelectAll,
    required this.onCancel,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final allSelected = totalCount > 0 && selectedCount == totalCount;
    final bool? selectAllValue = allSelected ? true : (selectedCount > 0 ? null : false);
    return Material(
      key: const Key('bulk-selection-bar'),
      color: context.pal.surface,
      elevation: 0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: Checkbox(
                              key: const Key('bulk-select-all'),
                              focusNode: selectAllFocusNode,
                              value: selectAllValue,
                              tristate: true,
                              materialTapTargetSize: MaterialTapTargetSize.padded,
                              semanticLabel: context.tr(allSelected ? 'deselectAll' : 'selectAll'),
                              onChanged: busy || totalCount == 0
                                  ? null
                                  : (_) => onToggleSelectAll(),
                            ),
                          ),
                        ),
                        Flexible(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: busy || totalCount == 0 ? null : onToggleSelectAll,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                              child: Text(
                                context.tr('selectedCount', {'n': '$selectedCount'}),
                                key: const Key('bulk-selected-count'),
                                style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.ink),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ...actions,
                  TextButton.icon(
                    key: const Key('bulk-cancel'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    onPressed: busy ? null : onCancel,
                    icon: const Icon(Icons.close, size: 18),
                    label: Text(context.tr('cancel')),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: context.pal.ornament.withValues(alpha: 0.4)),
        ],
      ),
    );
  }
}
