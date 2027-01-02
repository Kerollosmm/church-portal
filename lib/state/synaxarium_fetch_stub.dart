import '../data/synaxarium_source.dart';
import '../domain/today.dart';

/// Non-web / VM implementation: calls [SynaxariumSource] directly without
/// spawning a deferred `loadLibrary()` `Timer(Duration.zero)` inside tests.
Future<SynaxariumData> loadSynaxariumData({
  required DateTime date,
  required bool allowFirestoreFallback,
  required bool Function() isOffline,
  required DateTime Function() now,
  bool Function()? isMounted,
}) {
  if (isMounted != null && !isMounted()) {
    return Future<SynaxariumData>.value(SynaxariumData.empty);
  }
  return SynaxariumSource.loadShared(
    date: date,
    allowFirestoreFallback: allowFirestoreFallback,
    isOffline: isOffline,
    now: now,
  );
}
