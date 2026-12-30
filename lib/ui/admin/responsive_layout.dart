import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Breakpoint matching narrow admin viewports (phones and compact panes).
const double kAdminNarrowBreakpoint = 600;

/// Text scale above which horizontal admin rows stack vertically to prevent
/// Arabic RTL label squeezing and RenderFlex overflow.
const double kAdminStackedTextScale = 1.3;

/// Returns `true` when the admin viewport is narrow (`< 600px`) or scaled
/// above `1.3x` text size.
bool isAdminNarrow(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  final textScale = MediaQuery.textScalerOf(context).scale(1);
  return width < kAdminNarrowBreakpoint || textScale > kAdminStackedTextScale;
}

/// Viewport-clamped, vertically scrollable wrapper for admin `AlertDialog`
/// bodies so content never overflows horizontally on 320px–390px screens or
/// vertically when the mobile software keyboard rises.
class AdminResponsiveDialog extends StatelessWidget {
  final double maxWidth;
  final Widget child;

  const AdminResponsiveDialog({
    super.key,
    this.maxWidth = 480,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final clampedWidth = math.min(maxWidth, math.max(0.0, viewportWidth - 48));
    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: clampedWidth),
        child: SizedBox(width: clampedWidth, child: child),
      ),
    );
  }
}

/// Renders [children] side by side when the viewport is at least 600px wide
/// and text scale is at most 1.3x; otherwise stacks them vertically at full
/// width with [verticalSpacing] between items.
class AdminResponsiveRow extends StatelessWidget {
  final List<Widget> children;

  /// Optional per-child flex values for the wide horizontal layout. When
  /// `null`, every child is wrapped in `Expanded`. When non-null, a `null`
  /// entry keeps that child at its intrinsic width.
  final List<int?>? flexes;
  final double horizontalSpacing;
  final double verticalSpacing;
  final CrossAxisAlignment rowCrossAxisAlignment;

  const AdminResponsiveRow({
    super.key,
    required this.children,
    this.flexes,
    this.horizontalSpacing = 8,
    this.verticalSpacing = 8,
    this.rowCrossAxisAlignment = CrossAxisAlignment.center,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    if (isAdminNarrow(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(height: verticalSpacing),
            children[i],
          ],
        ],
      );
    }
    return Row(
      crossAxisAlignment: rowCrossAxisAlignment,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(width: horizontalSpacing),
          _wrapWideChild(i, children[i]),
        ],
      ],
    );
  }

  Widget _wrapWideChild(int index, Widget child) {
    if (flexes == null) return Expanded(child: child);
    final flex = index < flexes!.length ? flexes![index] : 1;
    if (flex == null) return child;
    return Expanded(flex: flex, child: child);
  }
}

/// Keeps a tab child mounted in a [TabBarView] once visited so off-screen form
/// fields and validators preserve their state across tab switches.
class AdminKeepAliveTab extends StatefulWidget {
  final Widget child;
  const AdminKeepAliveTab({super.key, required this.child});

  @override
  State<AdminKeepAliveTab> createState() => _AdminKeepAliveTabState();
}

class _AdminKeepAliveTabState extends State<AdminKeepAliveTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Pinned [SliverPersistentHeaderDelegate] for a [TabBar] whose height scales
/// with text size so tabs never clip or overflow at 200% text scale.
class AdminPinnedTabBarDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;

  const AdminPinnedTabBarDelegate({required this.height, required this.child});

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      SizedBox.expand(child: child);

  @override
  bool shouldRebuild(covariant AdminPinnedTabBarDelegate oldDelegate) =>
      oldDelegate.height != height || oldDelegate.child != child;
}

/// Specification for a single tab inside [adminPinnedTabBarHeader].
class AdminTabSpec {
  final Key key;
  final String label;
  const AdminTabSpec(this.key, this.label);
}

/// Builds a pinned [SliverPersistentHeader] containing a theme-aware [TabBar]
/// whose height scales with text size and switches to horizontal scrolling on
/// narrow (`< 360px`) or scaled (`> 1.3x`) viewports.
SliverPersistentHeader adminPinnedTabBarHeader(
  BuildContext context, {
  required TabController controller,
  required List<AdminTabSpec> tabs,
  required Color backgroundColor,
  required Color labelColor,
  required Color unselectedLabelColor,
  required Color indicatorColor,
}) {
  final textScale = MediaQuery.textScalerOf(context).scale(1);
  final height = math.max(48.0, 24.0 * textScale + 20.0);
  final scrollable =
      MediaQuery.sizeOf(context).width < 360 * math.max(1.0, textScale) || textScale > kAdminStackedTextScale;
  return SliverPersistentHeader(
    pinned: true,
    delegate: AdminPinnedTabBarDelegate(
      height: height,
      child: Material(
        color: backgroundColor,
        child: TabBar(
          controller: controller,
          isScrollable: scrollable,
          tabAlignment: scrollable ? TabAlignment.start : TabAlignment.fill,
          labelColor: labelColor,
          unselectedLabelColor: unselectedLabelColor,
          indicatorColor: indicatorColor,
          indicatorWeight: 3,
          labelPadding: const EdgeInsets.symmetric(horizontal: 10),
          tabs: [
            for (final t in tabs)
              SizedBox(
                key: t.key,
                height: height,
                child: Center(
                  child: Text(t.label, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
