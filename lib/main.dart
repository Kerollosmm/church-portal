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
    await _initNativeNotifications();
  }

  runApp(ProviderScope(
    overrides: [
      firebaseStatusProvider.overrideWithValue(status),
      repositoryProvider.overrideWithValue(repo),
      mediaRepositoryProvider.overrideWithValue(media),
    ],
    child: const ChurchPortalApp(),
  ));
}

Future<void> _prewarmRepository(ContentRepository repo) async {
  if (repo is! FirestoreRepository) return;
  repo.prewarmBootstrap();
  if (kIsWeb) await Future<void>.delayed(Duration.zero);
}

Future<void> _initNativeNotifications() async {
  final isAndroid = defaultTargetPlatform == TargetPlatform.android;
  final isApple = defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;
  final isLinux = defaultTargetPlatform == TargetPlatform.linux;

  if (isAndroid || isApple || isLinux) {
    final notifier = LocalNotifier();
    await notifier.initialize(
      onSelectNotification: (payload) {
        if (payload != null && payload.isNotEmpty) {
          navigateToNotification(payload);
        }
      },
    );
    final launchPayload = await notifier.getLaunchPayload();
    if (launchPayload != null && launchPayload.isNotEmpty) {
      navigateToNotification(launchPayload);
    }
    // Re-check OS permission now that flutter_local_notifications is initialized.
    await const PlatformPushEnv().refreshPermission();
  }

  if (isAndroid || defaultTargetPlatform == TargetPlatform.iOS) {
    await PushMessaging.initialize(
      onSelectRoute: (route) {
        navigateToNotification(route);
      },
    );
  }

  if (isAndroid) {
    registerAndroidBackgroundWork();
  }
}
