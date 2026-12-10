import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../domain/daily_verse.dart';
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/revisions.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'occasion_editor.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';

/// Section on/off switches + home layout (settings/features).
class FeaturesScreen extends StatefulWidget {
  final AdminBackend repo;

  /// Keys of the church seasons active now (ADR-043; "theme in force").
  final List<String> activeSeasonKeys;

  /// Owner-only controls such as toggling the English version (P2-27b).
  final bool isOwner;

  const FeaturesScreen({
    super.key,
    required this.repo,
    this.activeSeasonKeys = const [],
    this.isOwner = true,
  });

  @override
  State<FeaturesScreen> createState() => _FeaturesScreenState();
}

class _FeaturesScreenState extends State<FeaturesScreen> {
  late Stream<AdminDoc?> _stream = widget.repo.watchDoc('settings/features');
  AdminRevision? _revision;
  int _revEpoch = 0;
  bool _reverting = false;

  @override
  void initState() {
    super.initState();
    _loadRevision();
  }

  Future<void> _loadRevision() async {
    final epoch = ++_revEpoch;
    try {
      final rev = await widget.repo.getRevision('settings', 'features');
      if (!mounted || epoch != _revEpoch) return;
      setState(() => _revision = rev);
    } catch (_) {
      // Best effort: never block editing if revision fetch fails.
    }
  }

  bool get _canRevert {
    final rev = _revision;
    if (rev == null || rev.isEmpty) return false;
    if (rev.ownerOnly && !widget.isOwner) return false;
    return isRevisionApplicableToKeys(rev, featuresEditorRevisionKeys);
  }

  Future<void> _handleRevert() async {
    if (_reverting) return;
    final rev = _revision;
    final doc = _shown;
    if (rev == null || doc == null || !_canRevert) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final isAr = context.isAr;
    final currentF = FeatureSettings.fromMap(doc.data);
    final revertedF = FeatureSettings.fromMap(applyRevisionPatch(currentF.toMap(), rev));
    var diff = buildFeaturesSaveDiffRows(
      currentF,
      revertedF,
      isAr: isAr,
      tr: context.tr,
    );
    if (diff.isEmpty) {
      final fallbackRows = [
        for (final k in rev.affectedKeys.take(maxSaveDiffRows)) SaveDiffRow(label: k, changedOnly: true),
      ];
      final overflow = rev.affectedKeys.length > maxSaveDiffRows ? rev.affectedKeys.length - maxSaveDiffRows : 0;
      diff = SaveDiffSummary(rows: fallbackRows, overflowCount: overflow);
    }
    final metaLine = (rev.savedBy.isNotEmpty || rev.savedAt != null)
        ? context.tr('revertSavedMeta', {
            'u': rev.savedBy.isNotEmpty ? rev.savedBy : '—',
            't': rev.savedAt != null ? fmtDateTime(rev.savedAt!) : '—',
          })
        : null;
    final dirty = _editorKey.currentState?.dirty ?? false;
    final confirmed = await confirmSaveDiff(
      context,
      diff,
      title: context.tr('revertConfirmTitle'),
      summary: dirty ? context.tr('revertConfirmSummaryDiscardUnsaved') : context.tr('revertConfirmSummary'),
      actionLabel: context.tr('revertLastSave'),
      metadataLine: metaLine,
    );
    if (!confirmed || !mounted) return;

    final writes = featuresSaveWrites(revertedF, doc.data);
    final revertedMsg = context.tr('reverted');
    final failedTpl = context.tr('revertFailed', {'e': '{e}'});
    setState(() => _reverting = true);
    try {
      final result = await widget.repo.revertWithRevision(
        revision: rev,
        docWriteChunks: writes,
        currentDocData: doc.data,
        expectedDocUpdatedAt: doc.updatedAt,
        expectedRevSavedAt: rev.savedAt,
        buildSwappedRevision: (preRevertDoc, currentRev) {
          final curMap = FeatureSettings.fromMap(preRevertDoc).toMap();
          final revMap = applyRevisionPatch(curMap, currentRev);
          return buildRevisionPayload(
            'settings',
            'features',
            curMap,
            revMap,
            savedBy: widget.repo.actor,
          );
        },
      );
      if (!mounted) return;
      setState(() {
        _shown = AdminDoc(
          doc.id,
          {
            ...result.docData,
            'updatedAt': ?result.updatedAt,
          },
        );
        _revision = result.swappedRevision;
        _editorKey = GlobalKey<FeaturesEditorState>();
      });
      messenger?.showSnackBar(SnackBar(content: Text(revertedMsg)));
    } catch (e) {
      if (mounted) {
        messenger?.showSnackBar(
          SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
        );
        if (e is StaleDocumentException) {
          _loadRevision();
        }
      }
    } finally {
      if (mounted) setState(() => _reverting = false);
    }
  }

