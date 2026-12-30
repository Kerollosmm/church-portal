import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart';
import '../../domain/features.dart';
import '../../domain/models.dart' show isSoftDeleted;
import '../../domain/revisions.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_form_draft.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'features_doc_shell.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';
import 'whatsapp_share_sheet.dart';

/// Top announcement banner screen (`settings/features` banner keys only).
class BannerScreen extends StatefulWidget {
  final AdminBackend repo;
  final bool isOwner;
  final void Function(String sectionId)? onOpen;
  final DateTime Function()? now;

  const BannerScreen({
    super.key,
    required this.repo,
    this.isOwner = true,
    this.onOpen,
    this.now,
  });

  @override
  State<BannerScreen> createState() => _BannerScreenState();
}

class _BannerScreenState extends State<BannerScreen> {
  List<LinkTarget> _targets = builtInLinkTargets;
  Set<String>? _pageSlugs;
  Set<String>? _categorySlugs;
  int _targetLoadGen = 0;

  @override
  void initState() {
    super.initState();
    _loadTargets();
  }

  @override
  void didUpdateWidget(covariant BannerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _targets = builtInLinkTargets;
      _pageSlugs = null;
      _categorySlugs = null;
      _loadTargets();
    }
  }

  Future<void> _loadTargets() async {
    final repo = widget.repo;
    final gen = ++_targetLoadGen;
    try {
      var pagesOk = true;
      var catsOk = true;
      var entriesOk = true;
      final results = await Future.wait([
        repo.getActiveOnce('pages').catchError((_) {
          pagesOk = false;
          return const <AdminDoc>[];
        }),
        repo.getActiveOnce('categories').catchError((_) {
          catsOk = false;
          return const <AdminDoc>[];
        }),
        repo.getActiveOnce('entries').catchError((_) {
          entriesOk = false;
          return const <AdminDoc>[];
        }),
      ]);
      if (!mounted || gen != _targetLoadGen || widget.repo != repo) return;
      final nowUtc = (widget.now?.call() ?? CairoTime.now()).toUtc();
      final index = CustomContentIndex.build(
        pages: [
          for (final d in results[0])
            if (!isSoftDeleted(d.data)) CustomPage.fromMap(d.id, d.data),
        ],
        categories: [
          for (final d in results[1])
            if (!isSoftDeleted(d.data)) CustomCategory.fromMap(d.id, d.data),
        ],
        entries: [
          for (final d in results[2])
            if (!isSoftDeleted(d.data)) CategoryEntry.fromMap(d.id, d.data),
        ],
        now: nowUtc,
      );
      final next = linkTargets(
        pages: [
          for (final p in index.pages) (slug: p.slug, titleAr: p.titleAr, titleEn: p.titleEn),
        ],
        categories: [
          for (final c in index.nonEmptyCategories) (slug: c.slug, titleAr: c.nameAr, titleEn: c.nameEn),
        ],
      );
      setState(() {
        _targets = next;
        _pageSlugs = pagesOk ? index.publicPageSlugs : null;
        _categorySlugs = (catsOk && entriesOk && pagesOk) ? index.publicCategorySlugs : null;
      });
    } catch (_) {
      // Best-effort: keep built-in link targets if pages/categories/entries fail.
    }
  }

  @override
  Widget build(BuildContext context) {
    return FeaturesDocShell<BannerEditorState>(
      repo: widget.repo,
      allowedKeys: bannerFeatureRevisionKeys,
      isOwner: widget.isOwner,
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
          BannerEditor(
        key: editorKey,
        initial: initial,
        exists: exists,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        canRevert: canRevert,
        reverting: reverting,
        onRevert: onRevert,
        onSave: onSave,
        onClean: onClean,
        onOpen: widget.onOpen,
        targets: _targets,
        pageSlugs: _pageSlugs,
        categorySlugs: _categorySlugs,
        actionGuard: AdminActionGuardScope.maybeOf(context),
      ),
    );
  }
}

/// Focused form editing `bannerEnabled`, `bannerAr`, `bannerEn`, and `bannerLink`.
class BannerEditor extends StatefulWidget {
  final FeatureSettings initial;
  final bool exists;
  final DateTime? updatedAt;
  final String updatedBy;
  final Future<void> Function(FeatureSettings) onSave;
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;
  final VoidCallback? onClean;
  final void Function(String sectionId)? onOpen;
  final List<LinkTarget>? targets;
  final Set<String>? pageSlugs;
  final Set<String>? categorySlugs;
  final AdminActionGuard? actionGuard;
  final AdminDraftStore? draftStore;
  final String? draftUid;

