// Error tracking with Sentry (ADR-034): crash / error reports from the web
// and Android apps, privacy first (PDPL) and switchable in /admin.
//
// - Off without a DSN (debug runs and tests; see resolveSentryDsn).
// - Off while the admin switch `settings/features.errorReporting` is off:
//   [ErrorReportingGate] answers every event and the SDK is closed.
// - No visitor identity, form text or URL query strings ([scrubEvent]).

import 'dart:async';
import 'dart:ui' as ui show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../config/app_config.dart';
import '../core/content_ready.dart';
import '../domain/error_privacy.dart';
import 'sentry_js_gate.dart';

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

/// Removes personal data from [event] (in place) and returns it.
SentryEvent scrubEvent(SentryEvent event) {
  event.user = null;
  event.serverName = null;
  final req = event.request;
  if (req != null) {
    final ua = req.headers.entries.where((e) => e.key.toLowerCase() == 'user-agent');
    event.request = SentryRequest(
      url: req.url == null ? null : stripQuery(req.url!),
      method: req.method,
      headers: {for (final e in ua) e.key: e.value},
    );
  }
  // ignore: deprecated_member_use
  event.extra = null;
  final tags = event.tags;
  if (tags != null) {
    event.tags = {
      for (final e in tags.entries)
        if (allowedTags.contains(e.key)) e.key: e.key == 'route' ? stripQuery(e.value) : e.value,
    };
  }
  final msg = event.message;
  if (msg != null) {
    event.message = SentryMessage(msg.formatted.isEmpty ? msg.formatted : scrubText(msg.formatted),
        template: msg.template == null ? null : scrubText(msg.template!));
  }
  for (final ex in event.exceptions ?? const <SentryException>[]) {
    final v = ex.value;
    if (v != null) ex.value = scrubText(v);
  }
  if (event.transaction != null) event.transaction = stripQuery(event.transaction!);
  if (event.culprit != null) event.culprit = scrubText(event.culprit!);
  final crumbs = event.breadcrumbs;
  if (crumbs != null) {
    event.breadcrumbs = [
      for (final b in crumbs) ?scrubBreadcrumb(b),
    ];
  }
  // Custom contexts could carry form state: keep only the SDK's own ones.
  for (final k in event.contexts.keys.toList()) {
    if (!sdkContextKeys.contains(k)) event.contexts.remove(k);
  }
  return event;
}

/// Breadcrumbs keep their category and a scrubbed message; URLs lose their
/// query string; free-text / form keys are dropped. User-interaction crumbs
/// (taps) are dropped entirely.
Breadcrumb? scrubBreadcrumb(Breadcrumb? b) {
  if (b == null) return null;
  final cat = b.category ?? '';
  if (cat.startsWith('ui.')) return null;
  if (b.message != null) b.message = scrubText(b.message!);
  final data = b.data;
  if (data != null) {
    b.data = {
      for (final e in data.entries)
        if (!isSensitiveKey(e.key))
          e.key: switch (e.value) {
            final String s when e.key == 'url' || e.key == 'from' || e.key == 'to' => stripQuery(s),
            final String s => scrubText(s),
            final num n => n,
            final bool v => v,
            _ => null,
          },
    }..removeWhere((_, v) => v == null);
  }
  return b;
}

typedef SentryInitCallback = Future<void> Function(
  FutureOr<void> Function(SentryFlutterOptions options) optionsConfiguration,
);

class _PendingCapture {
  final Object error;
  final StackTrace? stack;
  final Map<String, String> tags;
  final Mechanism? mechanism;
  final SentryLevel? level;
  const _PendingCapture(this.error, this.stack, this.tags, {this.mechanism, this.level});
}

class _DeferredSentryConfig {
  final String dsn;
  final String environment;
  final String? release;
  const _DeferredSentryConfig({
    required this.dsn,
    required this.environment,
    this.release,
  });
}

class _RestoreEarlyHandlersIntegration implements Integration<SentryOptions> {
  const _RestoreEarlyHandlersIntegration(this._restore);

  final void Function() _restore;

  @override
  FutureOr<void> call(Hub hub, SentryOptions options) {
    _restore();
  }

  @override
  FutureOr<void> close() {}
}

class _PendingEnvelopeTransport implements Transport {
  _PendingEnvelopeTransport(this._inner);

