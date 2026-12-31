import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../data/firestore_timeout.dart';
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
    this.liveUrlError,
  });
}

/// Inline **Behavior & Appearance** section inside the unified Season Workspace.
class SeasonBehaviorPanel extends StatelessWidget {
  final SeasonBehaviorConfig config;
  final void Function(String option, bool value) onToggle;
  final VoidCallback? onRestorePreset;
  final VoidCallback? onManageSchedule;
  final VoidCallback? onPreviewVisitor;

  const SeasonBehaviorPanel({
    super.key,
    required this.config,
    required this.onToggle,
    this.onRestorePreset,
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
            if (config.active && otherActive) _otherPresetWarning(context),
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
    return Container(
      key: const Key('ws-other-preset-warn'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: alert.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: alert)),
      child: Text(context.tr('wsOtherPresetWarn'), style: TextStyle(fontSize: 12.5, color: alert, fontWeight: FontWeight.w600, height: 1.4)),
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

String? _expiredOtherSeasonId(SeasonPreset? existing, String seasonId, DateTime now) {
  if (existing == null || existing.seasonId == seasonId) return null;
  return existing.expiredAt(now) ? existing.seasonId : null;
}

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
  String? expiredOther,
});

typedef _WorkspaceTxOutput = ({
  bool blocked,
  bool foldLiturgies,
  Map<String, Map<String, dynamic>?> preSave,
  Map<String, Map<String, dynamic>> writtenDocs,
});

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
  var expiredOther = input.expiredOther;
  const maxAttempts = 3;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    final foldLiturgies = _shouldFoldSeasonLiturgies(
      liturgyUpdates: input.liturgyUpdates,
      liturgyDeletes: input.liturgyDeletes,
      hasExpiredOther: expiredOther != null,
    );
    var blocked = false;
    final preSave = <String, Map<String, dynamic>?>{};
    final writtenDocs = <String, Map<String, dynamic>>{};
    try {
      await repo.saveDocsFresh(
        ['settings/features', seasonPath, if (expiredOther != null) 'seasons/$expiredOther'],
        (cur) {
          if (isSoftDeleted(cur[seasonPath])) throw const PresetConflict();
          if (isStaleDoc(cur[seasonPath], expectedExists: input.expectedExists, expectedUpdatedAt: input.expectedUpdatedAt)) {
            throw StaleDocumentException(seasonPath);
          }
          final f = FeatureSettings.fromMap(cur['settings/features']);
          final plan = planWorkspaceSave(
            input.season,
            input.request,
            WorkspaceSaveContext(
              seasonPayload: input.seasonPayload,
              now: input.now,
              existingPreset: f.seasonPreset,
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
      expiredOther = retry.seasonId;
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
  final expiredOther = season.active ? _expiredOtherSeasonId(existing, season.id, now) : null;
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
      expiredOther: expiredOther,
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
}) {
  final cairoNow = CairoTime.fromInstant(now);
  final previewSeason = seasonForcedActive(draftSeason);
  final liturgies = [for (final d in linkedServices) if (!isSoftDeleted(d.data)) Liturgy.fromMap(d.id, d.data)].where((l) => l.visible).toList();
  final seasons = [previewSeason, for (final d in existingSeasons) if (!isSoftDeleted(d.data) && d.id != previewSeason.id) Season.fromMap(d.id, d.data)];
  final plan = planWorkspaceSave(
    previewSeason,
    request,
    WorkspaceSaveContext(seasonPayload: const {}, now: cairoNow, seasonTheme: features.occasions.themeForSeason(previewSeason.key), liveEnd: liveEnd),
  );
  final staged = SeasonPreset.fromMap(plan.docs['settings/features']?['seasonPreset']);
  final previewFeatures = staged == null ? features : features.withSeasonPreset(staged);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DeferredDateLocalizationsScope(
      child: ScheduleDatePreviewSheet(liturgies: liturgies, seasons: seasons, features: previewFeatures, initialDate: previewSeason.startsAt, now: cairoNow),
    ),
  );
}
