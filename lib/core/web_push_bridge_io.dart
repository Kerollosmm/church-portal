// Native (Android / iOS / desktop IO) implementation of WebPushBridge.

import 'dart:async';

import '../domain/push.dart';
import 'push_env_io.dart' as push_env_io;

Future<String> requestPermission() => push_env_io.requestPermission();

Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) =>
    push_env_io.showLocalNotification(title, body, icon: icon, link: link);

Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) =>
    Future.value(null);

Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) =>
    Future.value(null);

Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) => Future.value(false);

Future<bool> showSwTestNotification({String? title, String? body, String? link}) =>
    showLocalNotification(
      title ?? 'اختبار الإشعارات',
      body ?? 'تم إرسال إشعار تجريبي بنجاح',
      link: link,
    );

Future<List<WebInboxItem>> readInbox() => Future.value(const []);

Future<bool> clearInbox() => Future.value(false);

Future<bool> syncQuietHours({
  required bool enabled,
  required String start,
  required String end,
  bool remindersRespectQuietHours = false,
}) =>
    Future.value(false);

Stream<WebInboxItem> getInboxEvents() => const Stream.empty();
