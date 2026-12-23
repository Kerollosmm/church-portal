import '../data/app_release_source.dart' deferred as app_release_source;
import '../domain/app_update.dart';

/// Web implementation: keeps `app_release_source.dart` and `package:http`
/// deferred out of `main.dart.js`.
Future<UpdateManifest> fetchLatestAppRelease() async {
  await app_release_source.loadLibrary();
  return app_release_source.AppReleaseSource().fetchLatest();
}
