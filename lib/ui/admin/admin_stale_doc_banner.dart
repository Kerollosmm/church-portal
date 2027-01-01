import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import 'admin_strings.dart';

/// Shared lock-aware stale-document banner rendered when a live-watched admin
/// document changes remotely while the local editor has unsaved edits or an
/// active save.
///
/// Disables the Reload action whenever [locked] is true (e.g. an in-flight
/// save, revert, or `AdminActionGuard` lock / confirmation dialog) or
/// [onReload] is null, without adding any `saveLayer` wrappers.
class AdminStaleDocBanner extends StatelessWidget {
  final bool locked;
  final VoidCallback? onReload;

  const AdminStaleDocBanner({
    super.key,
    required this.locked,
    required this.onReload,
  });

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return MaterialBanner(
      content: Text(context.tr('updatedElsewhere')),
      actions: [
        TextButton(
          onPressed: locked ? null : onReload,
          child: Text(context.tr('reload')),
        ),
      ],
    );
  }
}
