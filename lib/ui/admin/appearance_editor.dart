import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/revisions.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_form_draft.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'features_doc_shell.dart';
import 'features_editor.dart' show normalizeFeaturesForSave;
import 'occasion_editor.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';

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

class AppearanceEditorState extends State<AppearanceEditor>
    implements FeaturesDomainEditorState, AdminFormDraftClearable {
  late FeatureSettings _f = widget.initial;
  late FeatureSettings _savedBaseline = widget.initial;
  final _formKey = GlobalKey<FormState>();
  final _scroll = ScrollController();
  GlobalKey<OccasionThemeEditorState> _occasionKey = GlobalKey<OccasionThemeEditorState>();
  int _resetGen = 0;
  bool _dirty = false;
  bool _saving = false;
  bool _pendingReset = false;
  bool _showErrorSummary = false;
  AdminActionGuard? _ownedGuard;
  AdminActionGuard? _listenedGuard;
  late final AdminFormDraftHelper _draftHelper;

  AdminActionGuard get _guard => widget.actionGuard ?? (_ownedGuard ??= AdminActionGuard());

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  void _bindGuard() {
    final next = _guard;
    if (identical(next, _listenedGuard)) return;
    _listenedGuard?.removeListener(_onGuardChanged);
    _listenedGuard = next;
    next.addListener(_onGuardChanged);
  }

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
    _showErrorSummary = false;
    _dirty = _computeDirty(_f);
  }

  @override
  void initState() {
    super.initState();
    _bindGuard();
    _draftHelper = AdminFormDraftHelper(
      formId: 'appearance_editor',
      store: widget.draftStore,
      draftUid: widget.draftUid,
      isMounted: () => mounted,
      isDirty: () => _dirty,
      isSaving: () => _saving,
      collect: _collectDraftValues,
      onRestore: _applyRestoredDraft,
      onChanged: () {
        if (mounted) setState(() {});
      },
    )..init();
  }

  @override
  void didUpdateWidget(covariant AppearanceEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actionGuard != oldWidget.actionGuard) {
      _bindGuard();
    }
  }

  @override
  void clearDraft() => _draftHelper.clear();

  @override
  void dispose() {
    _scroll.dispose();
    _draftHelper.dispose();
    _listenedGuard?.removeListener(_onGuardChanged);
    _ownedGuard?.dispose();
    super.dispose();
  }

  @override
  bool get dirty => _dirty;

  @override
  bool get saving => _saving;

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
    final becameClean = _dirty && !nextDirty;
    final clearSummary = _showErrorSummary && !_hasInvalidColors;
    if (nextDirty != _dirty || clearSummary || _showErrorSummary) {
      setState(() {
        _dirty = nextDirty;
        if (clearSummary) _showErrorSummary = false;
      });
    }
    if (becameClean && !_saving) {
      widget.onClean?.call();
    }
  }

  void _jumpToError(AdminFormErrorItem item) {
    jumpToAdminFormError(
      item,
      isMounted: () => mounted,
      onAfterReveal: () => _formKey.currentState?.validate(),
    );
  }

  void _set(FeatureSettings next) {
    final wasDirty = _dirty;
    setState(() {
      _f = next;
      _dirty = _computeDirty(next);
    });
    _draftHelper.scheduleSave();
    if (wasDirty && !_dirty && !_saving) {
      widget.onClean?.call();
    }
  }

  Future<void> _save() => _guard.runExclusive(() async {
        if (_saving) return;
        final errors = _collectErrors(context);
        final valid = _formKey.currentState!.validate();
        if (!valid || errors.isNotEmpty) {
          _occasionKey.currentState?.expandColorsPanel();
          setState(() => _showErrorSummary = true);
          scrollAdminFormToTop(_scroll);
          return;
        }
        if (_showErrorSummary) setState(() => _showErrorSummary = false);
        final collected = collect();
        final diff = buildFeaturesSaveDiffRows(
          _savedBaseline,
          collected,
          isAr: context.isAr,
          tr: context.tr,
        );
        if (diff.isNotEmpty) {
          final confirmed = await confirmSaveDiff(context, diff);
          if (!confirmed || !mounted) return;
        }
        final messenger = ScaffoldMessenger.of(context);
        final ok = context.tr('saved');
        final failed = context.tr('saveFailed', {'e': '{e}'});
        final isAr = context.isAr;
        setState(() => _saving = true);
        try {
          await widget.onSave(collected);
          if (mounted) _draftHelper.clear();
          final saved = normalizeFeaturesForSave(collected);
          messenger.showSnackBar(SnackBar(content: Text(ok)));
          if (mounted) {
            setState(() {
              _f = saved;
              _savedBaseline = saved;
              _dirty = false;
            });
          }
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
        } finally {
          if (mounted) {
            setState(() => _saving = false);
            if (_pendingReset) {
              _pendingReset = false;
              _resetForm();
            } else if (!_dirty) {
              widget.onClean?.call();
            }
          }
        }
      });

  void _resetForm() {
    if (_saving) {
      _pendingReset = true;
      return;
    }
    _draftHelper.clear();
    setState(() {
      _f = _savedBaseline;
      _resetGen++;
      _occasionKey = GlobalKey<OccasionThemeEditorState>();
      _showErrorSummary = false;
      _dirty = false;
    });
    widget.onClean?.call();
  }

  Future<void> _cancelEdits() => _guard.runExclusive(() async {
        final discard = await confirmDiscardChanges(context);
        if (!discard || !mounted) return;
        _resetForm();
      });

  Widget _card(String title, IconData icon, List<Widget> children, {String? hint}) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(icon, color: context.pal.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary),
                  ),
                ),
              ]),
              if (hint != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(hint, style: TextStyle(color: context.pal.muted, fontSize: 12.5)),
                ),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final summaryErrors = _showErrorSummary ? _collectErrors(context) : const <AdminFormErrorItem>[];
    return UnsavedGuard(
      dirty: _dirty,
      handlePop: false,
      onBrowserBackDiscard: _resetForm,
      child: Scaffold(
        backgroundColor: context.pal.background,
        bottomNavigationBar: UnsavedBar(
          dirty: _dirty,
          saving: _saving || widget.reverting,
          disabled: _guard.isBusy,
          saveKey: const Key('features-save'),
          onSave: _save,
          onCancel: _cancelEdits,
        ),
        body: Form(
          key: _formKey,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  AdminScreenHeader(
                    title: context.tr('appearanceTitle'),
                    help: context.tr('help_appearance'),
                    padding: const EdgeInsets.only(bottom: 12),
                  ),
                  if (widget.updatedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        context.tr('updatedBy', {'t': ltrIsolate(fmtDateTime(widget.updatedAt!)), 'u': ltrIsolate(widget.updatedBy)}),
                        style: TextStyle(color: context.pal.muted, fontSize: 12),
                      ),
                    ),
                  if (widget.canRevert && widget.onRevert != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('editor-revert-last-save'),
                            onPressed: (_saving || widget.reverting || _guard.isBusy) ? null : widget.onRevert,
                            icon: widget.reverting
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.settings_backup_restore_rounded),
                            label: Text(context.tr(widget.reverting ? 'reverting' : 'revertLastSave')),
                          ),
                        ],
                      ),
                    ),
                  if (_draftHelper.hasPendingDraft)
                    AdminDraftRestoreBanner(
                      enabled: !_saving,
                      onRestore: _draftHelper.restorePending,
                      onDiscard: _draftHelper.discardPending,
                    ),
                  if (summaryErrors.isNotEmpty)
                    AdminErrorSummaryBanner(
                      errors: summaryErrors,
                      onSelect: _jumpToError,
                    ),
                  _card(
                    context.tr('themeColor'),
                    Icons.palette_outlined,
                    [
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
                    hint: context.tr('themeHint'),
                  ),
                  _card(
                    context.tr('imageDisplay'),
                    Icons.photo_size_select_large_rounded,
                    [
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
                    hint: context.tr('imageDisplayHint'),
                  ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
