import 'package:flutter/foundation.dart' show visibleForTesting;

import 'auth_loader_stub.dart' if (dart.library.js_interop) 'auth_loader_web.dart' as impl;

export 'auth_loader_stub.dart' if (dart.library.js_interop) 'auth_loader_web.dart';

Future<void>? _authLoadFuture;

/// Optional test hook invoked whenever [ensureFirebaseAuthLoaded] is called.
@visibleForTesting
void Function()? debugOnEnsureFirebaseAuthLoaded;

/// Ensures the Firebase Auth JS SDK is loaded on web (single-flight).
///
/// Concurrent and repeated calls share the cached [Future]. If loading fails,
/// the cache clears so a subsequent retry can succeed.
Future<void> ensureFirebaseAuthLoaded({Future<void> Function()? loader}) {
  debugOnEnsureFirebaseAuthLoaded?.call();
  final existing = _authLoadFuture;
  if (existing != null) return existing;
  late final Future<void> pending;
  pending = Future<void>.sync(loader ?? impl.ensureFirebaseAuthScript).catchError((Object error, StackTrace stack) {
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
  debugOnEnsureFirebaseAuthLoaded = null;
}
