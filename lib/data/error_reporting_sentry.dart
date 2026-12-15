// Deferred Sentry SDK backend (ADR-034, ADR-195): holds all
// `package:sentry_flutter` types, PII scrubbing, transport buffering, and SDK
// lifecycle calls so web builds load Sentry in a lazy `.part.js` chunk on
// `ContentReady.whenIdle` and send events via Dart `HttpTransport`.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../core/content_ready.dart';
import '../domain/error_privacy.dart';
import 'error_reporting.dart';
import 'error_reporting_backend.dart';
import 'sentry_js_gate.dart';

const int _maxPendingEnvelopes = 16;

SentryRequest? _scrubRequest(SentryRequest? req) {
  if (req == null) return null;
  final ua = req.headers.entries.where((e) => e.key.toLowerCase() == 'user-agent');
  return SentryRequest(
    url: req.url == null ? null : stripQuery(req.url!),
    method: req.method,
    headers: {for (final e in ua) e.key: e.value},
  );
}

Map<String, String>? _scrubTags(Map<String, String>? tags) {
  if (tags == null) return null;
  return {
    for (final e in tags.entries)
      if (allowedTags.contains(e.key)) e.key: e.key == 'route' ? stripQuery(e.value) : e.value,
  };
}

SentryMessage? _scrubMessage(SentryMessage? msg) {
  if (msg == null) return null;
  final formatted = msg.formatted.isEmpty ? msg.formatted : scrubText(msg.formatted);
  final template = msg.template == null ? null : scrubText(msg.template!);
  return SentryMessage(formatted, template: template);
}

void _scrubExceptions(List<SentryException>? exceptions) {
  for (final ex in exceptions ?? const <SentryException>[]) {
    final value = ex.value;
    if (value != null) ex.value = scrubText(value);
    ex.type = normalizeErrorTypeName(ex.type, value: ex.value);
  }
}

List<String>? _buildStableFingerprint(SentryEvent event) {
  final exceptions = event.exceptions;
  if (exceptions == null || exceptions.isEmpty) return null;
  final primaryType = exceptions.first.type;
  if (primaryType == null || primaryType.isEmpty) return null;
  final section = event.tags?['section'];
  final source = event.tags?['source'];
  return [
    if (section != null && section.isNotEmpty) section,
    if (source != null && source.isNotEmpty) source,
    primaryType,
  ];
}

void _scrubCustomContexts(Contexts contexts) {
  for (final key in contexts.keys.toList()) {
    if (!sdkContextKeys.contains(key)) contexts.remove(key);
  }
}

/// Removes personal data from [event] (in place) and returns it.
SentryEvent scrubEvent(SentryEvent event) {
  event.user = null;
  event.serverName = null;
  event.request = _scrubRequest(event.request);
  // ignore: deprecated_member_use
  event.extra = null;
  event.tags = _scrubTags(event.tags);
  event.message = _scrubMessage(event.message);
  _scrubExceptions(event.exceptions);
  final existingFingerprint = event.fingerprint;
  if (existingFingerprint == null || existingFingerprint.isEmpty) {
    final stableFp = _buildStableFingerprint(event);
    if (stableFp != null) event.fingerprint = stableFp;
  }
  if (event.transaction != null) event.transaction = stripQuery(event.transaction!);
  if (event.culprit != null) event.culprit = scrubText(event.culprit!);
  final crumbs = event.breadcrumbs;
  if (crumbs != null) {
    event.breadcrumbs = [for (final b in crumbs) ?scrubBreadcrumb(b)];
  }
  // Custom contexts could carry form state: keep only the SDK's own ones.
  _scrubCustomContexts(event.contexts);
  return event;
}

Object? _scrubBreadcrumbValue(String key, Object? value) => switch (value) {
      final String s when key == 'url' || key == 'from' || key == 'to' => stripQuery(s),
      final String s => scrubText(s),
      final num n => n,
      final bool v => v,
      _ => null,
    };

Map<String, dynamic> _scrubBreadcrumbData(Map<String, dynamic> data) {
  final cleaned = <String, dynamic>{};
  for (final e in data.entries) {
    if (isSensitiveKey(e.key)) continue;
    final scrubbed = _scrubBreadcrumbValue(e.key, e.value);
    if (scrubbed != null) cleaned[e.key] = scrubbed;
  }
  return cleaned;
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
  if (data != null) b.data = _scrubBreadcrumbData(data);
  return b;
}

