// Admin control plane for notifications (ADR-059): sender status, scheduled
// church announcements, what visitors may subscribe to (types, times, texts),
// the «ذكّرني» options and the sent log. Rewritten for clarity in the PR #55
// UX review: plain Arabic first (English second), friendly names instead of
// stored keys, Cairo times, confirmations and inline validation.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/push_env.dart';
import '../../core/theme.dart';
import '../../core/web_push_bridge.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/bidi.dart' show stripBidiMarks;
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart'
    show builtInLinkTargets, canonicalRoute, customPagePath, categoryPath, isInternalAppLink, isValidSlug;
import '../../domain/error_privacy.dart' show redact, scrubText;
import '../../domain/features.dart' show FeatureSettings;
import '../../domain/item_detail.dart' show DetailKind, detailPathFor;
import '../../domain/notify_type_meta.dart';
import '../../domain/push.dart';
import '../../domain/reminders.dart' show EventKey, leadLabel;
import '../../domain/rules.dart' show normalizeDigits;
import '../../domain/time_format.dart';
import '../../domain/today.dart';
import 'admin_action_guard.dart';
import 'admin_draft_store.dart';
import 'admin_env_guard.dart';
import 'admin_form_draft.dart';
import 'admin_stale_doc_banner.dart';
import 'admin_stream_error.dart';
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'freshness_stamp.dart';
import 'responsive_layout.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';
import 'web_push_health.dart';
import 'whatsapp_share_sheet.dart';

const Map<String, List<String>> _notificationsAdminStrings = {
  'nm_statusSubtitle': [
    'شغّل أو أوقف كل الإشعارات، وتأكد أن خدمة الإرسال تعمل.',
    'Turn all notifications on or off and check the sending service.',
  ],
  'nm_masterOnHint': [
    'مفعّلة: يرى الزوار خيارات الإشعارات وتُرسل الإعلانات المجدولة.',
    'On: visitors see notification options and scheduled announcements are sent.',
  ],
  'nm_masterOffHint': [
    'متوقفة: لن يُرسل أي إشعار ولن تظهر خيارات الإشعارات للزوار.',
    'Off: nothing is sent and visitors do not see notification options.',
  ],
  'nm_masterOwnerOnly': [
    'تشغيل أو إيقاف الإشعارات العامة متاح للمالك فقط.',
    'Turning all notifications on or off is restricted to owners only.',
  ],
  'nm_pushOffBanner': [
    'الإشعارات متوقفة الآن. يمكنك تجهيز الإعلانات والنصوص، لكن لن يُرسل شيء حتى تشغّلها وتضغط «حفظ الإعدادات».',
    'Notifications are off. You can prepare announcements and texts, but nothing is sent until you turn them on and press “Save settings”.',
  ],
  'nm_senderOkHint': [
    'تفحص الخدمة كل 15 دقيقة؛ الإعلان المجدول يصل عادةً خلال 15–30 دقيقة من موعده.',
    'It checks every 15 minutes; a scheduled announcement usually arrives 15–30 minutes after its time.',
  ],
  'nm_senderLateHint': [
    'لم تعمل منذ أكثر من ساعة. لا شيء مفقود — سترسل ما فاتها عند أول تشغيل. إن استمر التأخير أبلغ المسؤول التقني.',
    'It has not run for over an hour. Nothing is lost — it catches up on its next run. Tell the technical admin if this continues.',
  ],
  'nm_senderStoppedHint': [
    'لم تعمل منذ أكثر من 3 ساعات، فلن تُرسل الإعلانات. أبلغ المسؤول التقني (راجع دليل التشغيل: مُرسِل الإشعارات).',
    'It has not run for over 3 hours, so announcements are not going out. Tell the technical admin (operations guide: push sender).',
  ],
  'nm_senderNeverHint': [
    'لم تُسجَّل أي دورة إرسال حتى الآن. يجهّزها المسؤول التقني مرة واحدة (دليل التشغيل)؛ حتى ذلك الحين تُحفظ الإعلانات ولا تُرسل.',
    'No sending run has been recorded yet. The technical admin sets it up once (operations guide); until then announcements are saved but not sent.',
  ],
  'nm_senderLoading': [
    'جارٍ التحقق من حالة خدمة الإرسال…',
    'Checking sending service status…',
  ],
  'nm_senderLoadingHint': [
    'لحظات حتى تصل بيانات الخدمة.',
    'Waiting for the latest service status.',
  ],
  'nm_scheduledSubtitle': [
    'اكتب إعلانًا (نهضة، قداس، اجتماع…) واختر موعد إرساله؛ يصل كإشعار لكل من فعّل «تنويهات وأخبار».',
    'Write an announcement (revival, liturgy, meeting…) and choose when it goes out; it reaches everyone who turned on “Announcements”.',
  ],
  'nm_errPast': [
    'هذا الموعد مرّ بالفعل. اختر موعدًا قادمًا أو «في أقرب وقت».',
    'That time has passed. Pick a future time or “As soon as possible”.',
  ],
  'nm_errFull': [
    'القائمة ممتلئة (20). احذف إعلانًا قديمًا أولًا.',
    'The list is full (20). Delete an old one first.',
  ],
  'nm_webPlannerDelayNotice': [
    'ملاحظة: تعديلات منتصف اليوم على القداسات والصلوات تستغرق نحو ساعتين إلى 6 ساعات لتنعكس في تذكيرات المتصفح (يعمل المجدول 4 مرات يوميًا: 2:03 و 8:03 و 14:03 و 20:03 بتوقيت القاهرة).',
    'Note: Mid-day edits to liturgies take ~2–6 hours to reflect in browser reminders (the planner runs 4 times daily at 02:03, 08:03, 14:03, 20:03 Cairo time).',
  ],
  'nm_errRowGone': [
    'حُذف هذا الإعلان من جهاز آخر. أغلق المحرر وأعد المحاولة.',
    'This announcement was deleted elsewhere. Close the editor and try again.',
  ],
  'nm_errAlreadySending': [
    'بدأ إرسال هذا الإعلان بالفعل فلا يمكن تعديله. استخدم «أعد الإرسال» إن لزم.',
    'Sending already started, so it cannot be edited. Use “Send again” if needed.',
  ],
  'nm_errSeasonsQuietTime': [
    'لا يمكن اختيار وقت بين 10:00 م و05:59 ص (ساعات الهدوء). اختر وقتًا بين 06:00 ص و09:59 م بتوقيت القاهرة.',
    'Cannot choose a time between 10:00 PM and 05:59 AM (quiet hours). Pick a time between 06:00 AM and 09:59 PM Cairo time.',
  ],
  'nm_errDuplicateId': [
    'تم حفظ هذا الإعلان بالفعل من جلسة أو جهاز آخر. حدّث القائمة لتعديله.',
    'This announcement was already saved from another session or device. Refresh the list to edit it.',
  ],
};

/// Admin screen for scheduled announcements and visitor notifications
/// (the APK install settings live under owner-only Advanced, P2-21).
class AppAndNotificationsScreen extends StatelessWidget {
  final AdminBackend repo;
  final String role;
  const AppAndNotificationsScreen({super.key, required this.repo, this.role = 'editor'});

  @override
  Widget build(BuildContext context) {
    registerStrings(_notificationsAdminStrings);
    registerAdminStrings();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminScreenHeader(
          title: context.tr('appNotificationsTitle'),
          help: context.tr('help_app'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        ),
        Expanded(
          child: NotificationsAdminSection(repo: repo, role: role),
        ),
      ],
    );
  }
}

/// Types that have a send time the admin sets (the user may still pick their
/// own time on the phone for verse / Katameros).
const _timedTypes = {NotifyType.verse_daily, NotifyType.katameros_daily, NotifyType.feasts, NotifyType.seasons};

/// Types whose text templates are used somewhere. Announcements are written
/// one by one in «إعلانات مجدولة», so their template is not offered.
bool _hasTemplate(NotifyType t) => t != NotifyType.announcements;

IconData _typeIcon(NotifyType t) => switch (t) {
      NotifyType.announcements => Icons.campaign_outlined,
      NotifyType.verse_daily => Icons.menu_book_outlined,
      NotifyType.katameros_daily => Icons.auto_stories_outlined,
      NotifyType.seasons => Icons.event_outlined,
      NotifyType.feasts => Icons.celebration_outlined,
      NotifyType.reminders => Icons.alarm_outlined,
    };

/// One link the scheduled-push picker offers.
class _LinkChoice {
  final String path, labelAr, labelEn, group, eventKey;
  const _LinkChoice(this.path, this.labelAr, this.labelEn, this.group, {this.eventKey = ''});
}

/// Notification manager section.
class NotificationsAdminSection extends StatefulWidget {
  final AdminBackend repo;
  final String role;

  /// When true, renders technical owner-only controls (VAPID key, queue drain
  /// health). Off by default so ordinary editors only see announcements & types.
  final bool showTechnical;

  /// Device notification test (injectable for tests).
  final PushEnv pushEnv;
  final WebPushBridge webPushBridge;
  final AdminDraftStore? draftStore;
  final String? draftUid;
  const NotificationsAdminSection({
    super.key,
    required this.repo,
    this.role = 'editor',
    this.showTechnical = false,
    this.pushEnv = const PlatformPushEnv(),
    this.webPushBridge = const PlatformWebPushBridge(),
    this.draftStore,
    this.draftUid,
  });

  @override
  State<NotificationsAdminSection> createState() => _NotificationsAdminSectionState();
}

