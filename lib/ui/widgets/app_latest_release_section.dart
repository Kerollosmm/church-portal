// Deferred public "آخر إصدار التطبيق" section for HomePage (Golden Rule 12).
// Reads strictly from `/app/android/version.json` via [appReleaseManifestProvider].

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../domain/features.dart';
import '../../state/providers.dart';
import 'app_latest_release_card.dart';
import 'poster_system.dart';

/// Local string table owned by this deferred chunk so static isolation checks
/// (`test/bundle_isolation_test.dart`) resolve every `context.tr(...)` call here.
const Map<String, List<String>> _appReleaseSectionStrings = {
  'appReleaseTitle': ['آخر إصدار التطبيق', 'Latest app release'],
  'appReleaseAccent': ['التطبيق الرسمي', 'Official App'],
  'appReleaseSubtitle': [
    'حمّل آخر نسخة لأندرويد مباشرةً من موقع الكنيسة.',
    'Download the latest Android version directly from the church portal.',
  ],
};

/// Public website app-download / latest-release section.
/// Shown only on mobile web (`kIsWeb` and width `< 600`), and hidden when
/// `Sections.appRelease` or `installPrompt` is switched off in `/admin`.
class AppLatestReleaseSection extends ConsumerWidget {
  final ReleaseDownloadHandler? onDownload;
  @visibleForTesting
  final bool? isWebOverride;

  const AppLatestReleaseSection({
    super.key,
    this.onDownload,
    this.isWebOverride,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(_appReleaseSectionStrings);
    registerStrings(appLatestReleaseStrings);
    final isWeb = isWebOverride ?? kIsWeb;
    if (!isWeb || MediaQuery.sizeOf(context).width >= 600) return const SizedBox.shrink();
    final env = ref.watch(installEnvProvider);
    final os = detectInstallOs(
      userAgent: env.userAgent,
      platform: env.platform,
      maxTouchPoints: env.maxTouchPoints,
    ).os;
    if (os == InstallOs.ios) return const SizedBox.shrink();
    final sectionOn = ref.watch(featuresProvider.select((f) => f.enabled(Sections.appRelease)));
    final installEnabled = ref.watch(installSettingsProvider.select((s) => s.enabled));
    if (!sectionOn || !installEnabled) return const SizedBox.shrink();

    final releaseAsync = ref.watch(appReleaseManifestProvider);
    return Padding(
      key: const ValueKey('home-app-release-section'),
      padding: const EdgeInsets.only(top: 12, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PosterSectionHeader(
            title: context.tr('appReleaseTitle'),
            accent: context.tr('appReleaseAccent'),
            subtitle: context.tr('appReleaseSubtitle'),
            titleSize: 24,
          ),
          const SizedBox(height: 12),
          AppLatestReleaseCard(
            loading: releaseAsync.isLoading && !releaseAsync.hasValue,
            error: releaseAsync.hasError ? releaseAsync.error : null,
            manifest: releaseAsync.value,
            showTitle: false,
            onDownload: onDownload,
            onRetry: () => ref.invalidate(appReleaseManifestProvider),
          ),
        ],
      ),
    );
  }
}
