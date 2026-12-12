// Conditional platform bridge for Android/IO notification planning and
// Workmanager background tasks. Keeps `notify_providers.dart` and
// `package:workmanager` out of the web main bundle.
export 'notify_bootstrap_stub.dart' if (dart.library.io) 'notify_bootstrap_io.dart';
