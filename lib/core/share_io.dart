import 'dart:io' show Platform;

/// Native IO platform check so host VM widget tests (Linux/Windows/macOS)
/// exercise clipboard fallback cleanly while real Android builds dispatch `ACTION_SEND`.
bool get isNativeAndroidShareSupported => Platform.isAndroid;

Future<String?> tryWebNativeShare({
  required String title,
  required String text,
  String? url,
}) async =>
    null;
