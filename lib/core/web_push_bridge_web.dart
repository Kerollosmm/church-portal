import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../domain/push.dart';

Future<String> requestPermission() async {
  try {
    if (!globalContext.has('Notification')) return 'denied';
    final result = await web.Notification.requestPermission().toDart;
    return result.toDart;
  } catch (_) {
    return 'denied';
  }
}

Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async {
  try {
    if (!globalContext.has('Notification')) return false;
    if (web.Notification.permission != 'granted') {
      final perm = await web.Notification.requestPermission().toDart;
      if (perm.toDart != 'granted') return false;
    }
    try {
      web.Notification(
        title,
        web.NotificationOptions(body: body, icon: icon ?? '/icons/Icon-192.png'),
      );
      return true;
    } catch (_) {
      return await showSwTestNotification(title: title, body: body, link: link);
    }
  } catch (_) {
    return false;
  }
}

JSObject _jsObjFromMap(Map<String, dynamic> map) {
  final jsonGlobal = globalContext['JSON'] as JSObject;
  return jsonGlobal.callMethod('parse'.toJS, jsonEncode(map).toJS) as JSObject;
}

const _pushClientSrc = '/push_client.js';
const _pushClientSelector = 'script[src="$_pushClientSrc"]';

void _removePushClientScript() {
  try {
    web.document.querySelector(_pushClientSelector)?.remove();
  } catch (_) {}
}

void _ensurePushClientScript(void Function() onError) {
  final doc = web.document;
  if (doc.querySelector(_pushClientSelector) != null) return;
  final script = doc.createElement('script') as web.HTMLScriptElement;
  script.src = _pushClientSrc;
  script.type = 'module';
  script.addEventListener(
    'error',
    ((web.Event _) {
      script.remove();
      onError();
    }).toJS,
  );
  doc.head?.appendChild(script);
}

Future<JSObject?> _ensureChurchPush() async {
  try {
    final existing = globalContext['churchPush'] as JSObject?;
    if (existing != null) return existing;
    var failed = false;
    _ensurePushClientScript(() => failed = true);
    for (var i = 0; i < 50; i++) {
      final cp = globalContext['churchPush'] as JSObject?;
      if (cp != null) return cp;
      if (failed) return null;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final cp = globalContext['churchPush'] as JSObject?;
    if (cp == null) _removePushClientScript();
    return cp;
  } catch (_) {
    _removePushClientScript();
    return null;
  }
}

Future<Object?> _callPush(String method, [Map<String, dynamic>? args]) async {
  try {
    final cp = await _ensureChurchPush();
    if (cp == null) return null;
    final promise = (args == null
        ? cp.callMethod(method.toJS)
        : cp.callMethod(method.toJS, _jsObjFromMap(args))) as JSPromise?;
    return (await promise?.toDart)?.dartify();
  } catch (_) {
    return null;
  }
}

Future<String?> enableAndGetToken({
  required String vapidKey,
  required Map<String, dynamic> firebaseConfig,
}) async =>
    await _callPush('enable', {'vapidKey': vapidKey, 'firebaseConfig': firebaseConfig}) as String?;

Future<String?> getWebToken({
  required String vapidKey,
  required Map<String, dynamic> firebaseConfig,
}) async =>
    await _callPush('getToken', {'vapidKey': vapidKey, 'firebaseConfig': firebaseConfig}) as String?;

Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async =>
    await _callPush('deleteToken', {'firebaseConfig': firebaseConfig}) == true;

Future<bool> showSwTestNotification({String? title, String? body, String? link}) async =>
    await _callPush('test', {
      'title': ?title,
      'body': ?body,
      'link': ?link,
    }) ==
    true;

Future<List<WebInboxItem>> readInbox() async {
  final dartVal = await _callPush('inbox');
  if (dartVal is List) {
    return dartVal
        .whereType<Map>()
        .map((m) => WebInboxItem.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }
  return const [];
}

Future<bool> clearInbox() async => await _callPush('clearInbox') == true;

Future<bool> syncQuietHours({
  required bool enabled,
  required String start,
  required String end,
  bool remindersRespectQuietHours = false,
}) async =>
    await _callPush('setQuiet', {
      'enabled': enabled,
      'start': start,
      'end': end,
      'remindersRespectQuietHours': remindersRespectQuietHours,
    }) ==
    true;

final _inboxEventsController = StreamController<WebInboxItem>.broadcast();
bool _listeningInbox = false;

Stream<WebInboxItem> getInboxEvents() {
  if (!_listeningInbox) {
    _listeningInbox = true;
    void handleEvent(web.MessageEvent e) {
      try {
        if (!isTrustedServiceWorkerOrigin(e.origin, web.window.location.origin)) return;
        final data = e.data.dartify();
        if (data is Map && data['type'] == 'received') {
          _inboxEventsController.add(WebInboxItem.fromJson(Map<String, dynamic>.from(data)));
        }
      } catch (_) {}
    }

    try {
      web.window.navigator.serviceWorker.addEventListener('message', handleEvent.toJS);
    } catch (_) {}
  }
  return _inboxEventsController.stream;
}
