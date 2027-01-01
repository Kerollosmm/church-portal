import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/launch.dart';
import '../../core/l10n.dart';
import '../../core/push_env.dart';
import '../../core/theme.dart';
import '../../core/web_push_bridge.dart';
import '../../data/error_reporting.dart';
import '../../data/reminder_store.dart';
import '../../data/web_push_repository.dart' deferred as web_push;
import '../../domain/bidi.dart';
import '../../domain/cairo_time.dart';
import '../../domain/calendar_ics.dart';
import '../../domain/features.dart' show Sections;
import '../../domain/push.dart';
import '../../domain/reminder_reconciliation.dart';
import '../../domain/reminders.dart';
import '../../domain/time_format.dart';
import '../../state/notify_providers.dart';
import '../../state/providers.dart';
import 'deferred_action.dart';
import 'ics_download.dart';
import 'poster_system.dart';

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> reminderSheetStrings = {
  'remindSheetTitle': ['تذكير بموعد', 'Event reminder'],
  'remindLeadPrompt': ['متى تحب أن نذكّرك؟', 'When would you like to be reminded?'],
  'remindLeadPast': ['(فات موعد التنبيه)', '(Reminder time has passed)'],
  'remindLeadWebTooSoon': [
    '(يحتاج \u206640\u2069 دقيقة على الأقل — استخدم التقويم بالأسفل)',
    '(Needs at least 40 min — use calendar below)',
  ],
  'remindOccurrenceSingle': ['هذه المرة فقط', 'This time only'],
  'remindOccurrenceEvery': ['كل مرة (تكرار)', 'Every time (recurring)'],
  'remindWebDelayNotice': [
    'يصل هذا التذكير عبر الإنترنت من الكنيسة، وقد يتأخر حتى 30 دقيقة تقريبًا عن الموعد المختار. للتنبيه في الموعد بالضبط: «أضف إلى التقويم».',
    'This reminder arrives online from the church and may be delayed up to ~30 minutes. For exact-time alerts: "Add to calendar".'
  ],
  'remindLeadZeroNotice': [
    'قد يصل بعد بدء الخدمة بدقائق.',
    'May arrive a few minutes after the service starts.'
  ],
  'remindGoogleCalendar': ['تقويم Google', 'Google Calendar'],
  'remindDownloadIcs': ['تحميل ملف تقويم (.ics)', 'Download calendar file (.ics)'],
  'remindSaveButton': ['حفظ التذكير', 'Save reminder'],
  'remindCancelButton': ['إلغاء التذكير', 'Cancel reminder'],
  'myRemindersTitle': ['تذكيراتي', 'My reminders'],
  'myRemindersEmpty': ['لا توجد تذكيرات مجدولة حاليًا.', 'No scheduled reminders currently.'],
  'myRemindersMaxReached': ['وصلت للحد الأقصى للتذكيرات (30 تذكيرًا). ألغِ بعض التذكيرات لإضافة غيرها.', 'Maximum limit of 30 reminders reached. Remove some reminders to add more.'],
  'myRemindersClearExpired': ['مسح التذكيرات المنتهية', 'Clear expired reminders'],
  'remindStorageError': ['تعذّر حفظ التذكير على هذا الجهاز — قد يكون التخزين ممتلئًا أو مقفولًا في وضع التصفح الخاص.', 'Could not save the reminder on this device — storage may be full or blocked in private browsing.'],
  'remindSyncFailed': [
    'تم حفظ التذكير على هذا الجهاز، لكن تعذّر مزامنة إشعارات المتصفح الآن؛ سنعيد المحاولة تلقائيًا.',
    'Reminder saved on this device, but browser notification sync failed; it will retry automatically.',
  ],
  'remindEnableFailed': [
    'تم حفظ التذكير على هذا الجهاز، لكن تعذّر تفعيل إشعارات المتصفح الآن؛ جرّب التفعيل من إعدادات الإشعارات.',
    'Reminder saved on this device, but browser notifications could not be enabled right now; try again from Notification settings.',
  ],
  'remindNoLeadLeft': ['فاتت كل مواعيد التنبيه لهذه المرة.', 'All reminder times for this occurrence have passed.'],
  'remindNoLeadWebWindow': [
    'تحتاج إشعارات المتصفح إلى \u206640\u2069 دقيقة على الأقل قبل موعد التنبيه — استخدم أزرار التقويم أعلاه للتنبيه في الموعد بالضبط.',
    'Browser notifications need at least 40 minutes of advance notice — use the calendar buttons above for an exact-time alert.',
  ],
  'remindPausedNoticeDefault': [
    'الإشعارات غير مفعّلة على هذا الجهاز — لن يصلك التنبيه حتى تسمح بها.',
    'Notifications are off on this device — alerts will not fire until enabled.',
  ],
  'remindPausedNoticeTypeOff': [
    'تم إيقاف نوع «تذكيراتي» في إعدادات الإشعارات — فعّله ليصلك التنبيه.',
    '"My reminders" alerts are turned off — enable them to receive alerts.',
  ],
  'remindPausedNoticeBlocked': [
    'الإشعارات محظورة في المتصفح أو الجهاز — افتح صفحة الإشعارات لمعرفة طريقة التفعيل.',
    'Notifications are blocked — open Notification settings for instructions to enable them.',
  ],
  'remindEnableAndSaveBtn': ['تفعيل الإشعارات وحفظ التذكير', 'Enable notifications & save'],
  'remindSaveWithoutAlertsBtn': ['حفظ بدون تنبيهات الآن', 'Save without alerts for now'],
  'remindOpenNotificationsBtn': ['إعدادات الإشعارات', 'Notification settings'],
  'remindDeletedMsg': ['تم حذف التذكير', 'Reminder removed'],
  'remindUndoAction': ['تراجع', 'Undo'],
  'remindStatusMoved': ['تغيّر الموعد', 'Time changed'],
  'remindStatusChanged': ['استُبدل أو أُلغي', 'Superseded / changed'],
  'remindStatusPaused': ['متوقف مؤقتًا', 'Paused'],
  'remindStatusExpired': ['منتهٍ', 'Expired'],
};

