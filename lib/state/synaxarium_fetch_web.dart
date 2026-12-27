import '../data/synaxarium_source.dart' deferred as synaxarium_source;
import '../domain/today.dart';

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
    await synaxarium_source.loadLibrary();
  } catch (_) {
    return SynaxariumData.empty;
  }
  if (isMounted != null && !isMounted()) return SynaxariumData.empty;
  return synaxarium_source.SynaxariumSource(
    allowFirestoreFallback: allowFirestoreFallback,
    isOffline: isOffline,
    now: now,
  ).load(date);
}
