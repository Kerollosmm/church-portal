// Stub implementation of WebPushBridge for unsupported environments.

import 'dart:async';

import '../domain/push.dart';

Future<String> requestPermission() => Future.value('denied');
Future<bool> showLocalNotification(WebPushNotificationPayload payload) => Future.value(false);
Future<String?> enableAndGetToken(WebPushTokenRequest request) => Future.value(null);
Future<String?> getWebToken(WebPushTokenRequest request) => Future.value(null);
Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) => Future.value(false);
Future<bool> showSwTestNotification([
  WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
]) =>
    Future.value(false);
Future<List<WebInboxItem>> readInbox() => Future.value(const []);
Future<bool> clearInbox() => Future.value(false);
Future<bool> syncQuietHours(PushPrefs prefs) => Future.value(false);
Stream<WebInboxItem> getInboxEvents() => const Stream.empty();
