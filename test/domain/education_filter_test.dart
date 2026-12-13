import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/education_filter.dart';
import 'package:church_portal/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

Meeting _meeting({
  required String id,
  required String stage,
  int? weekday = 5,
  String start = '18:00',
}) =>
    Meeting(
      id: id,
      stage: stage,
      nameAr: 'اجتماع $id',
      nameEn: 'Meeting $id',
      weekday: weekday,
      start: start,
    );

Meeting _orderedMeeting(String id, String stage, int order, String start) => Meeting(
      id: id,
      stage: stage,
      nameAr: 'اجتماع $id',
      nameEn: 'Meeting $id',
      weekday: 5,
      order: order,
      start: start,
    );

Meeting _datedMeeting({
  required String id,
  int? weekday = 5,
  DateTime? validFrom,
  DateTime? validUntil,
}) =>
    Meeting(
      id: id,
      stage: 'youth',
      nameAr: 'اجتماع $id',
      nameEn: 'Meeting $id',
      weekday: weekday,
      start: '18:00',
      validFrom: validFrom,
      validUntil: validUntil,
    );

final _sampleMeetings = [
  _meeting(id: 'ss1', stage: 'primary', weekday: 5, start: '10:00'),
  _meeting(id: 'yg1', stage: 'youth', weekday: 4, start: '19:00'),
  _meeting(id: 'sp1', stage: 'family', weekday: 5, start: '20:00'),
];

void main() {
  setUpAll(CairoTime.ensureInitialized);
  group('meetingGroupOf & sorting', _registerSortingTests);
  group('filterEducationMeetings', _registerFilterTests);
  group('isMeetingCurrent', _registerValidityTests);
}

void _registerSortingTests() {
  test('maps known stages to groups 0..2 and unknown stages to -1', _testMeetingGroupOf);
  test(
    'sorts by stageOrder, then order, then start, with custom stages last',
    _testSortEducationMeetings,
  );
}

void _testMeetingGroupOf() {
  expect(meetingGroupOf('angels'), 0);
  expect(meetingGroupOf('secondary'), 0);
  expect(meetingGroupOf('youth'), 1);
  expect(meetingGroupOf('graduates'), 1);
  expect(meetingGroupOf('family'), 2);
  expect(meetingGroupOf('elderly'), 2);
  expect(meetingGroupOf('custom_stage'), -1);
}

void _testSortEducationMeetings() {
  final sorted = sortEducationMeetings([
    _orderedMeeting('custom', 'choir_prep', 1, '09:00'),
    _orderedMeeting('fam', 'family', 1, '19:00'),
    _orderedMeeting('p_late', 'primary', 1, '11:00'),
    _orderedMeeting('p_early', 'primary', 1, '09:00'),
    _orderedMeeting('p_first', 'primary', 0, '12:00'),
    _orderedMeeting('angels', 'angels', 5, '10:00'),
  ]);

  expect(sorted.map((m) => m.id).toList(), [
    'angels',
    'p_first',
    'p_early',
    'p_late',
    'fam',
    'custom',
  ]);
}

void _registerFilterTests() {
  test('computes available chips for non-empty groups and adds today when matched', _testAvailableChips);
  test('filters to a single stage group when selected', _testSingleStageGroup);
  test('filters to meetings held on todayWeekday across groups', _testTodayAcrossGroups);
  test('falls back to all when selected filter has no matching meetings', _testFallbackToAll);
  test('hides filter bar when fewer than two filter options exist', _testHideFilterBar);
  test(
    'keeps custom stages under otherStages for all and today, hides for specific group',
    _testCustomStages,
  );
}

void _testAvailableChips() {
  final withToday = filterEducationMeetings(_sampleMeetings, todayWeekday: 5);
  expect(withToday.showFilterBar, isTrue);
  expect(withToday.activeFilter, EducationFilterKeys.all);
  expect(withToday.availableFilters, [
    'sundaySchool',
    'youthGraduates',
    'specialMeetings',
    EducationFilterKeys.today,
  ]);
  expect(withToday.sections.map((s) => s.key).toList(), [
    'sundaySchool',
    'youthGraduates',
    'specialMeetings',
  ]);

  final withoutToday = filterEducationMeetings(_sampleMeetings, todayWeekday: 1);
  expect(withoutToday.showFilterBar, isTrue);
  expect(withoutToday.availableFilters, [
    'sundaySchool',
    'youthGraduates',
    'specialMeetings',
  ]);
}

