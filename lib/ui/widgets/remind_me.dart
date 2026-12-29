import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/reminder_store.dart';
import '../../domain/push.dart';
import '../../domain/reminders.dart';
import '../../state/providers.dart';
import 'cards.dart' show actionSemanticLabel;
import 'deferred_action.dart';
// The sheet and «تذكيراتي» ship in their own web chunk, fetched on the first
// tap (ADR-057 size budget).
import 'reminder_sheet.dart' deferred as sheet;

/// Test override for platform branching in [exportCalendarEventDeferred]
/// (`true` = web `.ics` download, `false` = native Google Calendar link).
@visibleForTesting
bool? debugCalendarIsWeb;

/// Loads the deferred reminder-sheet chunk and exports a calendar event
/// (`.ics` download on web, Google Calendar link on native).
Future<void> exportCalendarEventDeferred({
  BuildContext? context,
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
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
}) =>
    runDeferredAction(
      context: context,
      loadLibrary: sheet.loadLibrary,
      source: 'reminder_sheet',
      onLoadingChanged: onLoadingChanged,
      handle: handle,
      guardKey: handle ?? 'calendar_export:$uid',
      onLoaded: () => sheet.exportCalendarEvent(
        uid: uid,
        title: title,
        startsAt: startsAt,
        endsAt: endsAt,
        leadMinutes: leadMinutes,
        recurringWeekly: recurringWeekly,
        recurUntil: recurUntil,
        description: description,
        location: location,
        filename: filename,
        isWeb: debugCalendarIsWeb,
      ),
    );

/// Button that lets visitors set a custom reminder for an event or liturgy (ADR-057).
class RemindMeButton extends ConsumerStatefulWidget {
  /// Preloads the deferred reminder sheet outside `FakeAsync` test zones
  /// so Dart VM deferred loading completes reliably across widget tests.
  @visibleForTesting
  static Future<void> preloadSheetForTest() => sheet.loadLibrary();

  final String eventKey;
  final String? occurrence;
  final Map<String, String> title;
  final DateTime startsAt;

  /// Real end of the event; the sheet's `.ics` / Google Calendar entry uses
  /// it (null = the calendar helpers' default length).
  final DateTime? endsAt;
  final bool recurring;

  /// Inclusive Cairo-day upper bound for weekly recurring calendar exports.
  final DateTime? recurUntil;

  /// Optional chapel/church location threaded into calendar exports inside the sheet.
  final String location;

  /// Optional event link/description threaded into calendar exports inside the sheet.
  final String description;

  /// When true, renders cream & antique-gold button styling for dark espresso
  /// poster cards.
  final bool onEspresso;

  const RemindMeButton({
    super.key,
    required this.eventKey,
    this.occurrence,
    required this.title,
    required this.startsAt,
    this.endsAt,
    this.recurring = false,
    this.recurUntil,
    this.location = '',
    this.description = '',
    this.onEspresso = false,
  });

  @override
  ConsumerState<RemindMeButton> createState() => _RemindMeButtonState();
}

class _RemindMeButtonState extends ConsumerState<RemindMeButton> {
  final _actionHandle = DeferredActionHandle();
  bool _loading = false;

