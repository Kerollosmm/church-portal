import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Issues a simple, CORS-safelisted 1-RTT GET request (no custom headers,
/// avoiding an `OPTIONS` preflight) bounded by [timeout] and abortable via
/// [attachAbort]. Returns the raw UTF-8 response body on HTTP 200, or `null`
/// on any network error, abort, timeout, or non-200 status.
Future<String?> fetchBootstrapRestText(
  String url, {
  required Duration timeout,
  void Function(void Function())? attachAbort,
}) async {
  final controller = web.AbortController();
  void safeAbort() {
    try {
      controller.abort();
    } catch (_) {}
  }

  attachAbort?.call(safeAbort);
  final timer = Timer(timeout, safeAbort);
  try {
    final init = web.RequestInit(method: 'GET', signal: controller.signal);
    final response = await web.window.fetch(url.toJS, init).toDart;
    if (response.status != 200) return null;
    return (await response.text().toDart).toDart;
  } catch (_) {
    return null;
  } finally {
    timer.cancel();
  }
}