  const BannerEditor({
    super.key,
    required this.initial,
    required this.onSave,
    this.exists = true,
    this.updatedAt,
    this.updatedBy = '',
    this.canRevert = false,
    this.reverting = false,
    this.onRevert,
    this.onClean,
    this.onOpen,
    this.targets,
    this.pageSlugs,
    this.categorySlugs,
    this.actionGuard,
    this.draftStore,
    this.draftUid,
  });

  @override
  State<BannerEditor> createState() => BannerEditorState();
}

class BannerEditorState extends State<BannerEditor>
    implements FeaturesDomainEditorState, AdminFormDraftClearable {
  late FeatureSettings _f = widget.initial;
  late FeatureSettings _savedBaseline = widget.initial;
  late final TextEditingController _bannerAr = TextEditingController(text: _f.bannerAr);
  late final TextEditingController _bannerEn = TextEditingController(text: _f.bannerEn);
  late final TextEditingController _bannerLink = TextEditingController(text: _f.bannerLink);
  final _formKey = GlobalKey<FormState>();
  final _scroll = ScrollController();
  final _bannerArKey = GlobalKey();
  final _bannerEnKey = GlobalKey();
  final _bannerLinkKey = GlobalKey();
  final _bannerArFocus = FocusNode();
  final _bannerEnFocus = FocusNode();
  final _bannerLinkFocus = FocusNode();
  bool _dirty = false;
  bool _saving = false;
  bool _pendingReset = false;
  bool _showErrorSummary = false;
  bool? _previewArabic;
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
    final c = collect();
    return <String, dynamic>{
      'bannerEnabled': c.bannerEnabled,
      'bannerAr': c.bannerAr,
      'bannerEn': c.bannerEn,
      'bannerLink': c.bannerLink,
    };
  }

  void _applyRestoredDraft(Map<String, dynamic> values) {
    final restored = _f.copyWith(
      bannerEnabled: values['bannerEnabled'] is bool ? values['bannerEnabled'] as bool : _f.bannerEnabled,
      bannerAr: values['bannerAr'] is String ? values['bannerAr'] as String : _f.bannerAr,
      bannerEn: values['bannerEn'] is String ? values['bannerEn'] as String : _f.bannerEn,
      bannerLink: values['bannerLink'] is String ? values['bannerLink'] as String : _f.bannerLink,
    );
    _f = restored;
    _bannerAr.text = restored.bannerAr;
    _bannerEn.text = restored.bannerEn;
    _bannerLink.text = restored.bannerLink;
    _showErrorSummary = false;
    _dirty = _computeDirty(_f);
  }

  @override
  void initState() {
    super.initState();
    _bindGuard();
    _draftHelper = AdminFormDraftHelper(
      formId: 'banner_editor',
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
  void didUpdateWidget(covariant BannerEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actionGuard != oldWidget.actionGuard) {
      _bindGuard();
    }
  }

  @override
  bool get dirty => _dirty;

  @override
  bool get saving => _saving;

  @override
  void clearDraft() => _draftHelper.clear();

  @override
  void dispose() {
    _scroll.dispose();
    _bannerArFocus.dispose();
    _bannerEnFocus.dispose();
    _bannerLinkFocus.dispose();
    _draftHelper.dispose();
    _listenedGuard?.removeListener(_onGuardChanged);
    _ownedGuard?.dispose();
    _bannerAr.dispose();
    _bannerEn.dispose();
    _bannerLink.dispose();
    super.dispose();
  }

  FeatureSettings _collectFrom(FeatureSettings base) {
    final baseEn = base.englishEnabled ? null : _savedBaseline;
    return base.copyWith(
      bannerAr: _bannerAr.text.trim(),
      bannerEn: baseEn != null ? baseEn.bannerEn : _bannerEn.text.trim(),
      bannerLink: _bannerLink.text.trim(),
    );
  }

  @override
  FeatureSettings collect() => _collectFrom(_f);

  bool _computeDirty(FeatureSettings current) =>
      !sameValue(_collectFrom(current).toMap(), _savedBaseline.toMap());

  List<AdminFormErrorItem> _collectErrors(BuildContext context) {
    final errors = <AdminFormErrorItem>[];
    if (_bannerAr.text.trim().length > 500) {
      errors.add(AdminFormErrorItem(
        id: 'bannerAr',
        label: context.tr('bannerAr'),
        targetKey: _bannerArKey,
        focusNode: _bannerArFocus,
      ));
    }
    if (_f.englishEnabled && _bannerEn.text.trim().length > 500) {
      errors.add(AdminFormErrorItem(
        id: 'bannerEn',
        label: context.tr('bannerEn'),
        targetKey: _bannerEnKey,
        focusNode: _bannerEnFocus,
      ));
    }
    final link = _bannerLink.text.trim();
    if (link.length > 500 || (link.isNotEmpty && !isValidUrl(link, allowPath: true, publicRouteOnly: true))) {
      errors.add(AdminFormErrorItem(
        id: 'bannerLink',
        label: context.tr('bannerLink'),
        targetKey: _bannerLinkKey,
        focusNode: _bannerLinkFocus,
      ));
    }
    return errors;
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
      if (_showErrorSummary && _collectErrors(context).isEmpty) _showErrorSummary = false;
    });
    _draftHelper.scheduleSave();
    if (wasDirty && !_dirty && !_saving) {
      widget.onClean?.call();
    }
  }

  void _onTextChanged(String _) {
    final nextDirty = _computeDirty(_f);
    final becameClean = _dirty && !nextDirty;
    setState(() {
      _dirty = nextDirty;
      if (_showErrorSummary && _collectErrors(context).isEmpty) _showErrorSummary = false;
    });
    _draftHelper.scheduleSave();
    if (becameClean && !_saving) {
      widget.onClean?.call();
    }
  }

  List<LinkTarget> get _linkTargets => widget.targets ?? builtInLinkTargets;

  Future<void> _pickLink() => _guard.runExclusive(() async {
        final picked = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text(context.tr('linkPickTitle')),
            children: [
              for (final t in _linkTargets)
                SimpleDialogOption(
                  key: ValueKey('linkTarget-${t.path}'),
                  onPressed: () => Navigator.pop(ctx, t.path),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(context.pick(t.labelAr, t.labelEn), style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(t.path, textDirection: TextDirection.ltr, style: TextStyle(fontSize: 12, color: context.pal.muted)),
                  ]),
                ),
            ],
          ),
        );
        if (picked == null || !mounted) return;
        _bannerLink.text = picked;
        _onTextChanged(picked);
      });

  Future<void> _save() => _guard.runExclusive(() async {
        if (_saving) return;
        final errors = _collectErrors(context);
        final valid = _formKey.currentState!.validate();
        if (!valid || errors.isNotEmpty) {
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
          messenger.showSnackBar(SnackBar(content: Text(ok)));
          if (mounted) {
            setState(() {
              _f = collected;
              _savedBaseline = collected;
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
      _bannerAr.text = _savedBaseline.bannerAr;
      _bannerEn.text = _savedBaseline.bannerEn;
      _bannerLink.text = _savedBaseline.bannerLink;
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
                    title: context.tr('topBannerTitle'),
                    help: context.tr('help_banner'),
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
                  Card(
                    margin: const EdgeInsets.only(bottom: 14),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Icon(Icons.announcement_outlined, color: context.pal.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.tr('announcementBanner'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: context.pal.primary,
                                ),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          AdminStateSwitch(
                            key: const ValueKey('features-bannerEnabled'),
                            contentPadding: const EdgeInsetsDirectional.only(start: 4),
                            title: Text(context.tr('showBanner')),
                            value: _f.bannerEnabled,
                            onLabel: context.tr('switch_visible'),
                            offLabel: context.tr('switch_hidden'),
                            onChanged: (v) => _set(_f.copyWith(bannerEnabled: v)),
                          ),
                          ?_bannerConflictNotice(context),
                          KeyedSubtree(
                            key: _bannerArKey,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: TextFormField(
                                key: const ValueKey('features-bannerAr'),
                                controller: _bannerAr,
                                focusNode: _bannerArFocus,
                                onChanged: _onTextChanged,
                                autovalidateMode: AutovalidateMode.onUserInteraction,
                                validator: (v) => (v ?? '').trim().length > 500 ? context.tr('tooLong') : null,
                                decoration: InputDecoration(labelText: context.tr('bannerAr')),
                              ),
                            ),
                          ),
                          if (_f.englishEnabled)
                            KeyedSubtree(
                              key: _bannerEnKey,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: TextFormField(
                                  key: const ValueKey('features-bannerEn'),
                                  controller: _bannerEn,
                                  focusNode: _bannerEnFocus,
                                  onChanged: _onTextChanged,
                                  textDirection: TextDirection.ltr,
                                  autovalidateMode: AutovalidateMode.onUserInteraction,
                                  validator: (v) => (v ?? '').trim().length > 500 ? context.tr('tooLong') : null,
                                  decoration: InputDecoration(labelText: context.tr('bannerEn')),
                                ),
                              ),
                            ),
                          KeyedSubtree(
                            key: _bannerLinkKey,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: TextFormField(
                                key: const ValueKey('features-bannerLink'),
                                controller: _bannerLink,
                                focusNode: _bannerLinkFocus,
                                onChanged: _onTextChanged,
                                textDirection: TextDirection.ltr,
                                autovalidateMode: AutovalidateMode.onUserInteraction,
                                validator: (v) {
                                  final s = (v ?? '').trim();
                                  if (s.length > 500) return context.tr('tooLong');
                                  if (s.isNotEmpty && !isValidUrl(s, allowPath: true, publicRouteOnly: true)) {
                                    return context.tr('invalidUrl');
                                  }
                                  return null;
                                },
                                decoration: InputDecoration(
                                  labelText: context.tr('bannerLink'),
                                  hintText: '/mass-schedule  /  https://…',
                                  suffixIcon: _linkTargets.isEmpty
                                      ? null
                                      : IconButton(
                                          key: const ValueKey('linkPick-bannerLink'),
                                          tooltip: context.tr('linkPick'),
                                          icon: const Icon(Icons.link_rounded),
                                          onPressed: _pickLink,
                                        ),
                                ),
                              ),
                            ),
                          ),
                          ?_disabledLinkNotice(context),
                          _buildMobilePreview(context),
                        ],
                      ),
                    ),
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

  bool _effectivePreviewArabic(BuildContext context) {
    if (!_f.englishEnabled) return true;
    return _previewArabic ?? context.isAr;
  }

  bool _hasDisabledBannerRoute(FeatureSettings collected) {
    final canon = canonicalRoute(collected.bannerLink);
    return canon != null && !collected.routeEnabled(canon);
  }

  List<String> _bannerShareWarnings(BuildContext context, FeatureSettings collected) => [
        if (_dirty) context.tr('bannerWaWarnUnsaved'),
        if (!collected.bannerEnabled) context.tr('bannerWaWarnDisabled'),
        if (collected.homeHidden.contains(HomeBlocks.banner)) context.tr('bannerWaWarnHiddenInHome'),
        if (_hasDisabledBannerRoute(collected)) context.tr('bannerWaWarnDisabledRoute'),
      ];

  Widget _buildMobilePreview(BuildContext context) {
    final collected = collect();
    final warnings = _bannerShareWarnings(context, collected);
    return _BannerMobilePreview(
      state: _BannerPreviewState(
        features: collected,
        previewArabic: _effectivePreviewArabic(context),
        hasWarnings: warnings.isNotEmpty,
        busy: _guard.isBusy,
      ),
      onPreviewArabicChanged: (arabic) => setState(() => _previewArabic = arabic),
      onShareWhatsApp: _openWhatsAppShare,
    );
  }

  Future<void> _openWhatsAppShare() => _guard.runExclusive(() async {
        final collected = collect();
        final initialArabic = _effectivePreviewArabic(context);
        final initialText = formatBannerWhatsAppMessage(collected, arabic: initialArabic);
        if (initialText.isEmpty) return;
        final warnings = _bannerShareWarnings(context, collected);
        await showAdminWhatsAppShareSheet(
          context,
          features: collected,
          options: AdminWhatsAppShareOptions(
            initialArabic: initialArabic,
            warnings: warnings,
            messageBuilder: (arabic) => formatBannerWhatsAppMessage(collected, arabic: arabic),
          ),
        );
      });

  Widget? _bannerConflictNotice(BuildContext context) {
    final conflict = bannerEditorConflict(_f, bannerAr: _bannerAr.text, bannerEn: _bannerEn.text);
    if (conflict == null) return null;
    final isHidden = conflict == BannerConflict.hiddenInHomeLayout;
    return _inlineNotice(
      context,
      key: const ValueKey('banner-visibility-conflict'),
      message: context.tr(isHidden ? 'bannerHiddenInHomeNotice' : 'bannerEmptyTextNotice'),
      action: (isHidden && widget.onOpen != null)
          ? TextButton(
              key: const ValueKey('banner-open-features-btn'),
              onPressed: () => widget.onOpen!.call('features'),
              child: Text(context.tr('openHomeLayout')),
            )
          : null,
    );
  }

  Widget? _disabledLinkNotice(BuildContext context) {
    final raw = _bannerLink.text;
    final canon = canonicalRoute(raw);
    if (canon == null) return null;
    if (!_f.routeEnabled(canon)) {
      return _inlineNotice(
        context,
        key: const ValueKey('banner-link-disabled-route'),
        message: context.tr('bannerLinkDisabledRoute'),
      );
    }
    final resolved = resolvePublicLink(
      raw,
      features: _f,
      pageSlugs: widget.pageSlugs,
      categorySlugs: widget.categorySlugs,
    );
    if (resolved != null) return null;
    final key = canon.startsWith('/section/') ? 'bannerLinkUnavailableSection' : 'bannerLinkUnavailablePage';
    return _inlineNotice(
      context,
      key: const ValueKey('banner-link-unavailable-target'),
      message: context.tr(key),
    );
  }

  Widget _inlineNotice(BuildContext context, {required Key key, required String message, Widget? action}) => Container(
        key: key,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: context.pal.alertGround,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.pal.alert.withValues(alpha: 0.35)),
        ),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          Icon(Icons.info_outline_rounded, size: 18, color: context.pal.alert),
          Text(message, style: TextStyle(color: context.pal.alert, fontSize: 13, fontWeight: FontWeight.w600)),
          ?action,
        ]),
      );
}

