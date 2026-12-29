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
  Future<UpdateManifest?> Function()? loadReleaseManifest,
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
}) async {
  final osInfo = detectInstallOs(
    userAgent: env.userAgent,
    platform: env.platform,
    maxTouchPoints: env.maxTouchPoints,
  );
  var manifest = releaseManifest;
  if (manifest == null &&
      loadReleaseManifest != null &&
      osInfo.os == InstallOs.android &&
      !osInfo.inAppBrowser) {
    onLoadingChanged?.call(true);
    try {
      manifest = await loadReleaseManifest();
    } catch (_) {
      manifest = null;
    } finally {
      onLoadingChanged?.call(false);
    }
    if (!context.mounted) return;
  }
  final arm64 = manifest != null ? releaseApkForAbi(manifest, kArm64Abi) : null;
  final arm32 = manifest != null ? releaseApkForAbi(manifest, kArm32Abi) : null;
  final mainAsset = arm64 ?? arm32;
  final olderAsset = arm64 != null ? arm32 : null;
  final resolvedAndroidUrl = (mainAsset?.url ?? '').trim().isNotEmpty
      ? mainAsset!.url.trim()
      : settings.androidUrl;
  final action = resolveInstallEntryAction(
    os: osInfo.os,
    androidUrl: resolvedAndroidUrl,
    hasPrompt: env.hasDeferredPrompt,
    inAppBrowser: osInfo.inAppBrowser,
  );
  switch (action) {
    case InstallAction.apk:
      final olderUrl = (olderAsset?.url ?? '').trim().isNotEmpty
          ? olderAsset!.url.trim()
          : settings.androidUrl32;
      final mainSizeMb = mainAsset != null ? releaseApkSizeMb(mainAsset.size) : settings.apkSizeMb;
      final olderSizeMb = olderAsset != null ? releaseApkSizeMb(olderAsset.size) : settings.apkSize32Mb;
      // Use same-tab navigation (`_self`) so an async manifest lookup never
      // loses browser user activation and triggers a popup blocker on web.
      openUrl(resolveInstallUrl(resolvedAndroidUrl, Uri.base), sameTab: true);
      final hasOlder = olderUrl.trim().isNotEmpty;
      await _loadInstallGuide(
        context,
        (c) => guide.showApkInstallGuide(
          c,
          apkSizeMb: mainSizeMb > 0 ? mainSizeMb : null,
          olderApkSizeMb: hasOlder && olderSizeMb > 0 ? olderSizeMb : null,
          onDownloadOlder: hasOlder ? () => openUrl(resolveInstallUrl(olderUrl, Uri.base), sameTab: true) : null,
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
