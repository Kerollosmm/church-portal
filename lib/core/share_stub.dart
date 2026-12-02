/// Non-web, non-IO stub for platform share support.
bool get isNativeAndroidShareSupported => false;

Future<String?> tryWebNativeShare({
  required String title,
  required String text,
  String? url,
}) async =>
    null;
