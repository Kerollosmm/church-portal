import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

import '../../domain/models.dart';
import 'deferred_loader.dart';
import 'map_embed.dart';
import 'milestone_card.dart';

Future<void> _alreadyLoaded() => SynchronousFuture<void>(null);

/// Non-web / VM implementation: builds [ChurchMap] synchronously so widget
/// tests inside `FakeAsync` never stall on deferred `loadLibrary()`.
Widget buildDeferredChurchMap({
  required ChurchSettings settings,
  Widget? loadingPlaceholder,
}) =>
    DeferredLoader(
      source: 'map_embed',
      loadLibrary: _alreadyLoaded,
      immediate: true,
      loadingPlaceholder: loadingPlaceholder,
      builder: (_) => ChurchMap(settings: settings),
    );

/// Non-web / VM implementation: builds [MilestoneCard] grid synchronously so
/// widget tests inside `FakeAsync` never stall on deferred `loadLibrary()`.
Widget buildDeferredMilestoneGrid({
  required List<Milestone> items,
  required Widget Function(List<Widget> children) gridBuilder,
  Widget? loadingPlaceholder,
}) =>
    DeferredLoader(
      source: 'milestone_card',
      loadLibrary: _alreadyLoaded,
      immediate: true,
      loadingPlaceholder: loadingPlaceholder,
      builder: (_) => gridBuilder([
        for (final m in items) MilestoneCard(m, key: ValueKey('homeMilestone-${m.id}')),
      ]),
    );
