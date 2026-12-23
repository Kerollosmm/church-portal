import '../data/app_release_source.dart';
import '../domain/app_update.dart';

/// Non-web / VM implementation: calls [AppReleaseSource] directly without
/// spawning a deferred `loadLibrary()` `Timer(Duration.zero)` inside tests.
Future<UpdateManifest> fetchLatestAppRelease() => AppReleaseSource().fetchLatest();
