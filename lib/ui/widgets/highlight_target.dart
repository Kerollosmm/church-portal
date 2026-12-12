import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/motion_env.dart';
import '../../core/theme.dart';

/// Wraps a destination card or section targeted by `?highlight=<id>`.
///
/// When [highlighted] is true, scrolls itself into view and applies a brief
/// warm accent ring/tint that fades away automatically.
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
  bool _active = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.highlighted) _trigger();
  }

  @override
  void didUpdateWidget(covariant HighlightTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted && !oldWidget.highlighted) {
      _trigger();
    } else if (!widget.highlighted && oldWidget.highlighted) {
      _clear();
    }
  }

  bool _skipAnimation(BuildContext context) => MotionEnv.isTest || MediaQuery.disableAnimationsOf(context);

  void _trigger() {
    _timer?.cancel();
    _active = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        duration: _skipAnimation(context) ? Duration.zero : const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0.2,
      );
    });
    _timer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _active = false);
    });
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    if (_active) setState(() => _active = false);
  }

  @override
  void dispose() {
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
