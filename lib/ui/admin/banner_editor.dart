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
import 'admin_schedule_boundaries.dart' show SeasonPresetBoundaryTimer;
import 'admin_section_card.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'features_doc_shell.dart';
import 'features_editor_shared.dart';
import 'save_diff.dart';
import 'state_switch.dart';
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

typedef BannerTargetsSnapshot = ({
  List<LinkTarget> targets,
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
});

class _BannerScreenState extends State<BannerScreen> {
  List<CustomPage> _pages = const [];
  List<CustomCategory> _categories = const [];
  List<CategoryEntry> _entries = const [];
  bool _targetsLoaded = false;
  bool _pagesOk = false;
  bool _catsOk = false;
  bool _entriesOk = false;
  int _targetLoadGen = 0;

  late final SeasonPresetBoundaryTimer _presetBoundaryTimer = SeasonPresetBoundaryTimer(
    onBoundary: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _loadTargets();
  }

  @override
  void dispose() {
    _presetBoundaryTimer.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant BannerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _pages = const [];
      _categories = const [];
      _entries = const [];
      _targetsLoaded = false;
      _pagesOk = false;
      _catsOk = false;
      _entriesOk = false;
      _loadTargets();
    }
  }

  BannerTargetsSnapshot _snapshotFor(FeatureSettings effectiveFeatures, DateTime nowUtc) {
    if (!_targetsLoaded) {
      return (
        targets: linkTargets(features: effectiveFeatures, now: nowUtc),
        pageSlugs: null,
        categorySlugs: null,
      );
    }
    final pagesEnabled = effectiveFeatures.enabled(Sections.customPages);
    final sectionsEnabled = effectiveFeatures.enabled(Sections.customSections);
    final index = CustomContentIndex.build(
      pages: pagesEnabled ? _pages : const <CustomPage>[],
      categories: sectionsEnabled ? (_catsOk ? _categories : null) : const <CustomCategory>[],
      entries: sectionsEnabled ? _entries : const <CategoryEntry>[],
      features: effectiveFeatures,
      now: nowUtc,
    );
    return (
      targets: linkTargets(
        pages: [
          for (final p in index.pages) (slug: p.slug, titleAr: p.titleAr, titleEn: p.titleEn),
        ],
        categories: [
          for (final c in index.nonEmptyCategories) (slug: c.slug, titleAr: c.nameAr, titleEn: c.nameEn),
        ],
        features: effectiveFeatures,
        now: nowUtc,
      ),
      pageSlugs: pagesEnabled && _pagesOk ? index.publicPageSlugs : null,
      categorySlugs: sectionsEnabled && _catsOk && _entriesOk && (!pagesEnabled || _pagesOk)
          ? index.publicCategorySlugs
          : null,
    );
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
      final pages = [
        for (final d in results[0])
          if (!isSoftDeleted(d.data)) CustomPage.fromMap(d.id, d.data),
      ];
      final categories = [
        for (final d in results[1])
          if (!isSoftDeleted(d.data)) CustomCategory.fromMap(d.id, d.data),
      ];
      final entries = [
        for (final d in results[2])
          if (!isSoftDeleted(d.data)) CategoryEntry.fromMap(d.id, d.data),
      ];
      setState(() {
        _pages = pages;
        _categories = categories;
        _entries = entries;
        _pagesOk = pagesOk;
        _catsOk = catsOk;
        _entriesOk = entriesOk;
        _targetsLoaded = true;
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
      }) {
        final nowUtc = (widget.now?.call() ?? CairoTime.now()).toUtc();
        _presetBoundaryTimer.sync(initial.seasonPreset, nowUtc);
        final effectiveInitial = initial.effectiveAt(nowUtc);
        final snapshot = _snapshotFor(effectiveInitial, nowUtc);
        return BannerEditor(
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
          targets: snapshot.targets,
          pageSlugs: snapshot.pageSlugs,
          categorySlugs: snapshot.categorySlugs,
          snapshotFeatures: effectiveInitial,
          resolveTargetsSnapshot: _snapshotFor,
          now: widget.now,
          actionGuard: AdminActionGuardScope.maybeOf(context),
        );
      },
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
  final FeatureSettings? snapshotFeatures;
  final BannerTargetsSnapshot Function(FeatureSettings effective, DateTime nowUtc)? resolveTargetsSnapshot;
  final DateTime Function()? now;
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
    this.snapshotFeatures,
    this.resolveTargetsSnapshot,
    this.now,
    this.actionGuard,
    this.draftStore,
    this.draftUid,
  });

  @override
  State<BannerEditor> createState() => BannerEditorState();
}

