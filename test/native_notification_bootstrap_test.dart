// Unit tests for isolated native notification bootstrap: bounded timeouts,
// fail-open error handling, ErrorReporting capture, and post-frame deferral.
import 'dart:async';

import 'package:church_portal/core/push_env_io.dart' as push_env_io;
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/data/local_notifications_io.dart';
import 'package:church_portal/data/push_messaging_io.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/main.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/notify_bootstrap_io.dart';
import 'package:church_portal/state/notify_bootstrap_stub.dart' as notify_stub;
import 'package:church_portal/state/notify_providers.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

typedef _CapturedError = ({Object error, Map<String, String> tags});

const _shortTimeout = Duration(milliseconds: 25);
const _deviceChannel = MethodChannel('church_portal/device');

class _FakeAndroidPlugin implements AndroidFlutterLocalNotificationsPlugin {
  final List<String> createdChannels = [];
  String? failChannelId;
  bool hangChannelCreation = false;

  @override
  Future<void> createNotificationChannel(AndroidNotificationChannel channel) async {
    if (hangChannelCreation) {
      return Completer<void>().future;
    }
    if (failChannelId == channel.id) {
      throw PlatformException(code: 'channel_error', message: 'boom');
    }
    createdChannels.add(channel.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeIosPlugin implements IOSFlutterLocalNotificationsPlugin {
  NotificationsEnabledOptions? permissions;
  Object? checkError;

  @override
  Future<NotificationsEnabledOptions?> checkPermissions() async {
    if (checkError != null) throw checkError!;
    return permissions;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

NotificationsEnabledOptions _iosPermissions(bool enabled) => NotificationsEnabledOptions(
      isEnabled: enabled,
      isSoundEnabled: enabled,
      isAlertEnabled: enabled,
      isBadgeEnabled: enabled,
      isProvisionalEnabled: false,
      isCriticalEnabled: false,
      isProvidesAppNotificationSettingsEnabled: false,
    );

class _FakeFlnPlugin implements FlutterLocalNotificationsPlugin {
  Object? initError;
  bool hangInit = false;
  Object? launchError;
  bool hangLaunch = false;
  Completer<NotificationAppLaunchDetails?>? launchCompleter;
  NotificationAppLaunchDetails? launchDetails;
  _FakeAndroidPlugin? androidPlugin;
  _FakeIosPlugin? iosPlugin;
  void Function(NotificationResponse)? lastResponseCallback;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback? onDidReceiveBackgroundNotificationResponse,
  }) async {
    lastResponseCallback = onDidReceiveNotificationResponse;
    if (hangInit) return Completer<bool?>().future;
    if (initError != null) throw initError!;
    return true;
  }

  @override
  T? resolvePlatformSpecificImplementation<T extends FlutterLocalNotificationsPlatform>() {
    if (T == AndroidFlutterLocalNotificationsPlugin && androidPlugin != null) {
      return androidPlugin as T;
    }
    if (T == IOSFlutterLocalNotificationsPlugin && iosPlugin != null) {
      return iosPlugin as T;
    }
    return null;
  }

  @override
  Future<NotificationAppLaunchDetails?> getNotificationAppLaunchDetails() async {
    if (launchCompleter != null) return launchCompleter!.future;
    if (hangLaunch) return Completer<NotificationAppLaunchDetails?>().future;
    if (launchError != null) throw launchError!;
    return launchDetails;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLocalNotifier implements LocalNotifier {
  Object? initError;
  bool hangInit = false;
  Object? launchError;
  bool hangLaunch = false;
  String? launchPayload;
  Object? enabledError;
  bool hangEnabled = false;
  bool enabledValue = false;
  void Function(String? payload)? capturedSelect;

  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {
    capturedSelect = onSelectNotification;
    if (hangInit) return Completer<void>().future;
    if (initError != null) throw initError!;
  }

  @override
  Future<String?> getLaunchPayload() async {
    if (hangLaunch) return Completer<String?>().future;
    if (launchError != null) throw launchError!;
    return launchPayload;
  }

  @override
  Future<bool> areNotificationsEnabled() async {
    if (hangEnabled) return Completer<bool>().future;
    if (enabledError != null) throw enabledError!;
    return enabledValue;
  }

  @override
  Future<bool> requestPermissions() async => false;
  @override
  Future<bool> canScheduleExactAlarms() async => true;
  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {}
  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}
  @override
  Future<int> pendingCount() async => 0;
}

class _FakeFirebaseMessaging implements FirebaseMessaging {
  Object? foregroundError;
  bool hangForeground = false;
  Object? initialError;
  bool hangInitial = false;
  Completer<RemoteMessage?>? initialCompleter;
  RemoteMessage? initialMessage;
  bool foregroundConfigured = false;

  @override
  Future<void> setForegroundNotificationPresentationOptions({
    bool alert = false,
    bool badge = false,
    bool sound = false,
  }) async {
    if (hangForeground) return Completer<void>().future;
    if (foregroundError != null) throw foregroundError!;
    foregroundConfigured = true;
  }

  @override
  Future<RemoteMessage?> getInitialMessage() async {
    if (initialCompleter != null) return initialCompleter!.future;
    if (hangInitial) return Completer<RemoteMessage?>().future;
    if (initialError != null) throw initialError!;
    return initialMessage;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FaultyWorkmanager implements Workmanager {
  final List<String> registeredTasks = [];
  Object? syncInitError;
  Object? asyncInitError;
  bool hangInit = false;
  String? failTaskName;
  String? hangTaskName;

  @override
  Future<void> initialize(Function callbackDispatcher, {bool isInDebugMode = false}) {
    if (syncInitError != null) throw syncInitError!;
    if (hangInit) return Completer<void>().future;
    if (asyncInitError != null) return Future<void>.error(asyncInitError!);
    return Future<void>.value();
  }

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    String? tag,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    Duration? initialDelay,
    Constraints? constraints,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    Map<String, dynamic>? inputData,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) {
    if (hangTaskName == taskName) return Completer<void>().future;
    if (failTaskName == taskName) {
      return Future<void>.error(PlatformException(code: 'wm_fail', message: taskName));
    }
    registeredTasks.add(taskName);
    return Future<void>.value();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<_CapturedError> _installCaptureSink() {
  final captured = <_CapturedError>[];
  ErrorReporting.resetForTesting();
  ErrorReporting.gate.reset();
  ErrorReporting.debugSink = (error, _, tags) {
    captured.add((error: error, tags: Map<String, String>.from(tags)));
  };
  addTearDown(() {
    ErrorReporting.debugSink = null;
    ErrorReporting.resetForTesting();
    ErrorReporting.gate.reset();
  });
  return captured;
}

void _registerLocalNotifierTests() {
  group('LocalNotifierImpl startup isolation', () {
    test('catches PlatformException in initialize and captures startup_notifications tag', () async {
      final captured = _installCaptureSink();
      final plugin = _FakeFlnPlugin()..initError = PlatformException(code: 'init_err');
      final notifier = LocalNotifierImpl(plugin: plugin, startupTimeout: _shortTimeout);

      await notifier.initialize();

      expect(captured, hasLength(1));
      expect(captured.single.error, isA<PlatformException>());
      expect(captured.single.tags['section'], 'startup_notifications');
      expect(captured.single.tags['source'], 'local_notifications_init');
    });

    test('times out hung initialize within startupTimeout and reports TimeoutException', () async {
      final captured = _installCaptureSink();
      final plugin = _FakeFlnPlugin()..hangInit = true;
      final notifier = LocalNotifierImpl(plugin: plugin, startupTimeout: _shortTimeout);

      await notifier.initialize();

      expect(captured, hasLength(1));
      expect(captured.single.error, isA<TimeoutException>());
      expect(captured.single.tags['source'], 'local_notifications_init');
    });

    test('isolates per-channel creation errors and continues creating remaining channels', () async {
      final captured = _installCaptureSink();
      final android = _FakeAndroidPlugin()..failChannelId = NotificationChannels.verse;
      final plugin = _FakeFlnPlugin()..androidPlugin = android;
      final notifier = LocalNotifierImpl(plugin: plugin, startupTimeout: _shortTimeout);

      await notifier.initialize();

      expect(android.createdChannels, hasLength(LocalNotifierImpl.channels.length - 1));
      expect(captured, hasLength(1));
      expect(captured.single.tags['source'], 'local_notifications_channel');
    });

    test('getLaunchPayload returns payload normally and fails open on throw', () async {
      final captured = _installCaptureSink();
      final okPlugin = _FakeFlnPlugin()
        ..launchDetails = const NotificationAppLaunchDetails(
          true,
          notificationResponse: NotificationResponse(
            notificationResponseType: NotificationResponseType.selectedNotification,
            payload: '/readings',
          ),
        );
      final okNotifier = LocalNotifierImpl(plugin: okPlugin, startupTimeout: _shortTimeout);
      expect(await okNotifier.getLaunchPayload(), '/readings');
      expect(captured, isEmpty);

      final throwingPlugin = _FakeFlnPlugin()..launchError = MissingPluginException('missing');
      expect(
        await LocalNotifierImpl(plugin: throwingPlugin, startupTimeout: _shortTimeout).getLaunchPayload(),
        isNull,
      );

      expect(captured, hasLength(1));
      expect(captured.single.error, isA<MissingPluginException>());
      expect(captured.single.tags['source'], 'local_notifications_launch_payload');
    });
  });
}

void _registerPushEnvTests() {
  group('push_env_io startup permission isolation', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      push_env_io.resetPushEnvForTest();
      push_env_io.debugPushPermissionTimeout = _shortTimeout;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, null);
      push_env_io.resetPushEnvForTest();
    });

    test('initPushStore fails open when SharedPreferences stalls past timeout', () async {
      final captured = _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      push_env_io.debugSharedPreferencesLoader = () => Completer<SharedPreferences>().future;

      await push_env_io.initPushStore();

      expect(captured, isNotEmpty);
      expect(captured.first.error, isA<TimeoutException>());
      expect(captured.first.tags['section'], 'startup_notifications');
    });

    test('late SharedPreferences load is retained and persists pending asked flag and storage writes', () async {
      final captured = _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, (_) async => {'notificationsAllowed': false});
      push_env_io.debugLocalNotifierFactory = () => _FakeLocalNotifier();

      final prefsCompleter = Completer<SharedPreferences>();
      push_env_io.debugSharedPreferencesLoader = () => prefsCompleter.future;

      await push_env_io.initPushStore();
      expect(captured.any((c) => c.error is TimeoutException), isTrue);

      await push_env_io.requestPermission();
      push_env_io.writeStorage('pending_key', 'pending_val');

      final prefs = await SharedPreferences.getInstance();
      prefsCompleter.complete(prefs);
      await Future<void>.delayed(Duration.zero);

      expect(prefs.getBool('church_portal_notif_asked'), isTrue);
      expect(prefs.getString('pending_key'), 'pending_val');
    });

    test('late SharedPreferences load persists asked flag for subsequent requestPermission calls', () async {
      _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, (_) async => {'notificationsAllowed': false});
      push_env_io.debugLocalNotifierFactory = () => _FakeLocalNotifier();

      final prefsCompleter = Completer<SharedPreferences>();
      push_env_io.debugSharedPreferencesLoader = () => prefsCompleter.future;

      await push_env_io.initPushStore();
      final prefs = await SharedPreferences.getInstance();
      prefsCompleter.complete(prefs);
      await Future<void>.delayed(Duration.zero);

      await push_env_io.requestPermission();
      expect(prefs.getBool('church_portal_notif_asked'), isTrue);
    });

    test('refreshPermission fails open when Android diagnostics channel stalls', () async {
      final captured = _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, (_) => Completer<Object?>().future);

      final perm = await push_env_io.refreshPermission(timeout: _shortTimeout);

      expect(perm, 'default');
      expect(captured, isNotEmpty);
      expect(captured.any((c) => c.error is TimeoutException), isTrue);
      expect(captured.any((c) => c.tags['source'] == 'push_env_diagnostics'), isTrue);
    });

    test('refreshPermission falls back to LocalNotifier when diagnostics throws and bounds hang', () async {
      final captured = _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, (_) => throw MissingPluginException('no channel'));
      push_env_io.debugLocalNotifierFactory = () => _FakeLocalNotifier()..hangEnabled = true;

      final perm = await push_env_io.refreshPermission(timeout: _shortTimeout);

      expect(perm, 'default');
      expect(captured.any((c) => c.tags['source'] == 'push_env_diagnostics'), isTrue);
      expect(captured.any((c) => c.tags['source'] == 'push_env_local_permission'), isTrue);
    });

    test('refreshPermission resolves granted when Android diagnostics reports allowed', () async {
      final captured = _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, (_) async => {'notificationsAllowed': true});

      final perm = await push_env_io.refreshPermission();

      expect(perm, 'granted');
      expect(captured, isEmpty);
    });
  });
}

