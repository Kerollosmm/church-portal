import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/media_url.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/cairo_time.dart';
import '../../domain/daily_verse.dart';
import '../../domain/features.dart';
import '../../domain/media.dart' show isRelativeMediaPath;
import '../../domain/revisions.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_form_draft.dart';
import 'admin_schedule_boundaries.dart' show SeasonPresetBoundaryTimer;
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'admin_visibility_ui.dart';
import 'confirm_named.dart';
import 'features_doc_shell.dart';
import 'features_home_anchors.dart';
import 'responsive_layout.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';

/// Section on/off switches, home layout, unified Hero (including `heroImageUrl`
/// from `settings/church`), daily verse, page headers, and footer.
class FeaturesScreen extends StatefulWidget {
  final AdminBackend repo;

  /// Kept for backward compatibility; themes now live in `AppearanceScreen`.
  final List<String> activeSeasonKeys;

  /// Owner-only controls such as toggling the English version (P2-27b).
  final bool isOwner;

  /// Optional admin navigation callback (e.g., to open `'banner'`, `'today'`, `'pages'`).
  final void Function(String sectionId)? onOpen;

  /// Optional clock override for deterministic tests.
  final DateTime Function()? now;

  const FeaturesScreen({
    super.key,
    required this.repo,
    this.activeSeasonKeys = const [],
    this.isOwner = true,
    this.onOpen,
    this.now,
  });

  @override
  State<FeaturesScreen> createState() => _FeaturesScreenState();
}

class _FeaturesScreenState extends State<FeaturesScreen> {
  StreamSubscription<AdminDoc?>? _churchSub;
  AdminDoc? _churchDoc;
  AdminDoc? _latestChurchDoc;
  bool _churchLoaded = false;
  GlobalKey<FeaturesEditorState>? _editorKey;

  bool get _editorLocked {
    final editor = _editorKey?.currentState;
    return (editor?.dirty ?? false) || (editor?.saving ?? false);
  }

  @override
  void initState() {
    super.initState();
    _subscribeChurch();
  }

  void _subscribeChurch() {
    _churchSub?.cancel();
    _churchSub = widget.repo.watchDoc('settings/church').listen(
      (doc) {
        if (!mounted) return;
        _latestChurchDoc = doc;
        _churchLoaded = true;
        if (!_editorLocked) {
          setState(() => _churchDoc = doc);
        }
      },
      onError: (_) {
        // Best effort: never block editing settings/features if church stream fails.
      },
    );
  }

  void _reconcileChurchDoc() {
    if (!mounted || !_churchLoaded || _editorLocked) return;
    if (!identical(_churchDoc, _latestChurchDoc)) {
      setState(() => _churchDoc = _latestChurchDoc);
    }
  }

