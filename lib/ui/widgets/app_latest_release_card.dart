// Shared poster-system card displaying the latest Android app release read
// strictly from `/app/android/version.json` (zero hardcoded version numbers).
//
// Strict one-way import DAG: zero admin, state, or `package:http` imports so
// both deferred public sections and `/admin` share this widget cleanly.

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/app_install.dart' show resolveInstallUrl;
import '../../domain/app_update.dart';
import '../../domain/bidi.dart' show formatWesternBidi, ltrIsolate;
import 'poster_system.dart';

/// String table owned by the app-release widgets (registered before build so
/// text stays out of `main.dart.js`, Golden Rule 12).
const Map<String, List<String>> appLatestReleaseStrings = {
  'appReleaseTitle': ['آخر إصدار التطبيق', 'Latest app release'],
  'appReleaseAccent': ['التطبيق الرسمي', 'Official App'],
  'appReleaseSubtitle': [
    'حمّل آخر نسخة لأندرويد مباشرةً من موقع الكنيسة.',
    'Download the latest Android version directly from the church portal.',
  ],
  'appReleaseReadOnlyNote': [
    'للقراءة فقط — تُجلب البيانات مباشرةً من ملف \u2066/app/android/version.json\u2069 دون صلاحيات أو كتابة جديدة.',
    'Read-only — loaded directly from /app/android/version.json with no new permissions or writes.',
  ],
  'appReleaseVersionBadge': ['الإصدار {v}', 'Version {v}'],
  'appReleaseBuildBadge': ['البناء {b}', 'Build {b}'],
  'appReleasePublishedAt': ['تاريخ النشر: {d}', 'Published: {d}'],
  'appReleasePublishedUnknown': ['تاريخ النشر غير متاح', 'Publish date unavailable'],
  'appReleaseDownloadArm64': ['تحميل {abi}', 'Download {abi}'],
  'appReleaseArm64Hint': ['للهواتف الحديثة (٦٤ بت)', 'Modern phones (64-bit)'],
  'appReleaseDownloadArm32': ['تحميل {abi}', 'Download {abi}'],
  'appReleaseArm32Hint': ['للهواتف الأقدم (٣٢ بت)', 'Older phones (32-bit)'],
  'appReleaseLoading': ['جارٍ قراءة بيانات آخر إصدار…', 'Loading latest release info…'],
  'appReleaseErrorTitle': ['تعذر تحميل بيانات الإصدار', 'Unable to load release info'],
  'appReleaseErrorBody': [
    'لم نتمكن من قراءة ملف \u2066/app/android/version.json\u2069 حاليًا. حاول مرة أخرى بعد قليل.',
    'Could not read /app/android/version.json right now. Please try again shortly.',
  ],
  'appReleaseNoLinks': [
    'لا تتوفر روابط تحميل APK صالحة في هذا الإصدار حاليًا.',
    'No valid APK download links are currently listed for this release.',
  ],
  'appReleaseRefresh': ['تحديث بيانات الإصدار', 'Refresh release info'],
  'appReleaseSourceChip': ['المصدر: \u2066/app/android/version.json\u2069', 'Source: /app/android/version.json'],
};

/// Callback invoked when the user taps an APK download button.
typedef ReleaseDownloadHandler = Future<void> Function(String url);

/// Reusable poster-styled card rendering loading, error, empty, or loaded
/// release metadata from `/app/android/version.json`.
class AppLatestReleaseCard extends StatelessWidget {
  final bool loading;
  final Object? error;
  final UpdateManifest? manifest;
  final VoidCallback? onRetry;
  final VoidCallback? onRefresh;
  final ReleaseDownloadHandler? onDownload;
  final bool showTitle;
  final bool readOnlyNote;

  const AppLatestReleaseCard({
    super.key,
    this.loading = false,
    this.error,
    this.manifest,
    this.onRetry,
    this.onRefresh,
    this.onDownload,
    this.showTitle = true,
    this.readOnlyNote = false,
  });

