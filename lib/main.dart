import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'config/app_config.dart';
import 'core/connectivity_env.dart';
import 'core/content_ready.dart';
import 'core/install_env.dart';
import 'core/locale_storage.dart';
import 'core/push_env.dart';
import 'core/semantics_scroll_guard.dart';
import 'data/content_repository.dart';
import 'data/error_reporting.dart';
import 'data/firebase_bootstrap.dart';
import 'data/media_repository.dart';
import 'data/seed_data.dart';
import 'domain/cairo_time.dart';
import 'data/local_notifications.dart';
import 'data/push_messaging.dart';
import 'router.dart';
import 'state/notify_bootstrap.dart';
import 'state/providers.dart';

// Retained for the app lifetime on web so Flutter keeps the semantics tree active.
// ignore: unused_element
SemanticsHandle? _webSemanticsHandle;

/// Enables Flutter's semantics tree on web so screen readers and keyboard
/// navigation reach main content without waiting for an activation gesture.
/// Returns `null` on non-web platforms.
@visibleForTesting
SemanticsHandle? ensureWebSemantics({bool isWeb = kIsWeb}) {
  if (!isWeb) return null;
  installWebSemanticsScrollGuard();
  return SemanticsBinding.instance.ensureSemantics();
}

/// Schedules web semantics activation once real content is visible and the
/// browser is idle ([ContentReady.whenIdle]), avoiding pre-ready DOM semantics
/// syncs behind `#splash` while keeping [ContentReady.maxWait] (9 s) as the
/// fallback cap. No-ops on non-web platforms.
@visibleForTesting
Future<void> scheduleWebSemantics({bool isWeb = kIsWeb}) {
  if (!isWeb) return Future<void>.value();
  return ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) {
    _webSemanticsHandle ??= ensureWebSemantics(isWeb: true);
  });
}

/// Disposes and clears the retained web semantics handle between tests.
@visibleForTesting
void resetWebSemanticsForTest() {
  _webSemanticsHandle?.dispose();
  _webSemanticsHandle = null;
  disposeWebSemanticsScrollGuard();
}

/// Sentry error tracking (ADR-034) wraps the whole start-up when a DSN is
/// configured (release builds, or `--dart-define=SENTRY_DSN=…`); otherwise
/// the app simply starts.
Future<void> main() => ErrorReporting.run(_start);

Future<void> _start() async {
  WidgetsFlutterBinding.ensureInitialized();
  ContentReady.publishBuildCommit(AppConfig.gitSha);
  unawaited(scheduleWebSemantics());
  usePathUrlStrategy(); // clean URLs (/mass-schedule) — Hosting rewrites to index.html
  // Fonts are bundled (assets/fonts, SIL OFL 1.1): no runtime font fetch.
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in const [
      ('IBM Plex Sans Arabic', 'IBMPlexSansArabic'),
      ('Lalezar', 'Lalezar'),
      ('Aref Ruqaa', 'ArefRuqaa'),
    ]) {
      yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/fonts/$file-OFL.txt'));
    }
  });
  CairoTime.ensureInitialized();

  final results = await Future.wait([
    bootstrapFirebase(),
    initLanguageStore(),
    initInstallStore(),
    initPushStore(),
    initConnectivityEnv().timeout(const Duration(milliseconds: 500), onTimeout: () {}),
  ]);
  final status = results[0] as FirebaseStatus;
  const connectivity = PlatformConnectivityEnv();

  final ContentRepository repo = status.available
      ? FirestoreRepository(
          FirebaseFirestore.instance,
          null,
          isOffline: () => !connectivity.isOnline,
        )
      : SeedRepository(await SeedData.load());
  await _prewarmRepository(repo);
  final MediaRepository? media =
      status.available ? createPublicMediaRepository(FirebaseFirestore.instance) : null;

  if (!kIsWeb) {
    await initNativeNotificationsPreRender();
  }

  final container = ProviderContainer(
    overrides: [
      firebaseStatusProvider.overrideWithValue(status),
      repositoryProvider.overrideWithValue(repo),
      mediaRepositoryProvider.overrideWithValue(media),
    ],
  );
  runApp(UncontrolledProviderScope(
    container: container,
    child: const ChurchPortalApp(),
  ));

  if (!kIsWeb) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(runPostFrameNativeNotifications(
        onPermissionRefreshed: () => container.invalidate(pushPermissionProvider),
      ));
    });
  }
}