/// Preloads the deferred web-push library outside `FakeAsync` test zones.
@visibleForTesting
Future<void> preloadReminderSheetWebPushForTest() => web_push.loadLibrary();

/// Displays the bottom sheet allowing the visitor to configure and save a reminder.
Future<void> showReminderSheet(
  BuildContext context, {
  required String eventKey,
  String? occurrence,
  required Map<String, String> title,
  required DateTime startsAt,
  DateTime? endsAt,
  bool recurring = false,
  DateTime? recurUntil,
  String location = '',
  String description = '',
  Reminder? existing,
  bool? isWeb,
}) {
  registerStrings(reminderSheetStrings);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ReminderConfigSheet(
      eventKey: eventKey,
      occurrence: occurrence,
      title: title,
      startsAt: startsAt,
      endsAt: endsAt,
      recurring: recurring,
      recurUntil: recurUntil,
      location: location,
      description: description,
      existing: existing,
      isWeb: isWeb,
    ),
  );
}

/// Exports a single or weekly-recurring calendar event: on web, downloads an
/// RFC 5545 `.ics` file via [buildReminderIcs] + [downloadIcsFile]; off web
/// (native Android/iOS), opens Google Calendar via [singleCalendarUrl].
Future<void> exportCalendarEvent({
  required String uid,
  required String title,
  required DateTime startsAt,
  DateTime? endsAt,
  int leadMinutes = 15,
  bool recurringWeekly = false,
  DateTime? recurUntil,
  String description = '',
  String location = '',
  required String filename,
  bool? isWeb,
}) async {
  if (isWeb ?? kIsWeb) {
    final ics = buildReminderIcs(
      uid: uid,
      title: title,
      startsAt: startsAt,
      endsAt: endsAt,
      leadMinutes: leadMinutes,
      recurringWeekly: recurringWeekly,
      recurUntil: recurUntil,
      description: description,
      location: location,
    );
    downloadIcsFile(ics, filename: filename);
    return;
  }
  await openUrl(
    singleCalendarUrl(
      title: title,
      startsAt: startsAt,
      endsAt: endsAt,
      details: description,
      location: location,
      recurringWeekly: recurringWeekly,
      recurUntil: recurUntil,
    ),
  );
}

/// Its own [ConsumerStatefulWidget] so the clock and the admin settings
/// rebuild it while it is open (a lead whose time passes gets disabled).
class _ReminderConfigSheet extends ConsumerStatefulWidget {
  final String eventKey;
  final String? occurrence;
  final Map<String, String> title;
  final DateTime startsAt;
  final DateTime? endsAt;
  final bool recurring;
  final DateTime? recurUntil;
  final String location;
  final String description;
  final Reminder? existing;
  final bool? isWeb;

  const _ReminderConfigSheet({
    required this.eventKey,
    this.occurrence,
    required this.title,
    required this.startsAt,
    this.endsAt,
    this.recurring = false,
    this.recurUntil,
    this.location = '',
    this.description = '',
    this.existing,
    this.isWeb,
  });

  @override
  ConsumerState<_ReminderConfigSheet> createState() => _ReminderConfigSheetState();
}

/// The lead to pre-select in the reminder sheet: [preferred] (the existing
/// reminder's lead, else the admin default) while its fire time is still
/// ahead of [now], else the longest lead that is still ahead (the earliest
/// still-valid reminder), else `null` when every lead has passed (save is
/// disabled then).
@visibleForTesting
int? initialReminderLead({
  required int preferred,
  required List<int> leads,
  required DateTime startsAt,
  required DateTime now,
  bool recurring = false,
  bool? isWeb,
}) {
  final web = isWeb ?? kIsWeb;
  bool ok(int lead) {
    if (recurring) return true;
    if (startsAt.subtract(Duration(minutes: lead)).isBefore(now)) return false;
    if (web && isWebLeadTooSoon(startsAt: startsAt, lead: lead, now: now)) {
      return false;
    }
    return true;
  }
  if (leads.contains(preferred) && ok(preferred)) return preferred;
  final valid = leads.where(ok).toList()..sort();
  return valid.isEmpty ? null : valid.last;
}

