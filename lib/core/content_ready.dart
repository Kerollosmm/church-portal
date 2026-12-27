import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import 'content_ready_stub.dart' if (dart.library.js_interop) 'content_ready_web.dart' as impl;

/// Priority tiers for post-`app-content-ready` idle work so interactive UI
/// settles first, ambient visuals next, and background prefetches/telemetry
/// last — each yielded to the browser event loop separately.
enum IdlePriority {
  interactive,
  ambient,
  background,
}

typedef _IdleWaiter = ({
  IdlePriority priority,
  int seq,
  Completer<void> completer,
});

/// The HTML loading screen and the page-idle moment (ADR-038).
///
/// `web/index.html` keeps its loading screen (the static hero copy) over the
/// app until [signal] says the first real settings / home data has been
/// painted, or until its own time limit; then it fades out. [whenSignalled]
/// completes immediately when [signal] runs (or immediately off-web / when
/// already signalled), while [whenIdlePriority] / [whenIdle] drain queued
/// tasks one-by-one by priority tier after idle begins, yielding between each
/// task on web so no single post-idle microtask burst stalls the main thread.
class ContentReady {
  ContentReady._();

  static bool _signalled = false;
  static int _generation = 0;
  static int _nextSeq = 0;
  static bool _draining = false;
  static bool _idleStarted = false;
  static bool _deferredReady = false;
  static Completer<void> _signalledCompleter = Completer<void>();
  static Completer<void> _idle = Completer<void>();
  static final List<_IdleWaiter> _waiters = [];

  /// Override web detection in tests (`null` uses [kIsWeb]).
  @visibleForTesting
  static bool? debugIsWebOverride;

  /// Override `afterIdle` scheduling in tests (`null` uses platform impl).
  @visibleForTesting
  static void Function(void Function())? debugAfterIdleOverride;

  /// Override per-task `yieldIdle` scheduling in tests (`null` uses platform impl).
  @visibleForTesting
  static void Function(void Function())? debugYieldIdleOverride;
  @visibleForTesting
  static void Function(void Function())? debugAfterDeferredIdleOverride;

  /// Effective web platform check for readiness gating.
  static bool get isWeb => debugIsWebOverride ?? kIsWeb;

  /// Whether [signal] has run.
  static bool get signalled => _signalled;

  /// Monotonic counter incremented on [resetForTest] so deferred callbacks
  /// tied to an earlier generation become harmless no-ops.
  static int get generation => _generation;

  /// Whether idle draining has begun (safe for ambient animations to run).
  static bool get idle => _idle.isCompleted;

  static void _armCap() {
    if (_capArmed) return;
    _capArmed = true;
    // Never wait forever: if the data never settles, decorate anyway
    // (the loading screen has its own limit too).
    impl.cap(maxWait, signal);
  }

  /// Completes as soon as [signal] runs on web, or immediately off-web / when
  /// already signalled. Bounded by [maxWait] on web so gated animations never
  /// stay frozen indefinitely.
  static Future<void> get whenSignalled {
    if (!isWeb || _signalled) return Future<void>.value();
    _armCap();
    return _signalledCompleter.future;
  }

  static bool _canRun(IdlePriority p) => p == IdlePriority.interactive || _deferredReady;
  /// Completes after [signal] once the browser reaches idle and all higher-priority
  /// (and earlier same-priority) queued tasks have run in separate yielded turns.
  static Future<void> whenIdlePriority(IdlePriority priority) {
    if (_idleStarted && _canRun(priority) && !_draining && _waiters.isEmpty) {
      return Future<void>.value();
    }
    if (!_signalled) _armCap();
    final waiter = (
      priority: priority,
      seq: _nextSeq++,
      completer: Completer<void>(),
    );
    _waiters.add(waiter);
    if (_idleStarted && _canRun(priority) && !_draining) {
      _scheduleDrain(_generation);
    }
    return waiter.completer.future;
  }

  /// Completes after [signal] once the browser is idle (alias for
  /// [IdlePriority.background]).
  static Future<void> get whenIdle => whenIdlePriority(IdlePriority.background);

  static bool _capArmed = false;

  /// Upper bound for [whenSignalled] / [whenIdle] from first use (web, aligned
  /// with `web/index.html`'s 9 s `splashDone` fallback timeout).
  static const maxWait = Duration(seconds: 9);