Future<void> _prewarmRepository(ContentRepository repo) async {
  if (repo is! FirestoreRepository) return;
  repo.prewarmBootstrap();
  if (kIsWeb) await Future<void>.delayed(Duration.zero);
}

const Duration _nativePreRenderTimeout = Duration(seconds: 2);

bool _supportsLocalNotifications(TargetPlatform platform) =>
    platform == TargetPlatform.android ||
    platform == TargetPlatform.iOS ||
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.linux;

/// Runs launch-critical local notification setup and cold-start launch-payload
/// lookup before the first frame, strictly bounded to [timeout].
@visibleForTesting
Future<void> initNativeNotificationsPreRender({
  TargetPlatform? platform,
  LocalNotifier? notifier,
  void Function(String payload)? onNavigate,
  Duration timeout = _nativePreRenderTimeout,
}) async {
  final target = platform ?? defaultTargetPlatform;
  if (!_supportsLocalNotifications(target)) return;
  final navigate = onNavigate ?? navigateToNotification;

  final setup = _runPreRenderLocalSetup(notifier ?? LocalNotifier(), navigate).catchError(
    (Object e, StackTrace st) {
      ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'pre_render_local_notifications');
    },
  );
  try {
    await setup.timeout(timeout);
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: 'pre_render_local_notifications');
  }
}

Future<void> _runPreRenderLocalSetup(
  LocalNotifier notifier,
  void Function(String payload) navigate,
) async {
  await notifier.initialize(
    onSelectNotification: (payload) {
      if (payload != null && payload.isNotEmpty) navigate(payload);
    },
  );
  final launchPayload = await notifier.getLaunchPayload();
  if (launchPayload != null && launchPayload.isNotEmpty) navigate(launchPayload);
}

/// Runs non-launch-critical native notification tasks after the first frame is
/// scheduled so permission refresh, FCM setup, and WorkManager registration
/// cannot block or abort cold launch.
@visibleForTesting
Future<void> runPostFrameNativeNotifications({
  TargetPlatform? platform,
  Future<Object?> Function()? refreshPermission,
  void Function()? onPermissionRefreshed,
  Future<void> Function(void Function(String route) onSelectRoute)? initMessaging,
  Future<void> Function()? registerBackgroundWork,
}) async {
  final target = platform ?? defaultTargetPlatform;

  if (_supportsLocalNotifications(target)) {
    await _runGuardedBootstrapStep(
      'post_frame_permission_refresh',
      () async {
        await (refreshPermission ?? const PlatformPushEnv().refreshPermission)()
            .timeout(_nativePreRenderTimeout);
        onPermissionRefreshed?.call();
        return null;
      },
    );
  }
  if (target == TargetPlatform.android || target == TargetPlatform.iOS) {
    await _runGuardedBootstrapStep(
      'post_frame_fcm_init',
      () => (initMessaging ?? (cb) => PushMessaging.initialize(onSelectRoute: cb))(navigateToNotification),
    );
  }
  if (target == TargetPlatform.android) {
    await _runGuardedBootstrapStep(
      'post_frame_workmanager',
      () => (registerBackgroundWork ?? registerAndroidBackgroundWork)(),
    );
  }
}

Future<void> _runGuardedBootstrapStep(String source, Future<Object?> Function() action) async {
  try {
    await action();
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'startup_notifications', source: source);
  }
}
