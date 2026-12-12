import 'package:web/web.dart' as web;

import 'deferred_chunk_policy.dart';

String _activeBundleId() {
  final scripts = web.document.scripts;
  final urls = <String>[
    for (var i = 0; i < scripts.length; i++) ?scripts.item(i)?.getAttribute('src'),
  ];
  return activeBundleIdFromUrls(urls);
}

/// One full navigation so the browser revalidates `main.dart.js` and its
/// part files together. The bundle-scoped flag blocks a reload loop while
/// letting a future deploy auto-reload once; the retry card shows if the
/// reload is blocked or fails.
bool reloadStaleDeferredChunk(Object error) {
  try {
    if (!web.window.navigator.onLine) return false;
    final storage = web.window.sessionStorage;
    final bundleId = _activeBundleId();
    if (!shouldReloadDeferredChunk(error, storage.getItem(deferredReloadFlag), bundleId: bundleId)) {
      return false;
    }
    storage.setItem(deferredReloadFlag, bundleId);
    web.window.location.reload();
    return true;
  } catch (_) {
    return false;
  }
}

/// Page reload for user-initiated Retry after a stale or missing deferred chunk
/// load when the browser reports online.
bool forceReloadStaleDeferredChunk() {
  try {
    if (!web.window.navigator.onLine) return false;
    web.window.location.reload();
    return true;
  } catch (_) {
    return false;
  }
}
