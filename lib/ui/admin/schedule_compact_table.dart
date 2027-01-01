import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../../domain/models.dart' show parseDate;
import '../../domain/time_format.dart' show formatDate, formatRangeArabic, formatRangeLatin, weekdayName;
import 'doc_editor.dart' show choiceLabel;
import 'freshness_stamp.dart';
import 'screen_header.dart';

String? _compactWeekdayLabel(Object? rawWeekday, {required bool arabic}) {
  if (rawWeekday is! num) return null;
  final name = weekdayName(rawWeekday.toInt(), arabic: arabic);
  return name.isEmpty ? null : name;
}

/// Formats day/date and time range for a compact schedule table row.
String formatCompactScheduleText(BuildContext context, Map<String, dynamic> data) {
  final parts = <String>[];
  final dayLabel = _compactWeekdayLabel(data['weekday'], arabic: context.isAr);
  if (dayLabel != null) parts.add(dayLabel);
  final date = parseDate(data['date']);
  if (date != null) parts.add(formatDate(CairoTime.calendarDate(date), arabic: context.isAr));
  final start = '${data['start'] ?? ''}'.trim();
  if (start.isNotEmpty) {
    final end = '${data['end'] ?? ''}'.trim();
    parts.add(context.isAr ? formatRangeArabic(start, end) : formatRangeLatin(start, end));
  }
  return parts.join(' · ');
}

/// Formats place/type (`liturgies`) or stage/hall (`meetings`) for a compact row.
String formatCompactPlaceOrStageText(BuildContext context, String collectionName, Map<String, dynamic> data) {
  if (collectionName == 'meetings') {
    final parts = <String>[];
    final stage = '${data['stage'] ?? ''}'.trim();
    if (stage.isNotEmpty) parts.add(choiceLabel(context, stage));
    final hall = context.pick('${data['hallAr'] ?? ''}', '${data['hallEn'] ?? ''}').trim();
    if (hall.isNotEmpty) parts.add(hall);
    return parts.join(' · ');
  }
  final place = context.pick('${data['placeAr'] ?? ''}', '${data['placeEn'] ?? ''}').trim();
  if (place.isNotEmpty) return place;
  final type = '${data['type'] ?? ''}'.trim();
  return type.isEmpty ? '' : choiceLabel(context, type);
}

/// Compact status pill metadata rendered inline with a schedule row title.
typedef CompactRowBadge = ({String text, Color color});

/// Immutable view-model for a single row in [ScheduleCompactTable].
class ScheduleCompactRowData {
  final String id;
  final String title;
  final String scheduleText;
  final String placeOrStageText;
  final List<CompactRowBadge> badges;
  final bool muted;
  final DateTime? updatedAt;
  final String updatedBy;
  final DateTime nowCairo;
  final bool selectionActive;
  final bool selected;
  final bool selectionDisabled;
  final bool canShare;
  final bool shareDisabled;
  final bool canDuplicate;
  final bool deleteDisabled;
  final String? deleteTooltip;
  final Widget? visibilityButton;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<bool?>? onToggleSelected;
  final VoidCallback? onEdit;
  final VoidCallback? onShare;
  final VoidCallback? onDuplicate;
  final VoidCallback? onDelete;

  const ScheduleCompactRowData({
    required this.id,
    required this.title,
    required this.scheduleText,
    required this.placeOrStageText,
    required this.badges,
    required this.muted,
    required this.updatedAt,
    required this.updatedBy,
    required this.nowCairo,
    required this.selectionActive,
    required this.selected,
    required this.selectionDisabled,
    required this.canShare,
    required this.shareDisabled,
    required this.canDuplicate,
    required this.deleteDisabled,
    this.deleteTooltip,
    required this.visibilityButton,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleSelected,
    required this.onEdit,
    required this.onShare,
    required this.onDuplicate,
    required this.onDelete,
  });
}

/// Desktop (`>= 980px`) single-row compact table for `liturgies` and `meetings`.
class ScheduleCompactTable extends StatelessWidget {
  final String collectionName;
  final bool selectionActive;
  final List<ScheduleCompactRowData> rows;

  const ScheduleCompactTable({
    super.key,
    required this.collectionName,
    required this.selectionActive,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final placeHeaderKey = collectionName == 'meetings' ? 'tableColStagePlace' : 'tableColPlace';
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: Material(
        key: ValueKey('admin-compact-table-$collectionName'),
        color: pal.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: pal.ornament.withValues(alpha: 0.4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TableHeaderRow(
              selectionActive: selectionActive,
              placeHeaderLabel: context.tr(placeHeaderKey),
            ),
            for (final row in rows) ...[
              const Divider(height: 1),
              _ScheduleCompactRow(row: row),
            ],
          ],
        ),
      ),
    );
  }
}

