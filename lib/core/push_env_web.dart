import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../domain/push.dart' show isTrustedServiceWorkerOrigin, safeNotificationLink;

Future<void> initPushStore() async {}

bool getIsSupported() {
  try {
    final hasNotification = globalContext.has('Notification');
    final nav = globalContext['navigator'] as JSObject?;
    final hasSw = nav != null && nav.has('serviceWorker');
    final hasPush = globalContext.has('PushManager');
    return hasNotification && hasSw && hasPush;
  } catch (_) {
    return false;
  }
}

String getPermission() {
  try {
    if (!globalContext.has('Notification')) return 'denied';
    return web.Notification.permission;
  } catch (_) {
    return 'denied';
  }
}

Future<String> refreshPermission() async => getPermission();

Future<bool> openSystemSettings() async => false;

final _deepLinksController = StreamController<String>.broadcast();
bool _listening = false;

void _ensureMessageListener() {
  if (_listening) return;
  _listening = true;

  void handleEvent(web.MessageEvent e) {
    try {
      if (!isTrustedServiceWorkerOrigin(e.origin, web.window.location.origin)) {
        return;
      }
      final data = e.data.dartify();
      if (data is Map && data['type'] == 'open') {
        final link = data['link'] as String?;
        if (link != null && link.isNotEmpty) {
          _deepLinksController.add(safeNotificationLink(link));
        }
      }
    } catch (_) {}
  }

  try {
    web.window.navigator.serviceWorker.addEventListener('message', handleEvent.toJS);
  } catch (_) {}
}

Stream<String> getDeepLinks() {
  _ensureMessageListener();
  return _deepLinksController.stream;
}

String? readStorage(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeStorage(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
  } catch (_) {}
}