  final Transport _inner;
  final List<SentryEnvelope> _pending = [];
  bool _ready = false;
  bool _closed = false;

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    if (_closed) return SentryId.empty();
    if (_ready) return _inner.send(envelope);
    if (_pending.length >= ErrorReporting._maxPendingCaptures) {
      _pending.removeAt(0);
    }
    _pending.add(envelope);
    return envelope.header.eventId;
  }

  Future<void>? flushAndActivate() {
    if (_closed) {
      _pending.clear();
      return null;
    }
    _ready = true;
    if (_pending.isEmpty) return null;
    final batch = List<SentryEnvelope>.of(_pending);
    _pending.clear();
    return Future.wait([
      for (final envelope in batch) _inner.send(envelope),
    ]).then((_) {}, onError: (Object _) {});
  }

  void discard() {
    _closed = true;
    _ready = false;
    _pending.clear();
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
  static final List<_PendingCapture> _pendingCaptures = [];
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
      Sentry.configureScope((s) => s.setTag('route', p ?? ''));
    }
  }

  /// Test hook: receives every [capture] call (also without Sentry).
  @visibleForTesting
  static void Function(Object error, StackTrace? stack, Map<String, String> tags)? debugSink;

  /// Test hooks overriding deferred boot delay and SDK initializer cleanly.
  @visibleForTesting
  static Future<void> Function()? debugWaitBeforeInit;
  @visibleForTesting
  static SentryInitCallback? debugInitSentry;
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
    _route = null;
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
    _recordCapture(_PendingCapture(error, stack, {'section': section, 'route': ?_route, 'source': ?source}));
  }

  static void _recordCapture(_PendingCapture item) {
    debugSink?.call(item.error, item.stack, item.tags);
    if (!gate.enabled) return;
    if (_active) {
      unawaited(_sendCaptured(item));
      return;
    }
    if (_initPending) {
      _enqueuePendingCapture(item);
    }
  }

  static void _enqueuePendingCapture(_PendingCapture item) {
    if (_pendingCaptures.length >= _maxPendingCaptures) {
      _pendingCaptures.removeAt(0);
    }
    _pendingCaptures.add(item);
  }

  static Future<void> _sendCaptured(_PendingCapture item) {
    void applyTags(Scope scope) {
      for (final e in item.tags.entries) {
        scope.setTag(e.key, e.value);
      }
    }

    if (item.mechanism != null) {
      final event = SentryEvent(
        throwable: ThrowableMechanism(item.mechanism!, item.error),
        level: item.level,
      );
      return Sentry.captureEvent(event, stackTrace: item.stack, withScope: applyTags)
          .then((_) {}, onError: (Object _) {});
    }
    return Sentry.captureException(item.error, stackTrace: item.stack, withScope: applyTags)
        .then((_) {}, onError: (Object _) {});
  }

  static void _flushPendingCaptures([_PendingEnvelopeTransport? pendingTransport]) {
    if (!_active || !gate.enabled) {
      pendingTransport?.discard();
      _pendingCaptures.clear();
      return;
    }
    final flushes = <Future<void>>[
      ?pendingTransport?.flushAndActivate(),
    ];
    if (_pendingCaptures.isNotEmpty) {
      final batch = List<_PendingCapture>.of(_pendingCaptures);
      _pendingCaptures.clear();
      flushes.addAll([
        for (final item in batch) _sendCaptured(item),
      ]);
    }
    if (flushes.isEmpty) return;
    final flush = Future.wait(flushes).then((_) {});
    debugLastFlushFuture = flush;
    unawaited(flush);
  }

  /// The `beforeSend` of every event: waits for the admin switch, drops the
  /// event when reporting is off, scrubs it otherwise.
  static Future<SentryEvent?> beforeSend(SentryEvent event, Hint hint) async {
    if (!await gate.allowed()) return null;
    return scrubEvent(event);
  }

  /// Applies the project's settings to [o] (also used by tests).
  static void configure(SentryFlutterOptions o, {required String dsn, required String environment, String? release}) {
    o.dsn = dsn;
    o.environment = environment;
    if (release != null) o.release = release;
    // Privacy (PDPL, ADR-034).
    o.sendDefaultPii = false;
    o.attachScreenshot = false;
    o.attachViewHierarchy = false;
    o.reportViewHierarchyIdentifiers = false;
    o.enableUserInteractionBreadcrumbs = false;
    o.enableUserInteractionTracing = false;
    o.replay.sessionSampleRate = 0;
    o.replay.onErrorSampleRate = 0;
    // No release-health sessions: nothing leaves the device unless an error
    // happens (and the admin switch allows it).
    o.enableAutoSessionTracking = false;
    // Errors only: no performance tracing, no profiling.
    o.tracesSampleRate = null;
    o.enableAutoPerformanceTracing = false;
    o.maxBreadcrumbs = 40;
    // No "discarded events" reports either: with the switch off, nothing at all.
    o.sendClientReports = false;
    o.beforeSend = beforeSend;
    o.beforeBreadcrumb = (b, _) => scrubBreadcrumb(b);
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
        unawaited(Sentry.close());
      }
    });
  }

  static void _installEarlyFlutterHandler() {
    if (_earlyFlutterOnError != null) return;
    final prevFlutter = FlutterError.onError;
    _previousFlutterOnError = prevFlutter;
    _earlyFlutterOnError = (FlutterErrorDetails details) {
      if (_bufferingEarly) {
        if (details.silent != true) {
          capture(details.exception, details.stack, section: 'flutter_error', source: 'early_startup');
        }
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
    if (ContentReady.isWeb) return ContentReady.whenIdle;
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

  static Future<void> _initAfterBoot(_DeferredSentryConfig config) async {
    _PendingEnvelopeTransport? pendingTransport;
    try {
      await (debugWaitBeforeInit ?? _defaultWaitBeforeInit)();
      if (!gate.enabled) {
        _restoreEarlyErrorHandlers();
        _initPending = false;
        _pendingCaptures.clear();
        return;
      }
      final initFn = debugInitSentry ?? (opts) => SentryFlutter.init(opts);
      final wrapTransport = debugWrapPreInitTransport ?? kIsWeb;
      await initFn((o) {
        configure(o, dsn: config.dsn, environment: config.environment, release: config.release);
        if (wrapTransport) {
          // Buffer envelopes sent after FlutterErrorIntegration takes over on web
          // while WebSdkIntegration is still downloading the JS SDK (client == null).
          pendingTransport ??= _PendingEnvelopeTransport(o.transport);
          o.transport = pendingTransport!;
        }
        // Restore true originals inside Sentry._callIntegrations right before
        // OnErrorIntegration / FlutterErrorIntegration run (zero async gap).
        o.addIntegrationByIndex(0, const _RestoreEarlyHandlersIntegration(_restoreEarlyErrorHandlers));
      });
      // Fallback cleanup for mocks or failed setups that do not run o.integrations.
      _restoreEarlyErrorHandlers();
      if (!gate.enabled) {
        pendingTransport?.discard();
        _active = false;
        _initPending = false;
        _pendingCaptures.clear();
        unawaited(Sentry.close());
        return;
      }
      _active = true;
      _initPending = false;
      if (_route != null) {
        Sentry.configureScope((s) => s.setTag('route', _route!));
      }
      // The Sentry JS SDK (web) reports window errors itself; give it the same gate + scrubbing.
      installSentryJsGate(gate.allowed);
      _flushPendingCaptures(pendingTransport);
    } catch (e) {
      pendingTransport?.discard();
      _restoreEarlyErrorHandlers();
      _initPending = false;
      _pendingCaptures.clear();
      debugPrint('Sentry init failed, running without error reporting: $e');
    }
  }

  static void _scheduleDeferredInit(_DeferredSentryConfig config) {
    final initFuture = _initAfterBoot(config);
    debugInitFuture = initFuture;
    unawaited(initFuture);
  }

  static Future<void> _startWithDeferredInit(
    FutureOr<void> Function() appRunner,
    _DeferredSentryConfig config,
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
    _DeferredSentryConfig config,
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
          _PendingCapture(
            error,
            stack,
            {'section': 'unhandled', 'route': ?_route, 'source': 'zone'},
            mechanism: Mechanism(type: 'runZonedGuarded', handled: false),
            level: SentryLevel.fatal,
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
  /// `runZonedGuarded` on web), defers `SentryFlutter.init` until
  /// [ContentReady.whenIdle] on web (or past the first frame + 500 ms on
  /// non-web platforms), and flushes buffered pre-init captures once active.
  static Future<void> run(FutureOr<void> Function() appRunner, {String? dsn, String? environment, String? release}) async {
    _registerGateListener();
    final useDsn = dsn ?? AppConfig.sentryDsn;
    if (useDsn == null || useDsn.isEmpty) {
      _restoreEarlyErrorHandlers();
      _active = false;
      _initPending = false;
      _pendingCaptures.clear();
      await appRunner();
      return;
    }
    final config = _DeferredSentryConfig(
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
    // A drop in beforeSend (switch turned off meanwhile) returns the empty id.
    final id = await Sentry.captureException(
      StateError('Test error from /admin (ignore)'),
      stackTrace: StackTrace.current,
      withScope: (s) {
        s.setTag('section', 'admin');
        s.setTag('test', 'true');
      },
    );
    return id != const SentryId.empty();
  }
}
