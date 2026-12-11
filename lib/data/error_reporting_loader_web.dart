// Web loader: defers `package:sentry_flutter` into a separate `.part.js` chunk
// loaded only after the first frame + 500 ms delay (ADR-122).

import 'error_reporting_backend.dart';
import 'error_reporting_sentry.dart' deferred as sentry_backend;

Future<ErrorReportingBackend> loadErrorReportingBackend() async {
  await sentry_backend.loadLibrary();
  return sentry_backend.createSentryBackend();
}
