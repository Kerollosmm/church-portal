import 'package:church_portal/ui/widgets/balanced_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _style12 = TextStyle(fontSize: 12);
const _ltrMulti = 'aaaa bbbb cccc dddd eeee ffff gggg hhhh i';
const _rtlMulti = 'عيد النيروز (رأس السنة القبطية ١٧٤٤ ش) ومواعيد قداسات الموسم';
const _shortLtr = 'short';
const _shortRtl = 'قصير';

/// Reference implementation allocating a fresh [TextPainter] per probe.
double? _referenceBalancedWidth(_ProbeSpec spec) {
  int lines(double w) {
    final tp = TextPainter(
      text: TextSpan(text: spec.text, style: _style12),
      textDirection: spec.dir,
      textScaler: TextScaler.noScaling,
      maxLines: spec.maxLines,
    )..layout(maxWidth: w);
    final n = tp.didExceedMaxLines ? 1 << 20 : tp.computeLineMetrics().length;
    tp.dispose();
    return n;
  }

  final full = lines(spec.maxWidth);
  if (full <= 1 || full >= 1 << 20) return null;
  var lo = 0.0, hi = spec.maxWidth;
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

class _ProbeSpec {
  final String text;
  final double maxWidth;
  final TextDirection dir;
  final int? maxLines;

  const _ProbeSpec(
    this.text, {
    this.maxWidth = 200,
    this.dir = TextDirection.ltr,
    this.maxLines,
  });

  double? runBalanced() => BalancedText.balancedWidth(
        text,
        _style12,
        maxWidth,
        dir,
        TextScaler.noScaling,
        maxLines: maxLines,
      );
}

Widget _wrapInIntrinsic(
  Widget child, {
  double width = 200,
  TextDirection dir = TextDirection.ltr,
  TextScaler scaler = TextScaler.noScaling,
}) {
  return MediaQuery(
    data: MediaQueryData(textScaler: scaler),
    child: Directionality(
      textDirection: dir,
      child: Center(
        child: SizedBox(
          width: width,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Expanded(child: child)],
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _columnWithTick(int tick, Widget balanced) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [Text('t$tick', style: _style12), balanced],
  );
}

void _testBalancedWidthEquivalence() {
  group('BalancedText.balancedWidth equivalence', () {
    test('matches reference for multi-line LTR and single-line LTR', () {
      const multi = _ProbeSpec(_ltrMulti, maxWidth: 200);
      final actual = multi.runBalanced();
      expect(actual, _referenceBalancedWidth(multi));
      expect(actual, isNotNull);

      const single = _ProbeSpec(_shortLtr, maxWidth: 200);
      expect(single.runBalanced(), isNull);
    });

    test('matches reference for maxLines-truncated and non-truncated text', () {
      const truncated = _ProbeSpec(_ltrMulti, maxWidth: 160, maxLines: 1);
      expect(truncated.runBalanced(), isNull);
      expect(_referenceBalancedWidth(truncated), isNull);

      const fitsInMax = _ProbeSpec(_ltrMulti, maxWidth: 200, maxLines: 4);
      expect(fitsInMax.runBalanced(), _referenceBalancedWidth(fitsInMax));
    });

    test('matches reference for Arabic RTL multi-line and single-line text', () {
      const rtlMulti = _ProbeSpec(_rtlMulti, maxWidth: 200, dir: TextDirection.rtl);
      final actual = rtlMulti.runBalanced();
      expect(actual, _referenceBalancedWidth(rtlMulti));
      expect(actual, isNotNull);

      const rtlSingle = _ProbeSpec(_shortRtl, maxWidth: 200, dir: TextDirection.rtl);
      expect(rtlSingle.runBalanced(), isNull);
    });
  });
}

void _testMemoization() {
  group('_RenderBalancedWidthBox memoization', () {
    testWidgets('IntrinsicHeight computes once across intrinsic, dry, layout, and unchanged rebuilds',
        (tester) async {
      BalancedText.debugBalancedWidthCalls = 0;
      const bt = BalancedText(_ltrMulti, style: _style12);
      await tester.pumpWidget(_wrapInIntrinsic(_columnWithTick(0, bt)));
      expect(BalancedText.debugBalancedWidthCalls, 1);

      final box = tester.renderObject<RenderBox>(find.byType(BalancedText));
      box.getMinIntrinsicHeight(200);
      box.getMaxIntrinsicHeight(200);
      box.getDryLayout(const BoxConstraints.tightFor(width: 200));
      expect(BalancedText.debugBalancedWidthCalls, 1);

      await tester.pumpWidget(_wrapInIntrinsic(_columnWithTick(1, bt)));
      expect(BalancedText.debugBalancedWidthCalls, 1);
    });

    testWidgets('caches single-line null results across rebuilds and ignores non-finite widths',
        (tester) async {
      BalancedText.debugBalancedWidthCalls = 0;
      const bt = BalancedText(_shortLtr, style: _style12);
      await tester.pumpWidget(_wrapInIntrinsic(_columnWithTick(0, bt)));
      expect(BalancedText.debugBalancedWidthCalls, 1);

      final box = tester.renderObject<RenderBox>(find.byType(BalancedText));
      expect(box.getMaxIntrinsicHeight(double.infinity), greaterThan(0));
      expect(box.getMinIntrinsicHeight(double.infinity), greaterThan(0));
      box.getDryLayout(const BoxConstraints());
      expect(BalancedText.debugBalancedWidthCalls, 1);

      await tester.pumpWidget(_wrapInIntrinsic(_columnWithTick(1, bt)));
      expect(BalancedText.debugBalancedWidthCalls, 1);
    });
  });
}

Future<void> _expectRecompute(WidgetTester tester, Widget tree) async {
  final before = BalancedText.debugBalancedWidthCalls;
  await tester.pumpWidget(tree);
  expect(BalancedText.debugBalancedWidthCalls, before + 1);
}

void _testCacheInvalidation() {
  group('_RenderBalancedWidthBox cache invalidation', () {
    testWidgets('recomputes when text, style, or textDirection changes', (tester) async {
      BalancedText.debugBalancedWidthCalls = 0;
      await tester.pumpWidget(_wrapInIntrinsic(const BalancedText(_ltrMulti, style: _style12)));
      expect(BalancedText.debugBalancedWidthCalls, 1);

      await _expectRecompute(tester, _wrapInIntrinsic(const BalancedText(_rtlMulti, style: _style12)));
      const style16 = TextStyle(fontSize: 16);
      await _expectRecompute(tester, _wrapInIntrinsic(const BalancedText(_rtlMulti, style: style16)));
      await _expectRecompute(
        tester,
        _wrapInIntrinsic(const BalancedText(_rtlMulti, style: style16), dir: TextDirection.rtl),
      );
    });

    testWidgets('recomputes when textScaler, maxLines, or constraint maxWidth changes', (tester) async {
      BalancedText.debugBalancedWidthCalls = 0;
      await tester.pumpWidget(_wrapInIntrinsic(const BalancedText(_ltrMulti, style: _style12)));
      expect(BalancedText.debugBalancedWidthCalls, 1);

      const scale15 = TextScaler.linear(1.5);
      await _expectRecompute(
        tester,
        _wrapInIntrinsic(const BalancedText(_ltrMulti, style: _style12), scaler: scale15),
      );
      await _expectRecompute(
        tester,
        _wrapInIntrinsic(const BalancedText(_ltrMulti, style: _style12, maxLines: 2), scaler: scale15),
      );
      await _expectRecompute(
        tester,
        _wrapInIntrinsic(
          const BalancedText(_ltrMulti, style: _style12, maxLines: 2),
          scaler: scale15,
          width: 150,
        ),
      );
    });
  });
}

void main() {
  _testBalancedWidthEquivalence();
  _testMemoization();
  _testCacheInvalidation();
}
