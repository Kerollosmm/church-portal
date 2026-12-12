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

final _missingChunk404Re = RegExp(
  r'(?:http|status|failed:)\s*:?\s*404\b|\b404\s+not\s+found\b',
  caseSensitive: false,
);

/// Whether [error] is a stale deferred-chunk hash mismatch (`'not loaded'`).
bool isStaleDeferredChunkError(Object error) =>
    error is DeferredLoadException && error.toString().contains('not loaded');

/// Whether [error] is a missing deferred-chunk HTTP 404 failure (for example,
/// a `bfcache`-restored page requesting a `.part.js` chunk removed by a newer
/// deploy).
bool isMissingDeferredChunkError(Object error) =>
    error is DeferredLoadException && _missingChunk404Re.hasMatch(error.toString());

bool _isReloadableDeferredChunkError(Object error) =>
    isStaleDeferredChunkError(error) || isMissingDeferredChunkError(error);

/// Whether tapping Retry after [error] should perform a full page reload
/// instead of retrying `loadLibrary()` in place.
///
/// Reloads only when the browser reports [isOnline] and [error] indicates a
/// stale deploy hash mismatch (`'not loaded'`) or a deleted `.part.js` chunk
/// (HTTP 404). Offline or transient [DeferredLoadException] failures retry
/// `loadLibrary()` in place so the loaded app stays active.
bool shouldForceReloadOnDeferredRetry(Object error, {required bool isOnline}) =>
    isOnline && _isReloadableDeferredChunkError(error);

/// The stale-part failure reloads once per bundle version. Dart uses
/// [DeferredLoadException] for a network drop too (`Loading … failed: …`); that
/// one keeps the retry card so an offline visit does not spend the single reload.
bool shouldReloadDeferredChunk(Object error, String? flag, {String bundleId = '1'}) =>
    isStaleDeferredChunkError(error) && flag != bundleId;