  @override
  void dispose() {
    _actionHandle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pushSettings = ref.watch(pushSettingsProvider);
    // `push` on, `reminders` offered and the event's source in reminderSources.
    if (!pushSettings.remindsFor(widget.eventKey)) return const SizedBox.shrink();

    // Do not show for past events
    final isPast = ref.watch(nowProvider.select((n) => widget.startsAt.isBefore(n.value ?? DateTime.now())));
    if (isPast) return const SizedBox.shrink();

    // Exact occurrence (strict: null matches only null), or a recurring
    // «كل مرة» reminder for this event.
    final activeReminder = ReminderStore.findIn(
      ref.watch(userRemindersProvider),
      widget.eventKey,
      occurrence: widget.occurrence,
      startsAt: widget.startsAt,
    );

    final isSet = activeReminder != null;
    final pushEnv = ref.watch(pushEnvProvider);
    final perm = ref.watch(pushPermissionProvider);
    final prefs = ref.watch(pushPrefsProvider);
    final deliveryActive = pushEnv.isSupported && perm == 'granted' && prefs.types.contains(NotifyType.reminders);
    final pal = context.pal;
    final titleText = context.pick(widget.title['ar'] ?? '', widget.title['en'] ?? '');

    void handleTap() {
      if (_loading) return;
      _open(
        context,
        eventKey: widget.eventKey,
        occurrence: widget.occurrence,
        title: widget.title,
        startsAt: widget.startsAt,
        endsAt: widget.endsAt,
        recurring: widget.recurring,
        existing: activeReminder,
      );
    }

    final visibleLabel = isSet
        ? (deliveryActive
            ? context.tr('remindMeSet', {'lead': leadLabel(activeReminder.lead, context.isAr ? 'ar' : 'en')})
            : context.tr('remindMePaused'))
        : context.tr('remindMe');
    final semanticName = actionSemanticLabel(visibleLabel, titleText);

    final poster = pal.poster;
    final goldInk = espressoGoldInk(pal);
    final espressoFill = espressoTintSurface(pal, 0.14);
    final setFg = widget.onEspresso
        ? (deliveryActive ? goldInk : poster.espressoMuted)
        : (deliveryActive ? pal.goldText : pal.muted);
    final setBorder = widget.onEspresso
        ? (deliveryActive ? goldInk : poster.gold.withValues(alpha: 0.55))
        : (deliveryActive ? pal.goldText : pal.controlBorder);

    final Color? bgColor;
    final Color fgColor;
    final Color iconColor;
    final BorderSide side;
    final EdgeInsetsGeometry padding;
    final IconData iconData;
    if (widget.onEspresso) {
      padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10);
      if (isSet) {
        bgColor = espressoFill;
        fgColor = setFg;
        iconColor = setFg;
        side = BorderSide(color: setBorder, width: 1.4);
        iconData = deliveryActive ? Icons.notifications_active : Icons.notifications_off_outlined;
      } else {
        bgColor = espressoTintSurface(pal, 0.16);
        fgColor = poster.espressoInk;
        iconColor = goldInk;
        side = BorderSide(color: goldInk.withValues(alpha: 0.85), width: 1.5);
        iconData = Icons.notifications_none_outlined;
      }
    } else {
      padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10);
      if (isSet) {
        bgColor = null;
        fgColor = setFg;
        iconColor = setFg;
        side = BorderSide(color: setBorder, width: 1.3);
        iconData = deliveryActive ? Icons.notifications_active : Icons.notifications_off_outlined;
      } else {
        bgColor = poster.parchmentSurface;
        fgColor = pal.primary;
        iconColor = pal.primary;
        side = BorderSide(color: poster.goldBorder, width: 1.3);
        iconData = Icons.notifications_none_outlined;
      }
    }

    return OutlinedButton.icon(
      icon: ExcludeSemantics(
        child: _loading
            ? DeferredActionSpinner(color: iconColor)
            : Icon(iconData, size: 18, color: iconColor),
      ),
      label: Semantics(
        label: semanticName,
        child: ExcludeSemantics(
          child: Text(
            visibleLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
        ),
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: bgColor,
        foregroundColor: fgColor,
        side: side,
        shape: const StadiumBorder(),
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: padding,
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13),
      ),
      onPressed: handleTap,
    );
  }

  Future<void> _open(
    BuildContext context, {
    required String eventKey,
    String? occurrence,
    required Map<String, String> title,
    required DateTime startsAt,
    DateTime? endsAt,
    bool recurring = false,
    Reminder? existing,
  }) =>
      runDeferredAction(
        context: context,
        loadLibrary: sheet.loadLibrary,
        source: 'reminder_sheet',
        handle: _actionHandle,
        guardKey: _actionHandle,
        onLoadingChanged: (loading) {
          if (mounted) setState(() => _loading = loading);
        },
        onLoaded: () => sheet.showReminderSheet(
          context,
          eventKey: eventKey,
          occurrence: occurrence,
          title: title,
          startsAt: startsAt,
          endsAt: endsAt,
          recurring: recurring,
          recurUntil: widget.recurUntil,
          location: widget.location,
          description: widget.description,
          existing: existing,
        ),
      );
}