  @override
  void didUpdateWidget(covariant FeaturesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different backend: re-bind the stream and rebuild the form from it.
    if (widget.repo != oldWidget.repo) {
      _stream = widget.repo.watchDoc('settings/features');
      _shown = null;
      _loaded = false;
      _revision = null;
      _editorKey = GlobalKey<FeaturesEditorState>();
      _loadRevision();
    } else if (widget.isOwner != oldWidget.isOwner) {
      _loadRevision();
    }
  }

  /// A fresh key per shown version rebuilds the editor from that version.
  GlobalKey<FeaturesEditorState> _editorKey = GlobalKey<FeaturesEditorState>();

  /// The stored version the editor shows; a newer one replaces it only when
  /// there are no unsaved local edits (otherwise a banner offers a reload).
  AdminDoc? _shown;
  bool _loaded = false;

  void _retry() {
    setState(() {
      _stream = widget.repo.watchDoc('settings/features');
      _shown = null;
      _loaded = false;
      _revision = null;
      _editorKey = GlobalKey<FeaturesEditorState>();
    });
    _loadRevision();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return StreamBuilder<AdminDoc?>(
      // A new stream (another backend) gets a fresh StreamBuilder: a reused one
      // keeps the old backend's last snapshot while waiting, and that stale
      // document would then be marked as loaded.
      key: ObjectKey(_stream),
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return AdminStreamErrorView(
            error: snap.error!,
            stackTrace: snap.stackTrace,
            section: 'admin_features',
            source: 'features_stream',
            onRetry: _retry,
          );
        }
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final latest = snap.data;
        final changed = !_loaded || latest?.updatedAt != _shown?.updatedAt || (latest == null) != (_shown == null);
        final editor = _editorKey.currentState;
        final saving = editor?.saving ?? false;
        final dirty = editor?.dirty ?? false;
        final echo =
            _loaded && editor != null && isEchoOfEditor(_shown?.data ?? const {}, latest?.data, editor.collect().toMap());
        if (changed && (!dirty && !saving && !_reverting || echo)) {
          // The snapshot of our own save keeps the form and its scroll position.
          if (_loaded && !echo) {
            _editorKey = GlobalKey<FeaturesEditorState>();
            _loadRevision();
          }
          _shown = latest;
          _loaded = true;
        }
        final stale = changed && (dirty || saving) && !echo;
        final doc = _shown;
        return Column(children: [
          if (stale)
            MaterialBanner(
              content: Text(context.tr('updatedElsewhere')),
              actions: [
                TextButton(
                  onPressed: () {
                    setState(() {
                      _shown = latest;
                      _editorKey = GlobalKey<FeaturesEditorState>();
                    });
                    _loadRevision();
                  },
                  child: Text(context.tr('reload')),
                ),
              ],
            ),
          Expanded(
            child: FeaturesEditor(
              key: _editorKey,
              initial: FeatureSettings.fromMap(doc?.data),
              exists: doc != null,
              updatedAt: doc?.updatedAt,
              updatedBy: doc?.updatedBy ?? '',
              activeSeasonKeys: widget.activeSeasonKeys,
              isOwner: widget.isOwner,
              canRevert: _canRevert,
              reverting: _reverting,
              onRevert: _canRevert ? _handleRevert : null,
              onSave: (f) async {
                final preDoc = doc;
                final writes = featuresSaveWrites(f, preDoc?.data);
                var expected = preDoc?.updatedAt;
                for (final w in writes) {
                  expected = await widget.repo.saveDocFresh(
                    'settings/features',
                    w,
                    expectedUpdatedAt: expected,
                    allowCreate: preDoc == null,
                  );
                }
                if (preDoc != null) {
                  final beforeMap = FeatureSettings.fromMap(preDoc.data).toMap();
                  final afterMap = Map<String, dynamic>.from(beforeMap);
                  for (final w in writes) {
                    afterMap.addAll(w);
                  }
                  final nextRev = buildRevisionPayload(
                    'settings',
                    'features',
                    beforeMap,
                    afterMap,
                    savedBy: widget.repo.actor,
                  );
                  // Accepted 1-snapshot-per-doc residual (#160): non-owner editors cannot
                  // replace an existing ownerOnly revision on settings/features so the
                  // owner's ability to revert owner-only keys is preserved.
                  if (nextRev != null && (widget.isOwner || _revision?.ownerOnly != true)) {
                    try {
                      final savedRev = await widget.repo.saveRevision(
                        nextRev,
                        expectedDocUpdatedAt: expected,
                      );
                      if (mounted && savedRev != null) {
                        setState(() => _revision = savedRev);
                      }
                    } catch (e, st) {
                      if (e is! StaleDocumentException) {
                        ErrorReporting.capture(e, st, section: 'admin.revisions');
                      }
                    }
                  }
                }
                if (mounted && _shown?.updatedAt == preDoc?.updatedAt) {
                  setState(() {
                    _shown = AdminDoc(
                      preDoc?.id ?? 'features',
                      {
                        ...?preDoc?.data,
                        for (final w in writes) ...w,
                        'updatedAt': ?expected,
                      },
                    );
                  });
                }
              },
            ),
          ),
        ]);
      },
    );
  }
}

