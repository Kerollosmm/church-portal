import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../config/app_config.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../domain/app_update.dart';

/// Latest published Android release, read live from the update manifest
/// (`/app/android/version.json`) so the site and admin always show the
/// newest APK without a code change per release. Read-only.
class AppReleaseCard extends StatefulWidget {
  const AppReleaseCard({super.key});

  @override
  State<AppReleaseCard> createState() => _AppReleaseCardState();
}

class _AppReleaseCardState extends State<AppReleaseCard> {
  late final Future<UpdateManifest?> _future = _load();

  Future<UpdateManifest?> _load() async {
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.dataOrigin}/app/android/version.json'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return UpdateManifest.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<UpdateManifest?>(
      future: _future,
      builder: (context, snap) {
        final m = snap.data;
        if (m == null || m.version.isEmpty) return const SizedBox.shrink();
        final ar = context.isAr;
        final date = m.publishedAt.length >= 10 ? m.publishedAt.substring(0, 10) : m.publishedAt;
        Widget btn(String key, String label) {
          final asset = m.apks[key];
          if (asset == null || asset.url.isEmpty) return const SizedBox.shrink();
          return FilledButton.icon(
            key: ValueKey('appRelease-$key'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => openUrl(asset.url),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(label),
          );
        }

        return Card(
          key: const ValueKey('app-release-card'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  const Icon(Icons.android_rounded, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      ar ? 'آخر إصدار للتطبيق' : 'Latest app release',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                Text(
                  ar
                      ? 'الإصدار ${m.version} (بناء ${m.build}) — نُشر $date'
                      : 'Version ${m.version} (build ${m.build}) — published $date',
                ),
                const SizedBox(height: 12),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  btn('arm64-v8a', ar ? 'تحميل أندرويد (٦٤ بت)' : 'Download Android (64-bit)'),
                  btn('armeabi-v7a', ar ? 'تحميل أندرويد (٣٢ بت)' : 'Download Android (32-bit)'),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }
}
