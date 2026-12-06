/// No-op off the web: native builds link Firebase Auth statically.
Future<void> ensureFirebaseAuthScript({
  String Function(String baseUrl)? urlForBase,
}) =>
    Future<void>.value();
