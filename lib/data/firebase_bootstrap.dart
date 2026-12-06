import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../firebase_options.dart';
import 'firebase_bootstrap_auth_stub.dart' if (dart.library.js_interop) 'firebase_bootstrap_auth_web.dart' as auth_probe;

class FirebaseStatus {
  final bool available;
  final bool appCheckActive;
  final String? error;
  const FirebaseStatus({required this.available, this.appCheckActive = false, this.error});
  static const unavailable = FirebaseStatus(available: false);
}

/// Pure configuration check for whether App Check can activate on this build
/// (mirrors `selectAppCheckPlan(...).activate` without pulling `firebase_app_check`).
bool isAppCheckConfigured({
  required bool isWeb,
  required bool debug,
  required String siteKey,
}) =>
    !isWeb || debug || AppConfig.isUsableSiteKey(siteKey);

/// Default on-disk Firestore cache size threshold on web (40 MB).
const int kFirestoreCacheSizeBytes = 40 * 1024 * 1024;

/// On-disk Firestore cache size threshold on native platforms (100 MB).
const int kNativeFirestoreCacheSizeBytes = 100 * 1024 * 1024;

/// Firestore [Settings] for the current platform.
///
/// On web (`isWeb == true`), enables multi-tab IndexedDB synchronization via
/// [WebPersistentMultipleTabManager] so concurrent tabs on the same origin
/// (e.g. a public route alongside `/admin`, multiple `/admin` tabs, PWA + tab,
/// or fast reloads across `pagehide`) share the persistence lease instead of
/// failing with `failed-precondition` and poisoning the JS SDK `AsyncQueue`
/// (`b815`, Sentry `CHURCH-PORTAL-A/B/C/D/E/G/K`).
///
/// On native platforms (`isWeb == false`), raises persistence cache to
/// [kNativeFirestoreCacheSizeBytes] (100 MB) and keeps
/// [Settings.webPersistentTabManager] `null` so Android/iOS stay native.
Settings firestoreSettings({required bool isWeb}) => Settings(
      persistenceEnabled: true,
      cacheSizeBytes: isWeb ? kFirestoreCacheSizeBytes : kNativeFirestoreCacheSizeBytes,
      webPersistentTabManager: isWeb ? const WebPersistentMultipleTabManager() : null,
    );

const _deferredAuthInteropTokens = <String>[
  'firebase_auth',
  'indexedDBLocalPersistence',
  'browserLocalPersistence',
  'browserSessionPersistence',
  'initializeAuth',
  'debugErrorMap',
  'browserPopupRedirectResolver',
  'getAuthInstance',
  'FirebaseAuthWeb',
];

bool _matchesDeferredAuthInterop(Object error, StackTrace? stackTrace) {
  final detail = stackTrace == null ? '$error' : '$error\n$stackTrace';
  return _deferredAuthInteropTokens.any(detail.contains);
}

/// True when `Firebase.initializeApp` threw specifically because web plugin
/// registration ran `FirebaseAuthWeb`'s `ensurePluginInitialized` while
/// `firebase-auth.js` was intentionally deferred via `flutterfire_ignore_scripts`
/// (after `firebase-app.js`, Firestore, and the `[DEFAULT]` app succeeded).
///
/// Unrelated initialization errors (such as App Check `localStorage` access
/// errors) return `false` so [bootstrapFirebase] preserves the unavailable/seed
/// fallback path.
@visibleForTesting
bool isDeferredAuthInitFailure({
  required bool webAuthDeferred,
  required bool hasDefaultApp,
  required Object error,
  StackTrace? stackTrace,
}) {
  if (!webAuthDeferred) return false;
  if (!hasDefaultApp) return false;
  if (error is TimeoutException) return false;
  if (error is FirebaseException) return false;
  return _matchesDeferredAuthInterop(error, stackTrace);
}

bool _hasDefaultFirebaseApp() {
  if (!kIsWeb) return false;
  try {
    return Firebase.apps.any((a) => a.name == defaultFirebaseAppName);
  } catch (_) {
    return false;
  }
}

bool _recoverDeferredAuthFailure(Object error, StackTrace stackTrace) =>
    isDeferredAuthInitFailure(
      webAuthDeferred: kIsWeb && auth_probe.isFirebaseAuthScriptDeferred(),
      hasDefaultApp: _hasDefaultFirebaseApp(),
      error: error,
      stackTrace: stackTrace,
    );

/// Initialises Firebase if this platform has a real configuration. Never
/// throws: on any failure the app keeps running on bundled seed data.
Future<FirebaseStatus> bootstrapFirebase() async {
  final options = DefaultFirebaseOptions.currentPlatformOrNull;
  if (options == null) {
    return const FirebaseStatus(available: false, error: 'Firebase not configured for this platform');
  }
  try {
    await Firebase.initializeApp(options: options).timeout(const Duration(seconds: 10));
  } catch (e, st) {
    if (!_recoverDeferredAuthFailure(e, st)) {
      debugPrint('Firebase init failed, using seed data: $e');
      return FirebaseStatus(available: false, error: '$e');
    }
  }

  // Offline cache: content stays readable without network after first load.
  // On web, multi-tab synchronization prevents exclusive-lease collisions.
  try {
    FirebaseFirestore.instance.settings = firestoreSettings(isWeb: kIsWeb);
  } catch (e) {
    debugPrint('Firestore settings: $e');
  }

  // App Check is activated lazily, on the first assistant use
  // (`ensureAppCheckActivated` in `app_check_providers.dart`, ADR-037): it
  // only protects Firebase AI Logic (Firestore is not enforced — see
  // docs/memory-bank/05-firebase.md), and activating it here loaded
  // reCAPTCHA Enterprise (~700 KiB of script, a Google iframe and a token
  // exchange) on every public page and held the first frame until it
  // answered. `appCheckActive` now says App Check is configured for this
  // build, which is what gates the assistant.
  final active = isAppCheckConfigured(
    isWeb: kIsWeb,
    debug: kDebugMode || AppConfig.forceAppCheckDebug,
    siteKey: AppConfig.recaptchaSiteKey,
  );
  return FirebaseStatus(available: true, appCheckActive: active);
}
