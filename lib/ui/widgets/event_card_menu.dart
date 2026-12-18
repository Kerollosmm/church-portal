import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../../domain/time_format.dart';
import 'cards.dart' show CalendarExportData;
import 'remind_me.dart' show exportCalendarEventDeferred;

void _exportCalendarData(BuildContext context, CalendarExportData c) => exportCalendarEventDeferred(
      context: context,
      uid: c.uid,
      title: c.title,
      startsAt: c.startsAt,
      endsAt: c.endsAt,
      recurringWeekly: c.recurringWeekly,
      recurUntil: c.recurUntil,
      description: c.description,
      location: c.location,
      filename: c.filename,
    );

/// Presents the event/liturgy card actions modal bottom sheet (calendar export
/// and sharing). Loaded on demand from `cards.dart` via `runDeferredAction` so
/// `showModalBottomSheet` stays out of the main web bundle.
Future<void> showEventCardMenuSheet(
  BuildContext context, {
  required String title,
  CalendarExportData? calendar,
  required VoidCallback onShare,
}) {
  final until = calendar?.recurringWeekly == true ? calendar?.recurUntil : null;
  final calSub = until == null
      ? null
      : context.tr('addToCalendarUntil', {'d': formatDayMonth(CairoTime.calendarDate(until), arabic: context.isAr)});
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetCtx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.primary),
            ),
          ),
        ),
        if (calendar != null)
          ListTile(
            key: const Key('cardMenuAddToCalendar'),
            minTileHeight: 52,
            leading: Icon(Icons.event_available_rounded, color: context.pal.primary),
            title: Text(context.tr('addToCalendarMenu')),
            subtitle: calSub == null ? null : Text(calSub),
            onTap: () {
              Navigator.of(sheetCtx).pop();
              _exportCalendarData(context, calendar);
            },
          ),
        ListTile(
          key: const Key('cardMenuShare'),
          minTileHeight: 52,
          leading: Icon(Icons.share_rounded, color: context.pal.primary),
          title: Text(context.tr('share')),
          onTap: () {
            Navigator.of(sheetCtx).pop();
            onShare();
          },
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
}
