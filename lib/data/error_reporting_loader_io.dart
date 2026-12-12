import 'error_reporting_backend.dart';
import 'error_reporting_sentry.dart';

/// Loads the Sentry backend directly on native platforms and VM tests.
Future<ErrorReportingBackend> loadErrorReportingBackend() async => createSentryBackend();