void _registerPushMessagingTests() {
  group('PushMessaging.initialize isolation', () {
    late StreamController<RemoteMessage> onMessageCtrl;
    late StreamController<RemoteMessage> onOpenedCtrl;

    setUp(() {
      onMessageCtrl = StreamController<RemoteMessage>.broadcast();
      onOpenedCtrl = StreamController<RemoteMessage>.broadcast();
      PushMessaging.resetForTesting();
      PushMessaging.debugOnBackgroundMessage = (_) {};
      PushMessaging.debugOnMessage = onMessageCtrl.stream;
      PushMessaging.debugOnMessageOpenedApp = onOpenedCtrl.stream;
    });

    tearDown(() async {
      PushMessaging.resetForTesting();
      await onMessageCtrl.close();
      await onOpenedCtrl.close();
    });

    test('routes initial message even when foreground presentation options time out', () async {
      final captured = _installCaptureSink();
      final routes = <String>[];
      final fakeFcm = _FakeFirebaseMessaging()
        ..hangForeground = true
        ..initialMessage = const RemoteMessage(data: {'link': '/mass-schedule'});

      await PushMessaging.initialize(
        onSelectRoute: routes.add,
        messagingInstance: fakeFcm,
        timeout: _shortTimeout,
      );

      expect(routes, ['/mass-schedule']);
      expect(captured, hasLength(1));
      expect(captured.single.error, isA<TimeoutException>());
      expect(captured.single.tags['source'], 'fcm_foreground_options');
    });

    test('captures getInitialMessage timeout and throw without escaping', () async {
      final captured = _installCaptureSink();
      final hungFcm = _FakeFirebaseMessaging()..hangInitial = true;
      await PushMessaging.initialize(messagingInstance: hungFcm, timeout: _shortTimeout);

      final errFcm = _FakeFirebaseMessaging()..initialError = PlatformException(code: 'fcm_err');
      await PushMessaging.initialize(messagingInstance: errFcm, timeout: _shortTimeout);

      expect(captured, hasLength(2));
      expect(captured[0].error, isA<TimeoutException>());
      expect(captured[1].error, isA<PlatformException>());
      expect(captured.every((c) => c.tags['source'] == 'fcm_initial_message'), isTrue);
    });

    test('routes late-arriving initial FCM message after startup timeout without discarding it', () async {
      final captured = _installCaptureSink();
      final routes = <String>[];
      final initialCompleter = Completer<RemoteMessage?>();
      final slowFcm = _FakeFirebaseMessaging()..initialCompleter = initialCompleter;

      await PushMessaging.initialize(
        onSelectRoute: routes.add,
        messagingInstance: slowFcm,
        timeout: _shortTimeout,
      );

      expect(routes, isEmpty);
      expect(captured, hasLength(1));
      expect(captured.single.error, isA<TimeoutException>());
      expect(captured.single.tags['source'], 'fcm_initial_message');

      initialCompleter.complete(const RemoteMessage(data: {'link': '/mass-schedule'}));
      await Future<void>.delayed(Duration.zero);

      expect(routes, ['/mass-schedule']);
    });
  });
}

