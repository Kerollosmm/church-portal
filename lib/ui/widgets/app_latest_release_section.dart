// Deferred public "آخر إصدار التطبيق" section for HomePage (Golden Rule 12).
// Reads strictly from `/app/android/version.json` via [appReleaseManifestProvider].

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../state/providers.dart';
import 'app_latest_release_card.dart';
import 'poster_system.dart';

/// Public website app-download / latest-release section.
/// Hidden when `installPrompt` is switched off in `/admin` (Golden Rule 6).
class AppLatestReleaseSection extends ConsumerWidget {
  final ReleaseDownloadHandler? onDownload;

  const AppLatestReleaseSection({
    super.key,
    this.onDownload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(appLatestReleaseStrings);
    final installSettings = ref.watch(installSettingsProvider);
    if (!installSettings.enabled) return const SizedBox.shrink();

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
            titleSize: MediaQuery.sizeOf(context).width >= 600 ? 28 : 24,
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
