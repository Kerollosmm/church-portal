import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/admin_visibility.dart';
import 'admin_strings.dart';

/// Maps an [AdminEffectiveVisibility] state to its badge localization key and
/// palette color token.
({String labelKey, Color color}) adminVisibilityBadgeSpec(
  OccasionColors pal,
  AdminEffectiveVisibility state,
) =>
    switch (state) {
      AdminEffectiveVisibility.live => (labelKey: 'visibleTag', color: pal.success),
      AdminEffectiveVisibility.scheduled => (labelKey: 'scheduledTag', color: pal.goldText),
      AdminEffectiveVisibility.expired => (labelKey: 'expiredTag', color: pal.muted),
      AdminEffectiveVisibility.hiddenByItem => (labelKey: 'hidden', color: pal.muted),
      AdminEffectiveVisibility.inactiveAlert => (labelKey: 'stoppedTag', color: pal.alert),
      AdminEffectiveVisibility.inactiveSeason => (labelKey: 'stoppedTag', color: pal.alert),
      AdminEffectiveVisibility.hiddenByParentCategory => (labelKey: 'hiddenByCategoryTag', color: pal.noticeInk),
      AdminEffectiveVisibility.hiddenBySection => (labelKey: 'hiddenBySectionTag', color: pal.alert),
      AdminEffectiveVisibility.hiddenBySeasonPreset => (labelKey: 'hiddenBySeasonTag', color: pal.noticeInk),
    };

/// Returns the contextual snackbar message key after toggling an item's own
/// `visible` flag to `true`, based on its effective visibility [state].
String adminToggleVisibleSnackKey(AdminEffectiveVisibility state) => switch (state) {
      AdminEffectiveVisibility.live => 'nowVisible',
      AdminEffectiveVisibility.hiddenBySeasonPreset => 'nowVisibleHiddenBySeason',
      AdminEffectiveVisibility.hiddenBySection => 'nowVisibleHiddenBySection',
      AdminEffectiveVisibility.hiddenByParentCategory => 'nowVisibleHiddenByCategory',
      AdminEffectiveVisibility.inactiveAlert => 'nowVisibleInactiveAlert',
      AdminEffectiveVisibility.inactiveSeason => 'nowVisibleInactiveSeason',
      AdminEffectiveVisibility.scheduled => 'nowVisibleScheduled',
      AdminEffectiveVisibility.expired => 'nowVisibleExpired',
      AdminEffectiveVisibility.hiddenByItem => 'nowHidden',
    };

/// Non-blocking warning banner shown in `DocEditor` whenever an item's parent
/// section, active staged season preset, or parent custom category hides it
/// from visitors.
class AdminParentVisibilityBanner extends StatelessWidget {
  final AdminEffectiveVisibility blocker;

  const AdminParentVisibilityBanner({
    super.key,
    required this.blocker,
  });

  String _messageKey() => switch (blocker) {
        AdminEffectiveVisibility.hiddenBySeasonPreset => 'editorParentHiddenBySeason',
        AdminEffectiveVisibility.hiddenByParentCategory => 'editorParentHiddenByCategory',
        _ => 'editorParentHiddenBySection',
      };

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final pal = context.pal;
    return Container(
      key: const ValueKey('doc-editor-parent-visibility-warning'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: pal.notice,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.noticeEdge),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.visibility_off_outlined, size: 18, color: pal.noticeInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr(_messageKey()),
              style: TextStyle(
                color: pal.noticeInk,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Informational indicator rendered beneath a section switch in `FeaturesEditor`
/// when an active staged season preset temporarily hides that section from
/// visitors without changing the stored baseline toggle.
class SectionSeasonOverrideNotice extends StatelessWidget {
  final String sectionKey;

  const SectionSeasonOverrideNotice({
    super.key,
    required this.sectionKey,
  });

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final pal = context.pal;
    return Container(
      key: ValueKey('section-preset-override-$sectionKey'),
      margin: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: pal.notice,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.noticeEdge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.event_note_outlined, size: 16, color: pal.noticeInk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.tr('sectionPausedBySeasonBadge'),
                  style: TextStyle(
                    color: pal.noticeInk,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            context.tr('sectionPausedBySeasonHint'),
            style: TextStyle(
              color: pal.noticeInk,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
