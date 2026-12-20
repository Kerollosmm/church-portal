/// No-op off the web: native builds link Firebase App Check statically.
Future<void> ensureFirebaseAppCheckScript({
  String Function(String baseUrl)? urlForBase,
}) =>
    Future<void>.value();