/// The writes that save [next] over the [stored] settings/features document:
/// everything else first, then `pageHeaders` on its own when it changed.
/// Firestore evaluates at most 1,000 rule expressions per request and every
/// page header that changes is validated (validPageHeaders): the whole
/// document plus all 8 pages in one write exceeds it (ADR-020).
List<Map<String, dynamic>> featuresSaveWrites(FeatureSettings next, Map<String, dynamic>? stored) {
  // Colour edits are stored auto-corrected for contrast (ADR-025).
  final base = next.copyWith(occasions: next.occasions.withReadableCustom()).toMap();
  final headers = base.remove('pageHeaders');
  // Occasion themes: their own writes (like pageHeaders), and
  // only once they differ from the default or are already stored.
  final occasions = base.remove('occasions');
  final colors = base.remove('themeColors');
  final storedF = FeatureSettings.fromMap(stored);
  final writeOccasions = (stored != null && stored.containsKey('occasions'))
      ? !sameValue(occasions, storedF.occasions.toMap())
      : !sameValue(occasions, OccasionConfig.defaults.toMap());
  final writeColors = (stored != null && stored.containsKey('themeColors'))
      ? !sameValue(colors, storedF.occasions.colorsToMap())
      : (colors as Map).isNotEmpty;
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
  final before = FeatureSettings.fromMap(stored).toMap()['pageHeaders'];
  return [
    base,
    if (stored == null || !stored.containsKey('pageHeaders') || !sameValue(headers, before)) {'pageHeaders': headers},
    if (writeOccasions) {'occasions': occasions},
    if (writeColors) {'themeColors': colors},
  ];
}

class FeaturesEditor extends StatefulWidget {
  final FeatureSettings initial;
  final bool exists;
  final DateTime? updatedAt;
  final String updatedBy;
  final Future<void> Function(FeatureSettings) onSave;
  final bool isOwner;
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;

  const FeaturesEditor({
    super.key,
    required this.initial,
    required this.onSave,
    this.exists = true,
    this.updatedAt,
    this.updatedBy = '',
    this.activeSeasonKeys = const [],
    this.isOwner = true,
    this.canRevert = false,
    this.reverting = false,
    this.onRevert,
  });

  /// See [FeaturesScreen.activeSeasonKeys].
  final List<String> activeSeasonKeys;

  @override
  State<FeaturesEditor> createState() => FeaturesEditorState();
}

