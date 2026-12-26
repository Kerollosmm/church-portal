import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'session_policy.dart' show RememberMeStorage;
import 'web_guards_port.dart';

class _DomStoragePort implements WebStoragePort {
  final web.Storage Function() _resolveStorage;
  const _DomStoragePort(this._resolveStorage);

  @override
  String? getItem(String key) => _resolveStorage().getItem(key);

  @override
  void setItem(String key, String value) => _resolveStorage().setItem(key, value);

  @override
  void removeItem(String key) => _resolveStorage().removeItem(key);
}

class _SessionWindowPort implements WebWindowPort {
  const _SessionWindowPort();

  @override
  String get visibilityState => web.document.visibilityState;

  @override
  bool get isSentinelOnTop => false;

  @override
  void pushSentinel() {}

  @override
  void historyBack() {}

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
  VoidCallback addBeforeUnloadListener(void Function(void Function() preventDefault) listener) => () {};

  @override
  VoidCallback addPopStateListener(void Function(void Function() stopImmediate) listener) => () {};
}

VoidCallback addWindowFocusListener(VoidCallback onFocus) =>
    attachWindowFocusListener(const _SessionWindowPort(), onFocus);

RememberMeStorage getRememberMeStorage() => buildRememberMeStorage(
      local: _DomStoragePort(() => web.window.localStorage),
      session: _DomStoragePort(() => web.window.sessionStorage),
    );
