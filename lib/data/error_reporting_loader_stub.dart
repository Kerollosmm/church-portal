// Non-web (Android/iOS/VM) loader: returns the Sentry backend directly without
// deferred-library overhead.

import 'error_reporting_backend.dart';
import 'error_reporting_sentry.dart';

Future<ErrorReportingBackend> loadErrorReportingBackend() async => createSentryBackend();
