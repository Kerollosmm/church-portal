import 'dart:js_interop';
import 'dart:js_interop_unsafe';

// firebase_core_web is guaranteed via firebase_core on web; importing it
// directly avoids adding a redundant pubspec dependency.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_web/firebase_core_web.dart';

/// Dynamically imports the Firebase JS Auth SDK (`firebase-auth.js`) on web
/// when deferred from initial boot via `window.flutterfire_ignore_scripts`.
///
/// Uses `dart:js_interop`'s [importModule] so module import rejections
/// propagate to callers immediately rather than leaving a stuck `Completer`.
/// When [urlForBase] is provided, retries append a cache-busting parameter so a
/// retry never joins a stalled pending fetch or cached failed specifier in the
/// browser's ES module map. Assigning `firebase_auth` with `??=` prevents a
/// late-settling earlier attempt from overwriting an active module namespace.
Future<void> ensureFirebaseAuthScript({
  String Function(String baseUrl)? urlForBase,
}) async {
  if (globalContext['firebase_auth'] != null) return;
  // FirebaseCoreWeb marks firebaseSDKVersion @visibleForTesting; reusing it
  // keeps the lazy URL aligned with FlutterFire's SDK version and override.
  // ignore: invalid_use_of_visible_for_testing_member
  final version = FirebaseCoreWeb().firebaseSDKVersion;
  final baseUrl = 'https://www.gstatic.com/firebasejs/$version/firebase-auth.js';
  final url = urlForBase != null ? urlForBase(baseUrl) : baseUrl;
  final module = await importModule(url.toJS).toDart;
  globalContext['firebase_auth'] ??= module;
}
