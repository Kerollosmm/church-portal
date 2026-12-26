import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/revisions.dart' show revisionDeleteField;
import '../../domain/season_preset.dart';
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
            _toggle(context, const ValueKey('field-replacesRegular'), PresetOption.replaceRegular, 'wsToggleReplace', 'presetHint_replaceRegular'),
            _toggle(context, const ValueKey('ws-opt-hideMeetings'), PresetOption.hideMeetings, 'wsToggleHideMeetings', 'presetHint_hideMeetings'),
            _toggle(context, const ValueKey('ws-opt-weddingOff'), PresetOption.weddingOff, 'wsToggleHideWedding', 'presetHint_weddingOff'),
            _toggle(context, const ValueKey('ws-opt-heroMotionOff'), PresetOption.heroMotionOff, 'wsToggleCalmHero', 'presetHint_heroMotionOff'),
            _themeSection(context, themeKey, occ),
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
              enabled: !config.busy,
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

  Widget _toggle(BuildContext context, Key key, String option, String titleKey, String hintKey) => AdminStateSwitch(
        key: key,
        contentPadding: EdgeInsets.zero,
        value: config.options.contains(option),
        onLabel: context.tr('switch_enabled'),
        offLabel: context.tr('switch_disabled'),
        title: Text(context.tr(titleKey), style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(context.tr(hintKey), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
        onChanged: config.busy ? null : (v) => onToggle(option, v),
      );

  Widget _themeSection(BuildContext context, String? themeKey, OccasionConfig occ) {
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
          onChanged: config.busy ? null : (v) => onToggle(PresetOption.theme, v),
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
              label: Text(context.tr('presetRestore')),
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
typedef SeasonWorkspaceSaveResult = ({bool blockedByOtherPreset, DateTime? updatedAt});

bool _shouldFoldSeasonLiturgies({
  required Map<(String, String), Map<String, dynamic>> liturgyUpdates,
  required List<(String, String)> liturgyDeletes,
  required bool hasExpiredOther,
}) =>
    liturgyDeletes.isEmpty &&
    liturgyUpdates.isNotEmpty &&
    liturgyUpdates.length + (hasExpiredOther ? 3 : 2) <= AdminRepository.maxBatchOps;

Future<void> _rollbackSeasonWorkspaceWrite(
  AdminBackend repo, {
  required String seasonPath,
  required String seasonId,
  required bool seasonExistedBefore,
  required Map<String, Set<String>> writtenKeysByPath,
  required Map<String, Map<String, dynamic>?> preSave,
  required DateTime? committedSeasonUpdatedAt,
}) async {
  try {
    final paths = writtenKeysByPath.keys.toList();
    if (!paths.contains(seasonPath)) paths.add(seasonPath);
    await repo.saveDocsFresh(paths, (current) {
      if (committedSeasonUpdatedAt != null &&
          isStaleDoc(current[seasonPath], expectedExists: true, expectedUpdatedAt: committedSeasonUpdatedAt)) {
        return const {};
      }
      final restore = <String, Map<String, dynamic>>{};
      for (final entry in writtenKeysByPath.entries) {
        final path = entry.key;
        if (path == seasonPath && !seasonExistedBefore) continue;
        final pre = preSave[path];
        if (pre == null) continue;
        final fields = <String, dynamic>{
          for (final k in entry.value)
            if (k != 'updatedAt' && k != 'updatedBy')
              k: pre.containsKey(k) ? pre[k] : revisionDeleteField,
        };
        if (fields.isNotEmpty) restore[path] = fields;
      }
      return restore;
    });
    if (!seasonExistedBefore && writtenKeysByPath.containsKey(seasonPath)) {
      await repo.delete('seasons', seasonId);
    }
  } catch (e, st) {
    ErrorReporting.capture(e, st, section: 'admin.seasons');
  }
}

/// Commits `seasons/{id}`, staged `settings/features.seasonPreset`, and any
/// linked `liturgies/*` writes atomically when total ops fit in
/// [AdminRepository.maxBatchOps], or chunks `liturgies/*` with a best-effort
/// compensating rollback on failure. Rejects stale concurrent edits on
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
}) async {
  final seasonPath = 'seasons/${season.id}';
  final hasLiturgies = liturgyUpdates.isNotEmpty || liturgyDeletes.isNotEmpty;
  final currentFeatures = (await repo.watchDoc('settings/features').first)?.data;
  final existing = SeasonPreset.fromMap(currentFeatures?['seasonPreset']);
  final ownsPreset = existing?.seasonId == season.id;
  final isUnownedDraft = !season.active && !ownsPreset;
  if (isUnownedDraft && seasonPayload.isEmpty && !hasLiturgies) {
    return (blockedByOtherPreset: false, updatedAt: expectedUpdatedAt);
  }
  final expiredOther = season.active ? _expiredOtherSeasonId(existing, season.id, now) : null;
  final foldLiturgies = _shouldFoldSeasonLiturgies(
    liturgyUpdates: liturgyUpdates,
    liturgyDeletes: liturgyDeletes,
    hasExpiredOther: expiredOther != null,
  );
  var blocked = false;
  final preSave = <String, Map<String, dynamic>?>{};
  final writtenKeysByPath = <String, Set<String>>{};
  await repo.saveDocsFresh(
    ['settings/features', seasonPath, if (expiredOther != null) 'seasons/$expiredOther'],
    (cur) {
      if (isStaleDoc(cur[seasonPath], expectedExists: expectedExists, expectedUpdatedAt: expectedUpdatedAt)) {
        throw StaleDocumentException(seasonPath);
      }
      final f = FeatureSettings.fromMap(cur['settings/features']);
      final plan = planWorkspaceSave(
        season,
        request,
        WorkspaceSaveContext(
          seasonPayload: seasonPayload,
          now: now,
          existingPreset: f.seasonPreset,
          seasonTheme: f.occasions.themeForSeason(season.key),
          liveEnd: liveEnd,
          sections: {for (final k in Sections.all) k: f.enabled(k)},
        ),
      );
      blocked = plan.blockedByOtherPreset;
      final docs = Map<String, Map<String, dynamic>>.of(plan.docs);
      preSave
        ..clear()
        ..addAll({for (final e in cur.entries) e.key: e.value == null ? null : Map<String, dynamic>.of(e.value!)});
      writtenKeysByPath
        ..clear()
        ..addAll({for (final e in docs.entries) e.key: Set<String>.of(e.value.keys)});
      if (foldLiturgies) {
        for (final e in liturgyUpdates.entries) {
          docs['${e.key.$1}/${e.key.$2}'] = e.value;
        }
      }
      return docs;
    },
  );
  final committedUpdatedAt = writtenKeysByPath.containsKey(seasonPath)
      ? await readFreshUpdatedAt(repo, seasonPath, previousUpdatedAt: expectedUpdatedAt)
      : expectedUpdatedAt;
  if (!foldLiturgies && hasLiturgies) {
    try {
      await batchWriteChunked(repo, updates: liturgyUpdates, deletes: liturgyDeletes);
    } catch (_) {
      if (writtenKeysByPath.isNotEmpty) {
        await _rollbackSeasonWorkspaceWrite(
          repo,
          seasonPath: seasonPath,
          seasonId: season.id,
          seasonExistedBefore: expectedExists,
          writtenKeysByPath: writtenKeysByPath,
          preSave: preSave,
          committedSeasonUpdatedAt: committedUpdatedAt,
        );
      }
      rethrow;
    }
  }
  return (blockedByOtherPreset: blocked, updatedAt: committedUpdatedAt);
}

/// Restores an applied preset for [seasonId] atomically.
Future<void> restoreSeasonWorkspacePreset(AdminBackend repo, String seasonId) =>
    repo.saveDocsFresh(['settings/features', 'seasons/$seasonId'], (cur) {
      final f = FeatureSettings.fromMap(cur['settings/features']);
      final p = f.seasonPreset;
      if (p == null || p.seasonId != seasonId) return const {};
      return planRestore(p, sections: {for (final k in Sections.all) k: f.enabled(k)}, sectionKeys: Sections.all).docs;
    });

/// Opens the inline seasonal prayers & sermons schedule right from the workspace.
Future<void> openSeasonWorkspaceSchedule(BuildContext context, AdminBackend repo) => pushAdminRoute<void>(
      context,
      fullscreenDialog: true,
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: Text(ctx.tr('wsManageSchedule'))),
        body: CollectionListScreen(repo: repo, def: collectionById('liturgies')!, showHeader: false),
      ),
    );

