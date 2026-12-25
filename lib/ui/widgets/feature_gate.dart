import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/features.dart' show Sections, sectionsForPath;
import '../../domain/season_preset.dart' show PresetOption, PresetPrev;
import '../../state/providers.dart';
import 'common.dart';

bool _isMeetingsRoute(String path) => switch (sectionsForPath(path)) { [Sections.meetings] => true, _ => false };

bool _isMeetingsPausedByPreset(WidgetRef ref) {
  final p = ref.watch(featuresProvider.select((f) => f.seasonPreset));
  if (p == null || !p.has(PresetOption.hideMeetings)) return false;
  if (!p.isStaged) return p.prevBool(PresetPrev.meetings) ?? true;
  return ref.watch(featuresStreamProvider.select((fs) => fs.value?.enabled(Sections.meetings) ?? true));
}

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
    final pausedMeetings = !enabled && _isMeetingsRoute(path) && _isMeetingsPausedByPreset(ref);
    // A switched-off section is not indexable (noindex, no canonical link).
    setDocumentRouteMeta(
      path: path,
      indexable: enabled,
      title: enabled ? context.routeDocumentTitle(path) : context.documentTitle(context.tr('sectionUnavailable')),
    );
    return enabled ? child : SectionUnavailable(pausedMeetings: pausedMeetings);
  }
}

class SectionUnavailable extends StatelessWidget {
  final bool pausedMeetings;
  const SectionUnavailable({super.key, this.pausedMeetings = false});

  @override
  Widget build(BuildContext context) {
    final title = pausedMeetings ? context.pick('الاجتماعات ومدارس الأحد متوقفة مؤقتًا', 'Sunday school & meetings are paused') : context.tr('sectionUnavailable');
    final hint = pausedMeetings
        ? context.pick('الاجتماعات ومدارس الأحد متوقفة مؤقتًا خلال الموسم الحالي، وتُستأنف بمشيئة الله بعد انتهاء الموسم.', 'Sunday school & meetings are paused during the current season and will resume once it ends.')
        : context.tr('sectionUnavailableHint');
    return PageBody(children: [
      const SizedBox(height: 40),
      Icon(pausedMeetings ? Icons.info_outline_rounded : Icons.visibility_off_rounded, size: 64, color: context.pal.muted),
      const SizedBox(height: 12),
      Text(title, key: Key(pausedMeetings ? 'educationMeetingsPausedNotice' : 'sectionUnavailable'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 6),
      Text(hint, textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
      const SizedBox(height: 16),
      Center(child: FilledButton(onPressed: () => context.go('/'), child: Text(context.tr('backHome')))),
    ]);
  }
}
