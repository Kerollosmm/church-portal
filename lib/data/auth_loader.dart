import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'auth_loader_stub.dart' if (dart.library.js_interop) 'auth_loader_web.dart' as impl;

export 'auth_loader_stub.dart' if (dart.library.js_interop) 'auth_loader_web.dart';

/// Maximum time to wait for the deferred Firebase Auth JS module to load.
const Duration kAuthScriptLoadTimeout = Duration(seconds: 10);

Future<void>? _authLoadFuture;
int _loadAttempt = 0;

/// Optional test hook invoked whenever [ensureFirebaseAuthLoaded] is called.
@visibleForTesting
void Function()? debugOnEnsureFirebaseAuthLoaded;

/// Optional test hook overriding the script loader when [loader] is omitted.
@visibleForTesting
Future<void> Function()? debugAuthScriptLoader;

/// Returns [baseUrl] unchanged on initial attempt `0`, or appends a distinct
/// `retry` query parameter on retries (`attempt >= 1`) so browsers bypass any
/// cached failure or still-pending in-flight fetch in the ES module map.
@visibleForTesting
String authScriptUrlForAttempt(String baseUrl, int attempt) {
  if (attempt <= 0) return baseUrl;
  final separator = baseUrl.contains('?') ? '&' : '?';
  return '$baseUrl${separator}retry=$attempt';
}

/// Ensures the Firebase Auth JS SDK is loaded on web (single-flight).
///
/// Concurrent and repeated calls share the cached [Future]. If loading fails
/// or exceeds [timeout], the cache clears so a subsequent retry can succeed
/// via a distinct module URL (`?retry=N`).
Future<void> ensureFirebaseAuthLoaded({
  Future<void> Function()? loader,
  Duration timeout = kAuthScriptLoadTimeout,
}) {
  debugOnEnsureFirebaseAuthLoaded?.call();
  final existing = _authLoadFuture;
  if (existing != null) return existing;
  final customLoader = loader ?? debugAuthScriptLoader;
  final attempt = customLoader == null ? _loadAttempt++ : 0;
  late final Future<void> pending;
  pending = Future<void>.sync(
    customLoader ??
        () => impl.ensureFirebaseAuthScript(
              urlForBase: (baseUrl) => authScriptUrlForAttempt(baseUrl, attempt),
            ),
  )
      .timeout(timeout)
      .catchError((Object error, StackTrace stack) {
    if (identical(_authLoadFuture, pending)) {
      _authLoadFuture = null;
    }
    Error.throwWithStackTrace(error, stack);
  });
  _authLoadFuture = pending;
  return pending;
}

/// Clears the cached auth-loader state for isolated tests.
@visibleForTesting
void resetAuthLoaderForTesting() {
  _authLoadFuture = null;
  _loadAttempt = 0;
  debugOnEnsureFirebaseAuthLoaded = null;
  debugAuthScriptLoader = null;
}
