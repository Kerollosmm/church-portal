import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/education_filter.dart';
import 'package:church_portal/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

Meeting _meeting({
  required String id,
  required String stage,
  int? weekday = 5,
  int order = 0,
  String start = '18:00',
  DateTime? validFrom,
  DateTime? validUntil,
}) =>
    Meeting(
      id: id,
      stage: stage,
      nameAr: 'اجتماع $id',
      nameEn: 'Meeting $id',
      weekday: weekday,
      order: order,
      start: start,
      validFrom: validFrom,
      validUntil: validUntil,
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('meetingGroupOf & sorting', () {
    test('maps known stages to groups 0..2 and unknown stages to -1', () {
      expect(meetingGroupOf('angels'), 0);
      expect(meetingGroupOf('secondary'), 0);
      expect(meetingGroupOf('youth'), 1);
      expect(meetingGroupOf('graduates'), 1);
      expect(meetingGroupOf('family'), 2);
      expect(meetingGroupOf('elderly'), 2);
      expect(meetingGroupOf('custom_stage'), -1);
    });

    test('sorts by stageOrder, then order, then start, with custom stages last', () {
      final sorted = sortEducationMeetings([
        _meeting(id: 'custom', stage: 'choir_prep', order: 1, start: '09:00'),
        _meeting(id: 'fam', stage: 'family', order: 1, start: '19:00'),
        _meeting(id: 'p_late', stage: 'primary', order: 1, start: '11:00'),
        _meeting(id: 'p_early', stage: 'primary', order: 1, start: '09:00'),
        _meeting(id: 'p_first', stage: 'primary', order: 0, start: '12:00'),
        _meeting(id: 'angels', stage: 'angels', order: 5, start: '10:00'),
      ]);

      expect(sorted.map((m) => m.id).toList(), [
        'angels',
        'p_first',
        'p_early',
        'p_late',
        'fam',
        'custom',
      ]);
    });
  });

  group('filterEducationMeetings', () {
    final sampleMeetings = [
      _meeting(id: 'ss1', stage: 'primary', weekday: 5, start: '10:00'),
      _meeting(id: 'yg1', stage: 'youth', weekday: 4, start: '19:00'),
      _meeting(id: 'sp1', stage: 'family', weekday: 5, start: '20:00'),
    ];

    test('computes available chips for non-empty groups and adds today when matched', () {
      final withToday = filterEducationMeetings(sampleMeetings, todayWeekday: 5);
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

      final withoutToday = filterEducationMeetings(sampleMeetings, todayWeekday: 1);
      expect(withoutToday.showFilterBar, isTrue);
      expect(withoutToday.availableFilters, [
        'sundaySchool',
        'youthGraduates',
        'specialMeetings',
      ]);
    });

    test('filters to a single stage group when selected', () {
      final res = filterEducationMeetings(
        sampleMeetings,
        todayWeekday: 5,
        selectedFilter: 'youthGraduates',
      );
      expect(res.activeFilter, 'youthGraduates');
      expect(res.sections.map((s) => s.key).toList(), ['youthGraduates']);
      expect(res.sections.single.meetings.map((m) => m.id).toList(), ['yg1']);
    });

    test('filters to meetings held on todayWeekday across groups', () {
      final res = filterEducationMeetings(
        sampleMeetings,
        todayWeekday: 5,
        selectedFilter: EducationFilterKeys.today,
      );
      expect(res.activeFilter, EducationFilterKeys.today);
      expect(res.sections.map((s) => s.key).toList(), ['sundaySchool', 'specialMeetings']);
      expect(
        res.sections.expand((s) => s.meetings).map((m) => m.id).toList(),
        ['ss1', 'sp1'],
      );
    });

    test('falls back to all when selected filter has no matching meetings', () {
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
    });

    test('hides filter bar when fewer than two filter options exist', () {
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
    });

    test('keeps custom stages under otherStages for all and today, hides for specific group', () {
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
    });
  });

  group('isMeetingCurrent', () {
    test('respects validity window for weekly meetings and keeps undated meetings current', () {
      final day = CairoTime.at(2026, 12, 11, 12 * 60);
      final valid = _meeting(
        id: 'v1',
        stage: 'youth',
        weekday: 5,
        validFrom: DateTime.utc(2026, 12, 1),
        validUntil: DateTime.utc(2026, 12, 31),
      );
      final expired = _meeting(
        id: 'v2',
        stage: 'youth',
        weekday: 5,
        validUntil: DateTime.utc(2026, 12, 10),
      );
      final noWeekday = _meeting(
        id: 'v3',
        stage: 'youth',
        weekday: null,
        validUntil: DateTime.utc(2026, 1, 1),
      );

      expect(isMeetingCurrent(valid, day), isTrue);
      expect(isMeetingCurrent(expired, day), isFalse);
      expect(isMeetingCurrent(noWeekday, day), isTrue);
    });
  });
}
