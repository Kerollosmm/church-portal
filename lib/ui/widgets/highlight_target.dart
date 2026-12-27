import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../../core/motion_env.dart';
import '../../core/theme.dart';

/// Wraps a destination card or section targeted by `?highlight=<id>`.
///
/// When [highlighted] is true, scrolls itself into view and applies a brief
/// warm accent ring/tint that fades away automatically. Re-scrolls when
/// late-loading upper sections expand the scrollable extent during the active
/// window unless the user scrolls manually.
class HighlightTarget extends StatefulWidget {
  final bool highlighted;
  final Widget child;
  final BorderRadius borderRadius;

  const HighlightTarget({
    super.key,
    required this.highlighted,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });

  @override
  State<HighlightTarget> createState() => _HighlightTargetState();
}

class _HighlightTargetState extends State<HighlightTarget> {
  static const int _maxRescrolls = 6, _maxTicks = 15; // 15 * 200ms = 3s active window
  bool _active = false, _userScrolled = false, _scrollScheduled = false;
  int _rescrollCount = 0, _ticks = 0;
  double? _lastMaxExtent;
  ScrollPosition? _scrollPosition;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.highlighted) _trigger();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachScrollPosition();
  }

  @override
  void didUpdateWidget(covariant HighlightTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted && !oldWidget.highlighted) {
      _trigger();
      _attachScrollPosition();
    } else if (!widget.highlighted && oldWidget.highlighted) {
      _clear();
    }
  }

  void _detachScrollPosition() {
    _scrollPosition?.removeListener(_onScrollPositionChanged);
    _scrollPosition = null;
    _lastMaxExtent = null;
  }

  void _attachScrollPosition() {
    if (!_active) {
      _detachScrollPosition();
      return;
    }
    final next = Scrollable.maybeOf(context)?.position;
    if (next == _scrollPosition) return;
    _scrollPosition?.removeListener(_onScrollPositionChanged);
    _scrollPosition = next;
    _lastMaxExtent = next != null && next.hasContentDimensions ? next.maxScrollExtent : null;
    _scrollPosition?.addListener(_onScrollPositionChanged);
  }

  void _onScrollPositionChanged() {
    if (_active && _scrollPosition?.userScrollDirection != ScrollDirection.idle) _userScrolled = true;
  }

  void _onTick(Timer timer) {
    if (!mounted) { timer.cancel(); return; }
    if (++_ticks >= _maxTicks) {
      timer.cancel();
      _detachScrollPosition();
      setState(() => _active = false);
      return;
    }
    _attachScrollPosition();
    final pos = _scrollPosition;
    if (_userScrolled || pos == null || !pos.hasContentDimensions) return;
    if (pos.userScrollDirection != ScrollDirection.idle) { _userScrolled = true; return; }
    final current = pos.maxScrollExtent, prev = _lastMaxExtent;
    _lastMaxExtent = current;
    if (prev != null && (current - prev).abs() > 24 && _rescrollCount < _maxRescrolls) {
      _rescrollCount++;
      _scheduleEnsureVisible();
    }
  }

  bool _skipAnimation(BuildContext context) => MotionEnv.isTest || MediaQuery.disableAnimationsOf(context);

  void _scheduleEnsureVisible() {
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_active || _userScrolled) return;
      _attachScrollPosition();
      if (_scrollPosition?.hasContentDimensions ?? false) _lastMaxExtent = _scrollPosition!.maxScrollExtent;
      Scrollable.ensureVisible(
        context,
        duration: _skipAnimation(context) ? Duration.zero : const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0.2,
      );
    });
  }

  void _trigger() {
    _timer?.cancel();
    _active = true; _userScrolled = false; _rescrollCount = 0; _ticks = 0;
    _scheduleEnsureVisible();
    _timer = Timer.periodic(const Duration(milliseconds: 200), _onTick);
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    _detachScrollPosition();
    if (_active) setState(() => _active = false);
  }

  @override
  void dispose() {
    _detachScrollPosition();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.highlighted && !_active) return widget.child;
    final pal = context.pal;
    final duration = _skipAnimation(context) ? Duration.zero : const Duration(milliseconds: 350);
    return AnimatedContainer(
      key: widget.highlighted ? const Key('highlighted-target') : null,
      duration: duration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        color: _active ? pal.ornament.withValues(alpha: 0.14) : Colors.transparent,
        border: Border.all(
          color: _active ? pal.primary.withValues(alpha: 0.65) : Colors.transparent,
          width: 2,
        ),
      ),
      child: widget.child,
    );
  }
}
