import 'package:web/web.dart' as web;

// localStorage throws (SecurityError, QuotaExceededError) when storage is
// blocked or full: isolate every call so startup falls back to live Firestore.
String? readBootstrapRaw(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeBootstrapRaw(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
  } catch (_) {}
}

void removeBootstrapRaw(String key) {
  try {
    web.window.localStorage.removeItem(key);
  } catch (_) {}
}
