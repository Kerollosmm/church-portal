import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:material_ui/material_ui.dart';

/// A [Text] whose wrapped lines are balanced (ADR-054): it takes the
/// narrowest width that still needs no more lines than the full width does,
/// so the last line is never a lone word. One line: a plain [Text].
class BalancedText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int? maxLines;
  const BalancedText(this.text, {super.key, this.style, this.maxLines});

  /// Number of [balancedWidth] computations performed (debug/test builds only).
  @visibleForTesting
  static int debugBalancedWidthCalls = 0;

  /// The balanced width for [text] in a box [maxWidth] wide, or null when it
  /// fits on one line (exposed for tests).
  static double? balancedWidth(String text, TextStyle style, double maxWidth, TextDirection dir, TextScaler scaler,
      {int? maxLines}) {
    assert(() {
      debugBalancedWidthCalls++;
      return true;
    }());
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: dir,
      textScaler: scaler,
      maxLines: maxLines,
    );
    try {
      int lines(double w) {
        tp.layout(maxWidth: w);
        // A width that truncates text past [maxLines] counts as too narrow
        // (CodeRabbit on PR #48).
        return tp.didExceedMaxLines ? 1 << 20 : tp.computeLineMetrics().length;
      }

      final full = lines(maxWidth);
      if (full <= 1 || full >= 1 << 20) return null;
      var lo = 0.0, hi = maxWidth;
      for (var i = 0; i < 14 && hi - lo > 1; i++) {
        final mid = (lo + hi) / 2;
        if (lines(mid) <= full) {
          hi = mid;
        } else {
          lo = mid;
        }
      }
      return hi;
    } finally {
      tp.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final effective = DefaultTextStyle.of(context).style.merge(style);
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    return _BalancedWidthBox(
      text: text,
      style: effective,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: maxLines,
      child: Text(text, style: style, maxLines: maxLines, overflow: overflow),
    );
  }
}

/// Render-object wrapper for [BalancedText] so it can tighten its child to the
/// balanced line width during layout without using [LayoutBuilder] (which
/// throws when measured inside [IntrinsicHeight] / [IntrinsicWidth]).
class _BalancedWidthBox extends SingleChildRenderObjectWidget {
  final String text;
  final TextStyle style;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final int? maxLines;

  const _BalancedWidthBox({
    required this.text,
    required this.style,
    required this.textDirection,
    required this.textScaler,
    required this.maxLines,
    required super.child,
  });

  @override
  _RenderBalancedWidthBox createRenderObject(BuildContext context) =>
      _RenderBalancedWidthBox(text, style, textDirection, textScaler, maxLines);

  @override
  void updateRenderObject(BuildContext context, _RenderBalancedWidthBox renderObject) {
    renderObject
      ..text = text
      ..style = style
      ..textDirection = textDirection
      ..textScaler = textScaler
      ..maxLines = maxLines;
  }
}

class _RenderBalancedWidthBox extends RenderProxyBox {
  String _text;
  TextStyle _style;
  TextDirection _textDirection;
  TextScaler _textScaler;
  int? _maxLines;

  double? _cachedMaxWidth;
  double? _cachedTargetWidth;

  _RenderBalancedWidthBox(this._text, this._style, this._textDirection, this._textScaler, this._maxLines);

  void _invalidateCache() {
    _cachedMaxWidth = null;
    _cachedTargetWidth = null;
  }

  set text(String value) {
    if (_text == value) return;
    _text = value;
    _invalidateCache();
    markNeedsLayout();
  }

  set style(TextStyle value) {
    if (_style == value) return;
    _style = value;
    _invalidateCache();
    markNeedsLayout();
  }

  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    _invalidateCache();
    markNeedsLayout();
  }

  set textScaler(TextScaler value) {
    if (_textScaler == value) return;
    _textScaler = value;
    _invalidateCache();
    markNeedsLayout();
  }

  set maxLines(int? value) {
    if (_maxLines == value) return;
    _maxLines = value;
    _invalidateCache();
    markNeedsLayout();
  }

  double? _targetWidth(double maxWidth) {
    if (!maxWidth.isFinite) return null;
    if (_cachedMaxWidth == maxWidth) return _cachedTargetWidth;
    final w = BalancedText.balancedWidth(_text, _style, maxWidth, _textDirection, _textScaler, maxLines: _maxLines);
    _cachedMaxWidth = maxWidth;
    _cachedTargetWidth = w == null ? null : (w + 1).clamp(0.0, maxWidth).toDouble();
    return _cachedTargetWidth;
  }

  BoxConstraints _childConstraintsFor(BoxConstraints constraints) {
    final targetW = constraints.hasBoundedWidth ? _targetWidth(constraints.maxWidth) : null;
    if (targetW == null) return constraints;
    return constraints.tighten(width: targetW.clamp(constraints.minWidth, constraints.maxWidth).toDouble());
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return child.getDryLayout(_childConstraintsFor(constraints));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_childConstraintsFor(constraints), parentUsesSize: true);
    size = child.size;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final child = this.child;
    if (child == null) return 0.0;
    final targetW = _targetWidth(width);
    return child.getMinIntrinsicHeight(targetW ?? width);
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final child = this.child;
    if (child == null) return 0.0;
    final targetW = _targetWidth(width);
    return child.getMaxIntrinsicHeight(targetW ?? width);
  }
}
