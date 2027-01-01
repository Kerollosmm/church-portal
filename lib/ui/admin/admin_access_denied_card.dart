import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../widgets/poster_system.dart';
import 'admin_access.dart';
import 'admin_validators.dart';

/// Denied-access card displayed by [AdminCheckGate] when the signed-in user is
/// unapproved (`none`), paused (`stopped`), or expired (`expired`).
///
/// Surfaces the signed-in account code wrapped in [ltrIsolate] with a one-tap
/// copy action whenever [uid] is non-empty, so servants can share their code
/// with the church owner without anyone opening an external admin console.
class AdminAccessDeniedCard extends StatelessWidget {
  final AdminAccess access;
  final String uid;
  final String email;
  final VoidCallback onSignOut;

  const AdminAccessDeniedCard({
    super.key,
    required this.access,
    required this.uid,
    required this.email,
    required this.onSignOut,
  });

  (IconData, String) _statusVisual(BuildContext context) => switch (access.status) {
        AdminAccountStatus.stopped => (Icons.pause_circle_outline, context.tr('adminStoppedAccount')),
        AdminAccountStatus.expired => (
            Icons.event_busy_outlined,
            access.expiresAt == null
                ? context.tr('adminExpiredAccount')
                : '${context.tr('adminExpiredAccount')} (${fmtDate(CairoTime.fromInstant(access.expiresAt!))})'
          ),
        _ => (Icons.lock_outline, context.tr('notAdmin')),
      };

  Future<void> _copyAccountCode(BuildContext context) => copyTextWithFeedback(
        context,
        text: uid,
        copiedMessage: context.tr('copiedAccountCode'),
        copyFailedMessage: '${context.tr('copyAccountCodeFailed')}\n${ltrIsolate(uid)}',
      );

  Widget _buildAccountCodeSection(BuildContext context) {
    final pal = context.pal;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 14),
        Container(
          key: const ValueKey('admin-gate-account-code-box'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: pal.surfaceAlt,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: pal.hairline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr('adminAccountId'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pal.muted),
              ),
              const SizedBox(height: 4),
              SelectableText(
                ltrIsolate(uid),
                key: const ValueKey('admin-gate-account-code'),
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w600, color: pal.ink),
              ),
            ],
          ),
        ),
        if (access.status == AdminAccountStatus.none) ...[
          const SizedBox(height: 10),
          Text(
            context.tr('notAdminCodeHint'),
            key: const ValueKey('admin-gate-not-admin-hint'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: pal.muted),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('admin-gate-copy-code'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          onPressed: () => _copyAccountCode(context),
          icon: const Icon(Icons.copy_outlined, size: 18),
          label: Text(context.tr('copyMyAccountCode'), textAlign: TextAlign.center),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final (icon, message) = _statusVisual(context);
    final hasUid = uid.trim().isNotEmpty;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: PosterSurfaceCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 48, color: context.pal.alert),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(email, textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
                if (hasUid) _buildAccountCodeSection(context),
                const SizedBox(height: 14),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: onSignOut,
                  child: Text(context.tr('signOut')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
