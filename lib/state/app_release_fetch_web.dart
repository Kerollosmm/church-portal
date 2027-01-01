import '../core/deferred_chunk_loader.dart';
import '../data/app_release_source.dart' deferred as app_release_source;
import '../domain/app_update.dart';

/// Web implementation: keeps `app_release_source.dart` and `package:http`
/// deferred out of `main.dart.js`.
Future<UpdateManifest> fetchLatestAppRelease() async {
  await loadHeadlessDeferredChunk(
    loadLibrary: app_release_source.loadLibrary,
    section: 'app_release',
    rethrowOnError: true,
  );
  return app_release_source.AppReleaseSource().fetchLatest();
}
