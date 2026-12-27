import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'content_ready.dart' show IdleQuiescenceGate;

const _activityEvents = [
  'scroll',
  'wheel',
  'touchmove',
  'pointerdown',
  'touchstart',
  'keydown',
];

final _webTimers = <Timer>{};
var _webResetToken = 0;
JSFunction? _activityListener;
final _gate = IdleQuiescenceGate(scheduleIdleSlice: _scheduleWebIdleSlice);

Timer _trackWebTimer(Duration delay, void Function() callback) {
  late final Timer timer;
  timer = Timer(delay, () {
    _webTimers.remove(timer);
    callback();
  });
  _webTimers.add(timer);
  return timer;
}

void _ensureActivityListeners() {
  if (_activityListener != null) return;
  final listener = ((web.Event _) => _gate.recordActivity()).toJS;
  _activityListener = listener;
  for (final e in _activityEvents) {
    try {
      web.window.addEventListener(e, listener, web.AddEventListenerOptions(passive: true, capture: true));
    } catch (_) {}
  }
}

void _removeActivityListeners() {
  final listener = _activityListener;
  if (listener == null) return;
  _activityListener = null;
  for (final e in _activityEvents) {
    try {
      web.window.removeEventListener(e, listener, true.toJS);
    } catch (_) {}
  }
}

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
  _ensureActivityListeners();
  final token = _webResetToken;
  var done = false;
  void run() {
    if (done || token != _webResetToken) return;
    done = true;
    f();
  }

  // The loading screen fades out over 0.5 s: start after it.
  _trackWebTimer(const Duration(milliseconds: 600), () {
    if (token != _webResetToken) return;
    try {
      if (globalContext.has('requestIdleCallback')) {
        web.window.requestIdleCallback(((web.IdleDeadline _) => run()).toJS, web.IdleRequestOptions(timeout: 2000));
        _trackWebTimer(const Duration(milliseconds: 2500), run); // belt and braces
        return;
      }
    } catch (_) {}
    run();
  });
}

void _scheduleWebIdleSlice(void Function() cb) {
  final token = _webResetToken;
  var done = false;
  Timer? backup;
  void run() {
    if (done || token != _webResetToken) return;
    done = true;
    backup?.cancel();
    _webTimers.remove(backup);
    cb();
  }

  try {
    if (globalContext.has('requestIdleCallback')) {
      web.window.requestIdleCallback(
        ((web.IdleDeadline _) => run()).toJS,
        web.IdleRequestOptions(timeout: 250),
      );
      backup = _trackWebTimer(const Duration(milliseconds: 300), run);
      return;
    }
  } catch (_) {}
  backup = _trackWebTimer(const Duration(milliseconds: 16), run);
}

/// Yields one browser idle slice between queued post-idle tasks, pausing while
/// scroll or input activity is within the 400 ms quiet window (bounded by a
/// 2,000 ms per-task ceiling).
void yieldIdle(void Function() f) {
  _ensureActivityListeners();
  _gate.yieldIdle(f);
}

/// Defers ambient/background work until input/scroll activity settles for
/// 400 ms (or 4,500 ms with no interaction, capped at 10,000 ms under
/// continuous scrolling).
void afterDeferredIdle(void Function() f) {
  _ensureActivityListeners();
  _gate.scheduleDeferred(f);
}

Timer? _capTimer;

void cap(Duration after, void Function() f) {
  _capTimer?.cancel();
  _capTimer = Timer(after, f);
}

void cancelCap() {
  _capTimer?.cancel();
  _capTimer = null;
  _webResetToken++;
  for (final timer in _webTimers) {
    timer.cancel();
  }
  _webTimers.clear();
  _gate.reset();
  _removeActivityListeners();
}
