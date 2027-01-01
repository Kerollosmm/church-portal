import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/media_url.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../data/image_processing.dart';
import '../../data/media_repository.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/admin_visibility.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/assistant_settings.dart'
    show
        AssistantFaq,
        AssistantLimits,
        assistantStarterFaqTemplates,
        assistantTonePresets,
        countNonEmptyLines,
        formatAssistantInstructions,
        parseAssistantInstructions;
import '../../domain/bidi.dart' show formatWesternBidi, ltrIsolate, stripBidiMarks;
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart'
    show
        BlockTypes,
        CustomLinkPreviewSource,
        CustomPage,
        LinkTargetStatus,
        ListStyles,
        PageBlock,
        PageDonationData,
        PagePlacements,
        ResolvedCustomLinkPreview,
        canonicalRoute,
        isInternalAppLink,
        listBlockMaxItems,
        pageDataHasDonationBlock,
        resolvePublicLink;
import '../../domain/donations.dart'
    show
        DonationMethod,
        normalizeDonationIban,
        normalizeDonationMethodValue,
        validateDonationMethodIban,
        validateDonationMethodRow,
        validateDonationMethodValue;
import '../../domain/features.dart' show FeatureSettings, Sections;
import '../../domain/item_detail.dart' show facilityHasDetailContent;
import '../../domain/media.dart';
import '../../domain/models.dart';
import '../../domain/revisions.dart';
import '../../domain/rules.dart' show normalizeDigits;
import '../../domain/schedule.dart' show liturgiesHiddenBy;
import '../../domain/season_preset.dart';
import '../../domain/season_schedule_templates.dart';
import '../../domain/time_format.dart';
import '../../domain/today.dart' show DayEvent;
import '../widgets/common.dart' show localDigits;
import '../widgets/item_image.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_form_draft.dart' show AdminDraftRestoreBanner, AdminDraftSaveWarningBanner;
import 'admin_schedule_boundaries.dart'
    show SeasonPresetBoundaryTimer, nextPageScheduleBoundaryUtc;
import 'admin_schema.dart';
import 'admin_stale_doc_banner.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'admin_visibility_ui.dart';
import 'alert_editor_helpers.dart';
import 'block_editors.dart';
import 'confirm_named.dart';
import 'freshness_stamp.dart';
import 'media_picker_dialog.dart';
import 'page_preview.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'season_behavior_panel.dart';
import 'season_program_panel.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';
import 'whatsapp_share_sheet.dart';

/// Picks an image file and returns its bytes (null = cancelled).
typedef ImageBytesPicker = Future<Uint8List?> Function();

Future<Uint8List?> pickImageFromDevice() async {
  final x = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
  return x?.readAsBytes();
}

/// Optional loader supplying `liturgies` docs to [DocEditor] when embedded
/// in `ChurchInfoScreen` for `seasonSettingsDoc`.
class AdminLiturgiesScope extends InheritedWidget {
  final Future<List<AdminDoc>> Function() loadLiturgies;
  const AdminLiturgiesScope({super.key, required this.loadLiturgies, required super.child});

  static Future<List<AdminDoc>> Function()? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdminLiturgiesScope>()?.loadLiturgies;

  @override
  bool updateShouldNotify(AdminLiturgiesScope oldWidget) => loadLiturgies != oldWidget.loadLiturgies;
}

/// Generic form editor driven by [FieldDef]s. Used for collection documents
/// and for the church-info document.
class DocEditor extends StatefulWidget {
  final String title;
  final String help;
  final List<FieldDef> fields;

  /// Existing data (null = new document).
  final Map<String, dynamic>? data;
  final String? docId;

  /// Values a new document starts with.
  final Map<String, Object?> newDefaults;

  /// Collection being edited (cross-field checks); null for single docs.
  final CollectionDef? def;

  /// Persists the collected values. Throwing shows "save failed".
  final Future<void> Function(Map<String, dynamic> data) onSave;

  /// Optional variant of [onSave] returning the saved document ID (so newly
  /// created documents can attach `media/{id}.refs` right after creation).
  final Future<String?> Function(Map<String, dynamic> data)? onSaveWithId;

  /// Optional guarded save for existing documents: receives [data] and the
  /// `updatedAt` timestamp currently loaded in the editor, and returns the
  /// document's new `updatedAt` after the write. When provided and [_persisted]
  /// is true, [save] calls this instead of [onSave].
  final Future<DateTime?> Function(Map<String, dynamic> data, DateTime? expectedUpdatedAt)? onSaveFresh;

  /// Optional batched guarded save for existing documents that commits all
  /// payload chunks and the optional revision snapshot together (ADR-204).
  final Future<SaveFreshResult> Function(
    List<Map<String, dynamic>> chunks,
    DateTime? expectedUpdatedAt,
    AdminRevision? revision,
  )? onSaveFreshBatch;

  /// Optional payload transform applied to the collected data (with the
  /// currently shown stored data) before the save diff, confirmation, writes
  /// and revision capture, so side-effect keys travel with the save itself.
  final Map<String, dynamic> Function(Map<String, dynamic> data, Map<String, dynamic>? stored)? transformSaveData;

  /// Optional callback producing additional [SaveDiffRow] entries for
  /// side-effect mutations (such as keys added by [transformSaveData]) shown
  /// in the save-confirmation dialog before writing.
  final List<SaveDiffRow> Function(
    BuildContext context,
    Map<String, dynamic>? stored,
    Map<String, dynamic> transformedData,
  )? extraSaveDiffRows;

  /// Optional live stream of this existing document so edits made elsewhere
  /// surface the "updated elsewhere" banner with a reload action.
  final Stream<AdminDoc?> Function()? watchDoc;

  /// Pop the route after a successful save (false when embedded in a page).
  final bool popOnSave;

  /// Stores uploaded images (null = image fields accept pasted URLs only).
  final MediaRepository? media;

  /// File picker for image uploads (tests inject bytes).
  final ImageBytesPicker pickImage;

  /// Resize/compress pipeline for uploads (tests may inject a fake).
  final Future<EncodedImage> Function(Uint8List bytes) prepareImage;

  /// Run-time options of [FieldDef.dynamicOptions] choice fields:
  /// source name → (stored value, label) pairs (e.g. the custom categories).
  final Map<String, List<(String, String)>> dynamicChoices;

  /// Targets offered by [FieldDef.linkPicker] URL fields (ADR-027).
  final List<(String, String)> linkTargets;

  /// Availability statuses for [linkTargets], keyed by canonical target path.
  final Map<String, LinkTargetStatus> linkTargetStatuses;

  /// Slugs other documents of this collection already use (ADR-027).
  final Set<String> takenSlugs;

  /// Existing collection documents for live cross-document previews.
  final List<AdminDoc> existingDocs;

  /// Active/inactive seasons so seasonal liturgies preview override accurately.
  final List<Season> seasons;

  /// Services (`liturgies`) loaded when editing an existing season so a key
  /// change warns about affected services and can move them in the same batch.
  final List<AdminDoc> linkedServices;

  /// Optional atomic batch save used when moving services on season key change.
  final Future<DateTime?> Function(
    Map<String, dynamic> seasonData,
    String fromKey,
    String toKey,
    List<String> serviceIds, {
    DateTime? expectedUpdatedAt,
  })? onSaveWithMovedServices;

  /// Whether English translation fields are shown in the form (P2-27b).
  final bool englishEnabled;

  /// Optional dismissible informational notice shown at the top of the form.
  final String? initialNotice;

  /// Optional messenger on the caller list screen so the post-save SnackBar
  /// queues on the caller's [ScaffoldMessenger] when [popOnSave] pops back.
  final ScaffoldMessengerState? popMessenger;

  /// Whether saving prompts a field-diff confirmation dialog first (used for
  /// high-impact singleton docs `church` and `today`).
  final bool confirmSave;

  /// Optional backend used to load/record `admin_revisions` and execute
  /// transactional reverts ("Revert Last Save", #160).
  final AdminBackend? repo;

  /// Target document path (`collection/docId`) for single-document editors
  /// where [def] is null (e.g. `settings/church`, `settings/features`).
  final String? revisionPath;

  /// Whether the target document already exists in Firestore (false for
  /// uncreated singleton docs so initial creation does not write a revision).
  final bool docExists;

  /// Whether the signed-in admin holds the `owner` role (`ownerOnly`
  /// revisions are hidden from non-owner editors).
  final bool isOwner;

  /// Feature toggles used to gate WhatsApp share links.
  final FeatureSettings features;

  /// Optional public page & category slugs for [PagePreviewScreen] link parity.
  final Set<String>? previewPageSlugs;
  final Set<String>? previewCategorySlugs;

  /// Optional live collection snapshot source to recompute public slugs and
  /// link availability when feature presets or schedules cross boundaries.
  final CustomLinkPreviewSource? linkPreviewSource;

  /// Optional map from category ID to whether that category currently has
  /// visible public content (`true`), is confirmed empty (`false`), or is
  /// unknown because child snapshots were capped (`null`).
  final Map<String, bool?>? categoryHasContentById;

  /// IDs of custom categories that are currently hidden (or soft-deleted) so
  /// entries and section-placed pages can warn when their parent category is
  /// hidden without issuing extra Firestore reads.
  final Set<String> hiddenCategoryIds;

  /// Optional clock override for deterministic Season Workspace tests.
  final DateTime Function()? now;

  /// Optional callback invoked whenever the editor transitions back to clean
  /// (`_dirty == false` while not saving) so a parent live-stream wrapper can
  /// immediately reconcile any deferred remote snapshot.
  final VoidCallback? onClean;

  /// Optional callback invoked whenever [DocEditorState.isBusy] changes
  /// (entering or leaving saving, reverting, or an [AdminActionGuard] lock) so
  /// a parent wrapper can immediately update lock-aware controls such as its
  /// stale-document banner.
  final VoidCallback? onBusyChanged;

  /// Optional header widget rendered inside the page-level [SingleChildScrollView]
  /// above the form fields (so embedded screens like Admin Assistant scroll as
  /// one unified page instead of pinning large cards above the form).
  final Widget? header;

  /// Optional draft scoping overrides (defaults to [AdminDraftStore.activeUid]
  /// and [AdminDraftStore.instance]).
  final String? draftUid;
  final AdminDraftStore? draftStore;

  const DocEditor({
    super.key,
    required this.title,
    this.help = '',
    required this.fields,
    required this.onSave,
    this.onSaveWithId,
    this.onSaveFresh,
    this.onSaveFreshBatch,
    this.transformSaveData,
    this.extraSaveDiffRows,
    this.watchDoc,
    this.data,
    this.docId,
    this.newDefaults = const {},
    this.def,
    this.popOnSave = true,
    this.media,
    this.pickImage = pickImageFromDevice,
    this.prepareImage = prepareUpload,
    this.dynamicChoices = const {},
    this.linkTargets = const [],
    this.linkTargetStatuses = const {},
    this.takenSlugs = const {},
    this.existingDocs = const [],
    this.seasons = const [],
    this.linkedServices = const [],
    this.onSaveWithMovedServices,
    this.englishEnabled = true,
    this.initialNotice,
    this.popMessenger,
    this.confirmSave = false,
    this.repo,
    this.revisionPath,
    this.docExists = true,
    this.isOwner = true,
    this.features = const FeatureSettings(),
    this.previewPageSlugs,
    this.previewCategorySlugs,
    this.linkPreviewSource,
    this.categoryHasContentById,
    this.hiddenCategoryIds = const {},
    this.now,
    this.onClean,
    this.onBusyChanged,
    this.header,
    this.draftUid,
    this.draftStore,
  });

  @override
  State<DocEditor> createState() => DocEditorState();
}

class DocEditorState extends State<DocEditor> {
  final _formKey = GlobalKey<FormState>();
  final _scroll = ScrollController();
  final Map<String, TextEditingController> _text = {};
  final Map<String, dynamic> _values = {};
  final Map<String, GlobalKey> _fieldKeys = {};
  final Map<String, FocusNode> _focusNodes = {};

  /// objectList rows: field key -> rows of (subKey -> controller / value).
  final Map<String, List<_Row>> _rows = {};
  final AdminActionGuard _actionGuard = AdminActionGuard();
  bool _saving = false;
  bool get _isActionLocked => _saving || _reverting || _actionGuard.isBusy;
  bool _dirtyState = false;
  bool get _dirty => _dirtyState;
  set _dirty(bool value) {
    _dirtyState = value;
    if (!_initializing && _hasInitialValues && !_saving) {
      _scheduleDraftSave();
    }
  }

  bool _lastReportedBusy = false;

  void _notifyBusyIfChanged() {
    if (!mounted) return;
    final next = isBusy;
    if (next == _lastReportedBusy) return;
    _lastReportedBusy = next;
    widget.onBusyChanged?.call();
  }

  void _onGuardChanged() {
    if (mounted) setState(() {});
    _notifyBusyIfChanged();
  }
  bool _pendingReset = false;
  bool _showErrorSummary = false;
  bool _initializing = false;
  int _resetEpoch = 0;
  _FieldErrorEntry? _pendingErrorFocus;
  int _pendingFocusSteps = 0;
  double? _lastMaxScrollExtent;
  Timer? _errorFocusTimer;
  Timer? _draftTimer;
  VoidCallback? _removeDraftFlush;
  AdminDraftRecord? _pendingDraft;
  bool _draftSaveWarning = false;
  String? _saveError;
  late String? _notice = widget.initialNotice;
  String? _otherPresetOwnerId;
  Stream<AdminDoc?>? _otherPresetOwnerStream;

  /// Image fields with a picked, compressed file waiting to be uploaded on save.
  final Map<String, EncodedImage> _pending = {};

  /// Image field currently being resized/compressed.
  String? _processing;
  VoidCallback? _pendingUndoDispose;

  /// Values as loaded: only fields that differ from these are saved.
  late Map<String, dynamic> _initialValues;
  final Map<String, String> _rawInitialTimeText = {};
  bool _hasInitialValues = false;

  /// The values before the first attempt of a save that has not completed
  /// yet. A failed later chunk advances [_initialValues] past a cover the
  /// first chunk replaced; its media id is still cleaned up from this
  /// baseline once a retry completes the save.
  Map<String, dynamic>? _saveBaseline;

  /// [FieldType.imageList] fields: photos in display order.
  final Map<String, List<_GalleryEntry>> _gallery = {};

  /// Collapsible group cards (opened when an error entry is tapped).
  final Map<FieldGroup, ExpansibleController> _groupCtl = {
    for (final g in FieldGroup.values)
      if (g != FieldGroup.basic) g: ExpansibleController(),
  };
  final ExpansibleController _advancedCtl = ExpansibleController();

  /// [FieldDef.collapsibleRows]: index of the currently expanded row for each field key.
  final Map<String, int?> _expandedRow = {};
  final ValueNotifier<int> _facilityDraftTick = ValueNotifier<int>(0);
  final ValueNotifier<int> _seasonDraftTick = ValueNotifier<int>(0);

  bool _slugEdited = false;
  bool _syncingSlug = false;

  /// The document exists: an existing one, or a new one whose first write
  /// succeeded (later writes then send only what changed).
  late bool _persisted = !isNew;

  /// True once the document already existed on load or its entire initial save
  /// (every split chunk) completed without failing. Kept separate from
  /// [_persisted] so a partial first save (e.g. base fields committed, `blocks`
  /// chunk failed) keeps Save/Cancel controls and unpersisted keys intact.
  late bool _initialSaveCompleted = !isNew;
  final Set<String> _unpersistedInitialKeys = <String>{};
  late AdminDoc? _shown = isNew ? null : AdminDoc(widget.docId ?? '', widget.data!);
  late DateTime? _loadedUpdatedAt = _shown?.updatedAt;
  String? _createdDocId;
  AdminDoc? _latestRemote;
  bool _remoteStale = false;
  bool _sawRemoteSnapshot = false;
  StreamSubscription<AdminDoc?>? _remoteSub;
  StreamSubscription<AdminDoc?>? _featuresSub;
  late FeatureSettings _liveFeatures = widget.features;
  int _featuresEventSeq = 0;
  bool? _lastCanCopyWhatsApp;
  AdminRevision? _revision;
  int _revisionEpoch = 0;
  bool _reverting = false;
  Set<String> _wsOptions = {};
  Set<String> _wsInitialOptions = {};
  final Set<String> _wsCustomized = {};
  TextEditingController? _wsLiveUrl;
  String _wsInitialLiveUrl = '';
  String _lastWsLiveUrlText = '';
  String? _wsLiveUrlError;
  List<SeasonPrayerDraft> _wsProgramInitial = const [];
  List<SeasonPrayerDraft> _wsProgramDrafts = const [];
  String _wsProgramLoadedKey = '';
  DateTime? _wsProgramWindowStartsAt;
  DateTime? _wsProgramWindowEndsAt;
  final Map<String, List<SeasonPrayerDraft>> _wsCommittedPrograms = {};
  bool _wsProgramManualEdit = false;
  bool _wsBlockedPresetPending = false;
  String? _wsProgramError;
  String? _wsRekeyKeepOldKey;
  String? _wsRekeyKeepDestKey;
  final GlobalKey _wsProgramPanelKey = GlobalKey();
  final GlobalKey _wsBehaviorPanelKey = GlobalKey();

  bool get _isSeasonWorkspace => widget.def?.name == 'seasons' && widget.repo != null;
  bool get _isRekeyKeepBound =>
      _isSeasonWorkspace &&
      _wsRekeyKeepOldKey != null &&
      _wsRekeyKeepDestKey != null &&
      '${_values['key'] ?? ''}'.trim() == _wsRekeyKeepDestKey;
  DateTime _wsNow() => widget.now != null ? CairoTime.fromInstant(widget.now!()) : CairoTime.now();

  bool get isNew => widget.data == null;

  bool get _hasUnpersistedPrefilledDraft => isNew && !_initialSaveCompleted && widget.newDefaults.isNotEmpty;

  /// Whether the editor holds unsaved work (local edits or an unpersisted
  /// prefilled/duplicated draft) that requires discard confirmation.
  bool get hasUnsavedWork => _dirty || _hasUnpersistedPrefilledDraft;

  /// Whether the sticky bottom [UnsavedBar] should be visible (any unsaved
  /// work, or a pushed brand-new creation form whose initial save has not
  /// completed yet).
  bool get showBottomBar => hasUnsavedWork || (isNew && !_initialSaveCompleted && widget.popOnSave);

  String _bottomBarMessage(BuildContext context) {
    if (_dirty) return context.tr('unsavedBarText');
    if (_hasUnpersistedPrefilledDraft) return context.tr('unsavedDraftBarText');
    return context.tr('newItemBarText');
  }

  /// Unsaved local edits (the church-info screen asks before reloading).
  bool get dirty => _dirty;
  bool get saving => _saving;
  bool get reverting => _reverting;

  /// True while a save, revert, or [AdminActionGuard] lock (including
  /// confirmation dialogs) is active.
  bool get isBusy => _saving || _reverting || _actionGuard.isAnyBusy;

  String? get _effectiveDocId {
    if (widget.docId != null && widget.docId!.isNotEmpty) return widget.docId;
    if (_createdDocId != null && _createdDocId!.isNotEmpty) return _createdDocId;
    return null;
  }

  String? get _effectiveDocPath {
    final id = _effectiveDocId;
    if (widget.def != null && id != null) return '${widget.def!.name}/$id';
    return widget.revisionPath;
  }

  ({String collection, String docId})? get _revisionTarget {
    final id = _effectiveDocId;
    if (widget.def != null && id != null) {
      if (widget.def!.name == 'donations') return null;
      return (collection: widget.def!.name, docId: id);
    }
    if (widget.revisionPath != null) {
      return parseRevisionTargetPath(widget.revisionPath!);
    }
    return null;
  }

  bool get _canRevert {
    final rev = _revision;
    if (rev == null || rev.isEmpty || widget.repo == null) return false;
    if (rev.ownerOnly && !widget.isOwner) return false;
    if (_hasLockedDonationBlock) return false;
    if (rev.docPath == 'settings/features') {
      final allowed = {
        for (final f in widget.fields) f.key,
        // A transform side effect (e.g. Today's staged-live clearing) is
        // part of this editor's own save, so its revert stays applicable.
        if (widget.transformSaveData != null) 'seasonPreset',
      };
      return isRevisionApplicableToKeys(rev, allowed);
    }
    return true;
  }

  GlobalKey _fieldKey(String id) => _fieldKeys.putIfAbsent(id, () => GlobalKey());
  FocusNode _focusNode(String id) => _focusNodes.putIfAbsent(id, () => FocusNode());

  bool _hadLiturgyDate = false;

  void _clearLiturgyValidityFields() {
    _text['validFrom']?.clear();
    _text['validUntil']?.clear();
  }

  void _setupLiturgyValidityListener() {
    if (widget.def?.name != 'liturgies') return;
    final dateCtrl = _text['date'];
    if (dateCtrl == null) return;
    _hadLiturgyDate = dateCtrl.text.trim().isNotEmpty;
    dateCtrl.removeListener(_onLiturgyDateChanged);
    dateCtrl.addListener(_onLiturgyDateChanged);
  }

  void _onLiturgyDateChanged() {
    if (_initializing || !mounted || widget.def?.name != 'liturgies') return;
    final hasDate = (_text['date']?.text ?? '').trim().isNotEmpty;
    if (hasDate) _clearLiturgyValidityFields();
    if (hasDate != _hadLiturgyDate) {
      setState(() {
        _hadLiturgyDate = hasDate;
        _syncErrorSummaryAfterChange();
      });
    }
  }

  bool _isRegularLiturgyValidityHidden(FieldDef f, Map<String, Object?> values) {
    if (widget.def?.name != 'liturgies' || !identical(values, _values)) return false;
    if (f.key != 'validFrom' && f.key != 'validUntil') return false;
    final seasonKey = values['seasonKey'];
    final hasSeason = seasonKey is String && seasonKey.trim().isNotEmpty;
    final hasDate = (_text['date']?.text ?? '').trim().isNotEmpty;
    return hasSeason || hasDate;
  }

  bool get _hasAssistantFaqs =>
      widget.fields.any((f) => f.key == 'faqs') && widget.fields.any((f) => f.key == 'instructions');

  Map<String, dynamic> _prepareEditorData(Map<String, dynamic> raw) {
    final data = {...raw};
    if (widget.fields.any((f) => f.key == 'placement') &&
        (data['placement'] == null || '${data['placement']}'.isEmpty) &&
        data['showInNav'] == true) {
      data['placement'] = PagePlacements.nav;
    }
    if (_hasAssistantFaqs) {
      final parsed = parseAssistantInstructions('${data['instructions'] ?? ''}');
      data['instructions'] = parsed.persona;
      data['faqs'] = [
        for (final faq in parsed.faqs) {'q': faq.question, 'a': faq.answer},
      ];
    }
    return data;
  }

  bool _isShown(FieldDef f, Map<String, Object?> values) =>
      !f.hidden &&
      (!f.ownerOnly || widget.isOwner) &&
      (widget.englishEnabled || f.lang != 'en' || f.showWhenEnglishOff) &&
      (f.showWhen == null || f.showWhen!.value.contains(values[f.showWhen!.key])) &&
      !_isRegularLiturgyValidityHidden(f, values);

