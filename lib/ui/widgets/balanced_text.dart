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

  /// The balanced width for [text] in a box [maxWidth] wide, or null when it
  /// fits on one line (exposed for tests).
  static double? balancedWidth(String text, TextStyle style, double maxWidth, TextDirection dir, TextScaler scaler,
      {int? maxLines}) {
    int lines(double w) {
      final tp = TextPainter(
          text: TextSpan(text: text, style: style), textDirection: dir, textScaler: scaler, maxLines: maxLines)
        ..layout(maxWidth: w);
      // A width that truncates text past [maxLines] counts as too narrow
      // (CodeRabbit on PR #48).
      final n = tp.didExceedMaxLines ? 1 << 20 : tp.computeLineMetrics().length;
      tp.dispose();
      return n;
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

  _RenderBalancedWidthBox(this._text, this._style, this._textDirection, this._textScaler, this._maxLines);

  set text(String value) {
    if (_text == value) return;
    _text = value;
    markNeedsLayout();
  }

  set style(TextStyle value) {
    if (_style == value) return;
    _style = value;
    markNeedsLayout();
  }

  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  set textScaler(TextScaler value) {
    if (_textScaler == value) return;
    _textScaler = value;
    markNeedsLayout();
  }

  set maxLines(int? value) {
    if (_maxLines == value) return;
    _maxLines = value;
    markNeedsLayout();
  }

  double? _targetWidth(double maxWidth) {
    if (!maxWidth.isFinite) return null;
    final w = BalancedText.balancedWidth(_text, _style, maxWidth, _textDirection, _textScaler, maxLines: _maxLines);
    if (w == null) return null;
    return (w + 1).clamp(0.0, maxWidth).toDouble();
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
