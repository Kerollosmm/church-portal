import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/contact_categories.dart';
import '../../domain/features.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_form_draft.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'doc_editor.dart' show choiceLabel;
import 'responsive_layout.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';

/// Admin editor of the contact-form categories (`settings/contact`, ADR-028):
/// add, rename, reorder, hide or delete types, choose their behaviour
/// (general / booking / complaint / suggestion), allow anonymous sending for
/// complaints and suggestions, and edit the booking occasions.
class ContactCategoriesScreen extends StatefulWidget {
  final AdminBackend repo;
  final AdminDraftStore? draftStore;
  final String? draftUid;
  const ContactCategoriesScreen({
    super.key,
    required this.repo,
    this.draftStore,
    this.draftUid,
  });

  @override
  State<ContactCategoriesScreen> createState() => _ContactCategoriesScreenState();
}

class _ContactCategoriesScreenState extends State<ContactCategoriesScreen> {
  late Stream<AdminDoc?> _stream = widget.repo.watchDoc('settings/contact');
  StreamSubscription<AdminDoc?>? _featuresSub;
  bool _englishEnabled = true;
  AdminDoc? _shown;
  bool _loaded = false;
  List<ContactCategory>? _cats;
  List<ContactCategory>? _savedCats;

  /// Ids removed in this editor: a category added afterwards never reuses
  /// one (its old messages keep their own label / "Other" box).
  final Set<String> _retired = {};

  /// Retired booking subtype keys (persisted in settings/contact.retiredSubtypes).
  Set<String> _retiredSubtypes = {};
  Set<String> _savedRetiredSubtypes = {};
  bool _dirty = false;
  bool _saving = false;
  bool _showErrorSummary = false;
  final AdminActionGuard _actionGuard = AdminActionGuard();
  final _form = GlobalKey<FormState>();
  final _scroll = ScrollController();
  final Map<String, GlobalKey> _fieldKeys = {};
  final Map<String, FocusNode> _focusNodes = {};
  late final AdminFormDraftHelper _draftHelper;

  /// Bumped when the list is (re)loaded so the text fields re-read their values.
  int _gen = 0;

  bool get _controlsLocked => _saving || _actionGuard.isAnyBusy;

  void _onActionGuardChanged() {
    if (mounted) setState(() {});
  }

  Map<String, dynamic> _collectDraftValues() {
    if (_cats == null) return const {};
    final map = ContactSettings(_renumbered(), retiredSubtypes: _retiredSubtypes).toMap();
    return <String, dynamic>{
      'categories': map['categories'],
      'retiredSubtypes': _retiredSubtypes.toList()..sort(),
      'retiredSlots': _retired.toList()..sort(),
    };
  }

  void _applyRestoredDraft(Map<String, dynamic> values) {
    final parsed = ContactSettings.fromMap(values);
    _cats = [...parsed.categories];
    _retiredSubtypes = {...parsed.retiredSubtypes};
    _retired.clear();
    final rawRetiredSlots = values['retiredSlots'];
    if (rawRetiredSlots is List) {
      for (final slot in rawRetiredSlots) {
        if (slot is String && isContactId(slot)) _retired.add(slot);
      }
    }
    _gen++;
    _showErrorSummary = false;
    _dirty = _savedCats == null || !_same(_cats!, _savedCats!) || !_sameSet(_retiredSubtypes, _savedRetiredSubtypes);
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onActionGuardChanged);
    _draftHelper = AdminFormDraftHelper(
      formId: 'contact_admin',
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
    _watchFeatures();
  }

