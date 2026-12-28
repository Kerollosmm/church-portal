import 'package:material_ui/material_ui.dart';

import '../../domain/models.dart';
import 'deferred_loader.dart';
import 'map_embed.dart' deferred as map_embed;
import 'milestone_card.dart' deferred as milestone_card;

/// Web implementation: keeps [map_embed] (and Flutter's PlatformView layer)
/// isolated in a deferred JS chunk loaded only when Home's map section activates.
Widget buildDeferredChurchMap({
  required ChurchSettings settings,
  Widget? loadingPlaceholder,
}) =>
    DeferredLoader(
      source: 'map_embed',
      loadLibrary: map_embed.loadLibrary,
      loadingPlaceholder: loadingPlaceholder,
      builder: (_) => map_embed.ChurchMap(settings: settings),
    );

/// Web implementation: keeps [milestone_card] isolated in a deferred JS chunk
/// loaded only when Home's milestones section activates.
Widget buildDeferredMilestoneGrid({
  required List<Milestone> items,
  required Widget Function(List<Widget> children) gridBuilder,
  Widget? loadingPlaceholder,
}) =>
    DeferredLoader(
      source: 'milestone_card',
      loadLibrary: milestone_card.loadLibrary,
      loadingPlaceholder: loadingPlaceholder,
      builder: (_) => gridBuilder([
        for (final m in items) milestone_card.MilestoneCard(m, key: ValueKey('homeMilestone-${m.id}')),
      ]),
    );