class _ReminderConfigSheetState extends ConsumerState<_ReminderConfigSheet> with WidgetsBindingObserver {
  int? _selectedLead;
  late bool _every;
  bool _storageError = false;
  bool _enabling = false;
  final _deferredHandle = DeferredActionHandle();
  ProviderContainer? _container;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deferredHandle.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !(widget.isWeb ?? kIsWeb)) {
      ref.read(pushEnvProvider).refreshPermission().then((_) {
        if (mounted) ref.invalidate(pushPermissionProvider);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final pushSettings = ref.read(pushSettingsProvider);
    final now = ref.read(nowProvider).value ?? DateTime.now();
    _every = widget.existing?.every ?? false;
    _selectedLead = initialReminderLead(
      preferred: widget.existing?.lead ?? pushSettings.defaultLead,
      leads: pushSettings.reminderLeads,
      startsAt: widget.startsAt,
      now: now,
      recurring: _every,
      isWeb: widget.isWeb,
    );
  }

  _LeadAvailability _leadAvailability(int lead, DateTime now) {
    if (_every) return _LeadAvailability.available;
    if (widget.startsAt.subtract(Duration(minutes: lead)).isBefore(now)) {
      return _LeadAvailability.past;
    }
    final web = widget.isWeb ?? kIsWeb;
    if (web && isWebLeadTooSoon(startsAt: widget.startsAt, lead: lead, now: now)) {
      return _LeadAvailability.webTooSoon;
    }
    return _LeadAvailability.available;
  }

  int _leadAvailabilityMask(List<int> leads, DateTime now) {
    var mask = 0;
    for (var i = 0; i < leads.length; i++) {
      mask |= _leadAvailability(leads[i], now).index << (i * 2);
    }
    return mask;
  }

  _LeadAvailability _availabilityAt(int mask, int index) =>
      _LeadAvailability.values[(mask >> (index * 2)) & 0x3];

  bool _maskContains(int mask, int count, _LeadAvailability target) {
    for (var i = 0; i < count; i++) {
      if (_availabilityAt(mask, i) == target) return true;
    }
    return false;
  }

  String? _sheetErrorKey({
    required bool hasAvailableLead,
    required bool hasWebTooSoonLead,
  }) {
    if (_storageError) return 'remindStorageError';
    if (hasAvailableLead) return null;
    return hasWebTooSoonLead ? 'remindNoLeadWebWindow' : 'remindNoLeadLeft';
  }

  void _setEvery(bool value) {
    final pushSettings = ref.read(pushSettingsProvider);
    final now = ref.read(nowProvider).value ?? DateTime.now();
    setState(() {
      _every = value;
      _selectedLead = initialReminderLead(
        preferred: _selectedLead ?? widget.existing?.lead ?? pushSettings.defaultLead,
        leads: pushSettings.reminderLeads,
        startsAt: widget.startsAt,
        now: now,
        recurring: value,
        isWeb: widget.isWeb,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final web = widget.isWeb ?? kIsWeb;
    final pal = context.pal;
    final pushSettings = ref.watch(pushSettingsProvider);
    final pushEnv = ref.watch(pushEnvProvider);
    final perm = ref.watch(pushPermissionProvider);
    final prefs = ref.watch(pushPrefsProvider);
    final isBlocked = !pushEnv.isSupported || perm == 'denied';
    final deliveryActive = pushEnv.isSupported && perm == 'granted' && prefs.types.contains(NotifyType.reminders);
    final canWebEnable = !web || pushSettings.canRequestPermission || perm == 'granted';
    final canRequestOrEnable = !isBlocked && !deliveryActive && canWebEnable;
    final leads = pushSettings.reminderLeads;
    final availMask = ref.watch(nowProvider.select((n) => _leadAvailabilityMask(leads, n.value ?? DateTime.now())));
    // Saveable only with an offered lead whose fire time is still ahead.
    final lead = _selectedLead;
    final selectedIdx = lead == null ? -1 : leads.indexOf(lead);
    final canSave = selectedIdx >= 0 && _availabilityAt(availMask, selectedIdx) == _LeadAvailability.available;
    final hasAvailableLead = _maskContains(availMask, leads.length, _LeadAvailability.available);
    final hasWebTooSoonLead = _maskContains(availMask, leads.length, _LeadAvailability.webTooSoon);
    final errorKey = _sheetErrorKey(
      hasAvailableLead: hasAvailableLead,
      hasWebTooSoonLead: hasWebTooSoonLead,
    );

    final titleText = context.pick(widget.title['ar'] ?? '', widget.title['en'] ?? '');
    final cairoStartsAt = CairoTime.fromInstant(widget.startsAt);
    final dateStr = firstStrongIsolate(formatDate(cairoStartsAt, arabic: context.isAr));
    final hm = '${cairoStartsAt.hour.toString().padLeft(2, '0')}:${cairoStartsAt.minute.toString().padLeft(2, '0')}';
    final timeStr = formatWesternBidi(context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm));

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.90;

    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 560, maxHeight: maxSheetHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + bottomInset),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: pal.hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Header
                  Text(
                    context.tr('remindSheetTitle'),
                    style: AppFonts.heading(size: 19, color: pal.primaryDeep),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    titleText,
                    style: TextStyle(
                      fontFamily: AppFonts.body,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: pal.ink,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$dateStr • $timeStr',
                    style: TextStyle(fontSize: 13, color: pal.muted),
                    textAlign: TextAlign.center,
                  ),

                  const SizedBox(height: 16),

                  Text(
                    context.tr('remindLeadPrompt'),
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: pal.ink),
                  ),
                  const SizedBox(height: 8),

                  // Leads list
                  _buildLeadsList(context, pal, leads: leads, availMask: availMask),

                  // Recurring choice
                  if (widget.recurring) ...[
                    const SizedBox(height: 10),
                    _buildRecurringChoice(context),
                  ],

                  const SizedBox(height: 14),

                  // Calendar export (cross-platform Google Calendar; Web also
                  // shows delay notice and .ics download).
                  _buildCalendarExportSection(context, pal, web: web, titleText: titleText),

                  if (errorKey != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      context.tr(errorKey),
                      key: const Key('remindSheetError'),
                      style: TextStyle(fontSize: 13, color: pal.alert, height: 1.5),
                    ),
                  ],

                  const SizedBox(height: 18),

                  if (!deliveryActive)
                    _buildPausedNotice(
                      context,
                      pal,
                      isBlocked: isBlocked,
                      permGranted: perm == 'granted',
                    ),

                  // Buttons
                  _buildActionButtons(
                    context,
                    pal,
                    canSave: canSave,
                    canRequestOrEnable: canRequestOrEnable,
                    deliveryActive: deliveryActive,
                    web: web,
                    pushEnv: pushEnv,
                    pushSettings: pushSettings,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecurringChoice(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        if (constraints.maxWidth < 280 || textScale >= 1.4) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildOccurrenceChip(context, every: false, labelKey: 'remindOccurrenceSingle'),
              const SizedBox(height: 6),
              _buildOccurrenceChip(context, every: true, labelKey: 'remindOccurrenceEvery'),
            ],
          );
        }
        return SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(context.tr('remindOccurrenceSingle'))),
            ButtonSegment(value: true, label: Text(context.tr('remindOccurrenceEvery'))),
          ],
          selected: {_every},
          onSelectionChanged: _enabling ? null : (val) => _setEvery(val.first),
        );
      },
    );
  }

  void _onOccurrenceSelected(bool selected, bool every) {
    if (selected) _setEvery(every);
  }

  Widget _buildOccurrenceChip(
    BuildContext context, {
    required bool every,
    required String labelKey,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final selected = _every == every;
    final unselectedBg = pal.dark ? pal.surface : pal.background;
    final selectedBg = pal.dark
        ? (pal.barEdge ?? pal.bar)
        : Color.alphaBlend(poster.gold.withValues(alpha: 0.34), poster.parchmentSurface);
    final unselectedFg = pal.dark ? pal.ink : poster.parchmentInk;
    final selectedFg = pal.dark ? pal.onBar : poster.parchmentInk;
    final borderColor = selected
        ? (pal.dark ? pal.selectedChipBorder : poster.goldBorder)
        : (pal.dark ? pal.controlBorder : poster.goldBorder.withValues(alpha: 0.72));
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: ChoiceChip(
        label: Center(child: Text(context.tr(labelKey), textAlign: TextAlign.center)),
        selected: selected,
        onSelected: _enabling ? null : (sel) => _onOccurrenceSelected(sel, every),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        backgroundColor: unselectedBg,
        selectedColor: selectedBg,
        checkmarkColor: pal.dark ? pal.onBar : readableOn(pal.primary, [selectedBg]),
        labelStyle: TextStyle(
          fontFamily: AppFonts.body,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
          fontSize: 14,
          color: selected ? selectedFg : unselectedFg,
        ),
        side: BorderSide(color: borderColor, width: selected ? 1.8 : 1.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _buildLeadsList(
    BuildContext context,
    OccasionColors pal, {
    required List<int> leads,
    required int availMask,
  }) {
    return RadioGroup<int>(
      groupValue: _selectedLead,
      onChanged: (v) {
        if (!_enabling) setState(() => _selectedLead = v);
      },
      child: Column(
        children: [
          for (final (i, lead) in leads.indexed)
            Builder(builder: (context) {
              final availability = _availabilityAt(availMask, i);
              final unavailable = availability != _LeadAvailability.available;
              return RadioListTile<int>(
                value: lead,
                enabled: !_enabling && !unavailable,
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        leadLabel(lead, context.isAr ? 'ar' : 'en'),
                        style: TextStyle(color: unavailable ? pal.muted : pal.ink),
                      ),
                    ),
                    if (availability == _LeadAvailability.past) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          context.tr('remindLeadPast'),
                          style: TextStyle(fontSize: 12, color: pal.muted),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: availability == _LeadAvailability.webTooSoon
                    ? Text(
                        context.tr('remindLeadWebTooSoon'),
                        style: TextStyle(fontSize: 12, color: pal.muted, height: 1.4),
                      )
                    : null,
                activeColor: pal.primary,
              );
            }),
        ],
      ),
    );
  }

  Widget _buildCalendarExportSection(
    BuildContext context,
    OccasionColors pal, {
    required bool web,
    required String titleText,
  }) {
    final poster = pal.poster;
    return PosterSurfaceCard(
      key: const Key('remindCalendarExportCard'),
      elevated: false,
      radius: kBannerRadius,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (web && kPushDeliveryShipped) ...[
            Text(
              context.tr('remindWebDelayNotice'),
              style: TextStyle(fontSize: 14, color: poster.parchmentMuted, height: 1.5),
            ),
            if (_selectedLead == 0) ...[
              const SizedBox(height: 6),
              Text(
                context.tr('remindLeadZeroNotice'),
                style: TextStyle(
                  fontSize: 14,
                  color: readableOn(pal.alert, [poster.parchmentSurface]),
                  fontWeight: FontWeight.w600,
                  height: 1.5,
                ),
              ),
            ],
            const SizedBox(height: 10),
          ],
          _buildCalendarButtons(context, pal, web: web, titleText: titleText),
        ],
      ),
    );
  }

  Widget _buildCalendarButtons(
    BuildContext context,
    OccasionColors pal, {
    required bool web,
    required String titleText,
  }) {
    final poster = pal.poster;
    final btnBg = pal.dark ? pal.surfaceAlt : pal.background;
    final btnFg = pal.dark ? pal.ink : poster.parchmentInk;
    final btnBorder = pal.dark ? pal.controlBorder : poster.goldBorder.withValues(alpha: 0.72);
    final iconColor = readableOn(pal.goldText, [btnBg]);
    final buttonStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: btnBg,
      foregroundColor: btnFg,
      side: BorderSide(color: btnBorder, width: 1.2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    );
    const labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          style: buttonStyle,
          icon: Icon(Icons.event, size: 18, color: iconColor),
          label: Text(context.tr('remindGoogleCalendar'), style: labelStyle),
          onPressed: () {
            final gUrl = singleCalendarUrl(
              startsAt: widget.startsAt,
              endsAt: widget.endsAt,
              title: titleText,
              details: widget.description,
              location: widget.location,
              recurringWeekly: _every,
              recurUntil: widget.recurUntil,
            );
            openUrl(gUrl);
          },
        ),
        if (web)
          OutlinedButton.icon(
            style: buttonStyle,
            icon: Icon(Icons.file_download_outlined, size: 18, color: iconColor),
            label: Text(context.tr('remindDownloadIcs'), style: labelStyle),
            onPressed: () {
              final ics = buildReminderIcs(
                title: titleText,
                startsAt: widget.startsAt,
                endsAt: widget.endsAt,
                leadMinutes: _selectedLead ?? 15,
                recurringWeekly: _every,
                recurUntil: widget.recurUntil,
                description: widget.description,
                location: widget.location,
              );
              final safeKey = widget.eventKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
              downloadIcsFile(
                ics,
                filename: '${safeKey.isEmpty ? 'reminder' : safeKey}.ics',
              );
            },
          ),
      ],
    );
  }

  Widget _buildPausedNotice(
    BuildContext context,
    OccasionColors pal, {
    required bool isBlocked,
    required bool permGranted,
  }) {
    final poster = pal.poster;
    final msgKey = isBlocked
        ? 'remindPausedNoticeBlocked'
        : (permGranted ? 'remindPausedNoticeTypeOff' : 'remindPausedNoticeDefault');
    final noticeIconColor = readableOn(pal.goldText, [poster.parchmentSurface]);
    return PosterSurfaceCard(
      key: const Key('remindPermissionNotice'),
      elevated: false,
      radius: kBannerRadius,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.notifications_off_outlined, size: 20, color: noticeIconColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr(msgKey),
                  style: TextStyle(fontSize: 14, color: poster.parchmentInk, height: 1.5),
                ),
              ),
            ],
          ),
          if (isBlocked) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              key: const Key('remindOpenNotificationsBtn'),
              style: TextButton.styleFrom(
                foregroundColor: readableOn(pal.primary, [poster.parchmentSurface]),
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: Text(
                context.tr('remindOpenNotificationsBtn'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              onPressed: () {
                final router = GoRouter.maybeOf(context);
                Navigator.of(context).pop();
                router?.go('/notifications');
              },
            ),
          ],
        ],
      ),
    );
  }

  ReminderPutResult _putReminder() {
    // «كل مرة» covers every occurrence: stored without one.
    final reminder = Reminder(
      eventKey: widget.eventKey,
      occurrence: _every ? null : widget.occurrence,
      lead: _selectedLead!,
      every: _every,
      title: widget.title,
      startsAt: widget.startsAt,
      createdAt: _readLiveNow().toUtc(),
    );
    return ref.read(userRemindersProvider.notifier).put(reminder, replacing: widget.existing);
  }

  Future<void> _saveReminder(
    BuildContext context, {
    required bool syncWebPush,
    required PushEnv pushEnv,
    required PushSettings pushSettings,
  }) async {
    if (!_isLeadValid(ref.read(pushSettingsProvider))) return;
    if (!syncWebPush) {
      final result = _putReminder();
      switch (result) {
        case ReminderPutResult.ok:
          Navigator.of(context).pop();
        case ReminderPutResult.storageError:
          setState(() => _storageError = true);
        case ReminderPutResult.full:
          final messenger = ScaffoldMessenger.of(context);
          final msg = context.tr('myRemindersMaxReached');
          Navigator.of(context).pop();
          messenger.showSnackBar(SnackBar(content: Text(msg)));
      }
      return;
    }

    final lang = context.isAr ? 'ar' : 'en';
    _container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final syncFailedMsg = context.tr('remindSyncFailed');
    final maxReachedMsg = context.tr('myRemindersMaxReached');
    setState(() => _enabling = true);

    try {
      final saved = _saveLocallyBeforeSync(
        context,
        messenger: messenger,
        maxReachedMsg: maxReachedMsg,
      );
      if (!saved) return;

      final outcome = await _syncWebPush(
        pushEnv,
        ref.read(webPushBridgeProvider),
        pushSettings,
        lang: lang,
        source: 'reminder_sheet_save',
        missingTokenOutcome: _ReminderWebSyncOutcome.syncPendingRetry,
      );
      if (mounted && context.mounted) {
        setState(() => _enabling = false);
        Navigator.of(context).pop();
      }
      if (outcome == _ReminderWebSyncOutcome.syncPendingRetry) {
        messenger?.showSnackBar(SnackBar(content: Text(syncFailedMsg)));
      }
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'reminder_sheet_save');
      if (mounted && context.mounted) {
        setState(() => _enabling = false);
        Navigator.of(context).pop();
      }
      messenger?.showSnackBar(SnackBar(content: Text(syncFailedMsg)));
    }
  }

  Widget _buildActionButtons(
    BuildContext context,
    OccasionColors pal, {
    required bool canSave,
    required bool canRequestOrEnable,
    required bool deliveryActive,
    required bool web,
    required PushEnv pushEnv,
    required PushSettings pushSettings,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final isNarrow = constraints.maxWidth < 280 || textScale >= 1.4;
        final cancelBtn = _buildCancelButton(context, pal);

        if (canRequestOrEnable) {
          return _buildEnableActions(
            context,
            pal,
            canSave: canSave,
            isNarrow: isNarrow,
            cancelBtn: cancelBtn,
            web: web,
            pushEnv: pushEnv,
            pushSettings: pushSettings,
          );
        }

        final saveBtn = FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: !canSave || _enabling
              ? null
              : () => _saveReminder(
                    context,
                    syncWebPush: web && deliveryActive,
                    pushEnv: pushEnv,
                    pushSettings: pushSettings,
                  ),
          child: _enabling
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: pal.disabledSpinnerFor()),
                )
              : Text(context.tr('remindSaveButton')),
        );
        if (isNarrow && cancelBtn != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [saveBtn, const SizedBox(height: 8), cancelBtn],
          );
        }
        return Row(
          children: [
            if (cancelBtn != null) ...[cancelBtn, const SizedBox(width: 10)],
            Expanded(child: saveBtn),
          ],
        );
      },
    );
  }

  Widget? _buildCancelButton(BuildContext context, OccasionColors pal) {
    final existing = widget.existing;
    if (existing == null) return null;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: pal.alert,
        side: BorderSide(color: pal.alert),
      ),
      onPressed: _enabling
          ? null
          : () {
              ref.read(userRemindersProvider.notifier).remove(widget.eventKey, occurrence: existing.occurrence);
              Navigator.of(context).pop();
            },
      child: Text(context.tr('remindCancelButton')),
    );
  }

  Widget _buildEnableActions(
    BuildContext context,
    OccasionColors pal, {
    required bool canSave,
    required bool isNarrow,
    required Widget? cancelBtn,
    required bool web,
    required PushEnv pushEnv,
    required PushSettings pushSettings,
  }) {
    final enableBtn = FilledButton.icon(
      key: const Key('remindEnableAndSaveBtn'),
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: _enabling
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: pal.disabledSpinnerFor()),
            )
          : const Icon(Icons.notifications_active_outlined, size: 18),
      onPressed: !canSave || _enabling
          ? null
          : () => _enableAndSave(context, web: web, pushEnv: pushEnv, pushSettings: pushSettings),
      label: Text(context.tr('remindEnableAndSaveBtn')),
    );
    final quietBtn = TextButton(
      key: const Key('remindSaveWithoutAlertsBtn'),
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: !canSave || _enabling
          ? null
          : () => _saveReminder(
                context,
                syncWebPush: false,
                pushEnv: pushEnv,
                pushSettings: pushSettings,
              ),
      child: Text(context.tr('remindSaveWithoutAlertsBtn'), style: TextStyle(color: pal.muted)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        enableBtn,
        const SizedBox(height: 6),
        if (cancelBtn != null && !isNarrow)
          Row(children: [cancelBtn, const SizedBox(width: 8), Expanded(child: quietBtn)])
        else ...[
          quietBtn,
          if (cancelBtn != null) ...[const SizedBox(height: 6), cancelBtn],
        ],
      ],
    );
  }

  bool _isLeadValid(PushSettings pushSettings) {
    final lead = _selectedLead;
    if (lead == null || !pushSettings.reminderLeads.contains(lead)) return false;
    return _leadAvailability(lead, _readLiveNow()) == _LeadAvailability.available;
  }

  bool _saveLocallyBeforeSync(
    BuildContext context, {
    required ScaffoldMessengerState? messenger,
    required String maxReachedMsg,
  }) {
    final putResult = _putReminder();
    if (putResult == ReminderPutResult.ok) return true;
    setState(() {
      _enabling = false;
      if (putResult == ReminderPutResult.storageError) _storageError = true;
    });
    if (putResult == ReminderPutResult.full) {
      Navigator.of(context).pop();
      messenger?.showSnackBar(SnackBar(content: Text(maxReachedMsg)));
    }
    return false;
  }

  Future<void> _enableAndSave(
    BuildContext context, {
    required bool web,
    required PushEnv pushEnv,
    required PushSettings pushSettings,
  }) async {
    final lang = context.isAr ? 'ar' : 'en';
    _container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final syncFailedMsg = context.tr('remindSyncFailed');
    final enableFailedMsg = context.tr('remindEnableFailed');
    final maxReachedMsg = context.tr('myRemindersMaxReached');
    setState(() => _enabling = true);

    try {
      final bridge = ref.read(webPushBridgeProvider);
      final granted = await _ensurePermissionGranted(bridge);
      if (!mounted || !context.mounted) return;
      if (!granted) {
        setState(() => _enabling = false);
        return;
      }

      if (!ref.read(pushPrefsProvider).types.contains(NotifyType.reminders)) {
        ref.read(pushPrefsProvider.notifier).toggleType(NotifyType.reminders);
      }

      final currentPushSettings = ref.read(pushSettingsProvider);
      if (!_isLeadValid(currentPushSettings)) {
        setState(() => _enabling = false);
        return;
      }

      final saved = _saveLocallyBeforeSync(
        context,
        messenger: messenger,
        maxReachedMsg: maxReachedMsg,
      );
      if (!saved) return;

      final outcome = await _syncAfterReminderSaved(
        web: web,
        pushEnv: pushEnv,
        bridge: bridge,
        pushSettings: currentPushSettings,
        lang: lang,
      );
      if (mounted && context.mounted) {
        setState(() => _enabling = false);
        Navigator.of(context).pop();
      }
      if (outcome == _ReminderWebSyncOutcome.syncPendingRetry) {
        messenger?.showSnackBar(SnackBar(content: Text(syncFailedMsg)));
      } else if (outcome == _ReminderWebSyncOutcome.enableFailed) {
        messenger?.showSnackBar(SnackBar(content: Text(enableFailedMsg)));
      }
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'reminder_sheet_enable');
      if (mounted) setState(() => _enabling = false);
      messenger?.showSnackBar(SnackBar(content: Text(enableFailedMsg)));
    }
  }

  Future<bool> _ensurePermissionGranted(WebPushBridge bridge) async {
    if (ref.read(pushPermissionProvider) == 'granted') return true;
    final res = await bridge.requestPermission();
    if (mounted) ref.invalidate(pushPermissionProvider);
    return res == 'granted';
  }

  DateTime _readLiveNow() {
    if (mounted) return ref.read(nowProvider).value ?? DateTime.now();
    try {
      return _container?.read(nowProvider).value ?? DateTime.now();
    } catch (_) {
      return DateTime.now();
    }
  }

  PushPrefs _readLivePrefs({required PushPrefs fallback}) {
    if (mounted) return ref.read(pushPrefsProvider);
    try {
      return _container?.read(pushPrefsProvider) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  List<Reminder> _readLiveReminders({required List<Reminder> fallback}) {
    if (mounted) return ref.read(userRemindersProvider);
    try {
      return _container?.read(userRemindersProvider) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  Future<_ReminderWebSyncOutcome> _syncAfterReminderSaved({
    required bool web,
    required PushEnv pushEnv,
    required WebPushBridge bridge,
    required PushSettings pushSettings,
    required String lang,
  }) async {
    if (!web) {
      ref.read(notifyPlannerProvider).scheduleReplan();
      return _ReminderWebSyncOutcome.ok;
    }
    try {
      return await _syncWebPush(
        pushEnv,
        bridge,
        pushSettings,
        lang: lang,
        source: 'reminder_sheet_enable',
        missingTokenOutcome: _ReminderWebSyncOutcome.enableFailed,
      );
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'reminder_sheet_enable');
      return _ReminderWebSyncOutcome.enableFailed;
    }
  }

  Future<bool> _ensureWebToken(
    PushEnv pushEnv,
    WebPushBridge bridge,
    PushSettings pushSettings,
  ) async {
    final repo = web_push.WebPushRepository.sharedFor(pushEnv, bridge: bridge, now: _readLiveNow);
    if (repo.syncedToken != null) return true;
    if (pushSettings.vapidKey.trim().isEmpty) return false;
    final token = await repo.enable(vapidKey: pushSettings.vapidKey);
    return token != null && repo.syncedToken != null;
  }

  void _setLiveLang(String lang) {
    if (mounted) {
      ref.read(pushPrefsProvider.notifier).setLang(lang);
      return;
    }
    try {
      _container?.read(pushPrefsProvider.notifier).setLang(lang);
    } catch (_) {}
  }

  Future<_ReminderWebSyncOutcome> _syncWebPush(
    PushEnv pushEnv,
    WebPushBridge bridge,
    PushSettings pushSettings, {
    required String lang,
    required String source,
    required _ReminderWebSyncOutcome missingTokenOutcome,
  }) async {
    final initialPrefs = ref.read(pushPrefsProvider);
    final initialReminders = ref.read(userRemindersProvider);
    final loaded = await loadDeferredLibraryWithStaleReload(
      loadLibrary: web_push.loadLibrary,
      section: 'notifications',
      source: source,
      handle: _deferredHandle,
    );
    if (!loaded) {
      return _deferredHandle.isDisposed
          ? _ReminderWebSyncOutcome.dismissed
          : missingTokenOutcome;
    }
    final repo = web_push.WebPushRepository.sharedFor(pushEnv, bridge: bridge, now: _readLiveNow);
    if (!repo.canWriteInEnvironment) return _ReminderWebSyncOutcome.ok;
    final hadTokenBefore = repo.syncedToken != null;

    var prefs = _readLivePrefs(fallback: initialPrefs);
    final fallbackReminders = _readLiveReminders(fallback: initialReminders);
    if (prefs.lang != lang) {
      _setLiveLang(lang);
      prefs = prefs.copyWith(lang: lang);
    }

    if (!await _ensureWebToken(pushEnv, bridge, pushSettings)) {
      return missingTokenOutcome;
    }

    final livePrefs = _readLivePrefs(fallback: prefs);
    if (!hadTokenBefore && livePrefs.types.isNotEmpty) {
      unawaited(bridge.syncQuietHours(livePrefs));
    }

    final liveReminders = _readLiveReminders(fallback: fallbackReminders);
    final synced = await repo.syncPreferences(
      prefs: livePrefs,
      reminders: liveReminders,
      immediate: true,
    );
    return synced ? _ReminderWebSyncOutcome.ok : _ReminderWebSyncOutcome.syncPendingRetry;
  }
}

enum _LeadAvailability { available, past, webTooSoon }

enum _ReminderWebSyncOutcome { ok, syncPendingRetry, enableFailed, dismissed }

DateTime _effectiveReminderStartsAt(ReconciledItem item, DateTime now) {
  if (item.state == ReminderState.moved && item.newStartsAt != null) {
    return item.newStartsAt!;
  }
  return item.reminder.nextStartsAt(now);
}

DateTime _effectiveReminderFireTime(ReconciledItem item, DateTime now) =>
    _effectiveReminderStartsAt(item, now).subtract(Duration(minutes: item.reminder.lead));

int _remindersStateKey(LiveReminderReconciliation live, DateTime now) => Object.hashAll([
      for (final item in live.reconciled.items)
        Object.hash(
          item.reminder.id,
          item.state,
          live.isPaused(item.reminder),
          _effectiveReminderStartsAt(item, now).millisecondsSinceEpoch,
          _effectiveReminderFireTime(item, now).millisecondsSinceEpoch,
        ),
    ]);

/// The «تذكيراتي» list widget embedded into /notifications (ADR-057).
class MyRemindersSection extends ConsumerWidget {
  const MyRemindersSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(reminderSheetStrings);
    final pal = context.pal;
    final rawReminders = ref.watch(userRemindersProvider);

    if (rawReminders.isEmpty) {
      return PosterSurfaceCard(
        elevated: false,
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Text(
            context.tr('myRemindersEmpty'),
            style: TextStyle(color: pal.poster.parchmentMuted, fontSize: 14),
          ),
        ),
      );
    }

    final liturgiesAsync = ref.watch(liturgiesProvider);
    final seasonsAsync = ref.watch(seasonsProvider);
    final meetingsAsync = ref.watch(meetingsProvider);
    final liturgies = liturgiesAsync.value ?? const [];
    final seasons = seasonsAsync.value ?? const [];
    final meetings = meetingsAsync.value ?? const [];
    final liturgiesLoaded = liturgiesAsync.hasValue;
    final meetingsLoaded = meetingsAsync.hasValue;
    ref.watch(featuresProvider.select((f) => (
          f.dayEvents,
          f.seasonPreset,
          f.sections[Sections.meetings],
        )));
    final fallbackFeatures = ref.watch(featuresProvider);
    final features = ref.watch(featuresStreamProvider).value ?? fallbackFeatures;

    ref.watch(nowProvider.select((n) {
      final t = n.value ?? DateTime.now();
      final live = reconcileLiveReminders(
        reminders: rawReminders,
        now: t,
        liturgies: liturgies,
        seasons: seasons,
        meetings: meetings,
        features: features,
        liturgiesLoaded: liturgiesLoaded,
        meetingsLoaded: meetingsLoaded,
      );
      return _remindersStateKey(live, t);
    }));
    final now = ref.read(nowProvider).value ?? DateTime.now();

    final live = reconcileLiveReminders(
      reminders: rawReminders,
      now: now,
      liturgies: liturgies,
      seasons: seasons,
      meetings: meetings,
      features: features,
      liturgiesLoaded: liturgiesLoaded,
      meetingsLoaded: meetingsLoaded,
    );

    // Pair each reconciled item with its original stored reminder so editing
    // replaces the stored record while opening with the reconciled startsAt.
    final entries = [
      for (var i = 0; i < live.reconciled.items.length; i++)
        (item: live.reconciled.items[i], original: rawReminders[i]),
    ]..sort((a, b) => _effectiveReminderFireTime(a.item, now)
        .compareTo(_effectiveReminderFireTime(b.item, now)));

    final hasExpired = live.reconciled.expired.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              context.tr('myRemindersTitle'),
              style: AppFonts.heading(size: 18, color: pal.primaryDeep),
            ),
            if (hasExpired)
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => ref.read(userRemindersProvider.notifier).clearExpired(
                      ref.read(nowProvider).value ?? DateTime.now(),
                      only: live.reconciled.expired,
                    ),
                child: Text(context.tr('myRemindersClearExpired'), style: TextStyle(color: pal.primary)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: entries.length,
          separatorBuilder: (ctx, i) => const SizedBox(height: 8),
          itemBuilder: (ctx, i) {
            final entry = entries[i];
            final item = entry.item;
            final original = entry.original;
            final state = item.state;
            final paused = state == ReminderState.changed && live.isPaused(original);
            final effectiveStartsAt = _effectiveReminderStartsAt(item, now);
            return _SavedReminderCard(
              item: item,
              original: original,
              paused: paused,
              effectiveStartsAt: effectiveStartsAt,
              onRemove: () => _removeWithUndo(context, ref, original),
            );
          },
        ),
      ],
    );
  }

  void _removeWithUndo(BuildContext context, WidgetRef ref, Reminder r) {
    final notifier = ref.read(userRemindersProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final msg = context.tr('remindDeletedMsg');
    final undoLabel = context.tr('remindUndoAction');
    final storageErrMsg = context.tr('remindStorageError');
    final fullErrMsg = context.tr('myRemindersMaxReached');
    notifier.remove(r.eventKey, occurrence: r.occurrence);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(msg),
          action: SnackBarAction(
            label: undoLabel,
            onPressed: () {
              final res = notifier.put(r);
              if (res == ReminderPutResult.storageError) {
                messenger.showSnackBar(SnackBar(content: Text(storageErrMsg)));
              } else if (res == ReminderPutResult.full) {
                messenger.showSnackBar(SnackBar(content: Text(fullErrMsg)));
              }
            },
          ),
        ),
      );
  }
}