  @override
  void didUpdateWidget(covariant FeaturesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _churchDoc = null;
      _latestChurchDoc = null;
      _churchLoaded = false;
      _subscribeChurch();
    }
  }

  @override
  void dispose() {
    _churchSub?.cancel();
    super.dispose();
  }

  Future<void> _saveHeroImageUrl(String heroImageUrl) async {
    final normalizedHero = normalizeImageUrlInput(heroImageUrl);
    final preChurch = _churchDoc;
    AdminRevision? nextRev;
    if (preChurch != null) {
      final beforeMap = Map<String, dynamic>.from(preChurch.data);
      final afterMap = {...beforeMap, 'heroImageUrl': normalizedHero};
      nextRev = buildRevisionPayload(
        'settings',
        'church',
        beforeMap,
        afterMap,
        savedBy: widget.repo.actor,
      );
    }
    final res = await widget.repo.saveFreshWithRevision(
      'settings/church',
      [{'heroImageUrl': normalizedHero}],
      expectedUpdatedAt: preChurch?.updatedAt,
      allowCreate: preChurch == null,
      revision: nextRev,
    );
    final expected = res.updatedAt;
    if (mounted && _churchDoc?.updatedAt == preChurch?.updatedAt) {
      final nextChurch = AdminDoc(
        preChurch?.id ?? 'church',
        {
          ...?preChurch?.data,
          'heroImageUrl': normalizedHero,
          'updatedAt': ?expected,
        },
      );
      setState(() {
        _churchDoc = nextChurch;
        if (_latestChurchDoc == null || _latestChurchDoc?.updatedAt == preChurch?.updatedAt) {
          _latestChurchDoc = nextChurch;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FeaturesDocShell<FeaturesEditorState>(
      repo: widget.repo,
      allowedKeys: sectionsAndHomeRevisionKeys,
      isOwner: widget.isOwner,
      onRetry: _subscribeChurch,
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
        if (_editorKey != editorKey) {
          _editorKey = editorKey;
          if (_churchLoaded && !identical(_churchDoc, _latestChurchDoc)) {
            _churchDoc = _latestChurchDoc;
          }
        }
        final heroImageUrl = (_churchDoc?.data['heroImageUrl'] is String)
            ? (_churchDoc!.data['heroImageUrl'] as String).trim()
            : '';
        return FeaturesEditor(
          key: editorKey,
          initial: initial,
          initialHeroImageUrl: heroImageUrl,
          exists: exists,
          updatedAt: updatedAt,
          updatedBy: updatedBy,
          isOwner: widget.isOwner,
          canRevert: canRevert,
          reverting: reverting,
          onRevert: onRevert,
          onSave: onSave,
          onSaveHeroImage: _saveHeroImageUrl,
          actionGuard: AdminActionGuardScope.maybeOf(context),
          onClean: () {
            _reconcileChurchDoc();
            onClean();
          },
          onOpen: widget.onOpen,
          now: widget.now,
        );
      },
    );
  }
}

/// Applies contrast auto-correction to custom theme colors (ADR-025) so both
/// Firestore writes and [FeaturesDocShell] own-save echo checks compare the
/// same canonical representation.
FeatureSettings normalizeFeaturesForSave(FeatureSettings next) =>
    next.copyWith(occasions: next.occasions.withReadableCustom());

/// The writes that save [next] over the [stored] settings/features document:
/// everything else first, then `pageHeaders`, `occasions`, and `themeColors`
/// in their own writes when changed.
///
/// When [allowedKeys] is supplied, only keys within that scope that actually
/// changed relative to [stored] are written (and an empty base chunk is
/// omitted), so split screens never clobber keys owned by sibling screens and
/// stay well within Firestore's 1,000-expression rules budget (ADR-020).
List<Map<String, dynamic>> featuresSaveWrites(
  FeatureSettings next,
  Map<String, dynamic>? stored, {
  Set<String>? allowedKeys,
}) {
  // Colour edits are stored auto-corrected for contrast (ADR-025).
  final base = normalizeFeaturesForSave(next).toMap();
  final headers = base.remove('pageHeaders');
  // Occasion themes: their own writes (like pageHeaders), and
  // only once they differ from the default or are already stored.
  final occasions = base.remove('occasions');
  final colors = base.remove('themeColors');
  final storedF = FeatureSettings.fromMap(stored);
  final storedMap = storedF.toMap();

  final allowHeaders = allowedKeys == null || allowedKeys.contains('pageHeaders');
  final allowOccasions = allowedKeys == null || allowedKeys.contains('occasions');
  final allowColors = allowedKeys == null || allowedKeys.contains('themeColors');

  final writeOccasions = allowOccasions &&
      ((stored != null && stored.containsKey('occasions'))
          ? !sameValue(occasions, storedF.occasions.toMap())
          : !sameValue(occasions, OccasionConfig.defaults.toMap()));
  final writeColors = allowColors &&
      ((stored != null && stored.containsKey('themeColors'))
          ? !sameValue(colors, storedF.occasions.colorsToMap())
          : (colors as Map).isNotEmpty);
  // Owner-only switch (P2-27b): never write it when unchanged so editors
  // saving sections/layout do not hit the owner-only rule check.
  if (next.englishEnabled == storedF.englishEnabled) base.remove('englishEnabled');
  // heroMotion (ADR-022) is written only once it differs from the default or
  // is already stored, so saves keep working against rules that predate it.
  if (next.heroMotion && (stored == null || !stored.containsKey('heroMotion'))) base.remove('heroMotion');
  // Same for heroSeasonTint (ADR-050, default on).
  if (next.heroSeasonTint && (stored == null || !stored.containsKey('heroSeasonTint'))) base.remove('heroSeasonTint');
  // Same for heroShowAddress (default off).
  if (!next.heroShowAddress && (stored == null || !stored.containsKey('heroShowAddress'))) {
    base.remove('heroShowAddress');
  }
  // Same for aboutMilestones (ADR-052, default on).
  if (next.aboutMilestones && (stored == null || !stored.containsKey('aboutMilestones'))) {
    base.remove('aboutMilestones');
  }
  // Same for errorReporting (ADR-034, default on; never rewrite when unchanged
  // so concurrent owner toggles in Advanced are not overwritten).
  if (next.errorReporting == storedF.errorReporting) {
    base.remove('errorReporting');
  }
  // Same for imageStyles (ADR-023): nothing to write until a default is set.
  if ((base['imageStyles'] as Map).isEmpty && (stored == null || !stored.containsKey('imageStyles'))) {
    base.remove('imageStyles');
  }
  // Same for dailyVerse: on + daily rotation is the default when missing.
  if (next.dailyVerse.isDefault && (stored == null || !stored.containsKey('dailyVerse'))) base.remove('dailyVerse');

  if (allowedKeys != null) {
    base.removeWhere((k, v) => !allowedKeys.contains(k) || sameValue(v, storedMap[k]));
  }

  final beforeHeaders = storedMap['pageHeaders'];
  final writeHeaders = allowHeaders &&
      (allowedKeys == null
          ? (stored == null || !stored.containsKey('pageHeaders') || !sameValue(headers, beforeHeaders))
          : !sameValue(headers, beforeHeaders));

  return [
    if (allowedKeys == null || base.isNotEmpty) base,
    if (writeHeaders) {'pageHeaders': headers},
    if (writeOccasions) {'occasions': occasions},
    if (writeColors) {'themeColors': colors},
  ];
}

class FeaturesEditor extends StatefulWidget {
  final FeatureSettings initial;
  final String initialHeroImageUrl;
  final bool exists;
  final DateTime? updatedAt;
  final String updatedBy;
  final Future<void> Function(FeatureSettings) onSave;
  final Future<void> Function(String heroImageUrl)? onSaveHeroImage;
  final VoidCallback? onClean;
  final bool isOwner;
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;
  final void Function(String sectionId)? onOpen;
  final AdminActionGuard? actionGuard;
  final AdminDraftStore? draftStore;
  final String? draftUid;
  final DateTime Function()? now;

  const FeaturesEditor({
    super.key,
    required this.initial,
    required this.onSave,
    this.initialHeroImageUrl = '',
    this.onSaveHeroImage,
    this.onClean,
    this.exists = true,
    this.updatedAt,
    this.updatedBy = '',
    this.activeSeasonKeys = const [],
    this.isOwner = true,
    this.canRevert = false,
    this.reverting = false,
    this.onRevert,
    this.onOpen,
    this.actionGuard,
    this.draftStore,
    this.draftUid,
    this.now,
  });

  /// Kept for backward compatibility; themes now live in `AppearanceScreen`.
  final List<String> activeSeasonKeys;

  @override
  State<FeaturesEditor> createState() => FeaturesEditorState();
}

class FeaturesEditorState extends State<FeaturesEditor>
    with SingleTickerProviderStateMixin
    implements FeaturesDomainEditorState, AdminFormDraftClearable {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  int? _pendingValidationTab;
  late FeatureSettings f = widget.initial;
  late String _savedHeroImageUrl = widget.initialHeroImageUrl.trim();
  late final Map<String, TextEditingController> _t = {
    'heroTitleAr': TextEditingController(text: f.heroTitleAr),
    'heroTitleEn': TextEditingController(text: f.heroTitleEn),
    'heroSubtitleAr': TextEditingController(text: f.heroSubtitleAr),
    'heroSubtitleEn': TextEditingController(text: f.heroSubtitleEn),
    'heroImageUrl': TextEditingController(text: _savedHeroImageUrl),
    'footerNoteAr': TextEditingController(text: f.footer.noteAr),
    'footerNoteEn': TextEditingController(text: f.footer.noteEn),
    'verseTextAr': TextEditingController(text: f.dailyVerse.textAr),
    'verseRefAr': TextEditingController(text: f.dailyVerse.refAr),
    'verseTextEn': TextEditingController(text: f.dailyVerse.textEn),
    'verseRefEn': TextEditingController(text: f.dailyVerse.refEn),
  };

  /// Page header / intro inputs: page key -> field -> controller.
  late final Map<String, Map<String, TextEditingController>> _pages = {
    for (final p in CustomizablePages.all)
      p: {
        for (final e in f.pageHeader(p).toMap().entries) e.key: TextEditingController(text: e.value as String),
      },
  };

  /// Max lengths of the page header fields (validPageHeader in firestore.rules).
  static const pageFieldMax = {
    'titleAr': 200, 'titleEn': 200, 'subtitleAr': 300, 'subtitleEn': 300, 'introAr': 1500, 'introEn': 1500, //
  };

  /// Footer note length (validFooter in firestore.rules).
  static const footerNoteMax = 500;

  /// One collapsible row per page (opened when it holds an invalid field).
  final Map<String, ExpansibleController> _pageCtl = {
    for (final p in CustomizablePages.all) p: ExpansibleController(),
  };
  final _formKey = GlobalKey<FormState>();
  final _scroll = ScrollController();
  final Map<String, GlobalKey> _fieldKeys = {};
  final Map<String, FocusNode> _focusNodes = {};
  late FeatureSettings _savedBaseline = widget.initial;
  String? _pendingHeroImageUrl;
  bool _dirty = false;
  bool _saving = false;
  bool _pendingReset = false;
  bool _showErrorSummary = false;
  AdminActionGuard? _ownedGuard;
  AdminActionGuard? _listenedGuard;
  late final AdminFormDraftHelper _draftHelper;
  late final SeasonPresetBoundaryTimer _presetBoundaryTimer = SeasonPresetBoundaryTimer(
    onBoundary: () {
      if (!mounted) return;
      setState(() {});
      _syncPresetBoundaryTimer();
    },
  );

  DateTime _nowCairo() => widget.now == null ? CairoTime.now() : CairoTime.fromInstant(widget.now!());

  void _syncPresetBoundaryTimer() {
    _presetBoundaryTimer.sync(f.seasonPreset, _nowCairo().toUtc());
  }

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
    final m = collect().toMap();
    return <String, dynamic>{
      for (final k in sectionsAndHomeRevisionKeys)
        if (m.containsKey(k)) k: m[k],
    };
  }

  void _applyRestoredDraft(Map<String, dynamic> values) {
    final merged = <String, dynamic>{..._savedBaseline.toMap(), ...values};
    final parsed = FeatureSettings.fromMap(merged);
    final restored = _savedBaseline.copyWith(
      sections: parsed.sections,
      homeOrder: parsed.homeOrder,
      homeHidden: parsed.homeHidden,
      heroTitleAr: parsed.heroTitleAr,
      heroTitleEn: parsed.heroTitleEn,
      heroSubtitleAr: parsed.heroSubtitleAr,
      heroSubtitleEn: parsed.heroSubtitleEn,
      bannerEnabled: parsed.bannerEnabled,
      bannerAr: parsed.bannerAr,
      bannerEn: parsed.bannerEn,
      bannerLink: parsed.bannerLink,
      theme: parsed.theme,
      pageHeaders: parsed.pageHeaders,
      footer: parsed.footer,
      heroMotion: parsed.heroMotion,
      heroSeasonTint: parsed.heroSeasonTint,
      heroShowAddress: parsed.heroShowAddress,
      aboutMilestones: parsed.aboutMilestones,
      imageStyles: parsed.imageStyles,
      dailyVerse: parsed.dailyVerse,
      occasions: parsed.occasions,
      errorReporting: parsed.errorReporting,
      englishEnabled: parsed.englishEnabled,
    );
    f = restored;
    _t['heroTitleAr']!.text = restored.heroTitleAr;
    _t['heroTitleEn']!.text = restored.heroTitleEn;
    _t['heroSubtitleAr']!.text = restored.heroSubtitleAr;
    _t['heroSubtitleEn']!.text = restored.heroSubtitleEn;
    _t['footerNoteAr']!.text = restored.footer.noteAr;
    _t['footerNoteEn']!.text = restored.footer.noteEn;
    _t['verseTextAr']!.text = restored.dailyVerse.textAr;
    _t['verseRefAr']!.text = restored.dailyVerse.refAr;
    _t['verseTextEn']!.text = restored.dailyVerse.textEn;
    _t['verseRefEn']!.text = restored.dailyVerse.refEn;
    for (final p in CustomizablePages.all) {
      final header = restored.pageHeader(p).toMap();
      for (final e in _pages[p]!.entries) {
        e.value.text = (header[e.key] as String?) ?? '';
      }
    }
    _showErrorSummary = false;
    _dirty = _computeDirty(f);
  }

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTabChanged);
    _bindGuard();
    _draftHelper = AdminFormDraftHelper(
      formId: 'features_editor',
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
    _syncPresetBoundaryTimer();
  }

  /// Unsaved local edits.
  @override
  bool get dirty => _dirty;

  @override
  bool get saving => _saving;

  @override
  void clearDraft() => _draftHelper.clear();

  String get _currentHeroImageUrl => normalizeImageUrlInput(_t['heroImageUrl']!.text);

  void _reconcilePendingHeroImageUrl() {
    final pending = _pendingHeroImageUrl;
    if (pending == null) return;
    _pendingHeroImageUrl = null;
    if (pending != _savedHeroImageUrl) {
      _savedHeroImageUrl = pending;
      _t['heroImageUrl']!.text = pending;
    }
  }

  @override
  void didUpdateWidget(covariant FeaturesEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actionGuard != oldWidget.actionGuard) {
      _bindGuard();
    }
    final nextHero = widget.initialHeroImageUrl.trim();
    final prevHero = oldWidget.initialHeroImageUrl.trim();
    if (nextHero != prevHero || _pendingHeroImageUrl != null) {
      if (!_dirty && !_saving) {
        _pendingHeroImageUrl = null;
        if (nextHero != _savedHeroImageUrl) {
          _savedHeroImageUrl = nextHero;
          _t['heroImageUrl']!.text = nextHero;
        }
      } else if (nextHero != prevHero) {
        _pendingHeroImageUrl = nextHero;
      }
    }
    _syncPresetBoundaryTimer();
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _scroll.dispose();
    _presetBoundaryTimer.cancel();
    _draftHelper.dispose();
    _listenedGuard?.removeListener(_onGuardChanged);
    _ownedGuard?.dispose();
    for (final c in [..._t.values, for (final m in _pages.values) ...m.values, ..._pageCtl.values, ..._focusNodes.values]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _computeDirty(FeatureSettings current) {
    if (!sameValue(_collectFrom(current).toMap(), _savedBaseline.toMap())) return true;
    if (_currentHeroImageUrl != _savedHeroImageUrl) return true;
    return false;
  }

  GlobalKey _fieldKey(String id) => _fieldKeys.putIfAbsent(id, GlobalKey.new);

  FocusNode _focusNode(String id) => _focusNodes.putIfAbsent(id, FocusNode.new);

  bool _pageHasError(String p) => _pages[p]!.entries.any(
        (e) => (f.englishEnabled || !e.key.endsWith('En')) && e.value.text.trim().length > pageFieldMax[e.key]!,
      );

  void _addTextError(List<AdminFormErrorItem> out, String id, String label, int max, {bool required = false}) {
    final s = _t[id]!.text.trim();
    if ((required && s.isEmpty) || s.length > max) {
      out.add(AdminFormErrorItem(id: id, label: label, targetKey: _fieldKey(id), focusNode: _focusNode(id)));
    }
  }

  List<AdminFormErrorItem> _collectErrors(BuildContext context) {
    final out = <AdminFormErrorItem>[];
    _addTextError(out, 'heroTitleAr', context.tr('heroTitleAr'), 200);
    if (f.englishEnabled) _addTextError(out, 'heroTitleEn', context.tr('heroTitleEn'), 200);
    _addTextError(out, 'heroSubtitleAr', context.tr('heroSubtitleAr'), 300);
    if (f.englishEnabled) _addTextError(out, 'heroSubtitleEn', context.tr('heroSubtitleEn'), 300);
    final heroImg = normalizeImageUrlInput(_t['heroImageUrl']!.text);
    if (heroImg.length > 500 ||
        (heroImg.isNotEmpty && !isValidUrl(heroImg, allowPath: false) && !isRelativeMediaPath(heroImg))) {
      out.add(AdminFormErrorItem(
        id: 'heroImageUrl',
        label: context.tr('heroImageUrl'),
        targetKey: _fieldKey('heroImageUrl'),
        focusNode: _focusNode('heroImageUrl'),
      ));
    }
    if (f.dailyVerse.mode == DailyVerseConfig.fixed) {
      _addTextError(out, 'verseTextAr', context.tr('dailyVerseText'), DailyVerseConfig.maxText, required: true);
      _addTextError(out, 'verseRefAr', context.tr('dailyVerseRef'), DailyVerseConfig.maxRef);
      if (f.englishEnabled) {
        _addTextError(out, 'verseTextEn', context.tr('dailyVerseTextEn'), DailyVerseConfig.maxText);
        _addTextError(out, 'verseRefEn', context.tr('dailyVerseRefEn'), DailyVerseConfig.maxRef);
      }
    }
    for (final p in CustomizablePages.all) {
      final labels = CustomizablePages.labels[p]!;
      final pageLabel = context.pick(labels[0], labels[1]);
      for (final e in _pages[p]!.entries) {
        if (!f.englishEnabled && e.key.endsWith('En')) continue;
        if (e.value.text.trim().length > pageFieldMax[e.key]!) {
          final id = 'page-$p-${e.key}';
          out.add(AdminFormErrorItem(
            id: id,
            label: '$pageLabel — ${context.tr('page_${e.key}')}',
            targetKey: _fieldKey(id),
            focusNode: _focusNode(id),
            onReveal: () {
              if (!_pageCtl[p]!.isExpanded) _pageCtl[p]!.expand();
            },
          ));
        }
      }
    }
    _addTextError(out, 'footerNoteAr', context.tr('footerNoteAr'), footerNoteMax);
    if (f.englishEnabled) _addTextError(out, 'footerNoteEn', context.tr('footerNoteEn'), footerNoteMax);
    return out;
  }

  int _tabForErrorId(String id) => (id.startsWith('page-') || id.startsWith('footer')) ? 2 : 1;

  void _jumpToError(AdminFormErrorItem item) {
    final targetTab = _tabForErrorId(item.id);
    if (_tabs.index != targetTab) {
      _tabs.index = targetTab;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        jumpToAdminFormError(
          item,
          isMounted: () => mounted,
          onAfterReveal: () => _formKey.currentState?.validate(),
        );
      });
      return;
    }
    jumpToAdminFormError(
      item,
      isMounted: () => mounted,
      onAfterReveal: () => _formKey.currentState?.validate(),
    );
  }

  void _set(FeatureSettings next) {
    final wasDirty = _dirty;
    setState(() {
      f = next;
      _dirty = _computeDirty(next);
      if (!_dirty && !_saving) _reconcilePendingHeroImageUrl();
      if (_showErrorSummary && _collectErrors(context).isEmpty) _showErrorSummary = false;
    });
    _draftHelper.scheduleSave();
    if (wasDirty && !_dirty && !_saving) {
      widget.onClean?.call();
    }
  }

  void _onFieldChanged(String _) {
    final nextDirty = _computeDirty(f);
    final clearSummary = _showErrorSummary && _collectErrors(context).isEmpty;
    if (nextDirty != _dirty || clearSummary || _showErrorSummary) {
      final becameClean = _dirty && !nextDirty;
      setState(() {
        _dirty = nextDirty;
        if (!_dirty && !_saving) _reconcilePendingHeroImageUrl();
        if (clearSummary) _showErrorSummary = false;
      });
      if (becameClean && !_saving) {
        widget.onClean?.call();
      }
    }
    _draftHelper.scheduleSave();
  }

  FeatureSettings _collectFrom(FeatureSettings base) {
    final baseHeaderEn = base.englishEnabled ? null : _savedBaseline;
    return base.copyWith(
      heroTitleAr: _t['heroTitleAr']!.text.trim(),
      heroTitleEn: baseHeaderEn != null ? baseHeaderEn.heroTitleEn : _t['heroTitleEn']!.text.trim(),
      heroSubtitleAr: _t['heroSubtitleAr']!.text.trim(),
      heroSubtitleEn: baseHeaderEn != null ? baseHeaderEn.heroSubtitleEn : _t['heroSubtitleEn']!.text.trim(),
      pageHeaders: {
        for (final p in CustomizablePages.all)
          if (_pageCustom(p, englishEnabled: base.englishEnabled) case final PageCustom c when !c.isEmpty) p: c,
      },
      footer: FooterConfig(
        showPhones: base.footer.showPhones,
        showSocials: base.footer.showSocials,
        showQuickLinks: base.footer.showQuickLinks,
        noteAr: _t['footerNoteAr']!.text.trim(),
        noteEn: baseHeaderEn != null ? baseHeaderEn.footer.noteEn : _t['footerNoteEn']!.text.trim(),
      ),
      // Daily mode hides (and so does not validate) the fixed-verse fields:
      // save them cleared so an over-long hidden draft cannot fail the save.
      dailyVerse: base.dailyVerse.mode == DailyVerseConfig.fixed
          ? base.dailyVerse.copyWith(
              textAr: _t['verseTextAr']!.text.trim(),
              refAr: _t['verseRefAr']!.text.trim(),
              textEn: baseHeaderEn != null ? baseHeaderEn.dailyVerse.textEn : _t['verseTextEn']!.text.trim(),
              refEn: baseHeaderEn != null ? baseHeaderEn.dailyVerse.refEn : _t['verseRefEn']!.text.trim(),
            )
          : const DailyVerseConfig(),
    );
  }

  @override
  FeatureSettings collect() => _collectFrom(f);

  PageCustom _pageCustom(String p, {bool? englishEnabled}) {
    String v(String k) => _pages[p]![k]!.text.trim();
    final enOn = englishEnabled ?? f.englishEnabled;
    final saved = enOn ? null : _savedBaseline.pageHeader(p);
    return PageCustom(
      titleAr: v('titleAr'),
      titleEn: saved != null ? saved.titleEn : v('titleEn'),
      subtitleAr: v('subtitleAr'),
      subtitleEn: saved != null ? saved.subtitleEn : v('subtitleEn'),
      introAr: v('introAr'),
      introEn: saved != null ? saved.introEn : v('introEn'),
    );
  }

  /// Opens every collapsed page row holding a too-long field.
  void _openInvalidPages() {
    for (final p in CustomizablePages.all) {
      if (_pageHasError(p) && !_pageCtl[p]!.isExpanded) _pageCtl[p]!.expand();
    }
  }

  void _setFooter({bool? showPhones, bool? showSocials, bool? showQuickLinks}) => _set(f.copyWith(
        footer: FooterConfig(
          showPhones: showPhones ?? f.footer.showPhones,
          showSocials: showSocials ?? f.footer.showSocials,
          showQuickLinks: showQuickLinks ?? f.footer.showQuickLinks,
          noteAr: f.footer.noteAr,
          noteEn: f.footer.noteEn,
        ),
      ));

  void _onTabChanged() {
    if (_tabs.indexIsChanging || _pendingValidationTab == null) return;
    final target = _pendingValidationTab!;
    _pendingValidationTab = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _formKey.currentState?.validate();
      if (target == 2) _openInvalidPages();
    });
  }

  int? _firstInvalidTab(List<AdminFormErrorItem> errors) =>
      errors.isEmpty ? null : _tabForErrorId(errors.first.id);

  Future<void> _save() => _guard.runExclusive(() async {
        if (_saving) return;
        final errors = _collectErrors(context);
        final formValid = _formKey.currentState?.validate() ?? true;
        final invalidTab = _firstInvalidTab(errors);
        if (!formValid || errors.isNotEmpty || invalidTab != null) {
          final targetTab = invalidTab ?? _tabs.index;
          if (_tabs.index != targetTab) {
            _pendingValidationTab = targetTab;
            _tabs.animateTo(targetTab);
          } else if (targetTab == 2) {
            _openInvalidPages();
          }
          setState(() => _showErrorSummary = true);
          scrollAdminFormToTop(_scroll);
          return;
        }
        if (_showErrorSummary) setState(() => _showErrorSummary = false);
        final collected = collect();
        final nextHeroImageUrl = _currentHeroImageUrl;
        final diff = buildFeaturesSaveDiffRows(
          _savedBaseline,
          collected,
          isAr: context.isAr,
          tr: context.tr,
          beforeHeroImageUrl: _savedHeroImageUrl,
          afterHeroImageUrl: nextHeroImageUrl,
        );
        if (diff.isNotEmpty) {
          final confirmed = await confirmSaveDiff(context, diff);
          if (!confirmed || !mounted) return;
        }
        final messenger = ScaffoldMessenger.of(context);
        final ok = context.tr('saved');
        final failed = context.tr('saveFailed', {'e': '{e}'});
        final isAr = context.isAr;
        final featuresChanged = !sameValue(collected.toMap(), _savedBaseline.toMap());
        final heroImageChanged = nextHeroImageUrl != _savedHeroImageUrl;
        setState(() => _saving = true);
        try {
          if (featuresChanged || widget.onSaveHeroImage == null) {
            await widget.onSave(collected);
            _savedBaseline = collected;
            f = collected;
          }
          if (heroImageChanged && widget.onSaveHeroImage != null) {
            await widget.onSaveHeroImage!(nextHeroImageUrl);
            _savedHeroImageUrl = nextHeroImageUrl;
            _pendingHeroImageUrl = null;
          }
          if (mounted) _draftHelper.clear();
          messenger.showSnackBar(SnackBar(content: Text(ok)));
          if (mounted) {
            setState(() {
              _dirty = _computeDirty(f);
            });
          }
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
          if (mounted) {
            setState(() {
              _dirty = _computeDirty(f);
            });
          }
        } finally {
          if (mounted) {
            final shouldReconcile = !_pendingReset && !_dirty;
            setState(() {
              _saving = false;
              if (shouldReconcile) _reconcilePendingHeroImageUrl();
            });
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
      f = _savedBaseline;
      _reconcilePendingHeroImageUrl();
      _t['heroTitleAr']!.text = _savedBaseline.heroTitleAr;
      _t['heroTitleEn']!.text = _savedBaseline.heroTitleEn;
      _t['heroSubtitleAr']!.text = _savedBaseline.heroSubtitleAr;
      _t['heroSubtitleEn']!.text = _savedBaseline.heroSubtitleEn;
      _t['heroImageUrl']!.text = _savedHeroImageUrl;
      _t['footerNoteAr']!.text = _savedBaseline.footer.noteAr;
      _t['footerNoteEn']!.text = _savedBaseline.footer.noteEn;
      _t['verseTextAr']!.text = _savedBaseline.dailyVerse.textAr;
      _t['verseRefAr']!.text = _savedBaseline.dailyVerse.refAr;
      _t['verseTextEn']!.text = _savedBaseline.dailyVerse.textEn;
      _t['verseRefEn']!.text = _savedBaseline.dailyVerse.refEn;
      for (final p in CustomizablePages.all) {
        final header = _savedBaseline.pageHeader(p).toMap();
        for (final e in _pages[p]!.entries) {
          e.value.text = (header[e.key] as String?) ?? '';
        }
      }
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
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon, color: context.pal.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.primary)),
              ),
            ]),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(hint, style: TextStyle(color: context.pal.muted, fontSize: 12.5)),
              ),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _text(String key, String label,
          {int maxLength = 300,
          bool url = false,
          bool ltr = false,
          bool allowPath = true,
          TextEditingController? controller,
          Key? fieldKey,
          int lines = 1,
          bool required = false,
          String? helperText}) =>
      KeyedSubtree(
        key: _fieldKey(key),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            key: fieldKey ?? ValueKey('features-$key'),
            controller: controller ?? _t[key],
            focusNode: _focusNode(key),
            minLines: lines,
            maxLines: lines == 1 ? 1 : 8,
            onChanged: _onFieldChanged,
            textDirection: (url || ltr || key.endsWith('En')) ? TextDirection.ltr : null,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (v) {
              final s = url ? normalizeUrlInput(v ?? '') : (v ?? '').trim();
              if (required && s.isEmpty) return context.tr('required');
              if (s.length > maxLength) return context.tr('tooLong');
              if (url && s.isNotEmpty && !isValidUrl(s, allowPath: allowPath)) return context.tr('invalidUrl');
              return null;
            },
            decoration: InputDecoration(
              labelText: label,
              hintText: url ? (allowPath ? '/mass-schedule  /  https://…' : 'https://…') : null,
              helperText: helperText,
              helperMaxLines: 3,
            ),
          ),
        ),
      );

  Widget _heroImageField(BuildContext context) {
    final ctrl = _t['heroImageUrl']!;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final url = ctrl.text.trim();
        final normalized = normalizeImageUrlInput(url);
        final showPreview =
            normalized.isNotEmpty && (isValidUrl(normalized, allowPath: false) || isRelativeMediaPath(normalized));
        return KeyedSubtree(
          key: _fieldKey('heroImageUrl'),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: const ValueKey('features-heroImageUrl'),
                    controller: ctrl,
                    focusNode: _focusNode('heroImageUrl'),
                    onChanged: _onFieldChanged,
                  textDirection: TextDirection.ltr,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (v) {
                    final s = normalizeImageUrlInput(v ?? '');
                    if (s.length > 500) return context.tr('tooLong');
                    if (s.isNotEmpty && !isValidUrl(s, allowPath: false) && !isRelativeMediaPath(s)) {
                      return context.tr('invalidUrl');
                    }
                    return null;
                  },
                  decoration: InputDecoration(
                    labelText: context.tr('heroImageUrl'),
                    hintText: '/media/… · https://…',
                    helperText: context.tr('heroImageUrlHint'),
                    helperMaxLines: 3,
                  ),
                ),
              ),
              if (showPreview) ...[
                const SizedBox(width: 10),
                Container(
                  key: const ValueKey('features-heroImagePreview'),
                  width: 60,
                  height: 44,
                  margin: const EdgeInsets.only(top: 4),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: context.pal.surfaceAlt,
                    border: Border.all(color: context.pal.hairline),
                  ),
                  child: Image.network(
                    resolveMediaUrl(normalized),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Icon(
                      Icons.image_outlined,
                      size: 20,
                      color: context.pal.muted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
      },
    );
  }

  Widget _buildHeader(BuildContext context, List<AdminFormErrorItem> summaryErrors) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AdminScreenHeader(
              title: context.tr('featuresAndHome'),
              help: context.tr('help_features'),
              padding: const EdgeInsets.only(bottom: 12),
            ),
            if (!widget.exists)
              Card(
                color: context.pal.surfaceAlt,
                margin: const EdgeInsets.only(bottom: 14),
                child: ListTile(
                  leading: Icon(Icons.info_outline, color: context.pal.primary),
                  title: Text(context.tr('featuresDefaultsNote')),
                ),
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
          ],
        ),
      );

  Widget _sectionsCard(BuildContext context, FeatureSettings effective, DateTime nowCairo) => _card(
        context.tr('sectionsTitle'),
        Icons.toggle_on_outlined,
        [
          Wrap(spacing: 8, children: [
            TextButton(
              onPressed: () => _set(f.copyWith(
                sections: {
                  for (final s in Sections.all)
                    s: (s == Sections.assistant || s == Sections.dailyVerse) ? f.enabled(s) : true,
                },
              )),
              child: Text(context.tr('enableAll')),
            ),
          ]),
          for (final s in Sections.all)
            if (s != Sections.assistant && s != Sections.dailyVerse) ...[
              AdminStateSwitch(
                key: ValueKey('section-$s'),
                contentPadding: const EdgeInsetsDirectional.only(start: 4),
                title: Text(context.pick(Sections.labels[s]![0], Sections.labels[s]![1])),
                value: f.enabled(s),
                onLabel: context.tr('switch_enabled'),
                offLabel: context.tr('switch_disabled'),
                onChanged: (v) => _set(f.copyWith(sections: {...f.sections, s: v})),
              ),
              if (s == Sections.meetings && effective.isMeetingsPausedByPresetAt(nowCairo))
                SectionSeasonOverrideNotice(sectionKey: s),
              // Where the milestones show (ADR-052): also on the About
              // page; the home block has its own switch in the home layout.
              if (s == Sections.milestones)
                AdminStateSwitch(
                  key: const ValueKey('features-aboutMilestones'),
                  contentPadding: const EdgeInsetsDirectional.only(start: 28),
                  title: Text(context.tr('aboutMilestonesSwitch')),
                  subtitle: Text(context.tr('aboutMilestonesHint')),
                  value: f.aboutMilestones,
                  onLabel: context.tr('switch_enabled'),
                  offLabel: context.tr('switch_disabled'),
                  onChanged: f.enabled(Sections.milestones) ? (v) => _set(f.copyWith(aboutMilestones: v)) : null,
                ),
            ],
          if (widget.isOwner)
            AdminStateSwitch(
              key: const ValueKey('features-englishEnabled'),
              contentPadding: const EdgeInsetsDirectional.only(start: 4),
              title: Text(context.tr('englishEnabledSwitch')),
              subtitle: Text(context.tr('englishEnabledHint')),
              value: f.englishEnabled,
              onLabel: context.tr('switch_enabled'),
              offLabel: context.tr('switch_disabled'),
              onChanged: (v) => _set(f.copyWith(englishEnabled: v)),
            ),
        ],
        hint: context.tr('sectionsHint'),
      );

  Widget _homeLayoutCard(BuildContext context, List<String> order) => _card(
        context.tr('homeLayout'),
        Icons.dashboard_customize_outlined,
        [
          HomeAnchorTile(
            onOpen: widget.onOpen,
            spec: HomeAnchorSpec(
              key: const ValueKey('home-anchor-topEvent'),
              icon: Icons.push_pin_outlined,
              title: context.tr('homeAnchorTopEvent'),
              subtitle: context.tr(f.today.topEvent ? 'homeAnchorTopEventHint' : 'homeAnchorTopEventOff'),
              muted: !f.today.topEvent,
              actionLabel: context.tr('homeAnchorOpenToday'),
              targetSection: 'today',
            ),
          ),
          Divider(height: 16, color: context.pal.hairline),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) => _moveBlock(order, from, to),
            children: [
              for (var i = 0; i < order.length; i++) _homeBlockTile(context, order[i], i, order.length),
            ],
          ),
          Divider(height: 16, color: context.pal.hairline),
          HomeDiscoveryAnchors(settings: f, onOpen: widget.onOpen),
        ],
        hint: context.tr('homeLayoutHint'),
      );

  Widget _heroCard(BuildContext context) => _card(
        context.tr('heroCardTitle'),
        Icons.title_rounded,
        [
          _text('heroTitleAr', context.tr('heroTitleAr'), maxLength: 200),
          if (f.englishEnabled) _text('heroTitleEn', context.tr('heroTitleEn'), maxLength: 200),
          _text('heroSubtitleAr', context.tr('heroSubtitleAr'), maxLength: 300),
          if (f.englishEnabled) _text('heroSubtitleEn', context.tr('heroSubtitleEn'), maxLength: 300),
          _heroImageField(context),
          AdminStateSwitch(
            key: const ValueKey('features-heroMotion'),
            contentPadding: const EdgeInsetsDirectional.only(start: 4),
            title: Text(context.tr('heroMotion')),
            subtitle: Text(context.tr('heroMotionHint')),
            value: f.heroMotion,
            onLabel: context.tr('switch_enabled'),
            offLabel: context.tr('switch_disabled'),
            onChanged: (v) => _set(f.copyWith(heroMotion: v)),
          ),
          AdminStateSwitch(
            key: const ValueKey('features-heroShowAddress'),
            contentPadding: const EdgeInsetsDirectional.only(start: 4),
            title: Text(context.tr('heroShowAddress')),
            subtitle: Text(context.tr('heroShowAddressHint')),
            value: f.heroShowAddress,
            onLabel: context.tr('switch_visible'),
            offLabel: context.tr('switch_hidden'),
            onChanged: (v) => _set(f.copyWith(heroShowAddress: v)),
          ),
        ],
        hint: context.tr('heroTextsHint'),
      );

  Widget _dailyVerseCard(BuildContext context) => _card(
        context.tr('dailyVerseTitle'),
        Icons.menu_book_rounded,
        [
          AdminStateSwitch(
            key: const ValueKey('features-dailyVerse-enabled'),
            contentPadding: const EdgeInsetsDirectional.only(start: 4),
            title: Text(context.tr('dailyVerseShow')),
            value: f.enabled(Sections.dailyVerse),
            onLabel: context.tr('switch_visible'),
            offLabel: context.tr('switch_hidden'),
            onChanged: (v) => _set(f.copyWith(sections: {...f.sections, Sections.dailyVerse: v})),
          ),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final m in DailyVerseConfig.modes)
              ChoiceChip(
                key: ValueKey('dailyVerse-mode-$m'),
                label: Text(
                    context.tr(m == DailyVerseConfig.daily ? 'dailyVerseModeDaily' : 'dailyVerseModeFixed')),
                selected: f.dailyVerse.mode == m,
                onSelected: (_) => _set(f.copyWith(dailyVerse: f.dailyVerse.copyWith(mode: m))),
              ),
          ]),
          if (f.dailyVerse.mode == DailyVerseConfig.fixed) ...[
            const SizedBox(height: 12),
            _text('verseTextAr', context.tr('dailyVerseText'),
                maxLength: DailyVerseConfig.maxText, lines: 3, required: true),
            _text('verseRefAr', context.tr('dailyVerseRef'), maxLength: DailyVerseConfig.maxRef),
            if (f.englishEnabled) ...[
              _text('verseTextEn', context.tr('dailyVerseTextEn'),
                  maxLength: DailyVerseConfig.maxText, lines: 3),
              _text('verseRefEn', context.tr('dailyVerseRefEn'), maxLength: DailyVerseConfig.maxRef),
            ],
          ],
        ],
        hint: context.tr('dailyVerseHint'),
      );

  Widget _pageHeadersCard(BuildContext context) => _card(
        context.tr('pageHeadersTitle'),
        Icons.view_headline_rounded,
        [for (final p in CustomizablePages.all) _pageTile(context, p)],
        hint: context.tr('pageHeadersHint'),
      );

  Widget _footerCard(BuildContext context) => _card(
        context.tr('footerTitle'),
        Icons.call_to_action_outlined,
        [
          for (final (k, label, v, set) in [
            ('showPhones', 'footerShowPhones', f.footer.showPhones, (bool v) => _setFooter(showPhones: v)),
            ('showSocials', 'footerShowSocials', f.footer.showSocials, (bool v) => _setFooter(showSocials: v)),
            (
              'showQuickLinks',
              'footerShowQuickLinks',
              f.footer.showQuickLinks,
              (bool v) => _setFooter(showQuickLinks: v)
            ),
          ])
            AdminStateSwitch(
              key: ValueKey('footer-$k'),
              contentPadding: const EdgeInsetsDirectional.only(start: 4),
              title: Text(context.tr(label)),
              value: v,
              onLabel: context.tr('switch_visible'),
              offLabel: context.tr('switch_hidden'),
              onChanged: set,
            ),
          _text('footerNoteAr', context.tr('footerNoteAr'),
              maxLength: footerNoteMax, fieldKey: const ValueKey('footer-noteAr'), lines: 2),
          if (f.englishEnabled)
            _text('footerNoteEn', context.tr('footerNoteEn'),
                maxLength: footerNoteMax, fieldKey: const ValueKey('footer-noteEn'), lines: 2),
        ],
        hint: context.tr('footerHint'),
      );

  Widget _tabList(List<Widget> children) => AdminKeepAliveTab(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      );

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final nowCairo = _nowCairo();
    final effective = f.effectiveAt(nowCairo);
    final order = f.homeOrder;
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
              child: NestedScrollView(
                controller: _scroll,
                headerSliverBuilder: (context, _) => [
                  SliverToBoxAdapter(child: _buildHeader(context, summaryErrors)),
                  adminPinnedTabBarHeader(
                    context,
                    controller: _tabs,
                    backgroundColor: context.pal.surface,
                    labelColor: context.pal.primary,
                    unselectedLabelColor: context.pal.muted,
                    indicatorColor: context.pal.goldText,
                    tabs: [
                      AdminTabSpec(const ValueKey('features-tab-sections'), context.tr('featuresTabSections')),
                      AdminTabSpec(const ValueKey('features-tab-hero'), context.tr('featuresTabHeroVerse')),
                      AdminTabSpec(const ValueKey('features-tab-pages'), context.tr('featuresTabPagesFooter')),
                    ],
                  ),
                ],
                body: TabBarView(
                  controller: _tabs,
                  children: [
                    _tabList([_sectionsCard(context, effective, nowCairo), _homeLayoutCard(context, order)]),
                    _tabList([_heroCard(context), _dailyVerseCard(context)]),
                    _tabList([_pageHeadersCard(context), _footerCard(context)]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One page's header / intro overrides: a collapsible row with a
  /// "Customized" badge and a Reset button while any field is filled.
  Widget _pageTile(BuildContext context, String p) {
    final ctrls = _pages[p]!;
    final labels = CustomizablePages.labels[p]!;
    return ListenableBuilder(
      listenable: Listenable.merge(ctrls.values.toList()),
      builder: (context, _) {
        final customized =
            ctrls.entries.any((e) => (f.englishEnabled || !e.key.endsWith('En')) && e.value.text.trim().isNotEmpty);
        return ExpansionTile(
          key: ValueKey('page-$p'),
          controller: _pageCtl[p],
          maintainState: true,
          tilePadding: const EdgeInsetsDirectional.only(start: 4, end: 8),
          childrenPadding: const EdgeInsetsDirectional.only(start: 4, end: 4, bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: Text(context.pick(labels[0], labels[1]), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: _pageSubtitle(context, p, customized),
          children: [
            for (final e in ctrls.entries)
              if (f.englishEnabled || !e.key.endsWith('En'))
                _text('page-$p-${e.key}', context.tr('page_${e.key}'),
                    maxLength: pageFieldMax[e.key]!,
                    controller: e.value,
                    lines: e.key.startsWith('intro') ? 3 : 1),
            if (customized)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  key: ValueKey('pageReset-$p'),
                  onPressed: () {
                    final wasDirty = _dirty;
                    setState(() {
                      for (final e in ctrls.entries) {
                        if (f.englishEnabled || !e.key.endsWith('En')) {
                          e.value.clear();
                        }
                      }
                      _dirty = _computeDirty(f);
                      if (!_dirty && !_saving) _reconcilePendingHeroImageUrl();
                      if (_showErrorSummary && _collectErrors(context).isEmpty) _showErrorSummary = false;
                    });
                    if (wasDirty && !_dirty && !_saving) {
                      widget.onClean?.call();
                    }
                    _draftHelper.scheduleSave();
                  },
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: Text(context.tr('pageReset')),
                ),
              ),
          ],
        );
      },
    );
  }

  /// [to] is the index after removing [from] (onReorderItem semantics).
  void _moveBlock(List<String> order, int from, int to) {
    final next = [...order];
    next.insert(to, next.removeAt(from));
    _set(f.copyWith(homeOrder: normalizeHomeOrder(next)));
  }

  Widget _homeBlockTile(BuildContext context, String b, int i, int count) {
    final shown = !f.homeHidden.contains(b);
    final req = HomeBlocks.requires[b];
    final sectionOff = req != null && !f.enabled(req);
    // Single-tap alternative to dragging (WCAG 2.5.7).
    final moveButtons = [
      IconButton(
        key: ValueKey('home-$b-up'),
        tooltip: context.tr('moveUp'),
        icon: const Icon(Icons.arrow_upward),
        onPressed: i == 0 ? null : () => _moveBlock(f.homeOrder, i, i - 1),
      ),
      IconButton(
        key: ValueKey('home-$b-down'),
        tooltip: context.tr('moveDown'),
        icon: const Icon(Icons.arrow_downward),
        onPressed: i == count - 1 ? null : () => _moveBlock(f.homeOrder, i, i + 1),
      ),
    ];
    final offNote = _homeBlockNotice(context, b, sectionOff);
    final toggle = AdminStateSwitch(
      value: shown,
      onLabel: context.tr('switch_visible'),
      offLabel: context.tr('switch_hidden'),
      onChanged: (v) => _set(f.copyWith(homeHidden: v ? ({...f.homeHidden}..remove(b)) : {...f.homeHidden, b})),
    );
    // Narrow screens: the move buttons get their own row under the title so
    // the title keeps its width (and nothing overflows at 200% text).
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return ListTile(
      key: ValueKey('home-$b'),
      contentPadding: EdgeInsets.zero,
      leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator)),
      title: Text(context.pick(HomeBlocks.labels[b]![0], HomeBlocks.labels[b]![1])),
      subtitle: narrow
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              ?offNote,
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: moveButtons),
                  toggle,
                ],
              ),
            ])
          : offNote,
      trailing: narrow ? null : Row(mainAxisSize: MainAxisSize.min, children: [...moveButtons, toggle]),
    );
  }

  Widget? _pageSubtitle(BuildContext context, String p, bool customized) {
    final route = CustomizablePages.routes[p];
    final disabled = route != null && !f.routeEnabled(route);
    final invalid = _pageHasError(p);
    if (!customized && !disabled && !invalid) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(spacing: 6, runSpacing: 4, children: [
        if (invalid) AdminPanelErrorBadge(key: ValueKey('page-error-badge-$p')),
        if (customized)
          FeaturesStatusBadge(
            key: ValueKey('pageCustomized-$p'),
            label: context.tr('pageCustomized'),
            bg: context.pal.surfaceAlt,
            fg: context.pal.primary,
          ),
        if (disabled)
          FeaturesStatusBadge(
            key: ValueKey('pageDisabled-$p'),
            label: context.tr('pageRouteDisabled'),
            bg: context.pal.alertGround,
            fg: context.pal.alert,
          ),
      ]),
    );
  }

  Widget? _homeBlockNotice(BuildContext context, String b, bool sectionOff) {
    if (sectionOff) return Text(context.tr('blockSectionOff'), style: TextStyle(color: context.pal.alert, fontSize: 12));
    if (b != HomeBlocks.banner) return null;
    final conflict = homeLayoutBannerConflict(f);
    if (conflict == null) return null;
    final msgKey = conflict == BannerConflict.disabledInBannerScreen ? 'homeBannerDisabledNotice' : 'homeBannerEmptyNotice';
    return Padding(
      key: const ValueKey('home-banner-conflict'),
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 2, children: [
        Text(context.tr(msgKey), style: TextStyle(color: context.pal.alert, fontSize: 12)),
        if (widget.onOpen != null)
          TextButton(
            key: const ValueKey('home-banner-open-btn'),
            onPressed: () => widget.onOpen!.call('banner'),
            child: Text(context.tr('openBannerEditor')),
          ),
      ]),
    );
  }
}
