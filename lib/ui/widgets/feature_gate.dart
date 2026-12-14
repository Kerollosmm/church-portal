import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../state/providers.dart';
import 'common.dart';

/// Shows [child] only while the section(s) behind [path] are switched on in
/// `settings/features`; otherwise a friendly "not available" page.
class FeatureGate extends ConsumerWidget {
  final String path;
  final Widget child;
  const FeatureGate({super.key, required this.path, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featuresReadyProvider)) {
      // Initial render: the route's canonical URL until the switches arrive.
      setDocumentRouteMeta(path: path, indexable: true, title: context.routeDocumentTitle(path));
      return const PageBody(children: [
        SizedBox(height: 60),
        Center(child: BootSafeSpinner(spinnerKey: Key('featuresLoading'))),
      ]);
    }
    final enabled = ref.watch(featuresProvider.select((f) => f.routeEnabled(path)));
    // A switched-off section is not indexable (noindex, no canonical link).
    setDocumentRouteMeta(
      path: path,
      indexable: enabled,
      title: enabled ? context.routeDocumentTitle(path) : context.documentTitle(context.tr('sectionUnavailable')),
    );
    return enabled ? child : const SectionUnavailable();
  }
}

class SectionUnavailable extends StatelessWidget {
  const SectionUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    return PageBody(children: [
      const SizedBox(height: 40),
      Icon(Icons.visibility_off_rounded, size: 64, color: context.pal.muted),
      const SizedBox(height: 12),
      Text(context.tr('sectionUnavailable'),
          key: const Key('sectionUnavailable'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 6),
      Text(context.tr('sectionUnavailableHint'),
          textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
      const SizedBox(height: 16),
      Center(child: FilledButton(onPressed: () => context.go('/'), child: Text(context.tr('backHome')))),
    ]);
  }
}