Season _activePreviewSeason(Season s) => s.active
    ? s
    : Season(
        id: s.id,
        key: s.key,
        nameAr: s.nameAr,
        nameEn: s.nameEn,
        startsAt: s.startsAt,
        endsAt: s.endsAt,
        active: true,
        replacesRegular: s.replacesRegular,
        replaceDates: s.replaceDates,
        replaceWeekdays: s.replaceWeekdays,
        image: s.image,
        imageStyle: s.imageStyle,
        program: s.program,
        announceUpcoming: s.announceUpcoming,
        announceFrom: s.announceFrom,
        updatedAt: s.updatedAt,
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
  final previewSeason = _activePreviewSeason(draftSeason);
  final liturgies = [for (final d in linkedServices) if (!isSoftDeleted(d.data)) Liturgy.fromMap(d.id, d.data)].where((l) => l.visible).toList();
  final seasons = [previewSeason, for (final d in existingSeasons) if (!isSoftDeleted(d.data) && d.id != previewSeason.id) Season.fromMap(d.id, d.data)];
  final plan = planWorkspaceSave(
    previewSeason,
    request,
    WorkspaceSaveContext(seasonPayload: const {}, now: now, seasonTheme: features.occasions.themeForSeason(previewSeason.key), liveEnd: liveEnd),
  );
  final staged = SeasonPreset.fromMap(plan.docs['settings/features']?['seasonPreset']);
  final previewFeatures = staged == null ? features : features.withSeasonPreset(staged);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DeferredDateLocalizationsScope(
      child: ScheduleDatePreviewSheet(liturgies: liturgies, seasons: seasons, features: previewFeatures, initialDate: previewSeason.startsAt, now: now),
    ),
  );
}
