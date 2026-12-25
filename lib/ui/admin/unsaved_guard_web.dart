import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'web_guards_port.dart';

export 'web_guards_port.dart' show DiscardHandler;

class _UnsavedWindowPort implements WebWindowPort {
  const _UnsavedWindowPort();

  @override
  String get visibilityState => web.document.visibilityState;

  @override
  bool get isSentinelOnTop {
    try {
      final state = web.window.history.state;
      if (state == null || !state.isA<JSObject>()) return false;
      final val = (state as JSObject)['_unsavedGuard'];
      return val != null && val.isA<JSBoolean>() && (val as JSBoolean).toDart;
    } catch (_) {
      return false;
    }
  }

  @override
  void pushSentinel() {
    try {
      final stateObj = JSObject();
      stateObj['_unsavedGuard'] = true.toJS;
      web.window.history.pushState(stateObj, '', web.window.location.href);
    } catch (_) {}
  }

  @override
  void historyBack() => web.window.history.back();

  @override
  VoidCallback addWindowListener(String type, WebEventListener listener, {bool capture = false}) {
    final jsListener = ((web.Event _) => listener()).toJS;
    web.window.addEventListener(type, jsListener, capture.toJS);
    return () => web.window.removeEventListener(type, jsListener, capture.toJS);
  }

  @override
  VoidCallback addDocumentListener(String type, WebEventListener listener) {
    final jsListener = ((web.Event _) => listener()).toJS;
    web.document.addEventListener(type, jsListener);
    return () => web.document.removeEventListener(type, jsListener);
  }

  @override
  VoidCallback addBeforeUnloadListener(void Function(void Function() preventDefault) listener) {
    final jsListener = ((web.Event event) {
      listener(() {
        try {
          event.preventDefault();
          (event as web.BeforeUnloadEvent).returnValue = '';
        } catch (_) {}
      });
    }).toJS;
    web.window.addEventListener('beforeunload', jsListener);
    return () => web.window.removeEventListener('beforeunload', jsListener);
  }

  @override
  VoidCallback addPopStateListener(void Function(void Function() stopImmediate) listener) {
    final jsListener = ((web.Event event) {
      listener(() => event.stopImmediatePropagation());
    }).toJS;
    web.window.addEventListener('popstate', jsListener, true.toJS);
    return () => web.window.removeEventListener('popstate', jsListener, true.toJS);
  }
}

final UnsavedWebGuardController _controller = UnsavedWebGuardController(const _UnsavedWindowPort());

void registerDirtyToken() => _controller.registerDirtyToken();
void unregisterDirtyToken() => _controller.unregisterDirtyToken();
void registerDiscardHandler(DiscardHandler handler) => _controller.registerDiscardHandler(handler);
void unregisterDiscardHandler(DiscardHandler handler) => _controller.unregisterDiscardHandler(handler);
VoidCallback addBeforeUnloadFlush(VoidCallback callback) => _controller.addBeforeUnloadFlush(callback);
int get debugDirtyTokenCount => _controller.dirtyTokenCount;
void debugTriggerBeforeUnload() => _controller.debugTriggerBeforeUnload();
Future<bool> debugSimulatePopState() => _controller.debugSimulatePopState();
