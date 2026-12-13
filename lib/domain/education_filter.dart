import 'models.dart';
import 'schedule.dart' show isWithinValidityDates;

const stageOrder = [
  'angels', 'primary', 'preparatory', 'secondary', //
  'youth', 'university', 'graduates', //
  'family', 'men', 'women', 'elderly',
];

const stageLabels = <String, List<String>>{
  'angels': ['الملائكة (حضانة وروضة)', 'Angels (kindergarten)'],
  'primary': ['ابتدائي', 'Primary'],
  'preparatory': ['إعدادي', 'Preparatory'],
  'secondary': ['ثانوي', 'Secondary'],
  'youth': ['الشباب', 'Youth'],
  'university': ['الجامعيون', 'University'],
  'graduates': ['الخريجون', 'Graduates'],
  'family': ['الأسرة', 'Family'],
  'men': ['الرجال', 'Men'],
  'women': ['السيدات', 'Women'],
  'elderly': ['كبار السن', 'Elderly'],
};

class EducationStageGroup {
  final String key;
  final List<String> stages;
  final String labelAr;
  final String labelEn;

  const EducationStageGroup({
    required this.key,
    required this.stages,
    required this.labelAr,
    required this.labelEn,
  });
}

const educationStageGroups = <EducationStageGroup>[
  EducationStageGroup(
    key: 'sundaySchool',
    stages: ['angels', 'primary', 'preparatory', 'secondary'],
    labelAr: 'مدارس الأحد',
    labelEn: 'Sunday school',
  ),
  EducationStageGroup(
    key: 'youthGraduates',
    stages: ['youth', 'university', 'graduates'],
    labelAr: 'الشباب والجامعة والخريجون',
    labelEn: 'Youth, university & graduates',
  ),
  EducationStageGroup(
    key: 'specialMeetings',
    stages: ['family', 'men', 'women', 'elderly'],
    labelAr: 'اجتماعات خاصة',
    labelEn: 'Special meetings',
  ),
];

abstract final class EducationFilterKeys {
  static const all = 'all';
  static const today = 'today';
  static const otherStages = 'otherStages';
}

/// Index of the stage group (Sunday school / youth / special meetings) a
/// meeting [stage] belongs to, or -1 for other stages. Detail pages use it
/// to suggest related meetings from the same group first.
int meetingGroupOf(String stage) =>
    educationStageGroups.indexWhere((g) => g.stages.contains(stage));

class EducationSection {
  final String key;
  final String labelAr;
  final String labelEn;
  final bool isOther;
  final List<Meeting> meetings;

  const EducationSection({
    required this.key,
    required this.labelAr,
    required this.labelEn,
    required this.meetings,
    this.isOther = false,
  });
}

class EducationFilterResult {
  /// Non-`all` filter keys currently available (non-empty stage groups, plus
  /// `today` when any active meeting matches `todayWeekday`).
  final List<String> availableFilters;

  /// Effective selected filter (`all` when the requested filter is no longer
  /// available or fewer than two filter options exist).
  final String activeFilter;

  /// Visible sections after applying [activeFilter].
  final List<EducationSection> sections;

  const EducationFilterResult({
    required this.availableFilters,
    required this.activeFilter,
    required this.sections,
  });

  bool get showFilterBar => availableFilters.length >= 2;
}

bool isMeetingCurrent(Meeting meeting, DateTime cairoDay) =>
    meeting.weekday == null || isWithinValidityDates(meeting.validFrom, meeting.validUntil, cairoDay);

List<Meeting> sortEducationMeetings(Iterable<Meeting> meetings) {
  final sorted = meetings.toList();
  sorted.sort(_compareMeetings);
  return sorted;
}

EducationFilterResult filterEducationMeetings(
  Iterable<Meeting> activeMeetings, {
  required int todayWeekday,
  String selectedFilter = EducationFilterKeys.all,
}) {
  final sorted = sortEducationMeetings(activeMeetings);
  final available = _availableFiltersFor(sorted, todayWeekday);
  final active = _resolveActiveFilter(selectedFilter, available);
  final filtered = active == EducationFilterKeys.today
      ? sorted.where((m) => m.weekday == todayWeekday).toList()
      : sorted;
  final sections = _buildSections(filtered, active);
  return EducationFilterResult(
    availableFilters: available,
    activeFilter: active,
    sections: sections,
  );
}

int _stageRank(String stage) {
  final index = stageOrder.indexOf(stage);
  return index < 0 ? stageOrder.length : index;
}

int _compareMeetings(Meeting a, Meeting b) {
  final stageCmp = _stageRank(a.stage).compareTo(_stageRank(b.stage));
  if (stageCmp != 0) return stageCmp;
  final orderCmp = a.order.compareTo(b.order);
  return orderCmp != 0 ? orderCmp : a.start.compareTo(b.start);
}

List<String> _availableFiltersFor(List<Meeting> sorted, int todayWeekday) {
  final filters = <String>[];
  for (final group in educationStageGroups) {
    if (sorted.any((m) => group.stages.contains(m.stage))) {
      filters.add(group.key);
    }
  }
  if (sorted.any((m) => m.weekday == todayWeekday)) {
    filters.add(EducationFilterKeys.today);
  }
  return filters;
}

String _resolveActiveFilter(String selected, List<String> available) {
  if (available.length < 2) return EducationFilterKeys.all;
  return available.contains(selected) ? selected : EducationFilterKeys.all;
}

List<EducationSection> _buildSections(List<Meeting> meetings, String activeFilter) {
  final sections = educationStageGroups
      .map((group) => _groupSection(group, meetings, activeFilter))
      .whereType<EducationSection>()
      .toList();
  final other = _otherStagesSection(meetings, activeFilter);
  if (other != null) sections.add(other);
  return sections;
}

EducationSection? _groupSection(
  EducationStageGroup group,
  List<Meeting> meetings,
  String activeFilter,
) {
  if (_isGroupExcluded(group.key, activeFilter)) return null;
  final items = meetings.where((m) => group.stages.contains(m.stage)).toList();
  if (items.isEmpty) return null;
  return EducationSection(
    key: group.key,
    labelAr: group.labelAr,
    labelEn: group.labelEn,
    meetings: items,
  );
}

EducationSection? _otherStagesSection(List<Meeting> meetings, String activeFilter) {
  if (!_includesOtherStages(activeFilter)) return null;
  final other = meetings.where((m) => !stageOrder.contains(m.stage)).toList();
  if (other.isEmpty) return null;
  return EducationSection(
    key: EducationFilterKeys.otherStages,
    labelAr: '',
    labelEn: '',
    isOther: true,
    meetings: other,
  );
}

bool _includesOtherStages(String activeFilter) =>
    activeFilter == EducationFilterKeys.all || activeFilter == EducationFilterKeys.today;

bool _isGroupExcluded(String groupKey, String activeFilter) =>
    !_includesOtherStages(activeFilter) && activeFilter != groupKey;
