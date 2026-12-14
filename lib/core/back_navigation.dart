import 'package:flutter/foundation.dart' show visibleForTesting;

import 'browser_history_stub.dart'
    if (dart.library.js_interop) 'browser_history_web.dart'
    as impl;

/// How the in-app Back arrow leaves a page.
enum BackAction {
  /// Pop the browser's own history entry (web, we came from the target page).
  historyBack,

  /// Replace the current history entry with the target (web, arrived by a
  /// deep link / another page), so browser Back never returns to this page.
  replace,

  /// Plain `context.go` (native apps have no browser history).
  go,
}

String _normalizedPath(String location) {
  final path = Uri.tryParse(location)?.path ?? location;
  return path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
}

/// Picks how Back reaches [target]. On the web, when the page the visitor
/// came from ([previous]) already is [target], the browser history entry is
/// popped (a new `go` would stack a duplicate, so browser Back would return
/// to the page they just left); otherwise the current entry is replaced.
BackAction decideBackAction({
  required bool isWeb,
  required String? previous,
  required String target,
}) {
  if (!isWeb) return BackAction.go;
  final cameFromTarget = previous != null && _normalizedPath(previous) == _normalizedPath(target);
  return cameFromTarget ? BackAction.historyBack : BackAction.replace;
}

/// Test hook replacing the real browser `history.back()`.
@visibleForTesting
void Function()? debugBrowserHistoryBack;

/// Pops one browser history entry (no-op off the web).
void browserHistoryBack() {
  final hook = debugBrowserHistoryBack;
  if (hook != null) return hook();
  impl.browserHistoryBack();
}

/// Bounded in-memory Back history stack for non-web (Android) navigation
/// (ADR-191). Records prior full locations on path changes while ignoring
/// same-path query updates (such as same-date reading tab switches), avoiding
/// consecutive duplicates, suppressing pushes during Back pops, and clearing
/// whenever the user lands on Home (`/`).
class InAppBackHistory {
  static const int maxEntries = 25;

  final List<String> _entries = <String>[];
  bool _expectingBack = false;

  bool get isEmpty => _entries.isEmpty;
  bool get isNotEmpty => _entries.isNotEmpty;
  int get length => _entries.length;
  String? get peek => _entries.isEmpty ? null : _entries.last;

  /// Records a route transition from [from] to [to].
  void recordTransition({required String from, required String to}) {
    final toPath = _normalizedPath(to);
    if (toPath == '/') {
      clear();
      return;
    }
    final fromPath = _normalizedPath(from);
    if (fromPath == toPath) return;
    if (_expectingBack) {
      _expectingBack = false;
      return;
    }
    if (_entries.isNotEmpty && (_entries.last == from || _normalizedPath(_entries.last) == fromPath)) {
      _entries[_entries.length - 1] = from;
      return;
    }
    if (_entries.length >= maxEntries) {
      _entries.removeAt(0);
    }
    _entries.add(from);
  }

  /// Marks that the next route transition is a Back navigation so the leaving
  /// page is not pushed onto the stack.
  void markBackNavigation() {
    _expectingBack = true;
  }

  /// Pops and returns the most recent location, marking the transition as a
  /// Back navigation. Returns null if the stack is empty.
  String? pop() {
    if (_entries.isEmpty) return null;
    _expectingBack = true;
    return _entries.removeLast();
  }

  /// Clears all recorded history and resets pending Back state.
  void clear() {
    _entries.clear();
    _expectingBack = false;
  }
}
