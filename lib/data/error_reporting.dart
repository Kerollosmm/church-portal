// Error tracking with Sentry (ADR-034 / ADR-122): crash / error reports from
// the web and Android apps, privacy first (PDPL) and switchable in /admin.
//
// - Off without a DSN (debug runs and tests; see resolveSentryDsn).
// - Off while the admin switch `settings/features.errorReporting` is off:
//   [ErrorReportingGate] answers every event and the SDK is closed.
// - No visitor identity, form text or URL query strings (`scrubEvent`).
// - On web, `package:sentry_flutter` is loaded lazily via a deferred chunk
//   after the first frame + 500 ms so it stays out of `main.dart.js`.

import 'dart:async';
import 'dart:ui' as ui show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/app_config.dart';
import '../domain/error_privacy.dart';
import 'error_reporting_backend.dart';
import 'error_reporting_loader_stub.dart'
    if (dart.library.js_interop) 'error_reporting_loader_web.dart' as backend_loader;

export 'error_reporting_backend.dart'
    show DeferredSentryConfig, ErrorReportingBackend, PendingErrorCapture, SentryInitHooks;

/// Whether reports may be sent, from the admin switch. Default on until
/// `settings/features` says otherwise; events raised before the switch is
/// known wait for it (at most [patience]) so an admin who switched reporting
/// off never has the first seconds of a visit reported.
class ErrorReportingGate {
  ErrorReportingGate({this.patience = const Duration(seconds: 10)});

  final Duration patience;
  bool _enabled = true;
  bool _known = false;
  Completer<void> _ready = Completer<void>();
  final List<void Function(bool enabled)> _listeners = [];

  bool get enabled => _enabled;
  bool get known => _known;

  /// The admin switch's current value (called on every change).
  void update(bool enabled) {
    final changed = enabled != _enabled;
    _enabled = enabled;
    _known = true;
    if (!_ready.isCompleted) _ready.complete();
    if (changed) {
      for (final l in List.of(_listeners)) {
        l(enabled);
      }
    }
  }

  void addListener(void Function(bool enabled) l) => _listeners.add(l);

  /// Waits for the switch (or [patience]) and says whether to send.
  Future<bool> allowed() async {
    if (!_known) {
      try {
        await _ready.future.timeout(patience);
      } on TimeoutException {
        // Still unknown (offline, no Firebase): the default (on) applies.
      }
    }
    return _enabled;
  }

  @visibleForTesting
  void reset() {
    _enabled = true;
    _known = false;
    _ready = Completer<void>();
    _listeners.clear();
  }
}

/// Global entry point: the app reports through here, never through Sentry
/// directly, so tests and builds without a DSN need nothing.
class ErrorReporting {
  ErrorReporting._();

  static const int _maxPendingCaptures = 16;

  static final ErrorReportingGate gate = ErrorReportingGate();

  /// Sentry was initialised (a DSN was configured and the SDK started).
  static bool get active => _active;
  static bool _active = false;
  static bool _initPending = false;
  static bool _gateListenerRegistered = false;
  static ErrorReportingBackend? _backend;
  static final List<PendingErrorCapture> _pendingCaptures = [];
  static FlutterExceptionHandler? _previousFlutterOnError;
  static FlutterExceptionHandler? _earlyFlutterOnError;
  static ui.ErrorCallback? _previousPlatformOnError;
  static ui.ErrorCallback? _earlyPlatformOnError;

  /// The current page path (no query), set by the router.
  static String? _route;
  static String? get route => _route;
  static set route(String? path) {
    final p = path == null ? null : stripQuery(path);
    if (p == _route) return;
    _route = p;
    if (_active) {
      _backend?.setRoute(p ?? '');
    }
  }

  /// Test hook: receives every [capture] call (also without Sentry).
  @visibleForTesting
  static void Function(Object error, StackTrace? stack, Map<String, String> tags)? debugSink;

  /// Test hooks overriding deferred boot delay and backend loader cleanly.
  @visibleForTesting
  static Future<void> Function()? debugWaitBeforeInit;
  @visibleForTesting
  static Future<ErrorReportingBackend> Function()? debugLoadBackend;
  @visibleForTesting
  static bool? debugUseGuardedZone;
  @visibleForTesting
  static bool? debugWrapPreInitTransport;
  @visibleForTesting
  static Future<void>? debugInitFuture;
  @visibleForTesting
  static Future<void>? debugLastFlushFuture;

  /// Clears deferred initialization state between tests.
  @visibleForTesting
  static void resetForTesting() {
    _restoreEarlyErrorHandlers();
    _active = false;
    _initPending = false;
    _gateListenerRegistered = false;
    _backend = null;
    _route = null;
    debugLoadBackend = null;
    debugUseGuardedZone = null;
    debugWrapPreInitTransport = null;
    debugInitFuture = null;
    debugLastFlushFuture = null;
    _pendingCaptures.clear();
  }