  String _blockTypeOf(_Row row) =>
      (row.values['type'] ?? row.text['type']?.text ?? BlockTypes.paragraph).toString();

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
    _initializing = true;
    try {
      final base = {...?widget.data};
      if (isNew) base.addAll(widget.newDefaults);
      final data = _prepareEditorData(base);
      for (final f in widget.fields) {
        _init(f, data[f.key]);
      }
      _setupAutoSlug();
      _setupLiturgyValidityListener();
      _initSeasonWorkspace(
        restoredReplacesRegular: data['replacesRegular'] is bool ? data['replacesRegular'] as bool : null,
      );
      _initialValues = collect();
      if (!isNew && widget.def?.name == 'liturgies') {
        for (final k in const ['validFrom', 'validUntil']) {
          if (data[k] != null) _initialValues[k] = parseDate(data[k]);
        }
      }
      if (!isNew) {
        for (final f in widget.fields) {
          if (f.type == FieldType.time && data[f.key] is String) {
            final raw = (data[f.key] as String).trim();
            _initialValues[f.key] = raw;
            _rawInitialTimeText[f.key] = raw;
          }
        }
      }
      _hasInitialValues = true;
    } finally {
      _initializing = false;
    }
    if (!isNew && widget.watchDoc != null) {
      _remoteSub = widget.watchDoc!().listen(_onRemoteDoc, onError: (_) {});
    }
    _bindFeaturesWatch();
    _syncPageScheduleBoundaryTimer();
    _initDraftAutosave();
    if (_persisted && widget.docExists && widget.repo != null && _revisionTarget != null) {
      _loadRevision();
    }
  }

  String? _boundDraftUid;
  AdminDraftStore get _draftStore => widget.draftStore ?? AdminDraftStore.instance;
  String? get _draftUid {
    if (widget.draftUid != null) return widget.draftUid;
    return AdminDraftStore.activeUid == _boundDraftUid ? _boundDraftUid : null;
  }
  String get _draftCollection => widget.def?.name ?? '';
  String? get _draftDocId => (_createdDocId != null && _createdDocId!.isNotEmpty) ? _createdDocId : widget.docId;

  void _initDraftAutosave() {
    _boundDraftUid = widget.draftUid ?? AdminDraftStore.activeUid;
    _removeDraftFlush = addBeforeUnloadFlush(_flushDraftNow);
    final uid = _draftUid;
    final col = _draftCollection;
    if (uid == null || uid.isEmpty || col.isEmpty) return;
    final docId = _draftDocId;
    if (!isDraftEligible(collection: col, docId: docId, values: _initialValues)) {
      _draftStore.clearDraft(uid, col, docId);
      return;
    }
    final draft = _draftStore.loadDraft(uid: uid, collection: col, docId: docId);
    if (draft != null) _pendingDraft = draft;
  }

  Map<String, dynamic>? _collectSeasonWorkspaceDraft() {
    if (!_isSeasonWorkspace) return null;
    return <String, dynamic>{
      'programDrafts': [for (final d in _wsProgramDrafts) d.toDraftMap()],
      'options': _wsOptions.toList(),
      'customized': _wsCustomized.toList(),
      'programManualEdit': _wsProgramManualEdit,
      'liveUrl': _wsLiveUrl?.text ?? '',
      if (_isRekeyKeepBound) 'rekeyKeepOldKey': _wsRekeyKeepOldKey,
      if (_isRekeyKeepBound) 'rekeyKeepDestKey': _wsRekeyKeepDestKey,
      if (_wsBlockedPresetPending) 'blockedPresetPending': true,
    };
  }

  void _restoreSeasonProgramDrafts(Object? rawDrafts, {Object? manualEdit}) {
    if (rawDrafts is! List) return;
    _wsProgramError = null;
    if (isNew && !_persisted && manualEdit == false) return;
    final restored = [
      for (final item in rawDrafts)
        if (item is Map) SeasonPrayerDraft.fromDraftMap(Map<String, dynamic>.from(item)),
    ];
    _wsProgramDrafts = isNew && !_persisted
        ? reconcileRestoredSeasonDrafts(restored, _wsProgramInitial)
        : restored;
  }

  void _applyRestoredSeasonWorkspace(Map<String, dynamic>? ws) {
    if (!_isSeasonWorkspace || ws == null) return;
    _initializing = true;
    try {
      final manualEdit = ws['programManualEdit'];
      if (manualEdit is bool) {
        _wsProgramManualEdit = manualEdit;
      }
      _restoreSeasonProgramDrafts(ws['programDrafts'], manualEdit: manualEdit);
      final rawOptions = ws['options'];
      if (rawOptions is List) {
        _wsOptions = {
          for (final opt in rawOptions)
            if (opt is String && PresetOption.all.contains(opt)) opt,
        };
        _values['replacesRegular'] = _wsOptions.contains(PresetOption.replaceRegular);
      }
      final rawCustomized = ws['customized'];
      if (rawCustomized is List) {
        _wsCustomized
          ..clear()
          ..addAll(rawCustomized.whereType<String>().where(PresetOption.all.contains));
      }
      final liveUrl = ws['liveUrl'];
      if (liveUrl is String) {
        (_wsLiveUrl ??= _ctrl('')).text = liveUrl;
        _lastWsLiveUrlText = liveUrl;
        _wsLiveUrlError = null;
      }
      final blockedPending = ws['blockedPresetPending'];
      if (blockedPending is bool) {
        _wsBlockedPresetPending = blockedPending;
      }
    } finally {
      _initializing = false;
    }
  }

  void _setDraftSaveWarning(bool value) {
    if (_draftSaveWarning == value) return;
    if (mounted) {
      setState(() => _draftSaveWarning = value);
    } else {
      _draftSaveWarning = value;
    }
  }

  void _rekeyDraftToCreatedId(String newId) {
    final uid = _draftUid;
    final col = _draftCollection;
    if (uid == null || uid.isEmpty || col.isEmpty) return;
    _draftStore.clearDraft(uid, col, widget.docId);
    final values = collect();
    if (!isDraftEligible(collection: col, docId: newId, values: values)) {
      _draftStore.clearDraft(uid, col, newId);
      _setDraftSaveWarning(false);
      return;
    }
    final saved = _draftStore.saveDraft(
      uid: uid,
      collection: col,
      docId: newId,
      values: values,
      workspace: _collectSeasonWorkspaceDraft(),
    );
    _setDraftSaveWarning(!saved);
  }

  void _revalidatePendingDraft(Map<String, dynamic> docValues) {
    if (_pendingDraft == null) return;
    if (!isDraftEligible(collection: _draftCollection, docId: _draftDocId, values: docValues)) {
      _clearCurrentDraft();
    }
  }

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(kDraftDebounce, _flushDraftNow);
  }

  void _flushDraftNow() {
    if (!mounted || !_hasInitialValues || _saving) return;
    if (_pendingDraft != null) return;
    final uid = _draftUid;
    final col = _draftCollection;
    if (uid == null || uid.isEmpty || col.isEmpty) return;
    final docId = _draftDocId;
    if (!_dirty) {
      _draftStore.clearDraft(uid, col, docId);
      _setDraftSaveWarning(false);
      return;
    }
    final values = collect();
    if (!isDraftEligible(collection: col, docId: docId, values: values)) {
      _draftStore.clearDraft(uid, col, docId);
      _setDraftSaveWarning(false);
      return;
    }
    final saved = _draftStore.saveDraft(
      uid: uid,
      collection: col,
      docId: docId,
      values: values,
      workspace: _collectSeasonWorkspaceDraft(),
    );
    _setDraftSaveWarning(!saved);
  }

  void _clearCurrentDraft() {
    _draftTimer?.cancel();
    _pendingDraft = null;
    _draftSaveWarning = false;
    final uid = _draftUid;
    final col = _draftCollection;
    if (uid != null && uid.isNotEmpty && col.isNotEmpty) {
      _draftStore.clearDraft(uid, col, widget.docId);
      final docId = _draftDocId;
      if (docId != widget.docId) _draftStore.clearDraft(uid, col, docId);
    }
  }

  bool _restoreRekeyKeepState(Map<String, dynamic>? ws, Map<String, dynamic> baseline) {
    final oldKey = (ws?['rekeyKeepOldKey'] as String?)?.trim() ?? '';
    final destKey = (ws?['rekeyKeepDestKey'] as String?)?.trim() ?? '';
    if (oldKey.isEmpty || destKey.isEmpty) return false;
    if (oldKey != '${baseline['key'] ?? ''}'.trim()) return false;
    if (destKey != '${_values['key'] ?? ''}'.trim()) return false;
    _wsRekeyKeepOldKey = oldKey;
    _wsRekeyKeepDestKey = destKey;
    final draft = _draftSeason(collect());
    _wsProgramInitial = _scopedProgramsForKey(destKey, draft);
    _wsProgramLoadedKey = destKey;
    _wsProgramWindowStartsAt = draft.startsAt;
    _wsProgramWindowEndsAt = draft.endsAt;
    return true;
  }

  void _restorePendingDraft() {
    if (!mounted || _saving || _reverting || _actionGuard.isBusy) return;
    final draft = _pendingDraft;
    if (draft == null) return;
    if (!isDraftEligible(collection: _draftCollection, docId: _draftDocId, values: _initialValues)) {
      _clearCurrentDraft();
      setState(() {});
      return;
    }
    final baseline = Map<String, dynamic>.of(_initialValues);
    final rawTimeBefore = Map<String, String>.of(_rawInitialTimeText);
    final wsInitialOptionsBefore = Set<String>.of(_wsInitialOptions);
    final wsInitialLiveUrlBefore = _wsInitialLiveUrl;
    final wsProgramInitialBefore = List<SeasonPrayerDraft>.of(_wsProgramInitial);
    final merged = <String, dynamic>{...baseline, ...draft.values};
    _pendingDraft = null;
    _reloadFromData(merged);
    _initialValues = baseline;
    if (_isSeasonWorkspace) {
      _wsInitialOptions = wsInitialOptionsBefore;
      _wsInitialLiveUrl = wsInitialLiveUrlBefore;
      if ((!isNew || _persisted) &&
          !_restoreRekeyKeepState(draft.workspace, baseline) &&
          draft.workspace?['programDrafts'] is List) {
        _wsProgramInitial = wsProgramInitialBefore;
      }
      _applyRestoredSeasonWorkspace(draft.workspace);
    }
    _rawInitialTimeText
      ..clear()
      ..addAll(rawTimeBefore);
    if (isNew && !_persisted) {
      _setupAutoSlug();
      final slugText = _text['slug']?.text.trim() ?? '';
      final titleKey = _text.containsKey('nameAr')
          ? 'nameAr'
          : (_text.containsKey('titleAr') ? 'titleAr' : null);
      if (slugText.isNotEmpty && titleKey != null) {
        final auto = slugFromTitle(_text[titleKey]!.text.trim(), taken: widget.takenSlugs);
        if (slugText != auto) _slugEdited = true;
      }
    }
    setState(() => _dirty = _computeDirty);
    _syncPageScheduleBoundaryTimer();
    if (_dirty) _scheduleDraftSave();
  }

  void _discardPendingDraft() {
    _clearCurrentDraft();
    setState(() {});
    if (_dirty) _flushDraftNow();
  }

  FeatureSettings? _openedEffectiveFeatures;
  CustomLinkPreviewSource? _cachedPreviewSource;
  FeatureSettings? _cachedPreviewFeatures;
  DateTime? _cachedPreviewNowUtc;
  ResolvedCustomLinkPreview? _cachedLinkPreview;

  void _invalidateLinkPreviewCache() {
    _cachedPreviewSource = null;
    _cachedPreviewFeatures = null;
    _cachedPreviewNowUtc = null;
    _cachedLinkPreview = null;
  }

  ResolvedCustomLinkPreview? _currentLinkPreview() {
    final source = widget.linkPreviewSource;
    if (source == null) return null;
    final effective = _effectiveFeatures;
    final nowUtc = _wsNow().toUtc();
    final sameFeatures = _cachedPreviewFeatures != null &&
        _sameEffectiveRouteFlags(effective, _cachedPreviewFeatures!);
    final sameInstant = _cachedPreviewNowUtc != null &&
        (widget.now != null
            ? _cachedPreviewNowUtc == nowUtc
            : nowUtc.difference(_cachedPreviewNowUtc!).abs() < const Duration(milliseconds: 500));
    if (identical(_cachedPreviewSource, source) &&
        sameFeatures &&
        sameInstant &&
        _cachedLinkPreview != null) {
      return _cachedLinkPreview;
    }
    final resolved = source.resolve(features: effective, nowUtc: nowUtc);
    _cachedPreviewSource = source;
    _cachedPreviewFeatures = effective;
    _cachedPreviewNowUtc = nowUtc;
    _cachedLinkPreview = resolved;
    return resolved;
  }

  Set<String>? get _effectivePreviewPageSlugs => _currentLinkPreview()?.pageSlugs ?? widget.previewPageSlugs;

  Set<String>? get _effectivePreviewCategorySlugs =>
      _currentLinkPreview()?.categorySlugs ?? widget.previewCategorySlugs;

  void _bindFeaturesWatch() {
    _featuresSub?.cancel();
    _liveFeatures = widget.features;
    _openedEffectiveFeatures = widget.features.effectiveAt(_wsNow());
    _invalidateLinkPreviewCache();
    _featuresEventSeq++;
    _syncPresetBoundaryTimer();
    final repo = widget.repo;
    if (repo == null) return;
    _featuresSub = repo.watchDoc('settings/features').listen(
      (d) {
        if (!mounted) return;
        final next = FeatureSettings.fromMap(d?.data);
        if (!sameValue(_liveFeatures.toMap(), next.toMap()) ||
            !sameValue(_liveFeatures.seasonPreset?.toMap(), next.seasonPreset?.toMap())) {
          _featuresEventSeq++;
          setState(() {
            _liveFeatures = next;
            _invalidateLinkPreviewCache();
          });
          _syncPresetBoundaryTimer();
        }
      },
      onError: (_) {},
    );
  }

  late final SeasonPresetBoundaryTimer _presetBoundaryTimer = SeasonPresetBoundaryTimer(
    onBoundary: () {
      if (!mounted) return;
      setState(() => _invalidateLinkPreviewCache());
      _syncPresetBoundaryTimer();
    },
  );

  void _syncPresetBoundaryTimer() {
    _presetBoundaryTimer.sync(_liveFeatures.seasonPreset, _wsNow().toUtc());
  }

  late final SeasonPresetBoundaryTimer _pageScheduleBoundaryTimer = SeasonPresetBoundaryTimer(
    onBoundary: () {
      if (!mounted) return;
      setState(() {
        _lastCanCopyWhatsApp = _canCopyWhatsApp;
        _invalidateLinkPreviewCache();
      });
      _syncPageScheduleBoundaryTimer();
    },
  );

  void _syncPageScheduleBoundaryTimer() {
    if (widget.def?.name != 'pages') {
      _pageScheduleBoundaryTimer.cancel();
      return;
    }
    final nowUtc = _wsNow().toUtc();
    _pageScheduleBoundaryTimer.syncTarget(
      nextPageScheduleBoundaryUtc(collect(), nowUtc),
      nowUtc,
    );
  }

  Future<void> _loadRevision() async {
    final repo = widget.repo;
    final target = _revisionTarget;
    if (repo == null || target == null) return;
    final epoch = ++_revisionEpoch;
    try {
      final rev = await repo.getRevision(target.collection, target.docId);
      if (!mounted || epoch != _revisionEpoch) return;
      setState(() => _revision = rev);
    } catch (_) {
      // Best effort: revision load failure never blocks editing.
    }
  }

  AdminRevision? _buildCandidateRevision(
    Map<String, dynamic> baseline,
    Map<String, dynamic> data,
    Map<String, dynamic>? storedBeforeSave,
  ) {
    if (widget.def?.name == 'donations') return null;
    final repo = widget.repo;
    final revTarget = _revisionTarget;
    if (repo == null || revTarget == null) return null;
    try {
      final revisionBaseline = {
        ...baseline,
        for (final k in data.keys)
          if (!baseline.containsKey(k) && storedBeforeSave?.containsKey(k) == true) k: storedBeforeSave![k],
      };
      return buildRevisionPayload(
        revTarget.collection,
        revTarget.docId,
        revisionBaseline,
        data,
        savedBy: repo.actor,
      );
    } catch (_) {
      // Best effort: revision tracking never blocks saving the document.
      return null;
    }
  }

  void _onRemoteDoc(AdminDoc? latest) {
    if (!mounted || isNew) return;
    if (latest == null) {
      // Test fakes that do not mirror collection items in watchDoc emit null
      // on the initial snapshot; ignore that unless the doc had a timestamp or
      // was previously seen on this stream.
      if (!_sawRemoteSnapshot && _shown?.updatedAt == null) return;
      setState(() {
        _latestRemote = null;
        _remoteStale = true;
      });
      return;
    }
    _sawRemoteSnapshot = true;
    final changed = !sameTimestamp(latest.updatedAt, _shown?.updatedAt) ||
        (latest.updatedAt == null && _shown?.updatedAt == null && !sameValue(latest.data, _shown?.data));
    if (!changed) return;
    final echo = _shown != null && isEchoOfEditor(_shown!.data, latest.data, collectForEcho(stored: _shown!.data));
    if (!_dirty && !_saving || echo) {
      _shown = latest;
      if (!_saving) _loadedUpdatedAt = latest.updatedAt;
      _latestRemote = latest;
      if (!echo) {
        _revalidatePendingDraft(latest.data);
        _reloadFromData(latest.data, refreshRevision: true);
      } else if (_remoteStale) {
        setState(() => _remoteStale = false);
      }
      return;
    }
    setState(() {
      _latestRemote = latest;
      _remoteStale = true;
    });
  }

  void _reloadRemote() {
    final doc = _latestRemote;
    if (doc == null || isBusy) return;
    _shown = doc;
    _loadedUpdatedAt = doc.updatedAt;
    _revalidatePendingDraft(doc.data);
    _reloadFromData(doc.data, refreshRevision: true);
  }

  void _disposeFormControllers() {
    _resetEpoch++;
    _flushPendingUndoDispose(hideSnack: true);
    for (final c in _text.values) {
      c.dispose();
    }
    for (final rows in _rows.values) {
      for (final r in rows) {
        r.dispose();
      }
    }
    for (final list in _gallery.values) {
      for (final g in list) {
        g.alt.dispose();
      }
    }
    _text.clear();
    _values.clear();
    _rows.clear();
    _gallery.clear();
    _pending.clear();
    _processing = null;
    _showErrorSummary = false;
    _saveError = null;
  }

  void _reloadFromData(Map<String, dynamic> source, {bool refreshRevision = false}) {
    _disposeFormControllers();
    _wsLiveUrl?.dispose();
    _wsLiveUrl = null;
    _wsCustomized.clear();
    _wsOptions = {};
    _wsInitialOptions = {};
    _wsInitialLiveUrl = '';
    _lastWsLiveUrlText = '';
    _wsLiveUrlError = null;
    _wsProgramInitial = const [];
    _wsProgramDrafts = const [];
    _wsProgramLoadedKey = '';
    _wsProgramWindowStartsAt = null;
    _wsProgramWindowEndsAt = null;
    _wsProgramManualEdit = false;
    _wsBlockedPresetPending = false;
    _wsProgramError = null;
    _wsRekeyKeepOldKey = null;
    _wsRekeyKeepDestKey = null;
    _rawInitialTimeText.clear();
    _saveBaseline = null;
    _remoteStale = false;
    _initializing = true;
    try {
      final data = _prepareEditorData(source);
      for (final f in widget.fields) {
        _init(f, data[f.key]);
      }
      _setupLiturgyValidityListener();
      _initialValues = collect();
      if (widget.def?.name == 'liturgies') {
        for (final k in const ['validFrom', 'validUntil']) {
          if (data[k] != null) _initialValues[k] = parseDate(data[k]);
        }
      }
      for (final f in widget.fields) {
        if (f.type == FieldType.time && data[f.key] is String) {
          final raw = (data[f.key] as String).trim();
          _initialValues[f.key] = raw;
          _rawInitialTimeText[f.key] = raw;
        }
      }
      _initSeasonWorkspace(
        restoredReplacesRegular: data['replacesRegular'] is bool ? data['replacesRegular'] as bool : null,
      );
    } finally {
      _initializing = false;
    }
    setState(() => _dirty = false);
    _syncPageScheduleBoundaryTimer();
    if (refreshRevision && _persisted && widget.docExists && widget.repo != null && _revisionTarget != null) {
      _loadRevision();
    }
  }

  @override
  void didUpdateWidget(covariant DocEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.englishEnabled != widget.englishEnabled && _showErrorSummary) {
      _syncErrorSummaryAfterChange();
    }
    if (oldWidget.linkPreviewSource != widget.linkPreviewSource ||
        oldWidget.previewPageSlugs != widget.previewPageSlugs ||
        oldWidget.previewCategorySlugs != widget.previewCategorySlugs) {
      _invalidateLinkPreviewCache();
    }
    if (oldWidget.repo != widget.repo) {
      _otherPresetOwnerId = null;
      _otherPresetOwnerStream = null;
      _bindFeaturesWatch();
    } else if (widget.repo == null && oldWidget.features != widget.features) {
      _liveFeatures = widget.features;
      _openedEffectiveFeatures = widget.features.effectiveAt(_wsNow());
      _invalidateLinkPreviewCache();
      _syncPresetBoundaryTimer();
    } else if (oldWidget.now != widget.now) {
      _invalidateLinkPreviewCache();
      _syncPresetBoundaryTimer();
    }
    if (oldWidget.now != widget.now || oldWidget.def?.name != widget.def?.name) {
      _syncPageScheduleBoundaryTimer();
    }
  }

  void _setupAutoSlug() {
    _slugEdited = false;
    _syncingSlug = false;
    if (!isNew || _persisted) return;
    final slugCtrl = _text['slug'];
    if (slugCtrl == null) return;
    final titleKey = _text.containsKey('nameAr')
        ? 'nameAr'
        : (_text.containsKey('titleAr') ? 'titleAr' : null);
    if (titleKey == null) return;
    final titleCtrl = _text[titleKey]!;
    slugCtrl.addListener(() {
      if (!_syncingSlug) _slugEdited = true;
    });
    void sync() {
      if (!isNew || _persisted || _slugEdited) return;
      final rawTitle = titleCtrl.text.trim();
      final next = rawTitle.isEmpty ? '' : slugFromTitle(rawTitle, taken: widget.takenSlugs);
      if (slugCtrl.text != next) {
        _syncingSlug = true;
        slugCtrl.text = next;
        _syncingSlug = false;
      }
    }
    titleCtrl.addListener(sync);
    if (slugCtrl.text.trim().isEmpty && titleCtrl.text.trim().isNotEmpty) {
      sync();
    }
  }

  void _initSeasonWorkspace({bool? restoredReplacesRegular}) {
    if (!_isSeasonWorkspace) return;
    final key = '${_values['key'] ?? ''}';
    final existing = _liveFeatures.seasonPreset;
    final id = _effectiveDocId;
    final own = existing != null && id != null && existing.seasonId == id ? existing : null;
    if (isNew && !_persisted) {
      final theme = _liveFeatures.occasions.themeForSeason(key);
      _wsOptions = PresetRequest.workspaceDefaultsFor(key, seasonTheme: theme);
      if (restoredReplacesRegular != null) {
        _values['replacesRegular'] = restoredReplacesRegular;
        if (restoredReplacesRegular) {
          _wsOptions.add(PresetOption.replaceRegular);
        } else {
          _wsOptions.remove(PresetOption.replaceRegular);
        }
        _wsCustomized.add(PresetOption.replaceRegular);
      } else {
        _values['replacesRegular'] = _wsOptions.contains(PresetOption.replaceRegular);
      }
      _wsInitialLiveUrl = '';
    } else {
      final isInactiveDraft = _values['active'] != true && own == null;
      final defaults = isInactiveDraft
          ? PresetRequest.workspaceDefaultsFor(key, seasonTheme: _liveFeatures.occasions.themeForSeason(key))
          : const <String>{};
      _wsOptions = {
        ...defaults,
        if (own != null) ...own.options,
        if (_values['replacesRegular'] != false) PresetOption.replaceRegular,
      };
      if (_values['replacesRegular'] == false) _wsOptions.remove(PresetOption.replaceRegular);
      _wsInitialLiveUrl = own?.stagedLiveUrl ?? '';
      _wsCustomized.addAll(PresetOption.all);
    }
    _wsInitialOptions = Set.of(_wsOptions);
    _wsBlockedPresetPending = false;
    _wsLiveUrl?.dispose();
    _wsLiveUrl = _ctrl(_wsInitialLiveUrl);
    _lastWsLiveUrlText = _wsInitialLiveUrl;
    _wsLiveUrlError = null;
    _loadSeasonProgramDrafts(key);
  }

  List<SeasonPrayerDraft> _programsForKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return const [];
    final committed = _wsCommittedPrograms[trimmed];
    if (committed != null) return List<SeasonPrayerDraft>.of(committed);
    return [
      for (final d in widget.linkedServices)
        if (!isSoftDeleted(d.data) && d.data['seasonKey'] == trimmed) SeasonPrayerDraft.fromDoc(d.id, d.data),
    ]..sort((a, b) => a.order.compareTo(b.order));
  }

  List<SeasonPrayerDraft> _scopedProgramsForKey(String key, Season draft) => [
        for (final d in _programsForKey(key))
          if (isSeasonDraftInWindow(d, draft.startsAt, draft.endsAt)) d,
      ];

  void _rebindSeasonProgramForRekeyKeep({required String oldKey, required String destKey}) {
    _flushPendingUndoDispose(hideSnack: true);
    final trimmedOld = oldKey.trim();
    final trimmedDest = destKey.trim();
    final draft = _draftSeason(collect());
    final destBaseline = _scopedProgramsForKey(trimmedDest, draft);
    final stagedNew = [for (final d in _wsProgramDrafts) if (d.docId == null) d];
    _wsRekeyKeepOldKey = trimmedOld;
    _wsRekeyKeepDestKey = trimmedDest;
    _wsProgramInitial = destBaseline;
    _wsProgramDrafts = stagedNew.isEmpty ? List<SeasonPrayerDraft>.of(destBaseline) : reindexSeasonDrafts([...destBaseline, ...stagedNew]);
    _wsProgramLoadedKey = trimmedDest;
    _wsProgramWindowStartsAt = draft.startsAt;
    _wsProgramWindowEndsAt = draft.endsAt;
    _wsProgramError = null;
    if (stagedNew.isNotEmpty) _wsProgramManualEdit = true;
  }

  void _restoreOldProgramForMove(String oldKey) {
    _flushPendingUndoDispose(hideSnack: true);
    final trimmedOld = oldKey.trim();
    final draft = _draftSeason(collect());
    final oldBaseline = _scopedProgramsForKey(trimmedOld, draft);
    final stagedNew = [for (final d in _wsProgramDrafts) if (d.docId == null) d];
    _wsRekeyKeepOldKey = null;
    _wsRekeyKeepDestKey = null;
    _wsProgramInitial = oldBaseline;
    _wsProgramDrafts = stagedNew.isEmpty ? List<SeasonPrayerDraft>.of(oldBaseline) : reindexSeasonDrafts([...oldBaseline, ...stagedNew]);
    _wsProgramLoadedKey = trimmedOld;
    _wsProgramWindowStartsAt = draft.startsAt;
    _wsProgramWindowEndsAt = draft.endsAt;
    _wsProgramError = null;
    if (stagedNew.isNotEmpty) _wsProgramManualEdit = true;
  }

  void _revertRekeyKeepToOriginalKey(String originalKey) {
    _flushPendingUndoDispose(hideSnack: true);
    final stagedNew = [for (final d in _wsProgramDrafts) if (d.docId == null) d];
    _wsRekeyKeepOldKey = null;
    _wsRekeyKeepDestKey = null;
    _loadSeasonProgramDrafts(originalKey);
    if (stagedNew.isNotEmpty) {
      _wsProgramDrafts = reindexSeasonDrafts([..._wsProgramDrafts, ...stagedNew]);
      _wsProgramManualEdit = true;
    } else {
      _wsProgramManualEdit = false;
    }
  }

  bool _applySeasonKeyMoveChoice(
    ({bool moveServices, bool keptOldServices, String oldSeasonKey, String newSeasonKey, List<String> affectedServiceIds}) moveChoice,
  ) {
    if (!_isSeasonWorkspace) return false;
    final trimmedOld = moveChoice.oldSeasonKey.trim();
    final trimmedNew = moveChoice.newSeasonKey.trim();
    if (moveChoice.keptOldServices &&
        (_wsRekeyKeepOldKey != trimmedOld || _wsRekeyKeepDestKey != trimmedNew)) {
      setState(() => _rebindSeasonProgramForRekeyKeep(oldKey: trimmedOld, destKey: trimmedNew));
      _scheduleDraftSave();
      return true;
    }
    if (moveChoice.moveServices && _isRekeyKeepBound) {
      setState(() => _restoreOldProgramForMove(trimmedOld));
      _scheduleDraftSave();
      return true;
    }
    return false;
  }

  void _loadSeasonProgramDrafts(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      _wsProgramInitial = const [];
      _wsProgramDrafts = [];
      _wsProgramLoadedKey = '';
      _wsProgramWindowStartsAt = null;
      _wsProgramWindowEndsAt = null;
      _wsProgramError = null;
      return;
    }
    final draft = _draftSeason(collect());
    final allForKey = _programsForKey(trimmed);
    _wsProgramLoadedKey = trimmed;
    _wsProgramWindowStartsAt = draft.startsAt;
    _wsProgramWindowEndsAt = draft.endsAt;
    if (isNew && !_persisted && allForKey.isNotEmpty) {
      final source = latestSeasonProgramDrafts(allForKey);
      final res = rebaseSeasonDraftsToWindow(source, SeasonDateWindow(startsAt: draft.startsAt, endsAt: draft.endsAt, fallbackAnchor: _wsNow()));
      if (res.rebased) {
        _wsProgramInitial = const [];
        _wsProgramDrafts = List.of(res.items);
        _wsProgramError = null;
        return;
      }
    }
    final loaded = [
      for (final d in allForKey)
        if (isSeasonDraftInWindow(d, draft.startsAt, draft.endsAt)) d,
    ];
    _wsProgramInitial = loaded;
    _wsProgramDrafts = List.of(loaded);
    _wsProgramError = null;
  }

  bool _syncAutoSeasonProgramDates() {
    if (!_isSeasonWorkspace) return false;
    if (isNew && !_persisted) {
      if (_wsProgramManualEdit) return false;
      final key = '${_values['key'] ?? ''}'.trim();
      if (key.isEmpty) return false;
      _loadSeasonProgramDrafts(key);
      return true;
    }
    final rawStartsAt = (_text['startsAt']?.text ?? '').trim();
    final rawEndsAt = (_text['endsAt']?.text ?? '').trim();
    final draft = _draftSeason(collect());
    if ((rawStartsAt.isNotEmpty && draft.startsAt == null) || (rawEndsAt.isNotEmpty && draft.endsAt == null)) {
      return false;
    }
    if (draft.startsAt == _wsProgramWindowStartsAt && draft.endsAt == _wsProgramWindowEndsAt) return false;
    final initialKey = '${_initialValues['key'] ?? ''}'.trim();
    final sourceKey = _isRekeyKeepBound
        ? _wsRekeyKeepDestKey!
        : (initialKey.isNotEmpty ? initialKey : draft.key.trim());
    if (sourceKey.isEmpty) return false;
    final reconciled = reconcileSeasonProgramWindow(
      allCandidates: _programsForKey(sourceKey),
      previousInitial: _wsProgramInitial,
      currentDrafts: _wsProgramDrafts,
      window: SeasonDateWindow(startsAt: draft.startsAt, endsAt: draft.endsAt),
    );
    _wsProgramInitial = reconciled.initial;
    _wsProgramDrafts = reconciled.current;
    _wsProgramWindowStartsAt = draft.startsAt;
    _wsProgramWindowEndsAt = draft.endsAt;
    return true;
  }

  List<Liturgy> _effectivePrayerCandidates(String key, {bool useStagedProgram = true}) {
    if (!_isSeasonWorkspace || !useStagedProgram) {
      final trimmed = key.trim();
      final committed = _wsCommittedPrograms[trimmed];
      if (committed != null) {
        final sampleIds = {for (final s in widget.linkedServices) if (s.data['sample'] == true) s.id};
        return [
          for (var i = 0; i < committed.length; i++)
            Liturgy.fromMap(committed[i].docId ?? committed[i].uid, {
              ...committed[i].toFirestoreMap(SeasonWriteContext(seasonKey: trimmed, order: (i + 1) * 10, isCreate: committed[i].docId == null)),
              if (committed[i].sample || sampleIds.contains(committed[i].docId)) 'sample': true,
            }),
        ];
      }
      return [for (final s in widget.linkedServices) if (!isSoftDeleted(s.data)) Liturgy.fromMap(s.id, s.data)];
    }
    final sampleIds = {for (final s in widget.linkedServices) if (s.data['sample'] == true) s.id};
    return [for (var i = 0; i < _wsProgramDrafts.length; i++) Liturgy.fromMap(_wsProgramDrafts[i].docId ?? _wsProgramDrafts[i].uid, {..._wsProgramDrafts[i].toFirestoreMap(SeasonWriteContext(seasonKey: key, order: (i + 1) * 10, isCreate: _wsProgramDrafts[i].docId == null)), if (_wsProgramDrafts[i].sample || sampleIds.contains(_wsProgramDrafts[i].docId)) 'sample': true})];
  }

  List<AdminDoc> _stagedSeasonServices(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      return [for (final d in widget.linkedServices) if (!isSoftDeleted(d.data)) d];
    }
    final keyChanged = _persisted && trimmed != '${_initialValues['key'] ?? ''}'.trim();
    final programIds = {for (final p in [..._wsProgramInitial, ..._wsProgramDrafts]) if (p.docId != null) p.docId!};
    final sampleIds = {for (final s in widget.linkedServices) if (s.data['sample'] == true) s.id};
    bool replacedByDraft(AdminDoc d) =>
        d.data['seasonKey'] == trimmed && (!keyChanged || _isRekeyKeepBound || programIds.contains(d.id));
    return [
      for (final d in widget.linkedServices) if (!isSoftDeleted(d.data) && !replacedByDraft(d)) d,
      for (var i = 0; i < _wsProgramDrafts.length; i++)
        AdminDoc(
          _wsProgramDrafts[i].docId ?? _wsProgramDrafts[i].uid,
          {
            ..._wsProgramDrafts[i].toFirestoreMap(
              SeasonWriteContext(seasonKey: trimmed, order: (i + 1) * 10, isCreate: _wsProgramDrafts[i].docId == null),
            ),
            if (_wsProgramDrafts[i].sample || sampleIds.contains(_wsProgramDrafts[i].docId)) 'sample': true,
          },
        ),
    ];
  }

  void _recordCommittedSeasonProgram({
    required String committedKey,
    required List<SeasonPrayerDraft> committed,
    required SeasonDateWindow window,
    String? movedFromKey,
  }) {
    final touchedIds = {
      for (final p in _wsProgramInitial) if (p.docId != null) p.docId!,
      for (final p in committed) if (p.docId != null) p.docId!,
    };
    final preservedDest = committedKey.isEmpty
        ? const <SeasonPrayerDraft>[]
        : [for (final p in _programsForKey(committedKey)) if (p.docId == null || !touchedIds.contains(p.docId)) p];
    final fullCommitted = [...preservedDest, ...committed];
    final scoped = [
      for (final p in fullCommitted)
        if (isSeasonDraftInWindow(p, window.startsAt, window.endsAt)) p,
    ];
    _wsProgramInitial = scoped;
    _wsProgramDrafts = List.of(scoped);
    _wsProgramLoadedKey = committedKey;
    _wsProgramWindowStartsAt = window.startsAt;
    _wsProgramWindowEndsAt = window.endsAt;
    if (committedKey.isNotEmpty) _wsCommittedPrograms[committedKey] = fullCommitted;
    final oldKey = movedFromKey?.trim() ?? '';
    if (oldKey.isNotEmpty && oldKey != committedKey) {
      _wsCommittedPrograms[oldKey] = [
        for (final p in _programsForKey(oldKey))
          if (p.docId == null || !touchedIds.contains(p.docId)) p,
      ];
    }
  }

  void _applySeasonWorkspaceDefaults(String key) {
    final trimmed = key.trim();
    if (_wsRekeyKeepOldKey != null) {
      if (trimmed == _wsRekeyKeepOldKey) {
        _revertRekeyKeepToOriginalKey(trimmed);
      } else if (trimmed != _wsRekeyKeepDestKey) {
        _rebindSeasonProgramForRekeyKeep(oldKey: _wsRekeyKeepOldKey!, destKey: trimmed);
      }
    } else if (isNew && !_persisted && !_wsProgramManualEdit) {
      _loadSeasonProgramDrafts(key);
    }
    final defaults = PresetRequest.workspaceDefaultsFor(key, seasonTheme: _liveFeatures.occasions.themeForSeason(key));
    for (final opt in const [
      PresetOption.replaceRegular,
      PresetOption.hideMeetings,
      PresetOption.weddingOff,
      PresetOption.heroMotionOff,
      PresetOption.theme,
    ]) {
      if (_wsCustomized.contains(opt)) continue;
      if (defaults.contains(opt)) {
        _wsOptions.add(opt);
      } else {
        _wsOptions.remove(opt);
      }
      if (opt == PresetOption.replaceRegular) _values['replacesRegular'] = defaults.contains(opt);
    }
  }

  Season _draftSeason(Map<String, dynamic> data, {String? id}) =>
      Season.fromMap(id ?? _effectiveDocId ?? 'draft', data);

  PresetRequest _workspaceRequest(Map<String, dynamic> data) {
    final live = _wsLiveUrl?.text.trim() ?? '';
    final pdf = '${data['attachmentUrl'] ?? ''}'.trim();
    return PresetRequest(
      options: {..._wsOptions, if (live.isNotEmpty) PresetOption.live, if (pdf.isNotEmpty) PresetOption.pdf},
      liveUrl: live,
      attachmentUrl: pdf,
      attachmentLabelAr: '${data['attachmentLabelAr'] ?? ''}'.trim(),
      attachmentLabelEn: '${data['attachmentLabelEn'] ?? ''}'.trim(),
    );
  }

  List<Liturgy> _moveLiveEndCandidates(String key) {
    final trimmed = key.trim();
    final staged = _effectivePrayerCandidates(trimmed, useStagedProgram: true);
    final stagedIds = {for (final l in staged) l.id};
    final existingDest = [
      for (final l in _effectivePrayerCandidates(trimmed, useStagedProgram: false))
        if (l.seasonKey == trimmed && !stagedIds.contains(l.id)) l,
    ];
    return [...existingDest, ...staged];
  }

  DateTime? _workspaceLiveEnd(
    Season season, {
    bool useStagedProgram = true,
    bool includeExistingDestinationServices = false,
  }) {
    if ((_wsLiveUrl?.text.trim() ?? '').isEmpty) return null;
    final liturgies = !useStagedProgram
        ? _effectivePrayerCandidates(season.key, useStagedProgram: false)
        : includeExistingDestinationServices
            ? _moveLiveEndCandidates(season.key)
            : [for (final d in _stagedSeasonServices(season.key)) Liturgy.fromMap(d.id, d.data)];
    return presetLiveEnd(season: season, liturgies: liturgies, now: _wsNow());
  }

  Future<void> _restoreSeasonPreset() => _actionGuard.runExclusive(() async {
        final id = _effectiveDocId;
        if (id == null || widget.repo == null || _saving) return;
        _flushPendingUndoDispose(hideSnack: true);
        final preset = _liveFeatures.seasonPreset;
        final isStaged = preset != null && preset.seasonId == id && preset.isStaged;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('ws-restore-preset-dialog'),
            title: Text(ctx.tr(isStaged ? 'wsClearStagedPresetConfirmTitle' : 'presetRestoreConfirmTitle')),
            content: Text(ctx.tr(isStaged ? 'wsClearStagedPresetConfirmBody' : 'wsRestoreConfirmBody')),
            actions: [
              TextButton(
                key: const Key('ws-restore-preset-cancel'),
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.tr('cancel')),
              ),
              FilledButton(
                key: const Key('ws-restore-preset-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.tr(isStaged ? 'wsClearStagedPreset' : 'presetRestore')),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        final isAr = context.isAr;
        setState(() {
          _saving = true;
          _saveError = null;
        });
        _notifyBusyIfChanged();
        try {
          final res = await restoreSeasonWorkspacePresetFresh(widget.repo!, id, previousUpdatedAt: _loadedUpdatedAt);
          final restored = res.restoredSeason;
          if (!mounted) return;
          _initializing = true;
          try {
            if (restored.containsKey('active')) {
              _values['active'] = restored['active'] == true;
            }
            if (restored.containsKey('replacesRegular')) {
              _values['replacesRegular'] = restored['replacesRegular'] == true;
            }
            for (final k in const ['attachmentUrl', 'attachmentLabelAr', 'attachmentLabelEn']) {
              if (restored.containsKey(k)) {
                final v = '${restored[k] ?? ''}';
                final ctrl = _text[k];
                if (ctrl != null) {
                  ctrl.text = v;
                } else {
                  _text[k] = _ctrl(v);
                }
              }
            }
            if (restored.isNotEmpty) {
              _initialValues = {
                ..._initialValues,
                for (final e in restored.entries) e.key: e.value,
              };
              if (_shown != null) {
                _shown = AdminDoc(_shown!.id, {
                  ..._shown!.data,
                  ...restored,
                  if (!res.mismatched && res.updatedAt != null) 'updatedAt': res.updatedAt,
                });
              }
            }
            if (!res.mismatched && res.updatedAt != null) _loadedUpdatedAt = res.updatedAt;
            _wsOptions = {
              if (_values['replacesRegular'] == true) PresetOption.replaceRegular,
            };
            _wsInitialOptions = Set.of(_wsOptions);
            _wsBlockedPresetPending = false;
            _wsLiveUrl?.clear();
            _wsInitialLiveUrl = '';
            _lastWsLiveUrlText = '';
            _wsLiveUrlError = null;
          } finally {
            _initializing = false;
          }
          setState(() => _dirty = _computeDirty);
          if (!_dirty) widget.onClean?.call();
          messenger?.showSnackBar(SnackBar(content: Text(context.tr('saved'))));
        } catch (e) {
          if (!mounted) return;
          final errText = context.tr('saveFailed', {'e': formatAdminError(e, isAr: isAr)});
          messenger?.showSnackBar(SnackBar(content: Text(errText)));
          setState(() => _saveError = errText);
        } finally {
          if (mounted) {
            setState(() => _saving = false);
            _notifyBusyIfChanged();
          }
        }
      });

  Future<void> _openSeasonProgramWhatsAppShare() => _actionGuard.runExclusive(() async {
        final now = _wsNow();
        final latest = collect();
        final latestDraft = _draftSeason(latest);
        final key = latestDraft.key.trim();
        final rawSeasonItems = _isSeasonWorkspace
            ? _wsProgramDrafts
            : key.isEmpty
                ? const <SeasonPrayerDraft>[]
                : ([
                    for (final d in widget.linkedServices)
                      if (!isSoftDeleted(d.data) && d.data['seasonKey'] == key)
                        SeasonPrayerDraft.fromDoc(d.id, d.data),
                  ]..sort((a, b) => a.order.compareTo(b.order)));
        final seasonItems = [
          for (final item in rawSeasonItems)
            if (isSeasonDraftInWindow(item, latestDraft.startsAt, latestDraft.endsAt)) item,
        ];
        final effectiveFeatures = _effectiveFeatures;
        final warnings = adminDocShareWarnings(
          context,
          (
            collection: 'seasons',
            data: latest,
            features: effectiveFeatures,
            nowCairo: now,
            unsaved: _dirty || !_initialSaveCompleted,
            isHiddenOverride: null,
            categoryHasContent: null,
          ),
        );
        await showAdminWhatsAppShareSheet(
          context,
          features: effectiveFeatures,
          seasonHeader: SeasonWhatsAppHeader(
            nameAr: latestDraft.nameAr,
            nameEn: latestDraft.nameEn,
            startsAt: latestDraft.startsAt,
            endsAt: latestDraft.endsAt,
            summaryAr: '${latest['summaryAr'] ?? ''}',
            summaryEn: '${latest['summaryEn'] ?? ''}',
            speakerAr: latestDraft.program.speakerAr,
            speakerEn: latestDraft.program.speakerEn,
            topicAr: latestDraft.program.topicAr,
            topicEn: latestDraft.program.topicEn,
          ),
          seasonItems: seasonItems,
          now: now,
          options: AdminWhatsAppShareOptions(warnings: warnings),
        );
      });

  void _removeSeasonPrayerRow(int index) {
    if (index < 0 || index >= _wsProgramDrafts.length) return;
    final prevDrafts = List<SeasonPrayerDraft>.of(_wsProgramDrafts);
    final prevManualEdit = _wsProgramManualEdit;
    final prevError = _wsProgramError;
    final nextDrafts = reindexSeasonDrafts(List<SeasonPrayerDraft>.of(_wsProgramDrafts)..removeAt(index));
    setState(() {
      _wsProgramManualEdit = true;
      _wsProgramDrafts = nextDrafts;
      _wsProgramError = null;
      _markFieldEdited(syncErrorSummary: true);
    });
    _showRemovalUndoSnack(
      message: context.tr('spPrayerRemovedUndo'),
      onUndo: () => setState(() {
        _wsProgramManualEdit = prevManualEdit;
        _wsProgramDrafts = prevDrafts;
        _wsProgramError = prevError;
        _markFieldEdited(syncErrorSummary: true);
      }),
      onDispose: () {},
    );
  }

  Widget _buildSeasonProgramPanel(BuildContext context) {
    final collected = collect();
    final draft = _draftSeason(collected);
    final rekeyKeepNotice = _isRekeyKeepBound
        ? context.tr('spRekeyKeepBanner', {
            'old': choiceLabel(context, _wsRekeyKeepOldKey!),
            'new': choiceLabel(context, _wsRekeyKeepDestKey!),
          })
        : null;
    return SeasonProgramPanel(
      key: ValueKey('ws-program-panel-$_resetEpoch'),
      seasonKey: draft.key, startsAt: draft.startsAt, endsAt: draft.endsAt, now: _wsNow(),
      items: _wsProgramDrafts, busy: _saving || _reverting || _actionGuard.isBusy,
      errorText: _wsProgramError, rekeyKeepNotice: rekeyKeepNotice,
      onChanged: (next) {
        _flushPendingUndoDispose(hideSnack: true);
        setState(() {
          _wsProgramManualEdit = true;
          _wsProgramDrafts = next;
          _wsProgramError = null;
          _markFieldEdited();
        });
      },
      onRemoveRow: _removeSeasonPrayerRow,
      onShareWhatsApp: _openSeasonProgramWhatsAppShare,
    );
  }

  Future<void> _clearOrphanedSeasonPreset(String orphanedSeasonId) => _actionGuard.runExclusive(() async {
        final repo = widget.repo;
        if (repo == null) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        final isAr = context.isAr;
        final clearedMsg = context.tr('seasonOrphanCleared');
        final failedTpl = context.tr('saveFailed', {'e': '{e}'});
        setState(() {
          _saving = true;
          _saveError = null;
        });
        _notifyBusyIfChanged();
        try {
          final cleared = await clearOrphanedSeasonPreset(repo, orphanedSeasonId);
          if (!mounted) return;
          if (cleared) {
            messenger?.showSnackBar(SnackBar(content: Text(clearedMsg)));
          }
        } catch (e) {
          if (!mounted) return;
          final errText = failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr));
          messenger?.showSnackBar(SnackBar(content: Text(errText)));
          setState(() => _saveError = errText);
        } finally {
          if (mounted) {
            setState(() => _saving = false);
            _notifyBusyIfChanged();
          }
        }
      });

  void _retryOtherPresetOwner(String seasonId) {
    final repo = widget.repo;
    if (repo == null) return;
    setState(() {
      _otherPresetOwnerId = seasonId;
      _otherPresetOwnerStream = repo.watchDoc('seasons/$seasonId');
    });
  }

  Widget _buildSeasonBehaviorPanel(BuildContext context) {
    final preset = _liveFeatures.seasonPreset;
    final now = _wsNow();
    final otherActive = preset != null && preset.seasonId != _effectiveDocId && !preset.expiredAt(now);
    if (!otherActive || widget.repo == null) {
      _otherPresetOwnerId = null;
      _otherPresetOwnerStream = null;
      return _seasonBehaviorPanelWidget(context);
    }
    if (_otherPresetOwnerId != preset.seasonId) {
      _otherPresetOwnerId = preset.seasonId;
      _otherPresetOwnerStream = widget.repo!.watchDoc('seasons/${preset.seasonId}');
    }
    return StreamBuilder<AdminDoc?>(
      key: ObjectKey(_otherPresetOwnerStream),
      stream: _otherPresetOwnerStream,
      builder: (ctx, snap) {
        final hasError = snap.hasError;
        final settled = snap.connectionState == ConnectionState.active || snap.connectionState == ConnectionState.done;
        final otherOrphaned = !hasError && settled && (snap.data == null || isSoftDeleted(snap.data!.data));
        return _seasonBehaviorPanelWidget(
          ctx,
          orphanedSeasonId: otherOrphaned ? preset.seasonId : null,
          retryOwnerSeasonId: hasError ? preset.seasonId : null,
        );
      },
    );
  }

  Widget _seasonBehaviorPanelWidget(
    BuildContext context, {
    String? orphanedSeasonId,
    String? retryOwnerSeasonId,
  }) {
    final key = '${_values['key'] ?? ''}';
    return SeasonBehaviorPanel(
      config: SeasonBehaviorConfig(
        seasonKey: key,
        seasonId: _effectiveDocId,
        active: _values['active'] == true,
        options: _wsOptions,
        features: _liveFeatures,
        now: _wsNow(),
        linkedServiceCount: _wsProgramDrafts.where((d) => d.visible).length,
        pdfUrlController: _text['attachmentUrl'] ??= _ctrl(''),
        liveUrlController: _wsLiveUrl ??= _ctrl(''),
        busy: _saving || _reverting || _actionGuard.isBusy,
        otherPresetOrphaned: orphanedSeasonId != null,
        otherPresetOwnerError: retryOwnerSeasonId != null,
        liveUrlError: _wsLiveUrlError,
      ),
      onToggle: (opt, val) => setState(() {
        _wsCustomized.add(opt);
        if (val) {
          _wsOptions.add(opt);
        } else {
          _wsOptions.remove(opt);
        }
        if (opt == PresetOption.replaceRegular) _values['replacesRegular'] = val;
        _markFieldEdited();
      }),
      onRestorePreset: _restoreSeasonPreset,
      onClearOrphanedPreset: orphanedSeasonId == null ? null : () => _clearOrphanedSeasonPreset(orphanedSeasonId),
      onRetryOtherPresetOwner: retryOwnerSeasonId == null ? null : () => _retryOtherPresetOwner(retryOwnerSeasonId),
      onManageSchedule: () => openSeasonWorkspaceSchedule(context, widget.repo!),
      onPreviewVisitor: () {
        final data = collect();
        final draft = _draftSeason(data);
        showSeasonWorkspacePreview(
          context,
          draftSeason: draft,
          existingSeasons: widget.existingDocs,
          linkedServices: _stagedSeasonServices(draft.key),
          features: _liveFeatures,
          request: _workspaceRequest(data),
          liveEnd: _workspaceLiveEnd(draft),
          now: _wsNow(),
          existingPresetOrphaned: orphanedSeasonId != null,
        );
      },
    );
  }

  void _init(FieldDef f, Object? v) {
    switch (f.type) {
      case FieldType.text:
      case FieldType.multiline:
      case FieldType.time:
      case FieldType.integer:
      case FieldType.decimal:
      case FieldType.looseDate:
      case FieldType.url:
      case FieldType.phone:
        _text[f.key] = _ctrl(v?.toString() ?? '');
      case FieldType.dateTime:
        _text[f.key] = _ctrl(v is DateTime ? fmtDateTime(v) : (v is String ? v : ''));
      case FieldType.date:
        _text[f.key] = _ctrl(v is DateTime ? fmtDate(v) : (v is String ? v : ''));
      case FieldType.boolean:
        _values[f.key] = v is bool ? v : (isNew ? f.newBool : f.missingBool);
      case FieldType.weekday:
        _values[f.key] = v is int ? v : null;
      case FieldType.weekdays:
        _values[f.key] = <int>{...((v as List?) ?? const []).whereType<int>()};
      case FieldType.choices:
        _values[f.key] = <String>{
          for (final o in (v is List ? v : f.defaultValues))
            if (o is String && f.options.contains(o)) o,
        };
      case FieldType.dateList:
        _values[f.key] = <String>{
          for (final o in (v is List ? v : const []))
            if (o is String && isValidDate(o)) o,
        };
      case FieldType.choice:
        _values[f.key] = (v == null || v.toString().isEmpty)
            ? (f.nullableChoice ? null : (f.defaultOption ?? (f.options.isNotEmpty ? f.options.first : null)))
            : v.toString();
      case FieldType.objectList:
        _rows[f.key] = [
          for (final r in (v is List ? v : const []))
            if (r is Map)
              _Row.from(f.subFields, r, _markDirty)
            else if (f.encodedRows && r is String)
              _Row.from(f.subFields, _decodeRow(f, r), _markDirty),
        ];
        if (f.collapsibleRows) {
          final rList = _rows[f.key]!;
          if (rList.isNotEmpty) {
            final donationIdx = rList.indexWhere((r) => _blockTypeOf(r) == BlockTypes.donation);
            _expandedRow[f.key] = donationIdx >= 0 ? donationIdx : 0;
          } else {
            _expandedRow[f.key] = null;
          }
        }
      case FieldType.image:
        final img = MediaImage.fromMap(v);
        // A stored image whose link is not usable any more (e.g. an old doc):
        // keep the raw map so the save is blocked with a clear error instead
        // of dropping the image silently. No data is changed; the doc is only
        // fixed when the admin picks a new link or removes the image.
        _values[f.key] = img?.toMap() ??
            (v is Map && v['url'] is String && (v['url'] as String).trim().isNotEmpty ? Map<String, dynamic>.from(v) : null);
        _text[f.key] = _ctrl(img?.alt ?? (v is Map && v['alt'] is String ? v['alt'] as String : ''));
      case FieldType.imageList:
        _gallery[f.key] = [
          for (final e in (v is List ? v : const []))
            if (MediaImage.fromMap(e) case final MediaImage img) _GalleryEntry(img, null, _ctrl(img.alt)),
        ];
    }
  }

  static const _rowSep = '\u001f';

  /// [FieldDef.encodedRows]: sub-field values in order, joined by U+001F.
  static String _encodeRow(FieldDef f, Map<String, dynamic> row) {
    if (f.key == 'blocks' && row['type'] == BlockTypes.image && row['imageUrl'] is String) {
      row = {...row, 'imageUrl': normalizeMediaUrlForStorage(row['imageUrl'] as String)};
    }
    return encodeRowFields(f, row, _rowSep);
  }

  static Map<String, dynamic> _decodeRow(FieldDef f, String s) {
    final parts = s.split(_rowSep);
    final seen = <String>{};
    final storageKeys = <String>[
      for (final sf in f.subFields)
        if (seen.add(sf.effectiveStorageKey)) sf.effectiveStorageKey,
    ];
    final map = {for (var i = 0; i < storageKeys.length; i++) storageKeys[i]: i < parts.length ? parts[i] : ''};
    if (f.key == 'dayEvents') {
      final id = map['id']?.toString().trim() ?? '';
      if (id.isEmpty) {
        final d = map['date']?.toString().trim() ?? '';
        final st = map['start']?.toString().trim() ?? '';
        final t = map['titleAr']?.toString().trim() ?? '';
        map['id'] = DayEvent.computeHashId(d, st, t);
      }
    }
    return map;
  }

  TextEditingController _ctrl(String text) => TextEditingController(text: text)..addListener(_markDirty);

  void _clearPendingErrorFocus() {
    _errorFocusTimer?.cancel();
    _errorFocusTimer = null;
    _pendingErrorFocus = null;
    _pendingFocusSteps = 0;
  }

  bool get _seasonProgramDirty => _isSeasonWorkspace && hasSeasonProgramChanges(_wsProgramInitial, _wsProgramDrafts);

  bool get _hasPendingBlockedPreset {
    if (!_wsBlockedPresetPending || !_isSeasonWorkspace) return false;
    final data = collect();
    if (data['active'] != true) return false;
    final theme = _liveFeatures.occasions.themeForSeason('${data['key'] ?? ''}');
    return hasStagedWorkspaceOptions(_workspaceRequest(data), seasonTheme: theme);
  }

  bool get _seasonWorkspaceDirty {
    if (!_isSeasonWorkspace) return false;
    final live = _wsLiveUrl?.text.trim() ?? '';
    return _seasonProgramDirty ||
        _hasPendingBlockedPreset ||
        _wsOptions.length != _wsInitialOptions.length ||
        !_wsOptions.containsAll(_wsInitialOptions) ||
        live != _wsInitialLiveUrl;
  }

  bool _shouldCommitSeasonWorkspace(Map<String, dynamic> payload, {bool moveServices = false}) =>
      _isSeasonWorkspace &&
      (isNew ||
          moveServices ||
          _seasonWorkspaceDirty ||
          payload.containsKey('active') ||
          _liveFeatures.seasonPreset?.seasonId == _effectiveDocId);

  bool get _computeDirty =>
      _hasPendingUploads || _seasonWorkspaceDirty || (_hasInitialValues && changedFields(_initialValues, collect()).isNotEmpty);

  void _markDirty() {
    if (!_initializing) _clearPendingErrorFocus();
    if (_initializing || !mounted) return;
    if (widget.def?.name == 'facilities') {
      _facilityDraftTick.value++;
    }
    var programChanged = false;
    if (widget.def?.name == 'seasons') {
      programChanged = _syncAutoSeasonProgramDates();
      _seasonDraftTick.value++;
    }
    final curLiveUrl = _wsLiveUrl?.text ?? '';
    final liveUrlChanged = curLiveUrl != _lastWsLiveUrlText;
    if (liveUrlChanged) _lastWsLiveUrlText = curLiveUrl;
    final clearLiveUrlErr = liveUrlChanged && _wsLiveUrlError != null;
    final nextDirty = _computeDirty;
    if (widget.def?.name == 'pages') {
      _syncPageScheduleBoundaryTimer();
    }
    final nextCanCopy = _canCopyWhatsApp;
    if (nextDirty != _dirty ||
        nextCanCopy != _lastCanCopyWhatsApp ||
        _showErrorSummary ||
        _saveError != null ||
        clearLiveUrlErr ||
        programChanged) {
      if (_saveError != null) {
        ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      }
      final becameClean = _dirty && !nextDirty;
      setState(() {
        _dirty = nextDirty;
        _lastCanCopyWhatsApp = nextCanCopy;
        _saveError = null;
        if (clearLiveUrlErr) _wsLiveUrlError = null;
        if (_showErrorSummary && _collectErrors().isEmpty) {
          _showErrorSummary = false;
        }
      });
      if (becameClean && !_saving) {
        widget.onClean?.call();
      }
    }
    _scheduleDraftSave();
  }

  void _markFieldEdited({bool syncErrorSummary = false}) {
    _dirty = _computeDirty;
    _saveError = null;
    if (syncErrorSummary) _syncErrorSummaryAfterChange();
  }

  void _syncErrorSummaryAfterChange() {
    if (_showErrorSummary && _collectErrors().isEmpty) {
      _showErrorSummary = false;
    }
  }

  @override
  void dispose() {
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    _flushPendingUndoDispose();
    _remoteSub?.cancel();
    _featuresSub?.cancel();
    _presetBoundaryTimer.cancel();
    _pageScheduleBoundaryTimer.cancel();
    _errorFocusTimer?.cancel();
    _draftTimer?.cancel();
    _removeDraftFlush?.call();
    _removeDraftFlush = null;
    _scroll.dispose();
    for (final c in _text.values) {
      c.dispose();
    }
    for (final n in _focusNodes.values) {
      n.dispose();
    }
    for (final rows in _rows.values) {
      for (final r in rows) {
        r.dispose();
      }
    }
    for (final list in _gallery.values) {
      for (final g in list) {
        g.alt.dispose();
      }
    }
    for (final c in _groupCtl.values) {
      c.dispose();
    }
    _advancedCtl.dispose();
    _facilityDraftTick.dispose();
    _seasonDraftTick.dispose();
    _wsLiveUrl?.dispose();
    super.dispose();
  }

  String? _assistantQuotaError(FieldDef f, String? raw) {
    if (f.key != 'perDaySeason' || !widget.isOwner) return null;
    final season = parseFieldValue(f, raw ?? '');
    if (season is! int) return null;
    final perDayRaw = (_text['perDay']?.text ?? '').trim();
    final daily = perDayRaw.isEmpty ? AssistantLimits.perDayDefault : int.tryParse(normalizeDigits(perDayRaw));
    if (daily == null || season > daily) return null;
    return context.tr('assistantSeasonQuotaMustExceedDaily');
  }

  void _revalidateAssistantQuota() {
    if ((_text['perDaySeason']?.text ?? '').trim().isNotEmpty) {
      _formKey.currentState?.validate();
    }
  }

  String? _validate(FieldDef f, String? raw) {
    final err = validateFieldValue(f, raw);
    if (err != null) {
      return err == 'tooManyLines' ? context.tr(err, {'m': '${f.maxLines}'}) : context.tr(err);
    }
    return _assistantQuotaError(f, raw);
  }

  /// Collected document with [DocEditor.transformSaveData] applied against
  /// [stored] (defaults to `_shown?.data ?? widget.data`), so echo detection
  /// matches side-effect keys written by a save transform.
  Map<String, dynamic> collectForEcho({Map<String, dynamic>? stored}) {
    final data = collect();
    return widget.transformSaveData?.call(data, stored ?? _shown?.data ?? widget.data) ?? data;
  }

  /// Collected document (visible for tests).
  Map<String, dynamic> collect() {
    final out = <String, dynamic>{};
    for (final f in widget.fields) {
      if (f.ownerOnly && !widget.isOwner) {
        if (_hasInitialValues && _initialValues.containsKey(f.key)) {
          out[f.key] = _initialValues[f.key];
        }
        continue;
      }
      if (_isRegularLiturgyValidityHidden(f, _values)) {
        out[f.key] = null;
        continue;
      }
      if (f.showWhen != null && !f.showWhen!.value.contains(_values[f.showWhen!.key]) && !f.preserveWhenHidden) {
        if (f.key == 'categoryId') {
          out[f.key] = _values['categoryId'] ?? '';
        } else {
          out[f.key] = f.type == FieldType.choice ? '' : null;
        }
        continue;
      }
      if (_hasInitialValues && !widget.englishEnabled && f.lang == 'en' && !f.showWhenEnglishOff) {
        out[f.key] = _initialValues[f.key];
        continue;
      }
      switch (f.type) {
        case FieldType.boolean:
        case FieldType.weekday:
        case FieldType.choice:
          out[f.key] = _values[f.key];
        case FieldType.weekdays:
          out[f.key] = (_values[f.key] as Set<int>).toList()..sort();
        case FieldType.choices:
          out[f.key] = [for (final o in f.options) if ((_values[f.key] as Set<String>).contains(o)) o];
        case FieldType.dateList:
          out[f.key] = (_values[f.key] as Set<String>).toList()..sort();
        case FieldType.objectList:
          out[f.key] = [
            for (final r in _rows[f.key]!)
              f.encodedRows
                  ? _encodeRow(f, r.collect(englishEnabled: widget.englishEnabled))
                  : r.collect(englishEnabled: widget.englishEnabled),
          ];
        case FieldType.image:
          out[f.key] = _collectImage(f.key);
        case FieldType.imageList:
          out[f.key] = [for (final g in _gallery[f.key]!) g.collect()];
        case FieldType.text:
        case FieldType.multiline:
          out[f.key] = _text[f.key]!.text.trim();
        case FieldType.url:
          out[f.key] = parseFieldValue(f, _text[f.key]!.text);
        case FieldType.time:
          final cur = _text[f.key]!.text.trim();
          final rawInitial = _rawInitialTimeText[f.key];
          out[f.key] = (_hasInitialValues && !isNew && rawInitial != null && cur == rawInitial)
              ? rawInitial
              : parseFieldValue(f, cur);
        default:
          out[f.key] = parseFieldValue(f, _text[f.key]!.text);
      }
    }
    if (out.containsKey('placement')) {
      out['showInNav'] = out['placement'] == PagePlacements.nav;
    }
    if (_hasAssistantFaqs) {
      final rawFaqs = out.remove('faqs');
      final faqs = [
        if (rawFaqs is List)
          for (final row in rawFaqs)
            if (row is Map)
              AssistantFaq(
                question: '${row['q'] ?? ''}',
                answer: '${row['a'] ?? ''}',
              ),
      ];
      out['instructions'] = formatAssistantInstructions(
        persona: '${out['instructions'] ?? ''}',
        faqs: faqs,
      );
    }
    return out;
  }

  /// The `image` map with the edited alt text (null = no image). A picked file
  /// that is not uploaded yet is a `pending` marker (replaced on save).
  /// A stored image whose link is not usable any more is kept as its raw map
  /// so [validateDocument] blocks the save with a clear error instead of
  /// dropping the image silently.
  Map<String, dynamic>? _collectImage(String key) {
    final alt = _text[key]!.text.trim();
    if (_pending.containsKey(key)) return {'source': MediaSource.inline, 'pending': true, if (alt.isNotEmpty) 'alt': alt};
    final raw = _values[key];
    final img = MediaImage.fromMap(raw);
    if (img != null) {
      final normalizedUrl = img.isRemote ? normalizeMediaUrlForStorage(img.url) : img.url;
      return img.copyWith(url: normalizedUrl, alt: alt).toMap();
    }
    if (raw is Map && raw['url'] is String && (raw['url'] as String).trim().isNotEmpty) {
      final normalizedUrl = normalizeMediaUrlForStorage(raw['url'] as String);
      return {...Map<String, dynamic>.from(raw), 'url': normalizedUrl, if (alt.isNotEmpty) 'alt': alt};
    }
    return null;
  }

  Iterable<FieldDef> get _imageFields => widget.fields.where((f) => f.type == FieldType.image);

  bool get _hasPendingUploads => _pending.isNotEmpty || _gallery.values.any((l) => l.any((g) => g.pending != null));

  String _plainLabel(FieldDef f) => context.pick(f.labelAr, f.labelEn);

  List<ListBlockIssue> _listIssuesForRow(_Row r) => validateListBlock(
        arItems: [for (final it in r.listItems) it.arCtrl.text],
        enItems: widget.englishEnabled ? [for (final it in r.listItems) it.enCtrl.text] : const [],
        style: r.listStyle,
      );

  String? _listBlockErrorText(_Row r) {
    for (final issue in _listIssuesForRow(r)) {
      if (issue.itemIndex == null) return context.tr(issue.code);
    }
    return null;
  }

  List<DetailsBlockIssue> _detailsIssuesForRow(_Row r) {
    final d = r.detailsDraft;
    if (d == null) return const [];
    return validateDetailsBlock(
      summaryAr: d.summaryArCtrl.text,
      bodyAr: d.bodyArCtrl.text,
      summaryEn: widget.englishEnabled ? d.summaryEnCtrl.text : '',
      bodyEn: widget.englishEnabled ? d.bodyEnCtrl.text : '',
    );
  }

  void _normalizeMediaCtrl(TextEditingController? ctrl) {
    if (ctrl == null) return;
    final norm = normalizeMediaUrlForStorage(ctrl.text);
    if (ctrl.text != norm) ctrl.text = norm;
  }

  void _normalizeMediaSubFields(FieldDef f) {
    final rows = _rows[f.key];
    if (rows == null) return;
    final mediaSubKeys = [
      for (final sf in f.subFields)
        if (sf.type == FieldType.url && sf.allowMediaPath) sf.key,
    ];
    if (mediaSubKeys.isEmpty) return;
    for (final row in rows) {
      for (final k in mediaSubKeys) {
        _normalizeMediaCtrl(row.text[k]);
      }
    }
  }

  void _normalizeMediaUrlFields() {
    for (final f in widget.fields) {
      if (f.type == FieldType.url && f.allowMediaPath) {
        _normalizeMediaCtrl(_text[f.key]);
      } else if (f.type == FieldType.objectList) {
        _normalizeMediaSubFields(f);
      }
    }
  }

  void _normalizeFormBeforeSave() {
    _normalizeMediaUrlFields();
    final methodRows = _rows['methods'];
    if (methodRows == null) return;
    for (final row in methodRows) {
      final type = row.values['type'] as String? ?? '';
      final valCtrl = row.text['value'];
      if (valCtrl != null) {
        final normVal = normalizeDonationMethodValue(type, valCtrl.text);
        if (valCtrl.text != normVal) valCtrl.text = normVal;
      }
      final ibanCtrl = row.text['iban'];
      if (ibanCtrl != null) {
        final normIban = normalizeDonationIban(ibanCtrl.text);
        if (ibanCtrl.text != normIban) ibanCtrl.text = normIban;
      }
    }
  }

  String? _blockSubFieldError(FieldDef f, FieldDef sf, _Row row) {
    if (f.key != 'blocks') return null;
    final type = row.values['type'] as String? ?? '';
    final rowMap = {
      for (final e in row.text.entries)
        e.key: (!widget.englishEnabled && (e.key == 'textEn' || e.key == 'warningEn'))
            ? ''
            : e.value.text,
    };
    if (sf.key == 'textAr' && type == BlockTypes.heading) return validateHeadingBlock(rowMap, type);
    if (sf.key == 'textAr' && type == BlockTypes.paragraph) return validateParagraphBlock(rowMap, type);
    if (sf.key == 'url' && (type == BlockTypes.button || type == BlockTypes.link)) {
      return validateLinkBlockUrl(row.text['url']?.text);
    }
    if (sf.key == 'imageUrl' && type == BlockTypes.image) return validateImageBlockUrl(row.text['imageUrl']?.text);
    if (sf.key == 'account' && type == BlockTypes.donation) return validateDonationBlock(rowMap, type);
    return null;
  }

  String? _methodSubFieldError(FieldDef f, FieldDef sf, _Row row) {
    if (f.key != 'methods') return null;
    final type = row.values['type'] as String? ?? '';
    if (sf.key == 'value') {
      final raw = row.text['value']?.text ?? '';
      return raw.trim().isEmpty ? null : validateDonationMethodValue(type, raw);
    }
    if (sf.key == 'iban') {
      return validateDonationMethodIban(row.text['iban']?.text ?? '');
    }
    return null;
  }

  String? _methodRowErrorText(BuildContext context, _Row row, int index) {
    final type = row.values['type'] as String? ?? '';
    final rawValue = row.text['value']?.text ?? '';
    final rawIban = row.text['iban']?.text ?? '';
    if (!_showErrorSummary && rawValue.trim().isEmpty && rawIban.trim().isEmpty) {
      return null;
    }
    final issues = validateDonationMethodRow(
      DonationMethod(
        type: type,
        labelAr: row.text['labelAr']?.text ?? '',
        labelEn: row.text['labelEn']?.text ?? '',
        value: rawValue,
        iban: rawIban,
        notesAr: row.text['notesAr']?.text ?? '',
        notesEn: row.text['notesEn']?.text ?? '',
      ),
      rowIndex: index,
    );
    return issues.isEmpty ? null : context.tr(issues.first.code);
  }

  Widget _collapsedMethodErrorBanner(BuildContext context, int index, String message) {
    return Padding(
      key: Key('method-row-error-$index'),
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: context.pal.alert, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, color: context.pal.alert, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  void _flushPendingUndoDispose({bool hideSnack = false}) {
    final cb = _pendingUndoDispose;
    if (cb == null) return;
    _pendingUndoDispose = null;
    cb();
    if (hideSnack && mounted) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
  }

  void _showRemovalUndoSnack({
    required String message,
    required VoidCallback onUndo,
    required VoidCallback onDispose,
  }) {
    _flushPendingUndoDispose();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      onDispose();
      return;
    }
    var restored = false;
    var disposed = false;
    void disposeOnce() {
      if (disposed) return;
      disposed = true;
      if (identical(_pendingUndoDispose, disposeOnce)) _pendingUndoDispose = null;
      if (!restored) onDispose();
    }

    _pendingUndoDispose = disposeOnce;
    messenger.hideCurrentSnackBar();
    final ctrl = messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(16, 0, 16, showBottomBar ? 80 : 16),
        content: Text(message),
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(
          label: context.tr('undo'),
          onPressed: () {
            if (disposed || !mounted || _isActionLocked) return;
            restored = true;
            if (identical(_pendingUndoDispose, disposeOnce)) _pendingUndoDispose = null;
            onUndo();
          },
        ),
      ),
    );
    unawaited(ctrl.closed.then((_) => disposeOnce()));
  }

  /// Collects all invalid currently-shown fields in form order (including those
  /// inside collapsed advanced/group cards so they appear in the error summary).
  List<_FieldErrorEntry> _collectErrors() {
    final out = <_FieldErrorEntry>[];
    final ordered = <FieldDef>[
      for (final f in widget.fields)
        if (f.group == FieldGroup.basic && !f.advanced && _isShown(f, _values)) f,
      for (final f in widget.fields)
        if (f.group == FieldGroup.basic && f.advanced && _isShown(f, _values)) f,
      for (final g in FieldGroup.values)
        if (g != FieldGroup.basic)
          for (final f in widget.fields)
            if (f.group == g && _isShown(f, _values)) f,
    ];
    for (final f in ordered) {
      final group = f.group == FieldGroup.basic ? null : f.group;
      final advanced = f.group == FieldGroup.basic && f.advanced;
      if (f.type == FieldType.objectList) {
        final rows = _rows[f.key] ?? const <_Row>[];
        for (var i = 0; i < rows.length; i++) {
          final r = rows[i];
          final rowMap = {for (final e in r.text.entries) e.key: e.value.text};
          for (final sf in f.subFields) {
            if (!_isShown(sf, r.values)) continue;
            var bad = false;
            if (sf.type == FieldType.choice) {
              bad = sf.required && (r.values[sf.key] == null || '${r.values[sf.key]}'.isEmpty);
            } else if (sf.type != FieldType.boolean && sf.type != FieldType.image && sf.type != FieldType.imageList) {
              final rc = r.text[sf.key];
              final fieldBad = rc != null && validateFieldValue(sf, rc.text) != null;
              final anyOfBad =
                  f.rowRequireAnyOf.isNotEmpty && f.rowRequireAnyOf.first == sf.key && validateRowAnyOf(f, rowMap) != null;
              final orderBad = f.rowNotBefore?.key == sf.key && validateRowOrder(f, rowMap) != null;
              final uniqueBad = f.rowUniqueKey == sf.key &&
                  validateRowUnique(f, [for (final x in rows) x.text[sf.key]?.text ?? ''], i) != null;
              final blockBad = _blockSubFieldError(f, sf, r) != null;
              final methodBad = _methodSubFieldError(f, sf, r) != null;
              bad = fieldBad || anyOfBad || orderBad || uniqueBad || blockBad || methodBad;
            }
            if (bad) {
              out.add(_FieldErrorEntry(
                id: '${f.key}-$i-${sf.key}',
                label: '${_plainLabel(f)} (${i + 1}) — ${_plainLabel(sf)}',
                group: group,
                advanced: advanced,
                fieldKey: r.keyFor(sf.key),
                focusNode: r.focusFor(sf.key),
              ));
            }
          }
          if (f.key == 'blocks' && r.values['type'] == BlockTypes.list) {
            for (final issue in _listIssuesForRow(r)) {
              final itemIdx = issue.itemIndex;
              final GlobalKey targetKey;
              final FocusNode targetFocus;
              final String label;
              if (itemIdx != null && itemIdx < r.listItems.length) {
                final item = r.listItems[itemIdx];
                targetKey = issue.isEn ? item.enKey : item.arKey;
                targetFocus = issue.isEn ? item.enFocus : item.arFocus;
                final itemLabel = context.tr(issue.isEn ? 'listItemEnLabel' : 'listItemArLabel');
                label = '${_plainLabel(f)} (${i + 1}) — $itemLabel ${itemIdx + 1}';
              } else {
                targetKey = r.keyFor('list');
                targetFocus = r.focusFor('list');
                label = '${_plainLabel(f)} (${i + 1}) — ${context.tr(issue.code)}';
              }
              out.add(_FieldErrorEntry(
                id: '${f.key}-$i-list-${itemIdx ?? 'block'}-${issue.isEn ? 'en' : 'ar'}-${issue.code}',
                label: label,
                group: group,
                advanced: advanced,
                fieldKey: targetKey,
                focusNode: targetFocus,
              ));
            }
          }
          if (f.key == 'blocks' && r.values['type'] == BlockTypes.details) {
            final d = r.detailsDraft;
            if (d != null) {
              for (final issue in _detailsIssuesForRow(r)) {
                final GlobalKey targetKey;
                final FocusNode targetFocus;
                final String fieldLabelKey;
                if (issue.field == 'summary') {
                  targetKey = issue.isEn ? d.summaryEnKey : d.summaryArKey;
                  targetFocus = issue.isEn ? d.summaryEnFocus : d.summaryArFocus;
                  fieldLabelKey = issue.isEn ? 'detailsSummaryEnLabel' : 'detailsSummaryArLabel';
                } else {
                  targetKey = issue.isEn ? d.bodyEnKey : d.bodyArKey;
                  targetFocus = issue.isEn ? d.bodyEnFocus : d.bodyArFocus;
                  fieldLabelKey = issue.isEn ? 'detailsBodyEnLabel' : 'detailsBodyArLabel';
                }
                out.add(_FieldErrorEntry(
                  id: '${f.key}-$i-details-${issue.field ?? 'block'}-${issue.isEn ? 'en' : 'ar'}-${issue.code}',
                  label: context
                      .tr('detailsErrorSummaryLabel')
                      .replaceAll('{n}', '${i + 1}')
                      .replaceAll('{field}', context.tr(fieldLabelKey)),
                  group: group,
                  advanced: advanced,
                  fieldKey: targetKey,
                  focusNode: targetFocus,
                ));
              }
            }
          }
        }
        continue;
      }
      if (f.type == FieldType.choice) {
        if (f.required && (_values[f.key] == null || '${_values[f.key]}'.isEmpty)) {
          out.add(_FieldErrorEntry(
            id: f.key,
            label: _plainLabel(f),
            group: group,
            advanced: advanced,
            fieldKey: _fieldKey(f.key),
            focusNode: _focusNode(f.key),
          ));
        }
        continue;
      }
      if (f.type == FieldType.image) {
        // A stored cover link that is not usable any more: block the save and
        // point at the field, where the admin can fix the link or remove the
        // image. The image itself is never dropped silently.
        // A staged replacement upload makes the stored link irrelevant: the
        // save uploads it first and replaces the stored value, so it must
        // not block the save (CodeRabbit + Sentry review on PR #86).
        if (invalidImageUrl(_values[f.key]) != null && !_pending.containsKey(f.key)) {
          out.add(_FieldErrorEntry(
            id: f.key,
            label: '${_plainLabel(f)} — ${context.tr('invalidCoverImage')}',
            group: group,
            advanced: advanced,
            fieldKey: _fieldKey(f.key),
            focusNode: _focusNode(f.key),
          ));
        }
        continue;
      }
      final c = _text[f.key];
      if (c != null && f.type != FieldType.image) {
        final fieldErr = validateFieldValue(f, c.text) ?? _assistantQuotaError(f, c.text);
        final slugTaken = fieldErr == null && f.slug && widget.takenSlugs.contains(c.text.trim());
        if (fieldErr != null || slugTaken) {
          out.add(_FieldErrorEntry(
            id: f.key,
            label: slugTaken ? '${_plainLabel(f)} — ${context.tr('slugTaken')}' : _plainLabel(f),
            group: group,
            advanced: advanced,
            fieldKey: _fieldKey(f.key),
            focusNode: _focusNode(f.key),
          ));
        }
      }
    }
    return out;
  }

  void _applyErrorFocus(_FieldErrorEntry entry, {required bool animate}) {
    if (!mounted) return;
    _formKey.currentState?.validate();
    final ctx = entry.fieldKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
        alignment: 0.25,
      );
    }
    if (entry.focusNode.canRequestFocus) {
      entry.focusNode.requestFocus();
    }
  }

  void _focusErrorEntry(_FieldErrorEntry entry) {
    var expanded = false;
    if (entry.advanced && !_advancedCtl.isExpanded) {
      _advancedCtl.expand();
      expanded = true;
    } else if (entry.group != null) {
      final ctl = _groupCtl[entry.group];
      if (ctl != null && !ctl.isExpanded) {
        ctl.expand();
        expanded = true;
      }
    }
    for (final f in widget.fields) {
      if (f.collapsibleRows) {
        final rows = _rows[f.key] ?? const <_Row>[];
        for (var idx = 0; idx < rows.length; idx++) {
          if (rows[idx].ownsFocusNode(entry.focusNode) ||
              rows[idx].ownsFieldKey(entry.fieldKey)) {
            if (_expandedRow[f.key] != idx) {
              _expandedRow[f.key] = idx;
              expanded = true;
            }
            break;
          }
        }
      }
    }
    if (expanded) {
      _clearPendingErrorFocus();
      _pendingErrorFocus = entry;
      _pendingFocusSteps = 20;
      _lastMaxScrollExtent = _scroll.hasClients ? _scroll.position.maxScrollExtent : null;
      _errorFocusTimer = Timer(const Duration(milliseconds: 350), () {
        if (mounted) _clearPendingErrorFocus();
      });
      setState(() {});
    } else {
      _clearPendingErrorFocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyErrorFocus(entry, animate: !expanded);
    });
  }

  bool get _pageIsDonationsSlug =>
      widget.def?.name == 'pages' &&
      '${(_shown?.data ?? widget.data)?['slug'] ?? ''}'.trim() == 'donations';

  bool get _pageHasDonationBlock =>
      widget.def?.name == 'pages' && pageDataHasDonationBlock(_shown?.data ?? widget.data);

  bool get _hasLockedDonationBlock => !widget.isOwner && (_pageHasDonationBlock || _pageIsDonationsSlug);

  bool _isLockedByDonationBlock(FieldDef f) =>
      _hasLockedDonationBlock && (f.key != 'order' || _pageIsDonationsSlug);

  Widget _donationLockBanner(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Card(
        key: const Key('donation-block-owner-lock-banner'),
        color: context.pal.goldText.withValues(alpha: 0.1),
        margin: const EdgeInsets.only(bottom: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: context.pal.goldText.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, color: context.pal.goldText, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr('donationPageOwnerLockBanner'),
                  style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _noticeBanner(BuildContext context, String notice) {
    return Semantics(
      liveRegion: true,
      child: Card(
        key: const Key('editor-initial-notice'),
        color: context.pal.primary.withValues(alpha: 0.08),
        margin: const EdgeInsets.only(bottom: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: context.pal.primary.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: context.pal.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  notice,
                  style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                key: const Key('editor-initial-notice-dismiss'),
                icon: Icon(Icons.close, color: context.pal.muted, size: 18),
                onPressed: () => setState(() => _notice = null),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _draftRestoreBanner(BuildContext context) {
    return AdminDraftRestoreBanner(
      enabled: !_saving && !_reverting && !_actionGuard.isBusy,
      confirmOverwrite: _dirty,
      actionGuard: _actionGuard,
      onRestore: _restorePendingDraft,
      onDiscard: _discardPendingDraft,
    );
  }

  Widget _saveErrorBanner(BuildContext context, String error) {
    return Semantics(
      liveRegion: true,
      child: Card(
        key: const Key('editor-save-error'),
        color: context.pal.alert.withValues(alpha: 0.08),
        margin: const EdgeInsets.only(bottom: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: context.pal.alert.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.error_outline, color: context.pal.alert, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  error,
                  style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, color: context.pal.alert, size: 18),
                onPressed: () => setState(() => _saveError = null),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _warningCard(BuildContext context, {required Key key, required String message}) {
    return Card(
      key: key,
      color: context.pal.goldText.withValues(alpha: 0.1),
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: context.pal.goldText.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: context.pal.goldText, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _joinOverlapDocNames(BuildContext context, List<AdminDoc> overlapping) => [
        for (final o in overlapping)
          (() {
            final v = context.pick('${o.data['nameAr'] ?? ''}', '${o.data['nameEn'] ?? ''}').trim();
            return v.isEmpty ? o.id : v;
          })(),
      ].join(context.isAr ? '، ' : ', ');

  Widget _seasonOverlapWarningBanner(BuildContext context, List<AdminDoc> overlapping) => _warningCard(
        context,
        key: const Key('season-overlap-warning'),
        message: context.tr('seasonOverlapWarning', {'names': _joinOverlapDocNames(context, overlapping)}),
      );

  Widget _seasonGuardrailBox(BuildContext context, Key key, String text, {IconData icon = Icons.warning_amber_rounded}) {
    final alert = context.pal.alert;
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: alert.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: alert),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: alert, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: alert, fontWeight: FontWeight.w700, height: 1.5))),
      ]),
    );
  }

  void _scrollToPanel(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key.currentContext;
      if (mounted && ctx != null) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  void _scrollToSeasonProgramPanel() => _scrollToPanel(_wsProgramPanelKey);

  void _scrollToSeasonBehaviorPanel() => _scrollToPanel(_wsBehaviorPanelKey);

  void _applyPrimaryTemplateFromBlock(BuildContext context, Season draft, SeasonScheduleTemplateSpec spec) {
    final generated = spec.build(SeasonTemplateConfig(
      startsAt: draft.startsAt,
      endsAt: draft.endsAt,
      fallbackAnchor: _wsNow(),
      uidSeed: _wsNow().microsecondsSinceEpoch ^ _wsProgramDrafts.length,
    ));
    if (generated.isEmpty) {
      final msgKey = spec.kind == SeasonScheduleTemplateKind.kiahk ? 'spNoKiahkWeekends' : 'spInvalidRange';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr(msgKey))));
      _scrollToSeasonProgramPanel();
      return;
    }
    setState(() {
      _wsProgramManualEdit = true;
      _wsProgramDrafts = applyScheduleDrafts(_wsProgramDrafts, generated, ScheduleApplyMode.append);
      _wsProgramError = null;
      _markFieldEdited();
    });
    _scrollToSeasonProgramPanel();
  }

  Future<void> _showZeroPrayersBlockedDialog(BuildContext context, Season draft) async {
    final msg = context.tr('seasonZeroPrayersBlockedBody');
    setState(() {
      if (_isSeasonWorkspace) {
        _wsProgramError = msg;
      } else {
        _saveError = msg;
      }
    });
    final primary = _isSeasonWorkspace ? primaryTemplateForSeasonKey(draft.key) : null;
    final hiddenCount = _isSeasonWorkspace ? _wsProgramDrafts.where((d) => !d.visible).length : 0;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('seasonZeroPrayersBlockedDialog'),
        title: Text(context.tr('seasonZeroPrayersBlockedTitle')),
        content: SingleChildScrollView(
          child: _seasonGuardrailBox(
            context,
            const Key('seasonZeroPrayersBlocked'),
            msg,
            icon: Icons.error_outline_rounded,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('seasonZeroPrayersBlockedClose'),
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('cancel')),
          ),
          if (_isSeasonWorkspace)
            OutlinedButton(
              key: const Key('seasonZeroPrayersJumpProgram'),
              onPressed: () => Navigator.pop(ctx, 'jump'),
              child: Text(context.tr('seasonZeroPrayersJumpProgram')),
            ),
          if (hiddenCount > 0)
            FilledButton.tonalIcon(
              key: const Key('seasonZeroPrayersUnhide'),
              icon: const Icon(Icons.visibility_rounded, size: 18),
              onPressed: () => Navigator.pop(ctx, 'unhide'),
              label: Text(context.tr('seasonZeroPrayersUnhide', {'n': localDigits(context, '$hiddenCount')})),
            ),
          if (primary != null)
            FilledButton.icon(
              key: const Key('seasonZeroPrayersApplyTemplate'),
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              onPressed: () => Navigator.pop(ctx, 'template'),
              label: Text(context.tr(primary.labelKey)),
            ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (action == 'unhide') {
      setState(() {
        _wsProgramManualEdit = true;
        _wsProgramDrafts = [
          for (final d in _wsProgramDrafts)
            d.visible ? d : d.withPatch(const SeasonPrayerPatch(visible: true)),
        ];
        _wsProgramError = null;
        _markFieldEdited();
      });
      _scrollToSeasonProgramPanel();
    } else if (action == 'template' && primary != null) {
      _applyPrimaryTemplateFromBlock(context, draft, primary);
    } else if (action == 'jump') {
      _scrollToSeasonProgramPanel();
    }
  }

  Future<bool> _confirmSeasonReplaceGuardrails(BuildContext context, SeasonReplaceGuardrailResult guard) async {
    final days = guard.longReplaceDays;
    if (days == null) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('seasonReplaceGuardrailDialog'),
        title: Text(context.tr('seasonReplaceGuardrailTitle')),
        content: SingleChildScrollView(
          child: _seasonGuardrailBox(
            context,
            const Key('presetReplaceLongWarn'),
            context.tr('presetReplaceLongWarn', {'d': context.dayCount(days), 'n': '$days'}),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('seasonReplaceGuardrailCancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            key: const Key('seasonReplaceGuardrailConfirm'),
            style: FilledButton.styleFrom(backgroundColor: context.pal.alert),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('seasonReplaceGuardrailConfirmBtn')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Widget _liturgyOverlapWarningBanner(BuildContext context, List<AdminDoc> overlapping) => _warningCard(
        context,
        key: const Key('liturgy-overlap-warning'),
        message: context.tr('liturgyOverlapWarning', {'names': _joinOverlapDocNames(context, overlapping)}),
      );

  Widget _liturgyOverlapBannerSection(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([
          for (final k in const ['start', 'end', 'date', 'validFrom', 'validUntil'])
            if (_text[k] != null) _text[k]!,
        ]),
        builder: (context, _) {
          final overlapping = overlappingLiturgies(
            collect(),
            existingDocs: widget.existingDocs,
            docId: widget.docId,
          );
          if (overlapping.isEmpty) return const SizedBox.shrink();
          return _liturgyOverlapWarningBanner(context, overlapping);
        },
      );

  static const _facilityContentTextKeys = [
    'descAr',
    'descEn',
    'hoursAr',
    'hoursEn',
    'phone',
    'detailsAr',
    'detailsEn',
    'whatsapp',
    'whatsappUrl',
    'facebookUrl',
    'youtubeUrl',
    'instagramUrl',
    'externalUrl',
    'contactNoteAr',
    'contactNoteEn',
  ];

  bool _draftFacilityHasDetailContent() {
    final collected = collect();
    if (facilityHasDetailContent(Facility.fromMap(widget.docId ?? 'preview', collected))) {
      return true;
    }
    if (_pending.containsKey('image')) return true;
    return _gallery['gallery']?.isNotEmpty ?? false;
  }

  Widget _facilityEmptyDetailHintBanner(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        for (final k in _facilityContentTextKeys) ?_text[k],
        _facilityDraftTick,
      ]),
      builder: (context, _) {
        if (_draftFacilityHasDetailContent()) return const SizedBox.shrink();
        return _warningCard(
          context,
          key: const Key('facility-empty-detail-hint'),
          message: context.tr('facilityEmptyDetailHint'),
        );
      },
    );
  }

  Widget _errorSummaryCard(BuildContext context, List<_FieldErrorEntry> errors) {
    final byId = <String, _FieldErrorEntry>{for (final e in errors) e.id: e};
    return AdminErrorSummaryBanner(
      errors: [
        for (final e in errors)
          AdminFormErrorItem(
            id: e.id,
            label: e.label,
            targetKey: e.fieldKey,
            focusNode: e.focusNode,
          ),
      ],
      onSelect: (item) {
        final entry = byId[item.id];
        if (entry != null) _focusErrorEntry(entry);
      },
    );
  }

  /// Validates and saves. Returns true on success (visible for tests).
  ///
  /// Writes go one after the other: everything else first (it creates a new
  /// document), then the `gallery`, then the `extraFields` (see
  /// [splitSavePayload]: one write with both lists at their maximum exceeds
  /// the 1,000 expressions Firestore rules evaluate per request). A write
  /// that fails leaves the earlier ones saved; a retry sends only the rest.
  Future<bool> save() async {
    final result = await _actionGuard.runExclusive<bool>(_performSave);
    return result ?? false;
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  Future<bool> _performSave() async {
    if (_saving || _processing != null) return false;
    setState(() => _saveError = null);
    _normalizeFormBeforeSave();
    final errors = _collectErrors();
    final valid = _formKey.currentState!.validate();
    if (!valid || errors.isNotEmpty) {
      _clearPendingErrorFocus();
      setState(() => _showErrorSummary = true);
      _FieldErrorEntry? detailsErr;
      for (final e in errors) {
        if (e.id.contains('-details-')) {
          detailsErr = e;
          break;
        }
      }
      if (detailsErr != null) {
        _focusErrorEntry(detailsErr);
      } else {
        _scrollToTop();
      }
      return false;
    }
    _flushPendingUndoDispose(hideSnack: true);
    var data = collect();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (_hasAssistantFaqs && '${data['instructions'] ?? ''}'.length > AssistantLimits.instructionsMax) {
      final msg = context.tr('assistantInstructionsTooLong', {'m': '${AssistantLimits.instructionsMax}'});
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
      setState(() => _saveError = msg);
      _scrollToTop();
      return false;
    }
    final docErr = validateDocument(
      widget.def,
      data,
      existingDocs: widget.existingDocs,
      docId: widget.docId,
      seasons: widget.seasons,
      checkOwnerQuotas: widget.isOwner,
    );
    if (docErr != null) {
      final msg = context.tr(docErr);
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
      setState(() => _saveError = msg);
      _scrollToTop();
      return false;
    }
    if (!_validateSeasonWorkspaceForSave(data, messenger)) return false;
    // Payload-aware transform (e.g. Today clearing a staged live copy): run
    // it before the payload diff, the confirmation and revision capture
    // below, so the editor itself carries the transformed data from now on.
    final storedBeforeSave = _shown?.data ?? widget.data;
    data = widget.transformSaveData?.call(data, storedBeforeSave) ?? data;
    final savedMsg = context.tr('saved');
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    bool willPop() => widget.popOnSave && (route?.isCurrent ?? false);
    ScaffoldMessengerState? targetMessenger() =>
        (willPop() && (widget.popMessenger?.mounted ?? false)) ? widget.popMessenger : messenger;
    var payload = _buildSavePayload(data);
    if (payload.isEmpty && !_hasPendingUploads && !_seasonWorkspaceDirty) {
      targetMessenger()?.showSnackBar(SnackBar(content: Text(context.tr('noChanges'))));
      setState(() => _dirty = false);
      widget.onClean?.call();
      if (willPop()) nav.pop();
      return true;
    }

    final moveChoice = await _resolveSeasonKeyMoveChoice(data);
    if (moveChoice == null || !mounted) return false;
    final programRebound = _applySeasonKeyMoveChoice(moveChoice);
    if (!await _confirmStandardSaveDiff(storedBeforeSave: storedBeforeSave, data: data) || !mounted) {
      return false;
    }
    if (!await _confirmSeasonPauseAndGuardrails(data, keptOldServices: moveChoice.keptOldServices) || !mounted) {
      return false;
    }

    setState(() => _saving = true);
    _notifyBusyIfChanged();
    final pendingBefore = Map<String, EncodedImage>.of(_pending);
    final valuesBefore = {for (final f in _imageFields) f.key: _values[f.key]};
    final galleryUploads = <_GalleryEntry, EncodedImage>{};
    final uploaded = <String>[];
    final uploadedWithoutInitialRef = <String>[];
    final initialRefPath = _effectiveDocPath;
    final initialBefore = _initialValues;
    final baseline = _saveBaseline ??= _initialValues;
    final baselineIds = extractDocMediaIds(baseline);
    final preAttachedRefs = <String>{};
    final attachedInSave = <String>{};
    final wasPersisted = _persisted && widget.docExists;
    final priorRev = _revision;
    try {
      await _uploadPendingSaveMedia(
        data: data,
        pendingBefore: pendingBefore,
        baselineIds: baselineIds,
        initialCommittedIds: extractDocMediaIds(initialBefore),
        initialRefPath: initialRefPath,
        preAttachedRefs: preAttachedRefs,
        attachedInSave: attachedInSave,
        uploaded: uploaded,
        uploadedWithoutInitialRef: uploadedWithoutInitialRef,
        galleryUploads: galleryUploads,
      );
      if (uploaded.isNotEmpty) {
        data = collect();
        data = widget.transformSaveData?.call(data, _shown?.data ?? widget.data) ?? data;
        payload = _buildSavePayload(data);
      }

      Future<void> attachRefs() => _attachCommittedMediaRefs(
            uploaded: uploaded,
            uploadedWithoutInitialRef: uploadedWithoutInitialRef,
            baselineIds: baselineIds,
            attachedInSave: attachedInSave,
          );

      final candidateRev = wasPersisted ? _buildCandidateRevision(baseline, data, storedBeforeSave) : null;
      // Accepted 1-snapshot-per-doc residual (#160): non-owners cannot
      // overwrite an existing ownerOnly revision so the owner's rollback stays intact.
      final canWriteRev = candidateRev != null &&
          (widget.isOwner || (!candidateRev.ownerOnly && priorRev?.ownerOnly != true));

      final commitOutcome = await _commitDocOrWorkspaceSave(
        data: data,
        payload: payload,
        moveChoice: moveChoice,
        canWriteRev: canWriteRev,
        candidateRev: candidateRev,
        priorRev: priorRev,
        attachCommittedChunkRefs: attachRefs,
      );

      _initialSaveCompleted = true;
      _unpersistedInitialKeys.clear();
      _wsRekeyKeepOldKey = null;
      _wsRekeyKeepDestKey = null;
      if (_isSeasonWorkspace && moveChoice.keptOldServices && (commitOutcome.blockedByOtherPreset || !widget.popOnSave)) {
        _loadSeasonProgramDrafts(moveChoice.newSeasonKey);
      }
      _initialValues = data;
      // Advance the shown snapshot to what was actually saved (including any
      // transform side-effect keys), so echo detection and the next save's
      // transform see the new values instead of resurrecting the old ones.
      _shown = AdminDoc(
        _shown?.id ?? _effectiveDocId ?? '',
        {...?_shown?.data, ...data, if (_loadedUpdatedAt != null) 'updatedAt': _loadedUpdatedAt},
      );
      _remoteStale = commitOutcome.remoteMismatched;
      for (final f in widget.fields) {
        if (f.type == FieldType.time && data[f.key] is String) {
          _rawInitialTimeText[f.key] = (data[f.key] as String).trim();
        }
      }
      final activeRevAfterSave = await _syncRevisionAfterSave(
        revSavedInBatch: commitOutcome.revSavedInBatch,
        remoteMismatched: commitOutcome.remoteMismatched,
        skipFreshCheck: commitOutcome.skipFreshCheck,
        canWriteRev: canWriteRev,
        candidateRev: candidateRev,
        initialRev: commitOutcome.activeRevAfterSave,
      );
      await _finalizeSavedMediaRefs(
        data: data,
        baseline: baseline,
        initialBefore: initialBefore,
        priorRev: priorRev,
        activeRevAfterSave: activeRevAfterSave,
        attachCommittedChunkRefs: attachRefs,
      );
      final blockedByOtherPreset = commitOutcome.blockedByOtherPreset;
      _saveBaseline = null;
      if (blockedByOtherPreset) {
        if (mounted) {
          messenger?.showSnackBar(SnackBar(content: Text(context.tr('wsOtherPresetWarn'))));
        }
      } else {
        _clearCurrentDraft();
        targetMessenger()?.showSnackBar(SnackBar(content: Text(savedMsg)));
      }
      if (!mounted) return true;
      _completeSuccessfulSaveState(preserveDirty: blockedByOtherPreset);
      if (!blockedByOtherPreset && willPop()) nav.pop();
      return true;
    } catch (e) {
      _rollbackFailedSaveMedia(
        e,
        pendingBefore: pendingBefore,
        valuesBefore: valuesBefore,
        galleryUploads: galleryUploads,
        uploaded: uploaded,
        preAttachedRefs: preAttachedRefs,
        baselineIds: baselineIds,
        initialRefPath: initialRefPath,
        messenger: messenger,
      );
      if (programRebound && mounted) _scheduleDraftSave();
      return false;
    }
  }

  bool _validateSeasonWorkspaceForSave(Map<String, dynamic> data, ScaffoldMessengerState? messenger) {
    if (!_isSeasonWorkspace) return true;
    final live = _wsLiveUrl?.text.trim() ?? '';
    if (data['active'] == true &&
        live.isNotEmpty &&
        presetProblem(PresetRequest(options: const {PresetOption.live}, liveUrl: live), _draftSeason(data)) == 'liveUrl') {
      final msg = context.tr('invalidUrl');
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
      setState(() {
        _wsLiveUrlError = msg;
        _saveError = msg;
      });
      _scrollToSeasonBehaviorPanel();
      return false;
    }
    if (_wsLiveUrlError != null) setState(() => _wsLiveUrlError = null);
    final progErr = validateSeasonProgram(_wsProgramDrafts);
    if (progErr != null) {
      final msg = context.tr(progErr.errorKey, {'row': '${progErr.rowIndex + 1}'});
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
      setState(() {
        _wsProgramError = msg;
        _saveError = msg;
      });
      _scrollToSeasonProgramPanel();
      return false;
    }
    if (_wsProgramError != null) setState(() => _wsProgramError = null);
    return true;
  }

  Map<String, dynamic> _buildSavePayload(Map<String, dynamic> data) {
    var payload = _prepareFilteredSavePayload(data);
    // A new document does not write an unset image style (ADR-023): missing
    // already means "section default", and rules that predate the field
    // keep accepting the save.
    if (!_persisted && payload['imageStyle'] == null) {
      payload = {...payload}..remove('imageStyle');
    }
    return payload;
  }

  Map<String, dynamic> _prepareFilteredSavePayload(Map<String, dynamic> data) {
    // Existing docs: write only what changed (merge), never stale values.
    // On a retry after a partial first save of a prefilled doc, also include
    // any initial keys whose chunks have not yet committed to the server.
    var payload = _persisted
        ? {
            ...changedFields(_initialValues, data),
            for (final key in _unpersistedInitialKeys)
              if (data.containsKey(key)) key: data[key],
          }
        : data;
    if (!widget.isOwner) {
      final ownerKeys = {for (final f in widget.fields) if (f.ownerOnly) f.key};
      if (ownerKeys.isNotEmpty) {
        payload = {for (final e in payload.entries) if (!ownerKeys.contains(e.key)) e.key: e.value};
      }
      if (_hasLockedDonationBlock) {
        payload = _pageIsDonationsSlug
            ? <String, dynamic>{}
            : {for (final e in payload.entries) if (e.key == 'order') e.key: e.value};
      }
    }
    return payload;
  }

  List<String> _affectedSeasonServiceIds(String oldSeasonKey, {DateTime? startsAt, DateTime? endsAt}) {
    final trimmed = oldSeasonKey.trim();
    if (trimmed.isEmpty) return const [];
    if (_isSeasonWorkspace && _wsProgramLoadedKey == trimmed) {
      return [
        for (final p in _wsProgramInitial)
          if (p.docId != null) p.docId!,
      ];
    }
    return [
      for (final p in _programsForKey(trimmed))
        if (p.docId != null && isSeasonDraftInWindow(p, startsAt, endsAt)) p.docId!,
    ];
  }

  Future<({bool moveServices, bool keptOldServices, String oldSeasonKey, String newSeasonKey, List<String> affectedServiceIds})?>
      _resolveSeasonKeyMoveChoice(Map<String, dynamic> data) async {
    var moveServices = false;
    var oldSeasonKey = '';
    var newSeasonKey = '';
    var affectedServiceIds = const <String>[];
    if (widget.def?.name == 'seasons' && _persisted) {
      oldSeasonKey = _initialValues['key']?.toString() ?? '';
      newSeasonKey = data['key']?.toString() ?? '';
      if (oldSeasonKey.isNotEmpty && newSeasonKey.isNotEmpty && newSeasonKey != oldSeasonKey) {
        final draft = _draftSeason(data);
        affectedServiceIds = _affectedSeasonServiceIds(oldSeasonKey, startsAt: draft.startsAt, endsAt: draft.endsAt);
        if (affectedServiceIds.isNotEmpty) {
          final canMoveServices = _isSeasonWorkspace || widget.onSaveWithMovedServices != null;
          final choice = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              key: const Key('seasonKeyChangeDialog'),
              title: Text(context.tr('seasonKeyChangeTitle')),
              content: Text(context.tr('seasonKeyChangeBody', {
                'c': '${affectedServiceIds.length}',
                'old': choiceLabel(context, oldSeasonKey),
                'new': choiceLabel(context, newSeasonKey),
              })),
              actions: [
                TextButton(
                  key: const Key('seasonKeyChange-cancel'),
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(context.tr('cancel')),
                ),
                TextButton(
                  key: const Key('seasonKeyChange-keep'),
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(context.tr('seasonKeyChangeKeepBtn')),
                ),
                if (canMoveServices)
                  FilledButton(
                    key: const Key('seasonKeyChange-move'),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(context.tr('seasonKeyChangeMoveBtn')),
                  ),
              ],
            ),
          );
          if (choice == null || !mounted) return null;
          moveServices = choice && canMoveServices;
        }
      }
    }
    return (
      moveServices: moveServices,
      keptOldServices: !moveServices && affectedServiceIds.isNotEmpty,
      oldSeasonKey: oldSeasonKey,
      newSeasonKey: newSeasonKey,
      affectedServiceIds: affectedServiceIds,
    );
  }

  Future<bool> _confirmStandardSaveDiff({
    required Map<String, dynamic>? storedBeforeSave,
    required Map<String, dynamic> data,
  }) async {
    final needsConfirm = widget.confirmSave ||
        identical(widget.fields, churchInfoDoc.fields) ||
        identical(widget.fields, todaySettingsDoc.fields);
    if (!needsConfirm) return true;
    final diff = buildSaveDiffRows(
      widget.fields,
      _initialValues,
      data,
      isAr: context.isAr,
      tr: context.tr,
      dynamicChoices: widget.dynamicChoices,
      extraRows: widget.extraSaveDiffRows?.call(context, storedBeforeSave, data) ?? const [],
    );
    if (diff.isEmpty) return true;
    final confirmed = await confirmSaveDiff(context, diff);
    return confirmed && mounted;
  }

  Future<bool> _confirmSeasonPauseAndGuardrails(
    Map<String, dynamic> data, {
    required bool keptOldServices,
  }) async {
    if (widget.def?.name != 'seasons') return true;
    final draft = _draftSeason(data);
    if (_isSeasonWorkspace && _initialValues['active'] == true && !draft.active) {
      final ownsPreset = _effectiveDocId != null && _liveFeatures.seasonPreset?.seasonId == _effectiveDocId;
      final hasLiveUrl = (_wsLiveUrl?.text.trim() ?? '').isNotEmpty || _wsInitialLiveUrl.isNotEmpty;
      if (ownsPreset || hasLiveUrl) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('ws-pause-confirm-dialog'),
            title: Text(context.tr('wsPauseConfirmTitle')),
            content: Text(context.tr('wsPauseConfirmBody')),
            actions: [
              TextButton(
                key: const Key('ws-pause-confirm-cancel'),
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(context.tr('cancel')),
              ),
              FilledButton(
                key: const Key('ws-pause-confirm-ok'),
                style: FilledButton.styleFrom(backgroundColor: context.pal.alert),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(context.tr('wsPauseConfirmBtn')),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return false;
      }
    }
    if (!draft.active) return true;
    final prayerCount = countEffectiveSeasonPrayers(
      draft,
      _effectivePrayerCandidates(draft.key.trim(), useStagedProgram: _isSeasonWorkspace || !keptOldServices),
    );
    final guard = evaluateSeasonReplaceGuardrails(
      season: draft,
      replacesRegular: data['replacesRegular'] == true,
      linkedPrayerCount: prayerCount,
      now: _wsNow(),
    );
    if (guard.zeroPrayersBlocked) {
      await _showZeroPrayersBlockedDialog(context, draft);
      return false;
    }
    if (guard.hasConfirmableWarning) {
      final confirmed = await _confirmSeasonReplaceGuardrails(context, guard);
      if (!confirmed || !mounted) return false;
    }
    return true;
  }

  Future<void> _uploadPendingSaveMedia({
    required Map<String, dynamic> data,
    required Map<String, EncodedImage> pendingBefore,
    required Set<String> baselineIds,
    required Set<String> initialCommittedIds,
    required String? initialRefPath,
    required Set<String> preAttachedRefs,
    required Set<String> attachedInSave,
    required List<String> uploaded,
    required List<String> uploadedWithoutInitialRef,
    required Map<_GalleryEntry, EncodedImage> galleryUploads,
  }) async {
    // Enforce the 20-ref capacity limit (and pre-attach refs for existing
    // docs) BEFORE uploading or writing document content so a 21st reuse
    // is rejected cleanly and existing-doc saves have zero ref gap.
    if (widget.media != null) {
      final reusedIds = extractDocMediaIds(data).difference(baselineIds).difference(initialCommittedIds);
      for (final mid in reusedIds) {
        if (initialRefPath != null) {
          await widget.media!.addRef(mid, initialRefPath);
          preAttachedRefs.add(mid);
          attachedInSave.add(mid);
        } else {
          final allowed = await widget.media!.canAddRef(mid, null);
          if (!allowed) throw MediaRefLimitException(mid);
        }
      }
    }
    for (final e in pendingBefore.entries) {
      final img = await widget.media!.upload(e.value, alt: _text[e.key]!.text.trim(), initialRef: initialRefPath);
      uploaded.add(img.mediaId);
      if (initialRefPath == null) uploadedWithoutInitialRef.add(img.mediaId);
      _values[e.key] = img.toMap();
      _pending.remove(e.key);
    }
    for (final list in _gallery.values) {
      for (final g in list) {
        final enc = g.pending;
        if (enc == null) continue;
        final img = await widget.media!.upload(enc, alt: g.alt.text.trim(), initialRef: initialRefPath);
        uploaded.add(img.mediaId);
        if (initialRefPath == null) uploadedWithoutInitialRef.add(img.mediaId);
        galleryUploads[g] = enc;
        g
          ..image = img
          ..pending = null;
      }
    }
  }

  Future<void> _attachCommittedMediaRefs({
    required List<String> uploaded,
    required List<String> uploadedWithoutInitialRef,
    required Set<String> baselineIds,
    required Set<String> attachedInSave,
  }) async {
    final savedDocPath = _effectiveDocPath;
    if (savedDocPath == null || widget.media == null) return;
    final committedIds = extractDocMediaIds(_initialValues);
    final uploadedSet = uploaded.toSet();
    final toAttach = <String>[];
    for (final mid in committedIds) {
      if (attachedInSave.contains(mid)) continue;
      if (uploadedSet.contains(mid) && !uploadedWithoutInitialRef.contains(mid)) {
        attachedInSave.add(mid);
        continue;
      }
      if (!baselineIds.contains(mid) || uploadedWithoutInitialRef.contains(mid)) {
        toAttach.add(mid);
      }
    }
    if (toAttach.isEmpty) return;
    await Future.wait([
      for (final mid in toAttach)
        widget.media!.addRef(mid, savedDocPath).then((_) {
          attachedInSave.add(mid);
        }).catchError((Object err, StackTrace st) {
          if (err is MediaRefLimitException) throw err;
          ErrorReporting.capture(err, st, section: 'admin.media');
        }),
    ]);
  }

  Future<({bool skipFreshCheck, bool remoteMismatched, bool revSavedInBatch, AdminRevision? activeRevAfterSave, bool blockedByOtherPreset})>
      _commitDocOrWorkspaceSave({
    required Map<String, dynamic> data,
    required Map<String, dynamic> payload,
    required ({
      bool moveServices,
      bool keptOldServices,
      String oldSeasonKey,
      String newSeasonKey,
      List<String> affectedServiceIds,
    }) moveChoice,
    required bool canWriteRev,
    required AdminRevision? candidateRev,
    required AdminRevision? priorRev,
    required Future<void> Function() attachCommittedChunkRefs,
  }) async {
    var skipFreshCheck = false;
    var remoteMismatched = false;
    var revSavedInBatch = false;
    var blockedByOtherPreset = false;
    AdminRevision? activeRevAfterSave = priorRev;

    if (_shouldCommitSeasonWorkspace(payload, moveServices: moveChoice.moveServices)) {
      final wsOutcome = await _commitSeasonWorkspacePayload(
        data: data,
        payload: payload,
        moveChoice: moveChoice,
        attachCommittedChunkRefs: attachCommittedChunkRefs,
      );
      skipFreshCheck = wsOutcome.skipFreshCheck;
      remoteMismatched = wsOutcome.remoteMismatched;
      blockedByOtherPreset = wsOutcome.blockedByOtherPreset;
    } else if (moveChoice.moveServices && widget.onSaveWithMovedServices != null) {
      final nextUpdatedAt = await widget.onSaveWithMovedServices!(
        payload,
        moveChoice.oldSeasonKey,
        moveChoice.newSeasonKey,
        moveChoice.affectedServiceIds,
        expectedUpdatedAt: _loadedUpdatedAt,
      );
      if (nextUpdatedAt != null) {
        _loadedUpdatedAt = nextUpdatedAt;
      } else {
        skipFreshCheck = true;
      }
      _persisted = true;
      _initialValues = {..._initialValues, ...payload};
      await attachCommittedChunkRefs();
    } else if (_persisted && widget.onSaveFreshBatch != null) {
      final res = await widget.onSaveFreshBatch!(
        splitSavePayload(payload),
        _loadedUpdatedAt,
        canWriteRev ? candidateRev : null,
      );
      if (res.updatedAt != null) {
        _loadedUpdatedAt = res.updatedAt;
      } else {
        skipFreshCheck = true;
      }
      if (res.savedRevision != null) {
        _revision = res.savedRevision;
        activeRevAfterSave = res.savedRevision;
      }
      revSavedInBatch = true;
      _persisted = true;
      _initialValues = {..._initialValues, ...payload};
      await attachCommittedChunkRefs();
    } else {
      skipFreshCheck = await _saveStandardDocChunks(payload, attachCommittedChunkRefs);
    }

    return (
      skipFreshCheck: skipFreshCheck,
      remoteMismatched: remoteMismatched,
      revSavedInBatch: revSavedInBatch,
      activeRevAfterSave: activeRevAfterSave,
      blockedByOtherPreset: blockedByOtherPreset,
    );
  }

  Future<({bool skipFreshCheck, bool remoteMismatched, bool blockedByOtherPreset})> _commitSeasonWorkspacePayload({
    required Map<String, dynamic> data,
    required Map<String, dynamic> payload,
    required ({
      bool moveServices,
      bool keptOldServices,
      String oldSeasonKey,
      String newSeasonKey,
      List<String> affectedServiceIds,
    }) moveChoice,
    required Future<void> Function() attachCommittedChunkRefs,
  }) async {
    var skipFreshCheck = false;
    var remoteMismatched = false;
    final targetId = _effectiveDocId ?? 'season_${_wsNow().millisecondsSinceEpoch}';
    final draft = _draftSeason(data, id: targetId);
    final programSeasonKey = draft.key;
    final previousProgramSeasonKey = (moveChoice.keptOldServices || _isRekeyKeepBound)
        ? draft.key
        : (moveChoice.oldSeasonKey.isNotEmpty ? moveChoice.oldSeasonKey : draft.key);
    final programPlan = (_seasonProgramDirty || moveChoice.moveServices)
        ? buildSeasonProgramBatch(
            SeasonProgramBatchRequest(
              initial: _wsProgramInitial,
              current: _wsProgramDrafts,
              seasonKey: programSeasonKey,
              previousSeasonKey: previousProgramSeasonKey,
              idPrefix: 'sp_${targetId}_${_wsNow().millisecondsSinceEpoch}',
              deletedAt: _wsNow().toUtc(),
            ),
          )
        : null;
    final includeExistingDestination = moveChoice.moveServices ||
        (moveChoice.oldSeasonKey.isNotEmpty &&
            moveChoice.newSeasonKey.isNotEmpty &&
            moveChoice.newSeasonKey != moveChoice.oldSeasonKey &&
            !moveChoice.keptOldServices &&
            !_isRekeyKeepBound);
    final result = await commitSeasonWorkspaceSave(
      widget.repo!,
      draft,
      _workspaceRequest(data),
      seasonPayload: !_persisted ? withPresenceKeys('seasons', payload) : payload,
      liveEnd: _workspaceLiveEnd(
        draft,
        useStagedProgram: true,
        includeExistingDestinationServices: includeExistingDestination,
      ),
      now: _wsNow(),
      expectedExists: _persisted,
      expectedUpdatedAt: _persisted ? _loadedUpdatedAt : null,
      liturgyUpdates: programPlan?.updates ?? const {},
      liturgyDeletes: programPlan?.deletes ?? const [],
      liturgyRollbackUpdates: programPlan?.rollbackUpdates ?? const {},
    );
    if (result.updatedAt != null) {
      _loadedUpdatedAt = result.updatedAt;
    } else if (result.mismatched) {
      skipFreshCheck = true;
      remoteMismatched = true;
    } else {
      skipFreshCheck = true;
    }
    final wasNewSeason = !_persisted;
    _persisted = true;
    _initialValues = {..._initialValues, ...payload};
    _wsBlockedPresetPending = result.blockedByOtherPreset;
    if (result.blockedByOtherPreset) {
      _wsInitialOptions = {};
      _wsInitialLiveUrl = '';
    } else {
      _wsInitialOptions = Set.of(_wsOptions);
      _wsInitialLiveUrl = _wsLiveUrl?.text.trim() ?? '';
    }
    if (programPlan != null) {
      _recordCommittedSeasonProgram(
        committedKey: programSeasonKey.trim(),
        committed: programPlan.committed,
        window: SeasonDateWindow(startsAt: draft.startsAt, endsAt: draft.endsAt),
        movedFromKey: moveChoice.moveServices ? moveChoice.oldSeasonKey : null,
      );
    }
    if (wasNewSeason) {
      _createdDocId = targetId;
      _rekeyDraftToCreatedId(targetId);
    }
    await attachCommittedChunkRefs();
    return (
      skipFreshCheck: skipFreshCheck,
      remoteMismatched: remoteMismatched,
      blockedByOtherPreset: result.blockedByOtherPreset,
    );
  }

  Future<bool> _saveStandardDocChunks(
    Map<String, dynamic> payload,
    Future<void> Function() attachCommittedChunkRefs,
  ) async {
    var skipFreshCheck = false;
    if (!_persisted) {
      _unpersistedInitialKeys.addAll(payload.keys);
    }
    for (final chunk in splitSavePayload(payload)) {
      if (_persisted && widget.onSaveFresh != null && !skipFreshCheck) {
        final nextUpdatedAt = await widget.onSaveFresh!(chunk, _loadedUpdatedAt);
        if (nextUpdatedAt != null) {
          _loadedUpdatedAt = nextUpdatedAt;
        } else {
          // Post-commit readback timed out (write itself succeeded): keep
          // _loadedUpdatedAt intact and finish remaining chunks of this
          // save without the stale-stamp check.
          skipFreshCheck = true;
        }
      } else if (widget.onSaveWithId != null) {
        final savedId = await widget.onSaveWithId!(chunk);
        if (savedId != null && savedId.isNotEmpty) {
          _createdDocId = savedId;
          _rekeyDraftToCreatedId(savedId);
        }
      } else {
        await widget.onSave(chunk);
      }
      _persisted = true;
      _unpersistedInitialKeys.removeAll(chunk.keys);
      _initialValues = {..._initialValues, ...chunk};
      // Attach refs immediately as each chunk commits so a later chunk
      // failure keeps refs attached for already-committed media.
      await attachCommittedChunkRefs();
    }
    return skipFreshCheck;
  }

  Future<AdminRevision?> _syncRevisionAfterSave({
    required bool revSavedInBatch,
    required bool remoteMismatched,
    required bool skipFreshCheck,
    required bool canWriteRev,
    required AdminRevision? candidateRev,
    required AdminRevision? initialRev,
  }) async {
    var activeRevAfterSave = initialRev;
    // Record the previous snapshot in `admin_revisions/{col}__{docId}` (#160),
    // best effort so revision tracking never fails a successful save.
    if (!revSavedInBatch && !remoteMismatched && canWriteRev && widget.repo != null && candidateRev != null) {
      try {
        final savedRev = await widget.repo!.saveRevision(
          candidateRev,
          expectedDocUpdatedAt: skipFreshCheck ? null : _loadedUpdatedAt,
        );
        if (savedRev != null) {
          _revision = savedRev;
          activeRevAfterSave = savedRev;
        }
      } catch (e, st) {
        if (e is! StaleDocumentException) {
          ErrorReporting.capture(e, st, section: 'admin.revisions');
        }
      }
    }
    return activeRevAfterSave;
  }

  Future<void> _finalizeSavedMediaRefs({
    required Map<String, dynamic> data,
    required Map<String, dynamic> baseline,
    required Map<String, dynamic> initialBefore,
    required AdminRevision? priorRev,
    required AdminRevision? activeRevAfterSave,
    required Future<void> Function() attachCommittedChunkRefs,
  }) async {
    final savedDocPath = _effectiveDocPath;
    final currentMediaIds = extractDocMediaIds(data);
    await attachCommittedChunkRefs();
    final stillReferenced = <String>{
      ...currentMediaIds,
      ...extractRevisionMediaIds(activeRevAfterSave),
    };
    final candidateOrphans = <String>{
      ...extractDocMediaIds(baseline),
      ...extractDocMediaIds(initialBefore),
      ...extractRevisionMediaIds(priorRev),
    };
    final toRelease = candidateOrphans.difference(stillReferenced).toList();
    if (toRelease.isNotEmpty && savedDocPath != null && widget.media != null) {
      try {
        await widget.media!.releaseDocMediaRefs(toRelease, savedDocPath);
      } catch (e, st) {
        ErrorReporting.capture(e, st, section: 'admin.media');
      }
    }
  }

  void _completeSuccessfulSaveState({bool preserveDirty = false}) {
    final nextDirty = preserveDirty ? _computeDirty : false;
    setState(() {
      _saving = false;
      _dirty = nextDirty;
      _showErrorSummary = false;
      _saveError = null;
    });
    _notifyBusyIfChanged();
    if (_pendingReset) {
      _pendingReset = false;
      _resetToInitial();
    } else if (!_dirty) {
      widget.onClean?.call();
    }
  }

  void _rollbackFailedSaveMedia(
    Object e, {
    required Map<String, EncodedImage> pendingBefore,
    required Map<String, dynamic> valuesBefore,
    required Map<_GalleryEntry, EncodedImage> galleryUploads,
    required List<String> uploaded,
    required Set<String> preAttachedRefs,
    required Set<String> baselineIds,
    required String? initialRefPath,
    required ScaffoldMessengerState? messenger,
  }) {
    final recoveredSeasonAt = e is SeasonWorkspaceRollbackException ? e.recoveredUpdatedAt : null;
    if (recoveredSeasonAt != null) {
      _loadedUpdatedAt = recoveredSeasonAt;
      if (_shown != null) {
        _shown = AdminDoc(_shown!.id, {..._shown!.data, 'updatedAt': recoveredSeasonAt});
      }
    }
    final cause = e is SeasonWorkspaceRollbackException ? e.cause : e;
    // The failed write (and those after it) did not save: remove the images
    // uploaded for them and keep the picked files so the admin can retry.
    // Images an earlier write of this save already stored stay. A timeout or
    // stale-doc readback error is different: the write may have committed
    // (or stay queued offline) pointing at those images, so keep them (BUG-13).
    final stored = extractDocMediaIds(_initialValues);
    if (cause is! TimeoutException && cause is! StaleDocumentException) {
      _deleteMedia(
        [for (final id in uploaded) if (!stored.contains(id)) id],
        releaseDocPath: initialRefPath,
      );
      if (initialRefPath != null && widget.media != null) {
        final rollbackIds = [
          for (final mid in preAttachedRefs)
            if (!stored.contains(mid) && !baselineIds.contains(mid)) mid,
        ];
        if (rollbackIds.isNotEmpty) {
          unawaited(widget.media!.releaseDocMediaRefs(rollbackIds, initialRefPath).catchError((Object _) => <String>{}));
        }
      }
    }
    for (final p in pendingBefore.entries) {
      final id = MediaImage.fromMap(_values[p.key])?.ownedMediaId;
      if (id != null && uploaded.contains(id) && stored.contains(id)) continue;
      _pending[p.key] = p.value;
      _values[p.key] = valuesBefore[p.key];
    }
    for (final u in galleryUploads.entries) {
      if (stored.contains(u.key.image?.mediaId)) continue;
      u.key
        ..pending = u.value
        ..image = null;
    }
    if (mounted) {
      final errText = switch (cause) {
        MediaRefLimitException() => context.tr('mediaRefLimitReached'),
        PresetConflict(:final replaceChanged) => context.tr(replaceChanged ? 'presetReplaceChanged' : 'presetConflict'),
        _ => context.tr('saveFailed', {'e': formatAdminError(cause, isAr: context.isAr)}),
      };
      messenger?.showSnackBar(SnackBar(content: Text(errText)));
      setState(() {
        _saving = false;
        _saveError = errText;
      });
      _notifyBusyIfChanged();
      if (_pendingReset) {
        _pendingReset = false;
        _resetToInitial();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
        }
      });
    }
  }

  SeasonRevertPresetContext _revertPresetContext(FeatureSettings features, String revertedSeasonKey) {
    final preset = features.seasonPreset;
    return SeasonRevertPresetContext(
      existingPreset: preset,
      seasonTheme: features.occasions.themeForSeason(revertedSeasonKey),
      previousSeasonTheme: preset == null ? null : features.occasions.themeForSeason(preset.seasonKey),
      storedTheme: features.theme,
      sections: {for (final k in Sections.all) k: features.enabled(k)},
      storedLiveEndsAt: features.today.liveEndsAt,
    );
  }

  String? _seasonRevertPresetNote(Map<String, dynamic> revertedDoc, String seasonId) {
    if (widget.def?.name != 'seasons') return null;
    final revertedSeason = Season.fromMap(seasonId, revertedDoc);
    final plan = planSeasonRevertPresetSync(revertedSeason, _revertPresetContext(_liveFeatures, revertedSeason.key));
    return switch (plan.action) {
      SeasonRevertPresetAction.clear => context.tr('revertSeasonPresetClearNote'),
      SeasonRevertPresetAction.resync => context.tr('revertSeasonPresetSyncNote'),
      SeasonRevertPresetAction.none => null,
    };
  }

  RevertExtraPlan? _buildSeasonRevertExtraPlan(
    String seasonId,
    void Function(FeatureSettings?) onCommittedFeatures,
  ) {
    if (widget.def?.name != 'seasons') return null;
    return (
      readPaths: const ['settings/features'],
      buildWrites: (revertedDoc, extraDocs) {
        final curFeaturesMap = extraDocs['settings/features'];
        final curFeatures = FeatureSettings.fromMap(curFeaturesMap);
        final revertedSeason = Season.fromMap(seasonId, revertedDoc);
        final plan = planSeasonRevertPresetSync(revertedSeason, _revertPresetContext(curFeatures, revertedSeason.key));
        if (!plan.hasWrites) {
          onCommittedFeatures(null);
          return const <String, Map<String, dynamic>>{};
        }
        onCommittedFeatures(FeatureSettings.fromMap({...?curFeaturesMap, ...plan.featuresWrites}));
        return {'settings/features': plan.featuresWrites};
      },
    );
  }

  Future<void> _handleRevert() => _actionGuard.runExclusive(_performRevert);

  Future<void> _performRevert() async {
    if (_saving || _reverting || _processing != null) return;
    final rev = _revision;
    final repo = widget.repo;
    if (rev == null || repo == null || !_canRevert) return;
    _flushPendingUndoDispose(hideSnack: true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final isAr = context.isAr;
    final currentDoc = Map<String, dynamic>.from(_initialValues);
    final expectedUpdatedAt = _loadedUpdatedAt;
    final revertedDoc = applyRevisionPatch(currentDoc, rev);

    final diff = buildSaveDiffRows(
      widget.fields,
      currentDoc,
      revertedDoc,
      isAr: isAr,
      tr: context.tr,
      dynamicChoices: widget.dynamicChoices,
    );
    final confirmed = await confirmRevisionRevertDiff(
      context,
      diff,
      (
        affectedKeys: rev.affectedKeys,
        savedBy: rev.savedBy,
        savedAt: rev.savedAt,
        isDirty: _dirty,
      ),
      fields: widget.fields,
      extraNote: _seasonRevertPresetNote(revertedDoc, rev.docId),
    );
    if (!confirmed || !mounted) return;

    final revertedMsg = context.tr('reverted');
    final failedTpl = context.tr('revertFailed', {'e': '{e}'});
    setState(() {
      _reverting = true;
      _saveError = null;
    });
    _notifyBusyIfChanged();
    try {
      final docErr = validateDocument(
        widget.def,
        revertedDoc,
        existingDocs: widget.existingDocs,
        docId: widget.docId,
        seasons: widget.seasons,
        checkOwnerQuotas: widget.isOwner,
      );
      if (docErr != null) {
        final msg = context.tr(docErr);
        messenger?.showSnackBar(SnackBar(content: Text(msg)));
        setState(() => _saveError = msg);
        return;
      }

      if (widget.fields.any((f) => f.slug)) {
        final slug = '${revertedDoc['slug'] ?? ''}'.trim();
        var slugCollision = slug.isNotEmpty && widget.takenSlugs.contains(slug);
        if (!slugCollision && slug.isNotEmpty && widget.def != null) {
          try {
            final liveDocs = await repo.getActiveOnce(widget.def!.name).timeout(const Duration(seconds: 2));
            final liveTaken = collectTakenSlugs(liveDocs, excludeId: widget.docId);
            slugCollision = liveTaken.contains(slug);
          } catch (_) {}
        }
        if (!mounted) return;
        if (slugCollision) {
          final msg = context.tr('slugTaken');
          messenger?.showSnackBar(SnackBar(content: Text(msg)));
          setState(() => _saveError = msg);
          return;
        }
      }

      if (widget.def?.name == 'seasons') {
        final curKey = '${currentDoc['key'] ?? ''}'.trim();
        final restoredKey = '${revertedDoc['key'] ?? ''}'.trim();
        if (curKey.isNotEmpty && restoredKey.isNotEmpty && restoredKey != curKey) {
          var linkedCount = widget.linkedServices
              .where((s) => !isSoftDeleted(s.data) && s.data['seasonKey'] == curKey)
              .length;
          if (linkedCount == 0) {
            try {
              final liveLiturgies = await repo.getActiveOnce('liturgies').timeout(const Duration(seconds: 2));
              linkedCount = liveLiturgies
                  .where((s) => !isSoftDeleted(s.data) && s.data['seasonKey'] == curKey)
                  .length;
            } catch (_) {}
          }
          if (!mounted) return;
          if (linkedCount > 0) {
            final msg = context.tr('revertSeasonKeyBlocked', {
              'k': choiceLabel(context, curKey),
              'c': '$linkedCount',
            });
            messenger?.showSnackBar(SnackBar(content: Text(msg)));
            setState(() => _saveError = msg);
            return;
          }
        }
      }

      final chunks = splitSavePayload(buildRevertWriteFields(rev));
      if (chunks.isEmpty) return;

      FeatureSettings? committedFeatures;
      int? plannedFeaturesSeq;
      final result = await repo.revertWithRevision(
        revision: rev,
        docWriteChunks: chunks,
        currentDocData: currentDoc,
        expectedDocUpdatedAt: expectedUpdatedAt,
        expectedRevSavedAt: rev.savedAt,
        buildSwappedRevision: (preRevertDoc, currentRev) {
          final reverted = applyRevisionPatch(preRevertDoc, currentRev);
          return buildRevisionPayload(
            currentRev.collection,
            currentRev.docId,
            preRevertDoc,
            reverted,
            savedBy: repo.actor,
          );
        },
        extraPlan: _buildSeasonRevertExtraPlan(rev.docId, (next) {
          committedFeatures = next;
          plannedFeaturesSeq = _featuresEventSeq;
        }),
      );
      if (!mounted) return;
      if (committedFeatures != null && _featuresEventSeq == plannedFeaturesSeq) {
        _liveFeatures = committedFeatures!;
        _syncPresetBoundaryTimer();
      }
      _loadedUpdatedAt = result.updatedAt ?? _loadedUpdatedAt;
      _revision = result.swappedRevision;
      _shown = AdminDoc(widget.docId ?? rev.docId, result.docData);
      _clearCurrentDraft();
      _reloadFromData(result.docData);
      widget.onClean?.call();
      messenger?.showSnackBar(SnackBar(content: Text(revertedMsg)));
    } catch (e) {
      if (mounted) {
        final msg = failedTpl.replaceAll('{e}', formatAdminError(e, isAr: isAr));
        messenger?.showSnackBar(SnackBar(content: Text(msg)));
        setState(() => _saveError = msg);
        if (e is StaleDocumentException) {
          _loadRevision();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _reverting = false);
        _notifyBusyIfChanged();
      }
    }
  }

  void _deleteMedia(List<String> ids, {String? releaseDocPath}) {
    final media = widget.media;
    if (media == null || ids.isEmpty) return;
    if (releaseDocPath != null && releaseDocPath.isNotEmpty) {
      unawaited(media.releaseDocMediaRefs(ids, releaseDocPath).catchError((Object _) => <String>{}));
    } else {
      unawaited(
        media
            .deleteUnreferencedBatch(ids)
            .catchError((Object _) => (deleted: <String>{}, skippedReferenced: <String>{})),
      );
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!hasUnsavedWork) return true;
    return confirmDiscardChanges(context);
  }

  void _resetToInitial() {
    if (_saving) {
      _pendingReset = true;
      return;
    }
    _disposeFormControllers();
    _initializing = true;
    try {
      for (final f in widget.fields) {
        _init(f, _initialValues[f.key]);
      }
      _setupAutoSlug();
      _setupLiturgyValidityListener();
      if (_isSeasonWorkspace) {
        if (isNew && !_persisted) _wsCustomized.clear();
        _wsOptions = Set.of(_wsInitialOptions);
        _wsLiveUrl?.dispose();
        _wsLiveUrl = _ctrl(_wsInitialLiveUrl);
        _lastWsLiveUrlText = _wsInitialLiveUrl;
        _wsLiveUrlError = null;
        final wasRekeyKeep = _wsRekeyKeepOldKey != null;
        _wsRekeyKeepOldKey = null;
        _wsRekeyKeepDestKey = null;
        if (wasRekeyKeep || !isNew || _persisted) {
          _loadSeasonProgramDrafts('${_initialValues['key'] ?? ''}');
        } else {
          _wsProgramDrafts = List.of(_wsProgramInitial);
        }
        _wsProgramManualEdit = false;
        _wsBlockedPresetPending = false;
        _wsProgramError = null;
      }
    } finally {
      _initializing = false;
    }
    setState(() => _dirty = false);
    _syncPageScheduleBoundaryTimer();
    widget.onClean?.call();
  }

  Future<void> _handleCancel() => _actionGuard.runExclusive(() async {
        _flushPendingUndoDispose(hideSnack: true);
        if (widget.popOnSave) {
          await Navigator.of(context).maybePop();
        } else {
          final discard = await _confirmDiscard();
          if (discard && mounted) {
            _clearCurrentDraft();
            _resetToInitial();
          }
        }
      });

  String _label(FieldDef f) => context.pick(f.labelAr, f.labelEn) + (f.required ? ' *' : '');

  /// Time / date / date-time fields remain directly editable and also offer
  /// the pickers via their trailing button: a clock or calendar icon opens
  /// [showTimePicker] as a 12-hour AM/PM picker (ص/م in Arabic) /
  /// [showDatePicker]. Storage stays 24-hour ASCII: strictly "HH:mm",
  /// "YYYY-MM-DD" or "YYYY-MM-DD HH:mm" (Cairo wall time); [_pickedReading]
  /// shows the 12-hour reading.
  static bool _picked(FieldType t) => t == FieldType.time || t == FieldType.date || t == FieldType.dateTime;

  Future<void> _pick(FieldDef f, TextEditingController c) async {
    final epoch = _resetEpoch;
    final now = CairoTime.now();
    Future<(int, int)?> time((int, int)? current) async {
      final init = current ?? (f.type == FieldType.time ? (18, 0) : (now.hour, now.minute));
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: init.$1, minute: init.$2),
        helpText: _label(f),
        builder: (ctx, child) {
          // The theme's containers match the dialog surface, so mark the
          // chosen ص/م (AM/PM) like the chosen hour on the dial.
          final theme = Theme.of(ctx), cs = theme.colorScheme;
          return MediaQuery(
            data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: false),
            child: Theme(
              data: theme.copyWith(
                timePickerTheme: theme.timePickerTheme.copyWith(
                  dayPeriodColor: WidgetStateColor.resolveWith(
                      (s) => s.contains(WidgetState.selected) ? cs.primary : Colors.transparent),
                  dayPeriodTextColor: WidgetStateColor.resolveWith(
                      (s) => s.contains(WidgetState.selected) ? cs.onPrimary : cs.onSurface),
                ),
              ),
              child: child!,
            ),
          );
        },
      );
      return t == null ? null : (t.hour, t.minute);
    }

    if (f.type == FieldType.time) {
      final t = await time(parseFieldTime(c.text));
      if (t != null && mounted && epoch == _resetEpoch) c.text = formatPickedTime(t.$1, t.$2);
      return;
    }
    final cur = parseFieldDateTime(c.text);
    final hasExplicitTime = isValidDateTime(c.text);
    final initial = cur == null ? DateTime(now.year, now.month, now.day) : DateTime(cur.$1, cur.$2, cur.$3);
    final first = DateTime(2000), last = DateTime(2100, 12, 31);
    final d = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : (initial.isAfter(last) ? last : initial),
      firstDate: first,
      lastDate: last,
      helpText: _label(f),
    );
    if (d == null || !mounted || epoch != _resetEpoch) return;
    if (f.type == FieldType.date) {
      c.text = formatPickedDate(d.year, d.month, d.day);
      return;
    }
    final t = await time(cur != null && hasExplicitTime ? (cur.$4, cur.$5) : null);
    if (!mounted || epoch != _resetEpoch) return;
    if (t == null) {
      if (cur != null && hasExplicitTime) {
        c.text = formatPickedDateTime(DateTime.utc(d.year, d.month, d.day, cur.$4, cur.$5));
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.tr('dateTimeTimeCancelled'))),
        );
      }
      return;
    }
    c.text = formatPickedDateTime(DateTime.utc(d.year, d.month, d.day, t.$1, t.$2));
  }

  /// Year + optional Arabic/English month + optional day picker for
  /// [FieldType.looseDate]; manual typing remains enabled on the field.
  Future<void> _pickLooseDate(FieldDef f, TextEditingController c) async {
    final epoch = _resetEpoch;
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _LooseDatePickerDialog(
        title: _label(f),
        initial: parseLooseDate(c.text),
        defaultYear: CairoTime.now().year,
      ),
    );
    if (picked == null || !mounted || epoch != _resetEpoch) return;
    c.text = picked;
  }

  /// The friendly 12-hour reading of a picked time / date-time field, shown
  /// under it: "٠٦:٣٠ م" / "06:30 PM", with the date first for date-times;
  /// null when blank or not a valid value (the field then shows its hint).
  String? _pickedReading(FieldDef f, String raw) {
    final ar = context.isAr;
    String time(int h, int m) => (ar ? formatTimeArabic : formatTimeLatin)(formatPickedTime(h, m));
    if (f.type == FieldType.time) {
      final t = parseFieldTime(raw);
      return t == null ? null : time(t.$1, t.$2);
    }
    if (f.type != FieldType.dateTime) return null;
    final d = parseFlexibleDateTime(raw);
    if (d == null) return null;
    return '${formatDate(DateTime(d.$1, d.$2, d.$3), arabic: ar)}${ar ? '، ' : ', '}${time(d.$4, d.$5)}';
  }

  Widget? _pickerSuffix(FieldDef f, TextEditingController c) {
    final isLoose = f.type == FieldType.looseDate;
    if (!_picked(f.type) && !isLoose) return null;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: c,
      builder: (context, v, _) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (!f.required && v.text.trim().isNotEmpty)
          IconButton(
            key: ValueKey('clear-${f.key}'),
            tooltip: context.tr('clearField'),
            icon: const Icon(Icons.close_rounded),
            onPressed: () => c.clear(),
          ),
        IconButton(
          key: ValueKey('pick-${f.key}'),
          tooltip: context.tr(f.type == FieldType.time ? 'pickTime' : 'pickDate'),
          icon: Icon(f.type == FieldType.time ? Icons.access_time_rounded : Icons.calendar_month_rounded),
          onPressed: () => isLoose ? _pickLooseDate(f, c) : _pick(f, c),
        ),
      ]),
    );
  }

  Widget _textField(
    FieldDef f,
    TextEditingController c, {
    String? Function()? rowError,
    FocusNode? focusNode,
    bool readOnly = false,
  }) {
    if (f.maxLines > 0) {
      // Rebuilds with the value so the live line counter follows edits.
      return ValueListenableBuilder<TextEditingValue>(
        valueListenable: c,
        builder: (context, v, _) => _textFieldBody(f, c, rowError, null, focusNode, readOnly: readOnly),
      );
    }
    final field = _textFieldBody(f, c, rowError, null, focusNode, readOnly: readOnly);
    if (f.linkPicker && widget.def?.name != 'alerts') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: c,
            builder: (context, v, _) => _inlineLinkWarning(context, f, v.text),
          ),
        ],
      );
    }
    if (f.type == FieldType.url && f.allowMediaPath) {
      return ValueListenableBuilder<TextEditingValue>(
        valueListenable: c,
        child: field,
        builder: (context, v, child) {
          final normalized = normalizeMediaUrlForStorage(v.text);
          final showPreview = isValidImageUrl(normalized);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: child!),
              if (showPreview) ...[
                const SizedBox(width: 10),
                Container(
                  key: ValueKey('mediaPreview-${f.key}'),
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
          );
        },
      );
    }
    if (f.type != FieldType.time && f.type != FieldType.dateTime) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: c,
          builder: (context, v, _) {
            final reading = _pickedReading(f, v.text);
            if (reading == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 4, left: 12, right: 12),
              child: Text(
                reading,
                style: TextStyle(fontSize: 13.5, color: context.pal.muted, height: 1.4),
              ),
            );
          },
        ),
      ],
    );
  }

  static String _urlHintText(FieldDef f) {
    if (f.allowMediaPath) return '/media/… · https://…';
    return f.allowPath ? '/mass-schedule  /  https://…' : 'https://…';
  }

  Widget _textFieldBody(
    FieldDef f,
    TextEditingController c,
    String? Function()? rowError,
    String? reading,
    FocusNode? focusNode, {
    bool readOnly = false,
  }) {
    final ltr = f.ltr ||
        f.lang == 'en' ||
        f.slug ||
        switch (f.type) {
          FieldType.text || FieldType.multiline => false,
          _ => true,
        };
    final fieldHint = context.pick(f.hintAr, f.hintEn);
    final looseHint = f.type == FieldType.looseDate && fieldHint.isEmpty ? context.tr('looseDateHint') : '';
    final hint = [reading ?? '', fieldHint, looseHint].where((s) => s.isNotEmpty).join('\n');
    final lineCount = f.maxLines > 0 ? countNonEmptyLines(c.text) : null;
    final overLines = lineCount != null && lineCount > f.maxLines;
    final field = TextFormField(
      key: ValueKey('field-${f.key}'),
      controller: c,
      focusNode: focusNode,
      readOnly: readOnly,
      enabled: !readOnly,
      onTap: null,
      onChanged: f.key == 'perDay' && _text.containsKey('perDaySeason') ? (_) => _revalidateAssistantQuota() : null,
      minLines: f.type == FieldType.multiline ? 3 : 1,
      maxLines: f.type == FieldType.multiline ? 12 : 1,
      textDirection: ltr ? TextDirection.ltr : null,
      keyboardType: switch (f.type) {
        FieldType.integer => TextInputType.number,
        FieldType.decimal => const TextInputType.numberWithOptions(decimal: true, signed: true),
        FieldType.phone => TextInputType.phone,
        FieldType.url => TextInputType.url,
        FieldType.multiline => TextInputType.multiline,
        _ => null,
      },
      validator: (v) =>
          _validate(f, v) ??
          (f.slug && widget.takenSlugs.contains((v ?? '').trim()) ? context.tr('slugTaken') : null) ??
          rowError?.call(),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(
        labelText: _label(f),
        helperText: hint.isEmpty ? null : hint,
        helperMaxLines: reading == null ? 3 : 4,
        errorMaxLines: 3,
        helperStyle: hint.isEmpty ? null : TextStyle(fontSize: 13.5, color: context.pal.muted, height: 1.4),
        counterText: lineCount == null ? null : '$lineCount/${f.maxLines}',
        counterStyle: lineCount == null
            ? null
            : TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: overLines ? context.pal.alert : context.pal.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
        suffixIcon: readOnly
            ? null
            : (_pickerSuffix(f, c) ??
                (f.linkPicker &&
                        (widget.linkTargets.isNotEmpty || (_currentLinkPreview()?.targets.isNotEmpty ?? false))
                    ? IconButton(
                        key: ValueKey('linkPick-${f.key}'),
                        tooltip: context.tr('linkPick'),
                        icon: const Icon(Icons.link_rounded),
                        onPressed: () => _pickLink(c),
                      )
                    : null)),
        hintText: switch (f.type) {
          FieldType.time => '06:30',
          FieldType.dateTime => context.tr('dateTimeFormatHint'),
          FieldType.date => '2027-01-06',
          FieldType.looseDate => '2009-03-08',
          FieldType.url => _urlHintText(f),
          FieldType.phone => '01012345678',
          _ => null,
        },
      ),
    );
    if (f.key != 'liveEndsAt') return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field,
        const SizedBox(height: 6),
        OutlinedButton.icon(
          key: const ValueKey('suggest2h-liveEndsAt'),
          icon: const Icon(Icons.schedule_rounded, size: 18),
          label: Text(context.tr('suggestInTwoHours')),
          onPressed: () {
            final target = CairoTime.now().add(const Duration(hours: 2));
            c.text = formatPickedDateTime(
              DateTime.utc(target.year, target.month, target.day, target.hour, target.minute),
            );
          },
        ),
      ],
    );
  }

  static bool _sameEffectiveRouteFlags(FeatureSettings a, FeatureSettings b) {
    for (final s in Sections.all) {
      if (a.enabled(s) != b.enabled(s)) return false;
    }
    return a.aboutMilestones == b.aboutMilestones && a.pushSettings.enabled == b.pushSettings.enabled;
  }

  LinkTargetStatus _resolveLinkTargetStatus(String path) {
    final effective = _effectiveFeatures;
    final preview = _currentLinkPreview();
    if (preview != null) {
      final liveStatus = preview.statuses[path];
      if (liveStatus != null) return liveStatus;
    }
    final openedEffective = _openedEffectiveFeatures ?? widget.features.effectiveAt(_wsNow());
    final sectionsChanged = !_sameEffectiveRouteFlags(effective, openedEffective);
    final explicit = widget.linkTargetStatuses[path];
    if (explicit != null) {
      if (explicit == LinkTargetStatus.live && !effective.routeEnabled(path)) {
        return LinkTargetStatus.disabledRoute;
      }
      if (sectionsChanged &&
          explicit == LinkTargetStatus.disabledRoute &&
          effective.routeEnabled(path)) {
        if (path.startsWith('/page/')) {
          if (preview != null && preview.pageSlugs != null) {
            final slug = path.substring('/page/'.length);
            return preview.pageSlugs!.contains(slug) ? LinkTargetStatus.live : explicit;
          }
          return explicit;
        }
        if (path.startsWith('/section/')) {
          final categorySlugs = preview?.categorySlugs ?? widget.previewCategorySlugs;
          if (categorySlugs != null) {
            final slug = path.substring('/section/'.length);
            return categorySlugs.contains(slug) ? LinkTargetStatus.live : LinkTargetStatus.emptySection;
          }
          return explicit;
        }
        return LinkTargetStatus.live;
      }
      return explicit;
    }
    if (!effective.routeEnabled(path)) return LinkTargetStatus.disabledRoute;
    final pageSlugs = preview?.pageSlugs ?? widget.previewPageSlugs;
    if (path.startsWith('/page/') && pageSlugs != null) {
      final slug = path.substring('/page/'.length);
      if (!pageSlugs.contains(slug)) return LinkTargetStatus.hidden;
    }
    final categorySlugs = preview?.categorySlugs ?? widget.previewCategorySlugs;
    if (path.startsWith('/section/') && categorySlugs != null) {
      final slug = path.substring('/section/'.length);
      if (!categorySlugs.contains(slug)) return LinkTargetStatus.emptySection;
    }
    return LinkTargetStatus.live;
  }

  ({String labelKey, Color bg, Color fg, Color border}) _linkStatusStyle(
    OccasionColors pal,
    LinkTargetStatus status,
  ) =>
      switch (status) {
        LinkTargetStatus.scheduled => (
            labelKey: 'linkStatusScheduled',
            bg: pal.notice,
            fg: pal.noticeInk,
            border: pal.noticeEdge,
          ),
        LinkTargetStatus.emptySection => (
            labelKey: 'linkStatusEmptySection',
            bg: pal.notice,
            fg: pal.noticeInk,
            border: pal.noticeEdge,
          ),
        LinkTargetStatus.hidden => (
            labelKey: 'linkStatusHidden',
            bg: pal.alertGround,
            fg: pal.alert,
            border: pal.alert.withValues(alpha: 0.3),
          ),
        LinkTargetStatus.expired => (
            labelKey: 'linkStatusExpired',
            bg: pal.alertGround,
            fg: pal.alert,
            border: pal.alert.withValues(alpha: 0.3),
          ),
        LinkTargetStatus.disabledRoute => (
            labelKey: 'linkStatusDisabledRoute',
            bg: pal.alertGround,
            fg: pal.alert,
            border: pal.alert.withValues(alpha: 0.3),
          ),
        LinkTargetStatus.live => (
            labelKey: '',
            bg: pal.surfaceAlt,
            fg: pal.muted,
            border: pal.noticeEdge,
          ),
      };

  ({String messageKey, bool isAlert})? _inlineLinkWarningFor(String raw) {
    final norm = normalizeUrlInput(raw);
    if (norm.isEmpty || !isInternalAppLink(norm)) return null;
    final path = canonicalRoute(norm);
    if (path == null) return null;
    final preview = _currentLinkPreview();
    if (widget.linkTargetStatuses.containsKey(path) || (preview?.statuses.containsKey(path) ?? false)) {
      final status = _resolveLinkTargetStatus(path);
      return switch (status) {
        LinkTargetStatus.live => null,
        LinkTargetStatus.hidden => (messageKey: 'linkWarnHidden', isAlert: true),
        LinkTargetStatus.scheduled => (messageKey: 'linkWarnScheduled', isAlert: false),
        LinkTargetStatus.expired => (messageKey: 'linkWarnExpired', isAlert: true),
        LinkTargetStatus.emptySection => (messageKey: 'linkWarnEmptySection', isAlert: false),
        LinkTargetStatus.disabledRoute => (messageKey: 'linkWarnDisabledRoute', isAlert: true),
      };
    }
    final effective = _effectiveFeatures;
    final resolved = resolvePublicLink(
      norm,
      features: effective,
      pageSlugs: preview?.pageSlugs ?? widget.previewPageSlugs,
      categorySlugs: preview?.categorySlugs ?? widget.previewCategorySlugs,
    );
    if (resolved != null) return null;
    if (!effective.routeEnabled(path)) {
      return (messageKey: 'linkWarnDisabledRoute', isAlert: true);
    }
    if (path.startsWith('/page/')) {
      return (messageKey: 'linkWarnMissingPage', isAlert: false);
    }
    if (path.startsWith('/section/')) {
      return (messageKey: 'linkWarnMissingSection', isAlert: false);
    }
    return (messageKey: 'linkWarnDisabledRoute', isAlert: true);
  }

  Widget _inlineLinkWarning(BuildContext context, FieldDef f, String raw) {
    final warn = _inlineLinkWarningFor(raw);
    if (warn == null) return const SizedBox.shrink();
    final pal = context.pal;
    final bg = warn.isAlert ? pal.alertGround : pal.notice;
    final fg = warn.isAlert ? pal.alert : pal.noticeInk;
    final border = warn.isAlert ? pal.alert.withValues(alpha: 0.3) : pal.noticeEdge;
    return Container(
      key: ValueKey('linkWarn-${f.key}'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 17, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr(warn.messageKey),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  List<(String, String)> _pickerTargetsFor(BuildContext context) {
    final preview = _currentLinkPreview();
    if (preview != null) {
      return [
        for (final t in preview.targets) (t.path, context.pick(t.labelAr, t.labelEn)),
      ];
    }
    return widget.linkTargets;
  }

  /// "Pick a page…": custom pages, categories and built-in routes.
  Future<void> _pickLink(TextEditingController c) async {
    final epoch = _resetEpoch;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final pal = ctx.pal;
        return SimpleDialog(
          title: Text(ctx.tr('linkPickTitle')),
          children: [
            for (final t in _pickerTargetsFor(ctx))
              Builder(
                builder: (_) {
                  final status = _resolveLinkTargetStatus(t.$1);
                  final badge = status == LinkTargetStatus.live ? null : _linkStatusStyle(pal, status);
                  return SimpleDialogOption(
                    key: ValueKey('linkTarget-${t.$1}'),
                    onPressed: () => Navigator.pop(ctx, t.$1),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.$2,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: status == LinkTargetStatus.live ? null : pal.muted,
                                ),
                              ),
                            ),
                            if (badge != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                key: ValueKey('linkTargetStatus-${t.$1}'),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: badge.bg,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: badge.border),
                                ),
                                child: Text(
                                  ctx.tr(badge.labelKey),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: badge.fg,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Text(
                          t.$1,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(fontSize: 12, color: pal.muted),
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
    if (picked == null || !mounted || epoch != _resetEpoch) return;
    c.text = picked;
  }

  /// One dropdown option: its label, plus its one-line hint underneath when
  /// the field defines one (`opt_<field>_<option>_hint`), so each choice
  /// explains itself while picking.
  Widget _choiceOptionChild(FieldDef f, String option) {
    final hint = fieldChoiceHint(context, f, option);
    final label = Text(fieldChoiceLabel(context, f, option));
    if (hint.isEmpty) return label;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label,
        Text(
          hint,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: context.pal.muted),
        ),
      ],
    );
  }

  (String on, String off) _switchLabels(BuildContext context, FieldDef f) {
    return switch (f.key) {
      'visible' => (context.tr('switch_visible'), context.tr('switch_hidden')),
      'sample' => (context.tr('switch_sample'), context.tr('switch_confirmed')),
      'active' => (context.tr('switch_active'), context.tr('switch_stopped')),
      'replacesDay' => (context.tr('switch_replaces_on'), context.tr('switch_replaces_off')),
      'showInNav' => (context.tr('switch_nav_on'), context.tr('switch_nav_off')),
      'featured' => (context.tr('switch_featured_on'), context.tr('switch_featured_off')),
      _ => (context.tr('switch_enabled'), context.tr('switch_disabled')),
    };
  }

  Widget _replacesDayPreview(BuildContext context) {
    final normDate = normalizeDigits((_text['date']?.text ?? '').trim());
    final dateParts = isValidDate(normDate) ? parseFieldDateTime(normDate) : null;
    final parsedDate = dateParts == null ? null : CairoTime.at(dateParts.$1, dateParts.$2, dateParts.$3).toUtc();
    String normalizeTime(String? raw) {
      final v = (raw ?? '').trim();
      final t = v.isEmpty ? null : parseFieldTime(v);
      return t == null ? v : formatPickedTime(t.$1, t.$2);
    }
    final rawWeekday = _values['weekday'];
    final weekday = rawWeekday is int ? rawWeekday : null;

    final rawSeasonKey = _values['seasonKey'];
    final seasonKey = rawSeasonKey is String && rawSeasonKey.isNotEmpty ? rawSeasonKey : null;

    final replacing = Liturgy(
      id: widget.docId ?? 'draft',
      type: _values['type'] is String && (_values['type'] as String).isNotEmpty
          ? _values['type'] as String
          : (_text['type']?.text.trim().isNotEmpty == true ? _text['type']!.text.trim() : 'mass'),
      nameAr: _text['nameAr']?.text.trim() ?? '',
      nameEn: _text['nameEn']?.text.trim() ?? '',
      weekday: weekday,
      date: parsedDate,
      start: normalizeTime(_text['start']?.text),
      end: normalizeTime(_text['end']?.text),
      seasonKey: seasonKey,
      replacesDay: true,
      visible: _values['visible'] != false,
      sample: _values['sample'] == true,
    );

    final allLiturgies = [
      for (final d in widget.existingDocs)
        if (!isSoftDeleted(d.data)) Liturgy.fromMap(d.id, d.data),
    ];
    final hiddenLiturgies = liturgiesHiddenBy(replacing, allLiturgies, seasons: widget.seasons);

    final String heading;
    if (replacing.date != null) {
      final d = CairoTime.calendarDate(replacing.date!);
      final w = weekdayName(d.weekday, arabic: context.isAr);
      final dt = formatDate(d, arabic: context.isAr);
      heading = context.tr('replacesPreviewHeadingDate', {'d': '$w $dt'});
    } else if (replacing.weekday != null) {
      final w = weekdayName(replacing.weekday, arabic: context.isAr);
      heading = context.tr('replacesPreviewHeadingWeekday', {'w': w});
    } else {
      heading = context.tr('replacesPreviewHeadingFallback');
    }

    final String emptyNote;
    if (!replacing.visible) {
      emptyNote = context.tr('replacesPreviewHidden');
    } else if (replacing.date == null && replacing.weekday == null) {
      emptyNote = context.tr('replacesPreviewNoDay');
    } else {
      emptyNote = context.tr('replacesPreviewEmpty');
    }

    return Card(
      key: const ValueKey('replacesDayPreview'),
      color: context.pal.surfaceAlt.withValues(alpha: 0.5),
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: context.pal.goldText.withValues(alpha: 0.3)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline, size: 18, color: context.pal.goldText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    heading,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: context.pal.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (hiddenLiturgies.isEmpty)
              Text(emptyNote, style: TextStyle(color: context.pal.muted, fontSize: 12))
            else
              for (final l in hiddenLiturgies)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      const Text('• ', style: TextStyle(fontWeight: FontWeight.bold)),
                      Expanded(
                        child: Text(
                          context.pick(l.nameAr, l.nameEn),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                        ),
                      ),
                      Text(
                        context.isAr ? formatRangeArabic(l.start, l.end) : formatRangeLatin(l.start, l.end),
                        style: TextStyle(fontSize: 12, color: context.pal.muted),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _field(FieldDef f) => KeyedSubtree(
        key: _fieldKey(f.key),
        child: _fieldBody(f),
      );

  Widget _fieldBody(FieldDef f) {
    final label = _label(f);
    switch (f.type) {
      case FieldType.boolean:
        // The field's hint under the switch (e.g. `replacesDay`, ADR-050).
        final hint = context.pick(f.hintAr, f.hintEn);
        final (onLabel, offLabel) = _switchLabels(context, f);
        final locked = _isLockedByDonationBlock(f);
        final sw = AdminStateSwitch(
          key: ValueKey('field-${f.key}'),
          contentPadding: const EdgeInsetsDirectional.only(start: 4),
          title: Text(label),
          subtitle: hint.isEmpty ? null : Text(hint),
          value: _values[f.key] as bool,
          onLabel: onLabel,
          offLabel: offLabel,
          onChanged: locked
              ? null
              : (v) => setState(() {
                    _values[f.key] = v;
                    _markFieldEdited();
                  }),
        );
        if (f.key == 'replacesDay' && _values['replacesDay'] == true) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              sw,
              ListenableBuilder(
                listenable: Listenable.merge([
                  for (final k in const ['date', 'start', 'end', 'nameAr', 'nameEn', 'type'])
                    if (_text[k] != null) _text[k]!,
                ]),
                builder: (context, _) => _replacesDayPreview(context),
              ),
            ],
          );
        }
        return sw;
      case FieldType.weekday:
        return DropdownButtonFormField<int?>(
          key: ValueKey('field-${f.key}'),
          isExpanded: true, // long labels ellipsize at 320 px / 200% text
          initialValue: _values[f.key] as int?,
          decoration: InputDecoration(labelText: label),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('—')),
            for (var d = 1; d <= 7; d++)
              DropdownMenuItem<int?>(value: d, child: Text(weekdayName(d, arabic: context.isAr))),
          ],
          onChanged: (v) => setState(() {
            _values[f.key] = v;
            _markFieldEdited();
          }),
        );
      case FieldType.weekdays:
        final set = _values[f.key] as Set<int>;
        return _chipField(f, label, Wrap(spacing: 6, runSpacing: 6, children: [
          for (var d = 1; d <= 7; d++)
            FilterChip(
              label: Text(weekdayName(d, arabic: context.isAr)),
              selected: set.contains(d),
              checkmarkColor: context.pal.onBar,
              labelStyle: TextStyle(
                color: set.contains(d) ? context.pal.onBar : context.pal.primary,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (sel) => setState(() {
                sel ? set.add(d) : set.remove(d);
                _markFieldEdited();
              }),
            ),
        ]));
      case FieldType.choices:
        final set = _values[f.key] as Set<String>;
        return InputDecorator(
          key: ValueKey('field-${f.key}'),
          decoration: InputDecoration(
            labelText: label,
            helperText: context.pick(f.hintAr, f.hintEn).isEmpty ? null : context.pick(f.hintAr, f.hintEn),
            helperMaxLines: 4,
          ),
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final o in f.options)
              FilterChip(
                key: ValueKey('choice-${f.key}-$o'),
                label: Text(choiceLabel(context, o)),
                selected: set.contains(o),
                checkmarkColor: context.pal.onBar,
                labelStyle: TextStyle(
                  color: set.contains(o) ? context.pal.onBar : context.pal.primary,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: (sel) => setState(() {
                  sel ? set.add(o) : set.remove(o);
                  _markFieldEdited();
                }),
              ),
          ]),
        );
      case FieldType.dateList:
        return _dateListEditor(f, label);
      case FieldType.choice when f.dynamicOptions.isNotEmpty:
        final opts = widget.dynamicChoices[f.dynamicOptions] ?? const <(String, String)>[];
        final cur = _values[f.key] as String?;
        return DropdownButtonFormField<String?>(
          key: ValueKey('field-${f.key}'),
          focusNode: _focusNode(f.key),
          isExpanded: true,
          initialValue: cur,
          decoration: InputDecoration(labelText: label),
          validator: (v) => f.required && (v == null || v.isEmpty) ? context.tr('required') : null,
          items: [
            if (f.nullableChoice || cur == null) const DropdownMenuItem<String?>(value: null, child: Text('—')),
            for (final o in opts) DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
            // A value whose option is gone (e.g. a deleted category).
            if (cur != null && !opts.any((o) => o.$1 == cur))
              DropdownMenuItem<String?>(value: cur, child: Text(context.tr('noCategory'))),
          ],
          onChanged: _isLockedByDonationBlock(f)
              ? null
              : (v) => setState(() {
                    _values[f.key] = v;
                    if (widget.def?.name == 'liturgies' && f.key == 'seasonKey' && v != null && v.isNotEmpty) {
                      _clearLiturgyValidityFields();
                    }
                    _markFieldEdited(syncErrorSummary: true);
                  }),
        );
      case FieldType.choice:
        // The closed button is 24 px tall (`DropdownButtonFormField`
        // defaults to `isDense`), so a two-line option cannot render there:
        // when a field defines per-option hints, the closed button shows
        // the plain one-line label while the open menu shows label + hint.
        final isSeasonKey = widget.def?.name == 'seasons' && f.key == 'key';
        final choiceItems = <DropdownMenuItem<String?>>[
          if (f.nullableChoice && !f.required) const DropdownMenuItem<String?>(value: null, child: Text('—')),
          for (final o in {...f.options, if (_values[f.key] != null) _values[f.key] as String})
            DropdownMenuItem<String?>(value: o, child: _choiceOptionChild(f, o)),
        ];
        final hasChoiceHints =
            f.options.any((o) => fieldChoiceHint(context, f, o).isNotEmpty);
        return DropdownButtonFormField<String?>(
          key: ValueKey('field-${f.key}'),
          focusNode: _focusNode(f.key),
          isExpanded: true, // long labels ellipsize at 320 px / 200% text
          initialValue: _values[f.key] as String?,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          hint: f.nullableChoice && f.required
              ? Text(context.tr(isSeasonKey ? 'selectSeasonType' : 'required'))
              : null,
          decoration: InputDecoration(
            labelText: label,
            helperText: context.pick(f.hintAr, f.hintEn).isEmpty ? null : context.pick(f.hintAr, f.hintEn),
            helperMaxLines: 4,
            helperStyle: context.pick(f.hintAr, f.hintEn).isEmpty
                ? null
                : TextStyle(fontSize: 13.5, color: context.pal.muted, height: 1.4),
          ),
          validator: (v) =>
              f.required && (v == null || v.isEmpty) ? context.tr(isSeasonKey ? 'seasonTypeRequired' : 'required') : null,
          items: choiceItems,
          selectedItemBuilder: hasChoiceHints
              ? (context) => [
                    for (final item in choiceItems)
                      item.value == null
                          ? const Text('—')
                          : Text(fieldChoiceLabel(context, f, item.value!)),
                  ]
              : null,
          onChanged: _isLockedByDonationBlock(f)
              ? null
              : (v) => setState(() {
                    _values[f.key] = v;
                    if (widget.def?.name == 'liturgies' && f.key == 'seasonKey' && v != null && v.isNotEmpty) {
                      _clearLiturgyValidityFields();
                    }
                    if (_isSeasonWorkspace && f.key == 'key' && v != null && v.isNotEmpty) {
                      _applySeasonWorkspaceDefaults(v);
                    }
                    _markFieldEdited(syncErrorSummary: true);
                  }),
        );
      case FieldType.objectList:
        return _objectList(f);
      case FieldType.image:
        return _imageEditor(f);
      case FieldType.imageList:
        return _galleryEditor(f);
      default:
        final input = _textField(
          f,
          _text[f.key]!,
          focusNode: _focusNode(f.key),
          readOnly: _isLockedByDonationBlock(f),
        );
        if (widget.def?.name == 'alerts' && f.key == 'priority') {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AlertPriorityPresets(
                controller: _text[f.key]!,
                onSelect: (v) {
                  _text[f.key]!.text = '$v';
                  setState(_markFieldEdited);
                },
              ),
              input,
            ],
          );
        }
        if (widget.def?.name == 'alerts' && f.key == 'endsAt') {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AlertExpiryPresets(
                controller: _text[f.key]!,
                now: _wsNow,
                onSelect: (formatted) {
                  _text[f.key]!.text = formatted;
                  setState(_markFieldEdited);
                },
              ),
              input,
              ListenableBuilder(
                listenable: _text[f.key]!,
                builder: (context, _) {
                  if (_values['active'] != true || _text[f.key]!.text.trim().isNotEmpty) {
                    return const SizedBox.shrink();
                  }
                  return _warningCard(
                    context,
                    key: const Key('alert-no-endsAt-warning'),
                    message: context.tr('alertNoEndWarning'),
                  );
                },
              ),
            ],
          );
        }
        return input;
    }
  }

  /// [FieldType.dateList]: one chip per date (× removes it) and an «add a
  /// date» chip that opens the date picker (ADR-051).
  Widget _dateListEditor(FieldDef f, String label) {
    final set = _values[f.key] as Set<String>;
    final dates = set.toList()..sort();
    return _chipField(f, label, Wrap(spacing: 6, runSpacing: 6, children: [
      for (final d in dates)
        InputChip(
          key: ValueKey('date-${f.key}-$d'),
          label: Text(_dateChipLabel(d)),
          onDeleted: () => setState(() {
            set.remove(d);
            _markFieldEdited();
          }),
          deleteButtonTooltipMessage: context.tr('delete'),
        ),
      if (set.length < f.maxRows)
        ActionChip(
          key: ValueKey('dateAdd-${f.key}'),
          avatar: Icon(Icons.add_rounded, size: 18, color: context.pal.primary),
          label: Text(context.tr('addDate')),
          onPressed: () async {
            final epoch = _resetEpoch;
            final now = CairoTime.now();
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime(now.year, now.month, now.day),
              firstDate: DateTime(2000),
              // The rules accept 20xx years only (validReplaceDates; CodeRabbit on PR #44).
              lastDate: DateTime(2099, 12, 31),
              helpText: label,
            );
            if (picked == null || !mounted || epoch != _resetEpoch) return;
            setState(() {
              set.add(formatPickedDate(picked.year, picked.month, picked.day));
              _markFieldEdited();
            });
          },
        ),
    ]));
  }

  /// A wrapping heading above a chip box. [InputDecorator.labelText] floats
  /// inside a fixed-height row and clips long Arabic headings at 320 px RTL,
  /// so [FieldType.weekdays] and [FieldType.dateList] render it as a plain
  /// [Text] that wraps, with the schema hint under it (ADR-140).
  Widget _chipField(FieldDef f, String label, Widget child) {
    final hint = context.pick(f.hintAr, f.hintEn);
    final headingStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
          color: context.pal.ink,
          fontWeight: FontWeight.w600,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, key: ValueKey('heading-${f.key}'), style: headingStyle),
        if (hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: Text(hint,
                style: TextStyle(fontSize: 13.5, color: context.pal.muted, height: 1.4)),
          ),
        InputDecorator(
          key: ValueKey('field-${f.key}'),
          decoration: const InputDecoration(),
          child: child,
        ),
      ],
    );
  }

  /// «١٢ يوليو ٢٠٢٧» / "12 July 2027" for a stored 'YYYY-MM-DD'.
  String _dateChipLabel(String ymd) {
    final m = dateRe.firstMatch(ymd);
    if (m == null) return ymd;
    return formatDate(DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)), arabic: context.isAr);
  }

  Future<void> _pickImage(FieldDef f) => _pickFromDevice(f.key, (enc) => _pending[f.key] = enc);

  Future<void> _pickFromLibrary(FieldDef f) async {
    final media = widget.media;
    if (media == null) return;
    final epoch = _resetEpoch;
    final item = await showMediaPickerDialog(
      context,
      media: media,
      currentDocPath: _effectiveDocPath,
    );
    if (item == null || !mounted || epoch != _resetEpoch) return;
    _flushPendingUndoDispose(hideSnack: true);
    setState(() {
      _pending.remove(f.key);
      _values[f.key] = MediaImage.inline(item.id, w: item.w, h: item.h).toMap();
      _markFieldEdited();
    });
  }

  /// Adds a picked photo to the [FieldType.imageList] field [f] (uploaded on save).
  Future<void> _pickGalleryImage(FieldDef f) =>
      _pickFromDevice(f.key, (enc) => _gallery[f.key]!.add(_GalleryEntry(null, enc, _ctrl(''))));

  Future<void> _pickGalleryFromLibrary(FieldDef f) async {
    final media = widget.media;
    if (media == null) return;
    final epoch = _resetEpoch;
    final item = await showMediaPickerDialog(
      context,
      media: media,
      currentDocPath: _effectiveDocPath,
    );
    if (item == null || !mounted || epoch != _resetEpoch) return;
    final list = _gallery[f.key];
    if (list == null || list.length >= f.maxRows) return;
    setState(() {
      list.add(_GalleryEntry(MediaImage.inline(item.id, w: item.w, h: item.h), null, _ctrl('')));
      _markFieldEdited();
    });
  }

  Future<void> _addGalleryUrl(FieldDef f) async {
    final epoch = _resetEpoch;
    final url = await showDialog<String>(context: context, builder: (_) => const _ImageUrlDialog(initial: ''));
    if (url == null || !mounted || epoch != _resetEpoch) return;
    setState(() {
      _gallery[f.key]!.add(_GalleryEntry(MediaImage.url(normalizeMediaUrlForStorage(url)), null, _ctrl('')));
      _markFieldEdited();
    });
  }

  /// Picks, resizes and compresses an image, then hands it to [onReady]
  /// (inside setState). [key] marks the field as busy meanwhile.
  Future<void> _pickFromDevice(String key, void Function(EncodedImage enc) onReady) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    String msg(String k) => context.tr(k);
    final tooLarge = msg('imageTooLarge'), invalid = msg('imageInvalid'), empty = msg('imageEmpty');
    final epoch = _resetEpoch;
    final Uint8List? bytes;
    try {
      bytes = await widget.pickImage();
    } catch (e) {
      if (mounted && epoch == _resetEpoch) {
        messenger?.showSnackBar(SnackBar(content: Text(invalid)));
      }
      return;
    }
    if (bytes == null || !mounted || epoch != _resetEpoch) return;
    if (bytes.isEmpty) {
      if (mounted && epoch == _resetEpoch) {
        messenger?.showSnackBar(SnackBar(content: Text(empty)));
      }
      return;
    }
    setState(() => _processing = key);
    try {
      final enc = await widget.prepareImage(bytes);
      final err = validateMediaBytes(enc.length);
      if (err != null) throw const ImageTooLargeException();
      if (!mounted || epoch != _resetEpoch) return;
      _flushPendingUndoDispose(hideSnack: true);
      setState(() {
        onReady(enc);
        _markFieldEdited();
      });
    } on ImageTooLargeException {
      if (mounted && epoch == _resetEpoch) {
        messenger?.showSnackBar(SnackBar(content: Text(tooLarge)));
      }
    } catch (_) {
      if (mounted && epoch == _resetEpoch) {
        messenger?.showSnackBar(SnackBar(content: Text(invalid)));
      }
    } finally {
      if (mounted && epoch == _resetEpoch && _processing == key) setState(() => _processing = null);
    }
  }

  Future<void> _askImageUrl(FieldDef f) async {
    final current = MediaImage.fromMap(_values[f.key]);
    // A stored link that is not usable any more is offered back for editing,
    // so fixing it does not mean retyping it from scratch.
    final initial = current?.source == MediaSource.url ? current!.url : (invalidImageUrl(_values[f.key]) ?? '');
    final epoch = _resetEpoch;
    final url = await showDialog<String>(
      context: context,
      builder: (_) => _ImageUrlDialog(initial: initial),
    );
    if (url == null || !mounted || epoch != _resetEpoch) return;
    _flushPendingUndoDispose(hideSnack: true);
    setState(() {
      _pending.remove(f.key);
      _values[f.key] = MediaImage.url(normalizeMediaUrlForStorage(url)).toMap();
      _markFieldEdited();
    });
  }

  void _removeImage(FieldDef f) {
    final rawValue = _values[f.key];
    final prevValue = rawValue is Map ? Map<String, dynamic>.from(rawValue) : rawValue;
    final prevPending = _pending[f.key];
    if (prevValue == null && prevPending == null) return;
    setState(() {
      _pending.remove(f.key);
      _values[f.key] = null;
      _markFieldEdited(syncErrorSummary: true);
    });
    _showRemovalUndoSnack(
      message: context.tr('imageRemovedUndo'),
      onUndo: () {
        if (_values[f.key] != null || _pending[f.key] != null) return;
        setState(() {
          _values[f.key] = prevValue;
          if (prevPending != null) {
            _pending[f.key] = prevPending;
          } else {
            _pending.remove(f.key);
          }
          _markFieldEdited(syncErrorSummary: true);
        });
      },
      onDispose: () {},
    );
  }

  String _currentImageStatus(MediaImage current) {
    if (current.isRemote) return ltrIsolate(current.url);
    final label = context.tr('imageUploaded');
    if (current.w != null && current.h != null && current.w! > 0 && current.h! > 0) {
      return '$label • ${ltrIsolate('${current.w}×${current.h}')}';
    }
    return label;
  }

  Widget _imageEditor(FieldDef f) {
    final pending = _pending[f.key];
    final current = MediaImage.fromMap(_values[f.key]);
    // A stored link that is not usable any more: the field shows the error
    // (not an empty placeholder) and keeps both fixes available — a new link
    // or removing the image.
    final invalidUrl = current == null ? invalidImageUrl(_values[f.key]) : null;
    final busy = _processing == f.key;
    final imgLocked = busy || _saving || _isLockedByDonationBlock(f);
    final hasImage = pending != null || current != null || invalidUrl != null;
    final placeholder = Icon(Icons.image_outlined, size: 40, color: context.pal.muted);
    final Widget preview = pending != null
        ? Image.memory(pending.bytes, key: const Key('imagePreviewPending'), fit: BoxFit.cover)
        : current != null
            ? MediaImageView(image: current, loader: widget.media?.load, placeholder: Center(child: placeholder))
            : Center(child: placeholder);
    final kb = (pending?.length ?? 0) / 1000;
    final status = busy
        ? context.tr('imageProcessing')
        : pending != null
            ? '${context.tr('imagePending')} • ${context.tr('imageSize', {
                'w': '${pending.w}',
                'h': '${pending.h}',
                'kb': kb.toStringAsFixed(0)
              })}'
            : invalidUrl != null
                ? context.tr('invalidCoverImage')
                : current == null
                    ? context.tr('imageNone')
                    : _currentImageStatus(current);
    // Narrow screens or large text: preview above the status and buttons.
    final stack = MediaQuery.sizeOf(context).width < 420 || MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.5;    final previewBox = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 96,
        height: 96,
        color: context.pal.surfaceAlt,
        child: busy ? const Center(child: CircularProgressIndicator(strokeWidth: 2)) : preview,
      ),
    );
    final controls = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // A staged replacement means the stored bad link is no longer the
      // state: the status shows the pending upload, not the error.
      Text(status,
          key: const Key('imageStatus'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: invalidUrl != null && pending == null ? context.pal.alert : context.pal.muted, fontSize: 12, fontWeight: invalidUrl != null && pending == null ? FontWeight.w700 : null)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(
          key: const Key('imageUploadBtn'),
          onPressed: widget.media == null || imgLocked ? null : () => _pickImage(f),
          icon: const Icon(Icons.upload_rounded),
          label: Text(context.tr('imageUpload')),
        ),
        OutlinedButton.icon(
          key: const Key('imageLibraryBtn'),
          onPressed: widget.media == null || imgLocked ? null : () => _pickFromLibrary(f),
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(context.tr('imageLibrary')),
        ),
        OutlinedButton.icon(
          key: const Key('imageUrlBtn'),
          onPressed: imgLocked ? null : () => _askImageUrl(f),
          icon: const Icon(Icons.link_rounded),
          label: Text(context.tr('imageUseUrl')),
        ),
        if (hasImage)
          TextButton.icon(
            key: const Key('imageRemoveBtn'),
            onPressed: imgLocked ? null : () => _removeImage(f),
            icon: Icon(Icons.delete_outline, color: context.pal.alert),
            label: Text(context.tr('imageRemove'), style: TextStyle(color: context.pal.alert)),
          ),
      ]),
      if (widget.media == null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(context.tr('imageUploadUnavailable'),
              style: TextStyle(color: context.pal.muted, fontSize: 12)),
        ),
    ]);
    return InputDecorator(
      key: ValueKey('field-${f.key}'),
      decoration: InputDecoration(labelText: _label(f), helperText: context.tr('imageHint'), helperMaxLines: 3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ?_hintWarning(f),
        if (stack)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            previewBox,
            const SizedBox(height: 12),
            controls,
          ])
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            previewBox,
            const SizedBox(width: 12),
            Expanded(child: controls),
          ]),
        if (hasImage) ...[
          const SizedBox(height: 10),
          TextField(
            key: const Key('imageAltInput'),
            controller: _text[f.key],
            enabled: !imgLocked,
            maxLength: MediaLimits.maxAltLength,
            decoration: InputDecoration(labelText: context.tr('imageAlt')),
          ),
        ],
      ]),
    );
  }

  /// A field's own warning (e.g. BR-11 on meetings' photos), shown above
  /// its image controls; null when the field has none.
  Widget? _hintWarning(FieldDef f) {
    final hint = context.pick(f.hintAr, f.hintEn);
    if (hint.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.warning_amber_rounded, color: context.pal.alert, size: 20),
        const SizedBox(width: 6),
        Expanded(
          child: Text(hint,
              key: ValueKey('fieldHint-${f.key}'),
              style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ),
      ]),
    );
  }

  static const _groupTitles = {
    FieldGroup.program: 'groupProgram',
    FieldGroup.details: 'groupDetails',
    FieldGroup.media: 'groupMedia',
    FieldGroup.location: 'groupLocation',
    FieldGroup.contacts: 'groupContacts',
    FieldGroup.hero: 'groupHero',
    FieldGroup.history: 'groupHistory',
    FieldGroup.assistantWelcome: 'groupAssistantWelcome',
    FieldGroup.assistantFaqs: 'groupAssistantFaqs',
    FieldGroup.assistantStyle: 'groupAssistantStyle',
    FieldGroup.assistantTechnical: 'groupAssistantTechnical',
  };
  static const _groupIcons = {
    FieldGroup.program: Icons.campaign_outlined,
    FieldGroup.details: Icons.article_outlined,
    FieldGroup.media: Icons.photo_library_outlined,
    FieldGroup.location: Icons.place_outlined,
    FieldGroup.contacts: Icons.contact_phone_outlined,
    FieldGroup.hero: Icons.auto_stories_outlined,
    FieldGroup.history: Icons.history_edu_outlined,
    FieldGroup.assistantWelcome: Icons.waving_hand_outlined,
    FieldGroup.assistantFaqs: Icons.quiz_outlined,
    FieldGroup.assistantStyle: Icons.tune_outlined,
    FieldGroup.assistantTechnical: Icons.lock_outline,
  };

  /// A collapsible card for one detail-page group. Collapsed fields stay
  /// mounted (maintainState) so the form still validates and collects them.
  Widget _groupCard(FieldGroup g) {
    final fields = [for (final f in widget.fields) if (f.group == g && _isShown(f, _values)) f];
    final isTechnical = g == FieldGroup.assistantTechnical;
    final expandedByDefault = g == FieldGroup.assistantWelcome || g == FieldGroup.assistantFaqs;
    return Card(
      key: ValueKey('groupCard-${g.name}'),
      color: isTechnical ? context.pal.surfaceAlt : null,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: ValueKey('group-${g.name}'),
        controller: _groupCtl[g],
        initiallyExpanded: expandedByDefault,
        maintainState: true,
        leading: Icon(_groupIcons[g], color: isTechnical ? context.pal.muted : context.pal.primary),
        title: Text(
          context.tr(_groupTitles[g]!),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: isTechnical ? context.pal.muted : context.pal.primary,
          ),
        ),
        subtitle: isTechnical ? null : _pills(g, fields),
        childrenPadding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasAssistantFaqs && (g == FieldGroup.assistantFaqs || g == FieldGroup.assistantStyle))
            _assistantBudgetMeter(context, group: g),
          if (g == FieldGroup.assistantStyle && _text.containsKey('instructions')) _tonePresetPicker(context),
          for (final f in fields) Padding(padding: const EdgeInsets.only(bottom: 12), child: _field(f)),
        ],
      ),
    );
  }

  int _assistantPackedLength() {
    final persona = _text['instructions']?.text ?? '';
    final rows = _rows['faqs'] ?? const <_Row>[];
    final faqs = [
      for (final r in rows)
        AssistantFaq(
          question: r.text['q']?.text ?? '',
          answer: r.text['a']?.text ?? '',
        ),
    ];
    return formatAssistantInstructions(persona: persona, faqs: faqs).length;
  }

  Widget _assistantBudgetMeter(BuildContext context, {required FieldGroup group}) {
    final listenables = <Listenable>[
      ?_text['instructions'],
      for (final r in _rows['faqs'] ?? const <_Row>[]) ...[?r.text['q'], ?r.text['a']],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ListenableBuilder(
        listenable: Listenable.merge(listenables),
        builder: (context, _) => _buildAssistantBudgetCard(context, group: group, used: _assistantPackedLength()),
      ),
    );
  }

  ({Color accent, Color bg, Color border, IconData icon}) _budgetStyle(
    OccasionColors pal, {
    required bool overLimit,
    required bool approaching,
  }) {
    if (overLimit) {
      return (
        accent: pal.alert,
        bg: pal.alert.withValues(alpha: 0.08),
        border: pal.alert.withValues(alpha: 0.55),
        icon: Icons.error_outline_rounded,
      );
    }
    if (approaching) {
      return (
        accent: pal.goldText,
        bg: pal.goldText.withValues(alpha: 0.1),
        border: pal.goldText.withValues(alpha: 0.45),
        icon: Icons.warning_amber_rounded,
      );
    }
    return (
      accent: pal.primary,
      bg: pal.surfaceAlt,
      border: pal.muted.withValues(alpha: 0.25),
      icon: Icons.text_fields_rounded,
    );
  }

  Widget _buildAssistantBudgetCard(BuildContext context, {required FieldGroup group, required int used}) {
    const max = AssistantLimits.instructionsMax;
    const warnAt = (max * 85) ~/ 100;
    final overLimit = used > max;
    final approaching = !overLimit && used >= warnAt;
    final pal = context.pal;
    final st = _budgetStyle(pal, overLimit: overLimit, approaching: approaching);
    final countText = context.tr('assistantBudgetCount', {'count': formatWesternBidi('$used / $max')});
    final warningText = overLimit
        ? context.tr('assistantBudgetOver', {'n': formatWesternBidi('${used - max}')})
        : (approaching ? context.tr('assistantBudgetApproaching') : null);
    return Container(
      key: Key('assistant-budget-${group.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: st.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(st.icon, size: 16, color: st.accent),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      context.tr('assistantBudgetLabel'),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: pal.ink),
                    ),
                  ),
                ],
              ),
              Text(
                countText,
                key: Key('assistant-budget-count-${group.name}'),
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: st.accent),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (used / max).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: pal.muted.withValues(alpha: 0.16),
              valueColor: AlwaysStoppedAnimation<Color>(st.accent),
            ),
          ),
          if (warningText != null) ...[
            const SizedBox(height: 6),
            Text(
              warningText,
              key: Key('assistant-budget-warning-${group.name}'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: overLimit ? FontWeight.w700 : FontWeight.w600,
                color: st.accent,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tonePresetPicker(BuildContext context) {
    final ctrl = _text['instructions']!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ListenableBuilder(
        listenable: ctrl,
        builder: (context, _) {
          final current = ctrl.text.trim();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('assistantTonePresetLabel'),
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.pal.muted),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final preset in assistantTonePresets)
                    ChoiceChip(
                      key: ValueKey('tone-preset-${preset.id}'),
                      label: Text(context.pick(preset.labelAr, preset.labelEn)),
                      selected: current == preset.instructions,
                      onSelected: (selected) {
                        ctrl.text = selected ? preset.instructions : '';
                        setState(_markFieldEdited);
                      },
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// Live status pills under a group title ("Enabled", "3 fields", "4 photos").
  Widget _pills(FieldGroup g, List<FieldDef> fields) {
    List<String> labels() {
      switch (g) {
        case FieldGroup.details:
          final rows = [for (final f in fields) if (f.type == FieldType.objectList) ..._rows[f.key]!];
          return [
            if (fields.any((f) => f.key == 'detailsEnabled'))
              context.tr(_values['detailsEnabled'] == true ? 'pillEnabled' : 'pillDisabled'),
            if (rows.isNotEmpty) context.tr('pillFields', {'n': '${rows.length}'}),
          ];
        case FieldGroup.assistantFaqs:
          final count = _rows['faqs']?.length ?? 0;
          return [context.tr(count > 0 ? 'pillFaqs' : 'pillEmpty', {'n': '$count'})];
        case FieldGroup.media:
          final photos = [for (final f in fields) if (f.type == FieldType.imageList) ..._gallery[f.key]!].length;
          final cover = widget.fields.any(
              (f) => f.type == FieldType.image && (_pending.containsKey(f.key) || MediaImage.fromMap(_values[f.key]) != null));
          return [
            if (photos > 0) context.tr('pillPhotos', {'n': '$photos'}),
            if (cover) context.tr('pillCover'),
            if (photos == 0 && !cover) context.tr('pillNoPhotos'),
          ];
        case FieldGroup.program:
        case FieldGroup.location:
        case FieldGroup.contacts:
        case FieldGroup.hero:
        case FieldGroup.history:
        case FieldGroup.assistantWelcome:
        case FieldGroup.assistantStyle:
        case FieldGroup.assistantTechnical:
        case FieldGroup.basic:
          final n = [
            for (final f in fields)
              if (_text[f.key] case final TextEditingController c when c.text.trim().isNotEmpty)
                f
              else if (f.type == FieldType.objectList && (_rows[f.key]?.isNotEmpty ?? false))
                f
              // A chosen venue / audience counts too (CodeRabbit review on PR #32).
              else if (f.type == FieldType.choice && '${_values[f.key] ?? ''}'.isNotEmpty && g == FieldGroup.program)
                f,
          ].length;
          return [context.tr(n > 0 ? 'pillFilled' : 'pillEmpty', {'n': '$n'})];
      }
    }

    Widget wrap() => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(spacing: 6, runSpacing: 4, children: [for (final l in labels()) _Pill(l)]),
        );
    // Text counts follow typing (the form only rebuilds on its first edit).
    final controllers = [for (final f in fields) ?_text[f.key]];
    return switch (g) {
      FieldGroup.program ||
      FieldGroup.location ||
      FieldGroup.contacts ||
      FieldGroup.hero ||
      FieldGroup.history ||
      FieldGroup.assistantWelcome ||
      FieldGroup.assistantStyle =>
        ListenableBuilder(listenable: Listenable.merge(controllers), builder: (_, _) => wrap()),
      _ => wrap(),
    };
  }

  Widget _galleryEditor(FieldDef f) {
    final list = _gallery[f.key]!;
    final busy = _processing == f.key;
    final full = list.length >= f.maxRows;
    final stack = MediaQuery.sizeOf(context).width < 420 || MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.5;
    return InputDecorator(
      key: ValueKey('field-${f.key}'),
      decoration: InputDecoration(
        labelText: _label(f),
        helperText: context.tr('galleryHint', {'n': '${f.maxRows}'}),
        helperMaxLines: 4,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ?_hintWarning(f),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(context.tr('galleryEmpty'), style: TextStyle(color: context.pal.muted, fontSize: 12)),
          ),
        for (var i = 0; i < list.length; i++) _galleryItem(f, list, i, stack),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            key: const Key('galleryUploadBtn'),
            onPressed: widget.media == null || busy || _saving || full ? null : () => _pickGalleryImage(f),
            icon: const Icon(Icons.upload_rounded),
            label: Text(context.tr('galleryUpload')),
          ),
          OutlinedButton.icon(
            key: const Key('galleryLibraryBtn'),
            onPressed: widget.media == null || busy || _saving || full ? null : () => _pickGalleryFromLibrary(f),
            icon: const Icon(Icons.photo_library_outlined),
            label: Text(context.tr('imageLibrary')),
          ),
          OutlinedButton.icon(
            key: const Key('galleryUrlBtn'),
            onPressed: busy || _saving || full ? null : () => _addGalleryUrl(f),
            icon: const Icon(Icons.link_rounded),
            label: Text(context.tr('galleryAddUrl')),
          ),
          Text(context.tr('galleryCount', {'n': '${list.length}', 'max': '${f.maxRows}'}),
              key: const Key('galleryCount'), style: TextStyle(color: context.pal.muted, fontSize: 12)),
          if (busy) const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (widget.media == null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(context.tr('imageUploadUnavailable'),
                style: TextStyle(color: context.pal.muted, fontSize: 12)),
          ),
      ]),
    );
  }

  void _removeGalleryItem(FieldDef f, int index) {
    final list = _gallery[f.key];
    if (list == null || index < 0 || index >= list.length) return;
    late final _GalleryEntry removed;
    setState(() {
      removed = list.removeAt(index);
      _markFieldEdited();
    });
    _showRemovalUndoSnack(
      message: context.tr('galleryPhotoRemovedUndo'),
      onUndo: () => setState(() {
        final current = _gallery[f.key];
        if (current == null || current.length >= f.maxRows) {
          removed.alt.dispose();
          return;
        }
        final idx = index.clamp(0, current.length);
        current.insert(idx, removed);
        _markFieldEdited();
      }),
      onDispose: removed.alt.dispose,
    );
  }

  Widget _galleryItem(FieldDef f, List<_GalleryEntry> list, int i, bool stack) {
    final g = list[i];
    final placeholder = Center(child: Icon(Icons.image_outlined, size: 32, color: context.pal.muted));
    final preview = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 72,
        height: 72,
        color: context.pal.surfaceAlt,
        child: g.pending != null
            ? Image.memory(g.pending!.bytes, key: const Key('galleryPreviewPending'), fit: BoxFit.cover)
            : MediaImageView(image: g.image!, loader: widget.media?.load, placeholder: placeholder),
      ),
    );
    void move(int to) => setState(() {
          list.insert(to, list.removeAt(i));
          _markFieldEdited();
        });
    final locked = _saving || _processing != null;
    final controls = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(context.tr('galleryPhoto', {'n': '${i + 1}'}), style: const TextStyle(fontWeight: FontWeight.w700)),
      TextField(
        key: ValueKey('galleryAlt-$i'),
        controller: g.alt,
        maxLength: MediaLimits.maxAltLength,
        decoration: InputDecoration(labelText: context.tr('imageAlt')),
      ),
      const SizedBox(height: 4),
      Wrap(spacing: 4, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        IconButton(
          key: ValueKey('galleryUp-$i'),
          tooltip: context.tr('moveEarlier'),
          onPressed: i == 0 || locked ? null : () => move(i - 1),
          icon: const Icon(Icons.arrow_upward),
        ),
        IconButton(
          key: ValueKey('galleryDown-$i'),
          tooltip: context.tr('moveLater'),
          onPressed: i == list.length - 1 || locked ? null : () => move(i + 1),
          icon: const Icon(Icons.arrow_downward),
        ),
        TextButton.icon(
          key: ValueKey('galleryRemove-$i'),
          onPressed: locked ? null : () => _removeGalleryItem(f, i),
          icon: Icon(Icons.delete_outline, color: context.pal.alert),
          label: Text(context.tr('galleryRemove'), style: TextStyle(color: context.pal.alert)),
        ),
      ]),
    ]);
    return Card(
      key: ObjectKey(g),
      color: context.pal.background,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: stack
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [preview, const SizedBox(height: 8), controls])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                preview,
                const SizedBox(width: 12),
                Expanded(child: controls),
              ]),
      ),
    );
  }

  String? _methodSnippet(_Row row) {
    final labelAr = row.text['labelAr']?.text ?? (row.values['labelAr']?.toString() ?? '');
    final labelEn = row.text['labelEn']?.text ?? (row.values['labelEn']?.toString() ?? '');
    final isolated = ltrIsolate(row.text['value']?.text ?? (row.values['value']?.toString() ?? ''));
    final label = context.pick(labelAr.trim(), labelEn.trim());
    if (label.isNotEmpty && isolated.isNotEmpty) return '$label · $isolated';
    if (label.isNotEmpty) return label;
    return isolated;
  }

  String _collapsibleRowType(FieldDef f, _Row row) =>
      f.key == 'methods' ? (row.values['type']?.toString() ?? '') : _blockTypeOf(row);

  String _addObjectRowLabel(FieldDef f, int count) {
    if (f.key == 'blocks') {
      return context.tr('addBlockCount', {
        'n': '$count',
        'max': '${f.maxRows}',
      });
    }
    return context.tr(f.key == 'methods' ? 'addMethod' : 'addRow');
  }

  Future<bool> _confirmRemoveMethod(_Row row) async {
    final snippet = _methodSnippet(row) ?? '';
    final typeLabel = choiceLabel(context, row.values['type']?.toString() ?? '');
    final name = snippet.isNotEmpty
        ? snippet
        : (typeLabel.isNotEmpty ? typeLabel : context.tr('emptyBlockSnippet'));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('confirm-remove-method-dialog'),
        title: Text(context.tr('confirmRemoveMethodTitle')),
        content: Text(context.tr('confirmRemoveMethodBody', {'name': name})),
        actions: [
          TextButton(
            key: const ValueKey('confirm-remove-method-cancel'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            key: const ValueKey('confirm-remove-method-ok'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: ctx.pal.alert,
              foregroundColor: ctx.pal.onAlert,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('remove')),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  String? _blockSnippet(_Row row) {
    final type = _blockTypeOf(row);
    if (type == BlockTypes.list) {
      return blockSnippetSummary(
        type: type,
        textAr: [for (final it in row.listItems) it.arCtrl.text].join(PageBlock.listSeparator),
        textEn: widget.englishEnabled
            ? [for (final it in row.listItems) it.enCtrl.text].join(PageBlock.listSeparator)
            : '',
        account: row.listStyle,
        isAr: context.isAr,
      );
    }
    if (type == BlockTypes.details) {
      final d = row.detailsDraft;
      if (d == null) return '';
      final encoded = PageBlock.details(
        summaryAr: d.summaryArCtrl.text,
        bodyAr: d.bodyArCtrl.text,
        summaryEn: widget.englishEnabled ? d.summaryEnCtrl.text : '',
        bodyEn: widget.englishEnabled ? d.bodyEnCtrl.text : '',
      );
      return blockSnippetSummary(
        type: type,
        textAr: encoded.textAr,
        textEn: encoded.textEn,
        isAr: context.isAr,
      );
    }
    return blockSnippetSummary(
      type: type,
      textAr: row.text['textAr']?.text ?? (row.values['textAr']?.toString() ?? ''),
      textEn: widget.englishEnabled
          ? (row.text['textEn']?.text ?? (row.values['textEn']?.toString() ?? ''))
          : '',
      url: type == BlockTypes.image
          ? (row.text['imageUrl']?.text ?? '')
          : (row.text['url']?.text ?? (row.values['url']?.toString() ?? '')),
      account: row.text['account']?.text ?? (row.values['account']?.toString() ?? ''),
      instapay: row.text['instapay']?.text ?? (row.values['instapay']?.toString() ?? ''),
      wallet: row.text['wallet']?.text ?? (row.values['wallet']?.toString() ?? ''),
      isAr: context.isAr,
    );
  }

  void _moveObjectRow(FieldDef f, int index, int delta) {
    if (_isActionLocked) return;
    final rows = _rows[f.key]!;
    final target = index + delta;
    if (target < 0 || target >= rows.length) return;
    setState(() {
      final moved = rows.removeAt(index);
      rows.insert(target, moved);
      if (f.collapsibleRows) {
        final expanded = _expandedRow[f.key];
        if (expanded == index) {
          _expandedRow[f.key] = target;
        } else if (expanded == target) {
          _expandedRow[f.key] = index;
        }
      }
      _markFieldEdited();
    });
  }

  Future<void> _removeObjectRow(FieldDef f, int index) => _actionGuard.runExclusive(() async {
        if (_saving || _reverting) return;
        final initialRows = _rows[f.key];
        if (initialRows == null || index < 0 || index >= initialRows.length) return;
        final row = initialRows[index];
        if (identical(widget.fields, seasonSettingsDoc.fields) && (f.key == 'venues' || f.key == 'audiences')) {
          final key = row.text['key']?.text.trim() ?? '';
          if (key.isNotEmpty) {
            final fieldKey = f.key == 'venues' ? 'venue' : 'audience';
            List<AdminDoc> docs = widget.linkedServices;
            if (docs.isEmpty) {
              final loader = AdminLiturgiesScope.maybeOf(context);
              if (loader != null) {
                try {
                  docs = await loader().timeout(const Duration(seconds: 3));
                } catch (_) {
                  docs = const [];
                }
              }
            }
            if (!mounted) return;
            final usedCount =
                docs.where((d) => !isSoftDeleted(d.data) && '${d.data[fieldKey] ?? ''}'.trim() == key).length;
            if (usedCount > 0) {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  key: const Key('programOptionInUseDialog'),
                  title: Text(context.tr('programOptionInUseTitle')),
                  content: Text(context.tr('programOptionInUseBody', {'c': '$usedCount', 'key': key})),
                  actions: [
                    TextButton(
                      key: const Key('programOptionInUse-cancel'),
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(context.tr('cancel')),
                    ),
                    FilledButton(
                      key: const Key('programOptionInUse-confirm'),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(context.tr('remove')),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !mounted) return;
            }
          }
        }
        if (f.key == 'methods') {
          final confirmed = await _confirmRemoveMethod(row);
          if (!confirmed || !mounted) return;
        }
        if (!mounted) return;
        final rows = _rows[f.key];
        if (rows == null) return;
        final removeIdx = rows.indexOf(row);
        if (removeIdx < 0) return;
        final removed = rows[removeIdx];
        setState(() {
          rows.removeAt(removeIdx);
          if (_pendingErrorFocus != null && removed.ownsFocusNode(_pendingErrorFocus!.focusNode)) {
            _clearPendingErrorFocus();
          }
          if (f.collapsibleRows) {
            final expanded = _expandedRow[f.key];
            if (expanded == removeIdx) {
              _expandedRow[f.key] = null;
            } else if (expanded != null && expanded > removeIdx) {
              _expandedRow[f.key] = expanded - 1;
            }
          }
          _markFieldEdited(syncErrorSummary: true);
        });
        if (f.key == 'blocks' || f.key == 'methods') {
          final restoreIdx = removeIdx;
          _showRemovalUndoSnack(
            message: context.tr(f.key == 'methods' ? 'methodRemovedUndo' : 'blockRemovedUndo'),
            onUndo: () {
              final current = _rows[f.key];
              if (current == null || current.length >= f.maxRows) {
                removed.dispose();
                return;
              }
              setState(() {
                final idx = restoreIdx.clamp(0, current.length);
                current.insert(idx, removed);
                if (f.collapsibleRows) _expandedRow[f.key] = idx;
                _markFieldEdited(syncErrorSummary: true);
              });
            },
            onDispose: removed.dispose,
          );
        } else {
          removed.dispose();
        }
      });

  void _removeFaqRow(FieldDef f, int index) {
    if (_isActionLocked) return;
    final rows = _rows[f.key];
    if (rows == null || index < 0 || index >= rows.length) return;
    late final _Row removed;
    setState(() {
      removed = rows.removeAt(index);
      _markFieldEdited(syncErrorSummary: true);
    });
    _showRemovalUndoSnack(
      message: context.tr('faqRemovedUndo'),
      onUndo: () => setState(() {
        final current = _rows[f.key];
        if (current == null || current.length >= f.maxRows) {
          removed.dispose();
          return;
        }
        final idx = index.clamp(0, current.length);
        current.insert(idx, removed);
        _markFieldEdited(syncErrorSummary: true);
      }),
      onDispose: removed.dispose,
    );
  }

  Widget _faqListEditor(FieldDef f) {
    final rows = _rows[f.key]!;
    final hint = context.pick(f.hintAr, f.hintEn);
    final actionLocked = _isActionLocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(hint, style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
          ),
        if (rows.isEmpty) _faqEmptyState(f, rows),
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 560;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < rows.length; i++)
                  Padding(
                    key: ObjectKey(rows[i]),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _faqRow(f, rows, i, wide: wide),
                  ),
              ],
            );
          },
        ),
        if (rows.length < f.maxRows)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const Key('faq-add-row'),
              icon: const Icon(Icons.add, size: 18),
              label: Text(context.tr('assistantAddFaqRow')),
              onPressed: actionLocked
                  ? null
                  : () {
                      _flushPendingUndoDispose(hideSnack: true);
                      setState(() {
                        rows.add(_Row.from(f.subFields, const {}, _markDirty));
                        _markFieldEdited();
                      });
                    },
            ),
          ),
      ],
    );
  }

  Widget _faqRow(
    FieldDef f,
    List<_Row> rows,
    int i, {
    required bool wide,
  }) {
    final qDef = f.subFields.first;
    final aDef = f.subFields[1];
    final row = rows[i];
    final qField = TextFormField(
      key: Key('faq-q-$i'),
      controller: row.text['q'],
      focusNode: row.focusFor('q'),
      maxLength: qDef.effectiveMaxLength,
      decoration: InputDecoration(
        labelText: _label(qDef),
        isDense: true,
      ),
      validator: (v) => _validate(qDef, v),
    );
    final aField = TextFormField(
      key: Key('faq-a-$i'),
      controller: row.text['a'],
      focusNode: row.focusFor('a'),
      minLines: 2,
      maxLines: 5,
      keyboardType: TextInputType.multiline,
      maxLength: aDef.effectiveMaxLength,
      decoration: InputDecoration(
        labelText: _label(aDef),
        isDense: true,
      ),
      validator: (v) => _validate(aDef, v),
    );
    final removeBtn = IconButton(
      key: Key('faq-remove-$i'),
      tooltip: context.tr('assistantRemoveFaqRow'),
      icon: Icon(Icons.delete_outline, color: context.pal.muted, size: 20),
      onPressed: _isActionLocked ? null : () => _removeFaqRow(f, i),
    );
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: KeyedSubtree(key: row.keyFor('q'), child: qField)),
          const SizedBox(width: 8),
          Expanded(flex: 4, child: KeyedSubtree(key: row.keyFor('a'), child: aField)),
          const SizedBox(width: 4),
          removeBtn,
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.pal.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.pal.muted.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: KeyedSubtree(key: row.keyFor('q'), child: qField)),
              removeBtn,
            ],
          ),
          const SizedBox(height: 8),
          KeyedSubtree(key: row.keyFor('a'), child: aField),
        ],
      ),
    );
  }

  void _addStarterFaq(FieldDef f, List<_Row> rows, AssistantFaq template) {
    if (_isActionLocked || rows.length >= f.maxRows) return;
    _flushPendingUndoDispose(hideSnack: true);
    setState(() {
      rows.add(_Row.from(f.subFields, {'q': template.question, 'a': template.answer}, _markDirty));
      _markFieldEdited();
    });
  }

  Widget _faqEmptyState(FieldDef f, List<_Row> rows) {
    final pal = context.pal;
    final actionLocked = _isActionLocked;
    return Container(
      key: const Key('faq-empty-state'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.muted.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('assistantFaqEmptyTitle'),
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: pal.ink),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr('assistantFaqEmptyHint'),
            style: TextStyle(fontSize: 12.5, color: pal.muted),
          ),
          const SizedBox(height: 10),
          Text(
            context.tr('assistantFaqStartersLabel'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pal.primary),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < assistantStarterFaqTemplates.length; i++)
                OutlinedButton.icon(
                  key: Key('faq-starter-$i'),
                  style: OutlinedButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: const Icon(Icons.add_circle_outline, size: 18),
                  label: Text(assistantStarterFaqTemplates[i].question),
                  onPressed: actionLocked ? null : () => _addStarterFaq(f, rows, assistantStarterFaqTemplates[i]),
                ),
            ],
          ),
        ],
      ),
    );
  }

  bool _isMissingRequiredBlockError(_Row r, String? err) {
    if (err == null) return false;
    if (err == 'required' || err == 'blockParagraphRequired' || err == 'blockDonationRequired') {
      return true;
    }
    if (err == 'blockImageUrl') {
      return (r.text['imageUrl']?.text ?? '').trim().isEmpty;
    }
    return false;
  }

  bool _collapsibleRowHasError(FieldDef f, _Row r, int i, List<_Row> rows) {
    final rowMap = {for (final e in r.text.entries) e.key: e.value.text};
    for (final sf in f.subFields) {
      if (!_isShown(sf, r.values)) continue;
      if (sf.type == FieldType.choice) {
        if (_showErrorSummary && sf.required && (r.values[sf.key] == null || '${r.values[sf.key]}'.isEmpty)) {
          return true;
        }
      } else if (sf.type == FieldType.image) {
        final blockErr = _blockSubFieldError(f, sf, r);
        if (blockErr != null && (_showErrorSummary || !_isMissingRequiredBlockError(r, blockErr))) {
          return true;
        }
      } else if (sf.type != FieldType.boolean && sf.type != FieldType.imageList) {
        final rc = r.text[sf.key];
        if (rc != null && (_showErrorSummary || rc.text.trim().isNotEmpty) && validateFieldValue(sf, rc.text) != null) {
          return true;
        }
        if (_showErrorSummary &&
            f.rowRequireAnyOf.isNotEmpty &&
            f.rowRequireAnyOf.first == sf.key &&
            validateRowAnyOf(f, rowMap) != null) {
          return true;
        }
        if (f.rowNotBefore?.key == sf.key && validateRowOrder(f, rowMap) != null) return true;
        if (f.rowUniqueKey == sf.key &&
            validateRowUnique(f, [for (final x in rows) x.text[sf.key]?.text ?? ''], i) != null) {
          return true;
        }
        final blockErr = _blockSubFieldError(f, sf, r);
        if (blockErr != null && (_showErrorSummary || !_isMissingRequiredBlockError(r, blockErr))) {
          return true;
        }
        final methodErr = _methodSubFieldError(f, sf, r);
        if (methodErr != null && (_showErrorSummary || (r.text[sf.key]?.text.trim().isNotEmpty ?? false))) {
          return true;
        }
      }
    }
    if (f.key == 'blocks' && r.values['type'] == BlockTypes.list) {
      final issues = _listIssuesForRow(r);
      final hasVisible = _showErrorSummary
          ? issues.isNotEmpty
          : issues.any((it) => it.code != 'blockListEmpty' && it.code != 'blockListItemRequired');
      if (hasVisible) return true;
    }
    if (f.key == 'blocks' && r.values['type'] == BlockTypes.details) {
      final issues = _detailsIssuesForRow(r);
      final hasVisible = _showErrorSummary
          ? issues.isNotEmpty
          : issues.any((it) => it.code != 'blockDetailsSummaryRequired' && it.code != 'blockDetailsBodyRequired');
      if (hasVisible) return true;
    }
    return false;
  }

  List<Widget> _collapsibleRowHeaderPill(BuildContext context, FieldDef f, int index, _Row row) => [
        Text(
          '${index + 1}.',
          style: TextStyle(fontWeight: FontWeight.bold, color: context.pal.muted),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: context.pal.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              choiceLabel(context, _collapsibleRowType(f, row)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.pal.primary, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ];

  Widget _objectList(FieldDef f) {
    if (f.key == 'faqs') return _faqListEditor(f);
    final rows = _rows[f.key]!;
    final lockBlocks = _hasLockedDonationBlock && f.key == 'blocks';
    final actionLocked = _isActionLocked;
    return InputDecorator(
      decoration: InputDecoration(labelText: _label(f)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < rows.length; i++)
          if (f.collapsibleRows && _expandedRow[f.key] != i)
            Builder(builder: (context) {
              final methodErr = f.key == 'methods' ? _methodRowErrorText(context, rows[i], i) : null;
              final rowHasError = methodErr != null || _collapsibleRowHasError(f, rows[i], i, rows);
              return Card(
                key: ObjectKey(rows[i]),
                color: context.pal.background,
                margin: const EdgeInsets.only(bottom: 8),
                shape: rowHasError
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: context.pal.alert),
                      )
                    : null,
                child: InkWell(
                  onTap: () => setState(() => _expandedRow[f.key] = i),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            ..._collapsibleRowHeaderPill(context, f, i, rows[i]),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Builder(builder: (context) {
                                final snippet = f.key == 'methods' ? _methodSnippet(rows[i]) : _blockSnippet(rows[i]);
                                if (snippet == null) return const SizedBox.shrink();
                                final isEmpty = snippet.isEmpty;
                                return Text(
                                  isEmpty ? context.tr('emptyBlockSnippet') : '· $snippet',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: isEmpty ? context.pal.muted : context.pal.ink,
                                    fontStyle: isEmpty ? FontStyle.italic : FontStyle.normal,
                                  ),
                                );
                              }),
                            ),
                          ],
                        ),
                        if (rowHasError)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: AdminPanelErrorBadge(key: ValueKey('collapsed-row-error-${f.key}-$i')),
                            ),
                          ),
                        const SizedBox(height: 4),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: context.tr('moveUp'),
                                  icon: const Icon(Icons.arrow_upward, size: 20),
                                  onPressed: actionLocked || lockBlocks || i == 0 ? null : () => _moveObjectRow(f, i, -1),
                                ),
                                IconButton(
                                  tooltip: context.tr('moveDown'),
                                  icon: const Icon(Icons.arrow_downward, size: 20),
                                  onPressed:
                                      actionLocked || lockBlocks || i == rows.length - 1 ? null : () => _moveObjectRow(f, i, 1),
                                ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!lockBlocks)
                                  IconButton(
                                    tooltip: context.tr('remove'),
                                    icon: Icon(Icons.delete_outline, color: context.pal.alert, size: 20),
                                    onPressed: actionLocked ? null : () => _removeObjectRow(f, i),
                                  ),
                                IconButton(
                                  tooltip: context.tr(f.key == 'methods' ? 'expandMethod' : 'expandBlock'),
                                  icon: const Icon(Icons.expand_more, size: 20),
                                  onPressed: () => setState(() => _expandedRow[f.key] = i),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (methodErr != null) _collapsedMethodErrorBanner(context, i, methodErr),
                      ],
                    ),
                  ),
                ),
              );
            })
          else
            Card(
              key: ObjectKey(rows[i]),
              color: context.pal.background,
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(children: [
                  if (f.collapsibleRows)
                    InkWell(
                      onTap: () => setState(() => _expandedRow[f.key] = null),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            ..._collapsibleRowHeaderPill(context, f, i, rows[i]),
                            const Spacer(),
                            IconButton(
                              tooltip: context.tr(f.key == 'methods' ? 'collapseMethod' : 'collapseBlock'),
                              icon: const Icon(Icons.expand_less, size: 20),
                              onPressed: () => setState(() => _expandedRow[f.key] = null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  for (final sf in f.subFields)
                    if (_isShown(sf, rows[i].values))
                    KeyedSubtree(
                      key: rows[i].keyFor(sf.key),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: switch (sf.type) {
                          FieldType.boolean => AdminStateSwitch(
                              contentPadding: EdgeInsets.zero,
                              title: Text(_label(sf)),
                              value: rows[i].values[sf.key] as bool,
                              onLabel: _switchLabels(context, sf).$1,
                              offLabel: _switchLabels(context, sf).$2,
                              onChanged: lockBlocks
                                  ? null
                                  : (v) => setState(() {
                                        rows[i].values[sf.key] = v;
                                        _markFieldEdited();
                                      }),
                            ),
                          FieldType.choice => Builder(builder: (context) {
                              final currentChoice = rows[i].values[sf.key] as String?;
                              final lockEditorDonation = lockBlocks ||
                                  (!widget.isOwner &&
                                      widget.def?.name == 'pages' &&
                                      sf.key == 'type' &&
                                      currentChoice == BlockTypes.donation);
                              return DropdownButtonFormField<String>(
                                focusNode: rows[i].focusFor(sf.key),
                                isExpanded: true,
                                initialValue: currentChoice,
                                decoration: InputDecoration(labelText: _label(sf)),
                                items: [
                                  for (final o in sf.options)
                                    if (widget.isOwner ||
                                        widget.def?.name != 'pages' ||
                                        sf.key != 'type' ||
                                        o != BlockTypes.donation ||
                                        currentChoice == BlockTypes.donation)
                                      DropdownMenuItem(value: o, child: Text(choiceLabel(context, o))),
                                ],
                                onChanged: lockEditorDonation
                                    ? null
                                    : (v) => setState(() {
                                          final prevType = rows[i].values[sf.key]?.toString();
                                          rows[i].values[sf.key] = v;
                                          if (f.key == 'blocks' && sf.key == 'type' && v != prevType) {
                                            if (!widget.englishEnabled &&
                                                (prevType == BlockTypes.list ||
                                                    prevType == BlockTypes.details ||
                                                    prevType == BlockTypes.donation)) {
                                              rows[i].text['textEn']?.text = '';
                                              rows[i].text['warningEn']?.text = '';
                                            }
                                            if (v == BlockTypes.list && rows[i].listItems.isEmpty) {
                                              rows[i].listStyle = ListStyles.bullet;
                                              rows[i].listItems.add(ListItemDraft.from());
                                            }
                                            if (v == BlockTypes.details) {
                                              rows[i].detailsDraft ??= DetailsDraft.from();
                                            }
                                          }
                                          _markFieldEdited(syncErrorSummary: true);
                                        }),
                              );
                            }),
                          _ => IgnorePointer(
                              ignoring: lockBlocks ||
                                  (!widget.isOwner &&
                                      widget.def?.name == 'pages' &&
                                      rows[i].values['type'] == BlockTypes.donation),
                              child: _textField(
                                sf,
                                rows[i].text[sf.key]!,
                                focusNode: rows[i].focusFor(sf.key),
                                readOnly: lockBlocks ||
                                    (!widget.isOwner &&
                                        widget.def?.name == 'pages' &&
                                        rows[i].values['type'] == BlockTypes.donation),
                              rowError: f.rowRequireAnyOf.isNotEmpty && f.rowRequireAnyOf.first == sf.key
                                  ? () {
                                      final err = validateRowAnyOf(f, {
                                        for (final e in rows[i].text.entries) e.key: e.value.text,
                                      });
                                      return err == null ? null : context.tr(err);
                                    }
                                  : f.rowNotBefore?.key == sf.key
                                      ? () {
                                          final err = validateRowOrder(f, {
                                            for (final e in rows[i].text.entries) e.key: e.value.text,
                                          });
                                          return err == null ? null : context.tr(err);
                                        }
                                      : f.rowUniqueKey == sf.key
                                          ? () {
                                              final err = validateRowUnique(
                                                  f, [for (final r in rows) r.text[sf.key]?.text ?? ''], i);
                                              return err == null ? null : context.tr(err);
                                            }
                                          : f.key == 'blocks'
                                              ? () {
                                                  final err = _blockSubFieldError(f, sf, rows[i]);
                                                  return err == null ? null : context.tr(err);
                                                }
                                              : f.key == 'methods'
                                                  ? () {
                                                      final err = _methodSubFieldError(f, sf, rows[i]);
                                                      return err == null ? null : context.tr(err);
                                                    }
                                                  : null),
                            ),
                        },
                      ),
                    ),
                  if (f.key == 'blocks' && rows[i].values['type'] == BlockTypes.list)
                    KeyedSubtree(
                      key: rows[i].keyFor('list'),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ListBlockEditor(
                          blockIndex: i,
                          style: rows[i].listStyle,
                          items: rows[i].listItems,
                          englishEnabled: widget.englishEnabled,
                          readOnly: lockBlocks,
                          onStyleChanged: (style) => setState(() {
                            rows[i].listStyle = style;
                            _markFieldEdited(syncErrorSummary: true);
                          }),
                          onChanged: _markDirty,
                          onAddItem: () {
                            if (rows[i].listItems.length >= listBlockMaxItems) return;
                            _flushPendingUndoDispose(hideSnack: true);
                            final draft = ListItemDraft.from();
                            setState(() {
                              rows[i].listItems.add(draft);
                              _markFieldEdited(syncErrorSummary: true);
                            });
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted && draft.arFocus.canRequestFocus) {
                                draft.arFocus.requestFocus();
                              }
                            });
                          },
                          onRemoveItem: (itemIdx) {
                            final row = rows[i];
                            final removed = row.listItems[itemIdx];
                            setState(() {
                              row.listItems.removeAt(itemIdx);
                              if (_pendingErrorFocus != null &&
                                  (identical(removed.arFocus, _pendingErrorFocus!.focusNode) ||
                                      identical(removed.enFocus, _pendingErrorFocus!.focusNode))) {
                                _clearPendingErrorFocus();
                              }
                              _markFieldEdited(syncErrorSummary: true);
                            });
                            _showRemovalUndoSnack(
                              message: context.tr('listItemRemovedUndo'),
                              onUndo: () {
                                final currentRows = _rows[f.key];
                                if (currentRows == null ||
                                    !currentRows.contains(row) ||
                                    row.listItems.length >= listBlockMaxItems) {
                                  removed.dispose();
                                  return;
                                }
                                setState(() {
                                  final idx = itemIdx.clamp(0, row.listItems.length);
                                  row.listItems.insert(idx, removed);
                                  _markFieldEdited(syncErrorSummary: true);
                                });
                              },
                              onDispose: removed.dispose,
                            );
                          },
                          onMoveItem: (from, to) => setState(() {
                            final moved = rows[i].listItems.removeAt(from);
                            rows[i].listItems.insert(to, moved);
                            _markFieldEdited(syncErrorSummary: true);
                          }),
                          itemErrorText: _showErrorSummary
                              ? (itemIdx, isEn) {
                                  for (final issue in _listIssuesForRow(rows[i])) {
                                    if (issue.itemIndex == itemIdx && issue.isEn == isEn) {
                                      return context.tr(issue.code);
                                    }
                                  }
                                  return null;
                                }
                              : null,
                          blockErrorText: _showErrorSummary ? _listBlockErrorText(rows[i]) : null,
                        ),
                      ),
                    ),
                  if (f.key == 'blocks' &&
                      rows[i].values['type'] == BlockTypes.details &&
                      rows[i].detailsDraft != null)
                    KeyedSubtree(
                      key: rows[i].keyFor('details'),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: DetailsBlockEditor(
                          blockIndex: i,
                          draft: rows[i].detailsDraft!,
                          englishEnabled: widget.englishEnabled,
                          readOnly: lockBlocks,
                          onChanged: _markDirty,
                          fieldErrorText: _showErrorSummary
                              ? (field, isEn) {
                                  for (final issue in _detailsIssuesForRow(rows[i])) {
                                    if (issue.field == field && issue.isEn == isEn) {
                                      return context.tr(issue.code);
                                    }
                                  }
                                  return null;
                                }
                              : null,
                        ),
                      ),
                    ),
                  // Wrap: at 320 px / 200% text the buttons flow onto two lines.
                  Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: context.tr('moveUp'),
                      onPressed: actionLocked || lockBlocks || i == 0 ? null : () => _moveObjectRow(f, i, -1),
                      icon: const Icon(Icons.arrow_upward),
                    ),
                    IconButton(
                      tooltip: context.tr('moveDown'),
                      onPressed: actionLocked || lockBlocks || i == rows.length - 1 ? null : () => _moveObjectRow(f, i, 1),
                      icon: const Icon(Icons.arrow_downward),
                    ),
                    ]),
                    if (!lockBlocks &&
                        (widget.isOwner ||
                            widget.def?.name != 'pages' ||
                            rows[i].values['type'] != BlockTypes.donation))
                      TextButton.icon(
                        onPressed: actionLocked ? null : () => _removeObjectRow(f, i),
                        icon: Icon(Icons.delete_outline, color: context.pal.alert),
                        label: Text(context.tr('remove'), style: TextStyle(color: context.pal.alert)),
                      ),
                  ]),
                ]),
              ),
            ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: lockBlocks ? context.tr('donationPageOwnerOnlyTooltip') : '',
            child: OutlinedButton.icon(
              onPressed: actionLocked || lockBlocks || rows.length >= f.maxRows
                  ? null
                  : () {
                      if (f.key == 'blocks' || f.key == 'methods') _flushPendingUndoDispose(hideSnack: true);
                      setState(() {
                        rows.add(_Row.from(f.subFields, const {}, _markDirty, isNew: true));
                        if (f.collapsibleRows) {
                          _expandedRow[f.key] = rows.length - 1;
                        }
                        _markFieldEdited();
                      });
                    },
              icon: const Icon(Icons.add),
              label: Text(_addObjectRowLabel(f, rows.length)),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _advancedCard(List<FieldDef> fields) {
    return Card(
      key: const ValueKey('groupCard-advanced'),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const ValueKey('group-advanced'),
        controller: _advancedCtl,
        maintainState: true,
        leading: Icon(Icons.tune_rounded, color: context.pal.primary),
        title: Text(context.tr('advancedOptions'),
            style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.primary)),
        childrenPadding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final f in fields) Padding(padding: const EdgeInsets.only(bottom: 12), child: _field(f)),
        ],
      ),
    );
  }

  FeatureSettings get _effectiveFeatures => _liveFeatures.effectiveAt(_wsNow());

  bool? _parentCategoryVisibleFor(String collection, Map<String, dynamic> data) {
    final cid = '${data['categoryId'] ?? ''}'.trim();
    if (cid.isEmpty) return null;
    if (collection == 'entries') {
      return widget.hiddenCategoryIds.contains(cid) ? false : null;
    }
    if (collection == 'pages') {
      final placement = '${data['placement'] ?? ''}'.trim();
      if (placement == PagePlacements.section && widget.hiddenCategoryIds.contains(cid)) {
        return false;
      }
    }
    return null;
  }

  AdminEffectiveVisibility? _parentVisibilityBlocker() {
    final def = widget.def;
    if (def == null) return null;
    final data = <String, dynamic>{
      if (_values.containsKey('status')) 'status': _values['status'],
      if (_values.containsKey('visible')) 'visible': _values['visible'],
      if (_values.containsKey('active')) 'active': _values['active'],
      if (_values.containsKey('placement')) 'placement': _values['placement'],
      if (_values.containsKey('categoryId')) 'categoryId': _values['categoryId'],
    };
    return evaluateAdminVisibility(
      AdminVisibilityInput(
        collection: def.name,
        data: data,
        features: _liveFeatures,
        now: _wsNow(),
        parentCategoryVisible: _parentCategoryVisibleFor(def.name, data),
      ),
    ).parentBlocker;
  }

  bool get _canPreviewPage => widget.def?.name == 'pages' && widget.popOnSave;

  bool? _categoryHasContent(String collection) {
    if (collection != 'categories') return null;
    final id = _effectiveDocId;
    final map = widget.categoryHasContentById;
    if (id == null || map == null || !map.containsKey(id)) return null;
    return map[id];
  }

  bool get _canCopyWhatsApp {
    final def = widget.def;
    if (def == null) return false;
    final isSlugDoc = def.name == 'pages' || def.name == 'categories';
    if (isSlugDoc && !_persisted) return false;
    final collected = collect();
    return adminSectionShareUrl(
          _effectiveFeatures,
          AdminShareItem(
            collection: def.name,
            docId: _effectiveDocId,
            data: collected,
            now: _wsNow(),
            categoryHasContent: _categoryHasContent(def.name),
            parentCategoryVisible: _parentCategoryVisibleFor(def.name, collected),
          ),
        ) !=
        null;
  }

  Future<void> _copyWhatsApp() {
    if (_isSeasonWorkspace || widget.def?.name == 'seasons') {
      return _openSeasonProgramWhatsAppShare();
    }
    return _actionGuard.runExclusive(() async {
      final def = widget.def;
      if (def == null) return;
      final collected = collect();
      final effectiveFeatures = _effectiveFeatures;
      final now = _wsNow();
      final catHasContent = _categoryHasContent(def.name);
      final parentCategoryVisible = _parentCategoryVisibleFor(def.name, collected);
      final warnings = adminDocShareWarnings(
        context,
        (
          collection: def.name,
          data: collected,
          features: effectiveFeatures,
          nowCairo: now,
          unsaved: _dirty || !_initialSaveCompleted,
          isHiddenOverride: null,
          categoryHasContent: catHasContent,
        ),
      );
      await showAdminWhatsAppShareSheet(
        context,
        features: effectiveFeatures,
        item: AdminShareItem(
          collection: def.name,
          docId: _effectiveDocId,
          data: collected,
          arabic: context.isAr,
          now: now,
          categoryHasContent: catHasContent,
          parentCategoryVisible: parentCategoryVisible,
        ),
        now: now,
        options: AdminWhatsAppShareOptions(warnings: warnings),
      );
    });
  }

  void _openPagePreview() {
    final collected = collect();
    final page = CustomPage.fromMap(widget.docId ?? 'preview', collected);
    final pendingHero = _pending['image'];
    final pendingAlt = _text['image']?.text.trim() ?? '';
    pushAdminRoute<void>(
      context,
      fullscreenDialog: true,
      builder: (_) => PagePreviewScreen(
        page: page,
        pendingHeroBytes: pendingHero?.bytes,
        pendingHeroAlt: pendingAlt,
        media: widget.media,
        englishEnabled: widget.englishEnabled,
        features: _effectiveFeatures,
        pageSlugs: _effectivePreviewPageSlugs,
        categorySlugs: _effectivePreviewCategorySlugs,
        now: _wsNow,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final embedded = !widget.popOnSave;
    final narrowTopBar = MediaQuery.sizeOf(context).width < 480;
    final advancedFields = [
      for (final f in widget.fields)
        if (f.group == FieldGroup.basic && f.advanced && _isShown(f, _values)) f,
    ];
    final summaryErrors = _showErrorSummary ? _collectErrors() : const <_FieldErrorEntry>[];
    final busy = _saving || _reverting;
    final actionLocked = busy || _actionGuard.isBusy;
    return UnsavedGuard(
      dirty: hasUnsavedWork,
      handlePop: widget.popOnSave,
      onBrowserBackDiscard: widget.popOnSave ? null : _resetToInitial,
      onConfirmedDiscard: _clearCurrentDraft,
      child: Scaffold(
        backgroundColor: context.pal.background,
        appBar: embedded
            ? null
            : AppBar(
                title: Text(widget.title),
                actions: [
                  if (_canPreviewPage)
                    narrowTopBar
                        ? IconButton(
                            key: const Key('editor-preview-top'),
                            tooltip: context.tr('previewPage'),
                            onPressed: actionLocked ? null : _openPagePreview,
                            icon: Icon(Icons.visibility_outlined, color: context.pal.ink),
                          )
                        : TextButton.icon(
                            key: const Key('editor-preview-top'),
                            onPressed: actionLocked ? null : _openPagePreview,
                            icon: Icon(Icons.visibility_outlined, size: 18, color: context.pal.ink),
                            label: Text(
                              context.tr('previewPage'),
                              style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w700),
                            ),
                          ),
                ],
              ),
        bottomNavigationBar: UnsavedBar(
          dirty: showBottomBar,
          saving: busy,
          disabled: _actionGuard.isBusy,
          message: _bottomBarMessage(context),
          onSave: save,
          onCancel: _handleCancel,
        ),
        body: Form(
          key: _formKey,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) {
              final target = _pendingErrorFocus;
              if (target == null) return false;
              if (_lastMaxScrollExtent == n.metrics.maxScrollExtent) return false;
              _lastMaxScrollExtent = n.metrics.maxScrollExtent;
              if (_pendingFocusSteps <= 0) {
                _clearPendingErrorFocus();
                return false;
              }
              _pendingFocusSteps--;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (_pendingErrorFocus == target) {
                  _applyErrorFocus(target, animate: false);
                }
              });
              return false;
            },
            child: SingleChildScrollView(
              controller: _scroll,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (embedded && (widget.title.isNotEmpty || widget.help.isNotEmpty))
                        AdminScreenHeader(
                          title: widget.title,
                          help: widget.help,
                          padding: const EdgeInsets.only(bottom: 12),
                        ),
                      if (widget.header != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: widget.header!,
                        ),
                      if (_remoteStale)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: AdminStaleDocBanner(
                            locked: isBusy,
                            onReload: _latestRemote == null ? null : _reloadRemote,
                          ),
                        ),
                      if (_pendingDraft != null) _draftRestoreBanner(context),
                      if (_draftSaveWarning)
                        AdminDraftSaveWarningBanner(
                          onDismiss: () => _setDraftSaveWarning(false),
                        ),
                      if (_hasLockedDonationBlock) _donationLockBanner(context),
                      if (_parentVisibilityBlocker() case final blocker?)
                        AdminParentVisibilityBanner(blocker: blocker),
                      if (_notice != null && _notice!.isNotEmpty) _noticeBanner(context, _notice!),
                      if (_saveError != null) _saveErrorBanner(context, _saveError!),
                      if (summaryErrors.isNotEmpty) _errorSummaryCard(context, summaryErrors),
                      for (final f in widget.fields)
                        if (f.group == FieldGroup.basic &&
                            !f.advanced &&
                            _isShown(f, _values) &&
                            !(_isSeasonWorkspace && f.key == 'replacesRegular'))
                          Padding(padding: const EdgeInsets.only(bottom: 12), child: _field(f)),
                      if (_isSeasonWorkspace && _hasInitialValues)
                        KeyedSubtree(
                          key: _wsProgramPanelKey,
                          child: ListenableBuilder(
                            listenable: _seasonDraftTick,
                            builder: (context, _) => _buildSeasonProgramPanel(context),
                          ),
                        ),
                      if (_isSeasonWorkspace && _hasInitialValues)
                        KeyedSubtree(
                          key: _wsBehaviorPanelKey,
                          child: _buildSeasonBehaviorPanel(context),
                        ),
                      if (widget.def?.name == 'facilities' && _hasInitialValues)
                        _facilityEmptyDetailHintBanner(context),
                      if (widget.def?.name == 'alerts' && _hasInitialValues)
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            for (final k in const ['titleAr', 'titleEn', 'bodyAr', 'bodyEn', 'link', 'startsAt', 'endsAt'])
                              if (_text[k] != null) _text[k]!,
                          ]),
                          builder: (context, _) {
                            final active = _values['active'] == true;
                            final visible = _values['visible'] == true;
                            final startsAtRaw = _text['startsAt']?.text ?? '';
                            final endsAtRaw = _text['endsAt']?.text ?? '';
                            final now = _wsNow();
                            final effectiveFeatures = _liveFeatures.effectiveAt(now);
                            final alertsSectionEnabled = effectiveFeatures.enabled(Sections.alerts);
                            final status = resolveAlertScheduleStatus(
                              active: active,
                              visible: visible,
                              startsAt: startsAtRaw,
                              endsAt: endsAtRaw,
                              now: now,
                            );
                            final previewStatus = !alertsSectionEnabled && status == AlertScheduleStatus.live
                                ? AlertScheduleStatus.hidden
                                : status;
                            final link = _text['link']?.text ?? '';
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AlertPublishStatusNotice(
                                  active: active,
                                  visible: visible,
                                  sectionEnabled: alertsSectionEnabled,
                                  startsAt: startsAtRaw,
                                  endsAt: endsAtRaw,
                                  now: now,
                                ),
                                AlertMobilePreviewCard(
                                  draft: AlertPreviewDraft(
                                    titleAr: _text['titleAr']?.text ?? '',
                                    titleEn: _text['titleEn']?.text ?? '',
                                    bodyAr: _text['bodyAr']?.text ?? '',
                                    bodyEn: _text['bodyEn']?.text ?? '',
                                    link: link,
                                    published: previewStatus == AlertScheduleStatus.live,
                                    status: previewStatus,
                                    image: MediaImage.fromMap(_values['image']),
                                    pendingImageBytes: _pending['image']?.bytes,
                                    imageLoader: widget.media?.load,
                                    linkStatus: evaluateAlertPreviewLink(
                                      link,
                                      features: effectiveFeatures,
                                      pageSlugs: _effectivePreviewPageSlugs,
                                      categorySlugs: _effectivePreviewCategorySlugs,
                                    ),
                                    englishEnabled: widget.englishEnabled,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      if (advancedFields.isNotEmpty) _advancedCard(advancedFields),
                      for (final g in FieldGroup.values)
                        if (g != FieldGroup.basic && widget.fields.any((f) => f.group == g && _isShown(f, _values)))
                          _groupCard(g),
                      if (widget.def?.name == 'seasons' && _hasInitialValues)
                        ListenableBuilder(
                          listenable: _seasonDraftTick,
                          builder: (context, _) {
                            final overlapping = overlappingActiveSeasons(
                              collect(),
                              existingDocs: widget.existingDocs,
                              docId: widget.docId,
                              rawStartsAt: _text['startsAt']?.text,
                              rawEndsAt: _text['endsAt']?.text,
                            );
                            if (overlapping.isEmpty) return const SizedBox.shrink();
                            return _seasonOverlapWarningBanner(context, overlapping);
                          },
                        ),
                      if (widget.def?.name == 'liturgies' && _hasInitialValues)
                        _liturgyOverlapBannerSection(context),
                      const SizedBox(height: 8),
                      if (_persisted && widget.def != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AdminFreshnessStamp(
                            key: const ValueKey('editor-freshness-stamp'),
                            updatedAt: _loadedUpdatedAt,
                            updatedBy: _shown?.updatedBy ?? '',
                            fontSize: 12,
                          ),
                        ),
                      if (_canRevert || _canPreviewPage || _canCopyWhatsApp)
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (_canCopyWhatsApp)
                              CopyWhatsAppButton(
                                key: const Key('editor-copy-whatsapp'),
                                onPressed: actionLocked ? null : _copyWhatsApp,
                              ),
                            if (_canRevert)
                              OutlinedButton.icon(
                                key: const Key('editor-revert-last-save'),
                                onPressed: actionLocked ? null : _handleRevert,
                                icon: _reverting
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.settings_backup_restore_rounded),
                                label: Text(context.tr(_reverting ? 'reverting' : 'revertLastSave')),
                              ),
                            if (_canPreviewPage)
                              OutlinedButton.icon(
                                key: const Key('editor-preview'),
                                onPressed: actionLocked ? null : _openPagePreview,
                                icon: const Icon(Icons.visibility_outlined),
                                label: Text(context.tr('previewPage')),
                              ),
                          ],
                        ),
                      const SizedBox(height: 40),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  }
}