  void _watchFeatures() {
    _featuresSub?.cancel();
    _englishEnabled = true;
    _featuresSub = widget.repo.watchDoc('settings/features').listen(
      (doc) {
        final next = FeatureSettings.fromMap(doc?.data).englishEnabled;
        if (mounted && next != _englishEnabled) {
          setState(() => _englishEnabled = next);
        }
      },
      onError: (_) {},
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _draftHelper.dispose();
    _actionGuard.removeListener(_onActionGuardChanged);
    _actionGuard.dispose();
    _featuresSub?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ContactCategoriesScreen old) {
    super.didUpdateWidget(old);
    if (old.repo != widget.repo) {
      _stream = widget.repo.watchDoc('settings/contact');
      _watchFeatures();
      _shown = null;
      _loaded = false;
      _cats = null;
      _savedCats = null;
      _retiredSubtypes.clear();
      _savedRetiredSubtypes.clear();
      _dirty = false;
    }
  }

  GlobalKey _fieldKey(String id) => _fieldKeys.putIfAbsent(id, GlobalKey.new);

  FocusNode _focusNode(String id) => _focusNodes.putIfAbsent(id, FocusNode.new);

  List<AdminFormErrorItem> _collectErrors(BuildContext context) {
    final cats = _cats;
    if (cats == null) return const [];
    final out = <AdminFormErrorItem>[];
    for (var i = 0; i < cats.length; i++) {
      final c = cats[i];
      final rawName = context.pick(c.labelAr.trim(), c.labelEn.trim()).trim();
      final catName = rawName.isEmpty ? '${context.tr('unnamedContactType')} (${i + 1})' : rawName;
      final ar = c.labelAr.trim();
      if (ar.isEmpty || ar.length > contactLabelMax) {
        final id = 'catAr-${c.slot}';
        out.add(AdminFormErrorItem(
          id: id,
          label: '$catName — ${context.tr('labelAr')}',
          targetKey: _fieldKey(id),
          focusNode: _focusNode(id),
        ));
      }
      if (_englishEnabled && c.labelEn.trim().length > contactLabelMax) {
        final id = 'catEn-${c.slot}';
        out.add(AdminFormErrorItem(
          id: id,
          label: '$catName — ${context.tr('labelEn')}',
          targetKey: _fieldKey(id),
          focusNode: _focusNode(id),
        ));
      }
      if (!c.isBooking) continue;
      for (var j = 0; j < c.subtypes.length; j++) {
        final s = c.subtypes[j];
        final subAr = s.labelAr.trim();
        if (subAr.isEmpty || subAr.length > subtypeLabelMax) {
          final id = 'subAr-${c.slot}-${s.key}';
          out.add(AdminFormErrorItem(
            id: id,
            label: '$catName (${j + 1}) — ${context.tr('labelAr')}',
            targetKey: _fieldKey(id),
            focusNode: _focusNode(id),
          ));
        }
        if (_englishEnabled && s.labelEn.trim().length > subtypeLabelMax) {
          final id = 'subEn-${c.slot}-${s.key}';
          out.add(AdminFormErrorItem(
            id: id,
            label: '$catName (${j + 1}) — ${context.tr('labelEn')}',
            targetKey: _fieldKey(id),
            focusNode: _focusNode(id),
          ));
        }
      }
    }
    return out;
  }

  void _jumpToError(AdminFormErrorItem item) {
    jumpToAdminFormError(
      item,
      isMounted: () => mounted,
      onAfterReveal: () => _form.currentState?.validate(),
    );
  }

  void _edit(int i, ContactCategory c) {
    setState(() {
      _cats![i] = c;
      _dirty = true;
      if (_showErrorSummary && _collectErrors(context).isEmpty) _showErrorSummary = false;
    });
    _draftHelper.scheduleSave();
  }

  /// Orders 10, 20, 30… following the on-screen order.
  List<ContactCategory> _renumbered() =>
      [for (var i = 0; i < _cats!.length; i++) _cats![i].copyWith(order: (i + 1) * 10)];

  bool _canRetireSubtypes(Iterable<ContactSubtype> subs) {
    final projected = {
      ..._retiredSubtypes,
      for (final s in subs)
        if (s.key.isNotEmpty) s.key,
    };
    return projected.length <= contactMaxRetiredSubtypes;
  }

  void _showRetiredLimitSnack() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('retiredSubtypesLimitReached', {'max': '$contactMaxRetiredSubtypes'})),
      ),
    );
  }

  void _retireSubtypes(Iterable<ContactSubtype> subs) {
    for (final s in subs) {
      if (s.key.isNotEmpty) _retiredSubtypes.add(s.key);
    }
  }

  void _onKindChanged(int i, String? v) {
    final cats = _cats!;
    if (v == null || v == cats[i].kind) return;
    if (v != ContactKinds.booking) {
      if (cats[i].isBooking && cats[i].hasProtectedSubtypes) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('protectedCategoryKindLocked'))),
        );
        setState(() => _gen++);
        return;
      }
      if (!_canRetireSubtypes(cats[i].subtypes)) {
        _showRetiredLimitSnack();
        setState(() => _gen++);
        return;
      }
      _retireSubtypes(cats[i].subtypes);
    }
    _edit(
      i,
      cats[i].copyWith(
        kind: v,
        anonymous: ContactKinds.anonymousCapable.contains(v) && cats[i].anonymous,
        subtypes: v == ContactKinds.booking ? cats[i].subtypes : const [],
      ),
    );
  }

  Future<void> _confirmRemoveSubtype(int i, int j) => _actionGuard.runDialog(() async {
        if (_cats == null || i < 0 || i >= _cats!.length) return;
        final c = _cats![i];
        if (j < 0 || j >= c.subtypes.length) return;
        final target = c.subtypes[j];
        if (target.isProtected) return;
        if (!_canRetireSubtypes([target])) {
          _showRetiredLimitSnack();
          return;
        }
        final repo = widget.repo;
        final slot = c.slot;
        final key = target.key;
        final raw = context.pick(target.labelAr.trim(), target.labelEn.trim()).trim();
        final name = raw.isEmpty ? context.tr('unnamedBookingSubtype') : raw;
        final ok = await confirmNamedAction(
          context,
          summary: context.tr('confirmDeleteBookingSubtype', {'name': name}),
          actionLabel: context.tr('remove'),
          destructive: true,
        );
        if (!ok || !mounted || !identical(widget.repo, repo) || _cats == null) return;
        final catIdx = _cats!.indexWhere((item) => item.slot == slot);
        if (catIdx < 0) return;
        final subIdx = _cats![catIdx].subtypes.indexWhere((s) => s.key == key);
        if (subIdx < 0) return;
        final currentTarget = _cats![catIdx].subtypes[subIdx];
        if (currentTarget.isProtected) return;
        if (!_canRetireSubtypes([currentTarget])) {
          _showRetiredLimitSnack();
          return;
        }
        _retireSubtypes([currentTarget]);
        _edit(catIdx, _cats![catIdx].copyWith(subtypes: [..._cats![catIdx].subtypes]..removeAt(subIdx)));
      });

  Iterable<String> _allActiveSubtypeKeys() => [
        for (final cat in _cats!)
          for (final s in cat.subtypes) s.key,
      ];

  static bool _sameSet(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);

  Future<void> _save() => _actionGuard.runExclusive(() async {
        if (_saving) return;
        final errors = _collectErrors(context);
        final valid = _form.currentState?.validate() ?? false;
        if (!valid || errors.isNotEmpty) {
          setState(() => _showErrorSummary = true);
          scrollAdminFormToTop(_scroll);
          return;
        }
        if (_showErrorSummary) setState(() => _showErrorSummary = false);
        final repo = widget.repo;
        final messenger = ScaffoldMessenger.of(context);
        if (_cats == null || !_cats!.any((c) => c.on)) {
          messenger.showSnackBar(SnackBar(content: Text(context.tr('catAtLeastOneVisible'))));
          return;
        }
        if (_cats!.any((c) => c.isBooking && c.hasProtectedSubtypes && !c.on)) {
          messenger.showSnackBar(SnackBar(content: Text(context.tr('protectedCategoryVisibilityLocked'))));
          return;
        }
        if (_retiredSubtypes.length > contactMaxRetiredSubtypes) {
          _showRetiredLimitSnack();
          return;
        }
        final saved = context.tr('saved');
        final failed = context.tr('saveFailed', {'e': '{e}'});
        final isAr = context.isAr;
        setState(() => _saving = true);
        try {
          final payload = ContactSettings(_renumbered(), retiredSubtypes: _retiredSubtypes).toMap();
          await repo.saveDocsFresh(['settings/contact'], (current) {
            if (isStaleDoc(
              current['settings/contact'],
              expectedExists: _shown != null,
              expectedUpdatedAt: _shown?.updatedAt,
            )) {
              throw const StaleDocumentException('settings/contact');
            }
            return {'settings/contact': payload};
          });
          if (!mounted || !identical(widget.repo, repo)) return;
          _draftHelper.clear();
          messenger.showSnackBar(SnackBar(content: Text(saved)));
          setState(() {
            _savedCats = _cats != null ? [..._cats!] : null;
            _savedRetiredSubtypes = {..._retiredSubtypes};
            _dirty = false;
          });
        } catch (e) {
          if (mounted && identical(widget.repo, repo)) {
            messenger.showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
          }
        } finally {
          if (mounted) setState(() => _saving = false);
        }
      });

  void _resetForm() {
    _draftHelper.clear();
    setState(() {
      if (_savedCats != null) {
        _cats = [..._savedCats!];
      }
      _retired.clear();
      _retiredSubtypes = {..._savedRetiredSubtypes};
      _gen++;
      _showErrorSummary = false;
      _dirty = false;
    });
  }

  Future<void> _cancelEdits() => _actionGuard.runDialog(() async {
        final repo = widget.repo;
        final discard = await confirmDiscardChanges(context);
        if (!discard || !mounted || !identical(widget.repo, repo)) return;
        _resetForm();
      });

  Future<void> _confirmRemoveCategory(int i) => _actionGuard.runDialog(() async {
        if (_cats == null || i < 0 || i >= _cats!.length) return;
        final c = _cats![i];
        if (c.isBooking && c.hasProtectedSubtypes) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr('protectedCategoryDeleteLocked'))),
          );
          return;
        }
        if (!_canRetireSubtypes(c.subtypes)) {
          _showRetiredLimitSnack();
          return;
        }
        final repo = widget.repo;
        final slot = c.slot;
        final raw = context.pick(c.labelAr.trim(), c.labelEn.trim()).trim();
        final name = raw.isEmpty ? context.tr('unnamedContactType') : raw;
        final ok = await confirmNamedAction(
          context,
          summary: context.tr('confirmDeleteContactType', {'name': name}),
          actionLabel: context.tr('remove'),
          destructive: true,
        );
        if (!ok || !mounted || !identical(widget.repo, repo) || _cats == null) return;
        final idx = _cats!.indexWhere((item) => item.slot == slot);
        final visibleAfter = _cats!.where((item) => item.slot != slot && item.on).length;
        if (idx < 0 || _cats!.length <= 1 || visibleAfter < 1) return;
        if (!_canRetireSubtypes(_cats![idx].subtypes)) {
          _showRetiredLimitSnack();
          return;
        }
        setState(() {
          final removed = _cats!.removeAt(idx);
          _retired.add(removed.slot);
          _retireSubtypes(removed.subtypes);
          _dirty = true;
          if (_showErrorSummary && _collectErrors(context).isEmpty) _showErrorSummary = false;
        });
        _draftHelper.scheduleSave();
      });

  void _retry() {
    setState(() {
      _stream = widget.repo.watchDoc('settings/contact');
      _shown = null;
      _loaded = false;
      _cats = null;
      _savedCats = null;
      _retired.clear();
      _retiredSubtypes.clear();
      _savedRetiredSubtypes.clear();
      _showErrorSummary = false;
      _dirty = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return UnsavedGuard(
      dirty: _dirty,
      handlePop: false,
      onBrowserBackDiscard: _resetForm,
      child: Scaffold(
        backgroundColor: context.pal.background,
        bottomNavigationBar: UnsavedBar(
          dirty: _dirty,
          saving: _saving,
          disabled: _actionGuard.isAnyBusy,
          onSave: _save,
          onCancel: _cancelEdits,
        ),
        body: StreamBuilder<AdminDoc?>(
          key: ObjectKey(_stream),
          stream: _stream,
          builder: (context, snap) {
            if (snap.hasError) {
              return AdminStreamErrorView(
                error: snap.error!,
                stackTrace: snap.stackTrace,
                section: 'admin_contact_categories',
                source: 'contact_stream',
                onRetry: _retry,
              );
            }
            if (snap.connectionState == ConnectionState.waiting && _cats == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final latest = snap.data;
            final changed = !_loaded ||
                !sameTimestamp(latest?.updatedAt, _shown?.updatedAt) ||
                (latest == null) != (_shown == null) ||
                (latest?.updatedAt == null &&
                    _shown?.updatedAt == null &&
                    !sameValue(latest?.data, _shown?.data));
            final editorMap = _cats == null
                ? const <String, dynamic>{}
                : ContactSettings(_renumbered(), retiredSubtypes: _retiredSubtypes).toMap();
            final echo = _loaded &&
                _cats != null &&
                isEchoOfEditor(_shown?.data ?? const {}, latest?.data, editorMap);
            // First load (or a remote change while nothing is edited here, or own-save echo).
            if (changed && (!_dirty && !_saving || echo)) {
              final parsed = ContactSettings.fromMap(latest?.data);
              final next = parsed.categories;
              final nextRetired = parsed.retiredSubtypes;
              if (!echo && (_cats == null || !_same(_cats!, next) || !_sameSet(_retiredSubtypes, nextRetired))) {
                _cats = [...next];
                _savedCats = [...next];
                _retiredSubtypes = {...nextRetired};
                _savedRetiredSubtypes = {...nextRetired};
                _gen++;
              } else if (_cats == null) {
                _cats = [...next];
                _savedCats = [...next];
                _retiredSubtypes = {...nextRetired};
                _savedRetiredSubtypes = {...nextRetired};
              }
              _shown = latest;
              _loaded = true;
            }
            final stale = _loaded && changed && (_dirty || _saving) && !echo;
            return Column(children: [
              if (stale)
                MaterialBanner(
                  content: Text(context.tr('updatedElsewhere')),
                  actions: [
                    TextButton(
                      onPressed: _controlsLocked
                          ? null
                          : () {
                              _draftHelper.clear();
                              setState(() {
                                _shown = latest;
                                final parsed = ContactSettings.fromMap(latest?.data);
                                _cats = [...parsed.categories];
                                _savedCats = [...parsed.categories];
                                _retired.clear();
                                _retiredSubtypes = {...parsed.retiredSubtypes};
                                _savedRetiredSubtypes = {...parsed.retiredSubtypes};
                                _gen++;
                                _showErrorSummary = false;
                                _dirty = false;
                              });
                            },
                      child: Text(context.tr('reload')),
                    ),
                  ],
                ),
              Expanded(child: _editor(context)),
            ]);
          },
        ),
      ),
    );
  }

  static bool _same(List<ContactCategory> a, List<ContactCategory> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i].toMap(), y = b[i].toMap();
      if (a[i].slot != b[i].slot || x.toString() != y.toString()) return false;
    }
    return true;
  }

  Widget _editor(BuildContext context) {
    final cats = _cats!;
    final full = cats.length >= contactMaxCategories;
    final summaryErrors = _showErrorSummary ? _collectErrors(context) : const <AdminFormErrorItem>[];
    return Form(
      key: _form,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hPad = 12 + adminHorizontalInset(constraints.maxWidth);
          return ListView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 96),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
            AdminScreenHeader(
              title: context.tr('contactCatsTitle'),
              help: context.tr('help_contactCats'),
              padding: const EdgeInsets.only(bottom: 8),
            ),
            Text(context.tr('contactCatsHint'), style: TextStyle(color: context.pal.muted, height: 1.6)),
            const SizedBox(height: 12),
            if (_draftHelper.hasPendingDraft)
              AdminDraftRestoreBanner(
                enabled: !_controlsLocked,
                onRestore: _draftHelper.restorePending,
                onDiscard: _draftHelper.discardPending,
              ),
            if (_draftHelper.hasSaveWarning)
              AdminDraftSaveWarningBanner(
                onDismiss: _draftHelper.dismissSaveWarning,
              ),
            if (summaryErrors.isNotEmpty)
              AdminErrorSummaryBanner(
                errors: summaryErrors,
                onSelect: _jumpToError,
              ),
            for (var i = 0; i < cats.length; i++) _card(context, i, cats[i]),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const Key('addContactCat'),
                onPressed: full || _controlsLocked
                    ? null
                    : () {
                        setState(() {
                          // A fresh stable id, never one removed in this editor.
                          final id = ContactSettings(cats).newId(retired: _retired)!;
                          cats.add(ContactCategory(slot: id, labelAr: '', order: (cats.length + 1) * 10));
                          _dirty = true;
                        });
                        _draftHelper.scheduleSave();
                      },
                icon: const Icon(Icons.add),
                label: Text(context.tr('addContactCat')),
              ),
            ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(BuildContext context, int i, ContactCategory c) {
    final cats = _cats!;
    final visibleCount = cats.where((item) => item.on).length;
    final isLastVisible = c.on && visibleCount <= 1;
    final lockProtected = c.isBooking && c.hasProtectedSubtypes;
    final canRemove = cats.length > 1 && !isLastVisible && !lockProtected && !_controlsLocked;
    String? req(String? v, int max) {
      final t = (v ?? '').trim();
      if (t.isEmpty) return context.tr('required');
      return t.length > max ? context.tr('tooLong') : null;
    }

    String? opt(String? v, int max) => (v ?? '').trim().length > max ? context.tr('tooLong') : null;
    return Card(
      key: ValueKey('contactCat-${c.slot}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          KeyedSubtree(
            key: _fieldKey('catAr-${c.slot}'),
            child: TextFormField(
              key: ValueKey('catLabelAr-${c.slot}-$_gen'),
              initialValue: c.labelAr,
              focusNode: _focusNode('catAr-${c.slot}'),
              decoration: InputDecoration(labelText: '${context.tr('labelAr')} *'),
              validator: (v) => req(v, contactLabelMax),
              onChanged: (v) => _edit(i, cats[i].copyWith(labelAr: v.trim())),
            ),
          ),
          if (_englishEnabled)
            KeyedSubtree(
              key: _fieldKey('catEn-${c.slot}'),
              child: TextFormField(
                key: ValueKey('catLabelEn-${c.slot}-$_gen'),
                initialValue: c.labelEn,
                focusNode: _focusNode('catEn-${c.slot}'),
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: context.tr('labelEn')),
                validator: (v) => opt(v, contactLabelMax),
                onChanged: (v) => _edit(i, cats[i].copyWith(labelEn: v.trim())),
              ),
            ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('catKind-${c.slot}-$_gen'),
            isExpanded: true,
            initialValue: c.kind,
            decoration: InputDecoration(
              labelText: context.tr('kindLabel'),
              helperText: lockProtected ? context.tr('protectedCategoryKindLocked') : null,
              helperMaxLines: 3,
            ),
            items: [
              for (final k in ContactKinds.all) DropdownMenuItem(value: k, child: Text(choiceLabel(context, k))),
            ],
            onChanged: lockProtected ? null : (v) => _onKindChanged(i, v),
          ),
          AdminStateSwitch(
            key: ValueKey('catOn-${c.slot}'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('catShownOnForm')),
            subtitle: lockProtected
                ? Text(context.tr('protectedCategoryVisibilityLocked'))
                : (isLastVisible ? Text(context.tr('catAtLeastOneVisible')) : null),
            value: c.on,
            onLabel: context.tr('switch_visible'),
            offLabel: context.tr('switch_hidden'),
            onChanged: isLastVisible || (lockProtected && c.on)
                ? null
                : (v) {
                    if (lockProtected && !v) return;
                    _edit(i, cats[i].copyWith(on: v));
                  },
          ),
          if (ContactKinds.anonymousCapable.contains(c.kind))
            AdminStateSwitch(
              key: ValueKey('catAnon-${c.slot}'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('catAllowAnon')),
              value: c.anonymous,
              onLabel: context.tr('switch_enabled'),
              offLabel: context.tr('switch_disabled'),
              onChanged: (v) => _edit(i, cats[i].copyWith(anonymous: v)),
            ),
          if (c.isBooking) ...[
            const SizedBox(height: 4),
            Text(context.tr('subtypesLabel'), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (lockProtected) ...[
              const SizedBox(height: 4),
              Text(
                context.tr('protectedSubtypesNote'),
                key: ValueKey('protectedSubtypesNote-${c.slot}'),
                style: TextStyle(fontSize: 12, color: context.pal.muted, height: 1.4),
              ),
            ],
            for (var j = 0; j < c.subtypes.length; j++) _subtypeRow(context, i, j, c),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: ValueKey('addSub-${c.slot}'),
                onPressed: c.subtypes.length >= contactMaxSubtypes || _controlsLocked
                    ? null
                    : () => _edit(
                        i,
                        cats[i].copyWith(subtypes: [
                          ...cats[i].subtypes,
                          ContactSubtype(newSubtypeKey(_allActiveSubtypeKeys(), retired: _retiredSubtypes), '', ''),
                        ])),
                icon: const Icon(Icons.add),
                label: Text(context.tr('addSubtype')),
              ),
            ),
          ],
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: context.tr('moveUp'),
                onPressed: i == 0 || _controlsLocked
                    ? null
                    : () {
                        setState(() {
                          cats.insert(i - 1, cats.removeAt(i));
                          _dirty = true;
                        });
                        _draftHelper.scheduleSave();
                      },
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                tooltip: context.tr('moveDown'),
                onPressed: i == cats.length - 1 || _controlsLocked
                    ? null
                    : () {
                        setState(() {
                          cats.insert(i + 1, cats.removeAt(i));
                          _dirty = true;
                        });
                        _draftHelper.scheduleSave();
                      },
                icon: const Icon(Icons.arrow_downward),
              ),
            ]),
            Tooltip(
              message: lockProtected ? context.tr('protectedCategoryDeleteLocked') : '',
              child: TextButton.icon(
                key: ValueKey('removeCat-${c.slot}'),
                onPressed: canRemove ? () => _confirmRemoveCategory(i) : null,
                icon: Icon(Icons.delete_outline, color: canRemove ? context.pal.alert : Theme.of(context).disabledColor),
                label: Text(
                  context.tr('remove'),
                  style: TextStyle(color: canRemove ? context.pal.alert : Theme.of(context).disabledColor),
                ),
              ),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _subtypeRow(BuildContext context, int i, int j, ContactCategory c) {
    final s = c.subtypes[j];
    final cats = _cats!;
    String? req(String? v) {
      final t = (v ?? '').trim();
      if (t.isEmpty) return context.tr('required');
      return t.length > subtypeLabelMax ? context.tr('tooLong') : null;
    }

    String? opt(String? v) => (v ?? '').trim().length > subtypeLabelMax ? context.tr('tooLong') : null;
    return Row(
      key: ValueKey('sub-${c.slot}-${s.key}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: AdminResponsiveRow(
            horizontalSpacing: 8,
            verticalSpacing: 8,
            rowCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KeyedSubtree(
                key: _fieldKey('subAr-${c.slot}-${s.key}'),
                child: TextFormField(
                  key: ValueKey('subAr-${c.slot}-${s.key}-$_gen'),
                  initialValue: s.labelAr,
                  focusNode: _focusNode('subAr-${c.slot}-${s.key}'),
                  decoration: InputDecoration(labelText: '${context.tr('labelAr')} *'),
                  validator: req,
                  onChanged: (v) {
                    final subs = [...cats[i].subtypes];
                    subs[j] = ContactSubtype(subs[j].key, v.trim().replaceAll('|', '/'), subs[j].labelEn);
                    _edit(i, cats[i].copyWith(subtypes: subs));
                  },
                ),
              ),
              if (_englishEnabled)
                KeyedSubtree(
                  key: _fieldKey('subEn-${c.slot}-${s.key}'),
                  child: TextFormField(
                    key: ValueKey('subEn-${c.slot}-${s.key}-$_gen'),
                    initialValue: s.labelEn,
                    focusNode: _focusNode('subEn-${c.slot}-${s.key}'),
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(labelText: context.tr('labelEn')),
                    validator: opt,
                    onChanged: (v) {
                      final subs = [...cats[i].subtypes];
                      subs[j] = ContactSubtype(subs[j].key, subs[j].labelAr, v.trim().replaceAll('|', '/'));
                      _edit(i, cats[i].copyWith(subtypes: subs));
                    },
                  ),
                ),
            ],
          ),
        ),
        if (s.isProtected)
          IconButton(
            key: ValueKey('subProtected-${c.slot}-${s.key}'),
            tooltip: context.tr('protectedSubtypeTooltip'),
            style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: Icon(Icons.lock_outline, color: context.pal.muted),
            onPressed: null,
          )
        else
          IconButton(
            key: ValueKey('removeSub-${c.slot}-${s.key}'),
            tooltip: context.tr('remove'),
            style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: Icon(
              Icons.close,
              color: _controlsLocked ? Theme.of(context).disabledColor : context.pal.alert,
            ),
            onPressed: _controlsLocked ? null : () => _confirmRemoveSubtype(i, j),
          ),
      ],
    );
  }
}