class _SavedReminderCard extends StatelessWidget {
  final ReconciledItem item;
  final Reminder original;
  final bool paused;
  final DateTime effectiveStartsAt;
  final VoidCallback onRemove;

  const _SavedReminderCard({
    required this.item,
    required this.original,
    required this.paused,
    required this.effectiveStartsAt,
    required this.onRemove,
  });

  (IconData, Color, String?, Color?) _visualState(BuildContext context, OccasionColors pal) {
    final state = item.state;
    if (state == ReminderState.expired) {
      return (Icons.event_busy, pal.muted, context.tr('remindStatusExpired'), pal.muted);
    }
    if (paused) {
      return (Icons.pause_circle_outline, pal.muted, context.tr('remindStatusPaused'), pal.muted);
    }
    if (state == ReminderState.changed) {
      return (Icons.warning_amber_rounded, pal.alert, context.tr('remindStatusChanged'), pal.alert);
    }
    if (state == ReminderState.moved) {
      return (Icons.schedule, pal.goldText, context.tr('remindStatusMoved'), pal.goldText);
    }
    return (Icons.alarm, pal.goldText, null, null);
  }

  void _openEditSheet(BuildContext context, DateTime cairoStartsAt) {
    final effectiveOccurrence =
        (!original.every && item.state == ReminderState.moved && original.occurrence != null)
            ? isoDate(cairoStartsAt)
            : original.occurrence;
    showReminderSheet(
      context,
      eventKey: original.eventKey,
      occurrence: effectiveOccurrence,
      title: original.title,
      startsAt: effectiveStartsAt,
      recurring: original.every,
      existing: original,
    );
  }

