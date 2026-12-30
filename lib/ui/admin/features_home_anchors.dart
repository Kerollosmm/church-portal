import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/features.dart';

/// Compact status pill shown on page-header rows in `FeaturesEditor`.
class FeaturesStatusBadge extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const FeaturesStatusBadge({
    super.key,
    required this.label,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: fg.withValues(alpha: 0.35)),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w700)),
      );
}

/// Metadata for a fixed (non-reorderable) home anchor row in `FeaturesEditor`.
class HomeAnchorSpec {
  final Key key;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final String? targetSection;
  final bool muted;

  const HomeAnchorSpec({
    required this.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.muted = false,
    this.actionLabel,
    this.targetSection,
  });
}

/// Single fixed home-anchor row (top event, featured pages, patrons).
class HomeAnchorTile extends StatelessWidget {
  final HomeAnchorSpec spec;
  final ValueChanged<String>? onOpen;

  const HomeAnchorTile({super.key, required this.spec, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final action = (spec.targetSection != null && spec.actionLabel != null && onOpen != null)
        ? TextButton(
            key: ValueKey('home-anchor-open-${spec.targetSection}'),
            onPressed: () => onOpen!(spec.targetSection!),
            child: Text(spec.actionLabel!),
          )
        : null;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final sub = spec.subtitle == null
        ? null
        : Text(spec.subtitle!, style: TextStyle(color: spec.muted ? context.pal.alert : context.pal.muted, fontSize: 12));
    return ListTile(
      key: spec.key,
      contentPadding: const EdgeInsetsDirectional.only(start: 4),
      leading: Icon(spec.icon, color: spec.muted ? context.pal.muted : context.pal.primary),
      title: Text(spec.title, style: TextStyle(color: spec.muted ? context.pal.muted : context.pal.ink, fontWeight: FontWeight.w600)),
      subtitle: (narrow && action != null)
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [?sub, action])
          : sub,
      trailing: narrow ? null : action,
    );
  }
}

/// Bottom discovery-anchors block (featured pages + patrons) shown below the
/// reorderable home blocks list.
class HomeDiscoveryAnchors extends StatelessWidget {
  final FeatureSettings settings;
  final ValueChanged<String>? onOpen;

  const HomeDiscoveryAnchors({super.key, required this.settings, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final pagesOn = settings.enabled(Sections.customPages);
    final saintsOn = settings.enabled(Sections.saints);
    return Column(
      key: const ValueKey('home-anchors-discovery'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            context.tr('homeAnchorDiscoveryNote'),
            style: TextStyle(color: context.pal.muted, fontSize: 12.5, height: 1.5),
          ),
        ),
        HomeAnchorTile(
          onOpen: onOpen,
          spec: HomeAnchorSpec(
            key: const ValueKey('home-anchor-featuredPages'),
            icon: Icons.auto_awesome_outlined,
            title: context.tr('homeAnchorFeaturedPages'),
            subtitle: pagesOn ? null : context.tr('homeAnchorFeaturedPagesOff'),
            muted: !pagesOn,
            actionLabel: context.tr('homeAnchorOpenPages'),
            targetSection: 'pages',
          ),
        ),
        HomeAnchorTile(
          onOpen: onOpen,
          spec: HomeAnchorSpec(
            key: const ValueKey('home-anchor-patrons'),
            icon: Icons.church_outlined,
            title: context.tr('homeAnchorPatrons'),
            subtitle: saintsOn ? null : context.tr('homeAnchorPatronsOff'),
            muted: !saintsOn,
          ),
        ),
      ],
    );
  }
}
