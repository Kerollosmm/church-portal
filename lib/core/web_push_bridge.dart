// Deferred-loaded Web Push & local notification interop bridge (ADR-060).
// Imported only by deferred notification modules so /push_client.js script
// injection and bridge methods stay out of main.dart.js.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/push.dart';
import 'web_push_bridge_stub.dart'
    if (dart.library.js_interop) 'web_push_bridge_web.dart'
    if (dart.library.io) 'web_push_bridge_io.dart' as impl;

/// Deferred bridge for permission prompts, local/SW test notifications,
/// Web Push tokens, quiet-hours sync, and web inbox history.
abstract class WebPushBridge {
  const WebPushBridge();

  Future<String> requestPermission();
  Future<bool> showLocalNotification(String title, String body, {String? icon, String? link});
  Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig});
  Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig});
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig});
  Future<bool> showSwTestNotification({String? title, String? body, String? link});
  Future<List<WebInboxItem>> readInbox();
  Future<bool> clearInbox();
  Future<bool> syncQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  });
  Stream<WebInboxItem> get inboxEvents;
}

/// Default platform implementation of [WebPushBridge].
class PlatformWebPushBridge extends WebPushBridge {
  const PlatformWebPushBridge();

  @override
  Future<String> requestPermission() => impl.requestPermission();
  @override
  Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) =>
      impl.showLocalNotification(title, body, icon: icon, link: link);
  @override
  Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) =>
      impl.enableAndGetToken(vapidKey: vapidKey, firebaseConfig: firebaseConfig);
  @override
  Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) =>
      impl.getWebToken(vapidKey: vapidKey, firebaseConfig: firebaseConfig);
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) =>
      impl.deleteWebToken(firebaseConfig: firebaseConfig);
  @override
  Future<bool> showSwTestNotification({String? title, String? body, String? link}) =>
      impl.showSwTestNotification(title: title, body: body, link: link);
  @override
  Future<List<WebInboxItem>> readInbox() => impl.readInbox();
  @override
  Future<bool> clearInbox() => impl.clearInbox();
  @override
  Future<bool> syncQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) =>
      impl.syncQuietHours(
        enabled: enabled,
        start: start,
        end: end,
        remindersRespectQuietHours: remindersRespectQuietHours,
      );
  @override
  Stream<WebInboxItem> get inboxEvents => impl.getInboxEvents();
}

/// Deferred provider for [WebPushBridge] (overridable in tests).
final webPushBridgeProvider = Provider<WebPushBridge>((ref) => const PlatformWebPushBridge());