  Widget _buildIconTile(OccasionColors pal, IconData icon, Color tint) {
    final poster = pal.poster;
    final tileBg = pal.dark
        ? pal.surfaceAlt
        : Color.alphaBlend(poster.gold.withValues(alpha: 0.20), poster.parchmentSurface);
    final tileBorder = pal.dark ? pal.controlBorder : poster.goldBorder.withValues(alpha: 0.45);
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: tileBg,
        borderRadius: BorderRadius.circular(kIconTileRadius),
        border: Border.all(color: tileBorder),
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: readableOn(tint, [tileBg]), size: 22),
    );
  }

  Widget _buildDetailsColumn(
    BuildContext context,
    OccasionColors pal, {
    required String subtitle,
    required (String?, Color?) badge,
  }) {
    final poster = pal.poster;
    final state = item.state;
    final inactive = state == ReminderState.expired || paused || state == ReminderState.changed;
    final title = context.pick(item.reminder.title['ar'] ?? '', item.reminder.title['en'] ?? '');
    final (badgeText, badgeTint) = badge;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.isNotEmpty ? title : original.eventKey,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14.5,
            color: inactive ? poster.parchmentMuted : poster.parchmentInk,
          ),
        ),
        const SizedBox(height: 4),
        Text(subtitle, style: TextStyle(fontSize: 12.5, color: poster.parchmentMuted)),
        if (original.every || badgeText != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (badgeText != null && badgeTint != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: pal.pillDecoration(badgeTint, bordered: true),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: pal.pillForeground(badgeTint),
                      ),
                    ),
                  ),
                if (original.every)
                  Text(
                    context.tr('remindOccurrenceEvery'),
                    style: TextStyle(
                      fontSize: 12,
                      color: inactive
                          ? poster.parchmentMuted
                          : readableOn(pal.goldText, [poster.parchmentSurface]),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final lead = isolateWesternNumeralsInText(
      leadLabel(item.reminder.lead, context.isAr ? 'ar' : 'en'),
      isRtl: context.isAr,
    );
    final cairoStartsAt = CairoTime.fromInstant(effectiveStartsAt);
    final dateStr = firstStrongIsolate(formatDate(cairoStartsAt, arabic: context.isAr));
    final hm = '${cairoStartsAt.hour.toString().padLeft(2, '0')}:${cairoStartsAt.minute.toString().padLeft(2, '0')}';
    final timeStr = formatWesternBidi(context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm));
    final (leadingIcon, leadingColor, badgeText, badgeTint) = _visualState(context, pal);

    return Dismissible(
      key: Key(original.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: pal.alert,
          borderRadius: BorderRadius.circular(kPosterRadius),
        ),
        child: Icon(Icons.delete_outline, color: pal.onPrimary),
      ),
      onDismissed: (_) => onRemove(),
      child: PosterSurfaceCard(
        elevated: false,
        radius: kPosterRadius,
        padding: const EdgeInsets.all(14),
        onTap: () => _openEditSheet(context, cairoStartsAt),
        child: Row(
          children: [
            _buildIconTile(pal, leadingIcon, leadingColor),
            const SizedBox(width: 12),
            Expanded(
              child: _buildDetailsColumn(
                context,
                pal,
                subtitle: '$dateStr • $timeStr • $lead',
                badge: (badgeText, badgeTint),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              color: poster.parchmentMuted,
              tooltip: context.tr('remindCancelButton'),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}