class BannerEditorState extends State<BannerEditor> with FeaturesEditorMixin<BannerEditor> {
  late FeatureSettings _f = widget.initial;
  late FeatureSettings _savedBaseline = widget.initial;
  late final TextEditingController _bannerAr = TextEditingController(text: _f.bannerAr);
  late final TextEditingController _bannerEn = TextEditingController(text: _f.bannerEn);
  late final TextEditingController _bannerLink = TextEditingController(text: _f.bannerLink);
  final _bannerArKey = GlobalKey();
  final _bannerEnKey = GlobalKey();
  final _bannerLinkKey = GlobalKey();
  final _bannerArFocus = FocusNode();
  final _bannerEnFocus = FocusNode();
  final _bannerLinkFocus = FocusNode();
  bool? _previewArabic;
  late final AdminFormDraftHelper _draftHelper;
  FeatureSettings? _snapshotEffective;
  ({List<LinkTarget>? targets, Set<String>? pageSlugs, Set<String>? categorySlugs})? _liveSnapshot;
  late final SeasonPresetBoundaryTimer _presetBoundaryTimer = SeasonPresetBoundaryTimer(
    onBoundary: () {
      if (!mounted) return;
      setState(() => _liveSnapshot = null);
      _syncPresetBoundaryTimer();
    },
  );

  DateTime _nowUtc() => (widget.now?.call() ?? CairoTime.now()).toUtc();

  void _syncPresetBoundaryTimer() {
    _presetBoundaryTimer.sync(_f.seasonPreset, _nowUtc());
  }

  @override
  AdminActionGuard? get externalActionGuard => widget.actionGuard;

