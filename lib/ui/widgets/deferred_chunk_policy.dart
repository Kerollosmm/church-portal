import 'dart:async';

/// sessionStorage key: one automatic reload per bundle version after a stale deferred part.
const deferredReloadFlag = 'church_portal_deferred_reloaded';

final _bundleUrlRe = RegExp(r'(?:^|/)(main(?:\.[0-9a-f]+)?\.dart\.js)(?:[?#]|$)');

/// Extracts the active entry bundle filename (`main.<hash>.dart.js` or
/// `main.dart.js`) from script URLs so session reload tracking resets
/// automatically after a new deploy replaces `main`.
String activeBundleIdFromUrls(Iterable<String> scriptUrls) {
  for (final url in scriptUrls) {
    final m = _bundleUrlRe.firstMatch(url);
    if (m != null) return m.group(1)!;
  }
  return '1';
}

/// Whether [error] is a stale deferred-chunk hash mismatch (`'not loaded'`).
bool isStaleDeferredChunkError(Object error) =>
    error is DeferredLoadException && error.toString().contains('not loaded');

/// Whether tapping Retry after [error] should perform a full page reload
/// instead of retrying `loadLibrary()` in place.
///
/// Reloads whenever the browser reports [isOnline] and [error] is a
/// [DeferredLoadException] (covering both stale-deploy `'not loaded'` hash
/// mismatches and `bfcache`-restored pages whose deleted `.part.js` script
/// fails without `"404"` in the exception text). Offline failures retry
/// `loadLibrary()` in place so the loaded web portal stays active.
bool shouldForceReloadOnDeferredRetry(Object error, {required bool isOnline}) =>
    isOnline && error is DeferredLoadException;

/// The stale-part failure reloads once per bundle version. Dart uses
/// [DeferredLoadException] for a network drop too (`Loading … failed: …`); that
/// one keeps the retry card so an offline visit does not spend the single reload.
bool shouldReloadDeferredChunk(Object error, String? flag, {String bundleId = '1'}) =>
    isStaleDeferredChunkError(error) && flag != bundleId;
