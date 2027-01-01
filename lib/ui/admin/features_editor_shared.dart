import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/features.dart';
import 'admin_action_guard.dart';
import 'admin_form_draft.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'features_doc_shell.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';

/// Screen-specific callbacks supplied to [FeaturesEditorMixin.saveEdits].
class FeaturesEditorSaveConfig {
  final List<AdminFormErrorItem> Function(BuildContext context) collectErrors;
  final void Function(List<AdminFormErrorItem> errors)? onValidationFailed;
  final SaveDiffSummary Function(BuildContext context, FeatureSettings collected) buildDiff;
  final Future<void> Function(FeatureSettings collected) performSave;
  final void Function(FeatureSettings collected)? onSaveSuccess;
  final VoidCallback? onSaveError;
  final VoidCallback? onCleanAfterSave;

  const FeaturesEditorSaveConfig({
    required this.collectErrors,
    required this.buildDiff,
    required this.performSave,
    this.onValidationFailed,
    this.onSaveSuccess,
    this.onSaveError,
    this.onCleanAfterSave,
  });
}

/// Shared lifecycle, [AdminActionGuard] binding, reset/cancel confirmation,
/// and save orchestration mixin for editors hosted by [FeaturesDocShell]
/// (`AppearanceEditor`, `BannerEditor`, and `FeaturesEditor`).
mixin FeaturesEditorMixin<T extends StatefulWidget> on State<T>
    implements FeaturesDomainEditorState, AdminFormDraftClearable {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  final ScrollController scrollController = ScrollController();
  bool _dirty = false;
  bool _saving = false;
  bool _pendingReset = false;
  bool _showErrorSummary = false;
  AdminActionGuard? _ownedGuard;
  AdminActionGuard? _listenedGuard;

  /// Optional external guard injected by [FeaturesDocShell] via
  /// [AdminActionGuardScope]. When null, the mixin creates and disposes an
  /// owned fallback [AdminActionGuard] for standalone widget usage.
  @protected
  AdminActionGuard? get externalActionGuard;

  /// Optional callback invoked when the editor returns to a clean state.
  @protected
  VoidCallback? get onEditorClean;

  /// Resets screen-specific state and text controllers to the saved baseline.
  /// Invoked inside `setState` by [resetForm].
  @protected
  void applyFormReset();

  @protected
  AdminActionGuard get actionGuard => externalActionGuard ?? (_ownedGuard ??= AdminActionGuard());

  @override
  bool get dirty => _dirty;

  @protected
  set dirty(bool value) => _dirty = value;

  @override
  bool get saving => _saving;

  @protected
  bool get showErrorSummary => _showErrorSummary;

  @protected
  set showErrorSummary(bool value) => _showErrorSummary = value;

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  void _bindGuard() {
    final next = actionGuard;
    if (identical(next, _listenedGuard)) return;
    _listenedGuard?.removeListener(_onGuardChanged);
    _listenedGuard = next;
    next.addListener(_onGuardChanged);
  }

  @override
  void initState() {
    super.initState();
    _bindGuard();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindGuard();
  }

  @override
  void dispose() {
    scrollController.dispose();
    _listenedGuard?.removeListener(_onGuardChanged);
    _ownedGuard?.dispose();
    super.dispose();
  }

  @protected
  void jumpToFormError(AdminFormErrorItem item) {
    jumpToAdminFormError(
      item,
      isMounted: () => mounted,
      onAfterReveal: () => formKey.currentState?.validate(),
    );
  }

  @protected
  void resetForm() {
    if (_saving) {
      _pendingReset = true;
      return;
    }
    clearDraft();
    setState(() {
      applyFormReset();
      _showErrorSummary = false;
      _dirty = false;
    });
    onEditorClean?.call();
  }

  @protected
  Future<void> cancelEdits() => actionGuard.runExclusive(() async {
        final discard = await confirmDiscardChanges(context);
        if (!discard || !mounted) return;
        resetForm();
      });

  @protected
  Future<void> saveEdits(FeaturesEditorSaveConfig config) => actionGuard.runExclusive(() async {
        if (_saving) return;
        if (!_validateBeforeSave(config)) return;
        final collected = collect();
        if (!await _confirmSaveChanges(config, collected)) return;
        await _executeSave(config, collected);
      });

  bool _validateBeforeSave(FeaturesEditorSaveConfig config) {
    final errors = config.collectErrors(context);
    final valid = formKey.currentState?.validate() ?? true;
    if (!valid || errors.isNotEmpty) {
      config.onValidationFailed?.call(errors);
      setState(() => _showErrorSummary = true);
      scrollAdminFormToTop(scrollController);
      return false;
    }
    if (_showErrorSummary) setState(() => _showErrorSummary = false);
    return true;
  }

  Future<bool> _confirmSaveChanges(FeaturesEditorSaveConfig config, FeatureSettings collected) async {
    final diff = config.buildDiff(context, collected);
    if (diff.isEmpty) return true;
    final confirmed = await confirmSaveDiff(context, diff);
    return confirmed && mounted;
  }

  Future<void> _executeSave(FeaturesEditorSaveConfig config, FeatureSettings collected) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = context.tr('saved');
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() => _saving = true);
    try {
      await config.performSave(collected);
      if (mounted) clearDraft();
      messenger.showSnackBar(SnackBar(content: Text(ok)));
      if (mounted && config.onSaveSuccess != null) {
        setState(() => config.onSaveSuccess!(collected));
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
      );
      if (mounted && config.onSaveError != null) {
        setState(() => config.onSaveError!());
      }
    } finally {
      _finishSave(config);
    }
  }

  void _finishSave(FeaturesEditorSaveConfig config) {
    if (!mounted) return;
    final shouldReconcile = !_pendingReset && !_dirty;
    setState(() {
      _saving = false;
      if (shouldReconcile) config.onCleanAfterSave?.call();
    });
    if (_pendingReset) {
      _pendingReset = false;
      resetForm();
    } else if (!_dirty) {
      onEditorClean?.call();
    }
  }
}

