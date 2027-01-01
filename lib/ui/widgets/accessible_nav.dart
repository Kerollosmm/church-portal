import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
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
  final String? routeLocation;
  final List<PopupMenuEntry<String>> Function(BuildContext) itemBuilder;
  final ValueChanged<String> onSelected;
  final Key buttonKey;
  const AccessibleServicesMenu({
    super.key,
    required this.label,
    required this.selected,
    this.routeLocation,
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
  int _openSeq = 0;
  int _dismissedSeq = 0;
  Route<dynamic>? _openRoute;
  NavigatorState? _openNavigator;
  GoRouter? _goRouter;
  String? _lastRouterLocation;

  void _setOpen(bool value) {
    if (mounted && _open != value) {
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        _open = value;
      } else {
        setState(() => _open = value);
      }
    } else {
      _open = value;
    }
  }

  void _removeRouteSafely(Route<dynamic>? route, NavigatorState? nav, {required bool immediate}) {
    if (route is! PopupRoute || nav == null || !nav.mounted || !route.isActive) return;

    void perform() {
      if (!nav.mounted || !route.isActive || route.navigator != nav) return;
      nav.removeRoute(route);
    }

    if (immediate && SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      perform();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => perform());
    }
  }

  void _removeOpenRoute({required bool immediate}) {
    final route = _openRoute;
    final nav = _openNavigator;
    _openRoute = null;
    _openNavigator = null;
    _removeRouteSafely(route, nav, immediate: immediate);
  }

  void _dismissOpenMenu({required bool immediate}) {
    _dismissedSeq = _openSeq;
    _setOpen(false);
    _removeOpenRoute(immediate: immediate);
  }

  void _handlePopupAttach(int epoch, PopupRoute<dynamic> route, NavigatorState? nav) {
    if (!mounted || epoch != _openSeq || _dismissedSeq == epoch) {
      _removeRouteSafely(route, nav, immediate: false);
      return;
    }
    _openRoute = route;
    _openNavigator = nav;
  }

  bool get _hasPendingOrOpenMenu => _open || _openRoute != null || _dismissedSeq < _openSeq;

  void _onRouterChanged() {
    final nextLocation = _goRouter?.routerDelegate.currentConfiguration.uri.toString();
    final changed = nextLocation != _lastRouterLocation;
    _lastRouterLocation = nextLocation;
    if (changed && _hasPendingOrOpenMenu) {
      _dismissOpenMenu(immediate: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (!identical(_goRouter, router)) {
      _goRouter?.routerDelegate.removeListener(_onRouterChanged);
      _goRouter = router;
      _lastRouterLocation = router?.routerDelegate.currentConfiguration.uri.toString();
      router?.routerDelegate.addListener(_onRouterChanged);
    }
  }

  @override
  void didUpdateWidget(covariant AccessibleServicesMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeLocation != widget.routeLocation && _hasPendingOrOpenMenu) {
      _dismissOpenMenu(immediate: false);
    }
  }

  @override
  void deactivate() {
    if (_hasPendingOrOpenMenu) {
      _dismissedSeq = _openSeq;
      _open = false;
      _removeOpenRoute(immediate: false);
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _goRouter?.routerDelegate.removeListener(_onRouterChanged);
    _goRouter = null;
    _dismissedSeq = _openSeq;
    _removeOpenRoute(immediate: false);
    super.dispose();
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
          popUpAnimationStyle: AnimationStyle.noAnimation,
          onOpened: () {
            if (_dismissedSeq < _openSeq) _setOpen(true);
          },
          onCanceled: () {
            _dismissedSeq = _openSeq;
            _openRoute = null;
            _openNavigator = null;
            _setOpen(false);
          },
          onSelected: (value) {
            _dismissedSeq = _openSeq;
            _openRoute = null;
            _openNavigator = null;
            _setOpen(false);
            widget.onSelected(value);
          },
          position: PopupMenuPosition.under,
          itemBuilder: (menuContext) {
            final openingEpoch = ++_openSeq;
            return [
              _PopupRouteTracker(
                onAttach: (route, nav) => _handlePopupAttach(openingEpoch, route, nav),
              ),
              ...widget.itemBuilder(menuContext),
            ];
          },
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

class _PopupRouteTracker extends PopupMenuEntry<String> {
  final void Function(PopupRoute<dynamic> route, NavigatorState? nav) onAttach;
  const _PopupRouteTracker({required this.onAttach});

  @override
  double get height => 0;

  @override
  bool represents(String? value) => false;

  @override
  State<_PopupRouteTracker> createState() => _PopupRouteTrackerState();
}

class _PopupRouteTrackerState extends State<_PopupRouteTracker> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PopupRoute) {
      widget.onAttach(route, Navigator.maybeOf(context));
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
