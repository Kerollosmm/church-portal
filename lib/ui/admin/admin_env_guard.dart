// Non-production environment guard for `/admin` (Phase 23, Gate 1).
// Hard-blocks writes to `settings/notifications` and the 7 push/notification
// keys on `settings/features` outside the two official production web origins
// (`maximos-domadios-church.web.app` and `maximos-domadios-church.pages.dev`)
// or a release native build with `SENTRY_ENVIRONMENT=production`.
import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'admin_strings.dart';

/// Strict allow-list of production web hostnames allowed to mutate live
/// notification and push settings. Excludes `firebaseapp.com`,
/// `asafra-church-portal.web.app`, `pr-*.pages.dev`, `localhost`, and IPs.
const kProdNotificationWebHosts = <String>{
  'maximos-domadios-church.web.app',
  'maximos-domadios-church.pages.dev',
};

/// The 7 `settings/features` keys that control live push/notification delivery
/// and are blocked outside production.
const kNotificationFeatureKeys = <String>{
  'push',
  'pushVapidKey',
  'pushTypes',
  'reminderLeads',
  'reminderDefaultLead',
  'reminderSources',
  'notifyTypes',
};

/// Optional test hook allowing debug-mode widget tests to exercise both
/// production and non-production branches deterministically.
class AdminEnvGuard {
  AdminEnvGuard._();

  static bool? debugOverride;
}

bool _hasExplicitEnvArgs(bool? isWeb, bool? isRelease, String? sentryEnv, Uri? baseUri) =>
    [isWeb, isRelease, sentryEnv, baseUri].any((v) => v != null);

bool _isProdWebOrigin(Uri uri) =>
    uri.scheme == 'https' &&
    kProdNotificationWebHosts.contains(uri.host.toLowerCase());

/// Returns `true` only for verified production admin runtimes.
///
/// Requires an explicit `--dart-define=SENTRY_ENVIRONMENT=production`
/// ([AppConfig.sentryEnvironmentDefine], not the release fallback in
/// [AppConfig.sentryEnvironment]) so local `--release` Android/web builds stay
/// blocked. On web, also requires HTTPS and an exact host match in
/// [kProdNotificationWebHosts].
bool isProdAdminEnvironment({
  bool? isWeb,
  bool? isRelease,
  String? sentryEnv,
  Uri? baseUri,
}) {
  final override = AdminEnvGuard.debugOverride;
  if (!_hasExplicitEnvArgs(isWeb, isRelease, sentryEnv, baseUri) && override != null) {
    return override;
  }
  final release = isRelease ?? kReleaseMode;
  final env = sentryEnv ?? AppConfig.sentryEnvironmentDefine;
  if (!release || env != 'production') return false;
  return !(isWeb ?? kIsWeb) || _isProdWebOrigin(baseUri ?? Uri.base);
}

/// Returns `true` when writing [changedKeys] to [docPath] must be blocked
/// outside production. Non-notification `settings/features` keys and all other
/// collections remain writable (under the global warning banner).
bool isBlockedNonProdWrite(
  String docPath,
  Iterable<String> changedKeys, {
  bool? isProd,
}) {
  if (isProd ?? isProdAdminEnvironment()) return false;
  if (docPath == 'settings/notifications') return true;
  if (docPath == 'settings/features') {
    return changedKeys.any(kNotificationFeatureKeys.contains);
  }
  return false;
}

/// High-contrast red warning banner displayed across `/admin` (and in a scoped
/// variant inside `NotificationsAdminSection`) whenever the app runs outside
/// production.
class NonProdAdminBanner extends StatelessWidget {
  final bool scopedToNotifications;
  final bool? isProdOverride;

  const NonProdAdminBanner({
    super.key,
    this.scopedToNotifications = false,
    this.isProdOverride,
  });

  @override
  Widget build(BuildContext context) {
    if (isProdOverride ?? isProdAdminEnvironment()) {
      return const SizedBox.shrink();
    }
    registerAdminStrings();
    final key = scopedToNotifications
        ? const ValueKey('non-prod-notifications-banner')
        : const ValueKey('non-prod-admin-banner');
    final textKey = scopedToNotifications
        ? 'admin_nonProdBannerNotifications'
        : 'admin_nonProdBannerGlobal';
    final bg = context.pal.alert;
    final fg = context.pal.onAlert;

    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        key: key,
        color: bg,
        borderRadius: scopedToNotifications ? BorderRadius.circular(10) : BorderRadius.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: fg, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr(textKey),
                  style: TextStyle(
                    color: fg,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
