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
Future<void> ensureFirebaseAuthScript() async {
  if (globalContext['firebase_auth'] != null) return;
  // FirebaseCoreWeb marks firebaseSDKVersion @visibleForTesting; reusing it
  // keeps the lazy URL aligned with FlutterFire's SDK version and override.
  // ignore: invalid_use_of_visible_for_testing_member
  final version = FirebaseCoreWeb().firebaseSDKVersion;
  final module = await importModule(
    'https://www.gstatic.com/firebasejs/$version/firebase-auth.js'.toJS,
  ).toDart;
  globalContext['firebase_auth'] = module;
}
