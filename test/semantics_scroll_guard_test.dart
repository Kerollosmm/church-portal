import 'dart:io';

import 'package:church_portal/core/semantics_scroll_guard.dart';
import 'package:flutter_test/flutter_test.dart';

String _functionBody(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: 'Missing $signature');
  final end = source.indexOf('\n}\n', start);
  return end > start ? source.substring(start, end + 2) : source.substring(start);
}

void _registerTrackerCoreTests() {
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
}

void _registerTrackerCleanupTests() {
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
}

void _registerTrackerTests() {
  group('SemanticsScrollTracker', () {
    _registerTrackerCoreTests();
    _registerTrackerCleanupTests();
  });
}

void _registerWebGuardContractTests() {
  group('semantics_scroll_guard_web DOM performance contracts', () {
    late String source;

    setUpAll(() {
      source = File('lib/core/semantics_scroll_guard_web.dart').readAsStringSync();
    });

    test('eliminates :scope > selector queries in favor of direct child traversal', () {
      expect(source, isNot(contains(':scope >')));
      final helper = _functionBody(source, 'bool _hasDirectScrollOverflowChild(');
      expect(helper, allOf(contains('firstElementChild'), contains('nextElementSibling')));
    });

    test('caches known scrollable IDs and clears them on dispose', () {
      expect(source, contains('_knownScrollableIds'));
      final dispose = _functionBody(source, 'void disposeWebSemanticsScrollGuard(');
      expect(dispose, contains('_knownScrollableIds.clear()'));
    });

    test('registers passive capture scroll listener and removes with matching capture option', () {
      final attach = _functionBody(source, 'void _attachToHost(');
      final dispose = _functionBody(source, 'void disposeWebSemanticsScrollGuard(');
      expect(attach, contains('web.AddEventListenerOptions(capture: true, passive: true)'));
      expect(dispose, contains('web.EventListenerOptions(capture: true)'));
    });

    test('batches DOM scroll reads before writes with zero interleaved writes in read pass', () {
      final readPass = _functionBody(source, '_PendingScrollRestore? _planCandidateRestoration(');
      final writePass = _functionBody(source, 'void _applyRestorations(');
      final handle = _functionBody(source, 'void _handleMutations(');
      expect(readPass, allOf(isNot(contains('.scrollTop =')), isNot(contains('.scrollLeft ='))));
      expect(writePass, allOf(contains('.scrollTop ='), contains('.scrollLeft =')));
      expect(handle.indexOf('_planRestorations('), lessThan(handle.indexOf('_applyRestorations(')));
    });

    test('removes per-mutation full-host querySelectorAll rescans from _handleMutations', () {
      final handle = _functionBody(source, 'void _handleMutations(');
      expect(handle, allOf(isNot(contains('querySelectorAll')), isNot(contains('_snapshot'))));
      expect('host.querySelectorAll('.allMatches(source).length, 1);
    });

    test('scopes bootstrap MutationObserver to addedNodes instead of document.querySelector', () {
      final install = _functionBody(source, 'void installWebSemanticsScrollGuard(');
      final observerStart = install.indexOf('_bootstrapObserver =');
      expect(observerStart, greaterThan(0));
      final observerBlock = install.substring(observerStart);
      expect(
        observerBlock,
        allOf(isNot(contains('document.querySelector')), contains('_findSemanticsHostInRecords(records)')),
      );
    });
  });
}

void main() {
  _registerTrackerTests();
  _registerWebGuardContractTests();

  test('stub installWebSemanticsScrollGuard and disposeWebSemanticsScrollGuard are safe no-ops', () {
    installWebSemanticsScrollGuard();
    disposeWebSemanticsScrollGuard();
    installWebSemanticsScrollGuard();
    disposeWebSemanticsScrollGuard();
  });
}