  static bool get _bufferingEarly => _initPending && !_active;

  /// Reports a caught [error]. [section] names the feature (`content:<stream>`,
  /// `assistant`, `contact`, `admin`); the current route is added.
  static void capture(Object error, StackTrace? stack, {required String section, String? source}) {
    _recordCapture(PendingErrorCapture(error, stack, {'section': section, 'route': ?_route, 'source': ?source}));
  }

  static void _recordCapture(PendingErrorCapture item) {
    debugSink?.call(item.error, item.stack, item.tags);
    if (!gate.enabled) return;
    final backend = _backend;
    if (_active && backend != null) {
      unawaited(backend.capture(item));
      return;
    }
    if (_initPending) {
      _enqueuePendingCapture(item);
    }
  }

  static void _enqueuePendingCapture(PendingErrorCapture item) {
    if (_pendingCaptures.length >= _maxPendingCaptures) {
      _pendingCaptures.removeAt(0);
    }
    _pendingCaptures.add(item);
  }

  static void _flushPendingCaptures(ErrorReportingBackend backend) {
    if (!_active || !gate.enabled) {
      backend.discardBufferedEnvelopes();
      _pendingCaptures.clear();
      return;
    }
    final flushes = <Future<void>>[
      ?backend.flushBufferedEnvelopes(),
    ];
    if (_pendingCaptures.isNotEmpty) {
      final batch = List<PendingErrorCapture>.of(_pendingCaptures);
      _pendingCaptures.clear();
      flushes.addAll([
        for (final item in batch) backend.capture(item),
      ]);
    }
    if (flushes.isEmpty) return;
    final flush = Future.wait(flushes).then((_) {});
    debugLastFlushFuture = flush;
    unawaited(flush);
  }

  static void _registerGateListener() {
    if (_gateListenerRegistered) return;
    _gateListenerRegistered = true;
    // Switched off in /admin: close the SDK (stops JS / native handlers too).
    gate.addListener((enabled) {
      if (enabled) return;
      _pendingCaptures.clear();
      if (_active) {
        _active = false;
        final backend = _backend;
        if (backend != null) unawaited(backend.close());
      }
    });
  }

  static void _installEarlyFlutterHandler() {
    if (_earlyFlutterOnError != null) return;
    final prevFlutter = FlutterError.onError;
    _previousFlutterOnError = prevFlutter;
    _earlyFlutterOnError = (FlutterErrorDetails details) {
      if (_bufferingEarly && details.silent != true) {
        capture(details.exception, details.stack, section: 'flutter_error', source: 'early_startup');
      }
      prevFlutter?.call(details);
    };
    FlutterError.onError = _earlyFlutterOnError;
  }

  static void _installEarlyPlatformHandler() {
    if (_earlyPlatformOnError != null) return;
    final prevPlatform = ui.PlatformDispatcher.instance.onError;
    _previousPlatformOnError = prevPlatform;
    _earlyPlatformOnError = (Object error, StackTrace stack) {
      if (_bufferingEarly) {
        capture(error, stack, section: 'platform_error', source: 'early_startup');
      }
      return prevPlatform?.call(error, stack) ?? false;
    };
    ui.PlatformDispatcher.instance.onError = _earlyPlatformOnError;
  }

  static void _installEarlyErrorHandlers() {
    _installEarlyFlutterHandler();
    _installEarlyPlatformHandler();
  }

  static void _restoreEarlyErrorHandlers() {
    final earlyFlutter = _earlyFlutterOnError;
    if (earlyFlutter != null && identical(FlutterError.onError, earlyFlutter)) {
      FlutterError.onError = _previousFlutterOnError;
    }
    _earlyFlutterOnError = null;
    _previousFlutterOnError = null;

    final earlyPlatform = _earlyPlatformOnError;
    if (earlyPlatform != null && identical(ui.PlatformDispatcher.instance.onError, earlyPlatform)) {
      ui.PlatformDispatcher.instance.onError = _previousPlatformOnError;
    }
    _earlyPlatformOnError = null;
    _previousPlatformOnError = null;
  }

