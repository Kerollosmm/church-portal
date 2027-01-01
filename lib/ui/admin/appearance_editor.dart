import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../data/admin_repository.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/revisions.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_form_draft.dart';
import 'admin_section_card.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'features_doc_shell.dart';
import 'features_editor.dart' show normalizeFeaturesForSave;
import 'features_editor_shared.dart';
import 'occasion_editor.dart';
import 'save_diff.dart';
import 'state_switch.dart';

/// Appearance & themes screen (`settings/features` theme, occasions, tint, and imageStyles).
class AppearanceScreen extends StatelessWidget {
  final AdminBackend repo;
  final List<String> activeSeasonKeys;
  final bool isOwner;

  const AppearanceScreen({
    super.key,
    required this.repo,
    this.activeSeasonKeys = const [],
    this.isOwner = true,
  });

  @override
  Widget build(BuildContext context) {
    return FeaturesDocShell<AppearanceEditorState>(
      repo: repo,
      allowedKeys: appearanceFeatureRevisionKeys,
      isOwner: isOwner,
      builder: (
        context, {
        required editorKey,
        required initial,
        required exists,
        required updatedAt,
        required updatedBy,
        required canRevert,
        required reverting,
        required onRevert,
        required onSave,
        required onClean,
      }) =>
          AppearanceEditor(
        key: editorKey,
        initial: initial,
        exists: exists,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        activeSeasonKeys: activeSeasonKeys,
        canRevert: canRevert,
        reverting: reverting,
        onRevert: onRevert,
        onSave: onSave,
        onClean: onClean,
        actionGuard: AdminActionGuardScope.maybeOf(context),
      ),
    );
  }
}

/// Focused form hosting [OccasionThemeEditor], `heroSeasonTint`, and `imageStyles`.
class AppearanceEditor extends StatefulWidget {
  final FeatureSettings initial;
  final bool exists;
  final DateTime? updatedAt;
  final String updatedBy;
  final List<String> activeSeasonKeys;
  final Future<void> Function(FeatureSettings) onSave;
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;
  final VoidCallback? onClean;
  final AdminActionGuard? actionGuard;
  final AdminDraftStore? draftStore;
  final String? draftUid;

  const AppearanceEditor({
    super.key,
    required this.initial,
    required this.onSave,
    this.exists = true,
    this.updatedAt,
    this.updatedBy = '',
    this.activeSeasonKeys = const [],
    this.canRevert = false,
    this.reverting = false,
    this.onRevert,
    this.onClean,
    this.actionGuard,
    this.draftStore,
    this.draftUid,
  });

  @override
  State<AppearanceEditor> createState() => AppearanceEditorState();
}

class AppearanceEditorState extends State<AppearanceEditor> with FeaturesEditorMixin<AppearanceEditor> {
  late FeatureSettings _f = widget.initial;
  late FeatureSettings _savedBaseline = widget.initial;
  GlobalKey<OccasionThemeEditorState> _occasionKey = GlobalKey<OccasionThemeEditorState>();
  int _resetGen = 0;
  late final AdminFormDraftHelper _draftHelper;

  @override
  AdminActionGuard? get externalActionGuard => widget.actionGuard;

  @override
  VoidCallback? get onEditorClean => widget.onClean;

  Map<String, dynamic> _collectDraftValues() {
    final m = _f.toMap();
    return <String, dynamic>{
      for (final k in appearanceFeatureRevisionKeys)
        if (m.containsKey(k)) k: m[k],
    };
  }

  void _applyRestoredDraft(Map<String, dynamic> values) {
    final merged = <String, dynamic>{..._savedBaseline.toMap(), ...values};
    _f = FeatureSettings.fromMap(merged);
    _resetGen++;
    _occasionKey = GlobalKey<OccasionThemeEditorState>();
    showErrorSummary = false;
    dirty = _computeDirty(_f);
  }

  @override
  void initState() {
    super.initState();
    _draftHelper = AdminFormDraftHelper(
      formId: 'appearance_editor',
      store: widget.draftStore,
      draftUid: widget.draftUid,
      isMounted: () => mounted,
      isDirty: () => dirty,
      isSaving: () => saving,
      collect: _collectDraftValues,
      onRestore: _applyRestoredDraft,
      onChanged: () {
        if (mounted) setState(() {});
      },
    )..init();
  }

  @override
  void clearDraft() => _draftHelper.clear();

  @override
  void dispose() {
    _draftHelper.dispose();
    super.dispose();
  }

  @override
  FeatureSettings collect() => _f;

  bool get _hasInvalidColors => _occasionKey.currentState?.hasInvalidHex ?? false;

  List<AdminFormErrorItem> _collectErrors(BuildContext context) =>
      _occasionKey.currentState?.collectErrors(context) ?? const [];

