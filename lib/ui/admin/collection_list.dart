import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/firestore_timeout.dart';
import '../../domain/admin_freshness.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/admin_visibility.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/item_detail.dart';
import '../../domain/time_format.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart';
import '../../domain/donations.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/revisions.dart' show RevisionDeleteField, sameRevisionValue;
import '../../domain/season_preset.dart' show SeasonPresetPhase;
import '../../domain/season_schedule_templates.dart' show SeasonPrayerDraft, isSeasonDraftInWindow;
import '../../domain/schedule.dart' show isSeasonAnnounced;
import '../../domain/site_search.dart' show normalizeSearchText;
import 'admin_action_guard.dart';
import 'admin_schedule_boundaries.dart';
import 'admin_schedule_filters.dart';
export 'admin_schedule_filters.dart'
    show
        LiturgyScheduleFilter,
        MeetingStageGroupFilter,
        ScheduleViewMode,
        kAdminCompactTableBreakpoint;
import 'admin_schema.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'admin_visibility_ui.dart';
export 'admin_validators.dart' show collectTakenSlugs;
import 'category_trash_manifest_store.dart';
import 'confirm_named.dart';
import 'doc_editor.dart';
import 'freshness_stamp.dart';
import 'pending_delete.dart';
import 'responsive_layout.dart';
import 'schedule_compact_table.dart';
import 'schedule_date_preview.dart';
import 'season_behavior_panel.dart'
    show
        OrphanedSeasonPresetBanner,
        SeasonPresetDeletePatch,
        clearOrphanedSeasonPreset,
        commitSeasonSoftDeleteAtomic,
        orphanedSeasonPresetFor,
        undoSeasonPresetDeleteAtomic;
import 'whatsapp_share_sheet.dart';
import 'screen_header.dart';
import 'unsaved_guard.dart';

enum ListFilter { all, visible, hidden, unconfirmed, deleted }

enum PriestStatusFilter { all, serving, departed }

String priestStatus(Map<String, dynamic> data) {
  final s = data['status']?.toString() ?? '';
  return s.isEmpty ? 'serving' : s;
}

/// True when a `pages` document belongs to Custom Sections (`section` or `link`
/// placement), excluding standalone top-navigation pages (`nav`).
bool isCustomSectionPage(AdminDoc doc) {
  final placement = CustomPage.fromMap(doc.id, doc.data).effectivePlacement;
  return placement == PagePlacements.section || placement == PagePlacements.link;
}

/// Localization key for the collection-type badge shown on rows in Custom
/// Sections Trash.
String trashTypeTagKey(String collectionName) => switch (collectionName) {
      'categories' => 'trashSectionTag',
      'pages' => 'pageTag',
      _ => 'trashEntryTag',
    };