class _FieldErrorEntry {
  final String id;
  final String label;
  final FieldGroup? group;
  final bool advanced;
  final GlobalKey fieldKey;
  final FocusNode focusNode;
  const _FieldErrorEntry({
    required this.id,
    required this.label,
    required this.fieldKey,
    required this.focusNode,
    this.group,
    this.advanced = false,
  });
}

/// Asks for an https image link (owns its controller, so it is disposed
/// only after the dialog's closing animation).
class _ImageUrlDialog extends StatefulWidget {
  final String initial;
  const _ImageUrlDialog({required this.initial});

  @override
  State<_ImageUrlDialog> createState() => _ImageUrlDialogState();
}

class _ImageUrlDialogState extends State<_ImageUrlDialog> {
  late final _ctrl = TextEditingController(text: widget.initial);
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _ok() {
    if (_formKey.currentState!.validate()) {
      Navigator.pop(context, normalizeMediaUrlForStorage(_ctrl.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(context.tr('imageUseUrl')),
        content: Form(
          key: _formKey,
          child: TextFormField(
            key: const Key('imageUrlInput'),
            controller: _ctrl,
            autofocus: true,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: context.tr('imageUrlLabel'), hintText: '/media/… · https://…'),
            validator: (v) =>
                isValidImageUrl(normalizeMediaUrlForStorage(v ?? '')) ? null : context.tr('invalidUrl'),
            onFieldSubmitted: (_) => _ok(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
          FilledButton(key: const Key('imageUrlOk'), onPressed: _ok, child: Text(context.tr('ok'))),
        ],
      );
}

/// One photo of a [FieldType.imageList] field: a stored image or a picked
/// file waiting to be uploaded on save, plus its alt text.
class _GalleryEntry {
  MediaImage? image;
  EncodedImage? pending;
  final TextEditingController alt;
  _GalleryEntry(this.image, this.pending, this.alt);

  /// The `image` map with the edited alt text; a picked file not uploaded yet
  /// is a `pending` marker (replaced on save).
  Map<String, dynamic> collect() {
    final a = alt.text.trim();
    if (pending != null) return {'source': MediaSource.inline, 'pending': true, if (a.isNotEmpty) 'alt': a};
    final img = image!;
    final normalizedUrl = img.isRemote ? normalizeMediaUrlForStorage(img.url) : img.url;
    return img.copyWith(url: normalizedUrl, alt: a).toMap();
  }
}

/// A small status label under a group title.
class _Pill extends StatelessWidget {
  final String text;
  const _Pill(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: context.pal.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.pal.primary.withValues(alpha: 0.35)),
        ),
        child: Text(text, style: TextStyle(fontSize: 12, color: context.pal.primary, fontWeight: FontWeight.w700)),
      );
}

class _Row {
  final Map<String, TextEditingController> text = {};
  final Map<String, Object?> values = {};
  final Map<String, FocusNode> focus = {};
  final Map<String, GlobalKey> keys = {};
  final Map<String, dynamic> initial = {};
  final List<FieldDef> fields;
  late final bool _hasTypeField = fields.any((f) => f.key == 'type');
  String listStyle = ListStyles.bullet;
  final List<ListItemDraft> listItems = [];
  DetailsDraft? detailsDraft;
  _Row(this.fields);

  FocusNode focusFor(String k) => focus.putIfAbsent(k, () => FocusNode());
  GlobalKey keyFor(String k) => keys.putIfAbsent(k, () => GlobalKey());

  bool ownsFocusNode(FocusNode node) =>
      focus.values.contains(node) ||
      listItems.any((it) => identical(it.arFocus, node) || identical(it.enFocus, node)) ||
      (detailsDraft?.ownsFocusNode(node) ?? false);

  bool ownsFieldKey(GlobalKey key) =>
      keys.values.contains(key) ||
      listItems.any((it) => identical(it.arKey, key) || identical(it.enKey, key)) ||
      (detailsDraft?.ownsFieldKey(key) ?? false);

  factory _Row.from(List<FieldDef> fields, Map data, VoidCallback onChange, {bool isNew = false}) {
    final r = _Row(fields);
    final storageKeyCounts = <String, int>{};
    for (final f in fields) {
      storageKeyCounts[f.effectiveStorageKey] = (storageKeyCounts[f.effectiveStorageKey] ?? 0) + 1;
    }
    for (final f in fields) {
      final isSharedHidden = (storageKeyCounts[f.effectiveStorageKey] ?? 0) > 1 &&
          f.showWhen != null &&
          !f.showWhen!.value.contains(r.values[f.showWhen!.key]);
      var v = isSharedHidden
          ? ''
          : (data.containsKey(f.key) ? data[f.key] : data[f.effectiveStorageKey]);
      if (isNew && f.key == 'id' && f.hidden && (v == null || v.toString().trim().isEmpty)) {
        v = DayEvent.generateRandomId();
      }
      switch (f.type) {
        case FieldType.boolean:
          r.values[f.key] = v is bool ? v : (isNew ? f.newBool : f.missingBool);
        case FieldType.choice:
          final s = v?.toString() ?? '';
          r.values[f.key] =
              f.options.contains(s) ? s : (f.defaultOption ?? (f.options.isNotEmpty ? f.options.first : null));
        default:
          r.text[f.key] = TextEditingController(text: v?.toString() ?? '')..addListener(onChange);
      }
    }
    final blockType = r._hasTypeField ? r.values['type'] : null;
    if (blockType == BlockTypes.list) {
      r.listStyle = (data['account']?.toString() == ListStyles.numbered)
          ? ListStyles.numbered
          : ListStyles.bullet;
      final rawAr = data['textAr']?.toString() ?? '';
      final rawEn = data['textEn']?.toString() ?? '';
      final arParts = rawAr.isEmpty ? const <String>[] : rawAr.split(PageBlock.listSeparator);
      final enParts = rawEn.isEmpty ? const <String>[] : rawEn.split(PageBlock.listSeparator);
      final count = arParts.length > enParts.length ? arParts.length : enParts.length;
      for (var i = 0; i < count; i++) {
        r.listItems.add(ListItemDraft.from(
          ar: i < arParts.length ? arParts[i] : '',
          en: i < enParts.length ? enParts[i] : '',
        ));
      }
      if (isNew && r.listItems.isEmpty) {
        r.listItems.add(ListItemDraft.from());
      }
    }
    if (blockType == BlockTypes.details) {
      final parsed = PageBlock.fromMap(data)?.details;
      r.detailsDraft = DetailsDraft.from(
        summaryAr: parsed?.summaryAr ?? '',
        summaryEn: parsed?.summaryEn ?? '',
        bodyAr: parsed?.bodyAr ?? '',
        bodyEn: parsed?.bodyEn ?? '',
      );
    }
    if (blockType == BlockTypes.donation) {
      r._applyDonationData(PageBlock.fromMap(data)?.donation);
    }
    r.initial.addAll(r.collect());
    return r;
  }

  void _applyDonationData(PageDonationData? d) {
    if (d == null) return;
    text['bank']?.text = d.bank;
    text['account']?.text = d.account;
    text['iban']?.text = d.iban;
    text['textAr']?.text = d.notesAr;
    text['textEn']?.text = d.notesEn;
    text['warningAr']?.text = d.warningAr;
    text['warningEn']?.text = d.warningEn;
  }

  static bool _isPackedBlockText(String type, String raw) =>
      type == BlockTypes.list ||
      type == BlockTypes.details ||
      raw.contains(PageBlock.listSeparator);

  Object _hiddenInitialEn(String key, Object? currentBlockType) {
    final raw = initial[key];
    if (key != 'textEn' || raw is! String) return raw ?? '';
    final initType = initial['type']?.toString() ?? '';
    if (currentBlockType != initType && _isPackedBlockText(initType, raw)) {
      return '';
    }
    return raw;
  }

  Map<String, dynamic> _collectDonation(bool englishEnabled) {
    final initBlock = englishEnabled ? null : PageBlock.fromMap(initial);
    final initType = initial['type']?.toString() ?? '';
    final rawInitEn = initial['textEn']?.toString() ?? '';
    final initNotesEn = initBlock?.isDonation == true
        ? initBlock!.donation.notesEn
        : (_isPackedBlockText(initType, rawInitEn) ? '' : rawInitEn);
    final initWarningEn = initBlock?.isDonation == true ? initBlock!.donation.warningEn : '';
    return PageBlock.donation((
      bank: text['bank']?.text ?? '',
      account: text['account']?.text ?? '',
      iban: text['iban']?.text ?? '',
      instapay: text['instapay']?.text ?? '',
      wallet: text['wallet']?.text ?? '',
      notesAr: text['textAr']?.text ?? '',
      notesEn: englishEnabled ? (text['textEn']?.text ?? '') : initNotesEn,
      warningAr: text['warningAr']?.text ?? '',
      warningEn: englishEnabled ? (text['warningEn']?.text ?? '') : initWarningEn,
    )).toMap();
  }

  Map<String, dynamic> collect({bool englishEnabled = true}) {
    final blockType = _hasTypeField ? values['type'] : null;
    if (blockType == BlockTypes.list) {
      return PageBlock.list(
        items: [
          for (final it in listItems)
            (ar: it.arCtrl.text, en: englishEnabled ? it.enCtrl.text : it.initialEn),
        ],
        style: listStyle,
      ).toMap();
    }
    if (blockType == BlockTypes.details) {
      final d = detailsDraft;
      if (d == null) return const PageBlock(type: BlockTypes.details).toMap();
      return PageBlock.details(
        summaryAr: d.summaryArCtrl.text,
        bodyAr: d.bodyArCtrl.text,
        summaryEn: englishEnabled ? d.summaryEnCtrl.text : d.initialSummaryEn,
        bodyEn: englishEnabled ? d.bodyEnCtrl.text : d.initialBodyEn,
      ).toMap();
    }
    if (blockType == BlockTypes.donation) {
      return _collectDonation(englishEnabled);
    }
    final out = <String, dynamic>{};
    for (final f in fields) {
      final k = f.effectiveStorageKey;
      if (!out.containsKey(k)) {
        out[k] = f.type == FieldType.boolean ? false : '';
      }
      if (f.showWhen != null && !f.showWhen!.value.contains(values[f.showWhen!.key])) {
        continue;
      }
      out[k] = (!englishEnabled && f.lang == 'en')
          ? _hiddenInitialEn(k, blockType)
          : switch (f.type) {
              FieldType.boolean || FieldType.choice => values[f.key],
              FieldType.phone => normalizePhoneInput(text[f.key]!.text.trim()),
              FieldType.url => parseFieldValue(f, text[f.key]!.text),
              FieldType.time => parseFieldValue(f, text[f.key]!.text),
              FieldType.date => () {
                  final raw = normalizeDigits(stripBidiMarks(text[f.key]!.text)).trim();
                  final d = parseFieldDateTime(raw);
                  return d == null ? raw : formatPickedDate(d.$1, d.$2, d.$3);
                }(),
              FieldType.dateTime => () {
                  final raw = normalizeDigits(stripBidiMarks(text[f.key]!.text)).trim();
                  final d = parseFlexibleDateTime(raw);
                  return d == null
                      ? raw
                      : formatPickedDateTime(DateTime.utc(d.$1, d.$2, d.$3, d.$4, d.$5));
                }(),
              FieldType.looseDate => normalizeDigits(stripBidiMarks(text[f.key]!.text)).trim(),
              _ => text[f.key]!.text.trim(),
            };
    }
    return out;
  }

  void dispose() {
    for (final c in text.values) {
      c.dispose();
    }
    for (final f in focus.values) {
      f.dispose();
    }
    for (final it in listItems) {
      it.dispose();
    }
    detailsDraft?.dispose();
  }
}

/// Human labels for stored option keys (falls back to the key).
String choiceLabel(BuildContext context, String key) {
  final k = 'opt_$key';
  final t = context.tr(k);
  return t == k ? key : t;
}

/// Option label scoped to [f.key] first (`opt_<field>_<option>`), falling back to [choiceLabel].
String fieldChoiceLabel(BuildContext context, FieldDef f, String key) {
  final scopedKey = 'opt_${f.key}_$key';
  final scoped = context.tr(scopedKey);
  return scoped == scopedKey ? choiceLabel(context, key) : scoped;
}

/// Per-option one-line hint (`opt_<field>_<option>_hint`), or '' when the
/// field defines none for this option.
String fieldChoiceHint(BuildContext context, FieldDef f, String key) {
  final hintKey = 'opt_${f.key}_${key}_hint';
  final hint = context.tr(hintKey);
  return hint == hintKey ? '' : hint;
}

class _LooseDatePickerDialog extends StatefulWidget {
  final String title;
  final ({int year, int? month, int? day})? initial;
  final int defaultYear;

  const _LooseDatePickerDialog({
    required this.title,
    required this.initial,
    required this.defaultYear,
  });

  @override
  State<_LooseDatePickerDialog> createState() => _LooseDatePickerDialogState();
}

class _LooseDatePickerDialogState extends State<_LooseDatePickerDialog> {
  final _formKey = GlobalKey<FormState>();
  final _dayKey = GlobalKey<FormFieldState<int?>>();
  late final TextEditingController _yearCtrl;
  int? _month;
  int? _day;

  @override
  void initState() {
    super.initState();
    _yearCtrl = TextEditingController(text: '${widget.initial?.year ?? widget.defaultYear}');
    _month = widget.initial?.month;
    _day = widget.initial?.day;
  }

  @override
  void dispose() {
    _yearCtrl.dispose();
    super.dispose();
  }

  int? _parsedYear() {
    final y = int.tryParse(normalizeDigits(_yearCtrl.text.trim()));
    if (y == null || y < 1000 || y > 9999) return null;
    return y;
  }

  void _syncDayBounds() {
    if (_month == null) {
      if (_day != null) {
        _day = null;
        _dayKey.currentState?.didChange(null);
      }
      return;
    }
    final y = _parsedYear();
    if (y != null && _day != null) {
      final maxD = daysInMonth(y, _month!);
      if (_day! > maxD) {
        _day = maxD;
        _dayKey.currentState?.didChange(_day);
      }
    }
  }

  void _ok() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final y = _parsedYear()!;
    final day = (_month == null || _day == null) ? null : _day!.clamp(1, daysInMonth(y, _month!));
    Navigator.pop(context, formatLooseDateValue(y, _month, day));
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final y = _parsedYear() ?? 2000;
    final maxDay = _month == null ? 0 : daysInMonth(y, _month!);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('looseDate-year'),
                controller: _yearCtrl,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: context.tr('looseDateYear'),
                  hintText: '${widget.defaultYear}',
                ),
                validator: (_) => _parsedYear() == null ? context.tr('invalidDate') : null,
                onChanged: (_) => setState(_syncDayBounds),
                onFieldSubmitted: (_) => _ok(),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int?>(
                key: const ValueKey('looseDate-month'),
                isExpanded: true,
                initialValue: _month,
                decoration: InputDecoration(labelText: context.tr('looseDateMonth')),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text(context.tr('looseDateYearOnly'))),
                  for (var m = 1; m <= 12; m++)
                    DropdownMenuItem<int?>(
                      value: m,
                      child: Text(ar ? monthNamesAr[m] : fullMonthNamesEn[m]),
                    ),
                ],
                onChanged: (v) => setState(() {
                  _month = v;
                  _syncDayBounds();
                }),
              ),
              if (_month != null) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  key: _dayKey,
                  isExpanded: true,
                  initialValue: _day,
                  decoration: InputDecoration(labelText: context.tr('looseDateDay')),
                  items: [
                    DropdownMenuItem<int?>(value: null, child: Text(context.tr('looseDateDayNone'))),
                    for (var d = 1; d <= maxDay; d++)
                      DropdownMenuItem<int?>(
                        key: ValueKey('looseDate-day-$d'),
                        value: d,
                        child: Text('$d'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _day = v),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
        FilledButton(key: const ValueKey('looseDate-ok'), onPressed: _ok, child: Text(context.tr('ok'))),
      ],
    );
  }
}

