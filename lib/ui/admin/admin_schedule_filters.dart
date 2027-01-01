import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/cairo_time.dart';
import '../../domain/models.dart' show parseDate;

/// Viewport width breakpoint (logical pixels) above which the desktop compact
/// single-row table toggle and layout are enabled for schedule collections.
const double kAdminCompactTableBreakpoint = 980;

/// Domain filter pills for `/admin` `liturgies` in Arabic Coptic week order
/// (Sunday through Saturday) plus Vespers (`type == 'vespers'`).
enum LiturgyScheduleFilter {
  all,
  sunday,
  monday,
  tuesday,
  wednesday,
  thursday,
  friday,
  saturday,
  vespers;

  /// ISO weekday number (`1` Monday .. `7` Sunday) for weekday pills, or `null`
  /// for [all] and [vespers].
  int? get isoWeekday => switch (this) {
        LiturgyScheduleFilter.sunday => DateTime.sunday,
        LiturgyScheduleFilter.monday => DateTime.monday,
        LiturgyScheduleFilter.tuesday => DateTime.tuesday,
        LiturgyScheduleFilter.wednesday => DateTime.wednesday,
        LiturgyScheduleFilter.thursday => DateTime.thursday,
        LiturgyScheduleFilter.friday => DateTime.friday,
        LiturgyScheduleFilter.saturday => DateTime.saturday,
        LiturgyScheduleFilter.all || LiturgyScheduleFilter.vespers => null,
      };
}

/// 3-group stage filter pills for `/admin` `meetings`.
enum MeetingStageGroupFilter {
  all,
  sundaySchool,
  youth,
  general;

  static const Set<String> _sundaySchoolStages = {
    'angels',
    'primary',
    'preparatory',
    'secondary',
  };

  static const Set<String> _youthStages = {
    'youth',
    'university',
    'graduates',
  };

  static const Set<String> _generalStages = {
    'family',
    'men',
    'women',
    'elderly',
  };

  /// Stage enum values belonging to this group (empty for [all]).
  Set<String> get stages => switch (this) {
        MeetingStageGroupFilter.all => const <String>{},
        MeetingStageGroupFilter.sundaySchool => _sundaySchoolStages,
        MeetingStageGroupFilter.youth => _youthStages,
        MeetingStageGroupFilter.general => _generalStages,
      };
}

/// Display density mode for `liturgies` and `meetings` on desktop (`>= 980px`).
enum ScheduleViewMode { cards, compactTable }

/// Returns `true` when [data] satisfies [filter] for a `liturgies` document.
bool matchesLiturgyScheduleFilter(
  Map<String, dynamic> data,
  LiturgyScheduleFilter filter,
) {
  if (filter == LiturgyScheduleFilter.all) return true;
  if (filter == LiturgyScheduleFilter.vespers) {
    return data['type']?.toString() == 'vespers';
  }
  final target = filter.isoWeekday;
  if (target == null) return true;
  final rawWeekday = data['weekday'];
  final weekday = rawWeekday is int ? rawWeekday : (rawWeekday is num ? rawWeekday.toInt() : null);
  if (weekday == target) return true;
  final oneOffDate = parseDate(data['date']);
  if (oneOffDate == null) return false;
  return CairoTime.calendarDate(oneOffDate).weekday == target;
}

/// Returns `true` when [data] satisfies [filter] for a `meetings` document.
bool matchesMeetingStageGroupFilter(
  Map<String, dynamic> data,
  MeetingStageGroupFilter filter,
) {
  if (filter == MeetingStageGroupFilter.all) return true;
  final stage = data['stage']?.toString() ?? '';
  return filter.stages.contains(stage);
}

/// Returns `true` when [data] satisfies the active schedule domain filter for
/// [collectionName] (`liturgies` or `meetings`), or `true` for other collections.
bool matchesScheduleDomainFilter(
  String collectionName,
  Map<String, dynamic> data, {
  LiturgyScheduleFilter liturgyFilter = LiturgyScheduleFilter.all,
  MeetingStageGroupFilter meetingStageFilter = MeetingStageGroupFilter.all,
}) =>
    switch (collectionName) {
      'liturgies' => matchesLiturgyScheduleFilter(data, liturgyFilter),
      'meetings' => matchesMeetingStageGroupFilter(data, meetingStageFilter),
      _ => true,
    };

/// Pre-filled `DocEditor` defaults when tapping Add on `liturgies` under an
/// active [filter] pill.
Map<String, Object?> liturgyAddDefaults(LiturgyScheduleFilter filter) {
  if (filter == LiturgyScheduleFilter.vespers) {
    return const <String, Object?>{'type': 'vespers'};
  }
  final wd = filter.isoWeekday;
  if (wd != null) return <String, Object?>{'weekday': wd};
  return const <String, Object?>{};
}

