import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../data/admin_repository.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/features.dart';
import '../../domain/revisions.dart';
import 'admin_action_guard.dart';
import 'admin_form_draft.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'features_editor.dart' show featuresSaveWrites, normalizeFeaturesForSave;
import 'save_diff.dart';

/// Interface implemented by editors hosted inside [FeaturesDocShell].
abstract class FeaturesDomainEditorState {
  bool get dirty;
  bool get saving;
  FeatureSettings collect();
}

/// Shared `settings/features` live stream, own-save echo guard, conflict
/// banner, scoped partial-write saving, and `admin_revisions` revert wrapper
/// used by [FeaturesScreen], [BannerScreen], and [AppearanceScreen].
class FeaturesDocShell<S extends State<StatefulWidget>> extends StatefulWidget {
  final AdminBackend repo;
  final Set<String> allowedKeys;
  final bool isOwner;
  final Future<void> Function(FeatureSettings f, AdminDoc? preDoc)? onAfterFeaturesSave;
  final VoidCallback? onRetry;
  final String errorSection;
  final String errorSource;
  final Widget Function(
    BuildContext context, {
    required GlobalKey<S> editorKey,
    required FeatureSettings initial,
    required bool exists,
    required DateTime? updatedAt,
    required String updatedBy,
    required bool canRevert,
    required bool reverting,
    required VoidCallback? onRevert,
    required Future<void> Function(FeatureSettings f) onSave,
    required VoidCallback onClean,
  }) builder;

  const FeaturesDocShell({
    super.key,
    required this.repo,
    required this.allowedKeys,
    required this.builder,
    this.isOwner = true,
    this.onAfterFeaturesSave,
    this.onRetry,
    this.errorSection = 'admin_features',
    this.errorSource = 'features_stream',
  });

  @override
  State<FeaturesDocShell<S>> createState() => _FeaturesDocShellState<S>();
}

class _FeaturesDocShellState<S extends State<StatefulWidget>> extends State<FeaturesDocShell<S>> {
  late Stream<AdminDoc?> _stream = widget.repo.watchDoc('settings/features');
  final AdminActionGuard _actionGuard = AdminActionGuard();
  AdminRevision? _revision;
  int _revEpoch = 0;
  bool _reverting = false;
  GlobalKey<S> _editorKey = GlobalKey<S>();
  AdminDoc? _shown;
  bool _loaded = false;

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  FeaturesDomainEditorState? get _editor {
    final s = _editorKey.currentState;
    return s is FeaturesDomainEditorState ? s as FeaturesDomainEditorState : null;
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
    _loadRevision();
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    super.dispose();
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
    return isRevisionApplicableToKeys(rev, widget.allowedKeys);
  }