void _testSingleStageGroup() {
  final res = filterEducationMeetings(
    _sampleMeetings,
    todayWeekday: 5,
    selectedFilter: 'youthGraduates',
  );
  expect(res.activeFilter, 'youthGraduates');
  expect(res.sections.map((s) => s.key).toList(), ['youthGraduates']);
  expect(res.sections.single.meetings.map((m) => m.id).toList(), ['yg1']);
}

void _testTodayAcrossGroups() {
  final res = filterEducationMeetings(
    _sampleMeetings,
    todayWeekday: 5,
    selectedFilter: EducationFilterKeys.today,
  );
  expect(res.activeFilter, EducationFilterKeys.today);
  expect(res.sections.map((s) => s.key).toList(), ['sundaySchool', 'specialMeetings']);
  expect(
    res.sections.expand((s) => s.meetings).map((m) => m.id).toList(),
    ['ss1', 'sp1'],
  );
}

void _testFallbackToAll() {
  final updated = [
    _meeting(id: 'ss1', stage: 'primary', weekday: 5),
    _meeting(id: 'sp1', stage: 'family', weekday: 4),
  ];
  final res = filterEducationMeetings(
    updated,
    todayWeekday: 5,
    selectedFilter: 'youthGraduates',
  );
  expect(res.activeFilter, EducationFilterKeys.all);
  expect(res.sections.map((s) => s.key).toList(), ['sundaySchool', 'specialMeetings']);
}

void _testHideFilterBar() {
  final singleGroupNoToday = [
    _meeting(id: 'ss1', stage: 'primary', weekday: 5),
    _meeting(id: 'ss2', stage: 'secondary', weekday: 6),
  ];
  final res = filterEducationMeetings(
    singleGroupNoToday,
    todayWeekday: 1,
    selectedFilter: 'sundaySchool',
  );
  expect(res.availableFilters, ['sundaySchool']);
  expect(res.showFilterBar, isFalse);
  expect(res.activeFilter, EducationFilterKeys.all);
  expect(res.sections.single.meetings.length, 2);
}

void _testCustomStages() {
  final withCustom = [
    _meeting(id: 'ss1', stage: 'primary', weekday: 4),
    _meeting(id: 'yg1', stage: 'youth', weekday: 5),
    _meeting(id: 'custom1', stage: 'deacons_kids', weekday: 5),
  ];

  final allRes = filterEducationMeetings(withCustom, todayWeekday: 5);
  expect(allRes.sections.map((s) => s.key).toList(), [
    'sundaySchool',
    'youthGraduates',
    EducationFilterKeys.otherStages,
  ]);
  expect(allRes.sections.last.isOther, isTrue);
  expect(allRes.sections.last.meetings.single.id, 'custom1');

  final todayRes = filterEducationMeetings(
    withCustom,
    todayWeekday: 5,
    selectedFilter: EducationFilterKeys.today,
  );
  expect(todayRes.sections.map((s) => s.key).toList(), [
    'youthGraduates',
    EducationFilterKeys.otherStages,
  ]);
  expect(todayRes.sections.last.meetings.single.id, 'custom1');

  final groupRes = filterEducationMeetings(
    withCustom,
    todayWeekday: 5,
    selectedFilter: 'sundaySchool',
  );
  expect(groupRes.sections.map((s) => s.key).toList(), ['sundaySchool']);
}

void _registerValidityTests() {
  test(
    'respects validity window for weekly meetings and keeps undated meetings current',
    _testValidityWindow,
  );
}

void _testValidityWindow() {
  final day = CairoTime.at(2026, 12, 11, 12 * 60);
  final valid = _datedMeeting(
    id: 'v1',
    validFrom: DateTime.utc(2026, 12, 1),
    validUntil: DateTime.utc(2026, 12, 31),
  );
  final expired = _datedMeeting(
    id: 'v2',
    validUntil: DateTime.utc(2026, 12, 10),
  );
  final noWeekday = _datedMeeting(
    id: 'v3',
    weekday: null,
    validUntil: DateTime.utc(2026, 1, 1),
  );

  expect(isMeetingCurrent(valid, day), isTrue);
  expect(isMeetingCurrent(expired, day), isFalse);
  expect(isMeetingCurrent(noWeekday, day), isTrue);
}
