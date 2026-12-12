// Lightweight, Sentry-free contract between [ErrorReporting] and the
// platform-loaded Sentry backend (ADR-034).

/// Plain-Dart mechanism metadata for uncaught errors (e.g. `runZonedGuarded`).
class ErrorReportingMechanism {
  const ErrorReportingMechanism({
    required this.type,
    required this.handled,
    this.levelName,
  });

  final String type;
  final bool handled;
  final String? levelName;
}

/// Plain-Dart representation of a captured error buffered before SDK init.
class ErrorReportingCapture {
  const ErrorReportingCapture(
    this.error,
    this.stack,
    this.tags, {
    this.mechanism,
  });

  final Object error;
  final StackTrace? stack;
  final Map<String, String> tags;
  final ErrorReportingMechanism? mechanism;
}

/// Resolved DSN / environment / release configuration for deferred SDK init.
class ErrorReportingConfig {
  const ErrorReportingConfig({
    required this.dsn,
    required this.environment,
    this.release,
  });

  final String dsn;
  final String environment;
  final String? release;
}

/// Platform backend contract implemented by `error_reporting_sentry.dart`.
abstract class ErrorReportingBackend {
  Future<void> init(
    ErrorReportingConfig config, {
    required Future<bool> Function() isAllowed,
    required void Function() restoreEarlyHandlers,
    bool? wrapPreInitTransport,
  });

  Future<void>? flushBufferedEnvelopes();

  void discardBufferedEnvelopes();

  void setRoute(String? route);

  Future<void> sendCapture(ErrorReportingCapture item);

  void installJsGate(Future<bool> Function() isAllowed);

  Future<void> close();

  Future<bool> sendTestEvent();
}
