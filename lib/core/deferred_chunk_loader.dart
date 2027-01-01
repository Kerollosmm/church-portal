import 'package:flutter/foundation.dart' show visibleForTesting;

import '../data/error_reporting.dart';
import 'deferred_chunk_reload.dart';

/// Test seam overriding the deferred `loadLibrary` callback across headless loaders.
@visibleForTesting
Future<void> Function(String section, Future<void> Function() loadLibrary)?
    debugLoadHeadlessDeferredChunkOverride;

/// Test seam overriding [reloadStaleDeferredChunk] across headless loaders.
@visibleForTesting
bool Function(Object error)? debugReloadHeadlessDeferredChunkOverride;

/// Loads a headless deferred library with stale-chunk reload recovery and
/// Sentry error capture.
///
/// Returns `true` when [loadLibrary] succeeds. On failure, invokes
/// [reloadStaleDeferredChunk] (or [reloadOverride] /
/// [debugReloadHeadlessDeferredChunkOverride]), captures the error via
/// [ErrorReporting.capture] with [section] and source
/// `'deferred_chunk_reload'` (when reload triggered) or `'deferred_chunk'`,
/// and either rethrows (when [rethrowOnError] is `true`) or returns `false`.
Future<bool> loadHeadlessDeferredChunk({
  required Future<void> Function() loadLibrary,
  required String section,
  bool rethrowOnError = false,
  bool Function(Object error)? reloadOverride,
}) async {
  try {
    final loaderOverride = debugLoadHeadlessDeferredChunkOverride;
    await (loaderOverride != null ? loaderOverride(section, loadLibrary) : loadLibrary());
    return true;
  } catch (e, st) {
    final reload = reloadOverride ?? debugReloadHeadlessDeferredChunkOverride ?? reloadStaleDeferredChunk;
    final reloaded = reload(e);
    ErrorReporting.capture(
      e,
      st,
      section: section,
      source: reloaded ? 'deferred_chunk_reload' : 'deferred_chunk',
    );
    if (rethrowOnError) rethrow;
    return false;
  }
}