/// Sorted for display: orderable collections by `order`, others by
/// order/weekday then start time, then id.
List<AdminDoc> sortAdminDocs(CollectionDef def, List<AdminDoc> docs) {
  int? n(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
  final list = [...docs];
  list.sort((a, b) {
    if (def.name == 'priests') {
      final ga = priestStatus(a.data) == 'departed' ? 1 : 0;
      final gb = priestStatus(b.data) == 'departed' ? 1 : 0;
      if (ga != gb) return ga.compareTo(gb);
    }
    final oa = n(a.data['order']) ?? (def.orderable ? 1 << 30 : n(a.data['weekday']) ?? 99);
    final ob = n(b.data['order']) ?? (def.orderable ? 1 << 30 : n(b.data['weekday']) ?? 99);
    if (oa != ob) return oa.compareTo(ob);
    final s = '${a.data['start'] ?? ''}'.compareTo('${b.data['start'] ?? ''}');
    return s != 0 ? s : a.id.compareTo(b.id);
  });
  return list;
}

bool _passesPriestStatus(
  CollectionDef def,
  Map<String, dynamic> data,
  PriestStatusFilter status,
) =>
    def.name != 'priests' ||
    status == PriestStatusFilter.all ||
    priestStatus(data) == status.name;

bool _passesListFilter(
  ListFilter filter,
  Map<String, dynamic> data, {
  required bool filterSoftDeleted,
}) {
  if (filter == ListFilter.deleted) {
    return !filterSoftDeleted || isSoftDeleted(data);
  }
  if (filterSoftDeleted && isSoftDeleted(data)) return false;
  return switch (filter) {
    ListFilter.visible => data['visible'] != false,
    ListFilter.hidden => data['visible'] == false,
    ListFilter.unconfirmed => data['sample'] == true,
    ListFilter.all || ListFilter.deleted => true,
  };
}

bool _matchesQuery(AdminDoc d, String normalizedQuery) =>
    normalizedQuery.isEmpty ||
    searchableText(d.data).contains(normalizedQuery) ||
    normalizeSearchText(d.id).contains(normalizedQuery);

/// Docs that match the screen filter, the list filter, optional domain filters, and the search text.
List<AdminDoc> filterAdminDocs(
  CollectionDef def,
  List<AdminDoc> docs, {
  String query = '',
  ListFilter filter = ListFilter.all,
  PriestStatusFilter statusFilter = PriestStatusFilter.all,
  LiturgyScheduleFilter liturgyFilter = LiturgyScheduleFilter.all,
  MeetingStageGroupFilter meetingStageFilter = MeetingStageGroupFilter.all,
  bool filterSoftDeleted = true,
}) {
  final q = normalizeSearchText(query);
  return [
    for (final d in docs)
      if (def.matches(d.data) &&
          _passesPriestStatus(def, d.data, statusFilter) &&
          matchesScheduleDomainFilter(
            def.name,
            d.data,
            liturgyFilter: liturgyFilter,
            meetingStageFilter: meetingStageFilter,
          ) &&
          _passesListFilter(filter, d.data, filterSoftDeleted: filterSoftDeleted) &&
          _matchesQuery(d, q))
        d,
  ];
}

/// Returns the earliest future UTC instant among `startsAt`/`endsAt`,
/// `validFrom`/`validUntil` (Cairo midnight boundaries for regular liturgies
/// and weekly meetings), season `announceFrom`, and staged season preset
/// start/end transitions relative to [nowUtc], or `null` if none.
DateTime? nearestAdminScheduleBoundaryUtc(
  String collectionName,
  Iterable<AdminDoc> docs,
  DateTime nowUtc, {
  Iterable<AdminDoc> entries = const [],
  Iterable<AdminDoc> sectionPages = const [],
  FeatureSettings? features,
}) =>
    computeNearestAdminScheduleBoundaryUtc(
      AdminScheduleBoundaryInput(
        collectionName: collectionName,
        docs: docs,
        nowUtc: nowUtc,
        entries: entries,
        sectionPages: sectionPages,
        features: features,
      ),
    );

/// Result of reading back a document's post-commit `updatedAt` stamp.
typedef FreshCommitStamp = ({DateTime? updatedAt, bool mismatched});

/// True when [doc] matches every field written in [expectedFields] (ignoring
/// `updatedAt`/`updatedBy`) and, when present, matches [expectedUpdatedBy].
bool docMatchesWrittenFields(
  Map<String, dynamic>? doc,
  Map<String, dynamic> expectedFields, {
  String? expectedUpdatedBy,
}) {
  if (doc == null) return false;
  if (expectedUpdatedBy != null &&
      expectedUpdatedBy.isNotEmpty &&
      doc.containsKey('updatedBy') &&
      doc['updatedBy'] != expectedUpdatedBy) {
    return false;
  }
  for (final entry in expectedFields.entries) {
    final k = entry.key;
    if (k == 'updatedAt' || k == 'updatedBy') continue;
    final expected = entry.value;
    if (expected is RevisionDeleteField) {
      if (doc.containsKey(k)) return false;
    } else if (!doc.containsKey(k) || !sameRevisionValue(doc[k], expected)) {
      return false;
    }
  }
  return true;
}

/// Reads the post-commit `updatedAt` stamp of [path] after
/// [AdminBackend.saveDocsFresh] finishes. Returns `mismatched: true` when the
/// readback does not match [expectedFields] or [expectedUpdatedBy] (another
/// commit raced in), so callers never adopt a foreign freshness token.
Future<FreshCommitStamp> readFreshUpdatedAt(
  AdminBackend repo,
  String path, {
  DateTime? previousUpdatedAt,
  Map<String, dynamic>? expectedFields,
  String? expectedUpdatedBy,
}) async {
  try {
    final doc = await repo.watchDoc(path).first.timeout(const Duration(seconds: 5));
    final next = doc?.updatedAt;
    if (next == null) return (updatedAt: null, mismatched: false);
    if (previousUpdatedAt != null && sameTimestamp(next, previousUpdatedAt)) {
      return (updatedAt: null, mismatched: false);
    }
    if (expectedFields != null &&
        !docMatchesWrittenFields(doc?.data, expectedFields, expectedUpdatedBy: expectedUpdatedBy)) {
      return (updatedAt: null, mismatched: true);
    }
    return (updatedAt: next, mismatched: false);
  } catch (_) {
    return (updatedAt: null, mismatched: false);
  }
}

class CollectionListScreen extends StatefulWidget {
  final AdminBackend repo;
  final CollectionDef def;
  final bool showHeader;
  final bool isOwner;

  /// Optional clock override (converted to Cairo time) for deterministic tests.
  final DateTime Function()? now;
  const CollectionListScreen({
    super.key,
    required this.repo,
    required this.def,
    this.showHeader = true,
    this.isOwner = true,
    this.now,
  });

  @override
  State<CollectionListScreen> createState() => _CollectionListScreenState();
}

class _CollectionListScreenState extends State<CollectionListScreen> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _search = TextEditingController();
  late final _undo = SoftDeleteUndo(
    isMounted: () => mounted,
    onChanged: () {
      if (mounted && def.name == 'donations' && _donationsLoaded) {
        _hasDonationDoc.value = _lastDonationDocs.any((x) => def.matches(x.data) && _isVisibleDoc(x));
      }
      if (mounted) setState(() {});
    },
    onBarChanged: (active) => active ? _cancelUndoTapShield() : _startUndoTapShield(),
    undoConflict: _undoConflict,
    onUndoSuccess: _onUndoSuccess,
    onDeletedAtAssigned: _onDeletedAtAssigned,
    clock: _now,
  );
  late final _trashManifestStore = CategoryTrashManifestStore(now: _now);
  final Set<String> _togglingVisibility = {};
  final Set<String> _restoringTrashKeys = {};
  final Set<String> _reorderingCollections = {};
  final AdminActionGuard _actionGuard = AdminActionGuard();
  final Map<String, bool> _optimisticVisible = {};
  final Map<String, bool> _latestStreamVisible = {};
  final Map<String, int> _settledAtStreamSeq = {};
  final Map<String, int> _streamSeqByCollection = {};
  int _screenEpoch = 0;
  static const _activePageSize = 200;
  static const _deletedPageSize = 50;
  int _activeLimit = _activePageSize;
  int _deletedLimit = _deletedPageSize;
  ListFilter _filter = ListFilter.all;
  PriestStatusFilter _priestFilter = PriestStatusFilter.all;
  LiturgyScheduleFilter _liturgyFilter = LiturgyScheduleFilter.all;
  MeetingStageGroupFilter _meetingStageFilter = MeetingStageGroupFilter.all;
  ScheduleViewMode _scheduleViewMode = ScheduleViewMode.cards;
  Stream<List<AdminDoc>> _watchCollectionStream(String name, int limit) =>
      // Legacy `donations` documents may omit `deletedAt` (outside the
      // content-collection backfill); `watchBounded` returns them and local
      // `_isVisibleDoc` filters soft-deleted docs out of the active view.
      name == 'donations'
          ? widget.repo.watchBounded(name, limit: limit)
          : widget.repo.watchActive(name, limit: limit);

  late Stream<({int seq, List<AdminDoc> docs})> _stream =
      _trackStream(widget.def.name, _watchCollectionStream(widget.def.name, _activeLimit));
  late Stream<({int seq, List<AdminDoc> docs})>? _entriesStream = widget.def.name == 'categories'
      ? _trackStream('entries', widget.repo.watchActive('entries', limit: _activeLimit))
      : null;
  late Stream<({int seq, List<AdminDoc> docs})>? _pagesStream = widget.def.name == 'categories'
      ? _trackStream('pages', widget.repo.watchActive('pages', limit: _activeLimit))
      : null;
  Stream<List<AdminDoc>>? _deletedStream;
  Stream<List<AdminDoc>>? _deletedEntriesStream;
  Stream<List<AdminDoc>>? _deletedPagesStream;
  StreamSubscription<AdminDoc?>? _featuresSub;
  StreamSubscription<List<AdminDoc>>? _categoriesSub;
  bool _categoriesLoaded = false;
  Set<String> _visibleCategoryIds = const {};
  Completer<void> _featuresReady = Completer<void>();
  bool _featuresLoaded = false;
  bool _englishEnabled = true;
  FeatureSettings _features = const FeatureSettings();
  bool _openingEditor = false;
  bool _clearingOrphanPreset = false;
  late final AdminSelectionController _selection = AdminSelectionController(
    onChanged: () {
      if (mounted) setState(() {});
    },
    isMounted: () => mounted,
    isBlocked: () => _actionGuard.isAnyBusy,
  );
  static const _maxScheduleRefreshDelay = Duration(hours: 24);
  Timer? _undoTapShieldTimer;
  Timer? _scheduleTimer;
  DateTime? _scheduledBoundaryUtc;
  bool _scheduledCapped = false;

  /// The list as last shown (slug uniqueness checks in the editor).
  List<AdminDoc> _lastDocs = const [];
  final Map<String, AdminDoc> _undoDocsById = {};
  bool _donationsLoaded = false;
  List<AdminDoc> _lastDonationDocs = const [];
  final ValueNotifier<bool> _hasDonationDoc = ValueNotifier<bool>(true);

  /// Latest `pages` snapshot on the categories screen (reused by `_openEditor`
  /// for `takenSlugs` and link targets without spawning a redundant read).
  List<AdminDoc>? _lastPages;
  Map<String, bool?> _lastCategoryHasContent = const {};

  /// Same-session cache of entries hidden / pages unlinked by category delete,
  /// bound to the exact `deletedAtMs` of that deletion so a stale entry from
  /// an earlier deletion is never applied to a later deletion.
  final Map<String, ({Set<String> hiddenEntryIds, Set<String> unlinkedPageIds, int? deletedAtMs})>
      _inMemoryTrashManifests = {};

  /// Active categories whose parent restore succeeded while child entry/page
  /// recovery failed and can still be retried by the admin.
  final Map<String, ({Set<String> hiddenEntryIds, Set<String> unlinkedPageIds})>
      _pendingRecoveryByCategory = {};

  void _onActionGuardChanged() {
    if (mounted) setState(() {});
  }

  bool _isDeleteDisabled(String collection, String id) {
    final k = _visKey(collection, id);
    return _actionGuard.isKeyBusy(k) ||
        _restoringTrashKeys.contains(k) ||
        _actionGuard.isDialogOpen;
  }

  bool _isShareDisabled(String collection, String id) =>
      _selection.busy || _isDeleteDisabled(collection, id) || _actionGuard.isBusy;

  Future<List<AdminDoc>?> _readSeasonLiturgiesOrNotify(
    AdminDoc d, {
    required bool? hidden,
    required int epoch,
  }) async {
    final repo = widget.repo;
    final messenger = _messenger;
    final isAr = context.isAr;
    final errorTitle = context.tr('adminStreamLoadErrorTitle');
    final retryLabel = context.tr('retry');
    try {
      final docs = await repo.getActiveOnce('liturgies').timeout(const Duration(seconds: 10));
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return null;
      return docs;
    } catch (e) {
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return null;
      _undo.showSnack(
        messenger,
        SnackBar(
          key: const Key('season-wa-load-error'),
          content: Text('$errorTitle: ${formatAdminError(e, isAr: isAr)}'),
          action: SnackBarAction(
            label: retryLabel,
            onPressed: () {
              if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
              unawaited(_shareSeasonWhatsApp(context, d, hidden: hidden));
            },
          ),
        ),
      );
      return null;
    }
  }

  Future<void> _shareSeasonWhatsApp(
    BuildContext context,
    AdminDoc d, {
    bool? hidden,
  }) =>
      _actionGuard.runDialog(() async {
        final season = Season.fromMap(d.id, d.data);
        final key = season.key.trim();
        final repo = widget.repo;
        final epoch = _screenEpoch;
        final effectiveFeatures = _effectiveFeatures;
        final warnings = adminDocShareWarnings(
          context,
          (
            collection: 'seasons',
            data: d.data,
            features: effectiveFeatures,
            nowCairo: _now(),
            unsaved: false,
            isHiddenOverride: hidden,
            categoryHasContent: null,
          ),
        );
        final liturgies = key.isEmpty
            ? const <AdminDoc>[]
            : await _readSeasonLiturgiesOrNotify(d, hidden: hidden, epoch: epoch);
        if (liturgies == null ||
            !mounted ||
            !context.mounted ||
            epoch != _screenEpoch ||
            !identical(widget.repo, repo)) {
          return;
        }
        final seasonItems = key.isEmpty
            ? const <SeasonPrayerDraft>[]
            : ([
                for (final l in liturgies)
                  if (!isSoftDeleted(l.data) && l.data['seasonKey'] == key)
                    SeasonPrayerDraft.fromDoc(l.id, l.data),
              ]
                ..retainWhere((draft) => isSeasonDraftInWindow(draft, season.startsAt, season.endsAt))
                ..sort((a, b) => a.order.compareTo(b.order)));
        await showAdminWhatsAppShareSheet(
          context,
          features: effectiveFeatures,
          seasonHeader: SeasonWhatsAppHeader(
            nameAr: season.nameAr,
            nameEn: season.nameEn,
            startsAt: season.startsAt,
            endsAt: season.endsAt,
            summaryAr: '${d.data['summaryAr'] ?? ''}',
            summaryEn: '${d.data['summaryEn'] ?? ''}',
            speakerAr: season.program.speakerAr,
            speakerEn: season.program.speakerEn,
            topicAr: season.program.topicAr,
            topicEn: season.program.topicEn,
          ),
          seasonItems: seasonItems,
          now: _now(),
          options: AdminWhatsAppShareOptions(warnings: warnings),
        );
      });

  Future<void> _shareDocWhatsApp(
    BuildContext context,
    AdminDoc d, {
    required bool hidden,
    bool? categoryHasContent,
    bool? parentCategoryVisible,
  }) =>
      _actionGuard.runDialog(() async {
        final effectiveFeatures = _effectiveFeatures;
        final now = _now();
        final warnings = adminDocShareWarnings(
          context,
          (
            collection: def.name,
            data: d.data,
            features: effectiveFeatures,
            nowCairo: now,
            unsaved: false,
            isHiddenOverride: hidden,
            categoryHasContent: categoryHasContent,
          ),
        );
        await showAdminWhatsAppShareSheet(
          context,
          features: effectiveFeatures,
          item: AdminShareItem(
            collection: def.name,
            docId: d.id,
            data: d.data,
            arabic: context.isAr,
            now: now,
            categoryHasContent: categoryHasContent,
            parentCategoryVisible: parentCategoryVisible,
          ),
          now: now,
          options: AdminWhatsAppShareOptions(warnings: warnings),
        );
      });

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onActionGuardChanged);
    _bindFeatures();
    _bindCategories();
    if (widget.def.name == 'categories') {
      unawaited(_preloadTrashManifests());
    }
  }

  Future<void> _preloadTrashManifests() async {
    final epoch = _screenEpoch;
    await _trashManifestStore.preload();
    if (!mounted || epoch != _screenEpoch) return;
    final pendingIds = _trashManifestStore.pendingRecoveryCategoryIds();
    if (pendingIds.isEmpty) return;
    var changed = false;
    for (final id in pendingIds) {
      if (_pendingRecoveryByCategory.containsKey(id)) continue;
      final m = _trashManifestStore.readCached(id);
      if (m.pendingRecovery) {
        _pendingRecoveryByCategory[id] = (
          hiddenEntryIds: m.hiddenEntryIds ?? const <String>{},
          unlinkedPageIds: m.unlinkedPageIds ?? const <String>{},
        );
        changed = true;
      }
    }
    if (changed) setState(() {});
  }

  bool get _canAddFullPage => _featuresLoaded && _features.enabled(Sections.customPages);

  void _bindFeatures() {
    _featuresSub?.cancel();
    _englishEnabled = true;
    _featuresLoaded = false;
    _features = const FeatureSettings();
    final ready = Completer<void>();
    _featuresReady = ready;
    _featuresSub = widget.repo.watchDoc('settings/features').listen(
      (d) {
        if (!mounted) {
          if (!ready.isCompleted) ready.complete();
          return;
        }
        final firstSnapshot = !_featuresLoaded;
        final next = FeatureSettings.fromMap(d?.data);
        final uiChanged = firstSnapshot ||
            next.englishEnabled != _englishEnabled ||
            !sameValue(_features.toMap(), next.toMap()) ||
            !sameValue(_features.seasonPreset?.toMap(), next.seasonPreset?.toMap());
        _features = next;
        _featuresLoaded = true;
        if (!ready.isCompleted) ready.complete();
        if (uiChanged) {
          setState(() {
            _englishEnabled = next.englishEnabled;
          });
        }
      },
      onError: (_) {
        if (!ready.isCompleted) ready.complete();
      },
    );
  }

  void _bindCategories() {
    _categoriesSub?.cancel();
    _categoriesSub = null;
    _categoriesLoaded = false;
    _visibleCategoryIds = const {};
    if (widget.def.name != 'pages') return;
    _categoriesSub = widget.repo.watchActiveAll('categories').listen(
      (docs) {
        if (!mounted) return;
        final next = {
          for (final c in docs)
            if (!isSoftDeleted(c.data) && c.data['visible'] != false) c.id,
        };
        final changed = !_categoriesLoaded ||
            next.length != _visibleCategoryIds.length ||
            !next.containsAll(_visibleCategoryIds);
        _categoriesLoaded = true;
        _visibleCategoryIds = next;
        if (changed) setState(() {});
      },
      onError: (_, _) {},
    );
  }

  bool? _pageParentCategoryVisible(AdminDoc d) {
    if (def.name != 'pages' || !_categoriesLoaded) return null;
    final placement = '${d.data['placement'] ?? ''}'.trim();
    if (placement != PagePlacements.section) return null;
    final cid = '${d.data['categoryId'] ?? ''}'.trim();
    if (cid.isEmpty || BuiltInSections.pathFor(cid) != null) return null;
    return _visibleCategoryIds.contains(cid);
  }

  @override
  void didUpdateWidget(covariant CollectionListScreen old) {
    super.didUpdateWidget(old);
    if (old.def.name != widget.def.name || old.repo != widget.repo || old.now != widget.now) {
      _cancelScheduleTimer();
    }
    if (old.def.name != widget.def.name || old.repo != widget.repo) {
      _screenEpoch++;
      _lastDocs = const [];
      _undoDocsById.clear();
      _lastPages = null;
      _lastCategoryHasContent = const {};
      _donationsLoaded = false;
      _lastDonationDocs = const [];
      _hasDonationDoc.value = true;
      _selection.reset();
      _undo.clearTransitionState();
      _togglingVisibility.clear();
      _restoringTrashKeys.clear();
      _reorderingCollections.clear();
      _optimisticVisible.clear();
      _latestStreamVisible.clear();
      _settledAtStreamSeq.clear();
      _streamSeqByCollection.clear();
      _activeLimit = _activePageSize;
      _stream = _trackStream(widget.def.name, _watchCollectionStream(widget.def.name, _activeLimit));
      _entriesStream = widget.def.name == 'categories'
          ? _trackStream('entries', widget.repo.watchActive('entries', limit: _activeLimit))
          : null;
      _pagesStream = widget.def.name == 'categories'
          ? _trackStream('pages', widget.repo.watchActive('pages', limit: _activeLimit))
          : null;
      _clearDeletedStreams();
      _bindCategories();
      if (widget.def.name == 'categories') {
        unawaited(_preloadTrashManifests());
      }
    }
    if (old.repo != widget.repo) {
      _inMemoryTrashManifests.clear();
      _pendingRecoveryByCategory.clear();
      _bindFeatures();
    }
    if (old.def.id != widget.def.id || old.def.name != widget.def.name) {
      _filter = ListFilter.all;
      _clearDeletedStreams();
      _priestFilter = PriestStatusFilter.all;
      _liturgyFilter = LiturgyScheduleFilter.all;
      _meetingStageFilter = MeetingStageGroupFilter.all;
      _scheduleViewMode = ScheduleViewMode.cards;
      _selection.reset();
    }
  }

  void _clearDeletedStreams() {
    _deletedLimit = _deletedPageSize;
    _deletedStream = null;
    _deletedEntriesStream = null;
    _deletedPagesStream = null;
  }

  void _loadMoreActive() {
    setState(() {
      _activeLimit += _activePageSize;
      _stream = _trackStream(widget.def.name, _watchCollectionStream(widget.def.name, _activeLimit));
      if (widget.def.name == 'categories') {
        _entriesStream = _trackStream('entries', widget.repo.watchActive('entries', limit: _activeLimit));
        _pagesStream = _trackStream('pages', widget.repo.watchActive('pages', limit: _activeLimit));
      }
    });
  }

  void _loadMoreDeleted() {
    setState(() {
      _deletedLimit += _deletedPageSize;
      _deletedStream = widget.repo.watchDeleted(widget.def.name, limit: _deletedLimit);
      if (widget.def.name == 'categories') {
        _deletedEntriesStream = widget.repo.watchDeleted('entries', limit: _deletedLimit);
        _deletedPagesStream = widget.repo.watchDeleted('pages', limit: _deletedLimit);
      }
    });
  }

  void _setFilter(ListFilter f) {
    setState(() {
      _filter = f;
      if (f == ListFilter.deleted) {
        _deletedStream ??= widget.repo.watchDeleted(widget.def.name, limit: _deletedLimit);
        if (widget.def.name == 'categories') {
          _deletedEntriesStream ??= widget.repo.watchDeleted('entries', limit: _deletedLimit);
          _deletedPagesStream ??= widget.repo.watchDeleted('pages', limit: _deletedLimit);
        }
        if (_selection.active) _selection.leaveSelection();
      } else {
        _clearDeletedStreams();
      }
    });
  }

  void _retryDeleted() {
    setState(() {
      _deletedStream = widget.repo.watchDeleted(widget.def.name, limit: _deletedLimit);
      if (widget.def.name == 'categories') {
        _deletedEntriesStream = widget.repo.watchDeleted('entries', limit: _deletedLimit);
        _deletedPagesStream = widget.repo.watchDeleted('pages', limit: _deletedLimit);
      }
    });
  }

  void _retry() {
    _cancelScheduleTimer();
    setState(() {
      _screenEpoch++;
      _lastDocs = const [];
      _undoDocsById.clear();
      _lastPages = null;
      _lastCategoryHasContent = const {};
      _donationsLoaded = false;
      _lastDonationDocs = const [];
      _hasDonationDoc.value = true;
      _selection.reset();
      _undo.clearTransitionState();
      _togglingVisibility.clear();
      _restoringTrashKeys.clear();
      _reorderingCollections.clear();
      _optimisticVisible.clear();
      _latestStreamVisible.clear();
      _settledAtStreamSeq.clear();
      _streamSeqByCollection.clear();
      _stream = _trackStream(widget.def.name, _watchCollectionStream(widget.def.name, _activeLimit));
      _entriesStream = widget.def.name == 'categories'
          ? _trackStream('entries', widget.repo.watchActive('entries', limit: _activeLimit))
          : null;
      _pagesStream = widget.def.name == 'categories'
          ? _trackStream('pages', widget.repo.watchActive('pages', limit: _activeLimit))
          : null;
      _clearDeletedStreams();
    });
    _bindCategories();
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onActionGuardChanged);
    _actionGuard.dispose();
    _undoTapShieldTimer?.cancel();
    _cancelScheduleTimer();
    _featuresSub?.cancel();
    _categoriesSub?.cancel();
    _hasDonationDoc.dispose();
    _selection.dispose();
    _undo.dispose();
    _search.dispose();
    super.dispose();
  }

  void _cancelScheduleTimer() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    _scheduledBoundaryUtc = null;
    _scheduledCapped = false;
  }

  void _syncScheduleTimer(DateTime? nextBoundaryUtc, DateTime nowUtc) {
    if (nextBoundaryUtc == null) {
      _cancelScheduleTimer();
      return;
    }
    final rawDelay = nextBoundaryUtc.difference(nowUtc) + const Duration(seconds: 1);
    final clampedDelay = rawDelay < const Duration(seconds: 1) ? const Duration(seconds: 1) : rawDelay;
    final isCapped = clampedDelay > _maxScheduleRefreshDelay;
    final delay = isCapped ? _maxScheduleRefreshDelay : clampedDelay;

    if (_scheduleTimer != null &&
        _scheduledBoundaryUtc == nextBoundaryUtc &&
        _scheduledCapped == isCapped) {
      return;
    }
    _scheduleTimer?.cancel();
    _scheduledBoundaryUtc = nextBoundaryUtc;
    _scheduledCapped = isCapped;
    _scheduleTimer = Timer(delay, () {
      _scheduleTimer = null;
      _scheduledBoundaryUtc = null;
      _scheduledCapped = false;
      if (mounted) setState(() {});
    });
  }

  bool _isVisibleDoc(AdminDoc d) => _undo.isVisible(d);

  void _startUndoTapShield() {
    _undoTapShieldTimer?.cancel();
    _undoTapShieldTimer = Timer(const Duration(milliseconds: 650), () {
      _undoTapShieldTimer = null;
      if (mounted) setState(() {});
    });
    if (mounted) setState(() {});
  }

  void _cancelUndoTapShield() {
    _undoTapShieldTimer?.cancel();
    _undoTapShieldTimer = null;
    if (mounted) setState(() {});
  }

  bool get _isGridCollection => def.name == 'meetings' || def.name == 'liturgies';

  double get _pageMaxWidth => _isGridCollection ? kAdminGridMaxWidth : kAdminMaxWidth;

  CollectionDef get def => widget.def;

  String _title(AdminDoc d, [CollectionDef? targetDef]) {
    final activeDef = targetDef ?? def;
    for (final k in activeDef.titleKeys) {
      final v = d.data[k];
      if (v != null && v.toString().isNotEmpty) return v.toString();
    }
    return d.id;
  }

  String _subtitle(BuildContext context, AdminDoc d, [CollectionDef? targetDef]) {
    final activeDef = targetDef ?? def;
    final parts = <String>[];
    final wd = d.data['weekday'];
    if (wd is int) parts.add(weekdayName(wd, arabic: context.isAr));
    final date = d.data['date'];
    if (date is DateTime) parts.add(formatDate(CairoTime.calendarDate(date), arabic: context.isAr));
    if (d.data['start'] != null && d.data['start'].toString().isNotEmpty) {
      final start = d.data['start'].toString();
      final end = (d.data['end'] ?? '').toString();
      parts.add(context.isAr ? formatRangeArabic(start, end) : formatRangeLatin(start, end));
    }
    for (final k in ['seasonKey', 'stage', 'category', 'type', 'specialtyEn']) {
      final v = d.data[k];
      if (v is String && v.isNotEmpty && !activeDef.titleKeys.contains(k)) parts.add(choiceLabel(context, v));
    }
    if (d.data['active'] == false) parts.add('⛔ ${context.tr('inactive')}');
    for (final k in ['startsAt', 'endsAt']) {
      final v = d.data[k];
      if (v is DateTime) parts.add(ltrIsolate(fmtDateTime(v)));
    }
    return parts.join(' • ');
  }

  ScaffoldMessengerState? get _messenger => _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);

  void _onAddPressed(BuildContext context) {
    if (def.name == 'pages') {
      _openNewPageChooser(context);
    } else if (def.name == 'donations') {
      _openNewDonationChooser(context);
    } else {
      final extra = switch (def.name) {
        'priests' when _priestFilter != PriestStatusFilter.all => <String, Object?>{'status': _priestFilter.name},
        'liturgies' => liturgyAddDefaults(_liturgyFilter),
        _ => const <String, Object?>{},
      };
      _openEditor(context, null, extraDefaults: extra);
    }
  }

  Widget _addButton(BuildContext context) => FilledButton.icon(
        key: Key('admin-add-${def.id}'),
        onPressed: () => _onAddPressed(context),
        icon: const Icon(Icons.add),
        label: Text(context.tr('add')),
      );

  Widget? _buildHeaderAddAction(BuildContext context) {
    if (_selection.active || _filter == ListFilter.deleted) return null;
    if (def.name == 'donations') {
      return ValueListenableBuilder<bool>(
        valueListenable: _hasDonationDoc,
        builder: (context, hasDoc, _) =>
            (!_donationsLoaded || hasDoc) ? const SizedBox.shrink() : _addButton(context),
      );
    }
    return _addButton(context);
  }

  Widget _headerSliver(BuildContext context) {
    final addAction = _buildHeaderAddAction(context);
    if (!widget.showHeader && addAction == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return SliverToBoxAdapter(
      child: AdminScreenHeader(
        title: widget.showHeader ? context.pick(def.labelAr, def.labelEn) : '',
        help: widget.showHeader ? context.pick(def.helpAr, def.helpEn) : '',
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        trailing: addAction,
      ),
    );
  }

  ScheduleCompactRowData _buildCompactRowData(BuildContext context, AdminDoc d) {
    final hidden = def.hasVisible ? _effectiveHidden(d) : d.data['visible'] == false;
    final vis = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: def.name,
        data: d.data,
        features: _features,
        now: _now(),
        itemVisibleOverride: !hidden,
      ),
    );
    final badge = adminVisibilityBadgeSpec(context.pal, vis.state);
    final badges = <CompactRowBadge>[
      if (def.hasVisible || vis.isParentBlocked || !vis.isLive) (text: context.tr(badge.labelKey), color: badge.color),
      if (d.data['sample'] == true) (text: context.tr('sampleTag'), color: context.pal.goldText),
    ];
    final canShare = adminSectionShareUrl(
          vis.effectiveFeatures,
          AdminShareItem(collection: def.name, docId: d.id, data: d.data, now: _now()),
        ) !=
        null;
    return ScheduleCompactRowData(
      id: d.id,
      title: _title(d),
      scheduleText: formatCompactScheduleText(context, d.data),
      placeOrStageText: formatCompactPlaceOrStageText(context, def.name, d.data),
      badges: badges,
      muted: !vis.isLive,
      updatedAt: d.updatedAt,
      updatedBy: d.updatedBy,
      nowCairo: _now(),
      selectionActive: _selection.active,
      selected: _selection.isSelected(d.id),
      selectionDisabled: _selection.busy,
      canShare: canShare,
      shareDisabled: _isShareDisabled(def.name, d.id),
      canDuplicate: duplicatableCollections.contains(def.name),
      deleteDisabled: _isDeleteDisabled(def.name, d.id),
      visibilityButton: def.hasVisible ? _visibilityButton(context, d, key: ValueKey('visibility-${d.id}')) : null,
      onTap: _selection.active ? () => _selection.toggle(d.id) : () => _openEditor(context, d),
      onLongPress: _selection.active ? null : () => _selection.enter(initialId: d.id),
      onToggleSelected: (_) => _selection.toggle(d.id),
      onEdit: () => _openEditor(context, d),
      onShare: () => _shareDocWhatsApp(context, d, hidden: hidden),
      onDuplicate: () => _duplicateDoc(context, d, targetDef: def),
      onDelete: () => _confirmDelete(d),
    );
  }

  Widget _buildResponsiveDocsSliver(List<AdminDoc> docs, double bottomPad) => SliverPadding(
        padding: EdgeInsets.fromLTRB(12, 4, 12, bottomPad),
        sliver: SliverLayoutBuilder(
          builder: (context, constraints) {
            final viewportWidth = MediaQuery.sizeOf(context).width;
            if (_isGridCollection &&
                _scheduleViewMode == ScheduleViewMode.compactTable &&
                viewportWidth >= kAdminCompactTableBreakpoint) {
              return SliverToBoxAdapter(
                child: ScheduleCompactTable(
                  collectionName: def.name,
                  selectionActive: _selection.active,
                  rows: [for (final d in docs) _buildCompactRowData(context, d)],
                ),
              );
            }
            final avail = constraints.crossAxisExtent;
            if (!_isGridCollection || avail < 640) {
              return SliverList.builder(
                itemCount: docs.length,
                itemBuilder: (context, i) => _tile(context, docs[i]),
              );
            }
            const spacing = 12.0;
            final cols = avail >= 980 ? 3 : 2;
            final itemW = ((avail - spacing * (cols - 1)) / cols).floorToDouble();
            return SliverToBoxAdapter(
              child: SizedBox(
                key: ValueKey('admin-grid-${def.name}'),
                width: avail,
                child: Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  alignment: WrapAlignment.start,
                  crossAxisAlignment: WrapCrossAlignment.start,
                  children: [
                    for (final d in docs)
                      SizedBox(width: itemW, child: _tile(context, d, inGrid: true)),
                  ],
                ),
              ),
            );
          },
        ),
      );

  ({List<AdminDoc> all, List<AdminDoc> visible}) _mergeCollectionSnapshot(
    ({int seq, List<AdminDoc> docs}) rawSnapshot,
  ) {
    _syncStreamVisibility(def.name, rawSnapshot);
    final liveIds = {for (final d in rawSnapshot.docs) d.id};
    for (final d in rawSnapshot.docs) {
      _undoDocsById[d.id] = d;
    }
    _undoDocsById.removeWhere((id, _) => !liveIds.contains(id) && !_undo.isPending(id) && !_undo.isRestoring(id));
    final mergedDocs = [
      ...rawSnapshot.docs,
      for (final d in _undoDocsById.values)
        if (!liveIds.contains(d.id) && (_undo.isPending(d.id) || _undo.isRestoring(d.id))) d,
    ];
    final all = sortAdminDocs(
      def,
      mergedDocs.where((d) => def.matches(d.data)).toList(),
    );
    _lastDocs = all
        .where((d) => !isSoftDeleted(d.data) || _undo.isPending(d.id) || _undo.isRestoring(d.id))
        .toList();
    return (all: all, visible: all.where(_isVisibleDoc).toList());
  }

  Widget _buildCategoriesStreams(
    BuildContext context, {
    required List<AdminDoc> visible,
    required int rawCategoryDocCount,
    required bool inTrash,
  }) {
    return StreamBuilder<({int seq, List<AdminDoc> docs})>(
      key: ObjectKey(_entriesStream),
      stream: _entriesStream,
      builder: (context, entrySnap) {
        if (entrySnap.hasError) {
          _cancelScheduleTimer();
          return AdminStreamErrorView(
            error: entrySnap.error!,
            stackTrace: entrySnap.stackTrace,
            section: 'admin_categories',
            source: 'entries_stream',
            onRetry: _retry,
          );
        }
        if (!entrySnap.hasData) {
          _cancelScheduleTimer();
          return const Center(child: CircularProgressIndicator());
        }
        return StreamBuilder<({int seq, List<AdminDoc> docs})>(
          key: ObjectKey(_pagesStream),
          stream: _pagesStream,
          builder: (context, pageSnap) {
            if (pageSnap.hasError) {
              _cancelScheduleTimer();
              return AdminStreamErrorView(
                error: pageSnap.error!,
                stackTrace: pageSnap.stackTrace,
                section: 'admin_categories',
                source: 'pages_stream',
                onRetry: _retry,
              );
            }
            if (!pageSnap.hasData) {
              _cancelScheduleTimer();
              return const Center(child: CircularProgressIndicator());
            }
            return _buildCategoriesScaffold(
              context,
              visible: visible,
              rawCategoryDocCount: rawCategoryDocCount,
              entriesSnapshot: entrySnap.data!,
              pagesSnapshot: pageSnap.data!,
              inTrash: inTrash,
            );
          },
        );
      },
    );
  }

  Widget _buildCategoriesScaffold(
    BuildContext context, {
    required List<AdminDoc> visible,
    required int rawCategoryDocCount,
    required ({int seq, List<AdminDoc> docs}) entriesSnapshot,
    required ({int seq, List<AdminDoc> docs}) pagesSnapshot,
    required bool inTrash,
  }) {
    final entriesDef = collectionById('entries')!;
    final pagesDef = collectionById('pages')!;
    final docs = inTrash
        ? const <AdminDoc>[]
        : filterAdminDocs(
            def,
            visible,
            query: _search.text,
            filter: _filter,
            filterSoftDeleted: false,
          );
    final rawEntries = entriesSnapshot.docs;
    _syncStreamVisibility(entriesDef.name, entriesSnapshot);
    _undo.checkLazyPurge(widget.repo, entriesDef, rawEntries);
    final rawPages = pagesSnapshot.docs;
    _lastPages = rawPages;
    _syncStreamVisibility(pagesDef.name, pagesSnapshot);
    _undo.checkLazyPurge(widget.repo, pagesDef, rawPages);
    if (inTrash) {
      _cancelScheduleTimer();
      return _buildCategoriesTrash(context, entriesDef, pagesDef);
    }

    final unsoftEntries = rawEntries.where(_isVisibleDoc).toList();
    final unsoftPages = rawPages.where(_isVisibleDoc).toList();
    final domainEntries = [for (final e in unsoftEntries) CategoryEntry.fromMap(e.id, e.data)];
    final domainPages = [for (final p in unsoftPages) CustomPage.fromMap(p.id, p.data)];
    final visibleEntries = sortAdminDocs(entriesDef, unsoftEntries);
    final filteredEntries = filterAdminDocs(
      entriesDef,
      visibleEntries,
      query: _search.text,
      filter: _filter,
      filterSoftDeleted: false,
    );
    final rawSectionPages = [
      for (final p in unsoftPages)
        if (CustomPage.fromMap(p.id, p.data).effectivePlacement == PagePlacements.section) p,
    ];
    final visiblePages = sortAdminDocs(pagesDef, unsoftPages);
    final filteredPages = filterAdminDocs(
      pagesDef,
      visiblePages,
      query: _search.text,
      filter: _filter,
      filterSoftDeleted: false,
    );
    final visibleSectionPages = sortAdminDocs(pagesDef, rawSectionPages);
    final hasFilter = _search.text.trim().isNotEmpty || _filter != ListFilter.all;
    final matchingCatIds = {for (final c in docs) c.id};
    final allCatIds = {for (final c in visible) c.id};

    final allEntriesByCat = <String, List<AdminDoc>>{};
    for (final e in visibleEntries) {
      final cid = '${e.data['categoryId'] ?? ''}';
      if (allCatIds.contains(cid)) (allEntriesByCat[cid] ??= []).add(e);
    }
    final entriesByCat = <String, List<AdminDoc>>{};
    final unassigned = <AdminDoc>[];
    for (final e in filteredEntries) {
      final cid = '${e.data['categoryId'] ?? ''}';
      if (allCatIds.contains(cid)) {
        (entriesByCat[cid] ??= []).add(e);
      } else {
        unassigned.add(e);
      }
    }

    final allSectionPagesByCat = <String, List<AdminDoc>>{};
    for (final p in visibleSectionPages) {
      final cid = '${p.data['categoryId'] ?? ''}';
      if (allCatIds.contains(cid) || BuiltInSections.isBuiltIn(cid)) {
        (allSectionPagesByCat[cid] ??= []).add(p);
      }
    }
    final sectionPagesByCat = <String, List<AdminDoc>>{};
    final unassignedPages = <AdminDoc>[];
    for (final p in filteredPages) {
      if (!isCustomSectionPage(p)) continue;
      final placement = CustomPage.fromMap(p.id, p.data).effectivePlacement;
      final cid = '${p.data['categoryId'] ?? ''}';
      if (placement == PagePlacements.section && (allCatIds.contains(cid) || BuiltInSections.isBuiltIn(cid))) {
        (sectionPagesByCat[cid] ??= []).add(p);
      } else {
        unassignedPages.add(p);
      }
    }

    final nowCairo = _now();
    final nowUtc = nowCairo.toUtc();
    _syncScheduleTimer(
      nearestAdminScheduleBoundaryUtc(
        'categories',
        const [],
        nowUtc,
        entries: unsoftEntries,
        sectionPages: rawSectionPages,
        features: _features,
      ),
      nowUtc,
    );
    final customPagesEnabled = _features.enabled(Sections.customPages);
    // Only treat a category as empty when every child stream that can
    // contribute a live item is complete (below `_activeLimit`);
    // truncated snapshots cannot prove a category has no live child.
    final childSnapshotsComplete =
        rawEntries.length < _activeLimit && (!customPagesEnabled || rawPages.length < _activeLimit);
    final emptyCatIds = <String>{
      if (childSnapshotsComplete)
        for (final c in visible)
          if (!isCategoryNonEmpty(
              CustomCategory.fromMap(c.id, c.data), domainEntries, customPagesEnabled ? domainPages : const [],
              now: nowCairo))
            c.id,
    };
    final shownCats = hasFilter
        ? [
            for (final c in visible)
              if (matchingCatIds.contains(c.id) ||
                  (entriesByCat[c.id]?.isNotEmpty ?? false) ||
                  (sectionPagesByCat[c.id]?.isNotEmpty ?? false))
                c,
          ]
        : visible;
    final q = normalizeSearchText(_search.text);
    final shownBuiltIns = [
      for (final b in BuiltInSections.all)
        if ((allSectionPagesByCat[b.id]?.isNotEmpty ?? false) &&
            (!hasFilter ||
                (sectionPagesByCat[b.id]?.isNotEmpty ?? false) ||
                (q.isNotEmpty &&
                    (_filter == ListFilter.all || _filter == ListFilter.visible) &&
                    (normalizeSearchText(b.nameAr).contains(q) ||
                        normalizeSearchText(b.nameEn).contains(q) ||
                        normalizeSearchText(b.id).contains(q) ||
                        normalizeSearchText(b.slug).contains(q)))))
          b,
    ];
    final builtInWithPages = BuiltInSections.all.where((b) => allSectionPagesByCat[b.id]?.isNotEmpty ?? false).length;
    final hasAnyBuiltInPages = builtInWithPages > 0;
    final canLoadMoreCategories =
        rawCategoryDocCount >= _activeLimit || rawEntries.length >= _activeLimit || rawPages.length >= _activeLimit;
    final canReorder =
        !_selection.active && def.orderable && !hasFilter && shownCats.length > 1 && !canLoadMoreCategories;
    _lastCategoryHasContent = {
      for (final c in visible)
        c.id: !emptyCatIds.contains(c.id) ? true : (canLoadMoreCategories ? null : false),
    };
    return BulkSelectionShell(
      active: _selection.active,
      onExit: _selection.exit,
      bar: _selection.active ? _selectionBar(context, shownCats) : null,
      child: AdminCenteredScrollView(
        maxWidth: _pageMaxWidth,
        slivers: [
          _headerSliver(context),
          SliverToBoxAdapter(
            child: _toolbar(
              context,
              visible.length + builtInWithPages,
              shownCats.length + shownBuiltIns.length,
              canReorder,
              showUnconfirmed: entriesDef.hasSample,
              hasItems: shownCats.isNotEmpty,
            ),
          ),
          SliverToBoxAdapter(
            child: _categoriesBody(
              context,
              entriesDef: entriesDef,
              pagesDef: pagesDef,
              allVisibleCats: visible,
              shownCats: shownCats,
              entriesByCat: entriesByCat,
              allEntriesByCat: allEntriesByCat,
              sectionPagesByCat: sectionPagesByCat,
              allSectionPagesByCat: allSectionPagesByCat,
              shownBuiltIns: shownBuiltIns,
              hasAnyBuiltInPages: hasAnyBuiltInPages,
              hasFilter: hasFilter,
              unassigned: unassigned,
              unassignedPages: unassignedPages,
              canReorder: canReorder,
              emptyCatIds: emptyCatIds,
              categoryChildrenCapped: canLoadMoreCategories,
            ),
          ),
          if (canLoadMoreCategories)
            SliverToBoxAdapter(
              child: _loadMoreFooter(
                context,
                buttonKey: const Key('collection-load-more'),
                onPressed: _loadMoreActive,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRegularTrashView(BuildContext context) {
    _cancelScheduleTimer();
    final deletedStream = _deletedStream ??= widget.repo.watchDeleted(widget.def.name, limit: _deletedLimit);
    return StreamBuilder<List<AdminDoc>>(
      key: ObjectKey(deletedStream),
      stream: deletedStream,
      builder: (context, delSnap) {
        if (!delSnap.hasData && delSnap.hasError) {
          return AdminStreamErrorView(
            error: delSnap.error!,
            stackTrace: delSnap.stackTrace,
            section: 'admin_${def.name}',
            source: 'deleted_collection_stream',
            onRetry: _retryDeleted,
          );
        }
        if (delSnap.hasData) _undo.checkLazyPurge(widget.repo, def, delSnap.data!);
        final trashed = _sortTrashedDocs(
          (delSnap.data ?? const <AdminDoc>[]).where((d) => def.matches(d.data) && _undo.isTrashed(d)),
        );
        final trashedDocs = filterAdminDocs(
          def,
          trashed,
          query: _search.text,
          filter: ListFilter.deleted,
          statusFilter: def.name == 'priests' ? _priestFilter : PriestStatusFilter.all,
          liturgyFilter: def.name == 'liturgies' ? _liturgyFilter : LiturgyScheduleFilter.all,
          meetingStageFilter: def.name == 'meetings' ? _meetingStageFilter : MeetingStageGroupFilter.all,
          filterSoftDeleted: false,
        );
        return _buildTrashView(
          context,
          totalCount: trashed.length,
          shownCount: trashedDocs.length,
          loading: !delSnap.hasData,
          canLoadMore: (delSnap.data?.length ?? 0) >= _deletedLimit,
          onLoadMore: _loadMoreDeleted,
          itemBuilder: (ctx, i) => _trashedTile(ctx, trashedDocs[i]),
        );
      },
    );
  }

  Widget _buildRegularCollectionView(
    BuildContext context, {
    required ({int seq, List<AdminDoc> docs}) rawSnapshot,
    required List<AdminDoc> visible,
    required List<AdminDoc> docs,
  }) {
    final nowUtc = _now().toUtc();
    _syncScheduleTimer(nearestAdminScheduleBoundaryUtc(def.name, visible, nowUtc, features: _features), nowUtc);
    final canLoadMore = rawSnapshot.docs.length >= _activeLimit;
    final canReorder = !_selection.active &&
        def.orderable &&
        _search.text.trim().isEmpty &&
        !canLoadMore &&
        _filter == ListFilter.all &&
        docs.length > 1;
    final bottomPad = _listBottomPadding(context);
    final orphanedPreset = def.name == 'seasons' && !canLoadMore
        ? orphanedSeasonPresetFor(
            _features.seasonPreset,
            visibleSeasons: visible,
            isPendingOrRestoring: (id) => _undo.isPending(id) || _undo.isRestoring(id),
          )
        : null;
    return BulkSelectionShell(
      active: _selection.active,
      onExit: _selection.exit,
      bar: _selection.active ? _selectionBar(context, docs) : null,
      child: AdminCenteredScrollView(
        maxWidth: _pageMaxWidth,
        slivers: [
          _headerSliver(context),
          SliverToBoxAdapter(
            child: _toolbar(context, visible.length, docs.length, canReorder, hasItems: docs.isNotEmpty),
          ),
          if (orphanedPreset != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: OrphanedSeasonPresetBanner(
                  busy: _clearingOrphanPreset || _actionGuard.isBusy,
                  onClear: () => _clearOrphanedPreset(orphanedPreset.seasonId),
                ),
              ),
            ),
          if (docs.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(12, 24, 12, bottomPad),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(context.tr(visible.isEmpty ? 'noItems' : 'noMatches')),
                    if (canLoadMore)
                      _loadMoreFooter(
                        context,
                        buttonKey: const Key('collection-load-more'),
                        onPressed: _loadMoreActive,
                      ),
                  ]),
                ),
              ),
            )
          else if (canReorder)
            SliverToBoxAdapter(
              child: ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                padding: EdgeInsets.fromLTRB(12, 4, 12, canLoadMore ? 8 : bottomPad),
                itemCount: docs.length,
                onReorderItem: (from, to) => _reorder(context, docs, from, to),
                itemBuilder: (context, i) => _tile(context, docs[i], dragIndex: i, docs: docs),
              ),
            )
          else
            _buildResponsiveDocsSliver(docs, canLoadMore ? 8 : bottomPad),
          if (docs.isNotEmpty && canLoadMore)
            SliverToBoxAdapter(
              child: _loadMoreFooter(
                context,
                buttonKey: const Key('collection-load-more'),
                onPressed: _loadMoreActive,
                bottomPadding: bottomPad,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveCollectionContent(BuildContext context, AsyncSnapshot<({int seq, List<AdminDoc> docs})> snap) {
    if (snap.hasError) {
      _cancelScheduleTimer();
      return AdminStreamErrorView(
        error: snap.error!,
        stackTrace: snap.stackTrace,
        section: 'admin_${def.name}',
        source: 'collection_stream',
        onRetry: _retry,
      );
    }
    if (!snap.hasData) {
      _cancelScheduleTimer();
      return const Center(child: CircularProgressIndicator());
    }
    final rawSnapshot = snap.data!;
    final merged = _mergeCollectionSnapshot(rawSnapshot);
    final visible = merged.visible;
    final inTrash = _filter == ListFilter.deleted;
    _undo.checkLazyPurge(widget.repo, def, rawSnapshot.docs);

    if (def.name == 'categories' && _entriesStream != null && _pagesStream != null) {
      return _buildCategoriesStreams(
        context,
        visible: visible,
        rawCategoryDocCount: rawSnapshot.docs.length,
        inTrash: inTrash,
      );
    }
    if (inTrash) return _buildRegularTrashView(context);
    final docs = filterAdminDocs(
      def,
      visible,
      query: _search.text,
      filter: _filter,
      statusFilter: def.name == 'priests' ? _priestFilter : PriestStatusFilter.all,
      liturgyFilter: def.name == 'liturgies' ? _liturgyFilter : LiturgyScheduleFilter.all,
      meetingStageFilter: def.name == 'meetings' ? _meetingStageFilter : MeetingStageGroupFilter.all,
      filterSoftDeleted: false,
    );
    return _buildRegularCollectionView(context, rawSnapshot: rawSnapshot, visible: visible, docs: docs);
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return ScaffoldMessenger(
      key: _messengerKey,
      child: Scaffold(
        backgroundColor: context.pal.background,
        body: Stack(
          children: [
            StreamBuilder<({int seq, List<AdminDoc> docs})>(
              // A new stream (another backend) gets a fresh StreamBuilder: a reused
              // one keeps the old backend's list while the new one loads.
              key: ObjectKey(_stream),
              stream: _stream,
              builder: _buildActiveCollectionContent,
            ),
            if (_undoTapShieldTimer != null && !_undo.hasActiveBar)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 112,
                child: GestureDetector(
                  key: const Key('undo-vacated-tap-shield'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: () {},
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoriesTrash(BuildContext context, CollectionDef entriesDef, CollectionDef pagesDef) {
    final catsS = _deletedStream ??= widget.repo.watchDeleted(widget.def.name, limit: _deletedLimit);
    final entriesS = _deletedEntriesStream ??= widget.repo.watchDeleted('entries', limit: _deletedLimit);
    final pagesS = _deletedPagesStream ??= widget.repo.watchDeleted('pages', limit: _deletedLimit);
    Widget err(AsyncSnapshot<List<AdminDoc>> s, String src) => AdminStreamErrorView(
        error: s.error!, stackTrace: s.stackTrace, section: 'admin_categories', source: src, onRetry: _retryDeleted);
    List<AdminDoc> filt(CollectionDef d, List<AdminDoc> list) =>
        filterAdminDocs(d, list, query: _search.text, filter: ListFilter.deleted, filterSoftDeleted: false);
    return StreamBuilder<List<AdminDoc>>(
      key: ObjectKey(catsS),
      stream: catsS,
      builder: (context, cSnap) {
        if (!cSnap.hasData && cSnap.hasError) return err(cSnap, 'deleted_categories_stream');
        return StreamBuilder<List<AdminDoc>>(
          key: ObjectKey(entriesS),
          stream: entriesS,
          builder: (context, eSnap) {
            if (!eSnap.hasData && eSnap.hasError) return err(eSnap, 'deleted_entries_stream');
            return StreamBuilder<List<AdminDoc>>(
              key: ObjectKey(pagesS),
              stream: pagesS,
              builder: (context, pSnap) {
                if (!pSnap.hasData && pSnap.hasError) return err(pSnap, 'deleted_pages_stream');
                if (cSnap.hasData) _undo.checkLazyPurge(widget.repo, def, cSnap.data!);
                if (eSnap.hasData) _undo.checkLazyPurge(widget.repo, entriesDef, eSnap.data!);
                if (pSnap.hasData) _undo.checkLazyPurge(widget.repo, pagesDef, pSnap.data!);
                final tCats = _sortTrashedDocs((cSnap.data ?? const []).where((d) => def.matches(d.data) && _undo.isTrashed(d)));
                final tEntries = _sortTrashedDocs((eSnap.data ?? const []).where(_undo.isTrashed));
                final tPages = _sortTrashedDocs(
                  (pSnap.data ?? const []).where((d) => _undo.isTrashed(d) && isCustomSectionPage(d)),
                );
                final pairs = <({CollectionDef targetDef, AdminDoc doc})>[
                  for (final c in filt(def, tCats)) (targetDef: def, doc: c),
                  for (final e in filt(entriesDef, tEntries)) (targetDef: entriesDef, doc: e),
                  for (final p in filt(pagesDef, tPages)) (targetDef: pagesDef, doc: p),
                ]..sort((a, b) => _compareTrashedDocs(a.doc, b.doc));
                return _buildTrashView(
                  context,
                  totalCount: tCats.length + tEntries.length + tPages.length,
                  shownCount: pairs.length,
                  loading: !cSnap.hasData || !eSnap.hasData || !pSnap.hasData,
                  showUnconfirmed: entriesDef.hasSample,
                  canLoadMore: (cSnap.data?.length ?? 0) >= _deletedLimit ||
                      (eSnap.data?.length ?? 0) >= _deletedLimit ||
                      (pSnap.data?.length ?? 0) >= _deletedLimit,
                  onLoadMore: _loadMoreDeleted,
                  itemBuilder: (ctx, i) => _trashedTile(ctx, pairs[i].doc, targetDef: pairs[i].targetDef, showTypeTag: true),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _loadMoreFooter(
    BuildContext context, {
    required Key buttonKey,
    required VoidCallback onPressed,
    double bottomPadding = 24,
  }) =>
      Padding(
        padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPadding),
        child: Center(
          child: OutlinedButton.icon(
            key: buttonKey,
            onPressed: onPressed,
            icon: const Icon(Icons.expand_more),
            label: Text(context.tr('loadMore')),
          ),
        ),
      );

  Widget _buildTrashView(
    BuildContext context, {
    required int totalCount,
    required int shownCount,
    required bool loading,
    bool showUnconfirmed = false,
    bool canLoadMore = false,
    VoidCallback? onLoadMore,
    required IndexedWidgetBuilder itemBuilder,
  }) {
    final bottomPad = _listBottomPadding(context);
    return AdminCenteredScrollView(
      maxWidth: _pageMaxWidth,
      slivers: [
        _headerSliver(context),
        SliverToBoxAdapter(
          child: _toolbar(
            context,
            totalCount,
            shownCount,
            false,
            showUnconfirmed: showUnconfirmed,
            hasItems: false,
            trashedCount: totalCount,
            trashedHasMore: canLoadMore,
          ),
        ),
        if (shownCount > 0) SliverToBoxAdapter(child: _trashHintBanner(context)),
        if (loading && shownCount == 0)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (shownCount == 0)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, 24, 12, bottomPad),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(context.tr(totalCount == 0 ? 'noTrashedItems' : 'noMatches')),
                    if (canLoadMore && onLoadMore != null)
                      _loadMoreFooter(
                        context,
                        buttonKey: const Key('trash-load-more'),
                        onPressed: onLoadMore,
                      ),
                  ],
                ),
              ),
            ),
          )
        else ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(12, 4, 12, canLoadMore ? 8 : bottomPad),
            sliver: SliverList.builder(itemCount: shownCount, itemBuilder: itemBuilder),
          ),
          if (canLoadMore && onLoadMore != null)
            SliverToBoxAdapter(
              child: _loadMoreFooter(
                context,
                buttonKey: const Key('trash-load-more'),
                onPressed: onLoadMore,
                bottomPadding: bottomPad,
              ),
            ),
        ],
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    int total,
    int shown,
    bool canReorder, {
    bool showUnconfirmed = false,
    bool hasItems = false,
    int trashedCount = 0,
    bool trashedHasMore = false,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (def.noteAr.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(context.pick(def.noteAr, def.noteEn),
                key: const Key('admin-collectionNote'),
                style: TextStyle(color: context.pal.ink, fontSize: 15, height: 1.6)),
          ),
        AdminResponsiveRow(
          flexes: const [1, null],
          horizontalSpacing: 4,
          verticalSpacing: 8,
          children: [
            AdminSearchField(
              fieldKey: const Key('admin-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
            ),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_isGridCollection &&
                    _filter != ListFilter.deleted &&
                    MediaQuery.sizeOf(context).width >= kAdminCompactTableBreakpoint)
                  ScheduleViewModeToggle(
                    mode: _scheduleViewMode,
                    onChanged: (mode) => setState(() => _scheduleViewMode = mode),
                  ),
                if (!_selection.active)
                  BulkSelectButton(
                    key: const Key('admin-selectMode'),
                    onPressed: (hasItems && !_selection.busy) ? _selection.enter : null,
                  ),
                // The public page that shows this collection (CollectionDef.publicPath).
                if (def.name == 'liturgies')
                  IconButton(
                    key: const Key('admin-previewScheduleDate'),
                    tooltip: context.tr('previewScheduleDate'),
                    style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.visibility_outlined),
                    onPressed: (_actionGuard.isBusy || _actionGuard.isDialogOpen)
                        ? null
                        : () => _actionGuard.runDialog(
                              () => showScheduleDatePreview(context, repo: widget.repo),
                            ),
                  ),
                IconButton(
                  key: const Key('admin-openOnSite'),
                  tooltip: context.tr('openOnSite'),
                  style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.open_in_new_rounded),
                  onPressed: () => _openOnSite(context),
                ),
              ],
            ),
          ],
        ),
        if (def.name == 'liturgies') ...[
          const SizedBox(height: 4),
          LiturgyFilterStrip(
            selected: _liturgyFilter,
            onSelected: (f) => setState(() => _liturgyFilter = f),
          ),
        ],
        if (def.name == 'meetings') ...[
          const SizedBox(height: 4),
          MeetingStageFilterStrip(
            selected: _meetingStageFilter,
            onSelected: (g) => setState(() => _meetingStageFilter = g),
          ),
        ],
        if (def.name == 'priests') ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final s in PriestStatusFilter.values)
              ChoiceChip(
                key: ValueKey('priestFilter-${s.name}'),
                label: Text(switch (s) {
                  PriestStatusFilter.all => context.tr('filter_all'),
                  PriestStatusFilter.serving => context.tr('opt_serving'),
                  PriestStatusFilter.departed => context.tr('opt_departed'),
                }),
                selected: _priestFilter == s,
                showCheckmark: false,
                labelStyle: TextStyle(color: _priestFilter == s ? context.pal.onBar : context.pal.primary),
                onSelected: (_) => setState(() => _priestFilter = s),
              ),
          ]),
        ],
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final f in ListFilter.values)
            if ((f != ListFilter.unconfirmed || def.hasSample || showUnconfirmed) &&
                ((f != ListFilter.visible && f != ListFilter.hidden) || def.hasVisible))
              ChoiceChip(
                key: ValueKey('filter-${f.name}'),
                label: Text(
                  f == ListFilter.deleted && trashedCount > 0
                      ? context.tr('filter_deleted_count', {
                          'n': trashedHasMore ? '$trashedCount+' : '$trashedCount',
                        })
                      : context.tr('filter_${f.name}'),
                ),
                selected: _filter == f,
                showCheckmark: false,
                labelStyle: TextStyle(color: _filter == f ? context.pal.onBar : context.pal.primary),
                onSelected: (_) => _setFilter(f),
              ),
          Text('  ${context.tr('showingCount', {'n': '$shown', 't': '$total'})}',
              style: TextStyle(color: context.pal.muted, fontSize: 12)),
          if (canReorder)
            Text('  ↕ ${context.tr('dragToReorder')}', style: TextStyle(color: context.pal.muted, fontSize: 12)),
          if (_lastDocs.isNotEmpty)
            AdminFreshnessStamp(
              key: ValueKey('section-freshness-${def.name}'),
              updatedAt: sectionFreshnessOf(
                _lastDocs.where(_isVisibleDoc).map((d) => d.updatedAt),
                nowCairo: _now(),
              ).latestUpdatedAt,
              nowCairo: _now(),
              sectionLevel: true,
              fontSize: 12,
            ),
        ]),
      ]),
    );
  }

  /// Opens [CollectionDef.publicPath] in a new tab on web (the dashboard stays
  /// open), in the dashboard's language; elsewhere navigates to it in the app.
  void _openOnSite(BuildContext context, [String? path]) {
    path ??= publicPathFor(def, english: !context.isAr);
    if (kIsWeb) {
      openUrl(Uri.base.resolve(path).toString());
    } else {
      context.go(path);
    }
  }

  Widget _categoriesBody(
    BuildContext context, {
    required CollectionDef entriesDef,
    required CollectionDef pagesDef,
    required List<AdminDoc> allVisibleCats,
    required List<AdminDoc> shownCats,
    required Map<String, List<AdminDoc>> entriesByCat,
    required Map<String, List<AdminDoc>> allEntriesByCat,
    required Map<String, List<AdminDoc>> sectionPagesByCat,
    required Map<String, List<AdminDoc>> allSectionPagesByCat,
    required List<CustomCategory> shownBuiltIns,
    required bool hasAnyBuiltInPages,
    required bool hasFilter,
    required List<AdminDoc> unassigned,
    List<AdminDoc> unassignedPages = const [],
    required bool canReorder,
    Set<String> emptyCatIds = const {},
    bool categoryChildrenCapped = false,
  }) {
    final hasUnassigned = unassigned.isNotEmpty || unassignedPages.isNotEmpty;
    if (allVisibleCats.isEmpty && !hasUnassigned && !hasAnyBuiltInPages) {
      return Center(
        key: const Key('emptyCategories'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.folder_open_rounded, size: 48, color: context.pal.muted),
            const SizedBox(height: 12),
            Text(context.tr('emptySectionsPrompt'),
                textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('addFirstSectionBtn'),
              onPressed: () => _openEditor(context, null),
              icon: const Icon(Icons.add),
              label: Text(context.tr('addFirstSection')),
            ),
          ]),
        ),
      );
    }
    if (shownCats.isEmpty && !hasUnassigned && shownBuiltIns.isEmpty) {
      return Center(child: Text(context.tr('noMatches')));
    }
    final bottomPad = _listBottomPadding(context);
    if (canReorder && !hasUnassigned && shownBuiltIns.isEmpty) {
      return ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        padding: EdgeInsets.fromLTRB(12, 4, 12, bottomPad),
        itemCount: shownCats.length,
        onReorderItem: (from, to) => _reorder(context, shownCats, from, to),
        itemBuilder: (context, i) => _categoryTile(
          context,
          shownCats[i],
          entriesDef: entriesDef,
          pagesDef: pagesDef,
          entries: entriesByCat[shownCats[i].id] ?? const [],
          sectionPages: sectionPagesByCat[shownCats[i].id] ?? const [],
          hasAnyEntries: allEntriesByCat[shownCats[i].id]?.isNotEmpty ?? false,
          hasAnyPages: allSectionPagesByCat[shownCats[i].id]?.isNotEmpty ?? false,
          hasFilter: hasFilter,
          dragIndex: i,
          docs: shownCats,
          isEmptyHidden: emptyCatIds.contains(shownCats[i].id),
          categoryChildrenCapped: categoryChildrenCapped,
        ),
      );
    }
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(12, 4, 12, bottomPad),
      children: [
        if (allVisibleCats.isEmpty && !hasAnyBuiltInPages)
          Card(
            key: const Key('emptyCategories'),
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text(context.tr('emptySectionsPrompt'),
                    textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const Key('addFirstSectionBtn'),
                  onPressed: () => _openEditor(context, null),
                  icon: const Icon(Icons.add),
                  label: Text(context.tr('addFirstSection')),
                ),
              ]),
            ),
          ),
        if (canReorder)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: shownCats.length,
            onReorderItem: (from, to) => _reorder(context, shownCats, from, to),
            itemBuilder: (context, i) => _categoryTile(
              context,
              shownCats[i],
              entriesDef: entriesDef,
              pagesDef: pagesDef,
              entries: entriesByCat[shownCats[i].id] ?? const [],
              sectionPages: sectionPagesByCat[shownCats[i].id] ?? const [],
              hasAnyEntries: allEntriesByCat[shownCats[i].id]?.isNotEmpty ?? false,
              hasAnyPages: allSectionPagesByCat[shownCats[i].id]?.isNotEmpty ?? false,
              hasFilter: hasFilter,
              dragIndex: i,
              docs: shownCats,
              isEmptyHidden: emptyCatIds.contains(shownCats[i].id),
              categoryChildrenCapped: categoryChildrenCapped,
            ),
          )
        else
          for (final c in shownCats)
            _categoryTile(
              context,
              c,
              entriesDef: entriesDef,
              pagesDef: pagesDef,
              entries: entriesByCat[c.id] ?? const [],
              sectionPages: sectionPagesByCat[c.id] ?? const [],
              hasAnyEntries: allEntriesByCat[c.id]?.isNotEmpty ?? false,
              hasAnyPages: allSectionPagesByCat[c.id]?.isNotEmpty ?? false,
              hasFilter: hasFilter,
              isEmptyHidden: emptyCatIds.contains(c.id),
              categoryChildrenCapped: categoryChildrenCapped,
            ),
        for (final b in shownBuiltIns)
          _builtInCategoryTile(
            context,
            b,
            pagesDef: pagesDef,
            sectionPages: sectionPagesByCat[b.id] ?? const [],
            hasAnyPages: allSectionPagesByCat[b.id]?.isNotEmpty ?? false,
            hasFilter: hasFilter,
          ),
        if (hasUnassigned)
          _unassignedCard(
            context,
            entriesDef,
            unassigned,
            pagesDef: pagesDef,
            unassignedPages: unassignedPages,
          ),
      ],
    );
  }

  bool _isNonOwnerDonationsSlugPage(CollectionDef targetDef, AdminDoc d) =>
      !widget.isOwner &&
      targetDef.name == 'pages' &&
      '${d.data['slug'] ?? ''}'.trim() == 'donations';

  bool _isOwnerLockedDonationPage(CollectionDef targetDef, AdminDoc d) =>
      _isNonOwnerDonationsSlugPage(targetDef, d) ||
      (!widget.isOwner && targetDef.name == 'pages' && pageDataHasDonationBlock(d.data));

  Widget _namedDeleteButton(
    BuildContext context, {
    required Key key,
    required VoidCallback? onPressed,
    String? tooltip,
  }) {
    final color = onPressed == null ? Theme.of(context).disabledColor : context.pal.alert;
    return Tooltip(
      message: tooltip ?? context.tr('delete'),
      child: TextButton.icon(
        key: key,
        onPressed: onPressed,
        icon: Icon(Icons.delete_outline, color: color, size: 18),
        label: Text(context.tr('delete'), style: TextStyle(color: color)),
      ),
    );
  }

  Widget _openOnSiteButton(BuildContext context, AdminDoc d, String itemPath) => Tooltip(
        message: context.tr('openItemOnSite'),
        child: TextButton.icon(
          key: ValueKey('openItem-${d.id}'),
          onPressed: () => _openOnSite(context, itemPath),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text(context.tr('openOnSite')),
        ),
      );

  String _visKey(String collection, String id) => '$collection:$id';

  Stream<({int seq, List<AdminDoc> docs})> _trackStream(
    String collection,
    Stream<List<AdminDoc>> source,
  ) {
    final epoch = _screenEpoch;
    return source.map((docs) {
      if (epoch != _screenEpoch) return (seq: 0, docs: docs);
      final seq = (_streamSeqByCollection[collection] ?? 0) + 1;
      _streamSeqByCollection[collection] = seq;
      if (collection == 'donations') {
        _donationsLoaded = true;
        _lastDonationDocs = docs;
        _hasDonationDoc.value = docs.any((d) => def.matches(d.data) && _isVisibleDoc(d));
      }
      return (seq: seq, docs: docs);
    });
  }

  void _syncStreamVisibility(String collection, ({int seq, List<AdminDoc> docs}) snapshot) {
    final seq = snapshot.seq;
    for (final d in snapshot.docs) {
      final k = _visKey(collection, d.id);
      final streamVisible = d.data['visible'] != false;
      _latestStreamVisible[k] = streamVisible;
      final settledSeq = _settledAtStreamSeq[k];
      final hasNewerSnapshot = settledSeq != null && seq > settledSeq;
      if (!_togglingVisibility.contains(k) &&
          _optimisticVisible.containsKey(k) &&
          (hasNewerSnapshot || _optimisticVisible[k] == streamVisible)) {
        _optimisticVisible.remove(k);
        _settledAtStreamSeq.remove(k);
      }
    }
  }

  bool _effectiveHidden(AdminDoc d, {CollectionDef? targetDef}) {
    final k = _visKey((targetDef ?? def).name, d.id);
    final streamVisible = d.data['visible'] != false;
    _latestStreamVisible[k] = streamVisible;
    final opt = _optimisticVisible[k];
    if (opt != null) {
      if (!_togglingVisibility.contains(k) && streamVisible == opt) {
        _optimisticVisible.remove(k);
        return !streamVisible;
      }
      return !opt;
    }
    return !streamVisible;
  }

  /// Renders an admin row whose main body opens [onTap] (`DocEditor`), keeping [trailing]
  /// (visibility toggle / desktop reorder buttons / duplicate) outside `ListTile`'s `InkWell`
  /// and pinned to the top-end corner so rapid taps on or near the eye can never leak to [onTap].
  Widget _splitActionRow({
    Key? tileKey,
    bool dense = false,
    EdgeInsetsGeometry? contentPadding,
    Widget? leading,
    required Widget title,
    Widget? subtitle,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    Widget? trailing,
    double trailingEndPadding = 8,
  }) {
    final effectivePadding = contentPadding ??
        EdgeInsetsDirectional.only(
          start: 16,
          end: trailing == null ? 16 : 4,
        );
    final tile = ListTile(
      key: tileKey,
      dense: dense,
      contentPadding: effectivePadding,
      leading: leading,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
      onLongPress: onLongPress,
    );
    if (trailing == null) return tile;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: tile),
        Padding(
          padding: EdgeInsetsDirectional.only(top: dense ? 2 : 4, end: trailingEndPadding),
          child: trailing,
        ),
      ],
    );
  }

  double _listBottomPadding(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final undoClearance = _undo.hasActiveBar ? 112.0 : 0.0;
    return 32 + safeBottom + undoClearance;
  }

  Widget _visibilityButton(
    BuildContext context,
    AdminDoc d, {
    required Key key,
    CollectionDef? targetDef,
    bool? parentCategoryVisible,
  }) {
    final activeDef = targetDef ?? def;
    final ownerLocked = _isOwnerLockedDonationPage(activeDef, d);
    final k = _visKey(activeDef.name, d.id);
    final saving = _togglingVisibility.contains(k);
    final hidden = _effectiveHidden(d, targetDef: activeDef);
    final label = ownerLocked
        ? context.tr('donationPageOwnerOnlyTooltip')
        : (saving ? context.tr('savingVisibility') : context.tr(hidden ? 'show' : 'hide'));
    // Keep a constant >=48x48 hit target and always-active TapGestureRecognizer
    // so rapid taps (even if a write completes mid-press) never leak to ListTile.onTap.
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () {},
        child: IconButton(
          key: key,
          tooltip: label,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          onPressed: ownerLocked || saving
              ? null
              : () => _setVisible(
                    context,
                    d,
                    hidden,
                    targetDef: activeDef,
                    parentCategoryVisible: parentCategoryVisible,
                  ),
          icon: SizedBox.square(
            dimension: 24,
            child: Center(
              child: saving
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.primary),
                    )
                  : Icon(
                      hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                      color: ownerLocked
                          ? Theme.of(context).disabledColor
                          : (hidden ? context.pal.muted : context.pal.success),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _categoryTile(
    BuildContext context,
    AdminDoc d, {
    required CollectionDef entriesDef,
    required CollectionDef pagesDef,
    required List<AdminDoc> entries,
    required List<AdminDoc> sectionPages,
    bool hasAnyEntries = false,
    bool hasAnyPages = false,
    bool hasFilter = false,
    int? dragIndex,
    List<AdminDoc>? docs,
    bool isEmptyHidden = false,
    bool categoryChildrenCapped = false,
  }) {
    final hidden = _effectiveHidden(d);
    final vis = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: def.name,
        data: d.data,
        features: _features,
        now: _now(),
        itemVisibleOverride: !hidden,
      ),
    );
    final badge = adminVisibilityBadgeSpec(context.pal, vis.state);
    final muted = !vis.isLive;
    final updated = d.updatedAt;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final itemPath = itemPublicPathFor(
      def,
      d.id,
      d.data,
      english: !context.isAr,
      features: vis.effectiveFeatures,
      isEmptyCategory: isEmptyHidden,
      nowUtc: _now().toUtc(),
    );
    final moves = <Widget>[
      if (dragIndex != null && docs != null) ...[
        IconButton(
          key: ValueKey('moveUp-${d.id}'),
          tooltip: context.tr('moveUp'),
          icon: const Icon(Icons.arrow_upward),
          onPressed: dragIndex == 0 ? null : () => _reorder(context, docs, dragIndex, dragIndex - 1),
        ),
        IconButton(
          key: ValueKey('moveDown-${d.id}'),
          tooltip: context.tr('moveDown'),
          icon: const Icon(Icons.arrow_downward),
          onPressed: dragIndex == docs.length - 1 ? null : () => _reorder(context, docs, dragIndex, dragIndex + 1),
        ),
      ],
    ];
    final bool? categoryHasContent =
        !isEmptyHidden ? true : (categoryChildrenCapped ? null : false);
    final openItem = itemPath == null ? null : _openOnSiteButton(context, d, itemPath);
    final selected = _selection.isSelected(d.id);
    return Card(
      key: ValueKey(d.id),
      margin: const EdgeInsets.only(bottom: 10),
      color: muted ? context.pal.surfaceAlt.withValues(alpha: 0.7) : context.pal.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _splitActionRow(
          leading: _selection.active
              ? BulkRowCheckbox(
                  key: ValueKey('select-${d.id}'),
                  value: selected,
                  semanticLabel: context.tr('selectItemLabel', {'n': _title(d)}),
                  onChanged: _selection.busy ? null : (_) => _selection.toggle(d.id),
                )
              : (dragIndex != null
                  ? ReorderableDragStartListener(index: dragIndex, child: const Icon(Icons.drag_indicator))
                  : null),
          title: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(_title(d),
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: muted ? context.pal.muted : context.pal.ink)),
              _Tag(context.tr(badge.labelKey), badge.color),
              if (isEmptyHidden)
                _Tag(context.tr('emptyHiddenFromVisitors'), context.pal.muted),
            ],
          ),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            AdminFreshnessStamp(
              key: ValueKey('stamp-${d.id}'),
              updatedAt: updated,
              updatedBy: d.updatedBy,
              nowCairo: _now(),
            ),
            if (!_selection.active && narrow && moves.isNotEmpty) Wrap(children: moves),
          ]),
          onTap: _selection.active ? () => _selection.toggle(d.id) : () => _openEditor(context, d),
          onLongPress: _selection.active ? null : () => _selection.enter(initialId: d.id),
          trailing: _selection.active
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  if (!narrow) ...moves,
                  _visibilityButton(context, d, key: ValueKey('visibility-${d.id}')),
                ]),
        ),
        const Divider(height: 1),
        if (entries.isEmpty && sectionPages.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
              context.tr(hasFilter && (hasAnyEntries || hasAnyPages) ? 'noMatches' : 'sectionEmptyItems'),
              style: TextStyle(color: context.pal.muted, fontSize: 13),
            ),
          )
        else ...[
          for (var i = 0; i < entries.length; i++)
            _entryRow(
              context,
              entriesDef,
              entries[i],
              index: (!hasFilter && !_selection.active && entries.length > 1) ? i : null,
              siblings: entries,
              parentHidden: hidden,
            ),
          for (var i = 0; i < sectionPages.length; i++)
            _sectionPageRow(
              context,
              pagesDef,
              sectionPages[i],
              index: (!hasFilter && !_selection.active && sectionPages.length > 1) ? i : null,
              siblings: sectionPages,
              parentHidden: hidden,
            ),
        ],
        if (!_selection.active)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  key: ValueKey('addEntryIn-${d.id}'),
                  onPressed: () => _chooseAddInSection(
                    context,
                    d,
                    entriesDef: entriesDef,
                    pagesDef: pagesDef,
                  ),
                  icon: const Icon(Icons.add),
                  label: Text(context.tr('addSectionItem')),
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_pendingRecoveryByCategory.containsKey(d.id))
                      TextButton.icon(
                        key: ValueKey('retryCategoryRestore-${d.id}'),
                        onPressed: (_restoringTrashKeys.contains(_visKey(def.name, d.id)) ||
                                _actionGuard.isKeyBusy(_visKey(def.name, d.id)) ||
                                _selection.busy)
                            ? null
                            : () => _retryCategoryChildrenRestore(d),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(context.tr('catRetryRecovery')),
                      ),
                    ?openItem,
                    if (adminSectionShareUrl(
                          vis.effectiveFeatures,
                          AdminShareItem(
                            collection: def.name,
                            docId: d.id,
                            data: d.data,
                            now: _now(),
                            categoryHasContent: categoryHasContent,
                          ),
                        ) !=
                        null)
                      CopyWhatsAppButton(
                        key: ValueKey('copy-wa-${d.id}'),
                        onPressed: _isShareDisabled(def.name, d.id)
                            ? null
                            : () => _shareDocWhatsApp(
                                  context,
                                  d,
                                  hidden: hidden,
                                  categoryHasContent: categoryHasContent,
                                ),
                      ),
                    _namedDeleteButton(
                      context,
                      key: ValueKey('delete-${d.id}'),
                      onPressed: _isDeleteDisabled(def.name, d.id) ? null : () => _deleteCategory(d),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ]),
    );
  }

  Future<void> _chooseAddInSection(
    BuildContext context,
    AdminDoc category, {
    required CollectionDef entriesDef,
    required CollectionDef pagesDef,
  }) async {
    final customPagesEnabled = _canAddFullPage;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        key: ValueKey('addSectionChoiceDialog-${category.id}'),
        title: Text(ctx.tr('addSectionItem')),
        children: [
          SimpleDialogOption(
            key: ValueKey('addQuickCard-${category.id}'),
            onPressed: () => Navigator.pop(ctx, 'entry'),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: 48,
              leading: Icon(Icons.view_agenda_outlined, color: ctx.pal.primary),
              title: Text(ctx.tr('addQuickCard'), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(ctx.tr('addQuickCardHint')),
            ),
          ),
          SimpleDialogOption(
            key: ValueKey('addFullPage-${category.id}'),
            onPressed: customPagesEnabled ? () => Navigator.pop(ctx, 'page') : null,
            child: ListTile(
              enabled: customPagesEnabled,
              contentPadding: EdgeInsets.zero,
              minTileHeight: 48,
              leading: Icon(
                Icons.article_outlined,
                color: customPagesEnabled ? ctx.pal.primary : ctx.pal.muted,
              ),
              title: Text(
                ctx.tr('addFullPage'),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: customPagesEnabled ? null : ctx.pal.muted,
                ),
              ),
              subtitle: Text(
                ctx.tr(customPagesEnabled ? 'addFullPageHint' : 'addFullPageDisabledHint'),
                style: customPagesEnabled ? null : TextStyle(color: ctx.pal.muted),
              ),
            ),
          ),
        ],
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'page') {
      if (!_canAddFullPage) return;
      await _openEditor(
        context,
        null,
        targetDef: pagesDef,
        extraDefaults: {'placement': PagePlacements.section, 'categoryId': category.id},
      );
      return;
    }
    await _openEditor(
      context,
      null,
      targetDef: entriesDef,
      extraDefaults: {'categoryId': category.id},
    );
  }

  Widget _builtInCategoryTile(
    BuildContext context,
    CustomCategory b, {
    required CollectionDef pagesDef,
    required List<AdminDoc> sectionPages,
    bool hasAnyPages = false,
    bool hasFilter = false,
  }) {
    final showAddPage = _canAddFullPage && !_selection.active;
    return Card(
      key: ValueKey(b.id),
      margin: const EdgeInsets.only(bottom: 10),
      color: context.pal.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          title: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(context.pick(b.nameAr, b.nameEn),
                  style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.ink)),
              _Tag(context.tr('builtInSectionTag'), context.pal.primary),
            ],
          ),
        ),
        const Divider(height: 1),
        if (sectionPages.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
              context.tr(hasFilter && hasAnyPages ? 'noMatches' : 'sectionEmptyItems'),
              style: TextStyle(color: context.pal.muted, fontSize: 13),
            ),
          )
        else
          for (var i = 0; i < sectionPages.length; i++)
            _sectionPageRow(
              context,
              pagesDef,
              sectionPages[i],
              index: (!hasFilter && !_selection.active && sectionPages.length > 1) ? i : null,
              siblings: sectionPages,
            ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Wrap(
            alignment: showAddPage ? WrapAlignment.spaceBetween : WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              if (showAddPage)
                OutlinedButton.icon(
                  key: ValueKey('addPageIn-${b.id}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: () => _openEditor(
                    context,
                    null,
                    targetDef: pagesDef,
                    extraDefaults: {
                      'placement': PagePlacements.section,
                      'categoryId': b.id,
                    },
                  ),
                  icon: const Icon(Icons.add),
                  label: Text(context.tr('addFullPage')),
                ),
              if (_effectiveFeatures.routeEnabled('/${b.slug}'))
                _openOnSiteButton(
                  context,
                  AdminDoc(b.id, const {}),
                  !context.isAr ? '/${b.slug}?lang=en' : '/${b.slug}',
                ),
            ],
          ),
        ),
      ]),
    );
  }

  List<Widget> _sectionMoveButtons(
    BuildContext context,
    CollectionDef targetDef,
    AdminDoc d, {
    required int? index,
    required List<AdminDoc>? siblings,
    required String keyPrefix,
  }) {
    if (index == null || siblings == null || siblings.length <= 1) return const [];
    final style = IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return [
      IconButton(
        key: ValueKey('${keyPrefix}Up-${d.id}'),
        tooltip: context.tr('moveUp'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        style: style,
        icon: const Icon(Icons.arrow_upward),
        onPressed: index == 0 ? null : () => _reorder(context, siblings, index, index - 1, targetDef: targetDef),
      ),
      IconButton(
        key: ValueKey('${keyPrefix}Down-${d.id}'),
        tooltip: context.tr('moveDown'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        style: style,
        icon: const Icon(Icons.arrow_downward),
        onPressed: index == siblings.length - 1
            ? null
            : () => _reorder(context, siblings, index, index + 1, targetDef: targetDef),
      ),
    ];
  }

  Widget _sectionPageRow(
    BuildContext context,
    CollectionDef pagesDef,
    AdminDoc p, {
    int? index,
    List<AdminDoc>? siblings,
    bool parentHidden = false,
  }) {
    final customPagesOff = !_features.enabled(Sections.customPages);
    final hidden = _effectiveHidden(p, targetDef: pagesDef);
    final vis = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: pagesDef.name,
        data: p.data,
        features: _features,
        now: _now(),
        itemVisibleOverride: !hidden,
        parentCategoryVisible: !parentHidden,
      ),
    );
    final badge = adminVisibilityBadgeSpec(context.pal, vis.state);
    final muted = !vis.isLive || customPagesOff;
    final sub = _subtitle(context, p, pagesDef);
    final moves = _sectionMoveButtons(
      context,
      pagesDef,
      p,
      index: index,
      siblings: siblings,
      keyPrefix: 'moveSectionPage',
    );
    final ownerLocked = _isOwnerLockedDonationPage(pagesDef, p);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _splitActionRow(
        tileKey: Key('sectionPageRow-${p.id}'),
        dense: true,
        contentPadding: const EdgeInsetsDirectional.only(start: 20, end: 4),
        leading: Icon(Icons.description_outlined, size: 18, color: context.pal.muted),
        title: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            Text(_title(p, pagesDef),
                style: TextStyle(fontWeight: FontWeight.w600, color: muted ? context.pal.muted : context.pal.ink)),
            _Tag(context.tr('pageTag'), context.pal.primary),
            if (customPagesOff) ...[
              if (vis.state != AdminEffectiveVisibility.hiddenBySection)
                _Tag(context.tr(badge.labelKey), badge.color),
              _Tag(context.tr('customPagesOffTag'), context.pal.muted),
            ] else
              _Tag(context.tr(badge.labelKey), badge.color),
          ],
        ),
        subtitle: sub.isEmpty ? null : Text(sub),
        onTap: () => _openEditor(context, p, targetDef: pagesDef),
        trailing: _visibilityButton(
          context,
          p,
          key: ValueKey('visibilitySectionPage-${p.id}'),
          targetDef: pagesDef,
          parentCategoryVisible: !parentHidden,
        ),
      ),
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(44, 0, 8, 4),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              ...moves,
              TextButton.icon(
                key: ValueKey('duplicateSectionPage-${p.id}'),
                onPressed: () => _duplicateDoc(context, p, targetDef: pagesDef),
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: Text(context.tr('duplicate')),
              ),
              _namedDeleteButton(
                context,
                key: ValueKey('deleteSectionPage-${p.id}'),
                tooltip: ownerLocked ? context.tr('donationPageOwnerOnlyTooltip') : null,
                onPressed: ownerLocked || _isDeleteDisabled(pagesDef.name, p.id)
                    ? null
                    : () => _confirmDelete(p, targetDef: pagesDef),
              ),
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _unassignedCard(
    BuildContext context,
    CollectionDef entriesDef,
    List<AdminDoc> entries, {
    required CollectionDef pagesDef,
    List<AdminDoc> unassignedPages = const [],
  }) {
    return Card(
      key: const Key('unassignedItemsCard'),
      margin: const EdgeInsets.only(bottom: 10),
      color: context.pal.surfaceAlt,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(context.tr('unassignedItems'),
              style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.primary)),
        ),
        const Divider(height: 1),
        for (final e in entries) _entryRow(context, entriesDef, e),
        for (final p in unassignedPages) _sectionPageRow(context, pagesDef, p),
      ]),
    );
  }

  Widget _entryRow(
    BuildContext context,
    CollectionDef entriesDef,
    AdminDoc e, {
    int? index,
    List<AdminDoc>? siblings,
    bool parentHidden = false,
  }) {
    final hidden = _effectiveHidden(e, targetDef: entriesDef);
    final vis = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: entriesDef.name,
        data: e.data,
        features: _features,
        now: _now(),
        itemVisibleOverride: !hidden,
        parentCategoryVisible: !parentHidden,
      ),
    );
    final badge = adminVisibilityBadgeSpec(context.pal, vis.state);
    final muted = !vis.isLive;
    final unconfirmed = e.data['sample'] == true;
    final sub = _subtitle(context, e, entriesDef);
    final moves = _sectionMoveButtons(
      context,
      entriesDef,
      e,
      index: index,
      siblings: siblings,
      keyPrefix: 'moveEntry',
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _splitActionRow(
        tileKey: ValueKey('entry-${e.id}'),
        dense: true,
        contentPadding: const EdgeInsetsDirectional.only(start: 20, end: 4),
        leading: Icon(
          const IconData(0xf01e9, fontFamily: 'MaterialIcons', matchTextDirection: true),
          size: 18,
          color: context.pal.muted,
        ),
        title: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            Text(_title(e, entriesDef),
                style: TextStyle(fontWeight: FontWeight.w600, color: muted ? context.pal.muted : context.pal.ink)),
            _Tag(context.tr(badge.labelKey), badge.color),
            if (unconfirmed) _Tag(context.tr('sampleTag'), context.pal.goldText),
          ],
        ),
        subtitle: sub.isEmpty ? null : Text(sub),
        onTap: () => _openEditor(context, e, targetDef: entriesDef),
        trailing: _visibilityButton(
          context,
          e,
          key: ValueKey('visibilityEntry-${e.id}'),
          targetDef: entriesDef,
          parentCategoryVisible: !parentHidden,
        ),
      ),
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(44, 0, 8, 4),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              ...moves,
              TextButton.icon(
                key: ValueKey('duplicateEntry-${e.id}'),
                onPressed: () => _duplicateDoc(context, e, targetDef: entriesDef),
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: Text(context.tr('duplicate')),
              ),
              _namedDeleteButton(
                context,
                key: ValueKey('deleteEntry-${e.id}'),
                onPressed: _isDeleteDisabled(entriesDef.name, e.id) ? null : () => _confirmDelete(e, targetDef: entriesDef),
              ),
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _seasonPresetTag(BuildContext context) {
    final p = _features.seasonPreset!;
    final (labelKey, color) = switch (p.phaseAt(_now())) {
      SeasonPresetPhase.beforeStart => ('presetStagedTag', context.pal.goldText),
      SeasonPresetPhase.running => ('presetActiveTag', context.pal.success),
      SeasonPresetPhase.expired => ('presetExpiredTag', context.pal.muted),
    };
    return _Tag(context.tr(labelKey), color);
  }

  Widget _tile(BuildContext context, AdminDoc d, {int? dragIndex, List<AdminDoc>? docs, bool inGrid = false}) {
    final hidden = def.hasVisible ? _effectiveHidden(d) : d.data['visible'] == false;
    final parentCategoryVisible = _pageParentCategoryVisible(d);
    final vis = evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: def.name,
        data: d.data,
        features: _features,
        now: _now(),
        itemVisibleOverride: !hidden,
        parentCategoryVisible: parentCategoryVisible,
      ),
    );
    final badge = adminVisibilityBadgeSpec(context.pal, vis.state);
    final muted = !vis.isLive;
    final unconfirmed = d.data['sample'] == true;
    final stopped = d.data.containsKey('active') && d.data['active'] == false;
    final expired = _isExpired(def, d.data);
    final scheduled = !expired && _isScheduled(def, d.data);
    final showStoppedExtra = stopped &&
        vis.state != AdminEffectiveVisibility.inactiveAlert &&
        vis.state != AdminEffectiveVisibility.inactiveSeason;
    final showScheduledExtra = scheduled && vis.state != AdminEffectiveVisibility.scheduled;
    final showExpiredExtra = expired && vis.state != AdminEffectiveVisibility.expired;
    final draftUpcoming = def.name == 'seasons' && _isDraftUpcomingSeason(d.id, d.data);
    final isDepartedPriest = def.name == 'priests' && priestStatus(d.data) == 'departed';
    final sub = _subtitle(context, d);
    final updated = d.updatedAt;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    // Missing = on (PR #14), but only collections with detail routes have pages.
    final details = detailKindForCollection(def.name) != null && d.data['detailsEnabled'] != false;
    final itemPath = itemPublicPathFor(
      def,
      d.id,
      d.data,
      english: !context.isAr,
      features: vis.effectiveFeatures,
      nowUtc: _now().toUtc(),
      parentCategoryVisible: parentCategoryVisible,
    );
    final sameGroupUp = dragIndex != null &&
        docs != null &&
        dragIndex > 0 &&
        (def.name != 'priests' || priestStatus(docs[dragIndex - 1].data) == priestStatus(d.data));
    final sameGroupDown = dragIndex != null &&
        docs != null &&
        dragIndex < docs.length - 1 &&
        (def.name != 'priests' || priestStatus(docs[dragIndex + 1].data) == priestStatus(d.data));
    // Single-tap alternative to dragging (WCAG 2.5.7).
    final ownerLocked = _isOwnerLockedDonationPage(def, d);
    final reorderSelfLocked = _isNonOwnerDonationsSlugPage(def, d);
    final reorderUpLocked = reorderSelfLocked ||
        (sameGroupUp && _isNonOwnerDonationsSlugPage(def, docs[dragIndex - 1]));
    final reorderDownLocked = reorderSelfLocked ||
        (sameGroupDown && _isNonOwnerDonationsSlugPage(def, docs[dragIndex + 1]));
    final moves = <Widget>[
      if (dragIndex != null && docs != null) ...[
        IconButton(
          key: ValueKey('moveUp-${d.id}'),
          tooltip: context.tr('moveUp'),
          icon: const Icon(Icons.arrow_upward),
          onPressed: (!sameGroupUp || reorderUpLocked) ? null : () => _reorder(context, docs, dragIndex, dragIndex - 1),
        ),
        IconButton(
          key: ValueKey('moveDown-${d.id}'),
          tooltip: context.tr('moveDown'),
          icon: const Icon(Icons.arrow_downward),
          onPressed: (!sameGroupDown || reorderDownLocked) ? null : () => _reorder(context, docs, dragIndex, dragIndex + 1),
        ),
      ],
    ];
    // The item's own detail page when it has one (else the toolbar's
    // "open on site" shows the collection page).
    final openItem = itemPath == null ? null : _openOnSiteButton(context, d, itemPath);
    final selected = !ownerLocked && _selection.isSelected(d.id);
    return Card(
      key: ValueKey(d.id),
      margin: inGrid ? EdgeInsets.zero : const EdgeInsets.only(bottom: 8),
      color: muted ? context.pal.surfaceAlt.withValues(alpha: 0.7) : context.pal.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _splitActionRow(
          leading: _selection.active
              ? BulkRowCheckbox(
                  key: ValueKey('select-${d.id}'),
                  value: selected,
                  semanticLabel: context.tr('selectItemLabel', {'n': _title(d)}),
                  onChanged: _selection.busy || ownerLocked ? null : (_) => _selection.toggle(d.id),
                )
              : (dragIndex != null && !reorderSelfLocked
                  ? ReorderableDragStartListener(index: dragIndex, child: const Icon(Icons.drag_indicator))
                  : null),
          title: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(_title(d),
                  style: TextStyle(
                      fontWeight: FontWeight.w700, color: muted ? context.pal.muted : context.pal.ink)),
              if (def.hasVisible || vis.isParentBlocked || !vis.isLive)
                _Tag(context.tr(badge.labelKey), badge.color),
              if (isDepartedPriest)
                _Tag(context.tr('opt_departed'), context.pal.muted),
              if (showStoppedExtra)
                _Tag(context.tr('stoppedTag'), context.pal.alert),
              if (draftUpcoming)
                _Tag(context.tr('draftUpcomingTag'), context.pal.goldText),
              if (showScheduledExtra)
                _Tag(context.tr('scheduledTag'), context.pal.goldText),
              if (showExpiredExtra)
                _Tag(context.tr('expiredTag'), context.pal.muted),
              if (unconfirmed)
                _Tag(context.tr('sampleTag'), context.pal.goldText),
              if (def.name == 'seasons' && _features.seasonPreset?.seasonId == d.id)
                _seasonPresetTag(context),
            ],
          ),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Own line: the title row keeps its width on phones.
            if (details)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 2),
                child: _Tag(context.tr('detailPageBadge'), context.pal.primary, margin: EdgeInsetsDirectional.zero),
              ),
            if (sub.isNotEmpty) Text(sub),
            AdminFreshnessStamp(
              key: ValueKey('stamp-${d.id}'),
              updatedAt: updated,
              updatedBy: d.updatedBy,
              nowCairo: _now(),
              showStaleBadge: !_isGridCollection,
            ),
            // Phones: the move buttons get their own row so the title keeps its width.
            if (!_selection.active && narrow && moves.isNotEmpty) Wrap(children: moves),
          ]),
          onTap: _selection.active
              ? () {
                  if (!ownerLocked) _selection.toggle(d.id);
                }
              : () => _openEditor(context, d),
          onLongPress: _selection.active || ownerLocked ? null : () => _selection.enter(initialId: d.id),
          trailing: _selection.active
              ? null
              : ((!narrow && moves.isNotEmpty) || def.hasVisible
                  ? Row(mainAxisSize: MainAxisSize.min, children: [
                      if (!narrow) ...moves,
                      if (def.hasVisible)
                        _visibilityButton(
                          context,
                          d,
                          key: ValueKey('visibility-${d.id}'),
                          parentCategoryVisible: parentCategoryVisible,
                        ),
                    ])
                  : null),
        ),
        if (!_selection.active) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: openItem != null ? WrapAlignment.spaceBetween : WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  ?openItem,
                  if (adminSectionShareUrl(
                        vis.effectiveFeatures,
                        AdminShareItem(
                          collection: def.name,
                          docId: d.id,
                          data: d.data,
                          now: _now(),
                          parentCategoryVisible: parentCategoryVisible,
                        ),
                      ) !=
                      null)
                    CopyWhatsAppButton(
                      key: ValueKey('copy-wa-${d.id}'),
                      onPressed: _isShareDisabled(def.name, d.id)
                          ? null
                          : () => def.name == 'seasons'
                              ? _shareSeasonWhatsApp(context, d, hidden: hidden)
                              : _shareDocWhatsApp(
                                  context,
                                  d,
                                  hidden: hidden,
                                  parentCategoryVisible: parentCategoryVisible,
                                ),
                    ),
                  if (duplicatableCollections.contains(def.name))
                    TextButton.icon(
                      key: ValueKey('duplicate-${d.id}'),
                      onPressed: () => _duplicateDoc(context, d, targetDef: def),
                      icon: const Icon(Icons.copy_outlined, size: 18),
                      label: Text(context.tr('duplicate')),
                    ),
                  _namedDeleteButton(
                    context,
                    key: ValueKey('delete-${d.id}'),
                    tooltip: ownerLocked ? context.tr('donationPageOwnerOnlyTooltip') : null,
                    onPressed: ownerLocked || _isDeleteDisabled(def.name, d.id) ? null : () => _confirmDelete(d),
                  ),
                ],
              ),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _selectionBar(BuildContext context, List<AdminDoc> selectableDocs) {
    final eligibleDocs = <AdminDoc>[];
    for (final d in selectableDocs) {
      if (_isOwnerLockedDonationPage(def, d)) {
        _selection.selectedIds.remove(d.id);
      } else {
        eligibleDocs.add(d);
      }
    }
    final activeIds = _selection.activeSelectedIds(eligibleDocs.map((d) => d.id));
    final selectedDocs = [
      for (final d in eligibleDocs)
        if (activeIds.contains(d.id)) d,
    ];
    final disabled = selectedDocs.isEmpty || _selection.busy || _actionGuard.isAnyBusy;
    final btnStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return BulkSelectionBar(
      selectedCount: selectedDocs.length,
      totalCount: eligibleDocs.length,
      busy: _selection.busy,
      selectAllFocusNode: _selection.selectAllFocusNode,
      onToggleSelectAll: () => _selection.toggleAll(eligibleDocs.map((d) => d.id)),
      onCancel: _selection.exit,
      actions: [
        if (def.hasVisible) ...[
          OutlinedButton.icon(
            key: const Key('bulk-show'),
            style: btnStyle,
            onPressed: disabled ? null : () => _bulkSetVisible(context, selectedDocs, true),
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: Text(context.tr('bulkShow')),
          ),
          OutlinedButton.icon(
            key: const Key('bulk-hide'),
            style: btnStyle,
            onPressed: disabled ? null : () => _bulkSetVisible(context, selectedDocs, false),
            icon: const Icon(Icons.visibility_off_outlined, size: 18),
            label: Text(context.tr('bulkHide')),
          ),
        ],
        if (def.hasSample)
          OutlinedButton.icon(
            key: const Key('bulk-confirm'),
            style: btnStyle,
            onPressed: disabled ? null : () => _bulkConfirmSample(context, selectedDocs),
            icon: const Icon(Icons.verified_outlined, size: 18),
            label: Text(context.tr('bulkConfirm')),
          ),
        OutlinedButton.icon(
          key: const Key('bulk-delete'),
          style: OutlinedButton.styleFrom(
            foregroundColor: context.pal.alert,
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          onPressed: disabled ? null : () => _bulkDelete(selectedDocs),
          icon: const Icon(Icons.delete_outline, size: 18),
          label: Text(context.tr('delete')),
        ),
      ],
    );
  }

  Future<void> _bulkSetVisible(BuildContext context, List<AdminDoc> targets, bool visible) async {
    if (targets.isEmpty || _selection.busy) return;
    final repo = widget.repo;
    final epoch = _screenEpoch;
    final messenger = _messenger;
    final msg = context.tr(visible ? 'bulkShown' : 'bulkHidden', {'n': '${targets.length}'});
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    final keys = [for (final d in targets) _visKey(def.name, d.id)];
    setState(() {
      _selection.busy = true;
      for (final k in keys) {
        _optimisticVisible[k] = visible;
        _settledAtStreamSeq.remove(k);
      }
    });
    try {
      await batchWriteChunked(
        repo,
        updates: {
          for (final d in targets) (def.name, d.id): {'visible': visible},
        },
        existingOnly: true,
      );
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      setState(() {
        final curSeq = _streamSeqByCollection[def.name] ?? 0;
        for (final k in keys) {
          if (_latestStreamVisible[k] == visible) {
            _optimisticVisible.remove(k);
            _settledAtStreamSeq.remove(k);
          } else {
            _settledAtStreamSeq[k] = curSeq;
          }
        }
        _selection.reset();
      });
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
        deferWhileUndo: true,
      );
    } catch (e) {
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      setState(() {
        for (final k in keys) {
          _optimisticVisible.remove(k);
          _settledAtStreamSeq.remove(k);
        }
        _selection.busy = false;
      });
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
        deferWhileUndo: true,
      );
    }
  }

  Future<void> _bulkConfirmSample(BuildContext context, List<AdminDoc> targets) async {
    if (targets.isEmpty || _selection.busy) return;
    final repo = widget.repo;
    final epoch = _screenEpoch;
    final messenger = _messenger;
    final msg = context.tr('bulkConfirmed', {'n': '${targets.length}'});
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() => _selection.busy = true);
    try {
      await batchWriteChunked(
        repo,
        updates: {
          for (final d in targets) (def.name, d.id): {'sample': false},
        },
        existingOnly: true,
      );
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      setState(_selection.reset);
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
        deferWhileUndo: true,
      );
    } catch (e) {
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      setState(() => _selection.busy = false);
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
        deferWhileUndo: true,
      );
    }
  }

  Future<void> _bulkDelete(List<AdminDoc> targets) {
    if (targets.isEmpty || _selection.busy) return Future.value();
    if (def.name == 'categories') {
      return _bulkDeleteCategories(targets);
    }
    if (def.name == 'seasons') {
      return _bulkDeleteSeasons(targets);
    }
    return _actionGuard.runExclusive(() async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      setState(() => _selection.busy = true);
      try {
        final ok = await confirmNamedAction(
          context,
          summary: context.tr('deleteSelectedConfirm', {'n': '${targets.length}'}),
          actionLabel: context.tr('delete'),
          destructive: true,
        );
        if (!ok || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        final items = [for (final d in targets) (doc: d, title: _title(d))];
        final messenger = _messenger;
        final failedMsg = context.tr('deleteFailed', {'e': '{e}'});
        final undoLabel = context.tr('undo');
        final undoAllLabel = context.tr('undoAll');
        await _undo.deleteBatch(
          repo: repo,
          collection: def.name,
          items: items,
          messenger: messenger,
          failedMsg: failedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        setState(_selection.reset);
      } finally {
        if (mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
          setState(() => _selection.busy = false);
        }
      }
    });
  }

  Future<void> _softDeleteCategories(
    List<AdminDoc> targets, {
    required List<AdminDoc> entries,
    required List<AdminDoc> pages,
  }) async {
    final entryData = [
      for (final e in entries)
        if (!isSoftDeleted(e.data)) (id: e.id, data: e.data),
    ];
    final pageData = [
      for (final p in pages)
        if (!isSoftDeleted(p.data)) (id: p.id, data: p.data),
    ];
    final extraUpdates = <(String, String), Map<String, dynamic>>{};
    final rollbackById = <String, Map<(String, String), Map<String, dynamic>>>{};
    final prevInMemory = <String, ({Set<String> hiddenEntryIds, Set<String> unlinkedPageIds, int? deletedAtMs})?>{};
    final prevPendingByCat = <String, ({Set<String> hiddenEntryIds, Set<String> unlinkedPageIds})?>{};
    final manifestsToSave = <String,
        ({
          Iterable<String> hiddenEntryIds,
          Iterable<String> unlinkedPageIds,
          DateTime? deletedAt,
          bool pendingRecovery,
        })>{};
    for (final c in targets) {
      prevInMemory[c.id] = _inMemoryTrashManifests[c.id];
      prevPendingByCat[c.id] = _pendingRecoveryByCategory[c.id];
      final hiddenEntries = entryIdsToHide(c.id, entryData);
      final unlinkedPages = pageIdsToUnlink(c.id, pageData);
      final wasVisible = c.data['visible'] != false;
      final prevPending = _pendingRecoveryByCategory.remove(c.id) ??
          (() {
            final cached = _trashManifestStore.readCached(c.id);
            return cached.pendingRecovery
                ? (
                    hiddenEntryIds: cached.hiddenEntryIds ?? const <String>{},
                    unlinkedPageIds: cached.unlinkedPageIds ?? const <String>{},
                  )
                : null;
          })();
      final manifestHiddenEntries = prevPending == null
          ? hiddenEntries
          : <String>{...prevPending.hiddenEntryIds, ...hiddenEntries}.toList();
      final manifestUnlinkedPages = prevPending == null
          ? unlinkedPages
          : <String>{...prevPending.unlinkedPageIds, ...unlinkedPages}.toList();
      _inMemoryTrashManifests[c.id] = (
        hiddenEntryIds: manifestHiddenEntries.toSet(),
        unlinkedPageIds: manifestUnlinkedPages.toSet(),
        deletedAtMs: null,
      );
      manifestsToSave[c.id] = (
        hiddenEntryIds: manifestHiddenEntries,
        unlinkedPageIds: manifestUnlinkedPages,
        deletedAt: null,
        pendingRecovery: false,
      );
      for (final id in hiddenEntries) {
        extraUpdates[('entries', id)] = {'visible': false};
      }
      for (final id in unlinkedPages) {
        extraUpdates[('pages', id)] = {'placement': PagePlacements.link, 'categoryId': ''};
      }
      rollbackById[c.id] = {
        (def.name, c.id): {'deletedAt': null, 'visible': wasVisible},
        for (final id in hiddenEntries) ('entries', id): {'visible': true},
        for (final id in unlinkedPages) ('pages', id): {'placement': PagePlacements.section, 'categoryId': c.id},
      };
    }
    await _undo.deleteBatch(
      repo: widget.repo,
      collection: def.name,
      items: [for (final c in targets) (doc: c, title: _title(c))],
      messenger: _messenger,
      failedMsg: context.tr('deleteFailed', {'e': '{e}'}),
      undoLabel: context.tr('undo'),
      undoAllLabel: context.tr('undoAll'),
      extraUpdates: extraUpdates,
      rollbackById: rollbackById,
      docPatch: (_, now) => {'deletedAt': now, 'visible': false},
      onBatchCommitted: manifestsToSave.isEmpty
          ? null
          : () {
              final committed = <String,
                  ({
                    Iterable<String> hiddenEntryIds,
                    Iterable<String> unlinkedPageIds,
                    DateTime? deletedAt,
                    bool pendingRecovery,
                  })>{
                for (final e in manifestsToSave.entries)
                  e.key: (
                    hiddenEntryIds: e.value.hiddenEntryIds,
                    unlinkedPageIds: e.value.unlinkedPageIds,
                    deletedAt: _inMemoryTrashManifests[e.key]?.deletedAtMs == null
                        ? e.value.deletedAt
                        : DateTime.fromMillisecondsSinceEpoch(
                            _inMemoryTrashManifests[e.key]!.deletedAtMs!,
                            isUtc: true,
                          ),
                    pendingRecovery: e.value.pendingRecovery,
                  ),
              };
              unawaited(_trashManifestStore.saveAll(committed));
            },
      onBatchRollback: () {
        for (final e in prevInMemory.entries) {
          if (e.value == null) {
            _inMemoryTrashManifests.remove(e.key);
          } else {
            _inMemoryTrashManifests[e.key] = e.value!;
          }
        }
        for (final e in prevPendingByCat.entries) {
          if (e.value == null) {
            _pendingRecoveryByCategory.remove(e.key);
          } else {
            _pendingRecoveryByCategory[e.key] = e.value!;
          }
        }
      },
    );
  }

  Future<void> _bulkDeleteCategories(List<AdminDoc> targets) => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        final epoch = _screenEpoch;
        final messenger = _messenger;
        final failedMsg = context.tr('deleteFailed', {'e': '{e}'});
        final actionLabel = context.tr('delete');
        final isAr = context.isAr;
        setState(() => _selection.busy = true);
        try {
          late final List<AdminDoc> entries;
          late final List<AdminDoc> pages;
          try {
            final results = await Future.wait([
              repo.getActiveOnce('entries').timeout(const Duration(seconds: 15)),
              repo.getActiveOnce('pages').timeout(const Duration(seconds: 15)),
            ]);
            entries = results[0];
            pages = results[1];
          } catch (e) {
            if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
            _undo.showSnack(messenger, SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
            return;
          }
          if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          final catIds = {for (final c in targets) c.id};
          final inCats = entries.where((e) => !isSoftDeleted(e.data) && catIds.contains(e.data['categoryId'])).length;
          final linkedPages = [
            for (final p in pages)
              if (!isSoftDeleted(p.data) &&
                  p.data['placement'] == PagePlacements.section &&
                  catIds.contains(p.data['categoryId']))
                p,
          ];
          final summary = [
            context.tr('deleteSelectedCatsConfirm', {'n': '${targets.length}', 'c': '$inCats'}),
            if (linkedPages.isNotEmpty) context.tr('catDeletePagesWarn', {'p': '${linkedPages.length}'}),
          ].join('\n\n');
          final ok = await confirmNamedAction(
            context,
            summary: summary,
            actionLabel: actionLabel,
            destructive: true,
          );
          if (!ok || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          await _softDeleteCategories(targets, entries: entries, pages: pages);
          if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          setState(_selection.reset);
        } finally {
          if (mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
            setState(() => _selection.busy = false);
          }
        }
      });

  Future<void> _setVisible(
    BuildContext context,
    AdminDoc d,
    bool visible, {
    CollectionDef? targetDef,
    bool? parentCategoryVisible,
  }) async {
    final activeDef = targetDef ?? def;
    final k = _visKey(activeDef.name, d.id);
    if (_togglingVisibility.contains(k)) return;
    final repo = widget.repo;
    final epoch = _screenEpoch;
    final messenger = _messenger;
    final msgKey = visible
        ? adminToggleVisibleSnackKey(
            evaluateAdminVisibility(
              AdminVisibilityInput(
                collection: activeDef.name,
                data: d.data,
                features: _features,
                now: _now(),
                itemVisibleOverride: true,
                parentCategoryVisible: parentCategoryVisible,
              ),
            ).state,
          )
        : 'nowHidden';
    final msg = context.tr(msgKey);
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() {
      _togglingVisibility.add(k);
      _optimisticVisible[k] = visible;
      _settledAtStreamSeq.remove(k);
    });
    try {
      await repo.updateFresh(
        activeDef.name,
        d.id,
        {'visible': visible},
        expectedUpdatedAt: d.updatedAt,
      );
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) {
        return;
      }
      setState(() {
        _togglingVisibility.remove(k);
        if (_latestStreamVisible[k] == visible) {
          _optimisticVisible.remove(k);
          _settledAtStreamSeq.remove(k);
        } else {
          // Stamp current snapshot sequence for this collection so unrelated
          // streams (e.g. entries vs pages) cannot release its override early.
          _settledAtStreamSeq[k] = _streamSeqByCollection[activeDef.name] ?? 0;
        }
      });
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
        deferWhileUndo: true,
      );
    } catch (e) {
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) {
        return;
      }
      setState(() {
        _togglingVisibility.remove(k);
        _optimisticVisible.remove(k);
        _settledAtStreamSeq.remove(k);
      });
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
        deferWhileUndo: true,
      );
    }
  }

  Future<void> _reorder(
    BuildContext context,
    List<AdminDoc> docs,
    int from,
    int to, {
    CollectionDef? targetDef,
  }) async {
    final activeDef = targetDef ?? def;
    if (_reorderingCollections.contains(activeDef.name)) return;
    if (from < 0 || from >= docs.length || to < 0 || to >= docs.length || from == to) return;
    if (activeDef.name == 'priests' && priestStatus(docs[from].data) != priestStatus(docs[to].data)) {
      return;
    }
    final list = [...docs];
    final moved = list.removeAt(from);
    list.insert(to, moved);
    final movedStatus = activeDef.name == 'priests' ? priestStatus(moved.data) : null;
    // Serving and departed priests share the `priests` collection: keep
    // each status group in its own order range (0+ vs 1000+) and never mix.
    final ids = [
      for (final d in list)
        if (movedStatus == null || priestStatus(d.data) == movedStatus) d.id,
    ];
    final repo = widget.repo;
    final epoch = _screenEpoch;
    final messenger = _messenger;
    final ok = context.tr('orderSaved');
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() => _reorderingCollections.add(activeDef.name));
    try {
      await repo.reorder(activeDef.name, ids, base: reorderBase(activeDef, status: movedStatus));
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(ok), duration: const Duration(seconds: 2)),
        deferWhileUndo: true,
      );
    } catch (e) {
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      _undo.showSnack(
        messenger,
        SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
        deferWhileUndo: true,
      );
    } finally {
      if (mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
        setState(() => _reorderingCollections.remove(activeDef.name));
      }
    }
  }

  Future<void> _confirmDelete(AdminDoc d, {CollectionDef? targetDef}) {
    final activeDef = targetDef ?? widget.def;
    if (targetDef == null && activeDef.name == 'categories') {
      return _deleteCategory(d);
    }
    if (targetDef == null && activeDef.name == 'seasons') {
      return _deleteSeason(d);
    }
    final lockKey = _visKey(activeDef.name, d.id);
    return _actionGuard.runForKey(lockKey, () async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      final title = _title(d, activeDef);
      final ok = await _actionGuard.runDialog(() => confirmNamedAction(
            context,
            title: title,
            summary: context.tr('deleteItemConfirm', {'n': title}),
            actionLabel: context.tr('delete'),
            destructive: true,
          ));
      if (ok == true && mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
        await _deleteItem(d, targetDef: activeDef);
      }
    });
  }

  Future<void> _deleteItem(AdminDoc d, {CollectionDef? targetDef}) {
    final activeDef = targetDef ?? def;
    return _undo.delete(
      repo: widget.repo,
      collection: activeDef.name,
      doc: d,
      title: _title(d, activeDef),
      messenger: _messenger,
      failedMsg: context.tr('deleteFailed', {'e': '{e}'}),
      undoLabel: context.tr('undo'),
      undoAllLabel: context.tr('undoAll'),
    );
  }

  Future<void> _softDeleteSeasons(List<AdminDoc> targets) {
    final repo = widget.repo;
    SeasonPresetDeletePatch? appliedPatch;
    return _undo.deleteBatch(
      repo: repo,
      collection: 'seasons',
      items: [for (final d in targets) (doc: d, title: _title(d))],
      messenger: _messenger,
      failedMsg: context.tr('deleteFailed', {'e': '{e}'}),
      undoLabel: context.tr('undo'),
      undoAllLabel: context.tr('undoAll'),
      customCommit: (batchIds, deleteNow) async {
        appliedPatch = await commitSeasonSoftDeleteAtomic(repo, batchIds, deleteNow);
      },
      customUndo: (id) async {
        final patch = appliedPatch;
        if (patch != null && patch.ownerSeasonId == id) {
          await undoSeasonPresetDeleteAtomic(repo, id, patch);
        } else {
          await repo.update('seasons', id, {'deletedAt': null});
        }
      },
    );
  }

  Future<void> _deleteSeason(AdminDoc d) {
    final lockKey = _visKey('seasons', d.id);
    return _actionGuard.runForKey(lockKey, () async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      final title = _title(d);
      final ownsPreset = _features.seasonPreset?.seasonId == d.id;
      final summary = ownsPreset
          ? context.tr('seasonDeletePresetConfirm', {'n': title})
          : context.tr('deleteItemConfirm', {'n': title});
      final ok = await _actionGuard.runDialog(() => confirmNamedAction(
            context,
            title: title,
            summary: summary,
            actionLabel: context.tr('delete'),
            destructive: true,
          ));
      if (ok == true && mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
        await _softDeleteSeasons([d]);
      }
    });
  }

  Future<void> _bulkDeleteSeasons(List<AdminDoc> targets) => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        final epoch = _screenEpoch;
        setState(() => _selection.busy = true);
        try {
          final targetIds = {for (final d in targets) d.id};
          final ownsPreset = _features.seasonPreset != null && targetIds.contains(_features.seasonPreset!.seasonId);
          final summary = [
            context.tr('deleteSelectedConfirm', {'n': '${targets.length}'}),
            if (ownsPreset) context.tr('seasonBulkDeletePresetWarn'),
          ].join('\n\n');
          final ok = await confirmNamedAction(
            context,
            summary: summary,
            actionLabel: context.tr('delete'),
            destructive: true,
          );
          if (!ok || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          await _softDeleteSeasons(targets);
          if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          setState(_selection.reset);
        } finally {
          if (mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
            setState(() => _selection.busy = false);
          }
        }
      });

  Future<void> _clearOrphanedPreset(String seasonId) => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        final epoch = _screenEpoch;
        final messenger = _messenger;
        final isAr = context.isAr;
        final clearedMsg = context.tr('seasonOrphanCleared');
        final failedTpl = context.tr('saveFailed', {'e': '{e}'});
        setState(() => _clearingOrphanPreset = true);
        try {
          final cleared = await clearOrphanedSeasonPreset(repo, seasonId);
          if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          if (cleared) {
            _undo.showSnack(
              messenger,
              SnackBar(content: Text(clearedMsg), duration: const Duration(seconds: 3)),
              deferWhileUndo: true,
            );
          }
        } catch (e) {
          if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
            deferWhileUndo: true,
          );
        } finally {
          if (mounted) {
            setState(() => _clearingOrphanPreset = false);
          }
        }
      });

  /// Deleting a custom category hides its items (visible: false), detaches
  /// section-placed pages back to `'link'`, and deletes the category in one
  /// atomic WriteBatch (ADR-027); items and pages are never deleted.
  Future<void> _deleteCategory(AdminDoc d) {
    final lockKey = _visKey(def.name, d.id);
    return _actionGuard.runForKey(lockKey, () async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      final messenger = _messenger;
      final failedMsg = context.tr('deleteFailed', {'e': '{e}'});
      final isAr = context.isAr;
      late final List<AdminDoc> entries;
      late final List<AdminDoc> pages;
      try {
        final results = await Future.wait([
          repo.getActiveOnce('entries').timeout(const Duration(seconds: 15)),
          repo.getActiveOnce('pages').timeout(const Duration(seconds: 15)),
        ]);
        entries = results[0];
        pages = results[1];
      } catch (e) {
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        _undo.showSnack(messenger, SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
        return;
      }
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      final inCat = entries.where((e) => !isSoftDeleted(e.data) && e.data['categoryId'] == d.id).length;
      final linkedPages = [
        for (final p in pages)
          if (!isSoftDeleted(p.data) && p.data['placement'] == PagePlacements.section && p.data['categoryId'] == d.id) p,
      ];
      final pagesDef = collectionById('pages') ?? def;
      final ok = await _actionGuard.runDialog(() => showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              key: const Key('deleteCategoryDialog'),
              title: Text(_title(d)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('catDeleteConfirm', {'n': _title(d), 'c': '$inCat'})),
                    if (linkedPages.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(context.tr('catDeletePagesWarn', {'p': '${linkedPages.length}'})),
                      const SizedBox(height: 6),
                      for (final p in linkedPages)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 8, bottom: 2),
                          child: Text('• ${_title(p, pagesDef)}', key: ValueKey('deleteCatPage-${p.id}')),
                        ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('cancel'))),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: context.pal.alert,
                    foregroundColor: context.pal.onAlert,
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(context.tr('delete')),
                ),
              ],
            ),
          ));
      if (ok != true || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
      await _softDeleteCategories([d], entries: entries, pages: pages);
    });
  }

  /// Categories and custom pages for the editor's run-time choices and link
  /// picker (best effort: an unreadable list just offers fewer choices).
  Future<List<AdminDoc>> _read(String collection, {void Function()? onError}) async {
    try {
      return await widget.repo.getActiveOnce(collection).timeout(const Duration(seconds: 10));
    } catch (_) {
      onError?.call();
      return const [];
    }
  }

  Future<void> _openNewPageChooser(BuildContext context) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('addPageDialog'),
        title: Text(context.tr('addPageTitle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                key: const Key('addPage-blank'),
                leading: Icon(Icons.article_outlined, color: context.pal.primary),
                title: Text(context.tr('blankPageOption'), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(context.tr('blankPageHint')),
                onTap: () => Navigator.pop(ctx, 'blank'),
              ),
            ),
            if (widget.isOwner)
              Card(
                child: ListTile(
                  key: const Key('addPage-donation'),
                  leading: Icon(Icons.volunteer_activism_outlined, color: context.pal.primary),
                  title: Text(context.tr('donationPageOption'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(context.tr('donationPageHint')),
                  onTap: () => Navigator.pop(ctx, 'donation'),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.tr('cancel'))),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    await _openEditor(
      context,
      null,
      extraDefaults: choice == 'donation' ? donationPageTemplate() : const {},
    );
  }

  Future<void> _openNewDonationChooser(BuildContext context) async {
    if (_lastDocs.any(_isVisibleDoc)) return;
    final templates = donationCategoryTemplates();
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('addDonationDialog'),
        title: Text(context.tr('addDonationTitle')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  key: const Key('addDonation-blank'),
                  leading: Icon(Icons.card_giftcard_outlined, color: context.pal.primary),
                  title: Text(context.tr('blankDonationOption'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(context.tr('blankDonationHint')),
                  onTap: () => Navigator.pop(ctx, -1),
                ),
              ),
              for (var i = 0; i < templates.length; i++)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: Key('addDonation-tmpl-$i'),
                    leading: Icon(Icons.volunteer_activism_outlined, color: context.pal.primary),
                    title: Text(
                      context.pick(
                        '${templates[i]['titleAr'] ?? ''}',
                        '${templates[i]['titleEn'] ?? ''}',
                      ),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(context.tr('donationTemplateHint')),
                    onTap: () => Navigator.pop(ctx, i),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.tr('cancel'))),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    await _openEditor(
      context,
      null,
      extraDefaults: choice >= 0 && choice < templates.length ? templates[choice] : const {},
    );
  }

  Future<void> _duplicateDoc(
    BuildContext _,
    AdminDoc source, {
    required CollectionDef targetDef,
  }) async {
    if (_openingEditor) return;
    _openingEditor = true;
    try {
      final editorTitle = '${context.tr('duplicate')} — ${context.pick(targetDef.labelAr, targetDef.labelEn)}';
      await _openEditorBody(
        null,
        targetDef: targetDef,
        titleOverride: editorTitle,
        duplicateSource: source,
      );
    } finally {
      _openingEditor = false;
    }
  }

  Future<void> _openEditor(
    BuildContext _,
    AdminDoc? d, {
    CollectionDef? targetDef,
    Map<String, Object?> extraDefaults = const {},
    String? titleOverride,
    String? initialNotice,
  }) async {
    if (_openingEditor) return;
    _openingEditor = true;
    try {
      await _openEditorBody(
        d,
        targetDef: targetDef,
        extraDefaults: extraDefaults,
        titleOverride: titleOverride,
        initialNotice: initialNotice,
      );
    } finally {
      _openingEditor = false;
    }
  }

  Future<void> _openEditorBody(
    AdminDoc? d, {
    CollectionDef? targetDef,
    Map<String, Object?> extraDefaults = const {},
    String? titleOverride,
    String? initialNotice,
    AdminDoc? duplicateSource,
  }) async {
    final editDef = targetDef ?? def;
    bool usesLinks(List<FieldDef> fs) => fs.any((f) => f.linkPicker || usesLinks(f.subFields));
    final needsCats = editDef.fields.any((f) => f.dynamicOptions == 'categories');
    final needsProgram = editDef.fields.any((f) => f.dynamicOptions == 'venues' || f.dynamicOptions == 'audiences');
    final needsLinks = usesLinks(editDef.fields);
    final cappedActive = _lastDocs.length >= _activeLimit;
    var catsOk = needsCats || needsLinks || (editDef.name == 'categories' && cappedActive);
    final cats = catsOk ? await _read('categories', onError: () => catsOk = false) : const <AdminDoc>[];
    final cachedPages = (def.name == 'categories' && _lastPages != null && _lastPages!.length < _activeLimit)
        ? _lastPages
        : null;
    final needsPages = needsLinks || editDef.name == 'pages';
    var pagesOk = needsPages;
    final pages = needsPages
        ? (cachedPages ?? await _read('pages', onError: () => pagesOk = false))
        : const <AdminDoc>[];
    final reuseEntries = def.name == 'entries' && editDef.name == 'entries' && !cappedActive;
    final needsEntries = needsLinks || editDef.name == 'pages' || (editDef.name == 'entries' && !reuseEntries);
    var entriesOk = reuseEntries || needsEntries;
    final entries = reuseEntries
        ? _lastDocs
        : (needsEntries ? await _read('entries', onError: () => entriesOk = false) : const <AdminDoc>[]);
    final seasonDocs = editDef.name == 'liturgies' ? await _read('seasons') : const <AdminDoc>[];
    final liturgyDocs = editDef.name == 'seasons' ? await _read('liturgies') : const <AdminDoc>[];
    final List<AdminDoc> rawEditDocs = (editDef.name == def.name && !cappedActive)
        ? _lastDocs
        : switch (editDef.name) {
            'categories' => cats,
            'pages' => pages,
            'entries' => entries,
            _ => await _read(editDef.name),
          };
    // Venues / audiences (ADR-041): wait for the initial settings/features
    // snapshot if it hasn't arrived yet so custom options aren't replaced by defaults.
    if (needsProgram && !_featuresReady.isCompleted) {
      try {
        await _featuresReady.future.timeout(const Duration(seconds: 5));
      } catch (_) {}
      if (!mounted) return;
    }
    final programOpts = needsProgram ? _features.programOptions : ProgramOptions.defaults;
    final currentCatId = '${d?.data['categoryId'] ?? ''}';
    var catDocs = cats;
    if (needsCats &&
        currentCatId.isNotEmpty &&
        !BuiltInSections.isBuiltIn(currentCatId) &&
        !catDocs.any((c) => c.id == currentCatId)) {
      try {
        final missingCat = await widget.repo
            .watchDoc('categories/$currentCatId')
            .first
            .timeout(const Duration(seconds: 10));
        if (missingCat != null) catDocs = [...catDocs, missingCat];
      } catch (_) {}
    }
    if (!mounted) return;
    String name(AdminDoc x, String ar, String en) {
      final v = context.pick('${x.data[ar] ?? ''}', '${x.data[en] ?? ''}');
      return x.data['visible'] == false ? '$v ${context.tr('hiddenTag')}' : v;
    }

    final catDef = collectionById('categories') ?? editDef;
    final catChoices = [
      if (editDef.name == 'pages')
        for (final b in BuiltInSections.all)
          (b.id, context.pick(b.nameAr, b.nameEn)),
      for (final c in sortAdminDocs(catDef, catDocs))
        if (!isSoftDeleted(c.data) || c.id == currentCatId)
          (c.id, name(c, 'nameAr', 'nameEn')),
    ];
    final nowUtc = _now().toUtc();
    final activeCategories = needsLinks
        ? [
            for (final c in cats)
              if (!isSoftDeleted(c.data)) CustomCategory.fromMap(c.id, c.data),
          ]
        : const <CustomCategory>[];
    final activeEntries = needsLinks
        ? [
            for (final e in entries)
              if (!isSoftDeleted(e.data)) CategoryEntry.fromMap(e.id, e.data),
          ]
        : const <CategoryEntry>[];
    final activePages = needsLinks
        ? [
            for (final p in pages)
              if (!isSoftDeleted(p.data)) CustomPage.fromMap(p.id, p.data),
          ]
        : const <CustomPage>[];
    final effectiveFeatures = _effectiveFeatures;
    final previewContent = needsLinks
        ? CustomContentIndex.build(
            categories: catsOk ? activeCategories : null,
            entries: activeEntries,
            pages: activePages,
            features: effectiveFeatures,
            now: nowUtc,
          )
        : null;
    final previewPageSlugs = pagesOk ? previewContent?.publicPageSlugs : null;
    final previewCategorySlugs = (catsOk && entriesOk && pagesOk) ? previewContent?.publicCategorySlugs : null;
    final computedTargets = needsLinks
        ? linkTargets(
            customPages: activePages,
            customCategories: catsOk ? activeCategories : null,
            features: effectiveFeatures,
            now: nowUtc,
            publicCategorySlugs: previewCategorySlugs,
          )
        : const <LinkTarget>[];
    final targets = [
      for (final t in computedTargets) (t.path, context.pick(t.labelAr, t.labelEn)),
    ];
    final linkTargetStatuses = <String, LinkTargetStatus>{
      for (final t in computedTargets) t.path: t.status,
    };
    final taken = (editDef.name == 'pages' || editDef.name == 'categories')
        ? collectTakenSlugs(
            rawEditDocs,
            excludeId: d?.id,
            isPendingDelete: _undo.isPending,
          )
        : const <String>{};
    var resolvedExtra = extraDefaults;
    var resolvedNotice = initialNotice;
    if (duplicateSource != null) {
      final dup = buildDuplicateDocDefaults(
        editDef.name,
        duplicateSource.data,
        takenSlugs: taken,
        stripDonationBlocks: !widget.isOwner,
      );
      resolvedExtra = {...extraDefaults, ...dup.defaults};
      final notices = <String>[
        if (dup.droppedOwnedImage) context.tr('duplicateDroppedImage'),
        if (dup.droppedDonationBlocks) context.tr('duplicateDroppedDonationBlocks'),
      ];
      if (notices.isNotEmpty) resolvedNotice = notices.join('\n');
      if (dup.droppedDonationBlocks) {
        _messenger?.showSnackBar(
          SnackBar(content: Text(context.tr('duplicateDroppedDonationBlocks'))),
        );
      }
    }
    final seasons = [
      for (final s in seasonDocs)
        if (!isSoftDeleted(s.data)) Season.fromMap(s.id, s.data),
    ];
    final linkedServices = [
      for (final l in liturgyDocs)
        if (!isSoftDeleted(l.data)) l,
    ];
    List<(String, String)> optChoices(List<ProgramOption> l) => [for (final o in l) (o.key, context.pick(o.labelAr, o.labelEn))];
    final hiddenCategoryIds = {
      for (final c in catDocs)
        if (c.data['visible'] == false || isSoftDeleted(c.data)) c.id,
    };
    _pushEditor(
      context,
      d,
      editDef: editDef,
      extraDefaults: resolvedExtra,
      dynamicChoices: {
        'categories': catChoices,
        // The item's own key stays selectable even if the admin list no
        // longer holds it (a default key, Sentry review).
        'venues': optChoices(ProgramOptions.withUsed(
            programOpts.venues, ['${d?.data['venue'] ?? ''}'], programOpts.venue)),
        'audiences': optChoices(ProgramOptions.withUsed(
            programOpts.audiences, ['${d?.data['audience'] ?? ''}'], programOpts.audience)),
      },
      linkTargets: needsLinks ? targets : const [],
      linkTargetStatuses: needsLinks ? linkTargetStatuses : const {},
      takenSlugs: taken,
      existingDocs: [
        for (final x in rawEditDocs)
          if (_isVisibleDoc(x)) x,
      ],
      seasons: seasons,
      linkedServices: linkedServices,
      titleOverride: titleOverride,
      initialNotice: resolvedNotice,
      previewPageSlugs: previewPageSlugs,
      previewCategorySlugs: previewCategorySlugs,
      categoryHasContentById:
          editDef.name == 'categories' && def.name == 'categories' ? _lastCategoryHasContent : null,
      hiddenCategoryIds: hiddenCategoryIds,
    );
  }

  void _pushEditor(
    BuildContext context,
    AdminDoc? d, {
    required CollectionDef editDef,
    Map<String, Object?> extraDefaults = const {},
    Map<String, List<(String, String)>> dynamicChoices = const {},
    List<(String, String)> linkTargets = const [],
    Map<String, LinkTargetStatus> linkTargetStatuses = const {},
    Set<String> takenSlugs = const {},
    List<AdminDoc> existingDocs = const [],
    List<Season> seasons = const [],
    List<AdminDoc> linkedServices = const [],
    String? titleOverride,
    String? initialNotice,
    Set<String>? previewPageSlugs,
    Set<String>? previewCategorySlugs,
    Map<String, bool?>? categoryHasContentById,
    Set<String> hiddenCategoryIds = const {},
  }) {
    final label = context.pick(editDef.labelAr, editDef.labelEn);
    final editorTitle = titleOverride ?? '${context.tr(d == null ? 'add' : 'edit')} — $label';
    // The editor may save in several writes (gallery / extraFields go on
    // their own): the first one creates a new document, the rest merge into it.
    var id = d?.id;
    // Resolve everything that depends on this State (its context, widget and
    // fields) now, before pushing: the route's builder re-runs on every
    // rebuild of the route and may outlive this screen (e.g. the admin
    // section is switched while the editor is open). Reading `_messenger`
    // there after dispose hits `context` on an unmounted State and throws.
    final repo = widget.repo;
    final popMessenger = _messenger;
    final englishEnabled = _englishEnabled;
    Future<String> saveDoc(Map<String, dynamic> data) async {
      try {
        return id = await repo.save(editDef.name, id, data);
      } on FirestoreWriteTimeoutException catch (e) {
        // Preserve the pre-allocated document ID if a create write timed out
        // while still running in the background so a retry updates the same
        // document instead of creating a duplicate.
        if ((id == null || id!.isEmpty) && e.operationId != null && e.operationId!.isNotEmpty) {
          id = e.operationId;
        }
        rethrow;
      }
    }
    pushAdminRoute<void>(
      context,
      fullscreenDialog: true,
      builder: (_) => DocEditor(
        title: editorTitle,
        fields: editDef.fields,
        def: editDef,
        data: d?.data,
        docId: d?.id,
        newDefaults: {...editDef.newDefaults, ...extraDefaults},
        onSave: saveDoc,
        onSaveWithId: saveDoc,
        onSaveFresh: d == null
            ? null
            : (data, expectedUpdatedAt) =>
                repo.saveFresh(editDef.name, d.id, data, expectedUpdatedAt: expectedUpdatedAt),
        onSaveFreshBatch: d == null
            ? null
            : (chunks, expectedUpdatedAt, revision) => repo.saveFreshWithRevision(
                  '${editDef.name}/${d.id}',
                  chunks,
                  expectedUpdatedAt: expectedUpdatedAt,
                  revision: revision,
                ),
        watchDoc: d == null ? null : () => repo.watchDoc('${editDef.name}/${d.id}'),
        media: repo.media,
        dynamicChoices: dynamicChoices,
        linkTargets: linkTargets,
        linkTargetStatuses: linkTargetStatuses,
        takenSlugs: takenSlugs,
        existingDocs: existingDocs,
        seasons: seasons,
        linkedServices: linkedServices,
        englishEnabled: englishEnabled,
        initialNotice: initialNotice,
        popMessenger: popMessenger,
        repo: repo,
        docExists: d != null,
        isOwner: widget.isOwner,
        features: _features,
        now: widget.now,
        previewPageSlugs: previewPageSlugs,
        previewCategorySlugs: previewCategorySlugs,
        categoryHasContentById: categoryHasContentById,
        hiddenCategoryIds: hiddenCategoryIds,
      ),
    );
  }

  int _compareTrashedDocs(AdminDoc a, AdminDoc b) {
    final ta = parseDate(a.data['deletedAt']);
    final tb = parseDate(b.data['deletedAt']);
    if (ta != null && tb != null) {
      final c = tb.compareTo(ta);
      if (c != 0) return c;
    } else if (ta != null || tb != null) {
      return ta != null ? -1 : 1;
    }
    return a.id.compareTo(b.id);
  }

  List<AdminDoc> _sortTrashedDocs(Iterable<AdminDoc> docs) => docs.toList()..sort(_compareTrashedDocs);

  Widget _trashHintBanner(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: context.pal.surfaceAlt,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: context.pal.primary.withValues(alpha: 0.25)),
          ),
          child: Text(
            context.tr('trashHint'),
            style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.45),
          ),
        ),
      );

  Widget _trashedTile(
    BuildContext context,
    AdminDoc d, {
    CollectionDef? targetDef,
    bool showTypeTag = false,
  }) {
    final activeDef = targetDef ?? def;
    final nowUtc = _now().toUtc();
    final deletedAt = parseDate(d.data['deletedAt']);
    final daysLeft = trashDaysRemaining(d.data, nowUtc);
    final daysLabel = daysLeft > 0
        ? context.tr('trashDaysLeft', {'n': '$daysLeft'})
        : context.tr('trashDueSoon');
    final sub = _subtitle(context, d, activeDef);
    final ownerLocked = _isOwnerLockedDonationPage(activeDef, d);
    final lockKey = _visKey(activeDef.name, d.id);
    final restoring = _restoringTrashKeys.contains(lockKey);
    final deleteDisabled = ownerLocked || restoring || _isDeleteDisabled(activeDef.name, d.id);
    final restoreDisabled = ownerLocked || restoring || _actionGuard.isKeyBusy(lockKey) || _actionGuard.isDialogOpen;
    final deleteColor = deleteDisabled ? Theme.of(context).disabledColor : context.pal.alert;
    final ownerLockTip = ownerLocked ? context.tr('donationPageOwnerOnlyTooltip') : '';
    return Card(
      key: ValueKey('trash-${activeDef.name}-${d.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      color: context.pal.surfaceAlt.withValues(alpha: 0.75),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                Text(
                  _title(d, activeDef),
                  style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.ink),
                ),
                if (showTypeTag)
                  _Tag(
                    context.tr(trashTypeTagKey(activeDef.name)),
                    context.pal.primary,
                  ),
                _Tag(daysLabel, daysLeft <= 5 ? context.pal.alert : context.pal.goldText),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (deletedAt != null)
                  Text(
                    context.tr('trashDeletedOn', {'d': ltrIsolate(fmtDateTime(deletedAt))}),
                    style: TextStyle(fontSize: 12, color: context.pal.muted),
                  ),
                if (sub.isNotEmpty) Text(sub),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Tooltip(
                    message: ownerLockTip,
                    child: TextButton.icon(
                      key: ValueKey('restore-${activeDef.name}-${d.id}'),
                      onPressed: restoreDisabled ? null : () => _restoreFromTrash(d, targetDef: activeDef),
                      icon: const Icon(Icons.restore_from_trash_outlined, size: 18),
                      label: Text(context.tr('restore')),
                    ),
                  ),
                  Tooltip(
                    message: ownerLockTip,
                    child: TextButton.icon(
                      key: ValueKey('permDelete-${activeDef.name}-${d.id}'),
                      onPressed: deleteDisabled ? null : () => _permanentDelete(d, targetDef: activeDef),
                      icon: Icon(Icons.delete_forever_outlined, color: deleteColor, size: 18),
                      label: Text(
                        context.tr('permanentDelete'),
                        style: TextStyle(color: deleteColor),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<AdminDoc> _liveSlugDocs(CollectionDef activeDef) =>
      activeDef.name == 'pages' && def.name == 'categories'
          ? (_lastPages ?? const <AdminDoc>[])
          : _lastDocs;

  Future<({int entries, int pages})?> _restoreCategoryChildren(
    AdminBackend repo,
    AdminDoc categoryDoc,
    List<String> toShow,
    List<String> toReattach, {
    required int epoch,
    required ScaffoldMessengerState? messenger,
    required String catEntriesFailedTpl,
    required String catChildrenFailedTpl,
    required String retryLabel,
    required bool isAr,
  }) async {
    if (toShow.isEmpty && toReattach.isEmpty) {
      _inMemoryTrashManifests.remove(categoryDoc.id);
      final hadPending = _pendingRecoveryByCategory.remove(categoryDoc.id) != null;
      unawaited(_trashManifestStore.remove(categoryDoc.id));
      if (hadPending && mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
        setState(() {});
      }
      return (entries: 0, pages: 0);
    }
    var entriesDone = false;
    var pageChunkStart = 0;
    try {
      if (toShow.isNotEmpty) {
        await batchWriteChunked(
          repo,
          updates: {
            for (final id in toShow) ('entries', id): {'visible': true},
          },
          existingOnly: true,
        );
      }
      entriesDone = true;
      var reattachedPages = 0;
      const pageTxChunkSize = 200;
      for (var start = 0; start < toReattach.length; start += pageTxChunkSize) {
        pageChunkStart = start;
        final end = (start + pageTxChunkSize < toReattach.length) ? start + pageTxChunkSize : toReattach.length;
        final chunk = toReattach.sublist(start, end);
        final chunkSet = chunk.toSet();
        final paths = [for (final id in chunk) 'pages/$id'];
        var chunkReattached = 0;
        await repo.saveDocsFresh(paths, (current) {
          final writes = <String, Map<String, dynamic>>{};
          for (final id in chunk) {
            final data = current['pages/$id'];
            if (data == null) continue;
            if (!isPageEligibleForCategoryRestore(id, data, chunkSet)) continue;
            writes['pages/$id'] = {
              'placement': PagePlacements.section,
              'categoryId': categoryDoc.id,
            };
          }
          chunkReattached = writes.length;
          return writes;
        });
        reattachedPages += chunkReattached;
      }
      _inMemoryTrashManifests.remove(categoryDoc.id);
      final hadPending = _pendingRecoveryByCategory.remove(categoryDoc.id) != null;
      unawaited(_trashManifestStore.remove(categoryDoc.id));
      if (hadPending && mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
        setState(() {});
      }
      return (entries: toShow.length, pages: reattachedPages);
    } catch (e) {
      final Set<String> remainingEntries;
      final Set<String> remainingPages;
      if (!entriesDone) {
        final committed = e is PartialBatchException ? e.committed.clamp(0, toShow.length) : 0;
        remainingEntries = toShow.sublist(committed).toSet();
        remainingPages = toReattach.toSet();
      } else {
        remainingEntries = const <String>{};
        remainingPages = toReattach.sublist(pageChunkStart).toSet();
      }
      _inMemoryTrashManifests.remove(categoryDoc.id);
      _pendingRecoveryByCategory[categoryDoc.id] = (
        hiddenEntryIds: remainingEntries,
        unlinkedPageIds: remainingPages,
      );
      unawaited(_trashManifestStore.save(
        categoryDoc.id,
        hiddenEntryIds: remainingEntries,
        unlinkedPageIds: remainingPages,
        pendingRecovery: true,
      ));
      if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return null;
      setState(() {});
      final tpl = remainingPages.isNotEmpty ? catChildrenFailedTpl : catEntriesFailedTpl;
      _undo.showSnack(
        messenger,
        SnackBar(
          content: Text(tpl.replaceAll('{e}', formatAdminError(e, isAr: isAr))),
          action: SnackBarAction(
            label: retryLabel,
            onPressed: () => _retryCategoryChildrenRestore(categoryDoc),
          ),
        ),
        deferWhileUndo: true,
      );
      return null;
    }
  }

  Future<void> _retryCategoryChildrenRestore(AdminDoc categoryDoc) {
    final lockKey = _visKey('categories', categoryDoc.id);
    if (_restoringTrashKeys.contains(lockKey) || _actionGuard.isKeyBusy(lockKey)) {
      return Future<void>.value();
    }
    return _actionGuard.runForKey(lockKey, () async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      final messenger = _messenger;
      final isAr = context.isAr;
      final catEntriesFailedTpl = context.tr('catRestoredEntriesFailed', {'e': '{e}'});
      final catChildrenFailedTpl = context.tr('catRestoredChildrenFailed', {'e': '{e}'});
      final retryLabel = context.tr('retry');
      final failedTpl = context.tr('restoreFailed', {'e': '{e}'});
      setState(() => _restoringTrashKeys.add(lockKey));
      try {
        final inMem = _pendingRecoveryByCategory[categoryDoc.id];
        final persisted = inMem == null ? await _trashManifestStore.loadPendingRecovery(categoryDoc.id) : null;
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        final recordedEntries = inMem?.hiddenEntryIds ?? persisted?.hiddenEntryIds;
        final recordedPages = inMem?.unlinkedPageIds ?? persisted?.unlinkedPageIds;
        if (recordedEntries == null && recordedPages == null) {
          if (_pendingRecoveryByCategory.remove(categoryDoc.id) != null) {
            setState(() {});
          }
          return;
        }
        final results = await Future.wait([
          repo.getActiveOnce('entries').timeout(const Duration(seconds: 15)),
          repo.getActiveOnce('pages').timeout(const Duration(seconds: 15)),
        ]);
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        final toShow = entryIdsToRestore(
          categoryDoc.id,
          [for (final e in results[0]) (id: e.id, data: e.data, updatedAt: e.updatedAt)],
          recordedEntryIds: recordedEntries ?? const <String>{},
          categoryUpdatedAt: categoryDoc.updatedAt,
        );
        final toReattach = pageIdsToRestore(
          [for (final p in results[1]) (id: p.id, data: p.data)],
          recordedPageIds: recordedPages ?? const <String>{},
        );
        final counts = await _restoreCategoryChildren(
          repo,
          categoryDoc,
          toShow,
          toReattach,
          epoch: epoch,
          messenger: messenger,
          catEntriesFailedTpl: catEntriesFailedTpl,
          catChildrenFailedTpl: catChildrenFailedTpl,
          retryLabel: retryLabel,
          isAr: isAr,
        );
        if (counts == null || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        final msg = _categoryRestoreMessage(counts.entries, counts.pages, hasPageManifest: true);
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(msg), duration: const Duration(seconds: 4)),
          deferWhileUndo: true,
        );
      } catch (e) {
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
          deferWhileUndo: true,
        );
      } finally {
        if (mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
          setState(() => _restoringTrashKeys.remove(lockKey));
        }
      }
    });
  }

  void _onDeletedAtAssigned(String collection, Map<String, DateTime> deletedAtById) {
    if (collection != 'categories' || deletedAtById.isEmpty) return;
    for (final entry in deletedAtById.entries) {
      final existing = _inMemoryTrashManifests[entry.key];
      if (existing != null) {
        _inMemoryTrashManifests[entry.key] = (
          hiddenEntryIds: existing.hiddenEntryIds,
          unlinkedPageIds: existing.unlinkedPageIds,
          deletedAtMs: entry.value.toUtc().millisecondsSinceEpoch,
        );
      }
    }
    unawaited(_trashManifestStore.updateDeletedAt(deletedAtById));
  }

  bool _hasOtherActiveDonation(CollectionDef activeDef, String excludeId) =>
      activeDef.name == 'donations' &&
      (_donationsLoaded ? _lastDonationDocs : _lastDocs)
          .any((x) => x.id != excludeId && activeDef.matches(x.data) && _isVisibleDoc(x));

  String? _undoConflict(String collection, String id) {
    if (!mounted || collection != 'donations' || def.name != 'donations') return null;
    return _hasOtherActiveDonation(def, id) ? context.tr('restoreDonationsConflict') : null;
  }

  void _onUndoSuccess(String collection, List<String> ids) {
    if (collection != 'categories' || ids.isEmpty) return;
    for (final id in ids) {
      _inMemoryTrashManifests.remove(id);
      _pendingRecoveryByCategory.remove(id);
    }
    unawaited(_trashManifestStore.removeAll(ids));
  }

  String _categoryRestoreMessage(
    int restoredEntries,
    int restoredPages, {
    required bool hasPageManifest,
  }) {
    if (!hasPageManifest) {
      if (restoredEntries > 0) {
        return context.tr('catRestoredWithItemsAndPagesNotice', {'n': '$restoredEntries'});
      }
      return context.tr('catRestoredPagesNotice');
    }
    if (restoredEntries > 0 && restoredPages > 0) {
      return context.tr('catRestoredWithItemsAndPages', {
        'n': '$restoredEntries',
        'p': '$restoredPages',
      });
    }
    if (restoredEntries > 0) {
      return context.tr('catRestoredWithItems', {'n': '$restoredEntries'});
    }
    if (restoredPages > 0) {
      return context.tr('catRestoredWithPages', {'p': '$restoredPages'});
    }
    return context.tr('restored');
  }

  Future<void> _restoreFromTrash(AdminDoc d, {CollectionDef? targetDef}) {
    final activeDef = targetDef ?? def;
    final lockKey = _visKey(activeDef.name, d.id);
    if (_restoringTrashKeys.contains(lockKey) || _actionGuard.isKeyBusy(lockKey)) {
      return Future<void>.value();
    }
    return _actionGuard.runForKey(lockKey, () async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      final messenger = _messenger;
      final title = _title(d, activeDef);
      final isAr = context.isAr;
      final restoredMsg = context.tr('restored');
      final failedTpl = context.tr('restoreFailed', {'e': '{e}'});
      final catEntriesFailedTpl = context.tr('catRestoredEntriesFailed', {'e': '{e}'});
      final catChildrenFailedTpl = context.tr('catRestoredChildrenFailed', {'e': '{e}'});
      final retryLabel = context.tr('retry');
      final undoFailedMsg = context.tr('deleteFailed', {'e': '{e}'});
      final undoLabel = context.tr('undo');
      final undoAllLabel = context.tr('undoAll');
      setState(() => _restoringTrashKeys.add(lockKey));
      try {
        if (_hasOtherActiveDonation(activeDef, d.id)) {
          _undo.showSnack(
            messenger,
            SnackBar(content: Text(context.tr('restoreDonationsConflict'))),
            deferWhileUndo: true,
          );
          return;
        }
        String? newSlug;
        if (activeDef.name == 'pages' || activeDef.name == 'categories') {
          while (true) {
            final cachedSlugs = _liveSlugDocs(activeDef);
            var slugDocs = cachedSlugs;
            if (cachedSlugs.length >= _activeLimit ||
                (activeDef.name == 'pages' && def.name == 'categories' && _lastPages == null)) {
              try {
                slugDocs = await repo.getActiveOnce(activeDef.name).timeout(const Duration(seconds: 10));
              } catch (_) {
                slugDocs = cachedSlugs;
              }
              if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
            }
            final taken = collectTakenSlugs(
              slugDocs,
              excludeId: d.id,
              isPendingDelete: _undo.isPending,
            );
            final resolution = resolveRestoreSlug(d.data, takenSlugs: taken);
            if (!resolution.collided) {
              newSlug = null;
              break;
            }
            final proposed = resolution.proposedSlug;
            final ok = await _actionGuard.runDialog(() => confirmNamedAction(
                  context,
                  title: context.tr('restoreSlugCollisionTitle'),
                  summary: context.tr('restoreSlugCollisionBody', {
                    'old': resolution.originalSlug,
                    'title': title,
                    'newSlug': proposed,
                  }),
                  actionLabel: context.tr('restore'),
                ));
            if (ok != true || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
            // Re-check against live docs after confirmation in case another doc
            // claimed the proposed slug while the dialog was open.
            final latestTaken = collectTakenSlugs(
              _liveSlugDocs(activeDef),
              excludeId: d.id,
              isPendingDelete: _undo.isPending,
            );
            if (!latestTaken.contains(proposed)) {
              newSlug = proposed;
              break;
            }
          }
        }

        final isCategory = activeDef.name == 'categories';
        List<String> toShow = const [];
        List<String> toReattach = const [];
        var hasPageManifest = false;
        if (isCategory) {
          final deletedAt = d.data['deletedAt'] is DateTime ? d.data['deletedAt'] as DateTime : null;
          final resultsFuture = Future.wait([
            repo.getActiveOnce('entries').timeout(const Duration(seconds: 15)),
            repo.getActiveOnce('pages').timeout(const Duration(seconds: 15)),
          ]);
          final manifestFuture = _trashManifestStore.load(d.id, expectedDeletedAt: deletedAt);
          final results = await resultsFuture;
          final manifest = await manifestFuture;
          if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          final inMem = _inMemoryTrashManifests[d.id];
          final inMemMatches = inMem != null &&
              (deletedAt == null ||
                  (inMem.deletedAtMs != null && inMem.deletedAtMs == deletedAt.toUtc().millisecondsSinceEpoch));
          final recordedEntries = inMemMatches ? inMem.hiddenEntryIds : manifest.hiddenEntryIds;
          final recordedPages = inMemMatches ? inMem.unlinkedPageIds : manifest.unlinkedPageIds;
          hasPageManifest = recordedPages != null;
          toShow = entryIdsToRestore(
            d.id,
            [for (final e in results[0]) (id: e.id, data: e.data, updatedAt: e.updatedAt)],
            recordedEntryIds: recordedEntries,
            categoryUpdatedAt: d.updatedAt,
          );
          toReattach = pageIdsToRestore(
            [for (final p in results[1]) (id: p.id, data: p.data)],
            recordedPageIds: recordedPages,
          );
        }
        // Restore the parent document first so child entries/pages are never
        // published under a still-deleted category if the parent restore fails.
        final restored = await _undo.restoreFromTrash(
          repo: repo,
          collection: activeDef.name,
          id: d.id,
          newSlug: newSlug,
          restoreVisible: isCategory,
          messenger: messenger,
          undoFailedMsg: undoFailedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
        if (!restored || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;

        var restoredEntries = 0;
        var restoredPages = 0;
        if (isCategory) {
          final counts = await _restoreCategoryChildren(
            repo,
            d,
            toShow,
            toReattach,
            epoch: epoch,
            messenger: messenger,
            catEntriesFailedTpl: catEntriesFailedTpl,
            catChildrenFailedTpl: catChildrenFailedTpl,
            retryLabel: retryLabel,
            isAr: isAr,
          );
          if (counts == null || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
          restoredEntries = counts.entries;
          restoredPages = counts.pages;
        }
        final msg = isCategory
            ? _categoryRestoreMessage(restoredEntries, restoredPages, hasPageManifest: hasPageManifest)
            : restoredMsg;
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(msg), duration: Duration(seconds: isCategory ? 4 : 2)),
          deferWhileUndo: true,
        );
      } catch (e) {
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
          deferWhileUndo: true,
        );
      } finally {
        if (mounted && epoch == _screenEpoch && identical(widget.repo, repo)) {
          setState(() => _restoringTrashKeys.remove(lockKey));
        }
      }
    });
  }

  Future<void> _permanentDelete(AdminDoc d, {CollectionDef? targetDef}) {
    final activeDef = targetDef ?? def;
    final lockKey = _visKey(activeDef.name, d.id);
    if (_restoringTrashKeys.contains(lockKey)) return Future.value();
    return _actionGuard.runForKey(lockKey, () async {
      final repo = widget.repo;
      final epoch = _screenEpoch;
      final messenger = _messenger;
      final title = _title(d, activeDef);
      final isAr = context.isAr;
      final deletedMsg = context.tr('permanentlyDeleted');
      final failedTpl = context.tr('deleteFailed', {'e': '{e}'});
      final undoLabel = context.tr('undo');
      final undoAllLabel = context.tr('undoAll');

      final ownsPreset = activeDef.name == 'seasons' && _features.seasonPreset?.seasonId == d.id;
      final summary = [
        context.tr('permanentDeleteConfirm', {'n': title}),
        if (ownsPreset) context.tr('seasonPermanentDeletePresetWarn'),
      ].join('\n\n');
      final ok = await _actionGuard.runDialog(() => confirmNamedAction(
            context,
            title: title,
            summary: summary,
            actionLabel: context.tr('permanentDelete'),
            destructive: true,
          ));
      if (ok != true || !mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;

      try {
        await _undo.permanentDeleteFromTrash(
          repo: repo,
          collection: activeDef.name,
          id: d.id,
          docData: d.data,
          messenger: messenger,
          undoFailedMsg: failedTpl,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
        if (activeDef.name == 'categories') {
          _inMemoryTrashManifests.remove(d.id);
          _pendingRecoveryByCategory.remove(d.id);
          unawaited(_trashManifestStore.remove(d.id));
        }
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(deletedMsg), duration: const Duration(seconds: 2)),
          deferWhileUndo: true,
        );
      } catch (e) {
        if (!mounted || epoch != _screenEpoch || !identical(widget.repo, repo)) return;
        _undo.showSnack(
          messenger,
          SnackBar(content: Text(failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr)))),
          deferWhileUndo: true,
        );
      }
    });
  }

  DateTime _now() => widget.now == null ? CairoTime.now() : CairoTime.fromInstant(widget.now!());

  FeatureSettings get _effectiveFeatures => _features.effectiveAt(_now());

  bool _isExpired(CollectionDef def, Map<String, dynamic> data) =>
      isExpiredAdminDoc(def.name, data, _now());

  bool _isScheduled(CollectionDef def, Map<String, dynamic> data) =>
      isScheduledAdminDoc(def.name, data, _now());

  bool _isDraftUpcomingSeason(String id, Map<String, dynamic> data) {
    final s = Season.fromMap(id, data);
    if (!s.active) return false;
    final now = _now();
    return s.startsAt != null && now.isBefore(s.startsAt!) && !isSeasonAnnounced(s, now);
  }
}

