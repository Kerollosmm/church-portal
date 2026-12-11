// Sentry SDK runtime adapter (ADR-034 / ADR-122).
// Loaded via a deferred import on web (`error_reporting_loader_web.dart`) so
// `package:sentry` and `package:sentry_flutter` stay out of `main.dart.js`.

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sentry_flutter/sentry_flutter.dart';

import '../domain/error_privacy.dart';
import 'error_reporting_backend.dart';
import 'sentry_js_gate.dart';

/// Removes personal data from [event] (in place) and returns it.
SentryEvent scrubEvent(SentryEvent event) {
  event.user = null;
  event.serverName = null;
  _scrubRequest(event);
  // ignore: deprecated_member_use
  event.extra = null;
  _scrubTags(event);
  _scrubMessage(event);
  _scrubExceptions(event);
  if (event.transaction != null) event.transaction = stripQuery(event.transaction!);
  if (event.culprit != null) event.culprit = scrubText(event.culprit!);
  _scrubBreadcrumbs(event);
  _scrubContexts(event);
  return event;
}

void _scrubRequest(SentryEvent event) {
  final req = event.request;
  if (req == null) return;
  final ua = req.headers.entries.where((e) => e.key.toLowerCase() == 'user-agent');
  event.request = SentryRequest(
    url: req.url == null ? null : stripQuery(req.url!),
    method: req.method,
    headers: {for (final e in ua) e.key: e.value},
  );
}

void _scrubTags(SentryEvent event) {
  final tags = event.tags;
  if (tags == null) return;
  event.tags = {
    for (final e in tags.entries.where((e) => allowedTags.contains(e.key)))
      e.key: e.key == 'route' ? stripQuery(e.value) : e.value,
  };
}

void _scrubMessage(SentryEvent event) {
  final msg = event.message;
  if (msg == null) return;
  final formatted = msg.formatted.isEmpty ? msg.formatted : scrubText(msg.formatted);
  final template = msg.template;
  event.message = SentryMessage(
    formatted,
    template: template == null ? null : scrubText(template),
  );
}

void _scrubExceptions(SentryEvent event) {
  final exceptions = event.exceptions;
  if (exceptions == null) return;
  for (final ex in exceptions.where((e) => e.value != null)) {
    ex.value = scrubText(ex.value!);
  }
}

void _scrubBreadcrumbs(SentryEvent event) {
  final crumbs = event.breadcrumbs;
  if (crumbs == null) return;
  event.breadcrumbs = [
    for (final b in crumbs) ?scrubBreadcrumb(b),
  ];
}

void _scrubContexts(SentryEvent event) {
  // Custom contexts could carry form state: keep only the SDK's own ones.
  final stale = event.contexts.keys.where((k) => !sdkContextKeys.contains(k)).toList();
  stale.forEach(event.contexts.remove);
}

const Set<String> _urlBreadcrumbKeys = {'url', 'from', 'to'};

/// Breadcrumbs keep their category and a scrubbed message; URLs lose their
/// query string; free-text / form keys are dropped. User-interaction crumbs
/// (taps) are dropped entirely.
Breadcrumb? scrubBreadcrumb(Breadcrumb? b) {
  if (b == null) return null;
  if ((b.category ?? '').startsWith('ui.')) return null;
  if (b.message != null) b.message = scrubText(b.message!);
  final data = b.data;
  if (data != null) b.data = _scrubBreadcrumbData(data);
  return b;
}

Map<String, dynamic> _scrubBreadcrumbData(Map<String, dynamic> data) => {
      for (final e in data.entries.where((e) => !isSensitiveKey(e.key)))
        e.key: _scrubBreadcrumbValue(e.key, e.value),
    }..removeWhere((_, v) => v == null);

Object? _scrubBreadcrumbValue(String key, Object? value) => switch (value) {
      final String s when _urlBreadcrumbKeys.contains(key) => stripQuery(s),
      final String s => scrubText(s),
      final num n => n,
      final bool v => v,
      _ => null,
    };

typedef SentryInitCallback = Future<void> Function(
  FutureOr<void> Function(SentryFlutterOptions options) optionsConfiguration,
);

