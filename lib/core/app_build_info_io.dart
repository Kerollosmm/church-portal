// Native IO implementation using `package_info_plus`.

import 'package:package_info_plus/package_info_plus.dart';

Future<int> readCurrentAppBuild() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return int.tryParse(info.buildNumber) ?? 1;
  } catch (_) {
    return 1;
  }
}
