// Error tracking with Sentry (ADR-034): crash / error reports from the web
// and Android apps, privacy first (PDPL) and switchable in /admin.
//
// - Off without a DSN (debug runs, tests, and loopback web hosts; see resolveSentryDsn).
// - Off while the admin switch `settings/features.errorReporting` is off:
//   [ErrorReportingGate] answers every event and the SDK is closed.
// - No visitor identity, form text or URL query strings (scrubbed in
//   `error_reporting_sentry.dart`, deferred on web until `ContentReady.whenIdle`).

import 'dart:async';
import 'dart:ui' as ui show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/app_config.dart';
import '../core/content_ready.dart';
import '../domain/error_privacy.dart';
import 'error_reporting_backend.dart';
import 'error_reporting_loader.dart';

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
/// directly, so tests and builds without a DSN need nothing and web builds
/// defer loading `package:sentry_flutter` into a lazy chunk.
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
  static final List<ErrorReportingCapture> _pendingCaptures = [];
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
      _backend?.setRoute(p);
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
  @visibleForTesting
  static String? debugWebHost;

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
    debugWaitBeforeInit = null;
    debugWebHost = null;
    _pendingCaptures.clear();
  }

  static bool get _bufferingEarly => _initPending && !_active;

  /// Reports a caught [error]. [section] names the feature (`content:<stream>`,
  /// `assistant`, `contact`, `admin`); the current route is added.
  static void capture(Object error, StackTrace? stack, {required String section, String? source}) {
    _recordCapture(ErrorReportingCapture(error, stack, {'section': section, 'route': ?_route, 'source': ?source}));
  }

  static void _recordCapture(ErrorReportingCapture item) {
    debugSink?.call(item.error, item.stack, item.tags);
    if (!gate.enabled) return;
    final activeBackend = _active ? _backend : null;
    if (activeBackend != null) {
      unawaited(activeBackend.sendCapture(item));
      return;
    }
    if (_initPending) {
      _enqueuePendingCapture(item);
    }
  }

  static void _enqueuePendingCapture(ErrorReportingCapture item) {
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
      final batch = List<ErrorReportingCapture>.of(_pendingCaptures);
      _pendingCaptures.clear();
      flushes.addAll([
        for (final item in batch) backend.sendCapture(item),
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
        final activeBackend = _backend;
        _backend = null;
        if (activeBackend != null) {
          unawaited(activeBackend.close());
        }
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

  static Future<void> _defaultWaitBeforeInit() async {
    if (ContentReady.isWeb) {
      await ContentReady.whenIdlePriority(IdlePriority.background);
      return;
    }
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

  static void _abortEarlyInit() {
    _restoreEarlyErrorHandlers();
    _active = false;
    _backend = null;
    _initPending = false;
    _pendingCaptures.clear();
  }

  static void _activateBackend(ErrorReportingBackend backend) {
    _backend = backend;
    _active = true;
    _initPending = false;
    if (_route != null) {
      backend.setRoute(_route);
    }
    // The Sentry JS SDK (web) reports window errors itself; give it the same gate + scrubbing.
    backend.installJsGate(gate.allowed);
    _flushPendingCaptures(backend);
  }

  static Future<void> _initAfterBoot(ErrorReportingConfig config) async {
    ErrorReportingBackend? backend;
    try {
      await (debugWaitBeforeInit ?? _defaultWaitBeforeInit)();
      if (!gate.enabled) {
        _abortEarlyInit();
        return;
      }
      backend = await (debugLoadBackend ?? loadErrorReportingBackend)();
      if (!gate.enabled) {
        _abortEarlyInit();
        return;
      }
      await backend.init(
        config,
        isAllowed: gate.allowed,
        restoreEarlyHandlers: _restoreEarlyErrorHandlers,
        wrapPreInitTransport: debugWrapPreInitTransport,
      );
      // Fallback cleanup for mocks or failed setups that do not run o.integrations.
      _restoreEarlyErrorHandlers();
      if (!gate.enabled) {
        backend.discardBufferedEnvelopes();
        _abortEarlyInit();
        unawaited(backend.close());
        return;
      }
      _activateBackend(backend);
    } catch (e) {
      backend?.discardBufferedEnvelopes();
      _abortEarlyInit();
      debugPrint('Sentry init failed, running without error reporting: $e');
    }
  }

  static void _scheduleDeferredInit(ErrorReportingConfig config) {
    final initFuture = _initAfterBoot(config);
    debugInitFuture = initFuture;
    unawaited(initFuture);
  }

  static Future<void> _startWithDeferredInit(
    FutureOr<void> Function() appRunner,
    ErrorReportingConfig config,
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
    ErrorReportingConfig config,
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
          ErrorReportingCapture(
            error,
            stack,
            {'section': 'unhandled', 'route': ?_route, 'source': 'zone'},
            mechanism: const ErrorReportingMechanism(
              type: 'runZonedGuarded',
              handled: false,
              levelName: 'fatal',
            ),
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
  /// `runZonedGuarded` on web), defers backend loading and `SentryFlutter.init`
  /// until [ContentReady.whenIdle] on web (or first frame + 500 ms off-web),
  /// and flushes buffered pre-init captures once active.
  static Future<void> run(FutureOr<void> Function() appRunner, {String? dsn, String? environment, String? release}) async {
    _registerGateListener();
    final webHost = debugWebHost ?? (kIsWeb ? Uri.base.host : null);
    final useDsn = isLoopbackWebHost(webHost) ? null : (dsn ?? AppConfig.sentryDsn);
    if (useDsn == null || useDsn.isEmpty) {
      _abortEarlyInit();
      await appRunner();
      return;
    }
    final config = ErrorReportingConfig(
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
    if (!_active || !gate.enabled) return false;
    final activeBackend = _backend;
    if (activeBackend == null) return false;
    return activeBackend.sendTestEvent();
  }
}