void _registerWorkmanagerTests() {
  group('registerAndroidBackgroundWorkWith isolation', () {
    test('captures synchronous throw, async error, and timeout in initialize without registering tasks', () async {
      final captured = _installCaptureSink();

      final syncWm = _FaultyWorkmanager()..syncInitError = StateError('sync boom');
      await registerAndroidBackgroundWorkWith(syncWm, timeout: _shortTimeout);
      expect(syncWm.registeredTasks, isEmpty);

      final asyncWm = _FaultyWorkmanager()..asyncInitError = PlatformException(code: 'async_boom');
      await registerAndroidBackgroundWorkWith(asyncWm, timeout: _shortTimeout);
      expect(asyncWm.registeredTasks, isEmpty);

      final hungWm = _FaultyWorkmanager()..hangInit = true;
      await registerAndroidBackgroundWorkWith(hungWm, timeout: _shortTimeout);
      expect(hungWm.registeredTasks, isEmpty);

      expect(captured, hasLength(3));
      expect(captured.every((c) => c.tags['source'] == 'workmanager_init'), isTrue);
    });

    test('continues registering readings prefetch when replenish task fails or times out', () async {
      final captured = _installCaptureSink();
      final wm = _FaultyWorkmanager()..failTaskName = 'notificationReplenishment';

      await registerAndroidBackgroundWorkWith(wm, timeout: _shortTimeout);

      expect(wm.registeredTasks, [readingsPrefetchTaskName]);
      expect(captured, hasLength(1));
      expect(captured.single.tags['source'], 'workmanager_replenish_task');
    });

    test('web stub registerAndroidBackgroundWork completes cleanly as no-op', () async {
      await expectLater(notify_stub.registerAndroidBackgroundWork(), completes);
    });
  });
}