  @override
  VoidCallback? get onEditorClean => widget.onClean;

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
    showErrorSummary = false;
    dirty = _computeDirty(_f);
  }

  @override
  void initState() {
    super.initState();
    _snapshotEffective = widget.snapshotFeatures;
    _syncPresetBoundaryTimer();
    _draftHelper = AdminFormDraftHelper(
      formId: 'banner_editor',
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
  void didUpdateWidget(covariant BannerEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snapshotFeatures != oldWidget.snapshotFeatures ||
        widget.targets != oldWidget.targets ||
        widget.pageSlugs != oldWidget.pageSlugs ||
        widget.categorySlugs != oldWidget.categorySlugs ||
        widget.resolveTargetsSnapshot != oldWidget.resolveTargetsSnapshot) {
      _snapshotEffective = widget.snapshotFeatures;
      _liveSnapshot = null;
    }
    if (widget.now != oldWidget.now) {
      _syncPresetBoundaryTimer();
    }
  }

  @override
  void clearDraft() => _draftHelper.clear();

  @override
  void dispose() {
    _presetBoundaryTimer.cancel();
    _bannerArFocus.dispose();
    _bannerEnFocus.dispose();
    _bannerLinkFocus.dispose();
    _draftHelper.dispose();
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
      bannerLink: normalizeUrlInput(_bannerLink.text),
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
    final link = normalizeUrlInput(_bannerLink.text);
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

  void _set(FeatureSettings next) {
    final wasDirty = dirty;
    setState(() {
      _f = next;
      dirty = _computeDirty(next);
      if (showErrorSummary && _collectErrors(context).isEmpty) showErrorSummary = false;
    });
    _syncPresetBoundaryTimer();
    _draftHelper.scheduleSave();
    if (wasDirty && !dirty && !saving) {
      widget.onClean?.call();
    }
  }

  void _onTextChanged(String _) {
    final nextDirty = _computeDirty(_f);
    final becameClean = dirty && !nextDirty;
    setState(() {
      dirty = nextDirty;
      if (showErrorSummary && _collectErrors(context).isEmpty) showErrorSummary = false;
    });
    _draftHelper.scheduleSave();
    if (becameClean && !saving) {
      widget.onClean?.call();
    }
  }

  static bool _sameBannerRouteFlags(FeatureSettings a, FeatureSettings b) {
    for (final s in Sections.all) {
      if (a.enabled(s) != b.enabled(s)) return false;
    }
    return a.aboutMilestones == b.aboutMilestones && a.pushSettings.enabled == b.pushSettings.enabled;
  }

  ({List<LinkTarget>? targets, Set<String>? pageSlugs, Set<String>? categorySlugs}) _currentSnapshot(
    FeatureSettings effective,
    DateTime nowUtc,
  ) {
    final resolver = widget.resolveTargetsSnapshot;
    final baseline = _liveSnapshot != null ? _snapshotEffective : widget.snapshotFeatures;
    if (resolver != null && (baseline == null || !_sameBannerRouteFlags(effective, baseline))) {
      final next = resolver(effective, nowUtc);
      _snapshotEffective = effective;
      _liveSnapshot = next;
      return next;
    }
    if (_liveSnapshot != null) return _liveSnapshot!;
    return (
      targets: widget.targets,
      pageSlugs: widget.pageSlugs,
      categorySlugs: widget.categorySlugs,
    );
  }

  List<LinkTarget> get _linkTargets {
    final nowUtc = _nowUtc();
    final effective = _f.effectiveAt(nowUtc);
    final snap = _currentSnapshot(effective, nowUtc);
    return [
      for (final t in snap.targets ?? builtInLinkTargets)
        if (effective.routeEnabled(t.path)) t,
    ];
  }

  Future<void> _pickLink() => actionGuard.runExclusive(() async {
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

  Future<void> _save() => saveEdits(
        FeaturesEditorSaveConfig(
          collectErrors: _collectErrors,
          buildDiff: (context, collected) => buildFeaturesSaveDiffRows(
            _savedBaseline,
            collected,
            isAr: context.isAr,
            tr: context.tr,
          ),
          performSave: (collected) => widget.onSave(collected),
          onSaveSuccess: (collected) {
            _f = collected;
            _savedBaseline = collected;
            dirty = false;
            _syncPresetBoundaryTimer();
          },
        ),
      );

  @override
  void applyFormReset() {
    _f = _savedBaseline;
    _bannerAr.text = _savedBaseline.bannerAr;
    _bannerEn.text = _savedBaseline.bannerEn;
    _bannerLink.text = _savedBaseline.bannerLink;
    _syncPresetBoundaryTimer();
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
      title: context.tr('topBannerTitle'),
      help: context.tr('help_banner'),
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
      children: [_buildBannerCard(context)],
    );
  }

  Widget _buildBannerCard(BuildContext context) => AdminSectionCard(
        title: context.tr('announcementBanner'),
        icon: Icons.announcement_outlined,
        children: [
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
          _buildBannerLinkField(context),
          ?_disabledLinkNotice(context),
          _buildMobilePreview(context),
        ],
      );

  Widget _buildBannerLinkField(BuildContext context) => KeyedSubtree(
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
              final s = normalizeUrlInput(v ?? '');
              if (s.length > 500) return context.tr('tooLong');
              if (s.isNotEmpty && !isValidUrl(s, allowPath: true, publicRouteOnly: true)) {
                return context.tr('invalidPublicUrl');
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
      );

  bool _effectivePreviewArabic(BuildContext context) {
    if (!_f.englishEnabled) return true;
    return _previewArabic ?? context.isAr;
  }

  bool _hasDisabledBannerRoute(FeatureSettings collected) {
    final norm = normalizeUrlInput(collected.bannerLink);
    if (norm.isEmpty || !isInternalAppLink(norm)) return false;
    final canon = canonicalRoute(norm);
    if (canon == null) return true;
    final nowUtc = _nowUtc();
    final effective = collected.effectiveAt(nowUtc);
    final snap = _currentSnapshot(effective, nowUtc);
    return !effective.routeEnabled(canon) ||
        resolvePublicLink(
              norm,
              features: effective,
              pageSlugs: snap.pageSlugs,
              categorySlugs: snap.categorySlugs,
            ) ==
            null;
  }

  List<String> _bannerShareWarnings(BuildContext context, FeatureSettings collected) => [
        if (dirty) context.tr('bannerWaWarnUnsaved'),
        if (!collected.bannerEnabled) context.tr('bannerWaWarnDisabled'),
        if (collected.homeHidden.contains(HomeBlocks.banner)) context.tr('bannerWaWarnHiddenInHome'),
        if (_hasDisabledBannerRoute(collected)) context.tr('bannerWaWarnDisabledRoute'),
      ];

  bool _hasValidPreviewLink(FeatureSettings collected) {
    final link = collected.bannerLink;
    if (link.isEmpty || link.length > 500) return false;
    if (!isValidUrl(link, allowPath: true, publicRouteOnly: true)) return false;
    final nowUtc = _nowUtc();
    final effective = collected.effectiveAt(nowUtc);
    final snap = _currentSnapshot(effective, nowUtc);
    return resolvePublicLink(
          link,
          features: effective,
          pageSlugs: snap.pageSlugs,
          categorySlugs: snap.categorySlugs,
        ) !=
        null;
  }

  Widget _buildMobilePreview(BuildContext context) {
    final collected = collect();
    final warnings = _bannerShareWarnings(context, collected);
    return _BannerMobilePreview(
      state: _BannerPreviewState(
        features: collected,
        previewArabic: _effectivePreviewArabic(context),
        hasWarnings: warnings.isNotEmpty,
        hasValidLink: _hasValidPreviewLink(collected),
        busy: actionGuard.isBusy,
      ),
      onPreviewArabicChanged: (arabic) => setState(() => _previewArabic = arabic),
      onShareWhatsApp: _openWhatsAppShare,
    );
  }

  Future<void> _openWhatsAppShare() => actionGuard.runExclusive(() async {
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
    final norm = normalizeUrlInput(_bannerLink.text);
    final canon = canonicalRoute(norm);
    if (canon == null) return null;
    final nowUtc = _nowUtc();
    final effective = _f.effectiveAt(nowUtc);
    if (!effective.routeEnabled(canon)) {
      return _inlineNotice(
        context,
        key: const ValueKey('banner-link-disabled-route'),
        message: context.tr('bannerLinkDisabledRoute'),
      );
    }
    final snap = _currentSnapshot(effective, nowUtc);
    final resolved = resolvePublicLink(
      norm,
      features: effective,
      pageSlugs: snap.pageSlugs,
      categorySlugs: snap.categorySlugs,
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
  final bool hasValidLink;
  final bool busy;

  const _BannerPreviewState({
    required this.features,
    required this.previewArabic,
    required this.hasWarnings,
    required this.hasValidLink,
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
    final hasLink = state.hasValidLink;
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
                      child: Localizations.override(
                        context: context,
                        locale: Locale(previewArabic ? 'ar' : 'en'),
                        child: Builder(
                          builder: (previewCtx) => Text(
                            previewCtx.tr('learnMore'),
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.primary),
                          ),
                        ),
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
