import 'error_reporting_backend.dart';
import 'error_reporting_sentry.dart' deferred as sentry_backend;

/// Lazily fetches the deferred Sentry backend chunk on web.
Future<ErrorReportingBackend> loadErrorReportingBackend() async {
  await sentry_backend.loadLibrary();
  return sentry_backend.createSentryBackend();
}
