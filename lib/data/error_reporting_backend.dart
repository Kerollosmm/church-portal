// Pure-Dart interface between [ErrorReporting] and the Sentry SDK backend so
// web builds defer `package:sentry_flutter` out of `main.dart.js`.

import 'dart:async';

/// A single error captured before Sentry finishes initializing (or while active).
class PendingErrorCapture {
  final Object error;
  final StackTrace? stack;
  final Map<String, String> tags;
  final bool isUnhandledZone;

  const PendingErrorCapture(
    this.error,
    this.stack,
    this.tags, {
    this.isUnhandledZone = false,
  });
}

/// Configuration passed into the deferred Sentry initializer after first frame.
class DeferredSentryConfig {
  final String dsn;
  final String environment;
  final String? release;

  const DeferredSentryConfig({
    required this.dsn,
    required this.environment,
    this.release,
  });
}

/// Callback interface handed to [ErrorReportingBackend.init] to keep parameter
/// lists compact and avoid importing Sentry types into the eager web bundle.
class SentryInitHooks {
  final Future<bool> Function() gateAllowed;
  final void Function() restoreEarlyHandlers;
  final bool wrapPreInitTransport;
  final int maxPendingCaptures;

  const SentryInitHooks({
    required this.gateAllowed,
    required this.restoreEarlyHandlers,
    required this.wrapPreInitTransport,
    required this.maxPendingCaptures,
  });
}

/// Runtime adapter implemented by `error_reporting_sentry.dart` (deferred on web).
abstract class ErrorReportingBackend {
  Future<void> init(DeferredSentryConfig config, SentryInitHooks hooks);
  void setRoute(String route);
  Future<void> capture(PendingErrorCapture item);
  Future<void>? flushBufferedEnvelopes();
  void discardBufferedEnvelopes();
  Future<void> close();
  Future<bool> sendTestEvent();
}
