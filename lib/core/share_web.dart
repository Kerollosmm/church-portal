import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

bool get isNativeAndroidShareSupported => false;

/// Calls Web Share API (`navigator.share`). Returns `'shared'` on success,
/// `'cancelled'` if the user dismissed the share sheet (`AbortError`), or
/// `null` when unavailable/rejected so the caller falls back to clipboard.
Future<String?> tryWebNativeShare({
  required String title,
  required String text,
  String? url,
}) async {
  try {
    final nav = web.window.navigator as JSObject;
    if (!nav.hasProperty('share'.toJS).toDart) return null;
    final payload = <String, Object?>{
      if (title.trim().isNotEmpty) 'title': title.trim(),
      if (text.trim().isNotEmpty) 'text': text,
      if (url != null && url.trim().isNotEmpty) 'url': url.trim(),
    };
    if (payload.isEmpty) return null;
    final promise = nav.callMethod<JSPromise<JSAny?>>('share'.toJS, payload.jsify());
    await promise.toDart;
    return 'shared';
  } catch (e) {
    if (e.isA<JSObject>()) {
      final err = e as JSObject;
      if (err.hasProperty('name'.toJS).toDart) {
        final name = err.getProperty<JSAny?>('name'.toJS)?.dartify();
        if (name == 'AbortError') return 'cancelled';
      }
    }
    return null;
  }
}
