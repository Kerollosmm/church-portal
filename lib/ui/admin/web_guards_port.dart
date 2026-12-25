import 'package:flutter/foundation.dart';

import 'session_policy.dart' show RememberMeStorage;

/// Callback invoked for DOM lifecycle events (`focus`, `visibilitychange`,
/// `pagehide`, `beforeunload`, `popstate`).
typedef WebEventListener = void Function();

/// Async callback consulted before allowing browser-back navigation away from
/// dirty edits. Returning `true` confirms discarding changes.
typedef DiscardHandler = Future<bool> Function();

/// Minimal pure-Dart abstraction over `window`, `document`, and `history` so
/// admin web-guard logic runs directly under Dart VM unit tests.
abstract interface class WebWindowPort {
  String get visibilityState;
  bool get isSentinelOnTop;
  void pushSentinel();
  void historyBack();

  VoidCallback addWindowListener(String type, WebEventListener listener, {bool capture = false});
  VoidCallback addDocumentListener(String type, WebEventListener listener);
  VoidCallback addBeforeUnloadListener(void Function(void Function() preventDefault) listener);
  VoidCallback addPopStateListener(void Function(void Function() stopImmediate) listener);
}

/// Minimal pure-Dart abstraction over Web Storage (`localStorage` / `sessionStorage`).
abstract interface class WebStoragePort {
  String? getItem(String key);
  void setItem(String key, String value);
  void removeItem(String key);
}

String? _safeGet(WebStoragePort storage, String key) {
  try {
    return storage.getItem(key);
  } catch (_) {
    return null;
  }
}

void _safeSet(WebStoragePort storage, String key, String value) {
  try {
    storage.setItem(key, value);
  } catch (_) {}
}

void _safeDelete(WebStoragePort storage, String key) {
  try {
    storage.removeItem(key);
  } catch (_) {}
}

/// Builds a fault-tolerant [RememberMeStorage] backed by [local] and [session] ports.
RememberMeStorage buildRememberMeStorage({
  required WebStoragePort local,
  required WebStoragePort session,
}) =>
    RememberMeStorage(
      readLocal: (k) => _safeGet(local, k),
      writeLocal: (k, v) => _safeSet(local, k, v),
      removeLocal: (k) => _safeDelete(local, k),
      readSession: (k) => _safeGet(session, k),
      writeSession: (k, v) => _safeSet(session, k, v),
      removeSession: (k) => _safeDelete(session, k),
    );

/// Attaches `focus` and `visibilitychange` (visible-only) listeners on [port].
VoidCallback attachWindowFocusListener(WebWindowPort port, VoidCallback onFocus) {
  final removeFocus = port.addWindowListener('focus', onFocus);
  final removeVis = port.addDocumentListener('visibilitychange', () {
    if (port.visibilityState == 'visible') onFocus();
  });
  return () {
    removeFocus();
    removeVis();
  };
}

/// Pure-Dart state machine backing `unsaved_guard_web.dart`.
class UnsavedWebGuardController {
  final WebWindowPort port;
  int _dirtyCount = 0;
  final List<VoidCallback> _flushCallbacks = [];
  final List<DiscardHandler> _discardHandlers = [];
  bool _unloadAttached = false;
  bool _popAttached = false;
  bool _ignoringInternalPop = false;
  bool _handlingPop = false;

  UnsavedWebGuardController(this.port);

  int get dirtyTokenCount => _dirtyCount;

  void _runFlushCallbacks() {
    for (final cb in List<VoidCallback>.of(_flushCallbacks)) {
      try {
        cb();
      } catch (_) {}
    }
  }

  void _ensureUnloadListeners() {
    if (_unloadAttached) return;
    _unloadAttached = true;
    port.addBeforeUnloadListener((preventDefault) {
      _runFlushCallbacks();
      if (_dirtyCount > 0) preventDefault();
    });
    port.addWindowListener('pagehide', _runFlushCallbacks);
    port.addDocumentListener('visibilitychange', () {
      if (port.visibilityState == 'hidden') _runFlushCallbacks();
    });
  }

  void _onPopState(void Function() stopImmediate) {
    if (_ignoringInternalPop) {
      _ignoringInternalPop = false;
      stopImmediate();
      return;
    }
    if (_dirtyCount <= 0 || _discardHandlers.isEmpty) return;
    stopImmediate();
    if (!_handlingPop) triggerPopGuard();
  }

  void _ensurePopListener() {
    if (_popAttached) return;
    _popAttached = true;
    port.addPopStateListener(_onPopState);
  }

  void _ensureListeners() {
    _ensureUnloadListeners();
    _ensurePopListener();
  }

  Future<bool> triggerPopGuard() async {
    if (_discardHandlers.isEmpty || _handlingPop) return false;
    _handlingPop = true;
    try {
      final discard = await _discardHandlers.last();
      if (!discard) port.pushSentinel();
      return discard;
    } finally {
      _handlingPop = false;
    }
  }

  void registerDirtyToken() {
    final wasZero = _dirtyCount == 0;
    _dirtyCount++;
    _ensureListeners();
    if (wasZero) port.pushSentinel();
  }

  void unregisterDirtyToken() {
    if (_dirtyCount <= 0) return;
    _dirtyCount--;
    if (_dirtyCount == 0 && port.isSentinelOnTop) {
      _ignoringInternalPop = true;
      port.historyBack();
    }
  }

  void registerDiscardHandler(DiscardHandler handler) => _discardHandlers.add(handler);

  void unregisterDiscardHandler(DiscardHandler handler) => _discardHandlers.remove(handler);

  VoidCallback addBeforeUnloadFlush(VoidCallback callback) {
    _flushCallbacks.add(callback);
    _ensureListeners();
    return () => _flushCallbacks.remove(callback);
  }

  void debugTriggerBeforeUnload() => _runFlushCallbacks();

  Future<bool> debugSimulatePopState() async {
    if (_dirtyCount <= 0 || _discardHandlers.isEmpty || _handlingPop) return false;
    return triggerPopGuard();
  }
}
