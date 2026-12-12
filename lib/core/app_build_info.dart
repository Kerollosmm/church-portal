// Conditional platform helper for reading the installed app build number.
// Returns 1 on web without pulling `package:package_info_plus` into main.dart.js.
export 'app_build_info_stub.dart' if (dart.library.io) 'app_build_info_io.dart';