  bool _computeDirty(FeatureSettings current) =>
      !sameValue(current.toMap(), _savedBaseline.toMap()) || _hasInvalidColors;

  void _onOccasionValidationChanged() {
    if (!mounted) return;
    final nextDirty = _computeDirty(_f);
    final becameClean = dirty && !nextDirty;
    final clearSummary = showErrorSummary && !_hasInvalidColors;
    if (nextDirty != dirty || clearSummary || showErrorSummary) {
      setState(() {
        dirty = nextDirty;
        if (clearSummary) showErrorSummary = false;
      });
    }
    if (becameClean && !saving) {
      widget.onClean?.call();
    }
  }

  void _set(FeatureSettings next) {
    final wasDirty = dirty;
    setState(() {
      _f = next;
      dirty = _computeDirty(next);
    });
    _draftHelper.scheduleSave();
    if (wasDirty && !dirty && !saving) {
      widget.onClean?.call();
    }
  }

  Future<void> _save() => saveEdits(
        FeaturesEditorSaveConfig(
          collectErrors: _collectErrors,
          onValidationFailed: (_) => _occasionKey.currentState?.expandColorsPanel(),
          buildDiff: (context, collected) => buildFeaturesSaveDiffRows(
            _savedBaseline,
            collected,
            isAr: context.isAr,
            tr: context.tr,
          ),
          performSave: (collected) => widget.onSave(collected),
          onSaveSuccess: (collected) {
            final saved = normalizeFeaturesForSave(collected);
            _f = saved;
            _savedBaseline = saved;
            dirty = false;
          },
        ),
      );

  @override
  void applyFormReset() {
    _f = _savedBaseline;
    _resetGen++;
    _occasionKey = GlobalKey<OccasionThemeEditorState>();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final summaryErrors = showErrorSummary ? _collectErrors(context) : const <AdminFormErrorItem>[];
    return FeaturesEditorScaffold(
      dirty: dirty,
      saving: saving,
      busy: actionGuard.isBusy,
      formKey: formKey,
      scrollController: scrollController,
      title: context.tr('appearanceTitle'),
      help: context.tr('help_appearance'),
      updatedAt: widget.updatedAt,
      updatedBy: widget.updatedBy,
      canRevert: widget.canRevert,
      reverting: widget.reverting,
      onRevert: widget.onRevert,
      draftHelper: _draftHelper,
      actionGuard: actionGuard,
      summaryErrors: summaryErrors,
      onSelectError: jumpToFormError,
      onSave: _save,
      onCancel: cancelEdits,
      onBrowserBackDiscard: resetForm,
      children: [
        _buildThemeCard(context),
        _buildImageStylesCard(context),
      ],
    );
  }

  Widget _buildThemeCard(BuildContext context) => AdminSectionCard(
        title: context.tr('themeColor'),
        icon: Icons.palette_outlined,
        hint: context.tr('themeHint'),
        children: [
          KeyedSubtree(
            key: ValueKey('theme-editor-$_resetGen'),
            child: OccasionThemeEditor(
              key: _occasionKey,
              value: _f,
              onChanged: (edit) => _set(edit(_f)),
              activeSeasonKeys: widget.activeSeasonKeys,
              onValidationChanged: _onOccasionValidationChanged,
            ),
          ),
          AdminStateSwitch(
            key: const ValueKey('features-heroSeasonTint'),
            contentPadding: const EdgeInsetsDirectional.only(start: 4),
            title: Text(context.tr('heroSeasonTint')),
            subtitle: Text(context.tr('heroSeasonTintHint')),
            value: _f.heroSeasonTint,
            onLabel: context.tr('switch_enabled'),
            offLabel: context.tr('switch_disabled'),
            onChanged: (v) => _set(_f.copyWith(heroSeasonTint: v)),
          ),
        ],
      );

  Widget _buildImageStylesCard(BuildContext context) => AdminSectionCard(
        title: context.tr('imageDisplay'),
        icon: Icons.photo_size_select_large_rounded,
        hint: context.tr('imageDisplayHint'),
        children: [
          for (final c in ImageStyles.collections)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: DropdownButtonFormField<String>(
                key: ValueKey('imageStyle-$c'),
                isExpanded: true,
                initialValue: _f.imageStyleFor(c, ''),
                decoration: InputDecoration(
                  labelText: context.pick(
                    ImageStyles.collectionLabels[c]![0],
                    ImageStyles.collectionLabels[c]![1],
                  ),
                ),
                items: [
                  for (final v in ImageStyles.all)
                    DropdownMenuItem(
                      value: v,
                      child: Text(
                        context.pick(ImageStyles.labels[v]![0], ImageStyles.labels[v]![1]),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  _set(_f.copyWith(imageStyles: {..._f.imageStyles, c: v}));
                },
              ),
            ),
        ],
      );
}
