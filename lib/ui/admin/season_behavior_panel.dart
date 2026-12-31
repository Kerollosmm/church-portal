import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../data/firestore_timeout.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/revisions.dart' show revisionDeleteField;
import '../../domain/season_preset.dart';
import '../../domain/season_schedule.dart';
import '../widgets/deferred_date_localizations.dart';
import 'admin_schema.dart';
import 'admin_strings.dart';
import 'collection_list.dart';
import 'schedule_date_preview.dart';
import 'state_switch.dart';
import 'unsaved_guard.dart';

/// Configuration passed into [SeasonBehaviorPanel].
class SeasonBehaviorConfig {
  final String seasonKey;
  final String? seasonId;
  final bool active;
  final Set<String> options;
  final FeatureSettings features;
  final DateTime now;
  final int linkedServiceCount;
  final bool busy;
  final bool otherPresetOrphaned;
  final bool otherPresetOwnerError;
  final String? liveUrlError;
  final TextEditingController pdfUrlController;
  final TextEditingController liveUrlController;

  const SeasonBehaviorConfig({
    required this.seasonKey,
    required this.seasonId,
    required this.options,
    required this.features,
    required this.now,
    required this.linkedServiceCount,
    required this.pdfUrlController,
    required this.liveUrlController,
    this.active = true,
    this.busy = false,
    this.otherPresetOrphaned = false,
    this.otherPresetOwnerError = false,
    this.liveUrlError,
  });
}

/// Inline **Behavior & Appearance** section inside the unified Season Workspace.
class SeasonBehaviorPanel extends StatelessWidget {
  final SeasonBehaviorConfig config;
  final void Function(String option, bool value) onToggle;
  final VoidCallback? onRestorePreset;
  final VoidCallback? onClearOrphanedPreset;
  final VoidCallback? onRetryOtherPresetOwner;
  final VoidCallback? onManageSchedule;
  final VoidCallback? onPreviewVisitor;

  const SeasonBehaviorPanel({
    super.key,
    required this.config,
    required this.onToggle,
    this.onRestorePreset,
    this.onClearOrphanedPreset,
    this.onRetryOtherPresetOwner,
    this.onManageSchedule,
    this.onPreviewVisitor,
  });

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final occ = config.features.occasions;
    final themeKey = occ.themeForSeason(config.seasonKey);
    final preset = config.features.seasonPreset;
    final ownPreset = preset != null && config.seasonId != null && preset.seasonId == config.seasonId ? preset : null;
    final otherActive = preset != null && preset.seasonId != config.seasonId && !preset.expiredAt(config.now);

    final siteWideEnabled = !config.busy && config.active;

