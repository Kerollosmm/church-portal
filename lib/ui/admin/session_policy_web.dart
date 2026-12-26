import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'session_policy.dart' show RememberMeStorage;

VoidCallback addWindowFocusListener(VoidCallback onFocus) {
  final focusListener = ((web.Event _) => onFocus()).toJS;
  final visListener = ((web.Event _) {
    if (web.document.visibilityState == 'visible') {
      onFocus();
    }
  }).toJS;
  web.window.addEventListener('focus', focusListener);
  web.document.addEventListener('visibilitychange', visListener);
  return () {
    web.window.removeEventListener('focus', focusListener);
    web.document.removeEventListener('visibilitychange', visListener);
  };
}

String? _safeRead(web.Storage Function() resolve, String key) {
  try {
    return resolve().getItem(key);
  } catch (_) {
    return null;
  }
}

void _safeWrite(web.Storage Function() resolve, String key, String value) {
  try {
    resolve().setItem(key, value);
  } catch (_) {}
}

void _safeRemove(web.Storage Function() resolve, String key) {
  try {
    resolve().removeItem(key);
  } catch (_) {}
}

RememberMeStorage getRememberMeStorage() => RememberMeStorage(
      readLocal: (k) => _safeRead(() => web.window.localStorage, k),
      writeLocal: (k, v) => _safeWrite(() => web.window.localStorage, k, v),
      removeLocal: (k) => _safeRemove(() => web.window.localStorage, k),
      readSession: (k) => _safeRead(() => web.window.sessionStorage, k),
      writeSession: (k, v) => _safeWrite(() => web.window.sessionStorage, k, v),
      removeSession: (k) => _safeRemove(() => web.window.sessionStorage, k),
    );
