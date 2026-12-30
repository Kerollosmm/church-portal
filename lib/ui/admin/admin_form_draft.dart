import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'admin_draft_store.dart';
import 'unsaved_guard.dart';

/// Optional interface implemented by editor states that hold an
/// [AdminFormDraftHelper] so wrapper shells (such as `FeaturesDocShell`) can
/// clear drafts on revert or stale-doc reload without breaking existing
/// [FeaturesDomainEditorState] implementations.
abstract interface class AdminFormDraftClearable {
  void clearDraft();
}

/// Reusable draft autosave / restore coordinator for standalone (non-DocEditor)
/// admin forms.
///
/// Provides:
/// - Scoped `sessionStorage` persistence under `admin_draft_v1:<uid>:form:<formId>`
///   via [AdminDraftStore], enforcing the per-form Gate 3 field allow-list.
/// - 1500 ms debounced autosave ([kDraftDebounce]) + synchronous `beforeunload`
///   flush via [addBeforeUnloadFlush].
/// - Active-UID isolation matching `DocEditor` so user switches never cross-write.
/// - Baseline-preserving restore callback so the loaded Firestore snapshot
///   remains the clean baseline for dirty detection (`UnsavedBar`/`UnsavedGuard`).
class AdminFormDraftHelper {
  final String formId;
  final AdminDraftStore? _storeOverride;
  final String? _uidOverride;
  final bool Function() isMounted;
  final bool Function() isDirty;
  final bool Function() isSaving;
  final Map<String, dynamic> Function() collect;
  final void Function(Map<String, dynamic> values) onRestore;
  final VoidCallback? onChanged;
  final Duration debounce;

  String? _boundUid;
  Timer? _timer;
  VoidCallback? _removeBeforeUnload;
  AdminDraftRecord? _pendingDraft;
  bool _disposed = false;

  AdminFormDraftHelper({
    required this.formId,
    required this.isMounted,
    required this.isDirty,
    required this.isSaving,
    required this.collect,
    required this.onRestore,
    this.onChanged,
    AdminDraftStore? store,
    String? draftUid,
    this.debounce = kDraftDebounce,
  })  : _storeOverride = store,
        _uidOverride = draftUid;

  AdminDraftStore get _store => _storeOverride ?? AdminDraftStore.instance;

  String? get _effectiveUid {
    if (_uidOverride != null) return _uidOverride;
    return AdminDraftStore.activeUid == _boundUid ? _boundUid : null;
  }

  String? get _activeDraftUid {
    if (!isFormDraftAllowed(formId)) return null;
    final uid = _effectiveUid;
    if (uid == null || uid.isEmpty) return null;
    return uid;
  }

  /// Pending unsaved draft recovered from `sessionStorage`, if any.
  AdminDraftRecord? get pendingDraft => _pendingDraft;

  /// Whether a recovered draft is waiting for the admin to restore or discard.
  bool get hasPendingDraft => _pendingDraft != null;

  bool get _canMutate => !_disposed && isMounted();

  /// Binds the active admin UID, registers the `beforeunload` flush hook, and
  /// loads any fresh draft for [formId].
  void init() {
    _disposed = false;
    _boundUid = _uidOverride ?? AdminDraftStore.activeUid;
    _removeBeforeUnload?.call();
    _removeBeforeUnload = addBeforeUnloadFlush(flushNow);
    loadPending();
  }

  /// Loads any non-expired draft for `(uid, formId)` from [AdminDraftStore].
  void loadPending() {
    final uid = _activeDraftUid;
    if (uid == null) {
      _pendingDraft = null;
      return;
    }
    _pendingDraft = _store.loadFormDraft(uid: uid, formId: formId);
  }

  /// Schedules a debounced write to `sessionStorage`.
  void scheduleSave() {
    _timer?.cancel();
    _timer = Timer(debounce, flushNow);
  }

  /// Synchronously flushes the current form values to `sessionStorage` when dirty.
  /// Leaves any unresolved recovered draft intact until the admin clicks Restore
  /// or Discard.
  void flushNow() {
    if (!_canMutate) return;
    final uid = _activeDraftUid;
    if (uid == null) return;
    if (_pendingDraft != null) return;
    if (!isDirty()) {
      _store.clearFormDraft(uid, formId);
      return;
    }
    _store.saveFormDraft(uid: uid, formId: formId, values: collect());
  }

  /// Applies [pendingDraft] through [onRestore] while preserving the caller's
  /// Firestore baseline, then clears the banner state.
  void restorePending() {
    if (!_canMutate || isSaving()) return;
    final draft = _pendingDraft;
    if (draft == null) return;
    _pendingDraft = null;
    onRestore(draft.values);
    onChanged?.call();
    if (isDirty()) scheduleSave();
  }

  /// Discards [pendingDraft], removes it from `sessionStorage`, and persists
  /// any current in-form dirty edits now that the banner is resolved.
  void discardPending() {
    if (!_canMutate || isSaving()) return;
    clear();
    if (isDirty()) flushNow();
    onChanged?.call();
  }

  /// Cancels pending timers, clears [pendingDraft], and removes the stored draft.
  void clear() {
    _timer?.cancel();
    _timer = null;
    _pendingDraft = null;
    if (_disposed) return;
    final uid = _effectiveUid;
    if (uid != null && uid.isNotEmpty) {
      _store.clearFormDraft(uid, formId);
    }
  }

  /// Releases the debounce timer and `beforeunload` hook.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _removeBeforeUnload?.call();
    _removeBeforeUnload = null;
  }
}

/// Shared Arabic RTL / bilingual banner prompting the admin to restore or
/// discard a recovered `sessionStorage` form draft.
class AdminDraftRestoreBanner extends StatelessWidget {
  final VoidCallback onRestore;
  final VoidCallback onDiscard;
  final bool enabled;
  final Key? bannerKey;
  final EdgeInsetsGeometry margin;

  const AdminDraftRestoreBanner({
    super.key,
    required this.onRestore,
    required this.onDiscard,
    this.enabled = true,
    this.bannerKey = const ValueKey('draft-restore-banner'),
    this.margin = const EdgeInsets.only(bottom: 14),
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Card(
        key: bannerKey,
        color: context.pal.goldText.withValues(alpha: 0.1),
        margin: margin,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: context.pal.goldText.withValues(alpha: 0.45)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.restore_outlined, color: context.pal.goldText, size: 20),
              Text(
                context.tr('draftFoundNotice'),
                style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w600),
              ),
              FilledButton(
                key: const ValueKey('draft-restore-btn'),
                onPressed: enabled ? onRestore : null,
                child: Text(context.tr('draftRestore')),
              ),
              TextButton(
                key: const ValueKey('draft-discard-btn'),
                onPressed: enabled ? onDiscard : null,
                child: Text(context.tr('draftDiscard')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
