import 'package:church_portal/core/semantics_scroll_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SemanticsScrollTracker', () {
    test('records scroll offsets and ignores empty IDs', () {
      final tracker = SemanticsScrollTracker();
      expect(tracker.trackedCount, 0);

      tracker.recordScroll('', top: 120, left: 10);
      expect(tracker.trackedCount, 0);

      tracker.recordScroll('flt-semantic-node-1', top: 240, left: 0);
      expect(tracker.trackedCount, 1);
    });

    test('clamps negative overscroll values to 0', () {
      final tracker = SemanticsScrollTracker();
      tracker.recordScroll('node-1', top: -18.5, left: -4.0);

      expect(
        tracker.offsetToRestore('node-1', currentTop: 0, currentLeft: 0),
        isNull,
      );
    });

    test('returns saved offset when DOM resets scrollTop to 0 after saved.top > 0', () {
      final tracker = SemanticsScrollTracker();
      tracker.recordScroll('node-1', top: 320, left: 0);

      final restore = tracker.offsetToRestore('node-1', currentTop: 0, currentLeft: 0);
      expect(restore, isNotNull);
      expect(restore!.top, 320);
      expect(restore.left, 0);
    });

    test('returns null when user genuinely scrolled back to 0', () {
      final tracker = SemanticsScrollTracker();
      tracker.recordScroll('node-1', top: 320, left: 0);
      tracker.recordScroll('node-1', top: 0, left: 0);

      expect(
        tracker.offsetToRestore('node-1', currentTop: 0, currentLeft: 0),
        isNull,
      );
    });

    test('returns null when currentTop > 0 and no horizontal reset occurred', () {
      final tracker = SemanticsScrollTracker();
      tracker.recordScroll('node-1', top: 320, left: 0);

      expect(
        tracker.offsetToRestore('node-1', currentTop: 280, currentLeft: 0),
        isNull,
      );
    });

    test('handles horizontal scrollLeft independently', () {
      final tracker = SemanticsScrollTracker();
      tracker.recordScroll('node-h', top: 0, left: 145);

      final restore = tracker.offsetToRestore('node-h', currentTop: 0, currentLeft: 0);
      expect(restore, isNotNull);
      expect(restore!.top, 0);
      expect(restore.left, 145);

      // Still scrolled horizontally -> no restore needed.
      expect(
        tracker.offsetToRestore('node-h', currentTop: 0, currentLeft: 100),
        isNull,
      );
    });

    test('pruneDisconnected clears removed element ID and clear resets trackedCount', () {
      final tracker = SemanticsScrollTracker();
      tracker.recordScroll('node-1', top: 100, left: 0);
      tracker.recordScroll('node-2', top: 200, left: 0);
      expect(tracker.trackedCount, 2);

      tracker.pruneDisconnected('node-1');
      expect(tracker.trackedCount, 1);
      expect(tracker.offsetToRestore('node-1', currentTop: 0, currentLeft: 0), isNull);
      expect(tracker.offsetToRestore('node-2', currentTop: 0, currentLeft: 0), isNotNull);

      tracker.clear();
      expect(tracker.trackedCount, 0);
      expect(tracker.offsetToRestore('node-2', currentTop: 0, currentLeft: 0), isNull);
    });
  });

  test('stub installWebSemanticsScrollGuard and disposeWebSemanticsScrollGuard are safe no-ops', () {
    installWebSemanticsScrollGuard();
    disposeWebSemanticsScrollGuard();
    installWebSemanticsScrollGuard();
    disposeWebSemanticsScrollGuard();
  });
}
