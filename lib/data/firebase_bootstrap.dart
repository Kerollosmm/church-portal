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

/// On-disk Firestore cache size threshold on native platforms (100 MB).
const int kNativeFirestoreCacheSizeBytes = 100 * 1024 * 1024;

/// Firestore [Settings] for the current platform.
///
/// On web (`isWeb == true`), uses in-memory caching (`persistenceEnabled: false`,
/// `MemoryLocalCache` in `cloud_firestore_web`) rather than IndexedDB persistence.
/// Multi-tab IndexedDB persistence (`WebPersistentMultipleTabManager`) relies on
/// cross-tab primary-lease election (`IndexedDbPersistence` + `localStorage`),
/// which under Chrome/Safari background-tab throttling or concurrent tab opens
/// throws `FirebaseError [firestore/unavailable] Failed to obtain primary lease`
/// and stalls public and `/admin` page loads for 10–17 seconds. With
/// `MemoryLocalCache`, every web tab connects directly without lease contention
/// while preserving in-session query/media caching and bundled seed offline
/// fallback (`SeedRepository` / `guardSeeded`).
///
/// On native platforms (`isWeb == false`), enables on-disk persistence with a
/// [kNativeFirestoreCacheSizeBytes] (100 MB) cache and keeps
/// [Settings.webPersistentTabManager] `null`.
Settings firestoreSettings({required bool isWeb}) => isWeb
    ? const Settings(
        persistenceEnabled: false,
      )
    : const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: kNativeFirestoreCacheSizeBytes,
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