  Future<void> _handleRevert() => _actionGuard.runExclusive(() async {
        if (_reverting) return;
        final rev = _revision;
        final doc = _shown;
        if (rev == null || doc == null || !_canRevert) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        final isAr = context.isAr;
        final currentF = FeatureSettings.fromMap(doc.data);
        final revertedRawMap = applyRevisionPatch(doc.data, rev);
        final revertedF = FeatureSettings.fromMap(applyRevisionPatch(currentF.toMap(), rev));
        final hasHero = doc.data.containsKey('heroImageUrl') || revertedRawMap.containsKey('heroImageUrl');
        var diff = buildFeaturesSaveDiffRows(
          currentF,
          revertedF,
          isAr: isAr,
          tr: context.tr,
          beforeHeroImageUrl: hasHero ? (doc.data['heroImageUrl'] ?? '').toString().trim() : null,
          afterHeroImageUrl: hasHero ? (revertedRawMap['heroImageUrl'] ?? '').toString().trim() : null,
        );
        if (diff.isEmpty) {
          diff = buildFallbackRevertDiffRows(
            rev.affectedKeys,
            isAr: isAr,
            tr: context.tr,
          );
        }
        final metaLine = (rev.savedBy.isNotEmpty || rev.savedAt != null)
            ? context.tr('revertSavedMeta', {
                'u': rev.savedBy.isNotEmpty ? rev.savedBy : '—',
                't': rev.savedAt != null ? ltrIsolate(fmtDateTime(rev.savedAt!)) : '—',
              })
            : null;
        final dirty = _editor?.dirty ?? false;
        final confirmed = await confirmSaveDiff(
          context,
          diff,
          title: context.tr('revertConfirmTitle'),
          summary: dirty ? context.tr('revertConfirmSummaryDiscardUnsaved') : context.tr('revertConfirmSummary'),
          actionLabel: context.tr('revertLastSave'),
          metadataLine: metaLine,
        );
        if (!confirmed || !mounted) return;

        final writes = featuresSaveWrites(revertedF, doc.data, allowedKeys: widget.allowedKeys);
        if (writes.isEmpty) return;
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
          if (_editorKey.currentState case final AdminFormDraftClearable c) c.clearDraft();
          setState(() {
            _shown = AdminDoc(
              doc.id,
              {
                ...result.docData,
                'updatedAt': ?result.updatedAt,
              },
            );
            _revision = result.swappedRevision;
            _editorKey = GlobalKey<S>();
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
      });

  @override
  void didUpdateWidget(covariant FeaturesDocShell<S> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _stream = widget.repo.watchDoc('settings/features');
      _shown = null;
      _loaded = false;
      _revision = null;
      _editorKey = GlobalKey<S>();
      _loadRevision();
    } else if (widget.isOwner != oldWidget.isOwner || widget.allowedKeys != oldWidget.allowedKeys) {
      _loadRevision();
    }
  }

  Future<void> _saveFeatures(FeatureSettings f, AdminDoc? preDoc) async {
    final writes = featuresSaveWrites(f, preDoc?.data, allowedKeys: widget.allowedKeys);
    var expected = preDoc?.updatedAt;
    if (writes.isNotEmpty) {
      AdminRevision? candidateRev;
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
          candidateRev = nextRev;
        }
      }
      final res = await widget.repo.saveFreshWithRevision(
        'settings/features',
        writes,
        expectedUpdatedAt: expected,
        allowCreate: preDoc == null,
        revision: candidateRev,
      );
      expected = res.updatedAt;
      if (mounted && res.savedRevision != null) {
        setState(() => _revision = res.savedRevision);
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
    }
    if (widget.onAfterFeaturesSave != null) {
      await widget.onAfterFeaturesSave!(f, preDoc);
    }
  }

  void _handleEditorClean() {
    if (mounted) setState(() {});
  }

  void _retry() {
    setState(() {
      _stream = widget.repo.watchDoc('settings/features');
      _shown = null;
      _loaded = false;
      _revision = null;
      _editorKey = GlobalKey<S>();
    });
    _loadRevision();
    widget.onRetry?.call();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return StreamBuilder<AdminDoc?>(
      key: ObjectKey(_stream),
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return AdminStreamErrorView(
            error: snap.error!,
            stackTrace: snap.stackTrace,
            section: widget.errorSection,
            source: widget.errorSource,
            onRetry: _retry,
          );
        }
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final latest = snap.data;
        final changed = !_loaded || latest?.updatedAt != _shown?.updatedAt || (latest == null) != (_shown == null);
        final editor = _editor;
        final saving = editor?.saving ?? false;
        final dirty = editor?.dirty ?? false;
        final echo = _loaded &&
            editor != null &&
            isEchoOfEditor(
              _shown?.data ?? const {},
              latest?.data,
              normalizeFeaturesForSave(editor.collect()).toMap(),
            );
        if (changed && (!dirty && !saving && !_reverting || echo)) {
          if (_loaded && !echo) {
            _editorKey = GlobalKey<S>();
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
                    if (_editorKey.currentState case final AdminFormDraftClearable c) c.clearDraft();
                    setState(() {
                      _shown = latest;
                      _editorKey = GlobalKey<S>();
                    });
                    _loadRevision();
                  },
                  child: Text(context.tr('reload')),
                ),
              ],
            ),
          Expanded(
            child: AdminActionGuardScope(
              guard: _actionGuard,
              child: Builder(
                builder: (ctx) => widget.builder(
                  ctx,
                  editorKey: _editorKey,
                  initial: FeatureSettings.fromMap(doc?.data),
                  exists: doc != null,
                  updatedAt: doc?.updatedAt,
                  updatedBy: doc?.updatedBy ?? '',
                  canRevert: _canRevert,
                  reverting: _reverting,
                  onRevert: (_canRevert && !_actionGuard.isBusy) ? _handleRevert : null,
                  onSave: (f) => _saveFeatures(f, doc),
                  onClean: _handleEditorClean,
                ),
              ),
            ),
          ),
        ]);
      },
    );
  }
}
