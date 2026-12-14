// Native IO implementation using `package_info_plus`.

import 'package:package_info_plus/package_info_plus.dart';

import '../domain/app_update.dart';

Future<int> readCurrentAppBuild() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final rawBuild = int.tryParse(info.buildNumber) ?? 1;
    return normalizeInstalledAppBuild(rawBuild);
  } catch (_) {
    return 1;
  }
}