/// Admin-only localization strings for schedule filter pills and compact table
/// mode (kept in a sibling file to preserve `admin_strings.dart` CodeScene score).
const Map<String, List<String>> adminScheduleFilterStrings = {
  'liturgyFilter_all': ['الكل', 'All'],
  'liturgyFilter_sunday': ['الأحد', 'Sunday'],
  'liturgyFilter_monday': ['الإثنين', 'Monday'],
  'liturgyFilter_tuesday': ['الثلاثاء', 'Tuesday'],
  'liturgyFilter_wednesday': ['الأربعاء', 'Wednesday'],
  'liturgyFilter_thursday': ['الخميس', 'Thursday'],
  'liturgyFilter_friday': ['الجمعة', 'Friday'],
  'liturgyFilter_saturday': ['السبت', 'Saturday'],
  'liturgyFilter_vespers': ['العشيات', 'Vespers'],
  'meetingStageGroup_all': ['الكل', 'All'],
  'meetingStageGroup_sundaySchool': ['مدارس الأحد', 'Sunday School'],
  'meetingStageGroup_youth': ['شباب', 'Youth'],
  'meetingStageGroup_general': ['اجتماعات عامة', 'General Meetings'],
  'viewModeCards': ['بطاقات', 'Cards'],
  'viewModeCompactTable': ['جدول مضغوط', 'Compact table'],
  'tableColTitle': ['الاسم', 'Title'],
  'tableColSchedule': ['اليوم والوقت', 'Day & time'],
  'tableColPlace': ['المكان', 'Place'],
  'tableColStagePlace': ['المرحلة / القاعة', 'Stage / hall'],
  'tableColActions': ['إجراءات', 'Actions'],
  'editItem': ['تعديل', 'Edit'],
};

/// Single-line horizontally scrollable row of `liturgies` weekday/vespers pills.
class LiturgyFilterStrip extends StatelessWidget {
  final LiturgyScheduleFilter selected;
  final ValueChanged<LiturgyScheduleFilter> onSelected;

  const LiturgyFilterStrip({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        key: const Key('liturgy-filter-strip'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in LiturgyScheduleFilter.values) ...[
              if (filter != LiturgyScheduleFilter.all) const SizedBox(width: 6),
              _ScheduleFilterPill(
                chipKey: ValueKey('liturgyFilter-${filter.name}'),
                label: context.tr('liturgyFilter_${filter.name}'),
                selected: selected == filter,
                onSelected: () => onSelected(filter),
              ),
            ],
          ],
        ),
      );
}

/// Single-line horizontally scrollable row of 4 `meetings` stage-group pills.
class MeetingStageFilterStrip extends StatelessWidget {
  final MeetingStageGroupFilter selected;
  final ValueChanged<MeetingStageGroupFilter> onSelected;

  const MeetingStageFilterStrip({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        key: const Key('meeting-stage-filter-strip'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final group in MeetingStageGroupFilter.values) ...[
              if (group != MeetingStageGroupFilter.all) const SizedBox(width: 6),
              _ScheduleFilterPill(
                chipKey: ValueKey('meetingStageFilter-${group.name}'),
                label: context.tr('meetingStageGroup_${group.name}'),
                selected: selected == group,
                onSelected: () => onSelected(group),
              ),
            ],
          ],
        ),
      );
}

class _ScheduleFilterPill extends StatelessWidget {
  final Key chipKey;
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  const _ScheduleFilterPill({
    required this.chipKey,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => ChoiceChip(
        key: chipKey,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        showCheckmark: false,
        selected: selected,
        labelStyle: TextStyle(color: selected ? context.pal.onBar : context.pal.primary),
        label: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28),
          child: Text(label, textAlign: TextAlign.center, maxLines: 1, softWrap: false),
        ),
        onSelected: (_) => onSelected(),
      );
}

/// Desktop (`>= 980px`) view-mode toggle switching between card grid and
/// single-row compact table on `liturgies` and `meetings`.
class ScheduleViewModeToggle extends StatelessWidget {
  final ScheduleViewMode mode;
  final ValueChanged<ScheduleViewMode> onChanged;

  const ScheduleViewModeToggle({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Row(
        key: const Key('schedule-view-toggle'),
        mainAxisSize: MainAxisSize.min,
        children: [
          _ModeButton(
            buttonKey: const Key('view-mode-cards'),
            icon: Icons.grid_view_rounded,
            label: context.tr('viewModeCards'),
            selected: mode == ScheduleViewMode.cards,
            onPressed: () => onChanged(ScheduleViewMode.cards),
          ),
          const SizedBox(width: 4),
          _ModeButton(
            buttonKey: const Key('view-mode-table'),
            icon: Icons.table_rows_outlined,
            label: context.tr('viewModeCompactTable'),
            selected: mode == ScheduleViewMode.compactTable,
            onPressed: () => onChanged(ScheduleViewMode.compactTable),
          ),
        ],
      );
}

class _ModeButton extends StatelessWidget {
  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  const _ModeButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      backgroundColor: selected ? pal.primary : pal.surface,
      foregroundColor: selected ? pal.onBar : pal.primary,
      side: BorderSide(color: selected ? pal.primary : pal.ornament.withValues(alpha: 0.5)),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: OutlinedButton.icon(
        key: buttonKey,
        style: style,
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label, maxLines: 1, softWrap: false),
      ),
    );
  }
}
