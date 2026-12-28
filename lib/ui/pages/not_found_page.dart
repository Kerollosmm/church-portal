import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

/// "Page not found" (404) with themed icon, explanation, search link, and
/// feature-gated shortcuts to enabled sections.
class NotFoundPage extends ConsumerWidget {
  const NotFoundPage({super.key});

  static const _shortcuts = <(String path, String labelKey, IconData icon)>[
    ('/mass-schedule', 'massSchedule', Icons.access_time_filled_rounded),
    ('/readings', 'readings', Icons.menu_book_rounded),
    ('/church-education', 'education', Icons.school_rounded),
    ('/contact', 'contact', Icons.call_rounded),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final features = ref.watch(featuresProvider);
    final pal = context.pal;
    final shortcuts = [for (final s in _shortcuts) if (features.routeEnabled(s.$1)) s];
    return PageBody(children: [
      const SizedBox(height: 24),
      Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  '404',
                  key: const Key('notFoundWatermark'),
                  style: displayStyle(
                    context,
                    size: 128,
                    color: pal.primary.withValues(alpha: 0.08),
                    height: 1.0,
                  ).copyWith(fontWeight: FontWeight.w900),
                ),
              ),
            ),
            Icon(Icons.explore_off_rounded, size: 76, color: pal.primary),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Text(
        context.tr('notFound'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(color: pal.primary, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            context.tr('notFoundDesc'),
            key: const Key('notFoundDesc'),
            textAlign: TextAlign.center,
            style: TextStyle(color: pal.muted, height: 1.5),
          ),
        ),
      ),
      const SizedBox(height: 20),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.center,
        children: [
          FilledButton.icon(
            key: const Key('notFoundHomeButton'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => context.go('/'),
            icon: const Icon(Icons.home_rounded),
            label: Text(context.tr('backHome')),
          ),
          if (features.routeEnabled('/search'))
            OutlinedButton.icon(
              key: const Key('notFoundSearchButton'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => context.go('/search'),
              icon: const Icon(Icons.search_rounded),
              label: Text(context.tr('search')),
            ),
        ],
      ),
      if (shortcuts.isNotEmpty) ...[
        const SizedBox(height: 20),
        Wrap(
          key: const Key('notFoundShortcuts'),
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final (path, labelKey, icon) in shortcuts)
              OutlinedButton.icon(
                key: ValueKey('notFoundShortcut-$labelKey'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: pal.primary,
                ),
                icon: Icon(icon, size: 18),
                label: Text(context.tr(labelKey)),
                onPressed: () => context.go(path),
              ),
          ],
        ),
      ],
    ]);
  }
}
