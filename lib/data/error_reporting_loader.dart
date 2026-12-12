// Conditional platform loader for the Sentry backend (ADR-034):
// - Web (`dart.library.js_interop`): loads `error_reporting_sentry.dart` via
//   `deferred as` so `package:sentry_flutter` stays out of `main.dart.js`.
// - Native Android / VM tests: imports the backend directly.
export 'error_reporting_loader_io.dart'
    if (dart.library.js_interop) 'error_reporting_loader_web.dart';