String _clipSnippet(String raw) {
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return '';
  if (collapsed.length > 40) {
    return '${collapsed.substring(0, 40)}…';
  }
  return collapsed;
}

/// Extracts and formats the preview snippet for a collapsed block in doc editor.
/// Returns:
/// - `null` when snippet should be suppressed entirely (image block with URL but empty caption).
/// - `''` when block is empty (should show `(فاضي)`).
/// - non-empty String when a snippet is available (caller prefixes with `'· '`).
@visibleForTesting
String? blockSnippetSummary({
  required String type,
  String textAr = '',
  String textEn = '',
  String url = '',
  String account = '',
  String instapay = '',
  String wallet = '',
  bool isAr = true,
}) {
  if (type == BlockTypes.list) {
    final items = [
      for (final part in textAr.split(PageBlock.listSeparator))
        if (part.replaceAll(PageBlock.separator, '').trim().isNotEmpty)
          part.replaceAll(PageBlock.separator, '').trim(),
    ];
    if (items.isEmpty) return '';
    final first = _clipSnippet(items.first);
    if (items.length == 1) return first;
    final rest = items.length - 1;
    return '$first (+$rest)';
  }
  String raw = '';
  if (type == BlockTypes.image) {
    if (textAr.trim().isNotEmpty) {
      raw = textAr;
    } else if (textEn.trim().isNotEmpty) {
      raw = textEn;
    } else if (url.trim().isNotEmpty) {
      return null;
    } else {
      return '';
    }
  } else if (type == BlockTypes.button || type == BlockTypes.link) {
    if (textAr.trim().isNotEmpty) {
      raw = textAr;
    } else if (textEn.trim().isNotEmpty) {
      raw = textEn;
    } else if (url.trim().isNotEmpty) {
      raw = url;
    }
  } else if (type == BlockTypes.heading || type == BlockTypes.paragraph) {
    if (textAr.trim().isNotEmpty) {
      raw = textAr;
    } else if (textEn.trim().isNotEmpty) {
      raw = textEn;
    }
  } else if (type == BlockTypes.details) {
    final arParts = textAr.split(PageBlock.listSeparator);
    final enParts = textEn.split(PageBlock.listSeparator);
    final summaryAr = arParts.isNotEmpty ? arParts[0].trim() : '';
    final bodyAr = arParts.length > 1 ? arParts[1].trim() : '';
    final summaryEn = enParts.isNotEmpty ? enParts[0].trim() : '';
    final bodyEn = enParts.length > 1 ? enParts[1].trim() : '';
    for (final v in [summaryAr, summaryEn, bodyAr, bodyEn]) {
      if (v.isNotEmpty) {
        raw = v;
        break;
      }
    }
  } else if (type == BlockTypes.donation) {
    final d = PageBlock(
      type: BlockTypes.donation,
      textAr: textAr,
      textEn: textEn,
      account: account,
      instapay: instapay,
      wallet: wallet,
    ).donation;
    for (final v in [d.notesAr, d.notesEn, d.bank, d.account, d.iban, d.instapay, d.wallet, d.warningAr, d.warningEn]) {
      if (v.isNotEmpty) {
        raw = v;
        break;
      }
    }
  } else {
    for (final v in [textAr, textEn, account, instapay, wallet, url]) {
      if (v.trim().isNotEmpty) {
        raw = v;
        break;
      }
    }
  }

  return _clipSnippet(raw);
}
