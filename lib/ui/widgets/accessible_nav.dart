import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'golden.dart';

/// Focusable parish seal tab link to Home (WCAG 2.1.1 / 2.4.7, ADR-205).
/// Replaces pointer-only GestureDetector so keyboard users can tab to and
/// activate the logo link with a visible focus outline.
class SealTabHomeLink extends StatefulWidget {
  final double width;
  final double height;
  final double? maxSealWidth;
  final VoidCallback onTap;
  const SealTabHomeLink({
    super.key,
    required this.width,
    required this.height,
    this.maxSealWidth,
    required this.onTap,
  });

  @override
  State<SealTabHomeLink> createState() => _SealTabHomeLinkState();
}

class _SealTabHomeLinkState extends State<SealTabHomeLink> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final radius = BorderRadius.vertical(bottom: Radius.circular(widget.width * 0.24));
    final label = '${context.tr('logoLabel')} — ${context.tr('home')}';
    return Semantics(
      container: true,
      link: true,
      linkUrl: Uri.parse('/'),
      label: label,
      onTap: widget.onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('sealTabHome'),
          onTap: widget.onTap,
          borderRadius: radius,
          onFocusChange: (focused) {
            if (mounted && _focused != focused) setState(() => _focused = focused);
          },
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: _focused ? Border.all(color: pal.onPrimaryAccent, width: 2.5) : null,
            ),
            child: SealTab(width: widget.width, height: widget.height, maxSealWidth: widget.maxSealWidth),
          ),
        ),
      ),
    );
  }
}

/// Desktop navigation entry with semantic selected state and a visible
/// keyboard focus indicator (WCAG 2.4.7 / 4.1.2, ADR-205).
class AccessibleNavLabel extends StatelessWidget {
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback? onTap;
  final bool caret;
  final bool focused;
  const AccessibleNavLabel({
    super.key,
    required this.label,
    required this.selected,
    required this.color,
    this.onTap,
    this.caret = false,
    this.focused = false,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final text = Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: color, fontSize: 14)),
      if (caret) ExcludeSemantics(child: Icon(Icons.expand_more_rounded, size: 17, color: pal.goldText)),
    ]);
    final borderWidth = focused ? 2.0 : (selected ? 1.5 : 0.0);
    final decorated = Container(
      padding: EdgeInsets.symmetric(horizontal: 10 - borderWidth, vertical: 6 - borderWidth),
      decoration: BoxDecoration(
        color: selected
            ? (pal.dark ? (pal.barEdge ?? pal.primary).withValues(alpha: 0.34) : pal.primary.withValues(alpha: 0.14))
            : null,
        borderRadius: BorderRadius.circular(999),
        border: focused
            ? Border.all(color: pal.primary, width: 2)
            : (selected ? Border.all(color: pal.selectedChipBorder, width: 1.5) : null),
      ),
      child: text,
    );
    if (onTap == null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Center(
          widthFactor: 1.0,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: decorated),
        ),
      );
    }
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: onTap,
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(color),
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 2)),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused) ? BorderSide(color: pal.primary, width: 2) : BorderSide.none,
          ),
        ),
        child: decorated,
      ),
    );
  }
}

/// Accessible desktop "Church services" menu trigger exposing expanded and
/// selected semantics plus a visible keyboard focus ring (ADR-205).
class AccessibleServicesMenu extends StatefulWidget {
  final String label;
  final bool selected;
  final List<PopupMenuEntry<String>> Function(BuildContext) itemBuilder;
  final ValueChanged<String> onSelected;
  final Key buttonKey;
  const AccessibleServicesMenu({
    super.key,
    required this.label,
    required this.selected,
    required this.itemBuilder,
    required this.onSelected,
    this.buttonKey = const Key('servicesMenuButton'),
  });

  @override
  State<AccessibleServicesMenu> createState() => _AccessibleServicesMenuState();
}

class _AccessibleServicesMenuState extends State<AccessibleServicesMenu> {
  bool _open = false;
  bool _focused = false;

  void _setOpen(bool value) {
    if (mounted && _open != value) setState(() => _open = value);
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Semantics(
      expanded: _open,
      selected: widget.selected,
      child: Focus(
        skipTraversal: true,
        onFocusChange: (focused) {
          if (mounted && _focused != focused) setState(() => _focused = focused);
        },
        child: PopupMenuButton<String>(
          key: widget.buttonKey,
          tooltip: widget.label,
          onOpened: () => _setOpen(true),
          onCanceled: () => _setOpen(false),
          onSelected: (value) {
            _setOpen(false);
            widget.onSelected(value);
          },
          position: PopupMenuPosition.under,
          itemBuilder: widget.itemBuilder,
          child: AccessibleNavLabel(
            label: widget.label,
            selected: widget.selected,
            color: widget.selected ? pal.primary : pal.ink,
            caret: true,
            focused: _focused,
          ),
        ),
      ),
    );
  }
}
