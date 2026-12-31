import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart';
import 'admin_schema.dart' show FieldDef;
import 'admin_strings.dart';
import 'admin_validators.dart' show fmtDateTime;
import 'save_diff.dart';

/// Shows a standard confirmation dialog that clearly names the target action or item.
///
/// If [destructive] is true, the confirm button uses the theme's alert palette.
Future<bool> confirmNamedAction(
  BuildContext context, {
  String? title,
  required String summary,
  required String actionLabel,
  bool destructive = false,
  Widget? details,
}) async {
  registerAdminStrings();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: title != null ? Text(title) : null,
      content: details == null
          ? Text(summary)
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440, maxHeight: 360),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(summary),
                    const SizedBox(height: 12),
                    details,
                  ],
                ),
              ),
            ),
      actions: [
        TextButton(
          key: const ValueKey('confirm-cancel'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(context.tr('cancel')),
        ),
        FilledButton(
          key: const ValueKey('confirm-ok'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: destructive ? ctx.pal.alert : null,
            foregroundColor: destructive ? ctx.pal.onAlert : null,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

Widget _diffRowWidget(BuildContext context, SaveDiffRow row, String changedLabel) {
  final oldText = row.oldValue ?? '';
  final newText = row.newValue ?? '';
  final semanticsLabel = row.changedOnly
      ? '${row.label}: $changedLabel'
      : '${row.label}: ${context.tr('confirmSaveFromTo', {'old': oldText, 'new': newText})}';
  final valueText = row.changedOnly
      ? changedLabel
      : '${firstStrongIsolate(oldText)} ${context.isAr ? '←' : '→'} ${firstStrongIsolate(newText)}';
  return Semantics(
    container: true,
    label: semanticsLabel,
    child: ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: context.pal.surfaceAlt,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: context.pal.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                row.label,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: context.pal.ink),
              ),
              const SizedBox(height: 2),
              Text(
                valueText,
                style: TextStyle(fontSize: 12.5, color: context.pal.muted),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Shows a confirmation dialog summarizing changed fields before saving
/// high-impact singleton settings documents (`features`, `today`, `church`),
/// or before reverting to a previous save snapshot (#160).
Future<bool> confirmSaveDiff(
  BuildContext context,
  SaveDiffSummary diff, {
  String? title,
  String? summary,
  String? actionLabel,
  String? metadataLine,
}) {
  registerAdminStrings();
  final changedLabel = context.tr('confirmSaveChanged');
  return confirmNamedAction(
    context,
    title: title ?? context.tr('confirmSaveTitle'),
    summary: summary ?? context.tr('confirmSaveSummary'),
    actionLabel: actionLabel ?? context.tr('saveChanges'),
    details: Column(
      key: const ValueKey('save-diff-list'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (metadataLine != null && metadataLine.isNotEmpty) ...[
          Text(
            metadataLine,
            key: const ValueKey('revert-meta-line'),
            style: TextStyle(fontSize: 12, color: context.pal.muted, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
        ],
        for (final row in diff.rows) _diffRowWidget(context, row, changedLabel),
        if (diff.overflowCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              context.tr('confirmSaveMore', {'n': '${diff.overflowCount}'}),
              key: const ValueKey('save-diff-more'),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.pal.primary),
            ),
          ),
      ],
    ),
  );
}

/// Metadata and dirty-state inputs for [confirmRevisionRevertDiff].
typedef RevisionRevertMeta = ({
  Iterable<String> affectedKeys,
  String savedBy,
  DateTime? savedAt,
  bool isDirty,
});

/// Shows a revision-revert confirmation dialog backed by [confirmSaveDiff].
///
/// Delegates to [buildFallbackRevertDiffRows] when [diff] is empty, formats
/// `revertSavedMeta`, and selects the dirty-aware revert confirmation summary.
Future<bool> confirmRevisionRevertDiff(
  BuildContext context,
  SaveDiffSummary diff,
  RevisionRevertMeta meta, {
  List<FieldDef> fields = const [],
  String? extraNote,
}) {
  registerAdminStrings();
  final effectiveDiff = diff.isEmpty
      ? buildFallbackRevertDiffRows(
          meta.affectedKeys,
          fields: fields,
          isAr: context.isAr,
          tr: context.tr,
        )
      : diff;
  final metaLine = (meta.savedBy.isNotEmpty || meta.savedAt != null)
      ? context.tr('revertSavedMeta', {
          'u': meta.savedBy.isNotEmpty ? meta.savedBy : '—',
          't': meta.savedAt != null ? ltrIsolate(fmtDateTime(meta.savedAt!)) : '—',
        })
      : null;
  final baseSummary = meta.isDirty ? context.tr('revertConfirmSummaryDiscardUnsaved') : context.tr('revertConfirmSummary');
  final summary = (extraNote != null && extraNote.isNotEmpty) ? '$baseSummary\n$extraNote' : baseSummary;
  return confirmSaveDiff(
    context,
    effectiveDiff,
    title: context.tr('revertConfirmTitle'),
    summary: summary,
    actionLabel: context.tr('revertLastSave'),
    metadataLine: metaLine,
  );
}
