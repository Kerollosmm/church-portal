import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import 'content_ready_stub.dart' if (dart.library.js_interop) 'content_ready_web.dart' as impl;

/// The HTML loading screen and the page-idle moment (ADR-038).
///
/// `web/index.html` keeps its loading screen (the static hero copy) over the
/// app until [signal] says the first real settings / home data has been
/// painted, or until its own time limit; then it fades out. [whenSignalled]
/// completes immediately when [signal] runs (or immediately off-web / when
/// already signalled), while [whenIdle] completes once that has happened and
/// the browser is idle, so heavy decoration (the hero `<video>` and motion
/// layer) starts after the page is complete instead of competing with it.
class ContentReady {
  ContentReady._();

  static bool _signalled = false;
  static int _generation = 0;
  static Completer<void> _signalledCompleter = Completer<void>();
  static Completer<void> _idle = Completer<void>();

  /// Override web detection in tests (`null` uses [kIsWeb]).
  @visibleForTesting
  static bool? debugIsWebOverride;

  /// Override `afterIdle` scheduling in tests (`null` uses platform impl).
  @visibleForTesting
  static void Function(void Function())? debugAfterIdleOverride;

  /// Effective web platform check for readiness gating.
  static bool get isWeb => debugIsWebOverride ?? kIsWeb;

  /// Whether [signal] has run.
  static bool get signalled => _signalled;

  /// Monotonic counter incremented on [resetForTest] so deferred callbacks
  /// tied to an earlier test generation become harmless no-ops.
  @visibleForTesting
  static int get generation => _generation;

  /// Whether [whenIdle] has completed.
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

  /// Completes after [signal] once the browser is idle (immediately after
  /// [signal] off the web).
  static Future<void> get whenIdle {
    if (_idle.isCompleted) return Future<void>.value();
    if (!_signalled) _armCap();
    return _idle.future;
  }

  static bool _capArmed = false;

  /// Upper bound for [whenSignalled] / [whenIdle] from first use (web, aligned
  /// with `web/index.html`'s 9 s `splashDone` fallback timeout).
  static const maxWait = Duration(seconds: 9);

  /// Tells the loading screen that real content is on screen (idempotent).
  static void signal() {
    if (_signalled) return;
    _signalled = true;
    impl.cancelCap();
    if (!_signalledCompleter.isCompleted) _signalledCompleter.complete();
    impl.dispatchContentReady();
    final generationIdle = _idle;
    final scheduleIdle = debugAfterIdleOverride ?? impl.afterIdle;
    scheduleIdle(() {
      if (!generationIdle.isCompleted) generationIdle.complete();
    });
  }

  /// Resets static readiness state between tests.
  @visibleForTesting
  static void resetForTest() {
    impl.cancelCap();
    _signalled = false;
    _generation++;
    _capArmed = false;
    _signalledCompleter = Completer<void>();
    _idle = Completer<void>();
    debugIsWebOverride = null;
    debugAfterIdleOverride = null;
  }
}

/// One-shot callback guard for stateful widgets gating tickers behind [ContentReady].
class ContentReadyWaiter {
  bool _armed = false;

  /// Registers a single `.then(...)` callback on [future] until it resolves.
  void waitOnce(
    Future<void> future, {
    required bool Function() isMounted,
    required void Function() onReady,
  }) {
    if (_armed) return;
    _armed = true;
    future.then((_) {
      _armed = false;
      if (isMounted()) onReady();
    });
  }
}
