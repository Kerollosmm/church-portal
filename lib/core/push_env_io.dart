// Native (Android / iOS / desktop IO) implementation of PushEnv (ADR-058 / ADR-059).

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/error_reporting.dart';
import '../data/local_notifications.dart';
import '../domain/notify_plan.dart';
import '../domain/push.dart';

const _deviceChannel = MethodChannel('church_portal/device');
const _pushAskedKey = 'church_portal_notif_asked';
const Duration pushPermissionTimeout = Duration(seconds: 2);

SharedPreferences? _prefs;
int _prefsGeneration = 0;
final Map<String, String> _memory = {};
bool _memoryAsked = false;
String _cachedPermission = 'default';

@visibleForTesting
Duration debugPushPermissionTimeout = pushPermissionTimeout;

@visibleForTesting
LocalNotifier Function()? debugLocalNotifierFactory;

@visibleForTesting
Future<SharedPreferences> Function()? debugSharedPreferencesLoader;

@visibleForTesting
void resetPushEnvForTest() {
  _prefsGeneration++;
  _prefs = null;
  _memory.clear();
  _memoryAsked = false;
  _cachedPermission = 'default';
  debugPushPermissionTimeout = pushPermissionTimeout;
  debugLocalNotifierFactory = null;
  debugSharedPreferencesLoader = null;
}

/// Loads native notification permission state before the first frame so
/// synchronous readers (`PushEnv.permission`) start with the true OS state.
Future<void> initPushStore() async {
  final timeout = debugPushPermissionTimeout;
  try {
    await _initPushStoreInternal(timeout).timeout(timeout);
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_store_init');
  }
}

void _adoptLoadedPrefs(SharedPreferences prefs, int generation) {
  if (generation != _prefsGeneration) return;
  _prefs = prefs;
  _syncAskedFlagWithPrefs(prefs);
  for (final entry in Map<String, String>.of(_memory).entries) {
    _persistString(prefs, entry.key, entry.value);
  }
}

void _syncAskedFlagWithPrefs(SharedPreferences prefs) {
  if (_memoryAsked) {
    try {
      unawaited(prefs.setBool(_pushAskedKey, true).catchError((_) => false));
    } catch (_) {}
    return;
  }
  if (!getIsSupported() || _cachedPermission != 'default') return;
  try {
    if (prefs.getBool(_pushAskedKey) == true) _cachedPermission = 'denied';
  } catch (_) {}
}

void _persistString(SharedPreferences prefs, String key, String value) {
  try {
    unawaited(prefs.setString(key, value).catchError((_) => false));
  } catch (_) {}
}

Future<void> _initPushStoreInternal(Duration timeout) async {
  final generation = _prefsGeneration;
  final Future<SharedPreferences> prefsFuture;
  try {
    final loadPrefs = debugSharedPreferencesLoader ?? SharedPreferences.getInstance;
    prefsFuture = loadPrefs();
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_store_prefs');
    await refreshPermission(timeout: timeout);
    return;
  }

  final handled = prefsFuture
      .then<void>((prefs) => _adoptLoadedPrefs(prefs, generation))
      .catchError((Object e, StackTrace st) {
    if (generation == _prefsGeneration) {
      ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_store_prefs');
    }
  });

  try {
    await handled.timeout(timeout);
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_store_prefs');
    if (e is TimeoutException) return;
  }
  await refreshPermission(timeout: timeout);
}

bool getIsSupported() =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

String getPermission() => getIsSupported() ? _cachedPermission : 'denied';

Future<T> _awaitMaybeTimeout<T>(Future<T> future, Duration? timeout) =>
    timeout == null ? future : future.timeout(timeout);

LocalNotifier _localNotifier() => debugLocalNotifierFactory?.call() ?? LocalNotifier();

Future<bool?> _androidDiagnosticsAllowed(Duration? timeout) async {
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final diag = await _awaitMaybeTimeout(
      _deviceChannel.invokeMapMethod<dynamic, dynamic>('getDiagnostics'),
      timeout,
    );
    if (diag != null && diag.containsKey('notificationsAllowed')) {
      return diag['notificationsAllowed'] == true;
    }
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_env_diagnostics');
    if (e is TimeoutException) return false;
  }
  return null;
}

Future<bool> _osNotificationsAllowed({Duration? timeout}) async {
  final elapsed = timeout == null ? null : (Stopwatch()..start());
  final fromDiag = await _androidDiagnosticsAllowed(timeout);
  if (fromDiag != null) return fromDiag;

  final remaining = timeout == null ? null : timeout - elapsed!.elapsed;
  if (remaining != null && remaining <= Duration.zero) return false;
  try {
    return await _awaitMaybeTimeout(_localNotifier().areNotificationsEnabled(), remaining);
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_env_local_permission');
    return false;
  }
}

/// Re-queries the operating system notification permission and updates the cached status.
/// Pass [timeout] during startup bootstrap to bound slow OS IPC calls without
/// creating dangling timers in widget tests that mount notification surfaces.
Future<String> refreshPermission({Duration? timeout}) async {
  if (!getIsSupported()) {
    _cachedPermission = 'denied';
    return _cachedPermission;
  }
  var allowed = false;
  try {
    allowed = await _osNotificationsAllowed(timeout: timeout);
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_env_refresh_permission');
  }
  if (allowed) {
    _cachedPermission = 'granted';
    return _cachedPermission;
  }
  var asked = _memoryAsked;
  try {
    asked = _prefs?.getBool(_pushAskedKey) ?? _memoryAsked;
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'push_env_read_asked');
  }
  _cachedPermission = asked ? 'denied' : 'default';
  return _cachedPermission;
}

Future<String> requestPermission() async {
  if (!getIsSupported()) {
    _cachedPermission = 'denied';
    return _cachedPermission;
  }
  _memoryAsked = true;
  try {
    await _prefs?.setBool(_pushAskedKey, true);
  } catch (_) {}

  bool granted = false;
  try {
    final notifier = debugLocalNotifierFactory?.call() ?? LocalNotifier();
    granted = await notifier.requestPermissions();
  } catch (_) {}

  if (!granted) {
    granted = await _osNotificationsAllowed();
  }
  _cachedPermission = granted ? 'granted' : 'denied';
  return _cachedPermission;
}

/// Opens the system app notification / details settings screen when supported.
Future<bool> openSystemSettings() async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      final ok = await _deviceChannel.invokeMethod<bool>('openAppSettings');
      return ok ?? true;
    } catch (_) {
      return false;
    }
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      return await launchUrl(Uri.parse('app-settings:'));
    } catch (_) {
      return false;
    }
  }
  return false;
}

Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async {
  try {
    var perm = await refreshPermission();
    if (perm != 'granted') {
      perm = await requestPermission();
      if (perm != 'granted') return false;
    }
    final payload = (link != null && link.isNotEmpty) ? safeNotificationLink(link) : '/notifications';
    final id = notificationIdFor('instant:${DateTime.now().millisecondsSinceEpoch}');
    await LocalNotifier().showInstant(
      id,
      title,
      body,
      channelId: NotificationChannels.reminders,
      payload: payload,
    );
    return true;
  } catch (_) {
    return false;
  }
}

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

String? readStorage(String key) {
  try {
    return _prefs?.getString(key) ?? _memory[key];
  } catch (_) {
    return _memory[key];
  }
}

void writeStorage(String key, String value) {
  _memory[key] = value;
  try {
    _prefs?.setString(key, value).catchError((_) => false);
  } catch (_) {}
}

Stream<String> getDeepLinks() => const Stream.empty();

Stream<WebInboxItem> getInboxEvents() => const Stream.empty();
