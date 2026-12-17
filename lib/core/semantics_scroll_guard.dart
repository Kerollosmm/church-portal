import 'semantics_scroll_guard_stub.dart'
    if (dart.library.js_interop) 'semantics_scroll_guard_web.dart' as impl;

/// Tracks DOM scroll positions of web `flt-semantics` scroll containers so
/// browser-reset `scrollTop = 0` / `scrollLeft = 0` after route-node DOM
/// re-insertion (`flutter/flutter#197428`) can be restored without overriding
/// genuine user scrolls back to `0`.
class SemanticsScrollTracker {
  final Map<String, ({double top, double left})> _saved = {};

  int get trackedCount => _saved.length;

  /// Records the latest scroll offset for [id], clamping negative overscroll
  /// values to `0`. Empty IDs are ignored.
  void recordScroll(String id, {required double top, required double left}) {
    if (id.isEmpty) return;
    _saved[id] = (top: top < 0 ? 0.0 : top, left: left < 0 ? 0.0 : left);
  }

  /// Returns the saved offset to restore when [id] was previously scrolled and
  /// the DOM reset either axis to `0`; otherwise returns `null`.
  ({double top, double left})? offsetToRestore(
    String id, {
    required double currentTop,
    required double currentLeft,
  }) {
    final saved = _saved[id];
    if (saved == null) return null;
    if ((saved.top > 0 && currentTop == 0) || (saved.left > 0 && currentLeft == 0)) {
      return saved;
    }
    return null;
  }

  /// Removes [id] when its DOM element is permanently disconnected.
  void pruneDisconnected(String id) {
    _saved.remove(id);
  }

  /// Clears all tracked offsets.
  void clear() {
    _saved.clear();
  }
}

/// Installs the idempotent web semantics scroll-preservation guard.
/// No-op on non-web platforms.
void installWebSemanticsScrollGuard() => impl.installWebSemanticsScrollGuard();

/// Disconnects the web semantics scroll-preservation guard and clears state.
/// No-op on non-web platforms.
void disposeWebSemanticsScrollGuard() => impl.disposeWebSemanticsScrollGuard();
