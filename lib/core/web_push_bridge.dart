// Deferred-loaded Web Push & local notification interop bridge (ADR-060).
// Imported only by deferred notification modules so /push_client.js script
// injection and bridge methods stay out of main.dart.js.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/push.dart';
import 'web_push_bridge_stub.dart'
    if (dart.library.js_interop) 'web_push_bridge_web.dart'
    if (dart.library.io) 'web_push_bridge_io.dart' as impl;

export '../domain/push.dart'
    show
        PushPrefs,
        WebInboxItem,
        WebPushNotificationPayload,
        WebPushTestNotificationPayload,
        WebPushTokenRequest;

/// Deferred bridge for permission prompts, local/SW test notifications,
/// Web Push tokens, quiet-hours sync, and web inbox history.
abstract class WebPushBridge {
  const WebPushBridge();

  Future<String> requestPermission();
  Future<bool> showLocalNotification(WebPushNotificationPayload payload);
  Future<String?> enableAndGetToken(WebPushTokenRequest request);
  Future<String?> getWebToken(WebPushTokenRequest request);
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig});
  Future<bool> showSwTestNotification([
    WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
  ]);
  Future<List<WebInboxItem>> readInbox();
  Future<bool> clearInbox();
  Future<bool> syncQuietHours(PushPrefs prefs);
  Stream<WebInboxItem> get inboxEvents;
}

/// Default platform implementation of [WebPushBridge].
class PlatformWebPushBridge extends WebPushBridge {
  const PlatformWebPushBridge();

  @override
  Future<String> requestPermission() => impl.requestPermission();
  @override
  Future<bool> showLocalNotification(WebPushNotificationPayload payload) =>
      impl.showLocalNotification(payload);
  @override
  Future<String?> enableAndGetToken(WebPushTokenRequest request) =>
      impl.enableAndGetToken(request);
  @override
  Future<String?> getWebToken(WebPushTokenRequest request) =>
      impl.getWebToken(request);
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) =>
      impl.deleteWebToken(firebaseConfig: firebaseConfig);
  @override
  Future<bool> showSwTestNotification([
    WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
  ]) =>
      impl.showSwTestNotification(payload);
  @override
  Future<List<WebInboxItem>> readInbox() => impl.readInbox();
  @override
  Future<bool> clearInbox() => impl.clearInbox();
  @override
  Future<bool> syncQuietHours(PushPrefs prefs) => impl.syncQuietHours(prefs);
  @override
  Stream<WebInboxItem> get inboxEvents => impl.getInboxEvents();
}

/// Deferred provider for [WebPushBridge] (overridable in tests).
final webPushBridgeProvider = Provider<WebPushBridge>((ref) => const PlatformWebPushBridge());
