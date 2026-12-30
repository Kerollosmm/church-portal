import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'admin_strings.dart';

/// One invalid field entry shown in [AdminErrorSummaryBanner].
class AdminFormErrorItem {
  final String id;
  final String label;
  final GlobalKey targetKey;
  final FocusNode? focusNode;
  final VoidCallback? onReveal;

  const AdminFormErrorItem({
    required this.id,
    required this.label,
    required this.targetKey,
    this.focusNode,
    this.onReveal,
  });
}

/// Shared accessible error summary banner for admin forms.
///
/// Renders a localized pluralized heading and clickable jump-to-error rows
/// wrapped in `Semantics(liveRegion: true)`.
class AdminErrorSummaryBanner extends StatelessWidget {
  final List<AdminFormErrorItem> errors;
  final ValueChanged<AdminFormErrorItem> onSelect;
  final Key bannerKey;

  const AdminErrorSummaryBanner({
    super.key,
    required this.errors,
    required this.onSelect,
    this.bannerKey = const Key('editor-error-summary'),
  });

  String _heading(BuildContext context, int count) => switch (count) {
        1 => context.tr('errSummaryOne'),
        2 => context.tr('errSummaryTwo'),
        >= 3 && <= 10 => context.tr('errSummaryFew', {'n': '$count'}),
        _ => context.tr('errSummaryMany', {'n': '$count'}),
      };

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    if (errors.isEmpty) return const SizedBox.shrink();
    final pal = context.pal;
    return Semantics(
      liveRegion: true,
      child: Card(
        key: bannerKey,
        color: pal.alert.withValues(alpha: 0.08),
        margin: const EdgeInsets.only(bottom: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: pal.alert.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.error_outline, color: pal.alert, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _heading(context, errors.length),
                      style: TextStyle(color: pal.alert, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final item in errors)
                InkWell(
                  key: ValueKey('error-summary-${item.id}'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onSelect(item),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      child: Row(
                        children: [
                          Icon(Icons.arrow_forward_rounded, size: 16, color: pal.alert),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              item.label,
                              style: TextStyle(
                                color: pal.ink,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact accessible soft-rose badge shown on collapsed admin panels/cards
/// that contain validation errors.
class AdminPanelErrorBadge extends StatelessWidget {
  final String? label;

  const AdminPanelErrorBadge({super.key, this.label});

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final pal = context.pal;
    final text = label ?? context.tr('panelNeedsFix');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: pal.alertGround,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.alert.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          color: pal.alert,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Smoothly scrolls an admin form's [ScrollController] to the top so the
/// [AdminErrorSummaryBanner] is immediately visible after a failed Save tap.
void scrollAdminFormToTop(ScrollController controller) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (controller.hasClients) {
      controller.animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  });
}

/// Reveals any collapsed section containing [item], then scrolls the target
/// field into view and requests focus once layout settles.
void jumpToAdminFormError(
  AdminFormErrorItem item, {
  required bool Function() isMounted,
  VoidCallback? onAfterReveal,
}) {
  item.onReveal?.call();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isMounted()) return;
    onAfterReveal?.call();
    final ctx = item.targetKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 200),
        alignment: 0.25,
      );
    }
    final node = item.focusNode;
    if (node != null && node.canRequestFocus) {
      node.requestFocus();
    }
  });
}