class _NotificationsAdminSectionState extends State<NotificationsAdminSection> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late Stream<AdminDoc?> _featuresStream = widget.repo.watchDoc('settings/features');
  late Stream<AdminDoc?> _notificationsStream = widget.repo.watchDoc('settings/notifications');

  // ---- settings/features form (saved with the bottom bar) ----
  final AdminActionGuard _actionGuard = AdminActionGuard();
  bool _saving = false;
  bool _dirty = false;
  bool _populating = false;
  bool _featuresLoaded = false;
  AdminDoc? _shownFeatures;
  AdminDoc? _lastFeatures;
  AdminDoc? _shownNotifications;
  Map<String, dynamic> _featuresData = const {};
  FeatureSettings _latestFeatures = const FeatureSettings();
  Map<String, dynamic> _initialPush = const {};
  bool _showErrors = false;
  String? _leadsNote;

  bool _pushEnabled = false;
  final TextEditingController _vapidCtrl = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final ExpansibleController _advancedCtl = ExpansibleController();
  final Map<NotifyType, ExpansibleController> _typeTileCtl = {
    for (final t in NotifyType.values) t: ExpansibleController(),
  };
  final Map<String, GlobalKey> _settingsFieldKeys = {};
  final Map<String, FocusNode> _settingsFocusNodes = {};
  final Set<NotifyType> _offeredTypes = Set.of(NotifyType.values);
  final Set<int> _reminderLeads = Set.of(PushSettings.defaultReminderLeads);
  int _reminderDefaultLead = 60;
  final Set<String> _reminderSources = {'lit', 'mtg', 'day'};
  final Map<NotifyType, Map<String, TextEditingController>> _typeCtrls = {};

  bool _englishEnabled = true;
  final ExpansibleController _englishTileCtrl = ExpansibleController();

  // ---- scheduled announcement editor ----
  late final AdminFormDraftHelper _draftHelper;
  bool _editorOpen = false;
  bool _editingExisting = false;
  _Draft _draft = _Draft.initial();
  _Draft _initialDraft = _Draft.initial();
  Map<String, String> _draftFieldErrors = const {};
  String? _draftBannerError;
  String? _draftBannerErrorDetail;
  bool _englishRevealedForError = false;
  final Set<NotifyType> _englishTemplatesRevealed = {};
  bool _previewEnglish = false;
  final Map<String, String> _lastDraftText = {};
  final _keyTitleAr = GlobalKey();
  final _keyBodyAr = GlobalKey();
  final _keyTitleEn = GlobalKey();
  final _keyBodyEn = GlobalKey();
  final _keyWhen = GlobalKey();
  final _keyTargets = GlobalKey();
  final _keyLink = GlobalKey();
  final TextEditingController _draftTitleAr = TextEditingController();
  final TextEditingController _draftTitleEn = TextEditingController();
  final TextEditingController _draftBodyAr = TextEditingController();
  final TextEditingController _draftBodyEn = TextEditingController();

  static const Duration _linkCollectionsCacheTtl = Duration(minutes: 5);
  List<List<AdminDoc>>? _cachedLinkCollections;
  DateTime? _linkCollectionsCachedAt;
  Future<List<List<AdminDoc>>>? _linkCollectionsInFlight;

  String _initialDraftTitleAr = '';
  String _initialDraftTitleEn = '';
  String _initialDraftBodyAr = '';
  String _initialDraftBodyEn = '';

  bool get _isDraftDirty {
    if (!_editorOpen) return false;
    return _draft != _initialDraft ||
        _draftTitleAr.text != _initialDraftTitleAr ||
        _draftTitleEn.text != _initialDraftTitleEn ||
        _draftBodyAr.text != _initialDraftBodyAr ||
        _draftBodyEn.text != _initialDraftBodyEn;
  }

  void _closeEditorState() {
    _editorOpen = false;
    _englishRevealedForError = false;
    _englishTileCtrl.collapse();
  }

  void _onGuardChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _closeDraft() async {
    await _actionGuard.runExclusive(() async {
      if (_isDraftDirty) {
        final discard = await confirmDiscardChanges(context);
        if (!discard || !mounted) return;
      }
      _draftHelper.clear();
      setState(_closeEditorState);
    });
  }

  Map<String, dynamic> _collectComposerDraftValues() => <String, dynamic>{
        'id': _draft.id,
        'editingExisting': _editingExisting,
        'soon': _draft.soon,
        'day': _draft.day,
        'minutes': _draft.minutes,
        'targets': _draft.targets,
        'link': _draft.link,
        'linkLabelAr': _draft.linkLabelAr,
        'linkLabelEn': _draft.linkLabelEn,
        'eventKey': _draft.eventKey,
        'titleAr': _draftTitleAr.text,
        'titleEn': _draftTitleEn.text,
        'bodyAr': _draftBodyAr.text,
        'bodyEn': _draftBodyEn.text,
      };

  ScheduledNotification? _findScheduledRowById(String rawId) {
    if (rawId.isEmpty) return null;
    for (final r in _schedule.schedule) {
      if (r.id == rawId) return r;
    }
    return null;
  }

  ({
    String rawId,
    bool rawEditingExisting,
    bool soon,
    DateTime day,
    int minutes,
    String targets,
    String link,
    String labelAr,
    String labelEn,
    String eventKey,
    String titleAr,
    String titleEn,
    String bodyAr,
    String bodyEn,
  }) _parseComposerDraftValues(Map<String, dynamic> values) {
    final now = CairoTime.now();
    final defaultDay = DateTime(now.year, now.month, now.day + 1);
    final rawDay = values['day'];
    final localDay = rawDay is DateTime ? rawDay.toLocal() : null;
    final restoredDay = localDay != null ? DateTime(localDay.year, localDay.month, localDay.day) : defaultDay;
    final rawMinutes = values['minutes'];
    final restoredMinutes = rawMinutes is int && rawMinutes >= 0 && rawMinutes < 24 * 60 ? rawMinutes : 9 * 60;
    final rawTargets = values['targets'] is String ? values['targets'] as String : 'all';
    final restoredTargets = const {'all', 'app', 'web'}.contains(rawTargets) ? rawTargets : 'all';
    final restoredLink = values['link'] is String && (values['link'] as String).trim().isNotEmpty
        ? (values['link'] as String).trim()
        : '/';
    final fallbackLabel = _linkName(restoredLink);
    return (
      rawId: values['id'] is String ? (values['id'] as String).trim() : '',
      rawEditingExisting: values['editingExisting'] == true,
      soon: values['soon'] == true,
      day: restoredDay,
      minutes: restoredMinutes,
      targets: restoredTargets,
      link: restoredLink,
      labelAr: values['linkLabelAr'] is String && (values['linkLabelAr'] as String).isNotEmpty
          ? values['linkLabelAr'] as String
          : fallbackLabel,
      labelEn: values['linkLabelEn'] is String && (values['linkLabelEn'] as String).isNotEmpty
          ? values['linkLabelEn'] as String
          : fallbackLabel,
      eventKey: values['eventKey'] is String ? values['eventKey'] as String : '',
      titleAr: values['titleAr'] is String ? values['titleAr'] as String : '',
      titleEn: values['titleEn'] is String ? values['titleEn'] as String : '',
      bodyAr: values['bodyAr'] is String ? values['bodyAr'] as String : '',
      bodyEn: values['bodyEn'] is String ? values['bodyEn'] as String : '',
    );
  }

  void _resetComposerBaseline(ScheduledNotification? existingRow) {
    if (existingRow == null) {
      _editingExisting = false;
      _initialDraft = _Draft.initial();
      _initialDraftTitleAr = '';
      _initialDraftTitleEn = '';
      _initialDraftBodyAr = '';
      _initialDraftBodyEn = '';
      return;
    }
    _editingExisting = true;
    final c = CairoTime.fromInstant(existingRow.atUtc);
    final baseLabel = _linkName(existingRow.link);
    _initialDraft = _Draft(
      id: existingRow.id,
      soon: false,
      day: DateTime(c.year, c.month, c.day),
      minutes: c.hour * 60 + c.minute,
      targets: existingRow.targets,
      link: existingRow.link,
      linkLabelAr: baseLabel,
      linkLabelEn: baseLabel,
      eventKey: existingRow.eventKey,
    );
    _initialDraftTitleAr = existingRow.titleAr;
    _initialDraftTitleEn = existingRow.titleEn;
    _initialDraftBodyAr = existingRow.bodyAr;
    _initialDraftBodyEn = existingRow.bodyEn;
  }

  void _applyRestoredComposerDraft(Map<String, dynamic> values) {
    final parsed = _parseComposerDraftValues(values);
    final existingRow = _findScheduledRowById(parsed.rawId);

    _editorOpen = true;
    _draftFieldErrors = const {};
    _draftBannerError = null;
    _draftBannerErrorDetail = null;
    _englishRevealedForError = false;
    _previewEnglish = false;

    _resetComposerBaseline(existingRow);

    _lastDraftText['titleAr'] = parsed.titleAr;
    _lastDraftText['titleEn'] = parsed.titleEn;
    _lastDraftText['bodyAr'] = parsed.bodyAr;
    _lastDraftText['bodyEn'] = parsed.bodyEn;
    _draftTitleAr.text = parsed.titleAr;
    _draftTitleEn.text = parsed.titleEn;
    _draftBodyAr.text = parsed.bodyAr;
    _draftBodyEn.text = parsed.bodyEn;
    if (parsed.titleEn.trim().isNotEmpty || parsed.bodyEn.trim().isNotEmpty) {
      _englishTileCtrl.expand();
    } else {
      _englishTileCtrl.collapse();
    }

    final restoredId =
        existingRow?.id ?? (!parsed.rawEditingExisting && parsed.rawId.isNotEmpty ? parsed.rawId : DayEvent.generateRandomId());
    _draft = _Draft(
      id: restoredId,
      soon: parsed.soon,
      day: parsed.day,
      minutes: parsed.minutes,
      targets: parsed.targets,
      link: parsed.link,
      linkLabelAr: parsed.labelAr,
      linkLabelEn: parsed.labelEn,
      eventKey: parsed.eventKey,
    );
  }

  @override
  void initState() {
    super.initState();
    _actionGuard.addListener(_onGuardChanged);
    _draftHelper = AdminFormDraftHelper(
      formId: 'notifications_composer',
      store: widget.draftStore,
      draftUid: widget.draftUid,
      isMounted: () => mounted,
      isDirty: () => _isDraftDirty,
      isSaving: () => _saving,
      collect: _collectComposerDraftValues,
      onRestore: _applyRestoredComposerDraft,
      onChanged: () {
        if (mounted) setState(() {});
      },
    )..init();
    for (final type in NotifyType.values) {
      final def = NotifyTypeSpec.builtInDefaults[type]!;
      _typeCtrls[type] = {
        'time': TextEditingController(text: def.time),
        'daysBefore': TextEditingController(text: '${def.daysBefore}'),
        'titleAr': TextEditingController(text: def.titleAr),
        'titleEn': TextEditingController(text: def.titleEn),
        'bodyAr': TextEditingController(text: def.bodyAr),
        'bodyEn': TextEditingController(text: def.bodyEn),
      };
      for (final c in _typeCtrls[type]!.values) {
        c.addListener(_markDirty);
      }
    }
    _bindDraftFieldListener('titleAr', _draftTitleAr);
    _bindDraftFieldListener('titleEn', _draftTitleEn);
    _bindDraftFieldListener('bodyAr', _draftBodyAr);
    _bindDraftFieldListener('bodyEn', _draftBodyEn);
    _initialPush = _collectPushMap();
  }

  @override
  void didUpdateWidget(covariant NotificationsAdminSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repo != oldWidget.repo) {
      _featuresStream = widget.repo.watchDoc('settings/features');
      _notificationsStream = widget.repo.watchDoc('settings/notifications');
      _featuresLoaded = false;
      _shownFeatures = null;
      _lastFeatures = null;
      _shownNotifications = null;
      _featuresData = const {};
      _latestFeatures = const FeatureSettings();
      _dirty = false;
      _showErrors = false;
      _leadsNote = null;
      _englishTemplatesRevealed.clear();
      _cachedLinkCollections = null;
      _linkCollectionsCachedAt = null;
      _linkCollectionsInFlight = null;
    }
  }

  void _bindDraftFieldListener(String field, TextEditingController ctrl) {
    ctrl.addListener(() {
      if (!mounted) return;
      final current = ctrl.text;
      if (_lastDraftText[field] == current) return;
      _lastDraftText[field] = current;
      _onDraftFieldEdited(field);
    });
  }

  bool get _hasDraftEnglishError =>
      _draftFieldErrors.containsKey('titleEn') || _draftFieldErrors.containsKey('bodyEn');

  bool get _showDraftEnglish => _englishEnabled || _englishRevealedForError || _hasDraftEnglishError;

  String? _fieldErr(BuildContext context, String field) {
    final key = _draftFieldErrors[field];
    return key == null ? null : context.tr(key);
  }

  void _clearDraftErrorKey(String field) {
    if (_draftFieldErrors.containsKey(field)) {
      _draftFieldErrors = Map<String, String>.of(_draftFieldErrors)..remove(field);
    }
    _draftBannerError = null;
    _draftBannerErrorDetail = null;
  }

  void _onDraftFieldEdited(String field) {
    if (!mounted) return;
    setState(() => _clearDraftErrorKey(field));
    _draftHelper.scheduleSave();
  }

  void _markDirty() {
    if (_populating || !mounted) return;
    final nextDirty = changedFields(_initialPush, _collectPushMap()).isNotEmpty;
    if (nextDirty == _dirty) return;
    setState(() => _dirty = nextDirty);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _advancedCtl.dispose();
    for (final ctl in _typeTileCtl.values) {
      ctl.dispose();
    }
    for (final node in _settingsFocusNodes.values) {
      node.dispose();
    }
    _draftHelper.dispose();
    _actionGuard.removeListener(_onGuardChanged);
    _actionGuard.dispose();
    _englishTileCtrl.dispose();
    _vapidCtrl.dispose();
    for (final map in _typeCtrls.values) {
      for (final c in map.values) {
        c.dispose();
      }
    }
    for (final c in [_draftTitleAr, _draftTitleEn, _draftBodyAr, _draftBodyEn]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // settings/features: load + save
  // ---------------------------------------------------------------------------

  /// Copies the stored settings into the form. Runs only for a new snapshot
  /// and never while the admin has unsaved edits; controller listeners are
  /// muted so loading never marks the form dirty (the old screen called
  /// setState during build here).
  void _populateFeatures(AdminDoc? doc, {bool force = false}) {
    if (!force && (identical(doc, _lastFeatures) || _dirty)) return;
    _lastFeatures = doc;
    final data = doc?.data ?? const <String, dynamic>{};
    _featuresData = data;
    final s = PushSettings.fromMap(data);
    _populating = true;
    try {
      _pushEnabled = s.enabled;
      _vapidCtrl.text = s.vapidKey;
      _offeredTypes
        ..clear()
        ..addAll(data['pushTypes'] is List ? s.offered : NotifyType.values);
      _reminderLeads
        ..clear()
        ..addAll(s.reminderLeads);
      _reminderDefaultLead = s.defaultLead;
      _reminderSources
        ..clear()
        ..addAll(s.reminderSources);
      final cfg = NotifyConfig.fromFeatures(FeatureSettings.fromMap(data));
      _englishTemplatesRevealed.clear();
      for (final type in NotifyType.values) {
        final spec = cfg.specFor(type);
        final c = _typeCtrls[type]!;
        c['time']!.text = spec.time;
        c['daysBefore']!.text = '${spec.daysBefore}';
        c['titleAr']!.text = spec.titleAr;
        c['titleEn']!.text = spec.titleEn;
        c['bodyAr']!.text = spec.bodyAr;
        c['bodyEn']!.text = spec.bodyEn;
      }
    } finally {
      _populating = false;
    }
    _initialPush = _collectPushMap();
  }

  String _normNumText(String raw) => normalizeDigits(stripBidiMarks(raw)).trim();

  Map<String, dynamic> _collectPushMap() {
    final rows = <String>[];
    for (final type in NotifyType.values) {
      final c = _typeCtrls[type]!;
      final def = NotifyTypeSpec.builtInDefaults[type]!;
      String v(String k) => c[k]!.text.trim();
      final time = _normNumText(c['time']!.text);
      final days = type == NotifyType.seasons ? _normNumText(c['daysBefore']!.text) : '';
      final modified = time != def.time ||
          (type == NotifyType.seasons && days != '${def.daysBefore}') ||
          v('titleAr') != def.titleAr ||
          v('titleEn') != def.titleEn ||
          v('bodyAr') != def.bodyAr ||
          v('bodyEn') != def.bodyEn;
      if (modified) {
        rows.add([type.name, time, days, v('titleAr'), v('titleEn'), v('bodyAr'), v('bodyEn')].join('\u001f'));
      }
    }
    final leads = _reminderLeads.toList()..sort();
    return {
      if (widget.role == 'owner') 'push': _pushEnabled,
      if (widget.showTechnical) 'pushVapidKey': _vapidCtrl.text.trim(),
      'pushTypes': [for (final t in NotifyType.values) if (_offeredTypes.contains(t)) t.name],
      'reminderLeads': leads,
      'reminderDefaultLead': leads.contains(_reminderDefaultLead) ? _reminderDefaultLead : leads.first,
      'reminderSources': [for (final s in const ['lit', 'mtg', 'day']) if (_reminderSources.contains(s)) s].join(','),
      'notifyTypes': rows,
    };
  }

  GlobalKey _settingsFieldKey(String id) => _settingsFieldKeys.putIfAbsent(id, GlobalKey.new);

  FocusNode _settingsFocusNode(String id) => _settingsFocusNodes.putIfAbsent(id, FocusNode.new);

  void _expandTypeTile(NotifyType type) {
    final ctl = _typeTileCtl[type];
    if (ctl != null && !ctl.isExpanded) ctl.expand();
  }

  void _expandAdvancedTile() {
    if (!_advancedCtl.isExpanded) _advancedCtl.expand();
  }

  bool _typeHasError(NotifyType type) {
    if (!_hasTemplate(type)) return false;
    final c = _typeCtrls[type];
    if (c == null) return false;
    final timeText = _normNumText(c['time']!.text);
    if (!isValidHm(timeText)) return true;
    if (type == NotifyType.seasons && isWorkerQuietHours(timeText)) return true;
    for (final k in const ['titleAr', 'titleEn', 'bodyAr', 'bodyEn']) {
      final t = c[k]!.text;
      if (unknownPlaceholders(type.name, t).isNotEmpty || t.contains('\u001f') || t.contains('\u001e')) {
        return true;
      }
    }
    return false;
  }

  String _tplFieldLabel(BuildContext context, String fieldKey) => switch (fieldKey) {
        'titleAr' => context.tr('nm_tplTitleAr'),
        'bodyAr' => context.tr('nm_tplBodyAr'),
        'titleEn' => context.tr('nm_tplTitleEn'),
        'bodyEn' => context.tr('nm_tplBodyEn'),
        _ => fieldKey,
      };

  List<AdminFormErrorItem> _collectSettingsErrors(BuildContext context) {
    final out = <AdminFormErrorItem>[];
    for (final type in NotifyType.values) {
      if (!_hasTemplate(type)) continue;
      final c = _typeCtrls[type];
      if (c == null) continue;
      final typeLabel = context.pick(type.labelAr, type.labelEn);
      final timeText = _normNumText(c['time']!.text);
      if (!isValidHm(timeText) || (type == NotifyType.seasons && isWorkerQuietHours(timeText))) {
        final id = 'notify-${type.name}-time';
        out.add(AdminFormErrorItem(
          id: id,
          label: '$typeLabel — ${context.tr('nm_pickTime')}',
          targetKey: _settingsFieldKey(id),
          onReveal: () => _expandTypeTile(type),
        ));
      }
      for (final k in const ['titleAr', 'bodyAr', 'titleEn', 'bodyEn']) {
        final t = c[k]!.text;
        if (unknownPlaceholders(type.name, t).isEmpty && !t.contains('\u001f') && !t.contains('\u001e')) continue;
        final id = 'notify-${type.name}-$k';
        out.add(AdminFormErrorItem(
          id: id,
          label: '$typeLabel — ${_tplFieldLabel(context, k)}',
          targetKey: _settingsFieldKey(id),
          focusNode: _settingsFocusNode(id),
          onReveal: () {
            if (k.endsWith('En') && !_englishTemplatesRevealed.contains(type)) {
              setState(() => _englishTemplatesRevealed.add(type));
            }
            _expandTypeTile(type);
          },
        ));
      }
    }
    if (widget.showTechnical && !isValidVapidKey(_vapidCtrl.text.trim())) {
      out.add(AdminFormErrorItem(
        id: 'vapid',
        label: '${context.tr('nm_advanced')} — ${context.tr('nm_vapidLabel')}',
        targetKey: _settingsFieldKey('vapid'),
        focusNode: _settingsFocusNode('vapid'),
        onReveal: _expandAdvancedTile,
      ));
    }
    return out;
  }

  void _expandInvalidTiles() {
    for (final type in NotifyType.values) {
      if (_hasTemplate(type) && _typeHasError(type)) _expandTypeTile(type);
    }
    if (widget.showTechnical && !isValidVapidKey(_vapidCtrl.text.trim())) {
      _expandAdvancedTile();
    }
  }

  void _jumpToSettingsError(AdminFormErrorItem item) {
    jumpToAdminFormError(item, isMounted: () => mounted);
  }

  /// First problem in the settings form (l10n key), or null.
  String? _settingsProblem() {
    if (widget.showTechnical && !isValidVapidKey(_vapidCtrl.text.trim())) return 'nm_errVapid';
    for (final type in NotifyType.values) {
      if (!_hasTemplate(type)) continue;
      final c = _typeCtrls[type]!;
      final timeText = _normNumText(c['time']!.text);
      if (!isValidHm(timeText)) return 'nm_errTime';
      if (type == NotifyType.seasons && isWorkerQuietHours(timeText)) return 'nm_errSeasonsQuietTime';
      for (final k in ['titleAr', 'titleEn', 'bodyAr', 'bodyEn']) {
        final t = c[k]!.text;
        if (unknownPlaceholders(type.name, t).isNotEmpty) return 'err_unknown_placeholder';
        if (t.contains('\u001f') || t.contains('\u001e')) return 'err_bad_char';
      }
    }
    return null;
  }

  Future<void> _saveSettings() async {
    await _actionGuard.runExclusive(() async {
      final problem = _settingsProblem();
      if (problem != null) {
        _expandInvalidTiles();
        setState(() => _showErrors = true);
        _snack(context.tr(problem), error: true);
        scrollAdminFormToTop(_scroll);
        return;
      }
      final currentPush = _collectPushMap();
      final payload = changedFields(_initialPush, currentPush);
      if (isBlockedNonProdWrite('settings/features', payload.keys)) {
        _snack(context.tr('admin_nonProdWriteBlocked'), error: true);
        return;
      }
      // validPushCore in firestore.rules requires reminderDefaultLead in reminderLeads.
      if (payload.containsKey('reminderDefaultLead') &&
          !payload.containsKey('reminderLeads') &&
          !_featuresData.containsKey('reminderLeads')) {
        payload['reminderLeads'] = currentPush['reminderLeads'];
      }
      if (payload.isEmpty) {
        setState(() {
          _dirty = false;
          _showErrors = false;
        });
        _snack(context.tr('noChanges'));
        return;
      }
      setState(() => _saving = true);
      try {
        await widget.repo.saveDocsFresh(['settings/features'], (current) {
          if (isStaleDoc(
            current['settings/features'],
            expectedExists: _shownFeatures != null,
            expectedUpdatedAt: _shownFeatures?.updatedAt,
          )) {
            throw const StaleDocumentException('settings/features');
          }
          return {'settings/features': payload};
        });
        if (!mounted) return;
        _initialPush = currentPush;
        setState(() {
          _dirty = false;
          _showErrors = false;
        });
        _snack(context.tr('nm_settingsSaved'));
      } catch (e) {
        if (mounted) _snack(context.tr('nm_saveFailed', {'e': formatAdminError(e, isAr: context.isAr)}), error: true);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    });
  }

  void _resetSettingsForm() {
    setState(() {
      _dirty = false;
      _showErrors = false;
      final doc = _lastFeatures;
      _lastFeatures = null;
      _populateFeatures(doc, force: true);
    });
  }

  void _discardAllOnBrowserBack() {
    _resetSettingsForm();
    if (_editorOpen) {
      _draftHelper.clear();
      setState(_closeEditorState);
    }
  }

  Future<void> _discardSettings() async {
    await _actionGuard.runExclusive(() async {
      final ok = await confirmDiscardChanges(context);
      if (!ok || !mounted) return;
      _resetSettingsForm();
    });
  }

  // ---------------------------------------------------------------------------
  // settings/notifications: scheduled announcements
  // ---------------------------------------------------------------------------

  void _openEditor({ScheduledNotification? row, bool retry = false}) {
    final now = CairoTime.now();
    setState(() {
      _editorOpen = true;
      _editingExisting = row != null && !retry;
      _draftFieldErrors = const {};
      _draftBannerError = null;
      _draftBannerErrorDetail = null;
      _englishRevealedForError = false;
      _previewEnglish = false;
      final bool soon;
      final DateTime day;
      final int minutes;
      if (row != null && !retry) {
        final c = CairoTime.fromInstant(row.atUtc);
        soon = false;
        day = DateTime(c.year, c.month, c.day);
        minutes = c.hour * 60 + c.minute;
      } else {
        // New: tomorrow 9 AM Cairo is a sane default; a retry goes out soon.
        final t = DateTime(now.year, now.month, now.day + 1);
        soon = retry;
        day = t;
        minutes = 9 * 60;
      }
      final titleAr = row?.titleAr ?? '';
      final titleEn = row?.titleEn ?? '';
      final bodyAr = row?.bodyAr ?? '';
      final bodyEn = row?.bodyEn ?? '';
      _lastDraftText['titleAr'] = titleAr;
      _lastDraftText['titleEn'] = titleEn;
      _lastDraftText['bodyAr'] = bodyAr;
      _lastDraftText['bodyEn'] = bodyEn;
      _draftTitleAr.text = titleAr;
      _draftTitleEn.text = titleEn;
      _draftBodyAr.text = bodyAr;
      _draftBodyEn.text = bodyEn;
      if (titleEn.trim().isNotEmpty || bodyEn.trim().isNotEmpty) {
        _englishTileCtrl.expand();
      } else {
        _englishTileCtrl.collapse();
      }
      final link = row?.link ?? '/';
      final eventKey = row?.eventKey ?? '';
      var linkLabel = _linkName(link);
      if (eventKey.isNotEmpty) linkLabel = '$linkLabel${context.tr('nm_linkedEventSuffix')}';
      final next = _Draft(
        id: _editingExisting ? row!.id : DayEvent.generateRandomId(),
        soon: soon,
        day: day,
        minutes: minutes,
        targets: retry && row != null ? _retryTargets(row) : (row?.targets ?? 'all'),
        link: link,
        linkLabelAr: linkLabel,
        linkLabelEn: linkLabel,
        eventKey: eventKey,
      );
      _draft = next;
      _initialDraft = next;
      _draftTitleAr.selection = TextSelection.collapsed(offset: _draftTitleAr.text.length);
      _initialDraftTitleAr = _draftTitleAr.text;
      _initialDraftTitleEn = _draftTitleEn.text;
      _initialDraftBodyAr = _draftBodyAr.text;
      _initialDraftBodyEn = _draftBodyEn.text;
    });
  }

  NotifySchedule _schedule = const NotifySchedule();

  String _retryTargets(ScheduledNotification row) =>
      _schedule.cloneDraftForRetry(row, row.id, row.atUtc).targets;

  ({String labelAr, String labelEn})? _knownLink(String path) {
    for (final t in builtInLinkTargets) {
      if (t.path == path) return (labelAr: t.labelAr, labelEn: t.labelEn);
    }
    return null;
  }

  /// Friendly name of a stored link for the row cards; unknown paths are
  /// shown left-to-right isolated so RTL text does not scramble them.
  String _linkName(String path) {
    final named = _knownLink(path);
    if (named != null) return context.pick(named.labelAr, named.labelEn);
    if (path.startsWith('/church-education/')) return context.tr('nm_meetingPage');
    if (path.startsWith('/page/') || path.startsWith('/section/')) return context.tr('nm_customPage', {'p': '\u2066$path\u2069'});
    return '\u2066$path\u2069';
  }

  DateTime get _draftAtUtc => _draft.soon
      ? DateTime.now().toUtc()
      : CairoTime.at(_draft.day.year, _draft.day.month, _draft.day.day, _draft.minutes).toUtc();

  void _revealAndScrollToFirstError(Map<String, String> fieldErrors) {
    final hasEnErr = fieldErrors.containsKey('titleEn') || fieldErrors.containsKey('bodyEn');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (hasEnErr && !_englishTileCtrl.isExpanded) {
        _englishTileCtrl.expand();
      }
      void scroll() {
        if (!mounted) return;
        final ordered = <(String, GlobalKey)>[
          ('titleAr', _keyTitleAr),
          ('bodyAr', _keyBodyAr),
          ('titleEn', _keyTitleEn),
          ('bodyEn', _keyBodyEn),
          ('when', _keyWhen),
          ('targets', _keyTargets),
          ('link', _keyLink),
        ];
        for (final (field, key) in ordered) {
          if (!fieldErrors.containsKey(field)) continue;
          final ctx = key.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 220), alignment: 0.15);
            break;
          }
        }
      }

      if (hasEnErr) {
        WidgetsBinding.instance.addPostFrameCallback((_) => scroll());
      } else {
        scroll();
      }
    });
  }

  Future<void> _saveDraft() async {
    await _actionGuard.runExclusive(() async {
      if (isBlockedNonProdWrite('settings/notifications', const ['schedule'])) {
        _snack(context.tr('admin_nonProdWriteBlocked'), error: true);
        return;
      }
      final row = ScheduledNotification(
        id: _draft.id,
        atUtc: _draftAtUtc,
        targets: _draft.targets,
        titleAr: _draftTitleAr.text.trim(),
        titleEn: _draftTitleEn.text.trim(),
        bodyAr: _draftBodyAr.text.trim(),
        bodyEn: _draftBodyEn.text.trim(),
        link: safeNotificationLink(_draft.link),
        eventKey: _draft.eventKey,
      );
      final fieldErrors = Map<String, String>.of(validateScheduledNotificationFields(row));
      final bannerErr = fieldErrors.remove('id');
      if (!_draft.soon && !row.atUtc.isAfter(DateTime.now().toUtc())) {
        fieldErrors['when'] = 'nm_errPast';
      }
      if (fieldErrors.isNotEmpty || bannerErr != null) {
        setState(() {
          _draftFieldErrors = fieldErrors;
          _draftBannerError = bannerErr;
          _draftBannerErrorDetail = null;
          if (fieldErrors.containsKey('titleEn') || fieldErrors.containsKey('bodyEn')) {
            _englishRevealedForError = true;
          }
        });
        _revealAndScrollToFirstError(fieldErrors);
        return;
      }
      if (_draft.targets == 'all' || _draft.soon) {
        final String summary;
        final String actionLabel;
        if (_draft.targets == 'all' && _draft.soon) {
          summary = context.tr('nm_confirmSendAllSummary', {'t': row.titleAr});
          actionLabel = context.tr('nm_sendToAllBtn');
        } else if (_draft.soon) {
          final target = _targetLook(row.targets).$1;
          summary = context.tr('nm_confirmSendTargetSoonSummary', {'target': target, 't': row.titleAr});
          actionLabel = context.tr('nm_sendNowBtn');
        } else {
          final when = _whenText(row.atUtc);
          if (_draft.targets == 'all') {
            summary = context.tr('nm_confirmScheduleAllSummary', {'when': when, 't': row.titleAr});
          } else {
            final target = _targetLook(row.targets).$1;
            summary = context.tr('nm_confirmScheduleTargetSummary', {'target': target, 'when': when, 't': row.titleAr});
          }
          actionLabel = context.tr('nm_confirmScheduleBtn');
        }
        final confirmed = await confirmNamedAction(
          context,
          summary: summary,
          actionLabel: actionLabel,
        );
        if (!confirmed || !mounted) return;
      }
      if (!_draft.soon && !row.atUtc.isAfter(DateTime.now().toUtc())) {
        const errs = {'when': 'nm_errPast'};
        setState(() {
          _draftFieldErrors = errs;
          _draftBannerError = null;
          _draftBannerErrorDetail = null;
        });
        _revealAndScrollToFirstError(errs);
        return;
      }
      final isAr = context.isAr;
      setState(() => _saving = true);
      try {
        await widget.repo.saveDocsFresh(['settings/notifications'], (current) {
          final fresh = NotifySchedule.fromDoc(current['settings/notifications']);
          final list = List<ScheduledNotification>.of(fresh.schedule);
          final idx = list.indexWhere((r) => r.id == row.id);
          if (_editingExisting) {
            if (idx < 0) throw _UserFacing('nm_errRowGone');
            if (!fresh.canEditRow(row.id)) throw _UserFacing('nm_errAlreadySending');
            list[idx] = row;
          } else {
            if (idx >= 0) throw _UserFacing('nm_errDuplicateId');
            if (list.length >= 20) throw _UserFacing('nm_errFull');
            list.add(row);
          }
          return {
            'settings/notifications': {'schedule': [for (final r in list) r.toRow()]},
          };
        });
        if (!mounted) return;
        _draftHelper.clear();
        setState(_closeEditorState);
        _snack(context.tr(_draft.soon ? 'nm_savedSoon' : 'nm_savedAt', {'when': _whenText(row.atUtc)}));
      } on _UserFacing catch (e) {
        if (mounted) {
          setState(() {
            _draftFieldErrors = const {};
            _draftBannerError = e.key;
            _draftBannerErrorDetail = null;
          });
        }
      } catch (e, st) {
        final secrets = [row.titleAr, row.titleEn, row.bodyAr, row.bodyEn];
        final safeDetail = redact(
          formatAdminError(e, isAr: isAr),
          secrets,
        );
        ErrorReporting.capture(
          redact('$e', secrets),
          st,
          section: 'admin_notifications',
          source: 'save_draft',
        );
        if (mounted) {
          setState(() {
            _draftFieldErrors = const {};
            _draftBannerError = 'nm_saveFailed';
            _draftBannerErrorDetail = safeDetail;
          });
          _snack(context.tr('nm_saveFailed', {'e': safeDetail}), error: true);
        }
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    });
  }

  Future<void> _deleteRow(ScheduledNotification row) async {
    await _actionGuard.runExclusive(() async {
      if (isBlockedNonProdWrite('settings/notifications', const ['schedule'])) {
        _snack(context.tr('admin_nonProdWriteBlocked'), error: true);
        return;
      }
      if (!_schedule.canDeleteRow(row.id)) {
        _snack(context.tr('err_cannot_delete_sending'), error: true);
        return;
      }
      final phase = _schedule.phaseOf(row, DateTime.now().toUtc());
      final ok = await _confirm(
        title: context.tr('nm_deleteTitle'),
        body: '«${row.titleAr}»\n\n${context.tr(phase == 'scheduled' || phase == 'queued' ? 'nm_deleteBodyPending' : 'nm_deleteBodyDone')}',
        action: context.tr('deleteRow'),
        destructive: true,
      );
      if (!ok || !mounted) return;
      setState(() => _saving = true);
      try {
        await widget.repo.saveDocsFresh(['settings/notifications'], (current) {
          final fresh = NotifySchedule.fromDoc(current['settings/notifications']);
          if (!fresh.canDeleteRow(row.id)) throw _UserFacing('err_cannot_delete_sending');
          return {
            'settings/notifications': {
              'schedule': [for (final r in fresh.schedule) if (r.id != row.id) r.toRow()],
            },
          };
        });
        if (!mounted) return;
        final pendingRawId = _draftHelper.pendingDraft?.values['id'];
        final pendingDraftId = pendingRawId is String ? pendingRawId.trim() : '';
        if (_editorOpen && _draft.id == row.id) {
          _draftHelper.clear();
          setState(_closeEditorState);
        } else if (pendingDraftId.isNotEmpty && pendingDraftId == row.id) {
          _draftHelper.clear();
          if (_editorOpen && _isDraftDirty) {
            _draftHelper.flushNow();
          }
        }
        _snack(context.tr('nm_deleted'));
      } on _UserFacing catch (e) {
        if (mounted) _snack(context.tr(e.key), error: true);
      } catch (e) {
        if (mounted) _snack(context.tr('nm_saveFailed', {'e': formatAdminError(e, isAr: context.isAr)}), error: true);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    });
  }

  Future<void> _clearSentLog() async {
    await _actionGuard.runExclusive(() async {
      if (isBlockedNonProdWrite('settings/notifications', const ['sentLog'])) {
        _snack(context.tr('admin_nonProdWriteBlocked'), error: true);
        return;
      }
      final shown = _shownNotifications;
      final expectedExists = shown != null;
      final expectedUpdatedAt = shown?.updatedAt;
      final ok = await _confirm(
        title: context.tr('clearSentLog'),
        body: context.tr('clearLogConfirm'),
        action: context.tr('clearSentLog'),
        destructive: true,
      );
      if (!ok || !mounted) return;
      setState(() => _saving = true);
      try {
        await widget.repo.saveDocsFresh(['settings/notifications'], (current) {
          if (isStaleDoc(
            current['settings/notifications'],
            expectedExists: expectedExists,
            expectedUpdatedAt: expectedUpdatedAt,
          )) {
            throw const StaleDocumentException('settings/notifications');
          }
          return {'settings/notifications': {'sentLog': <String>[]}};
        });
        if (mounted) _snack(context.tr('nm_logCleared'));
      } catch (e) {
        if (mounted) _snack(context.tr('nm_saveFailed', {'e': formatAdminError(e, isAr: context.isAr)}), error: true);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    });
  }

  Future<void> _testOnDevice() async {
    final title = _draftTitleAr.text.trim().isNotEmpty ? _draftTitleAr.text.trim() : context.tr('nm_testTitle');
    final body = _draftBodyAr.text.trim().isNotEmpty ? _draftBodyAr.text.trim() : context.tr('nm_testBody');
    final ok = await widget.webPushBridge.showLocalNotification((
      title: title,
      body: body,
      icon: '/icons/Icon-192.png',
      link: null,
    ));
    if (!mounted) return;
    if (ok) {
      _snack(context.tr('deviceTestSuccess'));
    } else {
      await widget.pushEnv.refreshPermission();
      if (!mounted) return;
      final permDenied = widget.pushEnv.isSupported && widget.pushEnv.permission != 'granted';
      _snack(context.tr(permDenied ? 'deviceTestPermDenied' : 'deviceTestUnsupported'), error: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Link / event picker
  // ---------------------------------------------------------------------------

  Future<List<AdminDoc>?> _readCollectionForPicker(String collection) async {
    try {
      return await widget.repo.getActiveOnce(collection).timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    }
  }

  bool get _hasFreshLinkCache {
    final cachedAt = _linkCollectionsCachedAt;
    if (_cachedLinkCollections == null || cachedAt == null) return false;
    return DateTime.now().difference(cachedAt) < _linkCollectionsCacheTtl;
  }

  Future<List<List<AdminDoc>>> _loadLinkCollections() async {
    if (_hasFreshLinkCache) return _cachedLinkCollections!;
    final inFlight = _linkCollectionsInFlight;
    if (inFlight != null) return inFlight;

    final repo = widget.repo;
    final future = () async {
      final raw = await Future.wait([
        _readCollectionForPicker('pages'),
        _readCollectionForPicker('categories'),
        _readCollectionForPicker('liturgies'),
        _readCollectionForPicker('meetings'),
        _readCollectionForPicker('seasons'),
      ]);
      final allOk = raw.every((list) => list != null);
      final resolved = [for (final list in raw) list ?? const <AdminDoc>[]];
      if (allOk && identical(widget.repo, repo)) {
        _cachedLinkCollections = resolved;
        _linkCollectionsCachedAt = DateTime.now();
      }
      return resolved;
    }();
    _linkCollectionsInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_linkCollectionsInFlight, future)) {
        _linkCollectionsInFlight = null;
      }
    }
  }

  /// Cached one-off reads when the picker opens (no listener stays open; ADR-204).
  Future<List<_LinkChoice>> _loadLinkChoices() async {
    final results = await _loadLinkCollections();
    String s(AdminDoc d, String k) => '${d.data[k] ?? ''}'.trim();
    final out = <_LinkChoice>[
      for (final t in builtInLinkTargets) _LinkChoice(t.path, t.labelAr, t.labelEn, 'pages'),
      for (final p in results[0])
        if (isValidSlug(s(p, 'slug'))) _LinkChoice(customPagePath(s(p, 'slug')), s(p, 'titleAr'), s(p, 'titleEn'), 'pages'),
      for (final c in results[1])
        if (isValidSlug(s(c, 'slug'))) _LinkChoice(categoryPath(s(c, 'slug')), s(c, 'nameAr'), s(c, 'nameEn'), 'pages'),
    ];
    void addEvent(String group, String path, String key, String ar, String en) {
      if (ar.isEmpty && en.isEmpty) return;
      // Only ids the rules accept become an event link; others still open the page.
      out.add(_LinkChoice(path, ar.isEmpty ? en : ar, en.isEmpty ? ar : en, group, eventKey: isValidPushEventKey(key) ? key : ''));
    }

    for (final d in results[2]) {
      addEvent('liturgies', '/mass-schedule', EventKey.liturgy(d.id), s(d, 'nameAr'), s(d, 'nameEn'));
    }
    for (final d in results[3]) {
      addEvent('meetings', detailPathFor(DetailKind.meeting, d.id), EventKey.meeting(d.id), s(d, 'nameAr'), s(d, 'nameEn'));
    }
    for (final d in results[4]) {
      addEvent('seasons', '/mass-schedule', EventKey.seasonService(d.id), s(d, 'nameAr'), s(d, 'nameEn'));
    }
    for (final e in DayEvent.listFrom(_featuresData['dayEvents'])) {
      addEvent('dayEvents', '/', EventKey.dayEvent(e.id), e.titleAr, e.titleEn);
    }
    return out;
  }

  Future<void> _pickLink() async {
    final picked = await showDialog<_LinkChoice>(
      context: context,
      builder: (ctx) => _LinkPickerDialog(load: _loadLinkChoices),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _draft = _draft.copyWith(
        link: picked.path,
        eventKey: picked.eventKey,
        linkLabelAr: picked.labelAr,
        linkLabelEn: picked.labelEn,
      );
      _clearDraftErrorKey('link');
    });
    _draftHelper.scheduleSave();
  }

  // ---------------------------------------------------------------------------
  // Small helpers
  // ---------------------------------------------------------------------------

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text, style: error ? TextStyle(color: context.pal.onAlert) : null),
      backgroundColor: error ? context.pal.alert : null,
    ));
  }

  Future<bool> _confirm({required String title, required String body, required String action, bool destructive = false}) async {
    return confirmNamedAction(
      context,
      title: title,
      summary: body,
      actionLabel: action,
      destructive: destructive,
    );
  }

  String _digits(String s) => s;

  String _hmText(int minutes) {
    final hm = '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
    return context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);
  }

  /// «الثلاثاء ١٠ نوفمبر، ٧:٠٠ م» in Cairo time.
  String _whenText(DateTime utc) {
    final c = CairoTime.fromInstant(utc);
    final day = '${weekdayName(c.weekday, arabic: context.isAr)} ${formatDayMonth(DateTime(c.year, c.month, c.day), arabic: context.isAr)}';
    return '$day${context.isAr ? '،' : ','} ${_hmText(c.hour * 60 + c.minute)}';
  }

  /// «منذ ١٢ دقيقة» / «12 min ago».
  String _ago(DateTime utc) {
    final d = DateTime.now().toUtc().difference(utc);
    if (d.inMinutes < 1) return context.tr('nm_justNow');
    String unit(int n, String one, String two, String few, String many) {
      if (!context.isAr) return '';
      if (n == 1) return one;
      if (n == 2) return two;
      return '$n ${n <= 10 ? few : many}';
    }

    if (d.inMinutes < 60) {
      final n = d.inMinutes;
      return context.isAr ? 'منذ ${unit(n, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة')}' : '$n min ago';
    }
    if (d.inHours < 48) {
      final n = d.inHours;
      return context.isAr ? 'منذ ${unit(n, 'ساعة', 'ساعتين', 'ساعات', 'ساعة')}' : '$n h ago';
    }
    final n = d.inDays;
    return context.isAr ? 'منذ ${unit(n, 'يوم', 'يومين', 'أيام', 'يومًا')}' : '$n days ago';
  }

  Widget _chip({
    Key? key,
    required String label,
    required bool selected,
    required ValueChanged<bool> onSelected,
    IconData? icon,
    bool filter = false,
  }) {
    final style = TextStyle(color: selected ? context.pal.onBar : context.pal.primary, fontWeight: FontWeight.w600);
    final avatar = icon == null ? null : Icon(icon, size: 18, color: selected ? context.pal.onBar : context.pal.primary);
    return filter
        ? FilterChip(
            key: key,
            label: Text(label),
            avatar: selected ? null : avatar,
            selected: selected,
            selectedColor: context.pal.bar,
            side: BorderSide.none,
            checkmarkColor: context.pal.onBar,
            labelStyle: style,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: onSelected,
          )
        : ChoiceChip(
            key: key,
            label: Text(label),
            avatar: avatar,
            selected: selected,
            selectedColor: context.pal.bar,
            side: BorderSide.none,
            showCheckmark: false,
            labelStyle: style,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: onSelected,
          );
  }

  void _retry() {
    setState(() {
      _featuresStream = widget.repo.watchDoc('settings/features');
      _notificationsStream = widget.repo.watchDoc('settings/notifications');
      _featuresLoaded = false;
      _shownFeatures = null;
      _lastFeatures = null;
      _shownNotifications = null;
      _featuresData = const {};
      _latestFeatures = const FeatureSettings();
      _dirty = false;
      _showErrors = false;
      _leadsNote = null;
    });
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  bool _syncFeaturesSnapshot(AsyncSnapshot<AdminDoc?> featSnap) {
    final ready = featSnap.connectionState != ConnectionState.waiting || featSnap.hasData;
    final latest = featSnap.data;
    var changed = false;
    var echo = false;
    if (ready) {
      _latestFeatures = FeatureSettings.fromMap(latest?.data);
      changed = !_featuresLoaded ||
          !sameTimestamp(latest?.updatedAt, _shownFeatures?.updatedAt) ||
          (latest == null) != (_shownFeatures == null) ||
          (latest?.updatedAt == null &&
              _shownFeatures?.updatedAt == null &&
              !sameValue(latest?.data, _shownFeatures?.data));
      echo = _featuresLoaded && isEchoOfEditor(_shownFeatures?.data ?? const {}, latest?.data, _collectPushMap());
      if (changed && (!_dirty && !_saving || echo)) {
        _shownFeatures = latest;
        _featuresLoaded = true;
        _englishEnabled = FeatureSettings.fromMap(latest?.data).englishEnabled;
        if (!_showDraftEnglish) _previewEnglish = false;
        if (!_dirty && !_saving) {
          _populateFeatures(latest, force: true);
        } else {
          _lastFeatures = latest;
          _featuresData = latest?.data ?? const <String, dynamic>{};
        }
      }
    }
    return _featuresLoaded && changed && (_dirty || _saving) && !echo;
  }

  Widget _buildStreamErrorScaffold(
    BuildContext context,
    AsyncSnapshot<AdminDoc?> snap,
    String source,
  ) =>
      Scaffold(
        backgroundColor: context.pal.background,
        body: AdminStreamErrorView(
          error: snap.error!,
          stackTrace: snap.stackTrace,
          section: 'admin_notifications',
          source: source,
          onRetry: _retry,
        ),
      );

  bool get _reloadLocked => _saving || _actionGuard.isAnyBusy;

  Widget _buildStaleFeaturesBanner(BuildContext context, AdminDoc? latest) => AdminStaleDocBanner(
        locked: _reloadLocked,
        onReload: () {
          if (_reloadLocked) return;
          setState(() {
            _dirty = false;
            _showErrors = false;
            _leadsNote = null;
            _shownFeatures = latest;
            _englishEnabled = FeatureSettings.fromMap(latest?.data).englishEnabled;
            if (!_showDraftEnglish) _previewEnglish = false;
            _populateFeatures(latest, force: true);
          });
        },
      );

  Widget _buildSettingsList(
    BuildContext context, {
    required List<AdminFormErrorItem> summaryErrors,
    required bool notifLoading,
  }) =>
      Expanded(
        child: SingleChildScrollView(
          key: const ValueKey('notifications-admin-list'),
          controller: _scroll,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isProdAdminEnvironment()) ...[
                      const NonProdAdminBanner(scopedToNotifications: true),
                      const SizedBox(height: 12),
                    ],
                    if (summaryErrors.isNotEmpty)
                      AdminErrorSummaryBanner(
                        errors: summaryErrors,
                        onSelect: _jumpToSettingsError,
                      ),
                    _statusCard(context, loading: notifLoading),
                    const SizedBox(height: 16),
                    _scheduledSection(context, loading: notifLoading),
                    const SizedBox(height: 16),
                    _typesSection(context),
                    const SizedBox(height: 16),
                    _remindSection(context),
                    const SizedBox(height: 16),
                    _sentLogSection(context),
                    if (widget.showTechnical) ...[
                      const SizedBox(height: 16),
                      _advancedSection(context),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _buildNotificationsBody(
    BuildContext context,
    AsyncSnapshot<AdminDoc?> featSnap,
    AsyncSnapshot<AdminDoc?> notifSnap,
  ) {
    if (notifSnap.hasError) {
      return _buildStreamErrorScaffold(context, notifSnap, 'notifications_stream');
    }
    final stale = _syncFeaturesSnapshot(featSnap);
    final notifLoading = notifSnap.connectionState == ConnectionState.waiting && !notifSnap.hasData;
    if (!notifLoading && !_saving) _shownNotifications = notifSnap.data;
    _schedule = NotifySchedule.fromDoc(notifSnap.data?.data);
    final summaryErrors = _showErrors ? _collectSettingsErrors(context) : const <AdminFormErrorItem>[];
    return UnsavedGuard(
      dirty: _dirty || _isDraftDirty,
      handlePop: false,
      onBrowserBackDiscard: _discardAllOnBrowserBack,
      child: Scaffold(
        backgroundColor: context.pal.background,
        body: Column(
          children: [
            if (stale) _buildStaleFeaturesBanner(context, featSnap.data),
            _buildSettingsList(context, summaryErrors: summaryErrors, notifLoading: notifLoading),
          ],
        ),
        bottomNavigationBar: UnsavedBar(
          dirty: _dirty,
          saving: _saving,
          disabled: _actionGuard.isBusy,
          saveDisabled: !isProdAdminEnvironment(),
          onSave: _saveSettings,
          onCancel: _discardSettings,
          saveKey: const ValueKey('save-settings'),
          cancelKey: const ValueKey('discard-settings'),
          message: context.tr('nm_unsaved'),
          saveLabel: context.tr('nm_saveSettings'),
          cancelLabel: context.tr('nm_discard'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    registerStrings(_notificationsAdminStrings);
    registerAdminStrings();
    return StreamBuilder<AdminDoc?>(
      key: ObjectKey(_featuresStream),
      stream: _featuresStream,
      builder: (context, featSnap) {
        if (featSnap.hasError) {
          return _buildStreamErrorScaffold(context, featSnap, 'features_stream');
        }
        return StreamBuilder<AdminDoc?>(
          key: ObjectKey(_notificationsStream),
          stream: _notificationsStream,
          builder: (context, notifSnap) => _buildNotificationsBody(context, featSnap, notifSnap),
        );
      },
    );
  }

  // ---- section scaffolding ----

  Widget _section(BuildContext context,
      {required Key key, required IconData icon, required String title, String? subtitle, Widget? trailing, required List<Widget> children}) {
    return Card(
      key: key,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: context.pal.primary.withValues(alpha: 0.12),
                  child: Icon(icon, color: context.pal.primary, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle, style: TextStyle(color: context.pal.muted, fontSize: 13, height: 1.4)),
                    ],
                  ]),
                ),
              ],
            ),
            if (trailing != null) ...[const SizedBox(height: 12), trailing],
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _banner(BuildContext context, {required IconData icon, required Color color, required String text, Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: context.pal.ink, height: 1.45))),
        ]),
      );

  // ---- 1. status ----

  Widget _statusCard(BuildContext context, {required bool loading}) {
    final health = _schedule.health;
    final last = health.lastRunAt;
    final age = last == null ? null : DateTime.now().toUtc().difference(last);
    final (Color color, IconData icon, String title, String detail) = switch (age) {
      null => (context.pal.muted, Icons.hourglass_empty, context.tr('nm_senderNever'), context.tr('nm_senderNeverHint')),
      final a when a > const Duration(hours: 3) || health.status == 'error' =>
        (context.pal.alert, Icons.error_outline, context.tr('nm_senderStopped'), context.tr('nm_senderStoppedHint')),
      final a when a > const Duration(hours: 1) =>
        (context.pal.goldText, Icons.warning_amber_outlined, context.tr('nm_senderLate'), context.tr('nm_senderLateHint')),
      _ => (context.pal.success, Icons.check_circle_outline, context.tr('nm_senderOk'), context.tr('nm_senderOkHint')),
    };
    return _section(
      context,
      key: const ValueKey('nm-status'),
      icon: Icons.notifications_active_outlined,
      title: context.tr('nm_statusTitle'),
      subtitle: context.tr('nm_statusSubtitle'),
      children: [
        AdminStateSwitch(
          key: const ValueKey('push-master-switch'),
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr('nm_masterSwitch'), style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(
            widget.role == 'owner'
                ? context.tr(_pushEnabled ? 'nm_masterOnHint' : 'nm_masterOffHint')
                : context.tr('nm_masterOwnerOnly'),
          ),
          value: _pushEnabled,
          onLabel: context.tr('switch_enabled'),
          offLabel: context.tr('switch_disabled'),
          onChanged: widget.role == 'owner'
              ? (v) => setState(() {
                    _pushEnabled = v;
                    _markDirty();
                  })
              : null,
        ),
        if (!_pushEnabled) ...[
          const SizedBox(height: 4),
          _banner(context,
              key: const ValueKey('push-off-banner'), icon: Icons.notifications_off_outlined, color: context.pal.goldText, text: context.tr('nm_pushOffBanner')),
        ],
        const Divider(height: 28),
        if (loading)
          Row(
            key: const ValueKey('sender-health-loading'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.muted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('nm_senderLoading'),
                      style: TextStyle(color: context.pal.muted, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.tr('nm_senderLoadingHint'),
                      style: TextStyle(fontSize: 13, color: context.pal.ink, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          )
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, key: const ValueKey('sender-health'), style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15)),
                if (last != null)
                  Text(context.tr('nm_lastCheck', {'ago': _ago(last), 'when': _whenText(last)}),
                      style: TextStyle(color: context.pal.muted, fontSize: 12.5)),
                const SizedBox(height: 4),
                Text(detail, style: TextStyle(fontSize: 13, color: context.pal.ink, height: 1.4)),
                if (health.lastError != null && health.lastError!.isNotEmpty && age != null && age > const Duration(hours: 1))
                  Text(context.tr('nm_lastError', {'e': scrubText(health.lastError!)}), style: TextStyle(fontSize: 12, color: context.pal.alert)),
              ]),
            ),
          ]),
        if (widget.showTechnical) ...[
          const Divider(height: 24),
          Text(context.tr('nm_webHealthTitle'), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: context.pal.primaryDeep)),
          const SizedBox(height: 8),
          WebPushHealthRows(repo: widget.repo),
        ],
      ],
    );
  }

  // ---- 2. scheduled announcements ----

  Widget _scheduledSection(BuildContext context, {required bool loading}) {
    final now = DateTime.now().toUtc();
    final rows = List<ScheduledNotification>.of(_schedule.schedule);
    final pending = rows.where((r) => const {'scheduled', 'queued', 'sending'}.contains(_schedule.phaseOf(r, now))).toList()
      ..sort((a, b) => a.atUtc.compareTo(b.atUtc));
    final done = rows.where((r) => !pending.contains(r)).toList()..sort((a, b) => b.atUtc.compareTo(a.atUtc));
    final full = rows.length >= 20;
    return _section(
      context,
      key: const ValueKey('nm-scheduled'),
      icon: Icons.campaign_outlined,
      title: context.tr('nm_scheduledTitle'),
      subtitle: context.tr('nm_scheduledSubtitle'),
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const ValueKey('addScheduledPush'),
            icon: const Icon(Icons.add),
            label: Text(context.tr('addScheduledPush')),
            onPressed: full || _editorOpen || _saving || _actionGuard.isBusy ? null : () => _openEditor(),
          ),
          Text(context.tr('nm_countOf20', {'n': _digits('${rows.length}')}), style: TextStyle(color: context.pal.muted, fontSize: 12.5)),
        ],
      ),
      children: [
        if (full) ...[
          _banner(context, icon: Icons.info_outline, color: context.pal.goldText, text: context.tr('nm_fullHint')),
          const SizedBox(height: 8),
        ],
        if (_draftHelper.hasPendingDraft && !loading)
          AdminDraftRestoreBanner(
            enabled: !_saving && !_actionGuard.isBusy,
            confirmOverwrite: _isDraftDirty,
            actionGuard: _actionGuard,
            onRestore: _draftHelper.restorePending,
            onDiscard: _draftHelper.discardPending,
          ),
        if (_draftHelper.hasSaveWarning && !loading)
          AdminDraftSaveWarningBanner(
            onDismiss: _draftHelper.dismissSaveWarning,
          ),
        if (_editorOpen) _editor(context),
        if (rows.isEmpty && !_editorOpen)
          Padding(
            key: const ValueKey('schedule-empty'),
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(children: [
              Icon(Icons.outbox_outlined, size: 36, color: context.pal.muted),
              const SizedBox(height: 6),
              Text(context.tr('emptySchedule'), textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
            ]),
          ),
        if (pending.isNotEmpty) _subhead(context, context.tr('nm_upcoming')),
        for (final r in pending) _rowCard(context, r),
        if (done.isNotEmpty) _subhead(context, context.tr('nm_past')),
        for (final r in done) _rowCard(context, r),
      ],
    );
  }

  Widget _subhead(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.bold, color: context.pal.muted, fontSize: 13)),
      );

  (String, Color, IconData) _phaseLook(String phase) => switch (phase) {
        'scheduled' => (context.tr('statusScheduled'), context.pal.primary, Icons.schedule),
        'queued' => (context.tr('statusQueued'), context.pal.primary, Icons.hourglass_top),
        'sending' => (context.tr('statusSending'), context.pal.goldText, Icons.send_outlined),
        'ok' => (context.tr('statusSent'), context.pal.success, Icons.check_circle_outline),
        'partial' => (context.tr('statusPartial'), context.pal.goldText, Icons.rule),
        'unconfirmed' => (context.tr('statusUnconfirmed'), context.pal.alert, Icons.help_outline),
        'expired' => (context.tr('statusExpired'), context.pal.muted, Icons.event_busy_outlined),
        _ => (context.tr('statusError'), context.pal.alert, Icons.error_outline),
      };

  (String, IconData) _targetLook(String t) => switch (t) {
        'app' => (context.tr('pushTargetApp'), Icons.android),
        'web' => (context.tr('pushTargetWeb'), Icons.language),
        _ => (context.tr('pushTargetAll'), Icons.devices),
      };

  Widget _meta(BuildContext context, IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: context.pal.muted),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: TextStyle(fontSize: 12.5, color: context.pal.muted), overflow: TextOverflow.ellipsis)),
      ]);

  List<String> _pushShareWarnings(
    BuildContext context,
    ScheduledNotification row,
    String phase,
  ) {
    final warnings = <String>[];
    if (const {'cancelled', 'error', 'partial', 'unconfirmed', 'expired'}.contains(phase)) {
      warnings.add(context.tr('waWarnPushNotSent'));
    }
    final rawTarget = normalizeUrlInput(row.link);
    final targetPath = rawTarget.isEmpty ? '/' : rawTarget;
    final canon = canonicalRoute(targetPath);
    final routeDisabled = (isInternalAppLink(targetPath) && canon == null) ||
        (canon != null && !_latestFeatures.routeEnabled(canon)) ||
        adminSectionShareUrl(_latestFeatures, AdminShareItem(collection: targetPath)) == null;
    if (routeDisabled) {
      warnings.add(context.tr('waWarnDisabledRoute'));
    }
    return warnings;
  }

  Future<void> _shareScheduledPush(
    BuildContext context,
    ScheduledNotification row,
    String phase,
  ) =>
      _actionGuard.runExclusive(() async {
        final warnings = _pushShareWarnings(context, row, phase);
        await showAdminWhatsAppShareSheet(
          context,
          features: _latestFeatures,
          options: AdminWhatsAppShareOptions(
            initialArabic: _latestFeatures.englishEnabled ? context.isAr : true,
            warnings: warnings,
            messageBuilder: (arabic) => formatScheduledPushWhatsAppMessage(
              row,
              features: _latestFeatures,
              arabic: arabic,
            ),
          ),
        );
      });

  Widget _rowCard(BuildContext context, ScheduledNotification row) {
    final now = DateTime.now().toUtc();
    final phase = _schedule.phaseOf(row, now);
    final (label, color, icon) = _phaseLook(phase);
    final (tLabel, tIcon) = _targetLook(row.targets);
    final linkText = _linkName(row.link);
    final canEdit = _schedule.canEditRow(row.id) && !_editorOpen;
    final canRetry = const {'partial', 'error', 'unconfirmed', 'expired'}.contains(phase) && !_editorOpen && _schedule.schedule.length < 20;
    final explain = context.tr('nm_phase_$phase');
    return Container(
      key: ValueKey('row-${row.id}'),
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.pal.surface,
        borderRadius: BorderRadius.circular(12),
        border: BorderDirectional(start: BorderSide(color: color, width: 4)),
        boxShadow: [BoxShadow(color: context.pal.shadow(0.06), blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _PhasePill(label: label, color: color, icon: icon),
            Text(_whenText(row.atUtc), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 6),
        Text(row.titleAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        if (row.bodyAr.isNotEmpty) Text(row.bodyAr, style: TextStyle(color: context.pal.muted, fontSize: 13), maxLines: 3, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 6),
        Wrap(spacing: 14, runSpacing: 4, children: [
          _meta(context, tIcon, tLabel),
          _meta(context, row.eventKey.isNotEmpty ? Icons.event_available_outlined : Icons.open_in_new, context.tr('nm_opens', {'page': linkText})),
          if (row.titleEn.isNotEmpty) _meta(context, Icons.translate, context.tr('nm_hasEnglish')),
        ]),
        if (explain != 'nm_phase_$phase') ...[
          const SizedBox(height: 6),
          Text(explain, style: TextStyle(fontSize: 12.5, color: color == context.pal.muted ? context.pal.muted : context.pal.ink)),
        ],
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Wrap(spacing: 4, children: [
            CopyWhatsAppButton(
              key: ValueKey('copy-wa-${row.id}'),
              onPressed: (_saving || _actionGuard.isBusy)
                  ? null
                  : () => _shareScheduledPush(context, row, phase),
            ),
            if (canEdit)
              TextButton.icon(
                key: ValueKey('edit-${row.id}'),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(context.tr('nm_edit')),
                onPressed: (_saving || _actionGuard.isBusy) ? null : () => _openEditor(row: row),
              ),
            if (canRetry)
              TextButton.icon(
                key: ValueKey('retry-${row.id}'),
                icon: const Icon(Icons.replay, size: 18),
                label: Text(context.tr('cloneForRetry')),
                onPressed: (_saving || _actionGuard.isBusy) ? null : () => _openEditor(row: row, retry: true),
              ),
            if (_schedule.canDeleteRow(row.id))
              TextButton.icon(
                key: ValueKey('delete-${row.id}'),
                icon: Icon(Icons.delete_outline, size: 18, color: context.pal.alert),
                label: Text(context.tr('deleteRow'), style: TextStyle(color: context.pal.alert)),
                onPressed: (_saving || _actionGuard.isBusy || !isProdAdminEnvironment())
                    ? null
                    : () => _deleteRow(row),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _step(BuildContext context, String n, String title, {String? hint}) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: context.pal.primary,
            child: Text(n, style: TextStyle(color: context.pal.onPrimary, fontSize: 12, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              if (hint != null) Text(hint, style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.4)),
            ]),
          ),
        ]),
      );

  Widget _editor(BuildContext context) {
    final showEnglishSection = _showDraftEnglish;
    return Padding(
      key: const ValueKey('push-editor'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
      color: context.pal.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: context.pal.primary.withValues(alpha: 0.45), width: 1.5),
      ),
      child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(context.tr(_editingExisting ? 'nm_editTitle' : 'nm_newTitle'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
          IconButton(
            key: const ValueKey('editor-close'),
            tooltip: context.tr('cancel'),
            icon: const Icon(Icons.close),
            onPressed: (_saving || _actionGuard.isBusy) ? null : _closeDraft,
          ),
        ]),
        // Step 1: text
        _step(context, _digits('1'), context.tr('nm_stepText'), hint: context.tr('nm_stepTextHint')),
        KeyedSubtree(
          key: _keyTitleAr,
          child: TextField(
            key: const ValueKey('draft-titleAr'),
            controller: _draftTitleAr,
            maxLength: 120,
            decoration: InputDecoration(
              labelText: context.tr('nm_titleArLabel'),
              hintText: context.tr('nm_titleArHint'),
              errorText: _fieldErr(context, 'titleAr'),
            ),
          ),
        ),
        const SizedBox(height: 4),
        KeyedSubtree(
          key: _keyBodyAr,
          child: TextField(
            key: const ValueKey('draft-bodyAr'),
            controller: _draftBodyAr,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: context.tr('nm_bodyArLabel'),
              hintText: context.tr('nm_bodyArHint'),
              errorText: _fieldErr(context, 'bodyAr'),
            ),
          ),
        ),
        if (showEnglishSection)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const ValueKey('draft-english'),
              controller: _englishTileCtrl,
              tilePadding: EdgeInsets.zero,
              initiallyExpanded: _hasDraftEnglishError || _draftTitleEn.text.isNotEmpty || _draftBodyEn.text.isNotEmpty,
              leading: const Icon(Icons.translate),
              title: Text(context.tr('nm_englishOptional')),
              subtitle: Text(context.tr('nm_englishOptionalHint'), style: TextStyle(fontSize: 12, color: context.pal.muted)),
              children: [
                KeyedSubtree(
                  key: _keyTitleEn,
                  child: TextField(
                    key: const ValueKey('draft-titleEn'),
                    controller: _draftTitleEn,
                    maxLength: 120,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: context.tr('nm_titleEnLabel'),
                      errorText: _fieldErr(context, 'titleEn'),
                    ),
                  ),
                ),
                KeyedSubtree(
                  key: _keyBodyEn,
                  child: TextField(
                    key: const ValueKey('draft-bodyEn'),
                    controller: _draftBodyEn,
                    maxLength: 300,
                    minLines: 2,
                    maxLines: 4,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: context.tr('nm_bodyEnLabel'),
                      errorText: _fieldErr(context, 'bodyEn'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        // Step 2: when
        KeyedSubtree(
          key: _keyWhen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _step(context, _digits('2'), context.tr('nm_stepWhen'), hint: context.tr('nm_stepWhenHint')),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _chip(
                  key: const ValueKey('when-soon'),
                  label: context.tr('sendAtEarliest'),
                  icon: Icons.bolt,
                  selected: _draft.soon,
                  onSelected: (_) {
                    setState(() {
                      _draft = _draft.copyWith(soon: true);
                      _clearDraftErrorKey('when');
                    });
                    _draftHelper.scheduleSave();
                  },
                ),
                _chip(
                  key: const ValueKey('when-at'),
                  label: context.tr('nm_whenAt'),
                  icon: Icons.event,
                  selected: !_draft.soon,
                  onSelected: (_) {
                    setState(() {
                      _draft = _draft.copyWith(soon: false);
                      _clearDraftErrorKey('when');
                    });
                    _draftHelper.scheduleSave();
                  },
                ),
              ]),
              if (!_draft.soon) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                    key: const ValueKey('pick-date'),
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: Text('${weekdayName(_draft.day.weekday, arabic: context.isAr)} ${formatDate(_draft.day, arabic: context.isAr)}'),
                    onPressed: () async {
                      final today = CairoTime.now();
                      final first = DateTime(today.year, today.month, today.day);
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _draft.day.isBefore(first) ? first : _draft.day,
                        firstDate: first,
                        lastDate: first.add(const Duration(days: 120)),
                      );
                      if (picked != null && mounted) {
                        setState(() {
                          _draft = _draft.copyWith(day: DateTime(picked.year, picked.month, picked.day));
                          _clearDraftErrorKey('when');
                        });
                        _draftHelper.scheduleSave();
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('pick-time'),
                    icon: const Icon(Icons.access_time, size: 18),
                    label: Text(_hmText(_draft.minutes)),
                    onPressed: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(hour: _draft.minutes ~/ 60, minute: _draft.minutes % 60),
                      );
                      if (picked != null && mounted) {
                        setState(() {
                          _draft = _draft.copyWith(minutes: picked.hour * 60 + picked.minute);
                          _clearDraftErrorKey('when');
                        });
                        _draftHelper.scheduleSave();
                      }
                    },
                  ),
                ]),
                const SizedBox(height: 6),
                Text(
                  context.tr('nm_whenSummary', {'when': _whenText(_draftAtUtc)}),
                  key: const ValueKey('when-summary'),
                  style: TextStyle(fontSize: 12.5, color: _fieldErr(context, 'when') != null ? context.pal.alert : context.pal.muted),
                ),
                if (_fieldErr(context, 'when') case final whenErr?)
                  Text(whenErr, style: TextStyle(color: context.pal.alert, fontSize: 12.5)),
              ],
            ],
          ),
        ),
        // Step 3: who
        KeyedSubtree(
          key: _keyTargets,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _step(context, _digits('3'), context.tr('nm_stepWho'), hint: context.tr('nm_stepWhoHint')),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final t in const ['all', 'app', 'web'])
                  _chip(
                    key: ValueKey('target-$t'),
                    label: _targetLook(t).$1,
                    icon: _targetLook(t).$2,
                    selected: _draft.targets == t,
                    onSelected: (_) {
                      setState(() {
                        _draft = _draft.copyWith(targets: t);
                        _clearDraftErrorKey('targets');
                      });
                      _draftHelper.scheduleSave();
                    },
                  ),
              ]),
              if (_fieldErr(context, 'targets') case final targetsErr?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    targetsErr,
                    key: const ValueKey('draft-targets-error'),
                    style: TextStyle(color: context.pal.alert, fontSize: 12.5),
                  ),
                ),
            ],
          ),
        ),
        // Step 4: link
        _step(context, _digits('4'), context.tr('nm_stepLink'), hint: context.tr('nm_stepLinkHint')),
        KeyedSubtree(
          key: _keyLink,
          child: InkWell(
            key: const ValueKey('pick-link'),
            borderRadius: BorderRadius.circular(10),
            onTap: _pickLink,
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: context.tr('deepLinkTarget'),
                errorText: _fieldErr(context, 'link'),
                suffixIcon: const Icon(Icons.arrow_drop_down),
              ),
              child: Row(children: [
                Icon(_draft.eventKey.isNotEmpty ? Icons.event_available_outlined : Icons.web_outlined, size: 18, color: context.pal.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(context.pick(_draft.linkLabelAr, _draft.linkLabelEn), overflow: TextOverflow.ellipsis)),
              ]),
            ),
          ),
        ),
        // Step 5: preview
        _step(context, _digits('5'), context.tr('previewCardTitle')),
        if (showEnglishSection) ...[
          Wrap(spacing: 8, children: [
            _chip(label: 'عربي', selected: !_previewEnglish, onSelected: (_) => setState(() => _previewEnglish = false)),
            _chip(label: 'English', selected: _previewEnglish, onSelected: (_) => setState(() => _previewEnglish = true)),
          ]),
          const SizedBox(height: 8),
        ],
        _preview(context),
        if (_draftBannerError case final bannerErr?) ...[
          const SizedBox(height: 10),
          _banner(
            context,
            key: const ValueKey('draft-error'),
            icon: Icons.error_outline,
            color: context.pal.alert,
            text: context.tr(
              bannerErr,
              _draftBannerErrorDetail != null ? {'e': _draftBannerErrorDetail!} : const {},
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('test-device'),
              icon: const Icon(Icons.phone_android_outlined),
              label: Text(context.tr('testOnDevice')),
              onPressed: _testOnDevice,
            ),
            Wrap(spacing: 8, children: [
              TextButton(
                key: const ValueKey('draft-cancel'),
                onPressed: (_saving || _actionGuard.isBusy) ? null : _closeDraft,
                child: Text(context.tr('cancel')),
              ),
              FilledButton.icon(
                key: const ValueKey('save-push'),
                icon: _saving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.disabledSpinnerFor()),
                      )
                    : const Icon(Icons.check),
                label: Text(context.tr(_editingExisting ? 'nm_saveChanges' : 'nm_schedule')),
                onPressed: (_saving || _actionGuard.isBusy || !isProdAdminEnvironment())
                    ? null
                    : _saveDraft,
              ),
            ]),
          ],
        ),
      ]),
      ),
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final en = _previewEnglish && _showDraftEnglish;
    String pick(TextEditingController enC, TextEditingController arC) => en && enC.text.trim().isNotEmpty ? enC.text.trim() : arC.text.trim();
    final title = pick(_draftTitleEn, _draftTitleAr);
    final body = pick(_draftBodyEn, _draftBodyAr);
    return Directionality(
      textDirection: en ? TextDirection.ltr : TextDirection.rtl,
      child: Container(
        key: const ValueKey('push-preview'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.pal.surface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [BoxShadow(color: context.pal.shadow(0.10), blurRadius: 10, offset: const Offset(0, 3))],
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 18, backgroundColor: context.pal.primary, child: Icon(Icons.church, color: context.pal.onPrimary, size: 20)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(en ? 'Sts Maximus & Domadius Church' : 'كنيسة القديسين مكسيموس ودوماديوس',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.pal.muted)),
                ),
                Text(en ? 'now' : 'الآن', style: TextStyle(fontSize: 12, color: context.pal.muted)),
              ]),
              const SizedBox(height: 3),
              Text(title.isEmpty ? context.tr('nm_previewTitle') : title,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: title.isEmpty ? context.pal.muted : context.pal.ink)),
              Text(body.isEmpty ? context.tr('nm_previewBody') : body,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: context.pal.muted)),
            ]),
          ),
        ]),
      ),
    );
  }

  // ---- 3. types ----

  Widget _typesSection(BuildContext context) {
    return _section(
      context,
      key: const ValueKey('nm-types'),
      icon: Icons.tune,
      title: context.tr('notifyTypesSection'),
      subtitle: context.tr('nm_typesSubtitle'),
      children: [
        if (_offeredTypes.isEmpty)
          _banner(context, icon: Icons.info_outline, color: context.pal.goldText, text: context.tr('nm_noTypesOffered')),
        for (final t in NotifyType.values) _typeTile(context, t),
      ],
    );
  }

  Widget _typeTile(BuildContext context, NotifyType type) {
    final ctrls = _typeCtrls[type]!;
    final def = NotifyTypeSpec.builtInDefaults[type]!;
    final offered = _offeredTypes.contains(type);
    final how = switch (type) {
      NotifyType.announcements || NotifyType.seasons => context.tr('channelBadgeRemote'),
      NotifyType.reminders => context.tr('channelBadgeHybrid'),
      _ => context.tr('channelBadgeLocal'),
    };
    final time = _normNumText(ctrls['time']!.text);
    final summary = [
      if (_timedTypes.contains(type) && isValidHm(time) && time.isNotEmpty) context.tr('nm_atTime', {'t': context.isAr ? formatTimeArabic(time) : formatTimeLatin(time)}),
      if (type == NotifyType.seasons) _daysLabel(int.tryParse(_normNumText(ctrls['daysBefore']!.text)) ?? def.daysBefore),
    ].join(' · ');
    return Padding(
      key: ValueKey('type_${type.name}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Material(
      color: context.pal.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: offered ? context.pal.primary.withValues(alpha: 0.35) : context.pal.hairline),
      ),
      child: Column(children: [
        AdminStateSwitch(
          key: ValueKey('offer-${type.name}'),
          secondary: Icon(_typeIcon(type), color: offered ? context.pal.primary : context.pal.muted),
          title: Text(context.pick(type.labelAr, type.labelEn), style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(
            '${context.pick(type.descriptionAr, type.descriptionEn)}\n$how${summary.isEmpty ? '' : ' · $summary'}',
            style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.4),
          ),
          isThreeLine: true,
          value: offered,
          onLabel: context.tr('switch_enabled'),
          offLabel: context.tr('switch_disabled'),
          onChanged: (on) => setState(() {
            on ? _offeredTypes.add(type) : _offeredTypes.remove(type);
            _markDirty();
          }),
        ),
        if (type == NotifyType.announcements)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
            child: Text(context.tr('nm_announcementsNote'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
          ),
        if (_hasTemplate(type))
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: ValueKey('customize-${type.name}'),
              controller: _typeTileCtl[type],
              maintainState: true,
              tilePadding: const EdgeInsetsDirectional.only(start: 16, end: 12),
              childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
              title: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(context.tr(_timedTypes.contains(type) ? 'nm_customizeTimeText' : 'nm_customizeText'),
                      style: TextStyle(fontSize: 13.5, color: context.pal.primary, fontWeight: FontWeight.w600)),
                  if (_typeHasError(type)) AdminPanelErrorBadge(key: ValueKey('notify-error-badge-${type.name}')),
                ],
              ),
              children: [_typeEditor(context, type)],
            ),
          ),
      ]),
      ),
    );
  }

  String _daysLabel(int d) => d == 0 ? context.tr('nm_daysSame') : context.tr('nm_daysBefore', {'n': context.isAr ? context.dayCount(d) : '$d'});

  Widget _typeEditor(BuildContext context, NotifyType type) {
    final ctrls = _typeCtrls[type]!;
    final def = NotifyTypeSpec.builtInDefaults[type]!;
    final time = _normNumText(ctrls['time']!.text);
    final timeBad = !isValidHm(time);
    final seasonsQuietBad = type == NotifyType.seasons && !timeBad && isWorkerQuietHours(time);
    final days = int.tryParse(_normNumText(ctrls['daysBefore']!.text)) ?? def.daysBefore;
    // Latch once an unknown placeholder or forbidden char is on screen. Clearing
    // the text must not unmount the fields mid-edit; a doc reload clears the set.
    final titleEn = ctrls['titleEn']!.text;
    final bodyEn = ctrls['bodyEn']!.text;
    final hasBadEn = unknownPlaceholders(type.name, titleEn).isNotEmpty ||
        unknownPlaceholders(type.name, bodyEn).isNotEmpty ||
        titleEn.contains('\u001f') ||
        titleEn.contains('\u001e') ||
        bodyEn.contains('\u001f') ||
        bodyEn.contains('\u001e');
    if (hasBadEn) _englishTemplatesRevealed.add(type);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_timedTypes.contains(type)) ...[
        Wrap(
          key: _settingsFieldKey('notify-${type.name}-time'),
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
          OutlinedButton.icon(
            key: ValueKey('time-${type.name}'),
            icon: const Icon(Icons.access_time, size: 18),
            label: Text(time.isEmpty || timeBad
                ? context.tr('nm_pickTime')
                : context.tr('nm_sendTimeBtn', {'t': context.isAr ? formatTimeArabic(time) : formatTimeLatin(time)})),
            onPressed: () async {
              final parts = isValidHm(time) && time.isNotEmpty ? time.split(':') : def.time.split(':');
              final picked = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
              );
              if (!mounted || picked == null) return;
              ctrls['time']!.text = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
              setState(() {});
            },
          ),
          if (type == NotifyType.seasons)
            DropdownButton<int>(
              key: const ValueKey('daysBefore-seasons'),
              value: days.clamp(0, 7),
              items: [for (var d = 0; d <= 7; d++) DropdownMenuItem(value: d, child: Text(_daysLabel(d)))],
              onChanged: (v) {
                if (v == null) return;
                ctrls['daysBefore']!.text = '$v';
                setState(() {});
              },
            ),
        ]),
        if (timeBad && _showErrors) Text(context.tr('nm_errTime'), style: TextStyle(color: context.pal.alert, fontSize: 12.5)),
        if (seasonsQuietBad)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.tr('nm_errSeasonsQuietTime'),
              key: const ValueKey('err-seasons-quiet-time'),
              style: TextStyle(color: context.pal.alert, fontSize: 12.5),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 10),
          child: Text(
            context.tr(type == NotifyType.seasons
                ? 'nm_seasonsTimeHint'
                : (type == NotifyType.feasts ? 'nm_feastTimeHint' : 'nm_userTimeHint')),
            style: TextStyle(fontSize: 12.5, color: context.pal.muted, height: 1.4),
          ),
        ),
      ],
      _templateField(context, type, 'titleAr', ctrls['titleAr']!, context.tr('nm_tplTitleAr'), 120),
      _templateField(context, type, 'bodyAr', ctrls['bodyAr']!, context.tr('nm_tplBodyAr'), 300, multiline: true),
      if (_englishEnabled || _englishTemplatesRevealed.contains(type)) ...[
        _templateField(context, type, 'titleEn', ctrls['titleEn']!, context.tr('nm_tplTitleEn'), 120, ltr: true),
        _templateField(context, type, 'bodyEn', ctrls['bodyEn']!, context.tr('nm_tplBodyEn'), 300, multiline: true, ltr: true),
      ],
      _templateSample(context, type),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton.icon(
          key: ValueKey('reset-${type.name}'),
          icon: const Icon(Icons.restart_alt, size: 18),
          label: Text(context.tr('resetToDefault')),
          onPressed: () async {
            final ok = await _confirm(
              title: context.tr('resetToDefault'),
              body: context.tr('nm_resetBody', {'type': context.pick(type.labelAr, type.labelEn)}),
              action: context.tr('resetToDefault'),
            );
            if (!ok || !mounted) return;
            ctrls['time']!.text = def.time;
            ctrls['daysBefore']!.text = '${def.daysBefore}';
            ctrls['titleAr']!.text = def.titleAr;
            ctrls['titleEn']!.text = def.titleEn;
            ctrls['bodyAr']!.text = def.bodyAr;
            ctrls['bodyEn']!.text = def.bodyEn;
            setState(() {});
          },
        ),
      ),
    ]);
  }

  Widget _templateField(
      BuildContext context, NotifyType type, String fieldKey, TextEditingController c, String label, int max,
      {bool multiline = false, bool ltr = false}) {
    final placeholders = NotifyTypeSpec.builtInDefaults[type]!.allowedPlaceholders;
    final unknown = unknownPlaceholders(type.name, c.text);
    final hasBadChar = c.text.contains('\u001f') || c.text.contains('\u001e');
    final errorId = 'notify-${type.name}-$fieldKey';
    final errorText = hasBadChar
        ? context.tr('err_bad_char')
        : (unknown.isEmpty ? null : context.tr('nm_errUnknownPh', {'ph': unknown.join('، ')}));
    return KeyedSubtree(
      key: _settingsFieldKey(errorId),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: c,
            focusNode: _settingsFocusNode(errorId),
            maxLength: max,
            minLines: multiline ? 2 : 1,
            maxLines: multiline ? 4 : 1,
            textDirection: ltr ? TextDirection.ltr : null,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: label,
              helperText: context.tr('nm_tplEmptyHint'),
              errorText: errorText,
              errorMaxLines: 3,
            ),
          ),
          if (placeholders.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(context.tr('nm_insert'), style: TextStyle(fontSize: 12, color: context.pal.muted)),
              for (final ph in placeholders)
                ActionChip(
                  key: ValueKey('ph-${type.name}-$ph'),
                  avatar: Icon(Icons.add, size: 14, color: context.pal.primary),
                  label: Text(context.pick(placeholderLabel(ph).$1, placeholderLabel(ph).$2), style: const TextStyle(fontSize: 12)),
                  tooltip: ph,
                  onPressed: () {
                    final text = c.text;
                    final sel = c.selection;
                    if (sel.isValid && sel.start >= 0) {
                      c.value = TextEditingValue(
                        text: text.replaceRange(sel.start, sel.end, ph),
                        selection: TextSelection.collapsed(offset: sel.start + ph.length),
                      );
                    } else {
                      c.text = '$text$ph';
                    }
                    setState(() {});
                  },
                ),
            ]),
        ]),
      ),
    );
  }

  Widget _templateSample(BuildContext context, NotifyType type) {
    final c = _typeCtrls[type]!;
    final ar = context.isAr;
    final vars = ar ? placeholderSamplesAr : placeholderSamplesEn;
    final title = renderTemplate(c[ar ? 'titleAr' : 'titleEn']!.text, vars);
    final body = renderTemplate(c[ar ? 'bodyAr' : 'bodyEn']!.text, vars);
    return Container(
      key: ValueKey('sample-${type.name}'),
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: context.pal.surfaceAlt.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr('nm_sampleLabel'), style: TextStyle(fontSize: 12, color: context.pal.muted)),
        const SizedBox(height: 2),
        Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(body, style: TextStyle(color: context.pal.muted, fontSize: 13)),
      ]),
    );
  }

  // ---- 4. «ذكّرني» ----

  Widget _remindSection(BuildContext context) {
    final remindersOn = _offeredTypes.contains(NotifyType.reminders);
    final sources = [
      ('lit', Icons.church_outlined, 'srcLiturgies', 'nm_srcLiturgiesHint'),
      ('mtg', Icons.groups_outlined, 'srcMeetings', 'nm_srcMeetingsHint'),
      ('day', Icons.today_outlined, 'srcDayEvents', 'nm_srcDayHint'),
    ];
    final leads = _reminderLeads.toList()..sort();
    return _section(
      context,
      key: const ValueKey('nm-remind'),
      icon: Icons.alarm_outlined,
      title: context.tr('notifyRemindersCard'),
      subtitle: context.tr('nm_remindSubtitle'),
      children: [
        if (!remindersOn) ...[
          _banner(context, icon: Icons.info_outline, color: context.pal.goldText, text: context.tr('nm_remindersOff')),
          const SizedBox(height: 8),
        ],
        _banner(context, icon: Icons.info_outline, color: context.pal.muted, text: context.tr('nm_webPlannerDelayNotice')),
        const SizedBox(height: 12),
        Text(context.tr('reminderSourcesLabel'), style: const TextStyle(fontWeight: FontWeight.w600)),
        for (final s in sources)
          AdminStateSwitch(
            key: ValueKey('src-${s.$1}'),
            contentPadding: EdgeInsets.zero,
            secondary: Icon(s.$2, color: context.pal.primary),
            title: Text(context.tr(s.$3)),
            subtitle: Text(context.tr(s.$4), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
            value: _reminderSources.contains(s.$1),
            onLabel: context.tr('switch_enabled'),
            offLabel: context.tr('switch_disabled'),
            onChanged: (on) => setState(() {
              on ? _reminderSources.add(s.$1) : _reminderSources.remove(s.$1);
              _markDirty();
            }),
          ),
        const Divider(height: 24),
        Text(context.tr('nm_leadsLabel'), style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(context.tr('nm_leadsHint'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in allowedReminderLeads)
            _chip(
              key: ValueKey('lead-$m'),
              filter: true,
              label: leadLabel(m, context.isAr ? 'ar' : 'en'),
              selected: _reminderLeads.contains(m),
              onSelected: (on) {
                // Inline note, not a snack bar: a snack bar would cover the
                // save bar at the bottom of the screen.
                if (on && _reminderLeads.length >= 4) {
                  setState(() => _leadsNote = 'nm_leadsMax');
                  return;
                }
                if (!on && _reminderLeads.length <= 1) {
                  setState(() => _leadsNote = 'nm_leadsMin');
                  return;
                }
                setState(() {
                  _leadsNote = null;
                  on ? _reminderLeads.add(m) : _reminderLeads.remove(m);
                  if (!_reminderLeads.contains(_reminderDefaultLead)) _reminderDefaultLead = (_reminderLeads.toList()..sort()).first;
                  _markDirty();
                });
              },
            ),
        ]),
        if (_leadsNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(context.tr(_leadsNote!), key: const ValueKey('leads-note'), style: TextStyle(color: context.pal.alert, fontSize: 12.5)),
          ),
        const SizedBox(height: 14),
        DropdownButtonFormField<int>(
          key: ValueKey('default-lead-${leads.join(',')}'),
          initialValue: leads.contains(_reminderDefaultLead) ? _reminderDefaultLead : leads.first,
          isExpanded: true,
          decoration: InputDecoration(labelText: context.tr('nm_defaultLead'), helperText: context.tr('nm_defaultLeadHint'), helperMaxLines: 2),
          items: [for (final m in leads) DropdownMenuItem(value: m, child: Text(leadLabel(m, context.isAr ? 'ar' : 'en')))],
          onChanged: (v) {
            if (v == null || v == _reminderDefaultLead) return;
            setState(() => _reminderDefaultLead = v);
            _markDirty();
          },
        ),
      ],
    );
  }

  // ---- 5. sent log ----

  Widget _sentLogSection(BuildContext context) {
    final log = _schedule.sentLog.take(30).toList();
    return _section(
      context,
      key: const ValueKey('nm-log'),
      icon: Icons.history,
      title: context.tr('sentLogSection'),
      subtitle: context.tr('nm_logSubtitle'),
      trailing: widget.role == 'owner' && log.isNotEmpty
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('clear-log'),
                icon: Icon(Icons.delete_sweep_outlined, size: 18, color: context.pal.alert),
                label: Text(context.tr('clearSentLog'), style: TextStyle(color: context.pal.alert)),
                onPressed: (_saving || _actionGuard.isBusy || !isProdAdminEnvironment())
                    ? null
                    : _clearSentLog,
              ),
            )
          : null,
      children: [
        if (log.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(context.tr('emptySentLog'), textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
          ),
        for (final e in log) _logRow(context, e),
      ],
    );
  }

  Widget _logRow(BuildContext context, SentEntry e) {
    final state = e.result.isNotEmpty ? e.result : (e.webState == 'error' || e.appState == 'error' ? 'error' : 'ok');
    final (label, color, icon) = _phaseLook(switch (state) { 'ok' || 'partial' || 'unconfirmed' || 'expired' => state, _ => 'error' });
    final season = e.id.startsWith('season:');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(season ? Icons.event_outlined : Icons.campaign_outlined, size: 20, color: context.pal.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.titleAr.isEmpty ? '—' : e.titleAr, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
            Text(
              '${_whenText(e.sentAt)} · ${context.tr(season ? 'nm_logSeason' : 'nm_logAnnouncement')}',
              style: TextStyle(fontSize: 12, color: context.pal.muted),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        _PhasePill(label: label, color: color, icon: icon, iconSize: 13, fontSize: 12, gap: 3),
      ]),
    );
  }

  // ---- 6. advanced ----

  Widget _advancedSection(BuildContext context) {
    final bad = !isValidVapidKey(_vapidCtrl.text.trim());
    return Card(
      key: const ValueKey('nm-advanced'),
      margin: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          controller: _advancedCtl,
          maintainState: true,
          initiallyExpanded: bad && _showErrors,
          leading: Icon(Icons.settings_outlined, color: context.pal.muted),
          title: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(context.tr('nm_advanced'), style: const TextStyle(fontWeight: FontWeight.bold)),
              if (bad) const AdminPanelErrorBadge(key: ValueKey('notify-error-badge-advanced')),
            ],
          ),
          subtitle: Text(context.tr('nm_advancedHint'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            KeyedSubtree(
              key: _settingsFieldKey('vapid'),
              child: TextField(
                key: const ValueKey('vapid'),
                controller: _vapidCtrl,
                focusNode: _settingsFocusNode('vapid'),
                textDirection: TextDirection.ltr,
                onChanged: (_) {
                  setState(() {});
                  _markDirty();
                },
                decoration: InputDecoration(
                  labelText: context.tr('nm_vapidLabel'),
                  helperText: context.tr('nm_vapidHint'),
                  helperMaxLines: 4,
                  errorText: bad ? context.tr('nm_errVapid') : null,
                  errorMaxLines: 3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Non-text snapshot of the scheduled-announcement editor draft + baseline.
class _Draft {
  final String id;
  final bool soon;
  final DateTime day;
  final int minutes;
  final String targets;
  final String link;
  final String linkLabelAr;
  final String linkLabelEn;
  final String eventKey;

  const _Draft({
    this.id = '',
    this.soon = false,
    required this.day,
    this.minutes = 19 * 60,
    this.targets = 'all',
    this.link = '/',
    this.linkLabelAr = 'الرئيسية',
    this.linkLabelEn = 'Home',
    this.eventKey = '',
  });

  factory _Draft.initial() => _Draft(day: DateTime(2026));

  _Draft copyWith({
    String? id,
    bool? soon,
    DateTime? day,
    int? minutes,
    String? targets,
    String? link,
    String? linkLabelAr,
    String? linkLabelEn,
    String? eventKey,
  }) =>
      _Draft(
        id: id ?? this.id,
        soon: soon ?? this.soon,
        day: day ?? this.day,
        minutes: minutes ?? this.minutes,
        targets: targets ?? this.targets,
        link: link ?? this.link,
        linkLabelAr: linkLabelAr ?? this.linkLabelAr,
        linkLabelEn: linkLabelEn ?? this.linkLabelEn,
        eventKey: eventKey ?? this.eventKey,
      );

  // Display labels derive from link/eventKey and are omitted from dirty equality.
  @override
  bool operator ==(Object other) =>
      other is _Draft &&
      id == other.id &&
      soon == other.soon &&
      day == other.day &&
      minutes == other.minutes &&
      targets == other.targets &&
      link == other.link &&
      eventKey == other.eventKey;

  @override
  int get hashCode => Object.hash(id, soon, day, minutes, targets, link, eventKey);
}

class _UserFacing implements Exception {
  final String key;
  _UserFacing(this.key);
}

/// «اختر ما يفتح عند الضغط»: site pages, then events grouped by kind, then a
/// custom in-app path.
class _LinkPickerDialog extends StatefulWidget {
  final Future<List<_LinkChoice>> Function() load;
  const _LinkPickerDialog({required this.load});

  @override
  State<_LinkPickerDialog> createState() => _LinkPickerDialogState();
}

class _LinkPickerDialogState extends State<_LinkPickerDialog> {
  late final Future<List<_LinkChoice>> _future = widget.load();
  final _custom = TextEditingController();
  String? _customErr;

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  static const _groups = [
    ('pages', Icons.web_outlined, 'nm_grpPages'),
    ('liturgies', Icons.church_outlined, 'nm_grpLiturgies'),
    ('meetings', Icons.groups_outlined, 'nm_grpMeetings'),
    ('dayEvents', Icons.today_outlined, 'nm_grpDayEvents'),
    ('seasons', Icons.event_outlined, 'nm_grpSeasons'),
  ];

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(context.tr('nm_pickLinkTitle')),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: AdminResponsiveDialog(
        maxWidth: 480,
        child: FutureBuilder<List<_LinkChoice>>(
          future: _future,
          builder: (context, snap) {
            if (!snap.hasData) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
            final all = snap.data!;
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final g in _groups)
                if (all.any((c) => c.group == g.$1)) ...[
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 4),
                    child: Text(context.tr(g.$3), style: TextStyle(fontWeight: FontWeight.bold, color: context.pal.primary)),
                  ),
                  for (final c in all.where((c) => c.group == g.$1))
                    ListTile(
                      key: ValueKey('link-${c.group}-${c.path}-${c.eventKey}'),
                      dense: true,
                      leading: Icon(g.$2, size: 20),
                      title: Text(context.pick(c.labelAr, c.labelEn)),
                      subtitle: c.group == 'pages' ? null : Text(context.tr(c.eventKey.isEmpty ? 'nm_opensPageOnly' : 'nm_opensEvent')),
                      onTap: () => Navigator.pop(context, c),
                    ),
                ],
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  key: const ValueKey('custom-link'),
                  controller: _custom,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: context.tr('nm_customLink'),
                    hintText: '/page/donations',
                    errorText: _customErr,
                    suffixIcon: IconButton(
                      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                      icon: const Icon(Icons.check),
                      onPressed: () {
                        final v = _custom.text.trim();
                        if (!validNotificationLink(v) || safeNotificationLink(v) != v) {
                          setState(() => _customErr = context.tr('err_bad_link'));
                          return;
                        }
                        Navigator.pop(context, _LinkChoice(v, v, v, 'custom'));
                      },
                    ),
                  ),
                ),
              ),
            ]);
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel')))],
    );
  }
}

class _PhasePill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;
  final double iconSize;
  final double fontSize;
  final double gap;
  const _PhasePill({
    required this.label,
    required this.color,
    required this.icon,
    this.iconSize = 14,
    this.fontSize = 12,
    this.gap = 4,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final fg = pal.pillForeground(color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: pal.pillDecoration(color, radius: 20),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: iconSize, color: fg),
        SizedBox(width: gap),
        Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: fontSize)),
      ]),
    );
  }
}
