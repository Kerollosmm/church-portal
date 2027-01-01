// Pure-Dart effective public visibility evaluation for admin screens.
// Zero Flutter / Firebase imports so list views, editors, snackbars, and
// share buttons share one Cairo-time, FeatureSettings.effectiveAt-aware source
// of truth.

import 'cairo_time.dart';
import 'custom_content.dart' show BuiltInSections, PagePlacements;
import 'features.dart';
import 'models.dart' show isExpiredAdminDoc, isScheduledAdminDoc;

/// Effective public visibility state of an admin document at a Cairo-time instant.
enum AdminEffectiveVisibility {
  live,
  scheduled,
  expired,
  hiddenByItem,
  inactiveAlert,
  inactiveSeason,
  hiddenByParentCategory,
  hiddenBySection,
  hiddenBySeasonPreset,
}

const Map<String, String> _collectionSectionKeys = {
  'alerts': Sections.alerts,
  'liturgies': Sections.schedule,
  'seasons': Sections.schedule,
  'meetings': Sections.meetings,
  'activities': Sections.activities,
  'facilities': Sections.services,
  'saints': Sections.saints,
  'milestones': Sections.milestones,
  'categories': Sections.customSections,
  'entries': Sections.customSections,
  'pages': Sections.customPages,
};

/// Maps an admin [collection] (and its [data] for serving vs departed priests)
/// to its controlling [Sections] key, or `null` when no section toggle gates it.
String? adminCollectionSectionKey(
  String collection,
  Map<String, dynamic> data,
) {
  if (collection == 'priests') {
    final departed = data['status']?.toString() == 'departed';
    return departed ? Sections.departedPriests : Sections.priests;
  }
  return _collectionSectionKeys[collection];
}

/// Inputs required to evaluate an admin item's effective public visibility.
class AdminVisibilityInput {
  final String collection;
  final Map<String, dynamic> data;
  final FeatureSettings features;
  final DateTime now;

  /// Optional override for the item's own `visible` flag (e.g. optimistic
  /// toggle state in `CollectionListScreen` or live form toggle in `DocEditor`).
  final bool? itemVisibleOverride;

  /// Whether the item's parent custom category is visible (`false` when the
  /// parent category is hidden; `null` / `true` otherwise).
  final bool? parentCategoryVisible;

  const AdminVisibilityInput({
    required this.collection,
    required this.data,
    required this.features,
    required this.now,
    this.itemVisibleOverride,
    this.parentCategoryVisible,
  });
}

/// Effective visibility evaluation output for an admin item.
class AdminVisibilityResult {
  final AdminEffectiveVisibility state;

  /// Non-null whenever a parent section, active season preset, or hidden parent
  /// custom category blocks public visibility — even if the item itself is
  /// currently hidden, scheduled, or expired.
  final AdminEffectiveVisibility? parentBlocker;

  /// Controlling [Sections] key for the item's collection, if any.
  final String? sectionKey;

  /// [FeatureSettings.effectiveAt] evaluated at the requested Cairo instant.
  final FeatureSettings effectiveFeatures;

  const AdminVisibilityResult({
    required this.state,
    required this.effectiveFeatures,
    this.parentBlocker,
    this.sectionKey,
  });

  bool get isLive => state == AdminEffectiveVisibility.live;
  bool get isParentBlocked => parentBlocker != null;
}

AdminEffectiveVisibility? _evaluateSectionPageBlocker(
  AdminVisibilityInput input,
  FeatureSettings effectiveFeatures,
  DateTime nowCairo,
) {
  if (input.collection != 'pages') return null;
  final placement = '${input.data['placement'] ?? ''}'.trim();
  if (placement != PagePlacements.section) return null;
  final cid = '${input.data['categoryId'] ?? ''}'.trim();
  if (cid.isEmpty) return null;
  final builtInPath = BuiltInSections.pathFor(cid);
  if (builtInPath != null) {
    if (effectiveFeatures.routeEnabled(builtInPath)) return null;
    if (cid == BuiltInSections.meetings &&
        effectiveFeatures.isMeetingsPausedByPresetAt(nowCairo)) {
      return AdminEffectiveVisibility.hiddenBySeasonPreset;
    }
    return AdminEffectiveVisibility.hiddenBySection;
  }
  if (!effectiveFeatures.enabled(Sections.customSections)) {
    return AdminEffectiveVisibility.hiddenBySection;
  }
  return null;
}

AdminEffectiveVisibility? _evaluateParentBlocker({
  required AdminVisibilityInput input,
  required String? sectionKey,
  required FeatureSettings effectiveFeatures,
  required DateTime nowCairo,
}) {
  if (sectionKey != null && !effectiveFeatures.enabled(sectionKey)) {
    if (sectionKey == Sections.meetings &&
        effectiveFeatures.isMeetingsPausedByPresetAt(nowCairo)) {
      return AdminEffectiveVisibility.hiddenBySeasonPreset;
    }
    return AdminEffectiveVisibility.hiddenBySection;
  }
  final sectionPageBlocker = _evaluateSectionPageBlocker(
    input,
    effectiveFeatures,
    nowCairo,
  );
  if (sectionPageBlocker != null) return sectionPageBlocker;
  if (input.parentCategoryVisible == false) {
    return AdminEffectiveVisibility.hiddenByParentCategory;
  }
  return null;
}

/// Evaluates whether an admin document is publicly live, scheduled, expired,
/// hidden by its own flags, or hidden by its parent section, active staged
/// season preset, or parent custom category at [AdminVisibilityInput.now] in
/// Africa/Cairo time.
AdminVisibilityResult evaluateAdminVisibility(AdminVisibilityInput input) {
  final nowCairo = CairoTime.fromInstant(input.now);
  final effectiveFeatures = input.features.effectiveAt(nowCairo);
  final sectionKey = adminCollectionSectionKey(input.collection, input.data);
  final parentBlocker = _evaluateParentBlocker(
    input: input,
    sectionKey: sectionKey,
    effectiveFeatures: effectiveFeatures,
    nowCairo: nowCairo,
  );
  final itemVisible = input.itemVisibleOverride ?? (input.data['visible'] != false);
  final AdminEffectiveVisibility state;
  if (!itemVisible) {
    state = AdminEffectiveVisibility.hiddenByItem;
  } else if (input.collection == 'alerts' && input.data['active'] == false) {
    state = AdminEffectiveVisibility.inactiveAlert;
  } else if (input.collection == 'seasons' && input.data['active'] == false) {
    state = AdminEffectiveVisibility.inactiveSeason;
  } else if (isExpiredAdminDoc(input.collection, input.data, nowCairo)) {
    state = AdminEffectiveVisibility.expired;
  } else if (isScheduledAdminDoc(input.collection, input.data, nowCairo)) {
    state = AdminEffectiveVisibility.scheduled;
  } else if (parentBlocker != null) {
    state = parentBlocker;
  } else {
    state = AdminEffectiveVisibility.live;
  }
  return AdminVisibilityResult(
    state: state,
    parentBlocker: parentBlocker,
    sectionKey: sectionKey,
    effectiveFeatures: effectiveFeatures,
  );
}
