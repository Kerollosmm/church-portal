import 'dart:js_interop';
import 'dart:js_interop_unsafe';

// firebase_core_web is guaranteed via firebase_core on web; importing it
// directly avoids adding a redundant pubspec dependency.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_web/firebase_core_web.dart';

/// True when `window.flutterfire_ignore_scripts` skipped `firebase-auth.js` at
/// initial boot and the JS Auth global is not loaded yet.
bool isFirebaseAuthScriptDeferred() =>
    globalContext['firebase_auth'] == null &&
    // FirebaseCoreWeb exposes ignoredServiceScripts as @visibleForTesting.
    // ignore: invalid_use_of_visible_for_testing_member
    FirebaseCoreWeb().ignoredServiceScripts.contains('auth');