  Future<void> _handleDownload(String url) {
    final resolved = resolveInstallUrl(url, Uri.base);
    final handler = onDownload;
    if (handler != null) return handler(resolved);
    return openUrl(resolved);
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(appLatestReleaseStrings);

    if (loading && manifest == null) {
      return KeyedSubtree(
        key: const ValueKey('app-release-loading'),
        child: PosterStateCard.loading(
          lineCount: 4,
          semanticLabel: context.tr('appReleaseLoading'),
        ),
      );
    }

    if (error != null || manifest == null) {
      return KeyedSubtree(
        key: const ValueKey('app-release-error'),
        child: PosterStateCard.error(
          icon: Icons.cloud_off_outlined,
          title: context.tr('appReleaseErrorTitle'),
          message: context.tr('appReleaseErrorBody'),
          retryLabel: onRetry == null ? null : context.tr('retry'),
          onRetry: onRetry,
        ),
      );
    }

    final m = manifest!;
    final pal = context.pal;
    final poster = pal.poster;
    final arm64 = releaseApkForAbi(m, kArm64Abi);
    final arm32 = releaseApkForAbi(m, kArm32Abi);
    final publishedText = formatReleasePublishedAt(m.publishedAt, arabic: context.isAr);

    final badges = <Widget>[
      PosterStatusBadge(
        key: const ValueKey('app-release-version'),
        icon: Icons.new_releases_outlined,
        tone: PosterBadgeTone.espresso,
        label: context.tr('appReleaseVersionBadge', {'v': formatWesternBidi(m.version)}),
      ),
      PosterStatusBadge(
        key: const ValueKey('app-release-build'),
        icon: Icons.layers_outlined,
        tone: PosterBadgeTone.gold,
        label: context.tr('appReleaseBuildBadge', {'b': formatWesternBidi('${m.build}')}),
      ),
      if (readOnlyNote)
        PosterStatusBadge(
          key: const ValueKey('app-release-readonly-badge'),
          icon: Icons.visibility_outlined,
          tone: PosterBadgeTone.parchment,
          label: context.tr('appReleaseSourceChip'),
        ),
    ];

    final downloadButtons = <Widget>[
      if (arm64 != null)
        _ReleaseDownloadButton(
          buttonKey: const ValueKey('app-release-download-arm64'),
          abi: kArm64Abi,
          label: context.tr('appReleaseDownloadArm64', {'abi': ltrIsolate(kArm64Abi)}),
          hint: context.tr('appReleaseArm64Hint'),
          sizeBytes: arm64.size,
          primary: true,
          onPressed: () => _handleDownload(arm64.url),
        ),
      if (arm32 != null)
        _ReleaseDownloadButton(
          buttonKey: const ValueKey('app-release-download-arm32'),
          abi: kArm32Abi,
          label: context.tr('appReleaseDownloadArm32', {'abi': ltrIsolate(kArm32Abi)}),
          hint: context.tr('appReleaseArm32Hint'),
          sizeBytes: arm32.size,
          primary: arm64 == null,
          onPressed: () => _handleDownload(arm32.url),
        ),
    ];

    return PosterSurfaceCard(
      key: const ValueKey('app-release-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showTitle || onRefresh != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (showTitle) ...[
                  ExcludeSemantics(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: poster.gold.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: poster.goldBorder.withValues(alpha: 0.55),
                          width: kPosterBorderWidth,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(Icons.system_update_rounded, color: pal.primary, size: 22),
                    ),
                  ),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        context.tr('appReleaseTitle'),
                        style: AppFonts.heading(size: 20, color: pal.primary, height: 1.25),
                      ),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (onRefresh != null)
                  IconButton(
                    key: const ValueKey('app-release-refresh'),
                    tooltip: context.tr('appReleaseRefresh'),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    icon: Icon(Icons.refresh_rounded, color: pal.primary),
                    onPressed: loading ? null : onRefresh,
                  ),
              ],
            ),
            const SizedBox(height: Space.m),
          ],
          Wrap(
            spacing: Space.s,
            runSpacing: Space.s,
            children: badges,
          ),
          const SizedBox(height: Space.m),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.event_available_outlined, size: 18, color: poster.parchmentMuted),
                ),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: Text(
                  publishedText.isNotEmpty
                      ? context.tr('appReleasePublishedAt', {'d': publishedText})
                      : context.tr('appReleasePublishedUnknown'),
                  key: const ValueKey('app-release-published-at'),
                  style: TextStyle(
                    fontSize: 14,
                    color: poster.parchmentInk,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
          if (readOnlyNote) ...[
            const SizedBox(height: Space.s),
            Text(
              context.tr('appReleaseReadOnlyNote'),
              style: TextStyle(fontSize: 12.5, color: poster.parchmentMuted, height: 1.5),
            ),
          ],
          const SizedBox(height: Space.l),
          if (downloadButtons.isEmpty)
            Container(
              key: const ValueKey('app-release-no-links'),
              padding: const EdgeInsets.all(Space.m),
              decoration: BoxDecoration(
                color: poster.gold.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: poster.goldBorder.withValues(alpha: 0.45)),
              ),
              child: Text(
                context.tr('appReleaseNoLinks'),
                style: TextStyle(fontSize: 13.5, color: poster.parchmentInk, height: 1.5),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
                final sideBySide = downloadButtons.length == 2 &&
                    constraints.maxWidth >= 520 &&
                    textScale < 1.5;
                if (sideBySide) {
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: downloadButtons[0]),
                        const SizedBox(width: Space.m),
                        Expanded(child: downloadButtons[1]),
                      ],
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < downloadButtons.length; i++) ...[
                      if (i > 0) const SizedBox(height: Space.s),
                      downloadButtons[i],
                    ],
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

class _ReleaseDownloadButton extends StatelessWidget {
  final Key buttonKey;
  final String abi;
  final String label;
  final String hint;
  final int sizeBytes;
  final bool primary;
  final VoidCallback onPressed;

  const _ReleaseDownloadButton({
    required this.buttonKey,
    required this.abi,
    required this.label,
    required this.hint,
    required this.sizeBytes,
    required this.primary,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final poster = context.pal.poster;
    final sizeMb = releaseApkSizeMb(sizeBytes);
    final sizeText = sizeMb > 0
        ? context.tr('sizeMb', {'mb': formatWesternBidi(sizeMb.toStringAsFixed(1))})
        : '';
    final subline = sizeText.isNotEmpty ? '$hint • $sizeText' : hint;

    final child = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ExcludeSemantics(
          child: Icon(
            primary ? Icons.download_rounded : Icons.android_outlined,
            size: 20,
          ),
        ),
        const SizedBox(width: Space.s),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.3),
              ),
              Text(
                subline,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, height: 1.35),
              ),
            ],
          ),
        ),
      ],
    );

    if (primary) {
      return FilledButton(
        key: buttonKey,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: poster.espressoSurface,
          foregroundColor: poster.espressoInk,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.m),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kPosterRadius),
            side: BorderSide(color: poster.gold.withValues(alpha: 0.7), width: kPosterBorderWidth),
          ),
        ),
        child: child,
      );
    }

    return OutlinedButton(
      key: buttonKey,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: poster.parchmentInk,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.m),
        side: BorderSide(color: poster.goldBorder, width: kPosterBorderWidth),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kPosterRadius),
        ),
      ),
      child: child,
    );
  }
}
