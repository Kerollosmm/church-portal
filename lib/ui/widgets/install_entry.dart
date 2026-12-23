// Extracted from `common.dart` so `common.dart` stays below CodeScene's file
// declaration threshold while keeping the install guide chunk deferred.

import 'package:material_ui/material_ui.dart';

import '../../core/install_env.dart';
import '../../core/launch.dart';
import '../../domain/app_update.dart';
import '../../domain/features.dart';
import 'apk_install_guide.dart' deferred as guide;
import 'deferred_action.dart';

/// Preloads the deferred install-guide chunk outside `FakeAsync` test zones
/// so Dart VM deferred loading completes reliably across widget tests.
@visibleForTesting
Future<void> preloadInstallGuideForTest() => guide.loadLibrary();

Future<void> _loadInstallGuide(
  BuildContext context,
  Future<void> Function(BuildContext) show, {
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
}) =>
    runDeferredAction(
      context: context,
      loadLibrary: guide.loadLibrary,
      source: 'apk_install_guide',
      onLoadingChanged: onLoadingChanged,
      handle: handle,
      guardKey: handle ?? 'apk_install_guide',
      onLoaded: () => show(context),
    );

/// Opens the appropriate deferred install sheet or APK download for the
/// permanent «حمّل التطبيق» entry in the Footer and drawer.
Future<void> launchInstallEntry(
  BuildContext context,
  InstallEnv env,
  InstallSettings settings, {
  UpdateManifest? releaseManifest,
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
}) async {
  final osInfo = detectInstallOs(
    userAgent: env.userAgent,
    platform: env.platform,
    maxTouchPoints: env.maxTouchPoints,
  );
  final action = resolveInstallEntryAction(
    os: osInfo.os,
    androidUrl: settings.androidUrl,
    hasPrompt: env.hasDeferredPrompt,
    inAppBrowser: osInfo.inAppBrowser,
  );
  switch (action) {
    case InstallAction.apk:
      final arm64 = releaseManifest != null ? releaseApkForAbi(releaseManifest, kArm64Abi) : null;
      final arm32 = releaseManifest != null ? releaseApkForAbi(releaseManifest, kArm32Abi) : null;
      final mainUrl = arm64?.url ?? settings.androidUrl;
      final olderUrl = arm32?.url ?? settings.androidUrl32;
      final mainSizeMb = arm64 != null ? releaseApkSizeMb(arm64.size) : 0.0;
      final olderSizeMb = arm32 != null ? releaseApkSizeMb(arm32.size) : 0.0;
      openUrl(resolveInstallUrl(mainUrl, Uri.base));
      final hasOlder = olderUrl.trim().isNotEmpty;
      await _loadInstallGuide(
        context,
        (c) => guide.showApkInstallGuide(
          c,
          apkSizeMb: mainSizeMb > 0 ? mainSizeMb : null,
          olderApkSizeMb: hasOlder && olderSizeMb > 0 ? olderSizeMb : null,
          onDownloadOlder: hasOlder ? () => openUrl(resolveInstallUrl(olderUrl, Uri.base)) : null,
        ),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.pwaPrompt:
      final shown = await env.promptInstall();
      if (!shown && context.mounted) {
        await _loadInstallGuide(
          context,
          (c) => (osInfo.os == InstallOs.desktop || osInfo.os == InstallOs.other)
              ? guide.showDesktopInstallSteps(c)
              : guide.showAndroidInstallSteps(c),
          onLoadingChanged: onLoadingChanged,
          handle: handle,
        );
      }
    case InstallAction.androidSteps:
      await _loadInstallGuide(
        context,
        (c) => guide.showAndroidInstallSteps(c),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.iosSteps:
      await _loadInstallGuide(
        context,
        (c) => guide.showIosInstallSteps(c),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.inAppBrowserSteps:
      await _loadInstallGuide(
        context,
        (c) => guide.showInAppBrowserInstallSteps(c, os: osInfo.os),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.desktopSteps:
    case InstallAction.none:
      await _loadInstallGuide(
        context,
        (c) => guide.showDesktopInstallSteps(c),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
  }
}
