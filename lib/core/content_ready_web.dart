import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// `app-content-ready` on window (web/index.html hides its loading screen),
/// with a flag for a listener that attaches later.
void dispatchContentReady() {
  try {
    globalContext['__appContentReady'] = true.toJS;
    web.window.dispatchEvent(web.Event('app-content-ready'));
  } catch (_) {}
}

/// Exposes the compiled build commit SHA (`GIT_SHA`) on `window.__appCommit`
/// so `web/pwa_update.js` keeps the running release as its baseline even when
/// the first `/version.json` fetch is deferred until `app-content-ready`.
void publishBuildCommit(String commit) {
  final trimmed = commit.trim();
  if (trimmed.isEmpty) return;
  try {
    globalContext['__appCommit'] = trimmed.toJS;
  } catch (_) {}
}

/// Runs [f] once the loading screen has had time to fade and the main thread
/// is idle (`requestIdleCallback`, capped at 2 s; Safari has none: 600 ms).
void afterIdle(void Function() f) {
  var done = false;
  void run() {
    if (done) return;
    done = true;
    f();
  }

  // The loading screen fades out over 0.5 s: start after it.
  Timer(const Duration(milliseconds: 600), () {
    try {
      if (globalContext.has('requestIdleCallback')) {
        web.window.requestIdleCallback(((web.IdleDeadline _) => run()).toJS, web.IdleRequestOptions(timeout: 2000));
        Timer(const Duration(milliseconds: 2500), run); // belt and braces
        return;
      }
    } catch (_) {}
    run();
  });
}

/// Yields one browser idle slice between queued post-idle tasks (`timeout: 250`,
/// falling back to a 16 ms timer when `requestIdleCallback` is unavailable).
void yieldIdle(void Function() f) {
  var done = false;
  void run() {
    if (done) return;
    done = true;
    f();
  }

  try {
    if (globalContext.has('requestIdleCallback')) {
      web.window.requestIdleCallback(
        ((web.IdleDeadline _) => run()).toJS,
        web.IdleRequestOptions(timeout: 250),
      );
      Timer(const Duration(milliseconds: 300), run);
      return;
    }
  } catch (_) {}
  Timer(const Duration(milliseconds: 16), run);
}

const _deferEvents = ['pointerdown', 'touchstart', 'scroll', 'keydown'];
void Function()? _cancelDeferred;
void afterDeferredIdle(void Function() f) {
  _cancelDeferred?.call();
  Timer? timer;
  late final JSFunction onEvent;
  void run([bool invoke = true]) {
    if (_cancelDeferred == null) return;
    _cancelDeferred = null;
    timer?.cancel();
    for (final e in _deferEvents) {
      web.window.removeEventListener(e, onEvent, true.toJS);
    }
    if (invoke) f();
  }
  onEvent = ((web.Event _) => run()).toJS;
  _cancelDeferred = () => run(false);
  for (final e in _deferEvents) {
    web.window.addEventListener(e, onEvent, web.AddEventListenerOptions(passive: true, capture: true));
  }
  timer = Timer(const Duration(milliseconds: 4500), run);
}
Timer? _capTimer;

void cap(Duration after, void Function() f) {
  _capTimer?.cancel();
  _capTimer = Timer(after, f);
}

void cancelCap() {
  _capTimer?.cancel();
  _capTimer = null;
  _cancelDeferred?.call();
}
