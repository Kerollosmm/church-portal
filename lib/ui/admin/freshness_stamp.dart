import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/admin_freshness.dart';
import 'admin_validators.dart';

/// Displays an item or section's "Last updated" stamp (`updatedAt` / `updatedBy`)
/// with a neutral «غير مؤرخ» label when `updatedAt == null` and a 30-day stale
/// nudge when `updatedAt` is older than [kAdminStaleAfterDays].
class AdminFreshnessStamp extends StatelessWidget {
  final DateTime? updatedAt;
  final String updatedBy;
  final DateTime? nowCairo;
  final bool sectionLevel;
  final double fontSize;
  final bool showStaleBadge;
  final int? maxLines;

  const AdminFreshnessStamp({
    super.key,
    required this.updatedAt,
    this.updatedBy = '',
    this.nowCairo,
    this.sectionLevel = false,
    this.fontSize = 11,
    this.showStaleBadge = true,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    final freshness = adminFreshnessOf(updatedAt, nowCairo: nowCairo);
    final label = _label(context, freshness);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        Text(
          label,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
          style: TextStyle(fontSize: fontSize, color: context.pal.muted),
        ),
        if (showStaleBadge && freshness == AdminFreshness.stale)
          Container(
            key: const ValueKey('stale-stamp-badge'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: context.pal.goldText.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              context.tr('staleStamp'),
              style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, color: context.pal.goldText),
            ),
          ),
      ],
    );
  }

  String _label(BuildContext context, AdminFreshness freshness) {
    if (freshness == AdminFreshness.undated || updatedAt == null) {
      return context.tr(sectionLevel ? 'sectionUndated' : 'undatedStamp');
    }
    final formatted = ltrIsolate(fmtDateTime(updatedAt!));
    if (sectionLevel) {
      return context.tr('sectionLastUpdated', {'t': formatted});
    }
    final actor = updatedBy.isEmpty ? '—' : updatedBy;
    return context.tr('updatedBy', {'t': formatted, 'u': actor});
  }
}

/// Copies [text] to the clipboard with consistent SnackBar feedback.
Future<bool> copyAdminWhatsApp(BuildContext context, {required String text}) =>
    copyTextWithFeedback(
      context,
      text: text,
      copiedMessage: context.tr('copiedWhatsApp'),
      copyFailedMessage: '${context.tr('copyWhatsAppFailed')}\n$text',
    );

/// Action button for sharing an item or announcement on WhatsApp (`?src=wa`).
class CopyWhatsAppButton extends StatelessWidget {
  final VoidCallback? onPressed;

  const CopyWhatsAppButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        icon: const Icon(Icons.share_outlined, size: 18),
        label: Text(context.tr('copyWhatsApp')),
      );
}
