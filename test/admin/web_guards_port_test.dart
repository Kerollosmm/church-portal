import 'dart:async';

import 'package:church_portal/ui/admin/session_policy.dart' show kSharedTabSessionKey;
import 'package:church_portal/ui/admin/web_guards_port.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStoragePort implements WebStoragePort {
  final Map<String, String> values = {};
  bool throwOnAccess = false;

  @override
  String? getItem(String key) {
    if (throwOnAccess) throw StateError('blocked');
    return values[key];
  }

  @override
  void setItem(String key, String value) {
    if (throwOnAccess) throw StateError('quota');
    values[key] = value;
  }

  @override
  void removeItem(String key) {
    if (throwOnAccess) throw StateError('blocked');
    values.remove(key);
  }
}

class _FakeWindowPort implements WebWindowPort {
  @override
  String visibilityState = 'visible';
  @override
  bool isSentinelOnTop = false;
  int pushedSentinels = 0;
  int historyBacks = 0;

  final Map<String, List<WebEventListener>> windowListeners = {};
  final Map<String, List<WebEventListener>> documentListeners = {};
  final List<void Function(void Function())> beforeUnloadListeners = [];
  final List<void Function(void Function())> popStateListeners = [];

  @override
  void pushSentinel() {
    pushedSentinels++;
    isSentinelOnTop = true;
  }

  @override
  void historyBack() {
    historyBacks++;
    isSentinelOnTop = false;
    firePopState();
  }

  @override
  VoidCallback addWindowListener(String type, WebEventListener listener, {bool capture = false}) {
    final list = windowListeners.putIfAbsent(type, () => []);
    list.add(listener);
    return () => list.remove(listener);
  }

  @override
  VoidCallback addDocumentListener(String type, WebEventListener listener) {
    final list = documentListeners.putIfAbsent(type, () => []);
    list.add(listener);
    return () => list.remove(listener);
  }

  @override
  VoidCallback addBeforeUnloadListener(void Function(void Function() preventDefault) listener) {
    beforeUnloadListeners.add(listener);
    return () => beforeUnloadListeners.remove(listener);
  }

  @override
  VoidCallback addPopStateListener(void Function(void Function() stopImmediate) listener) {
    popStateListeners.add(listener);
    return () => popStateListeners.remove(listener);
  }

  void fireWindow(String type) {
    for (final cb in List<WebEventListener>.of(windowListeners[type] ?? const [])) {
      cb();
    }
  }

  void fireDocument(String type) {
    for (final cb in List<WebEventListener>.of(documentListeners[type] ?? const [])) {
      cb();
    }
  }

  bool fireBeforeUnload() {
    var prevented = false;
    for (final cb in List.of(beforeUnloadListeners)) {
      cb(() => prevented = true);
    }
    return prevented;
  }

  bool firePopState() {
    var stopped = false;
    for (final cb in List.of(popStateListeners)) {
      cb(() => stopped = true);
    }
    return stopped;
  }
}

void main() {
  group('attachWindowFocusListener', () {
    test('fires on focus and visible visibilitychange only, and cleans up', () {
      final port = _FakeWindowPort();
      var count = 0;
      final dispose = attachWindowFocusListener(port, () => count++);

      port.fireWindow('focus');
      expect(count, 1);

      port.visibilityState = 'hidden';
      port.fireDocument('visibilitychange');
      expect(count, 1);

      port.visibilityState = 'visible';
      port.fireDocument('visibilitychange');
      expect(count, 2);

      dispose();
      port.fireWindow('focus');
      port.fireDocument('visibilitychange');
      expect(count, 2);
    });
  });

  group('buildRememberMeStorage', () {
    test('isolates (uid, authTimeMs) localStorage and per-tab shared sessionStorage markers', () {
      final local = _MemoryStoragePort();
      final session = _MemoryStoragePort();
      final storage = buildRememberMeStorage(local: local, session: session);

      storage.recordSignIn(uid: 'u1', authTimeMs: 1000, rememberMe: true);
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 1000), isTrue);
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 2000), isFalse);
      expect(storage.resolveForSession(uid: 'u2', authTimeMs: 1000), isFalse);

      // Per-tab shared marker overrides localStorage opt-in without mutating other tabs.
      session.values[kSharedTabSessionKey] = '1';
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 1000), isFalse);
      session.values.remove(kSharedTabSessionKey);
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 1000), isTrue);

      // Shared sign-in writes per-tab marker and clears localStorage opt-in.
      storage.recordSignIn(uid: 'u1', authTimeMs: 1000, rememberMe: false);
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 1000), isFalse);
      storage.clearForSession(uid: 'u1', authTimeMs: 1000);
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 1000), isFalse);

      // Storage errors fail closed without throwing.
      local.throwOnAccess = true;
      session.throwOnAccess = true;
      expect(storage.resolveForSession(uid: 'u1', authTimeMs: 1000), isFalse);
      expect(() => storage.recordSignIn(uid: 'u1', authTimeMs: 1000, rememberMe: true), returnsNormally);
      expect(() => storage.recordSignIn(uid: 'u1', authTimeMs: 1000, rememberMe: false), returnsNormally);
    });
  });

  group('UnsavedWebGuardController', () {
    test('handles sentinel push/pop, internal pop suppression, and reentrant discard handlers', () async {
      final port = _FakeWindowPort();
      final ctrl = UnsavedWebGuardController(port);
      final completer = Completer<bool>();
      var handlerCalls = 0;

      ctrl.registerDiscardHandler(() {
        handlerCalls++;
        return completer.future;
      });
      ctrl.registerDirtyToken();
      expect(ctrl.dirtyTokenCount, 1);
      expect(port.pushedSentinels, 1);

      // First popstate blocks propagation and invokes handler; second is ignored while pending.
      expect(port.firePopState(), isTrue);
      expect(port.firePopState(), isTrue);
      expect(handlerCalls, 1);

      // Keep editing pushes sentinel again.
      completer.complete(false);
      await pumpEventQueue();
      expect(port.pushedSentinels, 2);

      // Clearing last dirty token pops sentinel and swallows internal popstate.
      ctrl.unregisterDirtyToken();
      expect(ctrl.dirtyTokenCount, 0);
      expect(port.historyBacks, 1);
      expect(handlerCalls, 1);
    });

    test('flushes callbacks on beforeunload, pagehide, and hidden visibilitychange', () {
      final port = _FakeWindowPort();
      final ctrl = UnsavedWebGuardController(port);
      var flushes = 0;
      final remove = ctrl.addBeforeUnloadFlush(() => flushes++);

      // Clean state flushes without preventing unload.
      expect(port.fireBeforeUnload(), isFalse);
      expect(flushes, 1);

      // Dirty state flushes and prevents default.
      ctrl.registerDirtyToken();
      expect(port.fireBeforeUnload(), isTrue);
      expect(flushes, 2);

      port.fireWindow('pagehide');
      expect(flushes, 3);

      port.visibilityState = 'visible';
      port.fireDocument('visibilitychange');
      expect(flushes, 3);

      port.visibilityState = 'hidden';
      port.fireDocument('visibilitychange');
      expect(flushes, 4);

      remove();
      port.fireWindow('pagehide');
      expect(flushes, 4);
    });
  });
}