  static Future<void> _defaultWaitAfterFirstFrame() async {
    final binding = WidgetsFlutterBinding.ensureInitialized();
    final completer = Completer<void>();
    final fallback = Timer(const Duration(seconds: 2), () {
      if (!completer.isCompleted) completer.complete();
    });
    binding.addPostFrameCallback((_) {
      fallback.cancel();
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  static void _abortInit([ErrorReportingBackend? backend]) {
    backend?.discardBufferedEnvelopes();
    _restoreEarlyErrorHandlers();
    _active = false;
    _initPending = false;
    _pendingCaptures.clear();
  }

  static Future<void> _initAfterBoot(DeferredSentryConfig config) async {
    ErrorReportingBackend? backend;
    try {
      await (debugWaitBeforeInit ?? _defaultWaitAfterFirstFrame)();
      if (!gate.enabled) {
        _abortInit();
        return;
      }
      backend = await (debugLoadBackend ?? backend_loader.loadErrorReportingBackend)();
      if (!gate.enabled) {
        _abortInit(backend);
        return;
      }
      await backend.init(
        config,
        SentryInitHooks(
          gateAllowed: gate.allowed,
          restoreEarlyHandlers: _restoreEarlyErrorHandlers,
          wrapPreInitTransport: debugWrapPreInitTransport ?? kIsWeb,
          maxPendingCaptures: _maxPendingCaptures,
        ),
      );
      // Fallback cleanup for mocks or failed setups that do not run o.integrations.
      _restoreEarlyErrorHandlers();
      if (!gate.enabled) {
        _abortInit(backend);
        unawaited(backend.close());
        return;
      }
      _backend = backend;
      _active = true;
      _initPending = false;
      if (_route != null) {
        backend.setRoute(_route!);
      }
      _flushPendingCaptures(backend);
    } catch (e) {
      _abortInit(backend);
      debugPrint('Sentry init failed, running without error reporting: $e');
    }
  }

  static void _scheduleDeferredInit(DeferredSentryConfig config) {
    final initFuture = _initAfterBoot(config);
    debugInitFuture = initFuture;
    unawaited(initFuture);
  }

  static Future<void> _startWithDeferredInit(
    FutureOr<void> Function() appRunner,
    DeferredSentryConfig config,
  ) async {
    _installEarlyErrorHandlers();
    _initPending = true;
    final Future<void> appFuture;
    try {
      appFuture = Future<void>.value(appRunner());
    } catch (error, stack) {
      capture(error, stack, section: 'startup', source: 'app_runner');
      _scheduleDeferredInit(config);
      rethrow;
    }
    _scheduleDeferredInit(config);
    try {
      await appFuture;
    } catch (error, stack) {
      capture(error, stack, section: 'startup', source: 'app_runner');
      rethrow;
    }
  }

  static Future<void> _executeGuardedStart(
    FutureOr<void> Function() appRunner,
    DeferredSentryConfig config,
  ) {
    final completer = Completer<void>();
    runZonedGuarded(
      () {
        _startWithDeferredInit(appRunner, config).then(
          (_) {
            if (!completer.isCompleted) completer.complete();
          },
          onError: (Object error, StackTrace stack) {
            if (!completer.isCompleted) completer.completeError(error, stack);
          },
        );
      },
      (Object error, StackTrace stack) {
        _recordCapture(
          PendingErrorCapture(
            error,
            stack,
            {'section': 'unhandled', 'route': ?_route, 'source': 'zone'},
            isUnhandledZone: true,
          ),
        );
        debugPrint('Uncaught zone error: $error');
      },
    );
    return completer.future;
  }

  /// Starts [appRunner] immediately without blocking boot on Sentry SDK
  /// initialization. When a DSN is configured, installs temporary early-boot
  /// error handlers (`FlutterError.onError`, `PlatformDispatcher.onError`, and
  /// `runZonedGuarded` on web), defers Sentry chunk load + init past the first
  /// frame (+500 ms), and flushes buffered pre-init captures once active.
  static Future<void> run(FutureOr<void> Function() appRunner, {String? dsn, String? environment, String? release}) async {
    _registerGateListener();
    final useDsn = dsn ?? AppConfig.sentryDsn;
    if (useDsn == null || useDsn.isEmpty) {
      _abortInit();
      await appRunner();
      return;
    }
    final config = DeferredSentryConfig(
      dsn: useDsn,
      environment: environment ?? AppConfig.sentryEnvironment,
      release: release ?? AppConfig.sentryRelease,
    );
    final useZone = debugUseGuardedZone ?? (kIsWeb && identical(Zone.current, Zone.root));
    if (useZone) {
      await _executeGuardedStart(appRunner, config);
      return;
    }
    await _startWithDeferredInit(appRunner, config);
  }

  /// Sends one harmless test event (admin "Send test error", owner only).
  /// Returns false when reporting is not active.
  static Future<bool> sendTestEvent() async {
    final backend = _backend;
    if (!_active || !gate.enabled || backend == null) return false;
    return backend.sendTestEvent();
  }
}
