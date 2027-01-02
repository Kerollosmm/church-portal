import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/deferred_chunk_loader.dart';
import '../data/synaxarium_source.dart' deferred as synaxarium_source;
import '../domain/today.dart';

/// Test seam overriding `synaxarium_source.loadLibrary()` on VM unit tests.
@visibleForTesting
Future<void> Function()? debugLoadSynaxariumLibraryOverride;

/// Test seam overriding stale-chunk reload on VM unit tests.
@visibleForTesting
bool Function(Object error)? debugReloadStaleSynaxariumChunkOverride;

/// Web implementation: keeps `synaxarium_source.dart` and `package:http`
/// deferred out of `main.dart.js`.
Future<SynaxariumData> loadSynaxariumData({
  required DateTime date,
  required bool allowFirestoreFallback,
  required bool Function() isOffline,
  required DateTime Function() now,
  bool Function()? isMounted,
}) async {
  final loaded = await loadHeadlessDeferredChunk(
    loadLibrary: debugLoadSynaxariumLibraryOverride ?? synaxarium_source.loadLibrary,
    section: 'content:synaxarium',
    reloadOverride: debugReloadStaleSynaxariumChunkOverride,
  );
  if (!loaded) return SynaxariumData.empty;
  if (isMounted != null && !isMounted()) return SynaxariumData.empty;
  return synaxarium_source.SynaxariumSource.loadShared(
    date: date,
    allowFirestoreFallback: allowFirestoreFallback,
    isOffline: isOffline,
    now: now,
  );
}
