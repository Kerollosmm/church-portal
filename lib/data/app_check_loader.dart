import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'app_check_loader_stub.dart' if (dart.library.js_interop) 'app_check_loader_web.dart' as impl;

export 'app_check_loader_stub.dart' if (dart.library.js_interop) 'app_check_loader_web.dart';

/// Maximum time to wait for the deferred Firebase App Check JS module to load.
const Duration kAppCheckScriptLoadTimeout = Duration(seconds: 10);

Future<void>? _appCheckLoadFuture;
int _appCheckLoadAttempt = 0;

/// Optional test hook invoked whenever [ensureFirebaseAppCheckLoaded] is called.
@visibleForTesting
void Function()? debugOnEnsureFirebaseAppCheckLoaded;

/// Optional test hook overriding the script loader when [loader] is omitted.
@visibleForTesting
Future<void> Function()? debugAppCheckScriptLoader;

/// Returns [baseUrl] unchanged on attempt `0`, or appends a distinct `retry`
/// query parameter on retries (`attempt >= 1`) so browsers bypass any cached
/// failure or still-pending fetch in the ES module map.
@visibleForTesting
String appCheckScriptUrlForAttempt(String baseUrl, int attempt) {
  if (attempt <= 0) return baseUrl;
  final separator = baseUrl.contains('?') ? '&' : '?';
  return '$baseUrl${separator}retry=$attempt';
}

/// Ensures the Firebase App Check JS SDK is loaded on web (single-flight).
///
/// Concurrent and repeated calls share the cached [Future]. If loading fails
/// or exceeds [timeout], the cache clears so a subsequent retry can succeed
/// via a distinct module URL (`?retry=N`).
Future<void> ensureFirebaseAppCheckLoaded({
  Future<void> Function()? loader,
  Duration timeout = kAppCheckScriptLoadTimeout,
}) {
  debugOnEnsureFirebaseAppCheckLoaded?.call();
  final existing = _appCheckLoadFuture;
  if (existing != null) return existing;
  final customLoader = loader ?? debugAppCheckScriptLoader;
  final attempt = customLoader == null ? _appCheckLoadAttempt++ : 0;
  late final Future<void> pending;
  pending = Future<void>.sync(
    customLoader ??
        () => impl.ensureFirebaseAppCheckScript(
              urlForBase: (baseUrl) => appCheckScriptUrlForAttempt(baseUrl, attempt),
            ),
  )
      .timeout(timeout)
      .catchError((Object error, StackTrace stack) {
    if (identical(_appCheckLoadFuture, pending)) {
      _appCheckLoadFuture = null;
    }
    Error.throwWithStackTrace(error, stack);
  });
  _appCheckLoadFuture = pending;
  return pending;
}

/// Clears the cached App Check loader state for isolated tests.
@visibleForTesting
void resetAppCheckLoaderForTesting() {
  _appCheckLoadFuture = null;
  _appCheckLoadAttempt = 0;
  debugOnEnsureFirebaseAppCheckLoaded = null;
  debugAppCheckScriptLoader = null;
}
