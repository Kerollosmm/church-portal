import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/launch.dart';
import '../../core/l10n.dart';
import '../../core/push_env.dart';
import '../../core/theme.dart';
import '../../data/error_reporting.dart';
import '../../data/reminder_store.dart';
import '../../data/web_push_repository.dart' deferred as web_push;
import '../../domain/cairo_time.dart';
import '../../domain/calendar_ics.dart';
import '../../domain/push.dart';
import '../../domain/reminders.dart';
import '../../domain/time_format.dart';
import '../../state/notify_providers.dart';
import '../../state/providers.dart';
import 'deferred_action.dart';
import 'ics_download.dart';

/// Strings only this deferred chunk uses (registered before it builds).
const Map<String, List<String>> reminderSheetStrings = {
  'remindSheetTitle': ['تذكير بموعد', 'Event reminder'],
  'remindLeadPrompt': ['متى تحب أن نذكّرك؟', 'When would you like to be reminded?'],
  'remindLeadPast': ['(فات موعد التنبيه)', '(Reminder time has passed)'],
  'remindOccurrenceSingle': ['هذه المرة فقط', 'This time only'],
  'remindOccurrenceEvery': ['كل مرة (تكرار)', 'Every time (recurring)'],
  'remindWebDelayNotice': [
    'يصل هذا التذكير عبر الإنترنت من الكنيسة، وقد يتأخر حتى ٣٠ دقيقة تقريبًا عن الموعد المختار. للتنبيه في الموعد بالضبط: «أضف إلى التقويم».',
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
  'myRemindersMaxReached': ['وصلت للحد الأقصى للتذكيرات (٣٠ تذكيرًا). ألغِ بعض التذكيرات لإضافة غيرها.', 'Maximum limit of 30 reminders reached. Remove some reminders to add more.'],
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
      leadMinutes: 15,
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

  bool _leadPast(int lead, DateTime now) {
    if (_every) return false;
    if (widget.startsAt.subtract(Duration(minutes: lead)).isBefore(now)) {
      return true;
    }
    final web = widget.isWeb ?? kIsWeb;
    if (web) {
      return isWebLeadTooSoon(startsAt: widget.startsAt, lead: lead, now: now);
    }
    return false;
  }

  int _pastLeadsMask(List<int> leads, DateTime now) {
    var mask = 0;
    for (var i = 0; i < leads.length; i++) {
      mask |= _leadPast(leads[i], now) ? (1 << i) : 0;
    }
    return mask;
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
    final pastMask = ref.watch(nowProvider.select((n) => _pastLeadsMask(leads, n.value ?? DateTime.now())));
    bool isLeadPast(int idx) => idx >= 0 && idx < leads.length && (pastMask & (1 << idx)) != 0;
    // Saveable only with an offered lead whose fire time is still ahead.
    final lead = _selectedLead;
    final selectedIdx = lead == null ? -1 : leads.indexOf(lead);
    final canSave = selectedIdx >= 0 && !isLeadPast(selectedIdx);

    final titleText = context.pick(widget.title['ar'] ?? '', widget.title['en'] ?? '');
    final cairoStartsAt = CairoTime.fromInstant(widget.startsAt);
    final dateStr = formatDate(cairoStartsAt, arabic: context.isAr);
    final hm = '${cairoStartsAt.hour.toString().padLeft(2, '0')}:${cairoStartsAt.minute.toString().padLeft(2, '0')}';
    final timeStr = context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);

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
                  Column(
                    children: [
                      for (final (i, lead) in leads.indexed)
                        // ignore: deprecated_member_use
                        RadioListTile<int>(
                          value: lead,
                          // ignore: deprecated_member_use
                          groupValue: _selectedLead,
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(leadLabel(lead, context.isAr ? 'ar' : 'en'),
                                    style: TextStyle(color: isLeadPast(i) ? pal.muted : pal.ink)),
                              ),
                              if (isLeadPast(i)) ...[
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
                          activeColor: pal.primary,
                          // ignore: deprecated_member_use
                          onChanged: (_enabling || isLeadPast(i)) ? null : (v) => setState(() => _selectedLead = v),
                        ),
                    ],
                  ),

                  // Recurring choice
                  if (widget.recurring) ...[
                    const SizedBox(height: 10),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
                        final isNarrow = constraints.maxWidth < 280 || textScale >= 1.4;
                        if (isNarrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ChoiceChip(
                                label: Center(child: Text(context.tr('remindOccurrenceSingle'))),
                                selected: !_every,
                                onSelected: _enabling
                                    ? null
                                    : (sel) {
                                        if (sel) _setEvery(false);
                                      },
                              ),
                              const SizedBox(height: 6),
                              ChoiceChip(
                                label: Center(child: Text(context.tr('remindOccurrenceEvery'))),
                                selected: _every,
                                onSelected: _enabling
                                    ? null
                                    : (sel) {
                                        if (sel) _setEvery(true);
                                      },
                              ),
                            ],
                          );
                        }
                        return SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text(context.tr('remindOccurrenceSingle')),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text(context.tr('remindOccurrenceEvery')),
                            ),
                          ],
                          selected: {_every},
                          onSelectionChanged: _enabling ? null : (val) => _setEvery(val.first),
                        );
                      },
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Platform delivery line (web: may arrive ~30 min late) —
                  // shown once a delivery path exists (PR B / PR D).
                  if (web && kPushDeliveryShipped)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: pal.surfaceAlt,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: pal.hairline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            context.tr('remindWebDelayNotice'),
                            style: TextStyle(fontSize: 12, color: pal.muted, height: 1.5),
                          ),
                          if (_selectedLead == 0) ...[
                            const SizedBox(height: 4),
                            Text(
                              context.tr('remindLeadZeroNotice'),
                              style: TextStyle(fontSize: 12, color: pal.alert, height: 1.5),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.event, size: 16),
                                label: Text(context.tr('remindGoogleCalendar'), style: const TextStyle(fontSize: 12)),
                                onPressed: () {
                                  final gUrl = singleCalendarUrl(
                                    startsAt: widget.startsAt,
                                    endsAt: widget.endsAt,
                                    title: titleText,
                                    recurringWeekly: _every,
                                    recurUntil: widget.recurUntil,
                                  );
                                  openUrl(gUrl);
                                },
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.file_download_outlined, size: 16),
                                label: Text(context.tr('remindDownloadIcs'), style: const TextStyle(fontSize: 12)),
                                onPressed: () {
                                  final ics = buildReminderIcs(
                                    title: titleText,
                                    startsAt: widget.startsAt,
                                    endsAt: widget.endsAt,
                                    leadMinutes: _selectedLead ?? 15,
                                    recurringWeekly: _every,
                                    recurUntil: widget.recurUntil,
                                  );
                                  final safeKey = widget.eventKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
                                  downloadIcsFile(
                                    ics,
                                    filename: '${safeKey.isEmpty ? 'reminder' : safeKey}.ics',
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                  if (_storageError || (leads.isNotEmpty && pastMask == (1 << leads.length) - 1)) ...[
                    const SizedBox(height: 10),
                    Text(
                      context.tr(_storageError ? 'remindStorageError' : 'remindNoLeadLeft'),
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

  Widget _buildPausedNotice(
    BuildContext context,
    OccasionColors pal, {
    required bool isBlocked,
    required bool permGranted,
  }) {
    final msgKey = isBlocked
        ? 'remindPausedNoticeBlocked'
        : (permGranted ? 'remindPausedNoticeTypeOff' : 'remindPausedNoticeDefault');
    return Container(
      key: const Key('remindPermissionNotice'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.goldText.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.goldText.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.notifications_off_outlined, size: 18, color: pal.goldText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr(msgKey),
                  style: TextStyle(fontSize: 12.5, color: pal.ink, height: 1.45),
                ),
              ),
            ],
          ),
          if (isBlocked) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              key: const Key('remindOpenNotificationsBtn'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.settings_outlined, size: 16),
              label: Text(context.tr('remindOpenNotificationsBtn')),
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

  void _saveReminder(BuildContext context) {
    if (!_isLeadValid(ref.read(pushSettingsProvider))) return;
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
  }

  Widget _buildActionButtons(
    BuildContext context,
    OccasionColors pal, {
    required bool canSave,
    required bool canRequestOrEnable,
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
          onPressed: !canSave || _enabling ? null : () => _saveReminder(context),
          child: Text(context.tr('remindSaveButton')),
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
      onPressed: !canSave || _enabling ? null : () => _saveReminder(context),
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
    return !_leadPast(lead, _readLiveNow());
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
      final granted = await _ensurePermissionGranted(pushEnv);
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

  Future<bool> _ensurePermissionGranted(PushEnv pushEnv) async {
    if (ref.read(pushPermissionProvider) == 'granted') return true;
    final res = await pushEnv.requestPermission();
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
    required PushSettings pushSettings,
    required String lang,
  }) async {
    if (!web) {
      ref.read(notifyPlannerProvider).scheduleReplan();
      return _ReminderWebSyncOutcome.ok;
    }
    try {
      return await _syncWebPushOnEnable(
        pushEnv,
        pushSettings,
        lang: lang,
      );
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'reminder_sheet_enable');
      return _ReminderWebSyncOutcome.enableFailed;
    }
  }

  Future<bool> _ensureWebToken(
    PushEnv pushEnv,
    PushSettings pushSettings,
  ) async {
    final repo = web_push.WebPushRepository.sharedFor(pushEnv, now: _readLiveNow);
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

  Future<_ReminderWebSyncOutcome> _syncWebPushOnEnable(
    PushEnv pushEnv,
    PushSettings pushSettings, {
    required String lang,
  }) async {
    final initialPrefs = ref.read(pushPrefsProvider);
    final initialReminders = ref.read(userRemindersProvider);
    final loaded = await loadDeferredLibraryWithStaleReload(
      loadLibrary: web_push.loadLibrary,
      section: 'notifications',
      source: 'reminder_sheet_enable',
      handle: _deferredHandle,
    );
    if (!loaded) {
      return _deferredHandle.isDisposed
          ? _ReminderWebSyncOutcome.dismissed
          : _ReminderWebSyncOutcome.enableFailed;
    }
    final repo = web_push.WebPushRepository.sharedFor(pushEnv, now: _readLiveNow);
    if (!repo.canWriteInEnvironment) return _ReminderWebSyncOutcome.ok;
    final hadTokenBefore = repo.syncedToken != null;

    var prefs = _readLivePrefs(fallback: initialPrefs);
    final fallbackReminders = _readLiveReminders(fallback: initialReminders);
    if (prefs.lang != lang) {
      _setLiveLang(lang);
      prefs = prefs.copyWith(lang: lang);
    }

    if (!await _ensureWebToken(pushEnv, pushSettings)) {
      return _ReminderWebSyncOutcome.enableFailed;
    }

    final livePrefs = _readLivePrefs(fallback: prefs);
    if (!hadTokenBefore && livePrefs.types.isNotEmpty) {
      unawaited(pushEnv.syncQuietHours(
        enabled: livePrefs.quietHoursEnabled,
        start: livePrefs.quiet.from,
        end: livePrefs.quiet.to,
        remindersRespectQuietHours: livePrefs.remindersRespectQuietHours,
      ));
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

enum _ReminderWebSyncOutcome { ok, syncPendingRetry, enableFailed, dismissed }

int _remindersStateKey(List<Reminder> list, DateTime now) => Object.hashAll([
      for (final r in list) Object.hash(r.id, r.isExpired(now), r.nextFireTime(now).millisecondsSinceEpoch, r.nextStartsAt(now).millisecondsSinceEpoch),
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
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: pal.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: pal.hairline),
        ),
        child: Center(
          child: Text(
            context.tr('myRemindersEmpty'),
            style: TextStyle(color: pal.muted, fontSize: 14),
          ),
        ),
      );
    }

    ref.watch(nowProvider.select((n) => _remindersStateKey(rawReminders, n.value ?? DateTime.now())));
    final now = ref.read(nowProvider).value ?? DateTime.now();
    // Sorted by next fire time (a recurring reminder by its next occurrence).
    final reminders = List<Reminder>.of(rawReminders)
      ..sort((a, b) => a.nextFireTime(now).compareTo(b.nextFireTime(now)));

    final hasExpired = reminders.any((r) => r.isExpired(now));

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
                onPressed: () => ref.read(userRemindersProvider.notifier).clearExpired(ref.read(nowProvider).value ?? DateTime.now()),
                child: Text(context.tr('myRemindersClearExpired'), style: TextStyle(color: pal.primary)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: reminders.length,
          separatorBuilder: (ctx, i) => const SizedBox(height: 8),
          itemBuilder: (ctx, i) {
            final r = reminders[i];
            final expired = r.isExpired(now);
            final title = context.pick(r.title['ar'] ?? '', r.title['en'] ?? '');
            final lead = leadLabel(r.lead, context.isAr ? 'ar' : 'en');
            // Cairo wall time of the next occurrence (a recurring reminder
            // rolls forward weekly; the stored instant is UTC).
            final cairoStartsAt = CairoTime.fromInstant(r.nextStartsAt(now));
            final dateStr = formatDate(cairoStartsAt, arabic: context.isAr);
            final hm = '${cairoStartsAt.hour.toString().padLeft(2, '0')}:${cairoStartsAt.minute.toString().padLeft(2, '0')}';
            final timeStr = context.isAr ? formatTimeArabic(hm) : formatTimeLatin(hm);

            return Dismissible(
              key: Key(r.id),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: AlignmentDirectional.centerEnd,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  color: pal.alert,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.delete_outline, color: pal.onPrimary),
              ),
              onDismissed: (_) => _removeWithUndo(context, ref, r),
              child: Material(
                color: pal.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: pal.hairline),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => showReminderSheet(
                    context,
                    eventKey: r.eventKey,
                    occurrence: r.occurrence,
                    title: r.title,
                    startsAt: r.nextStartsAt(now),
                    recurring: r.every,
                    existing: r,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(
                          expired ? Icons.event_busy : Icons.alarm,
                          color: expired ? pal.muted : pal.goldText,
                          size: 24,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title.isNotEmpty ? title : r.eventKey,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14.5,
                                  color: expired ? pal.muted : pal.ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$dateStr • $timeStr • $lead',
                                style: TextStyle(fontSize: 12.5, color: pal.muted),
                              ),
                              if (r.every)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    context.tr('remindOccurrenceEvery'),
                                    style: TextStyle(fontSize: 12, color: pal.goldText, fontWeight: FontWeight.bold),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 20),
                          color: pal.muted,
                          tooltip: context.tr('remindCancelButton'),
                          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                          onPressed: () => _removeWithUndo(context, ref, r),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