/// Shared outer scaffold for `settings/features` split editors
/// (`AppearanceEditor`, `BannerEditor`, and `FeaturesEditor`).
///
/// Wraps [UnsavedGuard], [Scaffold], [UnsavedBar] (`Key('features-save')`),
/// [Form], a full-width scroll view centered at `maxWidth: 820` via
/// [adminHorizontalInset], [AdminScreenHeader], optional leading banner,
/// `updatedBy` metadata, `Key('editor-revert-last-save')` revert button,
/// draft restore banner, and validation error summary.
class FeaturesEditorScaffold extends StatelessWidget {
  final bool dirty;
  final bool saving;
  final bool busy;
  final GlobalKey<FormState> formKey;
  final ScrollController scrollController;
  final String title;
  final String help;
  final VoidCallback onSave;
  final VoidCallback onCancel;
  final VoidCallback onBrowserBackDiscard;
  final DateTime? updatedAt;
  final String updatedBy;
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;
  final Widget? leadingBanner;
  final AdminFormDraftHelper? draftHelper;
  final AdminActionGuard? actionGuard;
  final List<AdminFormErrorItem> summaryErrors;
  final ValueChanged<AdminFormErrorItem>? onSelectError;
  final List<Widget>? children;
  final Widget? pinnedHeaderSliver;
  final Widget? tabBody;

  const FeaturesEditorScaffold({
    super.key,
    required this.dirty,
    required this.saving,
    required this.busy,
    required this.formKey,
    required this.scrollController,
    required this.title,
    required this.help,
    required this.onSave,
    required this.onCancel,
    required this.onBrowserBackDiscard,
    this.updatedAt,
    this.updatedBy = '',
    this.canRevert = false,
    this.reverting = false,
    this.onRevert,
    this.leadingBanner,
    this.draftHelper,
    this.actionGuard,
    this.summaryErrors = const [],
    this.onSelectError,
    this.children,
    this.pinnedHeaderSliver,
    this.tabBody,
  }) : assert(
          children != null || (pinnedHeaderSliver != null && tabBody != null),
          'Provide either children or both pinnedHeaderSliver and tabBody.',
        );

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return UnsavedGuard(
      dirty: dirty,
      handlePop: false,
      onBrowserBackDiscard: onBrowserBackDiscard,
      child: Scaffold(
        backgroundColor: context.pal.background,
        bottomNavigationBar: UnsavedBar(
          dirty: dirty,
          saving: saving || reverting,
          disabled: busy,
          saveKey: const Key('features-save'),
          onSave: onSave,
          onCancel: onCancel,
        ),
        body: Form(
          key: formKey,
          child: _buildScrollBody(context),
        ),
      ),
    );
  }

  Widget _buildScrollBody(BuildContext context) {
    final headerWidgets = _buildHeaderWidgets(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = adminHorizontalInset(constraints.maxWidth, maxWidth: 820);
        if (pinnedHeaderSliver != null && tabBody != null) {
          return NestedScrollView(
            controller: scrollController,
            headerSliverBuilder: (context, _) => [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16 + inset, 16, 16 + inset, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: headerWidgets,
                  ),
                ),
              ),
              if (inset > 0)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  sliver: pinnedHeaderSliver!,
                )
              else
                pinnedHeaderSliver!,
            ],
            body: tabBody!,
          );
        }
        return ListView(
          controller: scrollController,
          padding: EdgeInsets.fromLTRB(16 + inset, 16, 16 + inset, 100),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...headerWidgets,
                ...?children,
              ],
            ),
          ],
        );
      },
    );
  }

  List<Widget> _buildHeaderWidgets(BuildContext context) => [
        AdminScreenHeader(
          title: title,
          help: help,
          padding: const EdgeInsets.only(bottom: 12),
        ),
        ?leadingBanner,
        if (updatedAt != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              context.tr('updatedBy', {
                't': ltrIsolate(fmtDateTime(updatedAt!)),
                'u': ltrIsolate(updatedBy),
              }),
              style: TextStyle(color: context.pal.muted, fontSize: 12),
            ),
          ),
        if (canRevert && onRevert != null) _buildRevertRow(context),
        if (draftHelper != null && draftHelper!.hasPendingDraft)
          AdminDraftRestoreBanner(
            enabled: !saving && !reverting && !busy,
            confirmOverwrite: dirty,
            actionGuard: actionGuard,
            onRestore: draftHelper!.restorePending,
            onDiscard: draftHelper!.discardPending,
          ),
        if (draftHelper != null && draftHelper!.hasSaveWarning)
          AdminDraftSaveWarningBanner(
            onDismiss: draftHelper!.dismissSaveWarning,
          ),
        if (summaryErrors.isNotEmpty && onSelectError != null)
          AdminErrorSummaryBanner(
            errors: summaryErrors,
            onSelect: onSelectError!,
          ),
      ];

  Widget _buildRevertRow(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('editor-revert-last-save'),
              onPressed: (saving || reverting || busy) ? null : onRevert,
              icon: reverting
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.settings_backup_restore_rounded),
              label: Text(context.tr(reverting ? 'reverting' : 'revertLastSave')),
            ),
          ],
        ),
      );
}
