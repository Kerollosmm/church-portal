import 'dart:js_interop';
import 'dart:js_interop_unsafe';

// firebase_core_web is guaranteed via firebase_core on web; importing it
// directly avoids adding a redundant pubspec dependency.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_web/firebase_core_web.dart';

/// Injects the Firebase JS Auth SDK (`firebase-auth.js`) on web when deferred
/// from initial boot via `window.flutterfire_ignore_scripts`.
Future<void> ensureFirebaseAuthScript() async {
  if (globalContext['firebase_auth'] != null) return;
  final core = FirebaseCoreWeb();
  // FirebaseCoreWeb marks firebaseSDKVersion and injectSrcScript
  // @visibleForTesting; reusing them matches FlutterFire's version override
  // and Trusted Types injection policy.
  // ignore: invalid_use_of_visible_for_testing_member
  final version = core.firebaseSDKVersion;
  // ignore: invalid_use_of_visible_for_testing_member
  await core.injectSrcScript(
    'https://www.gstatic.com/firebasejs/$version/firebase-auth.js',
    'firebase_auth',
  );
}
