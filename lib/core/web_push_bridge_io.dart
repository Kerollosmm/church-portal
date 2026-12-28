// Native (Android / iOS / desktop IO) implementation of WebPushBridge.

import 'dart:async';

import '../domain/push.dart';
import 'push_env_io.dart' as push_env_io;

Future<String> requestPermission() => push_env_io.requestPermission();

Future<bool> showLocalNotification(WebPushNotificationPayload payload) =>
    push_env_io.showLocalNotification(
      payload.title,
      payload.body,
      icon: payload.icon,
      link: payload.link,
    );

Future<String?> enableAndGetToken(WebPushTokenRequest request) => Future.value(null);

Future<String?> getWebToken(WebPushTokenRequest request) => Future.value(null);

Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) => Future.value(false);

Future<bool> showSwTestNotification([
  WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
]) =>
    showLocalNotification((
      title: payload.title ?? 'اختبار الإشعارات',
      body: payload.body ?? 'تم إرسال إشعار تجريبي بنجاح',
      icon: null,
      link: payload.link,
    ));

Future<List<WebInboxItem>> readInbox() => Future.value(const []);

Future<bool> clearInbox() => Future.value(false);

Future<bool> syncQuietHours(PushPrefs prefs) => Future.value(false);

Stream<WebInboxItem> getInboxEvents() => const Stream.empty();