class FeaturesEditorState extends State<FeaturesEditor> {
  late FeatureSettings f = widget.initial;
  late final Map<String, TextEditingController> _t = {
    'heroTitleAr': TextEditingController(text: f.heroTitleAr),
    'heroTitleEn': TextEditingController(text: f.heroTitleEn),
    'heroSubtitleAr': TextEditingController(text: f.heroSubtitleAr),
    'heroSubtitleEn': TextEditingController(text: f.heroSubtitleEn),
    'bannerAr': TextEditingController(text: f.bannerAr),
    'bannerEn': TextEditingController(text: f.bannerEn),
    'bannerLink': TextEditingController(text: f.bannerLink),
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
  late FeatureSettings _savedBaseline = widget.initial;
  int _resetGen = 0;
  bool _dirty = false;
  bool _saving = false;
  bool _pendingReset = false;

  /// Unsaved local edits.
  bool get dirty => _dirty;
  bool get saving => _saving;

  @override
  void dispose() {
    for (final c in [..._t.values, for (final m in _pages.values) ...m.values, ..._pageCtl.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _set(FeatureSettings next) => setState(() {
        f = next;
        _dirty = true;
      });

  FeatureSettings collect() {
    final baseHeaderEn = f.englishEnabled ? null : _savedBaseline;
    return f.copyWith(
      heroTitleAr: _t['heroTitleAr']!.text.trim(),
      heroTitleEn: baseHeaderEn != null ? baseHeaderEn.heroTitleEn : _t['heroTitleEn']!.text.trim(),
      heroSubtitleAr: _t['heroSubtitleAr']!.text.trim(),
      heroSubtitleEn: baseHeaderEn != null ? baseHeaderEn.heroSubtitleEn : _t['heroSubtitleEn']!.text.trim(),
      bannerAr: _t['bannerAr']!.text.trim(),
      bannerEn: baseHeaderEn != null ? baseHeaderEn.bannerEn : _t['bannerEn']!.text.trim(),
      bannerLink: _t['bannerLink']!.text.trim(),
      pageHeaders: {
        for (final p in CustomizablePages.all)
          if (_pageCustom(p) case final PageCustom c when !c.isEmpty) p: c,
      },
      footer: FooterConfig(
        showPhones: f.footer.showPhones,
        showSocials: f.footer.showSocials,
        showQuickLinks: f.footer.showQuickLinks,
        noteAr: _t['footerNoteAr']!.text.trim(),
        noteEn: baseHeaderEn != null ? baseHeaderEn.footer.noteEn : _t['footerNoteEn']!.text.trim(),
      ),
      // Daily mode hides (and so does not validate) the fixed-verse fields:
      // save them cleared so an over-long hidden draft cannot fail the save.
      dailyVerse: f.dailyVerse.mode == DailyVerseConfig.fixed
          ? f.dailyVerse.copyWith(
              textAr: _t['verseTextAr']!.text.trim(),
              refAr: _t['verseRefAr']!.text.trim(),
              textEn: baseHeaderEn != null ? baseHeaderEn.dailyVerse.textEn : _t['verseTextEn']!.text.trim(),
              refEn: baseHeaderEn != null ? baseHeaderEn.dailyVerse.refEn : _t['verseRefEn']!.text.trim())
          : const DailyVerseConfig(),
    );
  }

  PageCustom _pageCustom(String p) {
    String v(String k) => _pages[p]![k]!.text.trim();
    final saved = f.englishEnabled ? null : _savedBaseline.pageHeader(p);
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
      final bad = _pages[p]!.entries.any(
            (e) => (f.englishEnabled || !e.key.endsWith('En')) && e.value.text.trim().length > pageFieldMax[e.key]!,
          );
      if (bad && !_pageCtl[p]!.isExpanded) _pageCtl[p]!.expand();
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

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) {
      _openInvalidPages();
      return;
    }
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
      messenger.showSnackBar(SnackBar(content: Text(ok)));
      if (mounted) {
        setState(() {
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
        }
      }
    }
  }

  void _resetForm() {
    if (_saving) {
      _pendingReset = true;
      return;
    }
    setState(() {
      f = _savedBaseline;
      _t['heroTitleAr']!.text = _savedBaseline.heroTitleAr;
      _t['heroTitleEn']!.text = _savedBaseline.heroTitleEn;
      _t['heroSubtitleAr']!.text = _savedBaseline.heroSubtitleAr;
      _t['heroSubtitleEn']!.text = _savedBaseline.heroSubtitleEn;
      _t['bannerAr']!.text = _savedBaseline.bannerAr;
      _t['bannerEn']!.text = _savedBaseline.bannerEn;
      _t['bannerLink']!.text = _savedBaseline.bannerLink;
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
      _resetGen++;
      _dirty = false;
    });
  }

  Future<void> _cancelEdits() async {
    final discard = await confirmDiscardChanges(context);
    if (!discard || !mounted) return;
    _resetForm();
  }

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
          TextEditingController? controller,
          Key? fieldKey,
          int lines = 1,
          bool required = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextFormField(
          key: fieldKey ?? ValueKey('features-$key'),
          controller: controller ?? _t[key],
          minLines: lines,
          maxLines: lines == 1 ? 1 : 8,
          onChanged: (_) => _dirty ? null : setState(() => _dirty = true),
          textDirection: url ? TextDirection.ltr : null,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: (v) {
            final s = (v ?? '').trim();
            if (required && s.isEmpty) return context.tr('required');
            if (s.length > maxLength) return context.tr('tooLong');
            if (url && s.isNotEmpty && !isValidUrl(s, allowPath: true)) return context.tr('invalidUrl');
            return null;
          },
          decoration: InputDecoration(labelText: label, hintText: url ? '/mass-schedule  /  https://…' : null),
        ),
      );

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final order = f.homeOrder;
    return UnsavedGuard(
      dirty: _dirty,
      handlePop: false,
      onBrowserBackDiscard: _resetForm,
      child: Scaffold(
        backgroundColor: context.pal.background,
        floatingActionButton: _dirty
            ? null
            : FloatingActionButton.extended(
                key: const Key('features-save-idle'),
                heroTag: 'features-save',
                backgroundColor: context.pal.muted,
                foregroundColor: context.pal.onBar,
                onPressed: (_saving || widget.reverting) ? null : _save,
                icon: _saving
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.onBar),
                      )
                    : const Icon(Icons.save),
                label: Text(context.tr('save')),
              ),
        bottomNavigationBar: UnsavedBar(
          dirty: _dirty,
          saving: _saving || widget.reverting,
          saveKey: const Key('features-save'),
          onSave: _save,
          onCancel: _cancelEdits,
        ),
        body: Form(
        key: _formKey,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: [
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
                    context.tr('updatedBy', {'t': fmtDateTime(widget.updatedAt!), 'u': widget.updatedBy}),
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
                        onPressed: (_saving || widget.reverting) ? null : widget.onRevert,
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
              _card(context.tr('sectionsTitle'), Icons.toggle_on_outlined, [
                Wrap(spacing: 8, children: [
                  TextButton(
                    onPressed: () => _set(f.copyWith(
                      sections: {for (final s in Sections.all) s: s == Sections.assistant ? f.enabled(s) : true},
                    )),
                    child: Text(context.tr('enableAll')),
                  ),
                ]),
                for (final s in Sections.all)
                  if (s != Sections.assistant) ...[
                  AdminStateSwitch(
                    key: ValueKey('section-$s'),
                    contentPadding: const EdgeInsetsDirectional.only(start: 4),
                    title: Text(context.pick(Sections.labels[s]![0], Sections.labels[s]![1])),
                    value: f.enabled(s),
                    onLabel: context.tr('switch_enabled'),
                    offLabel: context.tr('switch_disabled'),
                    onChanged: (v) => _set(f.copyWith(sections: {...f.sections, s: v})),
                  ),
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
              ], hint: context.tr('sectionsHint')),
              _card(context.tr('homeLayout'), Icons.dashboard_customize_outlined, [
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorderItem: (from, to) => _moveBlock(order, from, to),
                  children: [
                    for (var i = 0; i < order.length; i++)
                      _homeBlockTile(context, order[i], i, order.length),
                  ],
                ),
              ], hint: context.tr('homeLayoutHint')),
              _card(context.tr('heroTexts'), Icons.title_rounded, [
                _text('heroTitleAr', context.tr('heroTitleAr'), maxLength: 200),
                if (f.englishEnabled) _text('heroTitleEn', context.tr('heroTitleEn'), maxLength: 200),
                _text('heroSubtitleAr', context.tr('heroSubtitleAr'), maxLength: 300),
                if (f.englishEnabled) _text('heroSubtitleEn', context.tr('heroSubtitleEn'), maxLength: 300),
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
              ], hint: context.tr('heroTextsHint')),
              _card(context.tr('dailyVerseTitle'), Icons.menu_book_rounded, [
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
                      label: Text(context.tr(m == DailyVerseConfig.daily ? 'dailyVerseModeDaily' : 'dailyVerseModeFixed')),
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
                    _text('verseTextEn', context.tr('dailyVerseTextEn'), maxLength: DailyVerseConfig.maxText, lines: 3),
                    _text('verseRefEn', context.tr('dailyVerseRefEn'), maxLength: DailyVerseConfig.maxRef),
                  ],
                ],
              ], hint: context.tr('dailyVerseHint')),
              _card(context.tr('pageHeadersTitle'), Icons.view_headline_rounded, [
                for (final p in CustomizablePages.all) _pageTile(context, p),
              ], hint: context.tr('pageHeadersHint')),
              _card(context.tr('announcementBanner'), Icons.campaign_outlined, [
                AdminStateSwitch(
                  key: const ValueKey('features-bannerEnabled'),
                  contentPadding: const EdgeInsetsDirectional.only(start: 4),
                  title: Text(context.tr('showBanner')),
                  value: f.bannerEnabled,
                  onLabel: context.tr('switch_visible'),
                  offLabel: context.tr('switch_hidden'),
                  onChanged: (v) => _set(f.copyWith(bannerEnabled: v)),
                ),
                _text('bannerAr', context.tr('bannerAr'), maxLength: 500),
                if (f.englishEnabled) _text('bannerEn', context.tr('bannerEn'), maxLength: 500),
                _text('bannerLink', context.tr('bannerLink'), maxLength: 500, url: true),
              ]),
              _card(context.tr('footerTitle'), Icons.call_to_action_outlined, [
                for (final (k, label, v, set) in [
                  ('showPhones', 'footerShowPhones', f.footer.showPhones, (bool v) => _setFooter(showPhones: v)),
                  ('showSocials', 'footerShowSocials', f.footer.showSocials, (bool v) => _setFooter(showSocials: v)),
                  ('showQuickLinks', 'footerShowQuickLinks', f.footer.showQuickLinks,
                      (bool v) => _setFooter(showQuickLinks: v)),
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
              ], hint: context.tr('footerHint')),
              _card(context.tr('imageDisplay'), Icons.photo_size_select_large_rounded, [
                for (final c in ImageStyles.collections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('imageStyle-$c'),
                      isExpanded: true,
                      initialValue: f.imageStyleFor(c, ''),
                      decoration: InputDecoration(
                        labelText: context.pick(ImageStyles.collectionLabels[c]![0], ImageStyles.collectionLabels[c]![1]),
                      ),
                      items: [
                        for (final v in ImageStyles.all)
                          DropdownMenuItem(
                            value: v,
                            child: Text(context.pick(ImageStyles.labels[v]![0], ImageStyles.labels[v]![1]),
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        _set(f.copyWith(imageStyles: {...f.imageStyles, c: v}));
                      },
                    ),
                  ),
              ], hint: context.tr('imageDisplayHint')),
              _card(context.tr('themeColor'), Icons.palette_outlined, [
                OccasionThemeEditor(
                    key: ValueKey('theme-editor-$_resetGen'),
                    value: f,
                    onChanged: (edit) => _set(edit(f)),
                    activeSeasonKeys: widget.activeSeasonKeys),
                // The season theme's wash over the hero painting (ADR-050).
                AdminStateSwitch(
                  key: const ValueKey('features-heroSeasonTint'),
                  contentPadding: const EdgeInsetsDirectional.only(start: 4),
                  title: Text(context.tr('heroSeasonTint')),
                  subtitle: Text(context.tr('heroSeasonTintHint')),
                  value: f.heroSeasonTint,
                  onLabel: context.tr('switch_enabled'),
                  offLabel: context.tr('switch_disabled'),
                  onChanged: (v) => _set(f.copyWith(heroSeasonTint: v)),
                ),
              ], hint: context.tr('themeHint')),
            ]),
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
          subtitle: customized
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                    key: ValueKey('pageCustomized-$p'),
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: context.pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: context.pal.primary.withValues(alpha: 0.35)),
                    ),
                    child: Text(context.tr('pageCustomized'),
                        style: TextStyle(fontSize: 12, color: context.pal.primary, fontWeight: FontWeight.w700)),
                  ),
                )
              : null,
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
                  onPressed: () => setState(() {
                    for (final e in ctrls.entries) {
                      if (f.englishEnabled || !e.key.endsWith('En')) {
                        e.value.clear();
                      }
                    }
                    _dirty = true;
                  }),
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
    final offNote = sectionOff
        ? Text(context.tr('blockSectionOff'), style: TextStyle(color: context.pal.alert, fontSize: 12))
        : null;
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
}
