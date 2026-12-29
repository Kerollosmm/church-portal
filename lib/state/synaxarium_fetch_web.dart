import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/deferred_chunk_reload.dart';
import '../data/error_reporting.dart';
import '../data/synaxarium_source.dart' deferred as synaxarium_source;
import '../domain/today.dart';

/// Test seam overriding `synaxarium_source.loadLibrary()` on VM unit tests.
@visibleForTesting
Future<void> Function()? debugLoadSynaxariumLibraryOverride;

/// Test seam overriding [reloadStaleDeferredChunk] on VM unit tests.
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
  try {
    await (debugLoadSynaxariumLibraryOverride ?? synaxarium_source.loadLibrary)();
  } catch (e, st) {
    final reload = debugReloadStaleSynaxariumChunkOverride ?? reloadStaleDeferredChunk;
    final reloaded = reload(e);
    if (!reloaded) {
      ErrorReporting.capture(e, st, section: 'content:synaxarium', source: 'deferred_chunk');
    } else {
      ErrorReporting.capture(e, st, section: 'content:synaxarium', source: 'deferred_chunk_reload');
    }
    return SynaxariumData.empty;
  }
  if (isMounted != null && !isMounted()) return SynaxariumData.empty;
  return synaxarium_source.SynaxariumSource(
    allowFirestoreFallback: allowFirestoreFallback,
    isOffline: isOffline,
    now: now,
  ).load(date);
}