void _registerMainBootstrapTests() {
  group('main.dart pre-render and post-frame native bootstrap', () {
    test('pre-render queues cold-start payload and fails open on timeout', () async {
      final captured = _installCaptureSink();
      consumePendingNotificationRoute();

      final okNotifier = _FakeLocalNotifier()..launchPayload = '/feasts';
      await initNativeNotificationsPreRender(
        platform: TargetPlatform.android,
        notifier: okNotifier,
        timeout: _shortTimeout,
      );
      expect(consumePendingNotificationRoute(), '/feasts');
      expect(captured, isEmpty);

      final hungNotifier = _FakeLocalNotifier()..hangInit = true;
      await initNativeNotificationsPreRender(
        platform: TargetPlatform.android,
        notifier: hungNotifier,
        timeout: _shortTimeout,
      );
      expect(captured, hasLength(1));
      expect(captured.single.error, isA<TimeoutException>());
      expect(captured.single.tags['source'], 'pre_render_local_notifications');
    });

    test('pre-render bounds wait yet still navigates when cold-start launch payload arrives late', () async {
      final captured = _installCaptureSink();
      final navigated = <String>[];
      final launchCompleter = Completer<NotificationAppLaunchDetails?>();
      final plugin = _FakeFlnPlugin()..launchCompleter = launchCompleter;
      final notifier = LocalNotifierImpl(plugin: plugin, startupTimeout: _shortTimeout);

      await initNativeNotificationsPreRender(
        platform: TargetPlatform.android,
        notifier: notifier,
        onNavigate: navigated.add,
        timeout: _shortTimeout,
      );

      expect(navigated, isEmpty);
      expect(captured, hasLength(1));
      expect(captured.single.error, isA<TimeoutException>());
      expect(captured.single.tags['source'], 'pre_render_local_notifications');

      launchCompleter.complete(
        const NotificationAppLaunchDetails(
          true,
          notificationResponse: NotificationResponse(
            notificationResponseType: NotificationResponseType.selectedNotification,
            payload: '/readings',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(navigated, ['/readings']);
    });

    test('post-frame isolates failures so remaining steps still execute and routes FCM payload', () async {
      final captured = _installCaptureSink();
      consumePendingNotificationRoute();
      var wmCalled = false;

      await runPostFrameNativeNotifications(
        platform: TargetPlatform.android,
        refreshPermission: () => Future<String>.error(StateError('perm fail')),
        initMessaging: (onSelectRoute) async => onSelectRoute('/news'),
        registerBackgroundWork: () async {
          wmCalled = true;
        },
      );

      expect(wmCalled, isTrue);
      expect(consumePendingNotificationRoute(), '/news');
      expect(captured, hasLength(1));
      expect(captured.single.tags['source'], 'post_frame_permission_refresh');
    });

    test('initPushStore still refreshes OS permission when SharedPreferences times out (#27)', () async {
      final captured = _installCaptureSink();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      push_env_io.debugPushPermissionTimeout = const Duration(milliseconds: 25);
      push_env_io.debugSharedPreferencesLoader = () => Completer<SharedPreferences>().future;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_deviceChannel, (_) async => {'notificationsAllowed': true});

      await push_env_io.initPushStore();

      expect(push_env_io.getPermission(), 'granted');
      expect(captured.any((c) => c.tags['source'] == 'push_store_prefs'), isTrue);
    });

    test('post-frame notifies onPermissionRefreshed when permission refresh succeeds (#27)', () async {
      var invalidated = 0;
      await runPostFrameNativeNotifications(
        platform: TargetPlatform.android,
        refreshPermission: () async => 'granted',
        onPermissionRefreshed: () => invalidated++,
        initMessaging: (_) async {},
        registerBackgroundWork: () async {},
      );
      expect(invalidated, 1);
    });
  });
}

_FakeIosPlugin _mountGrantedIosProbe() {
  final ios = _FakeIosPlugin()..permissions = _iosPermissions(true);
  final plugin = _FakeFlnPlugin()..iosPlugin = ios;
  push_env_io.debugLocalNotifierFactory = () => LocalNotifierImpl(plugin: plugin);
  return ios;
}

void _registerIosPermissionProbeTests() {
  group('push_env_io iOS permission probe resilience', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      push_env_io.resetPushEnvForTest();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      push_env_io.resetPushEnvForTest();
    });

    test('preserves cached granted permission when iOS checkPermissions throws', () async {
      final captured = _installCaptureSink();
      final ios = _mountGrantedIosProbe();
      expect(await push_env_io.refreshPermission(), 'granted');

      ios.checkError = PlatformException(code: 'probe_failed', message: 'boom');
      final afterError = await push_env_io.refreshPermission();

      expect([afterError, push_env_io.getPermission()], ['granted', 'granted']);
      expect(captured.any((c) => c.tags['source'] == 'push_env_local_permission'), isTrue);
    });

    test('preserves cached granted permission when iOS checkPermissions returns null', () async {
      final captured = _installCaptureSink();
      final ios = _mountGrantedIosProbe();
      expect(await push_env_io.refreshPermission(), 'granted');

      ios.permissions = null;
      final afterNull = await push_env_io.refreshPermission();

      expect([afterNull, push_env_io.getPermission()], ['granted', 'granted']);
      expect(captured.any((c) => c.tags['source'] == 'push_env_local_permission'), isTrue);
    });

    test('replaces cached granted permission on explicit iOS denial', () async {
      final captured = _installCaptureSink();
      final ios = _mountGrantedIosProbe();
      expect(await push_env_io.refreshPermission(), 'granted');

      ios.permissions = _iosPermissions(false);
      final afterDenial = await push_env_io.refreshPermission();

      expect([afterDenial, push_env_io.getPermission()], ['default', 'default']);
      expect(captured, isEmpty);
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _registerLocalNotifierTests();
  _registerPushEnvTests();
  _registerIosPermissionProbeTests();
  _registerPushMessagingTests();
  _registerWorkmanagerTests();
  _registerMainBootstrapTests();
}