class _TableHeaderRow extends StatelessWidget {
  final bool selectionActive;
  final String placeHeaderLabel;

  const _TableHeaderRow({
    required this.selectionActive,
    required this.placeHeaderLabel,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final style = TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: pal.muted);
    return Container(
      color: pal.surfaceAlt,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          if (selectionActive) const SizedBox(width: 48),
          Expanded(flex: 4, child: Text(context.tr('tableColTitle'), style: style, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 12),
          Expanded(flex: 3, child: Text(context.tr('tableColSchedule'), style: style, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Text(placeHeaderLabel, style: style, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (!selectionActive) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 240,
              child: Text(
                context.tr('tableColActions'),
                style: style,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ScheduleCompactRow extends StatelessWidget {
  final ScheduleCompactRowData row;

  const _ScheduleCompactRow({required this.row});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final bg = row.muted ? pal.surfaceAlt.withValues(alpha: 0.7) : pal.surface;
    return Material(
      key: ValueKey(row.id),
      color: bg,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (row.selectionActive)
              BulkRowCheckbox(
                key: ValueKey('select-${row.id}'),
                value: row.selected,
                semanticLabel: context.tr('selectItemLabel', {'n': row.title}),
                onChanged: row.selectionDisabled ? null : row.onToggleSelected,
              ),
            Expanded(
              child: InkWell(
                onTap: row.onTap,
                onLongPress: row.onLongPress,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 4, child: _TitleCell(row: row)),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: Text(
                          row.scheduleText.isEmpty ? '—' : row.scheduleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: row.muted ? pal.muted : pal.ink),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: Text(
                          row.placeOrStageText.isEmpty ? '—' : row.placeOrStageText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: pal.muted),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!row.selectionActive) ...[
              const SizedBox(width: 8),
              _CompactRowActions(row: row),
            ],
          ],
        ),
      ),
    );
  }
}

class _TitleCell extends StatelessWidget {
  final ScheduleCompactRowData row;

  const _TitleCell({required this.row});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Column(
      key: ValueKey('title-cell-${row.id}'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final maxBadgeWidth = (constraints.maxWidth * 0.55).clamp(0.0, constraints.maxWidth);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    row.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: row.muted ? pal.muted : pal.ink,
                    ),
                  ),
                ),
                if (row.badges.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    key: ValueKey('badges-${row.id}'),
                    constraints: BoxConstraints(maxWidth: maxBadgeWidth),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 2,
                      children: [
                        for (final badge in row.badges)
                          _CompactBadgePill(badge: badge, maxWidth: maxBadgeWidth),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        AdminFreshnessStamp(
          key: ValueKey('stamp-${row.id}'),
          updatedAt: row.updatedAt,
          updatedBy: row.updatedBy,
          nowCairo: row.nowCairo,
          showStaleBadge: false,
          maxLines: 1,
        ),
      ],
    );
  }
}

class _CompactBadgePill extends StatelessWidget {
  final CompactRowBadge badge;
  final double maxWidth;

  const _CompactBadgePill({required this.badge, required this.maxWidth});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: pal.pillDecoration(badge.color, radius: 8, bordered: true),
        child: Text(
          badge.text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: pal.pillForeground(badge.color), fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _CompactRowActions extends StatelessWidget {
  final ScheduleCompactRowData row;

  const _CompactRowActions({required this.row});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final btnStyle = IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    final deleteColor = row.deleteDisabled ? Theme.of(context).disabledColor : pal.alert;
    return SizedBox(
      width: 240,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('edit-${row.id}'),
            tooltip: context.tr('editItem'),
            style: btnStyle,
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: row.onEdit,
          ),
          if (row.visibilityButton != null) row.visibilityButton!,
          if (row.canShare)
            IconButton(
              key: ValueKey('copy-wa-${row.id}'),
              tooltip: context.tr('copyWhatsApp'),
              style: btnStyle,
              icon: const Icon(Icons.share_outlined, size: 20),
              onPressed: row.shareDisabled ? null : row.onShare,
            ),
          if (row.canDuplicate)
            IconButton(
              key: ValueKey('duplicate-${row.id}'),
              tooltip: context.tr('duplicate'),
              style: btnStyle,
              icon: const Icon(Icons.copy_outlined, size: 20),
              onPressed: row.onDuplicate,
            ),
          IconButton(
            key: ValueKey('delete-${row.id}'),
            tooltip: row.deleteTooltip ?? context.tr('delete'),
            style: btnStyle,
            icon: Icon(Icons.delete_outline, size: 20, color: deleteColor),
            onPressed: row.deleteDisabled ? null : row.onDelete,
          ),
        ],
      ),
    );
  }
}