/// Test hook overriding `SentryFlutter.init` without pulling Sentry into
/// `error_reporting.dart`.
@visibleForTesting
SentryInitCallback? debugInitSentry;

/// The `beforeSend` of every event: waits for the admin switch, drops the
/// event when reporting is off, scrubs it otherwise.
Future<SentryEvent?> beforeSendSentry(
  SentryEvent event,
  Hint hint,
  Future<bool> Function() gateAllowed,
) async {
  if (!await gateAllowed()) return null;
  return scrubEvent(event);
}

/// Applies the project's privacy and error-only settings to [o].
void configureSentryOptions(
  SentryFlutterOptions o,
  DeferredSentryConfig config, {
  required Future<SentryEvent?> Function(SentryEvent event, Hint hint) beforeSend,
}) {
  o.dsn = config.dsn;
  o.environment = config.environment;
  if (config.release != null) o.release = config.release;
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
  _PendingEnvelopeTransport(this._inner, this._maxPendingCaptures);

  final Transport _inner;
  final int _maxPendingCaptures;
  final List<SentryEnvelope> _pending = [];
  bool _ready = false;
  bool _closed = false;

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    if (_closed) return SentryId.empty();
    if (_ready) return _inner.send(envelope);
    if (_pending.length >= _maxPendingCaptures) {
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

/// Production [ErrorReportingBackend] backed by `package:sentry_flutter`.
class SentryErrorReportingBackend implements ErrorReportingBackend {
  _PendingEnvelopeTransport? _pendingTransport;

  void _wrapPreInitTransport(SentryFlutterOptions o, SentryInitHooks hooks) {
    if (!hooks.wrapPreInitTransport) return;
    // Buffer envelopes sent after FlutterErrorIntegration takes over on web
    // while WebSdkIntegration is still downloading the JS SDK (client == null).
    _pendingTransport ??= _PendingEnvelopeTransport(o.transport, hooks.maxPendingCaptures);
    o.transport = _pendingTransport!;
  }

  @override
  Future<void> init(DeferredSentryConfig config, SentryInitHooks hooks) async {
    final initFn = debugInitSentry ?? (opts) => SentryFlutter.init(opts);
    await initFn((o) {
      configureSentryOptions(
        o,
        config,
        beforeSend: (event, hint) => beforeSendSentry(event, hint, hooks.gateAllowed),
      );
      _wrapPreInitTransport(o, hooks);
      // Restore true originals inside Sentry._callIntegrations right before
      // OnErrorIntegration / FlutterErrorIntegration run (zero async gap).
      o.addIntegrationByIndex(0, _RestoreEarlyHandlersIntegration(hooks.restoreEarlyHandlers));
    });
    // The Sentry JS SDK (web) reports window errors itself; give it the same gate + scrubbing.
    installSentryJsGate(hooks.gateAllowed);
  }

  @override
  void setRoute(String route) {
    Sentry.configureScope((s) => s.setTag('route', route));
  }

  @override
  Future<void> capture(PendingErrorCapture item) {
    void applyTags(Scope scope) {
      for (final e in item.tags.entries) {
        scope.setTag(e.key, e.value);
      }
    }

    if (item.isUnhandledZone) {
      final event = SentryEvent(
        throwable: ThrowableMechanism(Mechanism(type: 'runZonedGuarded', handled: false), item.error),
        level: SentryLevel.fatal,
      );
      return Sentry.captureEvent(event, stackTrace: item.stack, withScope: applyTags)
          .then((_) {}, onError: (Object _) {});
    }
    return Sentry.captureException(item.error, stackTrace: item.stack, withScope: applyTags)
        .then((_) {}, onError: (Object _) {});
  }

  @override
  Future<void>? flushBufferedEnvelopes() => _pendingTransport?.flushAndActivate();

  @override
  void discardBufferedEnvelopes() {
    _pendingTransport?.discard();
    _pendingTransport = null;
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

/// Factory invoked by the platform loader once the library is ready.
ErrorReportingBackend createSentryBackend() => SentryErrorReportingBackend();
