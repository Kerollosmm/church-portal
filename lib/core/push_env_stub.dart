// Stub implementation for non-web environments (Android APK / desktop).

import 'dart:async';

Future<void> initPushStore() async {}
bool getIsSupported() => false;
String getPermission() => 'denied';
Future<String> refreshPermission() => Future.value('denied');
Future<bool> openSystemSettings() => Future.value(false);

final _stubStorage = <String, String>{};
String? readStorage(String key) => _stubStorage[key];
void writeStorage(String key, String value) => _stubStorage[key] = value;

Stream<String> getDeepLinks() => const Stream.empty();
