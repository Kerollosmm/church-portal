import 'package:web/web.dart' as web;

// localStorage throws (SecurityError) when storage is blocked, e.g. some
// privacy modes or third-party contexts: treat that as "nothing saved".
String? readWebContactMarkerRaw(String key) {
  try {
    return web.window.localStorage.getItem('flutter.$key');
  } catch (_) {
    return null;
  }
}