class _BannerPreviewState {
  final FeatureSettings features;
  final bool previewArabic;
  final bool hasWarnings;
  final bool busy;

  const _BannerPreviewState({
    required this.features,
    required this.previewArabic,
    required this.hasWarnings,
    required this.busy,
  });
}

class _BannerMobilePreview extends StatelessWidget {
  final _BannerPreviewState state;
  final ValueChanged<bool> onPreviewArabicChanged;
  final VoidCallback onShareWhatsApp;

  const _BannerMobilePreview({
    required this.state,
    required this.onPreviewArabicChanged,
    required this.onShareWhatsApp,
  });

  Widget? _visibilityBadge(BuildContext context) {
    final features = state.features;
    if (!features.bannerEnabled) {
      return _statusTag(context, const ValueKey('banner-preview-hidden-tag'), context.tr('previewHiddenTag'));
    }
    if (bannerEditorConflict(features) == BannerConflict.hiddenInHomeLayout) {
      return _statusTag(
        context,
        const ValueKey('banner-preview-hidden-home-tag'),
        context.tr('bannerPreviewHiddenInHomeTag'),
      );
    }
    return null;
  }

  Widget _statusTag(BuildContext context, Key key, String label) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: context.pal.alertGround,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.alert),
        ),
      );

  Widget _langChip(BuildContext context, {required bool arabic}) => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: ChoiceChip(
          key: Key(arabic ? 'banner-preview-lang-ar' : 'banner-preview-lang-en'),
          label: Text(context.tr(arabic ? 'bannerPreviewLangAr' : 'bannerPreviewLangEn')),
          selected: state.previewArabic == arabic,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: (_) => onPreviewArabicChanged(arabic),
        ),
      );

  Widget _previewCard(BuildContext context, String text) {
    final pal = context.pal;
    final previewArabic = state.previewArabic;
    final empty = text.isEmpty;
    final hasLink = state.features.bannerLink.trim().isNotEmpty;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Directionality(
          textDirection: previewArabic ? TextDirection.rtl : TextDirection.ltr,
          child: Container(
            key: const ValueKey('banner-mobile-preview'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: pal.ornament.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(kBannerRadius),
              border: Border.all(color: pal.ornament.withValues(alpha: 0.6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.campaign_outlined, color: pal.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        empty ? context.tr('bannerPreviewEmpty') : text,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          height: 1.5,
                          color: empty ? pal.muted : pal.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hasLink)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        previewArabic ? 'اعرف المزيد' : 'Learn more',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.primary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _shareActions(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OutlinedButton.icon(
              key: const Key('banner-copy-whatsapp'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: state.busy ? null : onShareWhatsApp,
              icon: const Icon(Icons.share_outlined, size: 18),
              label: Text(context.tr('bannerWaShare')),
            ),
            if (state.hasWarnings)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  context.tr('bannerWaWarnInlineHint'),
                  key: const ValueKey('banner-wa-warning-hint'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.pal.alert),
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final features = state.features;
    final text = pickBilingual(features.bannerAr, features.bannerEn, isAr: state.previewArabic);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                context.tr('mobilePreviewTitle'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: context.pal.muted),
              ),
              ?_visibilityBadge(context),
            ],
          ),
          if (features.englishEnabled)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  _langChip(context, arabic: true),
                  _langChip(context, arabic: false),
                ],
              ),
            ),
          const SizedBox(height: 6),
          _previewCard(context, text),
          if (text.isNotEmpty) _shareActions(context),
        ],
      ),
    );
  }
}