  /// Publishes the running build's commit SHA on web so deferred update checks
  /// compare against the loaded release instead of the first server response.
  static void publishBuildCommit(String commit) => impl.publishBuildCommit(commit);

  static void _scheduleDrain(int gen) {
    if (_draining || gen != _generation) return;
    _draining = true;
    final yieldFn = debugYieldIdleOverride ?? impl.yieldIdle;
    yieldFn(() => _drainNext(gen));
  }

  static void _drainNext(int gen) {
    if (gen != _generation) return;
    if (_waiters.isEmpty) {
      _draining = false;
      return;
    }
    _waiters.sort((a, b) {
      final byTier = a.priority.index.compareTo(b.priority.index);
      return byTier != 0 ? byTier : a.seq.compareTo(b.seq);
    });
    _draining = true;
    final next = _waiters.removeAt(0);
    if (!next.completer.isCompleted) next.completer.complete();
    if (_waiters.isEmpty || !_canRun(_waiters.first.priority)) {
      _draining = false;
      return;
    }
    final yieldFn = debugYieldIdleOverride ?? impl.yieldIdle;
    yieldFn(() => _drainNext(gen));
  }

  /// Tells the loading screen that real content is on screen (idempotent).
  static void signal() {
    if (_signalled) return;
    _signalled = true;
    impl.cancelCap();
    if (!_signalledCompleter.isCompleted) _signalledCompleter.complete();
    impl.dispatchContentReady();
    final gen = _generation;
    final scheduleIdle = debugAfterIdleOverride ?? impl.afterIdle;
    scheduleIdle(() {
      if (gen != _generation) return;
      _idleStarted = true;
      if (!_idle.isCompleted) _idle.complete();
      if (!_draining && _waiters.any((w) => _canRun(w.priority))) _drainNext(gen);
      (debugAfterDeferredIdleOverride ?? impl.afterDeferredIdle)(() {
        if (gen != _generation) return;
        _deferredReady = true;
        if (_waiters.isNotEmpty && !_draining) _scheduleDrain(gen);
      });
    });
  }

  /// Resets static readiness state between tests.
  ///
  /// Any pending idle waiters from the previous test are intentionally dropped
  /// without completing so stale continuations never fire during `tearDown` or
  /// leak into the next test.
  @visibleForTesting
  static void resetForTest() {
    impl.cancelCap();
    _signalled = false;
    _generation++;
    _nextSeq = 0;
    _draining = false;
    _idleStarted = false;
    _deferredReady = false;
    _capArmed = false;
    _waiters.clear();
    _signalledCompleter = Completer<void>();
    _idle = Completer<void>();
    debugIsWebOverride = null;
    debugAfterIdleOverride = null;
    debugYieldIdleOverride = null;
    debugAfterDeferredIdleOverride = null;
  }
}

/// One-shot callback guard for stateful widgets gating tickers behind [ContentReady].
class ContentReadyWaiter {
  bool _armed = false;

  /// Registers a single `.then(...)` callback on the future returned by
  /// [createFuture] until it resolves. [createFuture] runs only when not
  /// already armed so repeated calls do not enqueue duplicate idle waiters.
  void waitOnce(
    Future<void> Function() createFuture, {
    required bool Function() isMounted,
    required void Function() onReady,
  }) {
    if (_armed) return;
    _armed = true;
    createFuture().then((_) {
      _armed = false;
      if (isMounted()) onReady();
    });
  }
}