typedef SentryInitCallback = Future<void> Function(
  FutureOr<void> Function(SentryFlutterOptions options) optionsConfiguration,
);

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
    if (_pending.length >= _maxPendingEnvelopes) {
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

SentryLevel? _resolveSentryLevel(String? levelName) => switch (levelName) {
      'fatal' => SentryLevel.fatal,
      'error' => SentryLevel.error,
      'warning' => SentryLevel.warning,
      'info' => SentryLevel.info,
      'debug' => SentryLevel.debug,
      _ => null,
    };

/// Sentry-specific helpers and test hooks isolated inside the deferred library.
class SentryErrorReporting {
  SentryErrorReporting._();

  /// Test hook overriding `SentryFlutter.init`.
  @visibleForTesting
  static SentryInitCallback? debugInitSentry;

  /// The `beforeSend` of every event: waits for the admin switch, drops the
  /// event when reporting is off, scrubs it otherwise.
  static Future<SentryEvent?> beforeSend(SentryEvent event, Hint hint) =>
      _beforeSendWith(event, ErrorReporting.gate.allowed);

  static Future<SentryEvent?> _beforeSendWith(
    SentryEvent event,
    Future<bool> Function() isAllowed,
  ) async {
    if (!await isAllowed()) return null;
    return scrubEvent(event);
  }

  /// Applies the project's settings to [o] (also used by tests).
  static void configure(
    SentryFlutterOptions o, {
    required String dsn,
    required String environment,
    String? release,
  }) {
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
}

/// Concrete [ErrorReportingBackend] backed by `package:sentry_flutter`.
class SentryErrorReportingBackend implements ErrorReportingBackend {
  _PendingEnvelopeTransport? _pendingTransport;

  @override
  Future<void> init(
    ErrorReportingConfig config, {
    required Future<bool> Function() isAllowed,
    required void Function() restoreEarlyHandlers,
    bool? wrapPreInitTransport,
  }) {
    final initFn = SentryErrorReporting.debugInitSentry ?? (opts) => SentryFlutter.init(opts);
    final isWeb = ContentReady.isWeb;
    final shouldWrap = wrapPreInitTransport ?? false;
    return initFn((o) {
      SentryErrorReporting.configure(
        o,
        dsn: config.dsn,
        environment: config.environment,
        release: config.release,
      );
      if (isWeb) {
        // Skip WebSdkIntegration's unconditional bundle.tracing.min.js download
        // (tracing is disabled above) and reset transport to Sentry's default
        // NoOpTransport so SentryClient installs Dart's HttpTransport over fetch.
        o.autoInitializeNativeSdk = false;
        o.enableScopeSync = false;
        o.transport = SentryOptions().transport;
      }
      o.beforeSend = (event, _) => SentryErrorReporting._beforeSendWith(event, isAllowed);
      if (shouldWrap) {
        // Buffer envelopes while an async native/JS SDK transport initializes.
        _pendingTransport ??= _PendingEnvelopeTransport(o.transport);
        o.transport = _pendingTransport!;
      }
      // Restore true originals inside Sentry._callIntegrations right before
      // OnErrorIntegration / FlutterErrorIntegration run (zero async gap).
      o.addIntegrationByIndex(0, _RestoreEarlyHandlersIntegration(restoreEarlyHandlers));
    });
  }

  @override
  Future<void>? flushBufferedEnvelopes() => _pendingTransport?.flushAndActivate();

  @override
  void discardBufferedEnvelopes() {
    _pendingTransport?.discard();
  }

  @override
  void setRoute(String? route) {
    Sentry.configureScope((s) => s.setTag('route', route ?? ''));
  }

  @override
  Future<void> sendCapture(ErrorReportingCapture item) {
    final stableType = stableErrorType(item.error);
    final section = item.tags['section'];
    final source = item.tags['source'];
    void applyTags(Scope scope) {
      for (final e in item.tags.entries) {
        scope.setTag(e.key, e.value);
      }
      scope.fingerprint = [
        if (section != null && section.isNotEmpty) section,
        if (source != null && source.isNotEmpty) source,
        stableType,
      ];
    }

    final mech = item.mechanism;
    if (mech != null) {
      final event = SentryEvent(
        throwable: ThrowableMechanism(Mechanism(type: mech.type, handled: mech.handled), item.error),
        level: _resolveSentryLevel(mech.levelName),
      );
      return Sentry.captureEvent(event, stackTrace: item.stack, withScope: applyTags)
          .then((_) {}, onError: (Object _) {});
    }
    return Sentry.captureException(item.error, stackTrace: item.stack, withScope: applyTags)
        .then((_) {}, onError: (Object _) {});
  }

  @override
  void installJsGate(Future<bool> Function() isAllowed) {
    installSentryJsGate(isAllowed);
  }

  @override
  Future<void> close() => Sentry.close();

  @override
  Future<bool> sendTestEvent() async {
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

/// Factory invoked by the platform loader once the backend library is available.
ErrorReportingBackend createSentryBackend() => SentryErrorReportingBackend();