    return Card(
      key: const Key('season-behavior-panel'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, ownPreset),
            const SizedBox(height: 6),
            Text(context.tr('wsBehaviorWindowNote'), style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.45)),
            if (!config.active) _draftOnlyNotice(context),
            if (otherActive && config.otherPresetOrphaned)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OrphanedSeasonPresetBanner(
                  busy: config.busy,
                  onClear: onClearOrphanedPreset,
                ),
              )
            else if ((config.active || config.otherPresetOwnerError) && otherActive)
              _otherPresetWarning(context),
            const SizedBox(height: 8),
            _toggle(context, const ValueKey('field-replacesRegular'), PresetOption.replaceRegular, 'wsToggleReplace', 'presetHint_replaceRegular', enabled: !config.busy),
            _toggle(context, const ValueKey('ws-opt-hideMeetings'), PresetOption.hideMeetings, 'wsToggleHideMeetings', 'presetHint_hideMeetings', enabled: siteWideEnabled),
            _toggle(context, const ValueKey('ws-opt-weddingOff'), PresetOption.weddingOff, 'wsToggleHideWedding', 'presetHint_weddingOff', enabled: siteWideEnabled),
            _toggle(context, const ValueKey('ws-opt-heroMotionOff'), PresetOption.heroMotionOff, 'wsToggleCalmHero', 'presetHint_heroMotionOff', enabled: siteWideEnabled),
            _themeSection(context, themeKey, occ, enabled: siteWideEnabled),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('ws-pdf-url'),
              controller: config.pdfUrlController,
              enabled: !config.busy,
              keyboardType: TextInputType.url,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: context.tr('wsPdfUrlLabel'), prefixIcon: const Icon(Icons.picture_as_pdf_outlined)),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('ws-live-url'),
              controller: config.liveUrlController,
              enabled: siteWideEnabled,
              keyboardType: TextInputType.url,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: context.tr('wsLiveUrlLabel'), prefixIcon: const Icon(Icons.live_tv_rounded), errorText: config.liveUrlError),
            ),
            const SizedBox(height: 12),
            _workspaceActions(context, ownPreset),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, SeasonPreset? ownPreset) => Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.tune_rounded, size: 20, color: context.pal.primary),
          Text(context.tr('wsBehaviorTitle'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.pal.ink)),
          if (ownPreset != null) _presetPhaseChip(context, ownPreset),
        ],
      );

  Widget _presetPhaseChip(BuildContext context, SeasonPreset p) {
    final (labelKey, color) = switch (p.phaseAt(config.now)) {
      SeasonPresetPhase.beforeStart => ('presetStagedTag', context.pal.goldText),
      SeasonPresetPhase.running => ('presetActiveTag', context.pal.success),
      SeasonPresetPhase.expired => ('presetExpiredTag', context.pal.muted),
    };
    return Container(
      key: const Key('ws-preset-status-chip'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withValues(alpha: 0.45))),
      child: Text(context.tr(labelKey), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    );
  }

  Widget _draftOnlyNotice(BuildContext context) {
    final pal = context.pal;
    return Container(
      key: const Key('ws-draft-only-notice'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: pal.notice,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.noticeEdge),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: pal.noticeInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('wsDraftOnlyNotice'),
              style: TextStyle(fontSize: 12.5, color: pal.noticeInk, fontWeight: FontWeight.w600, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _otherPresetWarning(BuildContext context) {
    final alert = context.pal.alert;
    final showRetry = config.otherPresetOwnerError && onRetryOtherPresetOwner != null;
    return Container(
      key: const Key('ws-other-preset-warn'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: alert.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: alert)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.tr('wsOtherPresetWarn'), style: TextStyle(fontSize: 12.5, color: alert, fontWeight: FontWeight.w600, height: 1.4)),
          if (showRetry) ...[
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('retry-other-preset-owner'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: config.busy ? null : onRetryOtherPresetOwner,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(context.tr('retry')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _toggle(BuildContext context, Key key, String option, String titleKey, String hintKey, {required bool enabled}) => AdminStateSwitch(
        key: key,
        contentPadding: EdgeInsets.zero,
        value: config.options.contains(option),
        onLabel: context.tr('switch_enabled'),
        offLabel: context.tr('switch_disabled'),
        title: Text(context.tr(titleKey), style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(context.tr(hintKey), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
        onChanged: enabled ? (v) => onToggle(option, v) : null,
      );

  Widget _themeSection(BuildContext context, String? themeKey, OccasionConfig occ, {required bool enabled}) {
    if (themeKey == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(context.tr('wsNoTheme'), key: const Key('ws-no-theme-note'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
      );
    }
    final labels = ThemePresets.labels[themeKey];
    final themeName = labels == null ? themeKey : context.pick(labels[0], labels[1]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminStateSwitch(
          key: const ValueKey('ws-opt-theme'),
          contentPadding: EdgeInsets.zero,
          value: config.options.contains(PresetOption.theme),
          onLabel: context.tr('switch_enabled'),
          offLabel: context.tr('switch_disabled'),
          title: Text('${context.tr('wsToggleTheme')} — $themeName', style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(context.tr(occ.followSeason ? 'presetHint_themeFollowing' : 'presetHint_theme'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
          onChanged: enabled ? (v) => onToggle(PresetOption.theme, v) : null,
        ),
        SeasonThemeSwatchPreview(themeKey: themeKey, occasions: occ),
      ],
    );
  }

  Widget _workspaceActions(BuildContext context, SeasonPreset? ownPreset) => Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (onManageSchedule != null)
            OutlinedButton.icon(
              key: const Key('ws-manage-schedule'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.event_note_rounded, size: 18),
              label: Text(config.linkedServiceCount > 0 ? context.tr('wsScheduleEntry', {'n': '${config.linkedServiceCount}'}) : context.tr('wsManageSchedule')),
              onPressed: config.busy ? null : onManageSchedule,
            ),
          if (onPreviewVisitor != null)
            OutlinedButton.icon(
              key: const Key('ws-visitor-preview'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: Text(context.tr('wsPreviewVisitor')),
              onPressed: config.busy ? null : onPreviewVisitor,
            ),
          if (ownPreset != null && onRestorePreset != null)
            TextButton.icon(
              key: const Key('ws-restore-preset'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: Text(context.tr(ownPreset.isStaged ? 'wsClearStagedPreset' : 'presetRestore')),
              onPressed: config.busy ? null : onRestorePreset,
            ),
        ],
      );
}

/// Inline visual color swatch preview showing a season theme's `background`,
/// `surface`, `primary`, and `accent` (`script`) colors.
class SeasonThemeSwatchPreview extends StatelessWidget {
  final String themeKey;
  final OccasionConfig occasions;
  const SeasonThemeSwatchPreview({super.key, required this.themeKey, required this.occasions});

  @override
  Widget build(BuildContext context) {
    final base = ThemePresets.palettes[themeKey];
    if (base == null) return const SizedBox.shrink();
    final p = ThemePalette.withOverrides(base, occasions.custom[themeKey] ?? const {});
    final swatches = [
      ('background', context.tr('wsSwatchBg'), p.background),
      ('surface', context.tr('wsSwatchSurface'), p.surface),
      ('primary', context.tr('wsSwatchPrimary'), p.primary),
      ('accent', context.tr('wsSwatchAccent'), p.script),
    ];
    return Padding(
      key: ValueKey('ws-theme-swatch-$themeKey'),
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final (role, label, argb) in swatches)
            Container(
              key: ValueKey('ws-swatch-$role'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: context.pal.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.pal.controlBorder.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: ValueKey('ws-swatch-color-$role'),
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(color: Color(argb), shape: BoxShape.circle, border: Border.all(color: context.pal.controlBorder)),
                  ),
                  const SizedBox(width: 6),
                  Text(label, style: TextStyle(fontSize: 12, color: context.pal.ink)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String? _otherPresetSeasonId(SeasonPreset? existing, String seasonId) =>
    existing != null && existing.seasonId != seasonId ? existing.seasonId : null;

/// Result returned by [commitSeasonWorkspaceSave].
typedef SeasonWorkspaceSaveResult = ({
  bool blockedByOtherPreset,
  DateTime? updatedAt,
  bool mismatched,
});

/// Thrown when `liturgies/*` chunk writes fail after the season/settings
/// transaction committed. [recoveredUpdatedAt] is non-null only when the
/// compensating rollback restored `seasons/{id}` and readback confirmed it.
class SeasonWorkspaceRollbackException implements Exception {
  final Object cause;
  final DateTime? recoveredUpdatedAt;
  const SeasonWorkspaceRollbackException(this.cause, {this.recoveredUpdatedAt});

  @override
  String toString() => '$cause';
}

bool _shouldFoldSeasonLiturgies({
  required Map<(String, String), Map<String, dynamic>> liturgyUpdates,
  required List<(String, String)> liturgyDeletes,
  required bool hasExpiredOther,
}) =>
    liturgyDeletes.isEmpty &&
    liturgyUpdates.isNotEmpty &&
    liturgyUpdates.length + (hasExpiredOther ? 3 : 2) <= AdminRepository.maxBatchOps;

Map<String, dynamic>? _restoredFieldsFor(
  Map<String, dynamic>? pre,
  Map<String, dynamic> written,
) {
  if (pre == null) return null;
  final fields = <String, dynamic>{
    for (final k in written.keys)
      if (k != 'updatedAt' && k != 'updatedBy')
        k: pre.containsKey(k) ? pre[k] : revisionDeleteField,
  };
  return fields.isEmpty ? null : fields;
}

Future<Map<String, FreshCommitStamp>> _readCommittedStamps(
  AdminBackend repo,
  Map<String, Map<String, dynamic>> writtenDocs,
  Map<String, Map<String, dynamic>?> preSave,
) async {
  final entries = await Future.wait([
    for (final e in writtenDocs.entries)
      readFreshUpdatedAt(
        repo,
        e.key,
        previousUpdatedAt: preSave[e.key]?['updatedAt'] is DateTime
            ? preSave[e.key]!['updatedAt'] as DateTime
            : null,
        expectedFields: e.value,
        expectedUpdatedBy: repo.actor,
      ).then((stamp) => MapEntry(e.key, stamp)),
  ]);
  return Map<String, FreshCommitStamp>.fromEntries(entries);
}

Future<({DateTime? recoveredUpdatedAt, bool seasonRestored})> _rollbackSeasonWorkspaceWrite(
  AdminBackend repo, {
  required String seasonPath,
  required bool seasonExistedBefore,
  required Map<String, Map<String, dynamic>> writtenDocs,
  required Map<String, Map<String, dynamic>?> preSave,
  required Map<String, FreshCommitStamp> committedStamps,
  required DateTime rollbackAt,
}) async {
  final skippedPaths = <String>[];
  Map<String, dynamic>? restoredSeasonFields;
  var seasonRestored = false;
  try {
    final paths = writtenDocs.keys.toList();
    await repo.saveDocsFresh(paths, (current) {
      skippedPaths.clear();
      restoredSeasonFields = null;
      seasonRestored = false;
      final restore = <String, Map<String, dynamic>>{};
      for (final entry in writtenDocs.entries) {
        final path = entry.key;
        final stamp = committedStamps[path];
        final expectedStamp = (stamp == null || stamp.mismatched) ? null : stamp.updatedAt;
        if (expectedStamp == null ||
            isStaleDoc(current[path], expectedExists: true, expectedUpdatedAt: expectedStamp) ||
            !docMatchesWrittenFields(current[path], entry.value, expectedUpdatedBy: repo.actor)) {
          skippedPaths.add(path);
          continue;
        }
        if (path == seasonPath && !seasonExistedBefore) {
          restore[path] = {'active': false, 'deletedAt': rollbackAt};
          seasonRestored = true;
          continue;
        }
        final fields = _restoredFieldsFor(preSave[path], entry.value);
        if (fields == null) {
          skippedPaths.add(path);
          continue;
        }
        restore[path] = fields;
        if (path == seasonPath) {
          restoredSeasonFields = fields;
          seasonRestored = true;
        }
      }
      return restore;
    });
    if (skippedPaths.isNotEmpty) {
      ErrorReporting.capture(
        StateError('Incomplete season rollback; skipped: ${skippedPaths.join(', ')}'),
        StackTrace.current,
        section: 'admin.seasons',
      );
    }
    if (seasonExistedBefore && restoredSeasonFields != null) {
      final recovered = await readFreshUpdatedAt(
        repo,
        seasonPath,
        previousUpdatedAt: committedStamps[seasonPath]?.updatedAt,
        expectedFields: restoredSeasonFields,
        expectedUpdatedBy: repo.actor,
      );
      return (recoveredUpdatedAt: recovered.mismatched ? null : recovered.updatedAt, seasonRestored: seasonRestored);
    }
    return (recoveredUpdatedAt: null, seasonRestored: seasonRestored);
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'admin.seasons');
    return (recoveredUpdatedAt: null, seasonRestored: false);
  }
}

Future<void> _captureCommittedLiturgyStamps(
  AdminBackend repo, {
  required Map<(String, String), Map<String, dynamic>> chunkUpdates,
  required Map<(String, String), Map<String, dynamic>> liturgyRollbackUpdates,
  required Map<String, FreshCommitStamp> outStamps,
}) async {
  final paths = <String>[
    for (final key in chunkUpdates.keys)
      if (liturgyRollbackUpdates.containsKey(key)) '${key.$1}/${key.$2}',
  ];
  if (paths.isEmpty) return;
  final docsByPath = await repo.getDocsFresh(paths);
  for (final e in chunkUpdates.entries) {
    if (!liturgyRollbackUpdates.containsKey(e.key)) continue;
    final path = '${e.key.$1}/${e.key.$2}';
    final doc = docsByPath[path];
    final next = doc?.updatedAt;
    if (next == null) {
      outStamps[path] = (updatedAt: null, mismatched: doc != null);
      continue;
    }
    final matches = docMatchesWrittenFields(doc?.data, e.value, expectedUpdatedBy: repo.actor);
    outStamps[path] = matches
        ? (updatedAt: next, mismatched: false)
        : (updatedAt: null, mismatched: true);
  }
}

Future<void> _revertCommittedLiturgyChunks(
  AdminBackend repo, {
  required Object error,
  required Map<(String, String), Map<String, dynamic>> liturgyUpdates,
  required Map<(String, String), Map<String, dynamic>> liturgyRollbackUpdates,
  required Map<String, FreshCommitStamp> committedStamps,
}) async {
  if (error is! PartialBatchException || error.committed <= 0 || liturgyRollbackUpdates.isEmpty) return;
  final committedCount = error.committed.clamp(0, liturgyUpdates.length);
  final targets = <(String, String)>[
    for (final key in liturgyUpdates.keys.take(committedCount))
      if (liturgyRollbackUpdates.containsKey(key)) key,
  ];
  if (targets.isEmpty) return;
  const txChunkSize = 200;
  final skippedPaths = <String>[];
  try {
    for (var start = 0; start < targets.length; start += txChunkSize) {
      final end = (start + txChunkSize < targets.length) ? start + txChunkSize : targets.length;
      final slice = targets.sublist(start, end);
      final paths = [for (final k in slice) '${k.$1}/${k.$2}'];
      final chunkSkipped = <String>[];
      await repo.saveDocsFresh(paths, (current) {
        chunkSkipped.clear();
        final restore = <String, Map<String, dynamic>>{};
        for (final key in slice) {
          final path = '${key.$1}/${key.$2}';
          final stamp = committedStamps[path];
          final expectedStamp = (stamp == null || stamp.mismatched) ? null : stamp.updatedAt;
          if (expectedStamp == null ||
              isStaleDoc(current[path], expectedExists: true, expectedUpdatedAt: expectedStamp) ||
              !docMatchesWrittenFields(current[path], liturgyUpdates[key]!, expectedUpdatedBy: repo.actor)) {
            chunkSkipped.add(path);
            continue;
          }
          restore[path] = liturgyRollbackUpdates[key]!;
        }
        return restore;
      });
      skippedPaths.addAll(chunkSkipped);
    }
  } catch (rbErr, rbSt) {
    ErrorReporting.capture(rbErr, rbSt, section: 'admin.seasons');
  }
  if (skippedPaths.isNotEmpty) {
    ErrorReporting.capture(
      StateError('Incomplete season liturgy rollback; skipped: ${skippedPaths.join(', ')}'),
      StackTrace.current,
      section: 'admin.seasons',
    );
  }
}

class _UnreadRestoreRetry implements Exception {
  final String seasonId;
  const _UnreadRestoreRetry(this.seasonId);
}

typedef _WorkspaceTxInput = ({
  Season season,
  PresetRequest request,
  Map<String, dynamic> seasonPayload,
  DateTime now,
  DateTime? liveEnd,
  bool expectedExists,
  DateTime? expectedUpdatedAt,
  Map<(String, String), Map<String, dynamic>> liturgyUpdates,
  List<(String, String)> liturgyDeletes,
  String? otherSeasonId,
});

typedef _WorkspaceTxOutput = ({
  bool blocked,
  bool foldLiturgies,
  Map<String, Map<String, dynamic>?> preSave,
  Map<String, Map<String, dynamic>> writtenDocs,
});

bool _isOtherPresetOrphaned(
  SeasonPreset? other,
  String seasonId,
  Map<String, Map<String, dynamic>?> cur,
) {
  if (other == null || other.seasonId == seasonId) return false;
  final path = 'seasons/${other.seasonId}';
  return cur.containsKey(path) && (cur[path] == null || isSoftDeleted(cur[path]));
}

/// Removes planned restores for other seasons that were read as missing or
/// soft-deleted, and throws [_UnreadRestoreRetry] if a planned restore targets
/// a season path not read in [cur] (e.g. after a concurrent preset change).
void _filterRestoredSeasonDocs(
  Map<String, Map<String, dynamic>> docs,
  Map<String, Map<String, dynamic>?> cur,
  String seasonPath,
) {
  final toRemove = <String>[];
  for (final path in docs.keys) {
    if (path == seasonPath || !path.startsWith('seasons/')) continue;
    if (!cur.containsKey(path)) {
      throw _UnreadRestoreRetry(path.substring('seasons/'.length));
    }
    if (cur[path] == null || isSoftDeleted(cur[path])) {
      toRemove.add(path);
    }
  }
  for (final path in toRemove) {
    docs.remove(path);
  }
}

Future<_WorkspaceTxOutput> _commitWorkspaceTx(AdminBackend repo, _WorkspaceTxInput input) async {
  final seasonPath = 'seasons/${input.season.id}';
  var otherSeasonId = input.otherSeasonId;
  const maxAttempts = 3;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    final foldLiturgies = _shouldFoldSeasonLiturgies(
      liturgyUpdates: input.liturgyUpdates,
      liturgyDeletes: input.liturgyDeletes,
      hasExpiredOther: otherSeasonId != null,
    );
    var blocked = false;
    final preSave = <String, Map<String, dynamic>?>{};
    final writtenDocs = <String, Map<String, dynamic>>{};
    try {
      await repo.saveDocsFresh(
        ['settings/features', seasonPath, if (otherSeasonId != null) 'seasons/$otherSeasonId'],
        (cur) {
          if (isSoftDeleted(cur[seasonPath])) throw const PresetConflict();
          if (isStaleDoc(cur[seasonPath], expectedExists: input.expectedExists, expectedUpdatedAt: input.expectedUpdatedAt)) {
            throw StaleDocumentException(seasonPath);
          }
          final f = FeatureSettings.fromMap(cur['settings/features']);
          final other = f.seasonPreset;
          final plan = planWorkspaceSave(
            input.season,
            input.request,
            WorkspaceSaveContext(
              seasonPayload: input.seasonPayload,
              now: input.now,
              existingPreset: other,
              existingPresetOrphaned: _isOtherPresetOrphaned(other, input.season.id, cur),
              seasonTheme: f.occasions.themeForSeason(input.season.key),
              liveEnd: input.liveEnd,
              sections: {for (final k in Sections.all) k: f.enabled(k)},
            ),
          );
          blocked = plan.blockedByOtherPreset;
          final docs = Map<String, Map<String, dynamic>>.of(plan.docs);
          _filterRestoredSeasonDocs(docs, cur, seasonPath);
          preSave
            ..clear()
            ..addAll({for (final e in cur.entries) e.key: e.value == null ? null : Map<String, dynamic>.of(e.value!)});
          writtenDocs
            ..clear()
            ..addAll({for (final e in docs.entries) e.key: Map<String, dynamic>.of(e.value)});
          if (foldLiturgies) {
            for (final e in input.liturgyUpdates.entries) {
              docs['${e.key.$1}/${e.key.$2}'] = e.value;
            }
          }
          return docs;
        },
      );
      return (blocked: blocked, foldLiturgies: foldLiturgies, preSave: preSave, writtenDocs: writtenDocs);
    } on _UnreadRestoreRetry catch (retry) {
      if (attempt == maxAttempts - 1) throw const PresetConflict();
      otherSeasonId = retry.seasonId;
    }
  }
  throw const PresetConflict();
}

/// Commits `seasons/{id}`, staged `settings/features.seasonPreset`, and any
/// linked `liturgies/*` writes atomically when total ops fit in
/// [AdminRepository.maxBatchOps], or chunks `liturgies/*` with a per-document
/// freshness-guarded compensating rollback on failure (committed liturgy
/// chunks are also reverted transactionally via [liturgyRollbackUpdates] when
/// `seasons/{id}` is restored; unedited new seasons are soft-deleted atomically
/// inside the rollback transaction). Rejects stale concurrent edits on
/// `seasons/{id}` with [StaleDocumentException].
Future<SeasonWorkspaceSaveResult> commitSeasonWorkspaceSave(
  AdminBackend repo,
  Season season,
  PresetRequest request, {
  required Map<String, dynamic> seasonPayload,
  required DateTime now,
  DateTime? liveEnd,
  bool expectedExists = false,
  DateTime? expectedUpdatedAt,
  Map<(String, String), Map<String, dynamic>> liturgyUpdates = const {},
  List<(String, String)> liturgyDeletes = const [],
  Map<(String, String), Map<String, dynamic>> liturgyRollbackUpdates = const {},
  Duration? featuresReadTimeout,
}) async {
  final seasonPath = 'seasons/${season.id}';
  final hasLiturgies = liturgyUpdates.isNotEmpty || liturgyDeletes.isNotEmpty;
  final readTimeout = featuresReadTimeout ??
      (repo is AdminRepository ? repo.readTimeout : defaultFirestoreOperationTimeout);
  final currentFeatures = (await withFirestoreReadTimeout(
    repo.watchDoc('settings/features').first,
    timeout: readTimeout,
  ))
      ?.data;
  final existing = SeasonPreset.fromMap(currentFeatures?['seasonPreset']);
  final ownsPreset = existing?.seasonId == season.id;
  final isUnownedDraft = !season.active && !ownsPreset;
  if (isUnownedDraft && seasonPayload.isEmpty && !hasLiturgies) {
    return (blockedByOtherPreset: false, updatedAt: expectedUpdatedAt, mismatched: false);
  }
  final otherSeasonId = season.active ? _otherPresetSeasonId(existing, season.id) : null;
  final tx = await _commitWorkspaceTx(
    repo,
    (
      season: season,
      request: request,
      seasonPayload: seasonPayload,
      now: now,
      liveEnd: liveEnd,
      expectedExists: expectedExists,
      expectedUpdatedAt: expectedUpdatedAt,
      liturgyUpdates: liturgyUpdates,
      liturgyDeletes: liturgyDeletes,
      otherSeasonId: otherSeasonId,
    ),
  );
  final (:blocked, :foldLiturgies, :preSave, :writtenDocs) = tx;
  if (!foldLiturgies && hasLiturgies) {
    final stamps = await _readCommittedStamps(repo, writtenDocs, preSave);
    if (stamps[seasonPath]?.mismatched == true) {
      throw StaleDocumentException(seasonPath);
    }
    final committedLiturgyStamps = <String, FreshCommitStamp>{};
    try {
      await batchWriteChunked(
        repo,
        updates: liturgyUpdates,
        deletes: liturgyDeletes,
        onChunkCommitted: liturgyRollbackUpdates.isEmpty
            ? null
            : (chunkUpdates, _) => _captureCommittedLiturgyStamps(
                  repo,
                  chunkUpdates: chunkUpdates,
                  liturgyRollbackUpdates: liturgyRollbackUpdates,
                  outStamps: committedLiturgyStamps,
                ),
      );
    } catch (err) {
      final rollback = writtenDocs.isEmpty
          ? (recoveredUpdatedAt: null, seasonRestored: false)
          : await _rollbackSeasonWorkspaceWrite(
              repo,
              seasonPath: seasonPath,
              seasonExistedBefore: expectedExists,
              writtenDocs: writtenDocs,
              preSave: preSave,
              committedStamps: stamps,
              rollbackAt: now.toUtc(),
            );
      if (rollback.seasonRestored) {
        await _revertCommittedLiturgyChunks(
          repo,
          error: err,
          liturgyUpdates: liturgyUpdates,
          liturgyRollbackUpdates: liturgyRollbackUpdates,
          committedStamps: committedLiturgyStamps,
        );
      }
      throw SeasonWorkspaceRollbackException(err, recoveredUpdatedAt: rollback.recoveredUpdatedAt);
    }
    final seasonStamp = stamps[seasonPath];
    return (
      blockedByOtherPreset: blocked,
      updatedAt: writtenDocs.containsKey(seasonPath) ? seasonStamp?.updatedAt : expectedUpdatedAt,
      mismatched: seasonStamp?.mismatched ?? false,
    );
  }
  final seasonStamp = writtenDocs.containsKey(seasonPath)
      ? await readFreshUpdatedAt(
          repo,
          seasonPath,
          previousUpdatedAt: expectedUpdatedAt,
          expectedFields: writtenDocs[seasonPath],
          expectedUpdatedBy: repo.actor,
        )
      : (updatedAt: expectedUpdatedAt, mismatched: false);
  return (
    blockedByOtherPreset: blocked,
    updatedAt: seasonStamp.updatedAt,
    mismatched: seasonStamp.mismatched,
  );
}

/// Atomically clears `settings/features.seasonPreset` (and restores any
/// legacy live switches) when [orphanedSeasonId] still owns the preset and
/// `seasons/$orphanedSeasonId` is missing or soft-deleted. Never writes to
/// `seasons/$orphanedSeasonId`. Returns `true` when cleared.
Future<bool> clearOrphanedSeasonPreset(AdminBackend repo, String orphanedSeasonId) async {
  var cleared = false;
  final ownerPath = 'seasons/$orphanedSeasonId';
  await repo.saveDocsFresh(['settings/features', ownerPath], (cur) {
    final f = FeatureSettings.fromMap(cur['settings/features']);
    final p = f.seasonPreset;
    final ownerDoc = cur[ownerPath];
    if (p == null || p.seasonId != orphanedSeasonId || (ownerDoc != null && !isSoftDeleted(ownerDoc))) {
      cleared = false;
      return const {};
    }
    final plan = planRestore(
      p,
      sections: {for (final k in Sections.all) k: f.enabled(k)},
      sectionKeys: Sections.all,
    );
    cleared = true;
    return {'settings/features': plan.features};
  });
  return cleared;
}

/// Atomic `settings/features` patch and 10-second Undo rollback payload when
/// soft-deleting one or more seasons.
typedef SeasonPresetDeletePatch = ({
  Map<String, dynamic> restoreFeatures,
  Map<String, dynamic> rollbackFeatures,
  String ownerSeasonId,
});

/// Builds a [SeasonPresetDeletePatch] for [targetSeasonIds], or returns null
/// when none of [targetSeasonIds] owns the current `seasonPreset`.
SeasonPresetDeletePatch? buildSeasonPresetDeletePatch(
  Map<String, dynamic>? rawFeatures,
  Set<String> targetSeasonIds,
) {
  final f = FeatureSettings.fromMap(rawFeatures);
  final p = f.seasonPreset;
  if (p == null || !targetSeasonIds.contains(p.seasonId)) return null;
  final sections = {for (final k in Sections.all) k: f.enabled(k)};
  final restore = planRestore(p, sections: sections, sectionKeys: Sections.all).features;
  final rollback = <String, dynamic>{};
  for (final k in restore.keys) {
    rollback[k] = _preDeleteFeatureValue(rawFeatures, f, p, k);
  }
  return (restoreFeatures: restore, rollbackFeatures: rollback, ownerSeasonId: p.seasonId);
}

/// Atomically soft-deletes [seasonIds] and clears `settings/features.seasonPreset`
/// (plus legacy switches) in one `saveDocsFresh` transaction ONLY when
/// `settings/features.seasonPreset` still names one of [seasonIds]. Returns the
/// applied [SeasonPresetDeletePatch], or null if no preset was cleared.
Future<SeasonPresetDeletePatch?> commitSeasonSoftDeleteAtomic(
  AdminBackend repo,
  List<String> seasonIds,
  DateTime deleteNow,
) async {
  SeasonPresetDeletePatch? applied;
  final targetSet = seasonIds.toSet();
  final paths = ['settings/features', for (final id in seasonIds) 'seasons/$id'];
  await repo.saveDocsFresh(paths, (cur) {
    applied = null;
    final writes = <String, Map<String, dynamic>>{};
    for (final id in seasonIds) {
      if (cur['seasons/$id'] != null) writes['seasons/$id'] = {'deletedAt': deleteNow};
    }
    final patch = buildSeasonPresetDeletePatch(cur['settings/features'], targetSet);
    if (patch != null) {
      applied = patch;
      writes['settings/features'] = patch.restoreFeatures;
    }
    return writes;
  });
  return applied;
}

/// Atomically restores soft-deleted `seasons/$seasonId` and writes back
/// [patch.rollbackFeatures] to `settings/features` ONLY IF `settings/features`
/// still matches [patch.restoreFeatures] for every restored key (so a newer
/// preset or newer feature edits applied during the 10-second Undo window are
/// never overwritten).
Future<void> undoSeasonPresetDeleteAtomic(
  AdminBackend repo,
  String seasonId,
  SeasonPresetDeletePatch patch,
) =>
    repo.saveDocsFresh(['settings/features', 'seasons/$seasonId'], (cur) {
      if (cur['seasons/$seasonId'] == null) return const {};
      final writes = <String, Map<String, dynamic>>{
        'seasons/$seasonId': {'deletedAt': null},
      };
      if (_featureValuesMatchExpected(cur['settings/features'], patch.restoreFeatures)) {
        writes['settings/features'] = patch.rollbackFeatures;
      }
      return writes;
    });

bool _featureValuesMatchExpected(Map<String, dynamic>? current, Map<String, dynamic> expected) {
  if (current == null) return false;
  for (final e in expected.entries) {
    if (!_sameFeatureValue(current[e.key], e.value)) return false;
  }
  return true;
}

bool _sameFeatureValue(Object? a, Object? b) {
  if (a is DateTime && b is DateTime) return a.isAtSameMomentAs(b);
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_sameFeatureValue(a[k], b[k])) return false;
    }
    return true;
  }
  return a == b;
}

dynamic _preDeleteFeatureValue(
  Map<String, dynamic>? raw,
  FeatureSettings f,
  SeasonPreset p,
  String key,
) {
  if (key == 'seasonPreset') return p.toMap();
  if (raw != null && raw.containsKey(key)) {
    final v = raw[key];
    return v is Map ? Map<String, dynamic>.from(v) : v;
  }
  return switch (key) {
    'sections' => {for (final k in Sections.all) k: f.enabled(k)},
    'heroMotion' => f.heroMotion,
    'weddingBookingOff' => f.weddingBookingOff,
    'liveUrl' => f.today.liveUrl,
    'liveEndsAt' => f.today.liveEndsAt,
    'theme' => f.theme,
    _ => null,
  };
}

/// Returns [preset] when it points to a season not present in [visibleSeasons]
/// (and not currently pending-delete or restoring), or null otherwise.
SeasonPreset? orphanedSeasonPresetFor(
  SeasonPreset? preset, {
  required List<AdminDoc> visibleSeasons,
  required bool Function(String id) isPendingOrRestoring,
}) {
  if (preset == null || isPendingOrRestoring(preset.seasonId)) return null;
  final hasLiveOwner = visibleSeasons.any((d) => d.id == preset.seasonId && !isSoftDeleted(d.data));
  return hasLiveOwner ? null : preset;
}

/// Accessible warning banner offering 1-tap cleanup of an orphaned
/// `settings/features.seasonPreset` whose owning season is deleted or missing.
class OrphanedSeasonPresetBanner extends StatelessWidget {
  final bool busy;
  final VoidCallback? onClear;

  const OrphanedSeasonPresetBanner({super.key, this.busy = false, this.onClear});

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final pal = context.pal;
    return Container(
      key: const Key('orphaned-season-preset-banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.alert.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.alert),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, size: 20, color: pal.alert),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr('seasonOrphanBannerBody'),
                  style: TextStyle(fontSize: 13, color: pal.alert, fontWeight: FontWeight.w600, height: 1.45),
                ),
              ),
            ],
          ),
          if (onClear != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonalIcon(
                key: const Key('clear-orphaned-season-preset'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: busy ? null : onClear,
                icon: const Icon(Icons.restore_rounded, size: 18),
                label: Text(context.tr('seasonOrphanClearBtn')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Restores an applied preset for [seasonId] atomically and returns the
/// restored season-document fields written to `seasons/$seasonId` (empty when
/// no matching preset existed).
Future<Map<String, dynamic>> restoreSeasonWorkspacePreset(AdminBackend repo, String seasonId) async {
  var restoredSeason = const <String, dynamic>{};
  final seasonPath = 'seasons/$seasonId';
  await repo.saveDocsFresh(['settings/features', seasonPath], (cur) {
    final f = FeatureSettings.fromMap(cur['settings/features']);
    final p = f.seasonPreset;
    if (p == null || p.seasonId != seasonId) {
      restoredSeason = const {};
      return const {};
    }
    final plan = planRestore(p, sections: {for (final k in Sections.all) k: f.enabled(k)}, sectionKeys: Sections.all);
    final seasonDoc = cur[seasonPath];
    final docs = Map<String, Map<String, dynamic>>.of(plan.docs);
    if (seasonDoc == null || isSoftDeleted(seasonDoc)) {
      docs.remove(seasonPath);
      restoredSeason = const {};
    } else {
      restoredSeason = Map<String, dynamic>.of(plan.season);
    }
    return docs;
  });
  return restoredSeason;
}

/// [restoreSeasonWorkspacePreset] plus the post-commit `seasons/$seasonId`
/// `updatedAt` stamp (null when nothing was restored or the readback raced).
Future<({Map<String, dynamic> restoredSeason, DateTime? updatedAt, bool mismatched})> restoreSeasonWorkspacePresetFresh(
  AdminBackend repo,
  String seasonId, {
  DateTime? previousUpdatedAt,
}) async {
  final restored = await restoreSeasonWorkspacePreset(repo, seasonId);
  if (restored.isEmpty) return (restoredSeason: restored, updatedAt: null, mismatched: false);
  final stamp = await readFreshUpdatedAt(
    repo,
    'seasons/$seasonId',
    previousUpdatedAt: previousUpdatedAt,
    expectedFields: restored,
    expectedUpdatedBy: repo.actor,
  );
  return (restoredSeason: restored, updatedAt: stamp.updatedAt, mismatched: stamp.mismatched);
}

/// Opens the inline seasonal prayers & sermons schedule right from the workspace.
Future<void> openSeasonWorkspaceSchedule(BuildContext context, AdminBackend repo) => pushAdminRoute<void>(
      context,
      fullscreenDialog: true,
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: Text(ctx.tr('wsManageSchedule'))),
        body: CollectionListScreen(repo: repo, def: collectionById('liturgies')!, showHeader: false),
      ),
    );

DateTime _floorToMinute(DateTime instant) => instant.subtract(
      Duration(
        seconds: instant.second,
        milliseconds: instant.millisecond,
        microseconds: instant.microsecond,
      ),
    );

/// Computes the initial Cairo instant for [showSeasonWorkspacePreview] so the
/// simulated clock starts inside `[season.startsAt, season.endsAt)` whenever a
/// valid minute-precision instant exists in that window.
DateTime initialSeasonPreviewInstant(Season season, DateTime now) {
  final cairoNow = CairoTime.fromInstant(now);
  final simNow = _floorToMinute(cairoNow);
  final startsAt = season.startsAt != null ? CairoTime.fromInstant(season.startsAt!) : null;
  final endsAt = season.endsAt != null ? CairoTime.fromInstant(season.endsAt!) : null;

  bool inWindow(DateTime instant) =>
      (startsAt == null || !instant.isBefore(startsAt)) &&
      (endsAt == null || instant.isBefore(endsAt));

  if (inWindow(simNow)) return simNow;

  if (startsAt != null) {
    final startFloor = _floorToMinute(startsAt);
    final candidate = startFloor.isBefore(startsAt)
        ? startFloor.add(const Duration(minutes: 1))
        : startFloor;
    return inWindow(candidate) ? candidate : startFloor;
  }

  if (endsAt != null) {
    final endFloor = _floorToMinute(endsAt);
    return endFloor.isBefore(endsAt) ? endFloor : endFloor.subtract(const Duration(minutes: 1));
  }

  return simNow;
}

FeatureSettings _applyWorkspacePreviewFeatures(
  FeatureSettings features,
  Map<String, dynamic>? featuresPatch,
) {
  if (featuresPatch == null || !featuresPatch.containsKey('seasonPreset')) return features;
  final staged = SeasonPreset.fromMap(featuresPatch['seasonPreset']);
  if (staged == null) return features.withClearedSeasonPreset();
  final base = featuresPatch.length > 1 ? features.withClearedSeasonPreset() : features;
  return base.withSeasonPreset(staged);
}

/// Opens the high-fidelity visitor schedule preview hydrated with the unsaved draft.
Future<void> showSeasonWorkspacePreview(
  BuildContext context, {
  required Season draftSeason,
  required List<AdminDoc> existingSeasons,
  required List<AdminDoc> linkedServices,
  required FeatureSettings features,
  required PresetRequest request,
  required DateTime now,
  DateTime? liveEnd,
  bool existingPresetOrphaned = false,
}) {
  final cairoNow = CairoTime.fromInstant(now);
  final previewSeason = seasonForcedActive(draftSeason);
  final initialInstant = initialSeasonPreviewInstant(previewSeason, cairoNow);
  final liturgies = [for (final d in linkedServices) if (!isSoftDeleted(d.data)) Liturgy.fromMap(d.id, d.data)].where((l) => l.visible).toList();
  final seasons = [previewSeason, for (final d in existingSeasons) if (!isSoftDeleted(d.data) && d.id != previewSeason.id) Season.fromMap(d.id, d.data)];
  final plan = planWorkspaceSave(
    previewSeason,
    request,
    WorkspaceSaveContext(
      seasonPayload: const {},
      now: cairoNow,
      existingPreset: features.seasonPreset,
      existingPresetOrphaned: existingPresetOrphaned,
      seasonTheme: features.occasions.themeForSeason(previewSeason.key),
      liveEnd: liveEnd,
      sections: {for (final k in Sections.all) k: features.enabled(k)},
    ),
  );
  final previewFeatures = _applyWorkspacePreviewFeatures(features, plan.docs['settings/features']);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DeferredDateLocalizationsScope(
      child: ScheduleDatePreviewSheet(
        liturgies: liturgies,
        seasons: seasons,
        features: previewFeatures,
        initialInstant: initialInstant,
        now: cairoNow,
      ),
    ),
  );
}