/// Pure-Dart quiescence and scroll-aware idle scheduler shared between
/// `content_ready_web.dart` and VM unit tests.
///
/// Defers ambient/background work until input/scroll activity settles for
/// [quietWindow] (400 ms), falling back to [baselineDeferredDelay] (4,500 ms)
/// when no interaction occurs and enforcing [hardDeferredCap] (10,000 ms) so
/// continuous scrolling never starves queued tasks. Also pauses [yieldIdle]
/// slices during active scroll bursts up to [yieldMaxWait] (2,000 ms) per task.
class IdleQuiescenceGate {
  IdleQuiescenceGate({
    required this.scheduleIdleSlice,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const quietWindow = Duration(milliseconds: 400);
  static const baselineDeferredDelay = Duration(milliseconds: 4500);
  static const hardDeferredCap = Duration(milliseconds: 10000);
  static const yieldMaxWait = Duration(milliseconds: 2000);

  final void Function(void Function()) scheduleIdleSlice;
  final DateTime Function() _now;

  DateTime? _lastActivity;
  Timer? _baselineTimer;
  Timer? _quietTimer;
  Timer? _hardCapTimer;
  void Function()? _deferredCallback;
  final Set<Timer> _yieldTimers = {};
  int _resetToken = 0;

  /// Records a passive scroll or input event. Never invokes the deferred
  /// callback synchronously; resets the [quietWindow] timer instead.
  void recordActivity() {
    _lastActivity = _now();
    if (_deferredCallback == null) return;
    _baselineTimer?.cancel();
    _baselineTimer = null;
    _quietTimer?.cancel();
    _quietTimer = Timer(quietWindow, _fireDeferred);
  }

  /// Remaining time before [quietWindow] has elapsed since the last activity.
  Duration remainingQuiet() {
    final last = _lastActivity;
    if (last == null) return Duration.zero;
    final elapsed = _now().difference(last);
    if (elapsed.isNegative) return quietWindow;
    return elapsed < quietWindow ? quietWindow - elapsed : Duration.zero;
  }

  /// Schedules [onReady] after [baselineDeferredDelay] with no interaction,
  /// [quietWindow] after interaction settles (or asynchronously on the next
  /// tick if prior activity has already settled), or [hardDeferredCap] at
  /// latest.
  void scheduleDeferred(void Function() onReady) {
    _cancelDeferredTimers();
    _deferredCallback = onReady;
    _hardCapTimer = Timer(hardDeferredCap, _fireDeferred);
    if (_lastActivity == null) {
      _baselineTimer = Timer(baselineDeferredDelay, _fireDeferred);
    } else {
      _quietTimer = Timer(remainingQuiet(), _fireDeferred);
    }
  }

  /// Schedules [onReady] in an idle slice once [quietWindow] has elapsed since
  /// the last scroll/input event, bounded by [yieldMaxWait].
  void yieldIdle(void Function() onReady) {
    final token = _resetToken;
    final startedAt = _now();
    var done = false;
    Timer? deadlineTimer;
    Timer? waitTimer;

    void finish() {
      if (done || token != _resetToken) return;
      done = true;
      _cancelYieldTimer(deadlineTimer);
      _cancelYieldTimer(waitTimer);
      deadlineTimer = null;
      waitTimer = null;
      onReady();
    }

    void waitOrRun() {
      if (done || token != _resetToken) return;
      final remainingCeiling = yieldMaxWait - _now().difference(startedAt);
      if (remainingCeiling <= Duration.zero) {
        finish();
        return;
      }
      final quiet = remainingQuiet();
      if (quiet > Duration.zero) {
        final delay = quiet < remainingCeiling ? quiet : remainingCeiling;
        _cancelYieldTimer(waitTimer);
        waitTimer = _trackYieldTimer(delay, waitOrRun);
        return;
      }
      scheduleIdleSlice(() {
        if (done || token != _resetToken) return;
        if (remainingQuiet() > Duration.zero && _now().difference(startedAt) < yieldMaxWait) {
          waitOrRun();
          return;
        }
        finish();
      });
    }

    deadlineTimer = _trackYieldTimer(yieldMaxWait, finish);
    waitOrRun();
  }

  /// Cancels all active timers and invalidates any in-flight idle callbacks.
  void reset() {
    _resetToken++;
    _cancelDeferredTimers();
    _deferredCallback = null;
    _lastActivity = null;
    for (final timer in _yieldTimers) {
      timer.cancel();
    }
    _yieldTimers.clear();
  }

  Timer _trackYieldTimer(Duration delay, void Function() cb) {
    late final Timer timer;
    timer = Timer(delay, () {
      _yieldTimers.remove(timer);
      cb();
    });
    _yieldTimers.add(timer);
    return timer;
  }

  void _cancelYieldTimer(Timer? timer) {
    if (timer == null) return;
    timer.cancel();
    _yieldTimers.remove(timer);
  }

  void _cancelDeferredTimers() {
    _baselineTimer?.cancel();
    _baselineTimer = null;
    _quietTimer?.cancel();
    _quietTimer = null;
    _hardCapTimer?.cancel();
    _hardCapTimer = null;
  }

  void _fireDeferred() {
    final cb = _deferredCallback;
    if (cb == null) return;
    _cancelDeferredTimers();
    _deferredCallback = null;
    cb();
  }
}