/// [def]'s public page, with `?lang=en` when the dashboard is in English.
String publicPathFor(CollectionDef def, {required bool english}) {
  final path = def.publicPath.isEmpty ? '/' : def.publicPath;
  return english ? Uri.parse(path).replace(queryParameters: {'lang': 'en'}).toString() : path;
}

/// Public detail page of an item (PR #13 routes), or null when the item has
/// none: its collection has no detail pages, `detailsEnabled` is explicitly
/// false (missing = on, PR #14), or the item is hidden.
/// (not listed publicly, so its page shows "not available"). `?lang=en` when the dashboard is in English.
String? itemPublicPathFor(
  CollectionDef def,
  String id,
  Map<String, dynamic> data, {
  required bool english,
  FeatureSettings? features,
  bool isEmptyCategory = false,
  DateTime? nowUtc,
  bool? parentCategoryVisible,
}) {
  // Custom categories / pages (ADR-027): their own page by slug.
  if (def.name == 'categories' || def.name == 'pages') {
    final slug = '${data['slug'] ?? ''}';
    if (!isValidSlug(slug) || data['visible'] == false) return null;
    final effectiveFeatures = (features != null && nowUtc != null)
        ? features.effectiveAt(CairoTime.fromInstant(nowUtc))
        : features;
    if (def.name == 'pages') {
      if (effectiveFeatures != null && !effectiveFeatures.enabled(Sections.customPages)) return null;
      final page = CustomPage.fromMap(id, data);
      if (!isWithinSchedule(page.startsAt, page.endsAt, nowUtc)) return null;
      if (page.effectivePlacement == PagePlacements.section) {
        final cid = page.categoryId.trim();
        if (cid.isNotEmpty) {
          final builtInPath = BuiltInSections.pathFor(cid);
          if (builtInPath != null) {
            if (effectiveFeatures != null && !effectiveFeatures.routeEnabled(builtInPath)) return null;
          } else {
            if (effectiveFeatures != null && !effectiveFeatures.enabled(Sections.customSections)) return null;
            if (parentCategoryVisible == false) return null;
          }
        }
      }
    } else {
      if (effectiveFeatures != null && !effectiveFeatures.enabled(Sections.customSections)) return null;
      if (isEmptyCategory) return null;
    }
    final path = def.name == 'pages' ? customPagePath(slug) : categoryPath(slug);
    return english ? '$path?lang=en' : path;
  }
  final kind = detailKindForCollection(def.name);
  if (kind == null || data['detailsEnabled'] == false || data['visible'] == false) return null;
  if (def.name == 'facilities' && !facilityHasDetailContent(Facility.fromMap(id, data))) {
    return null;
  }
  final path = detailPathFor(kind, id);
  return english ? '$path?lang=en' : path;
}

/// First `order` value minus 10 for [def]'s reorder (BUG-13).
int reorderBase(CollectionDef def, {String? status}) =>
    (def.id == 'departedPriests' || status == 'departed') ? 1000 : 0;

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  final EdgeInsetsGeometry margin;
  const _Tag(this.text, this.color, {this.margin = const EdgeInsetsDirectional.only(start: 6)});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final fg = pal.pillForeground(color);
    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: pal.pillDecoration(color, radius: 8, bordered: true),
      child: Text(text, style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w700)),
    );
  }
}
