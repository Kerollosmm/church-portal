import 'contact_marker_storage_stub.dart'
    if (dart.library.js_interop) 'contact_marker_storage_web.dart' as impl;

/// Reads the raw `SharedPreferences` web `localStorage` entry for
/// `'flutter.$key'` directly so startup checks can avoid invoking
/// `SharedPreferences.getInstance()` when no pending contact marker is stored.
/// Returns `null` on non-web platforms, when absent, or when storage throws.
String? readWebContactMarkerRaw(String key) => impl.readWebContactMarkerRaw(key);
