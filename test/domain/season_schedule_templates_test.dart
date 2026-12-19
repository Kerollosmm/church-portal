import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void _registerTimeNormalizationTests() {
  group('normalizeSeasonHm & isValidSeasonHm', () {
    test('normalises single-digit hours and Arabic-Indic digits', () {
      expect(
        [normalizeSeasonHm('7:00'), normalizeSeasonHm('٦:٣٠'), normalizeSeasonHm(' ١٨:٣٠ ')],
        ['07:00', '06:30', '18:30'],
      );
      expect(
        [isValidSeasonHm('7:05'), isValidSeasonHm('٢١:٠٠'), isValidSeasonHm('25:00'), isValidSeasonHm('abc')],
        [true, true, false, false],
      );
    });
  });
}

void _registerHolyWeekTests() {
  group('buildHolyWeekTemplate', () {
    test('generates canonical 10-row Coptic Holy Week sequence inside [startsAt, endsAt]', () {
      final start = CairoTime.at(2027, 4, 25, 4); // Palm Sunday
      final end = CairoTime.at(2027, 5, 1, 22); // Bright Saturday
      final rows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: start, endsAt: end, placeAr: 'الكنيسة الكبرى'));

      expect(rows, hasLength(10));
      expect(
        {
          'first': (rows.first.nameAr, rows.first.date),
          'monMorning': rows[1].nameAr.contains('البصخة الصباحية'),
          'monEvening': rows[2].nameAr.contains('البصخة المسائية'),
          'thursday': (rows[7].nameAr, rows[7].date),
          'friday': (rows[8].nameAr, rows[8].date),
          'saturday': (rows[9].nameAr, rows[9].date),
        },
        {
          'first': ('أحد الشعانين', CairoTime.at(2027, 4, 25)),
          'monMorning': true,
          'monEvening': true,
          'thursday': ('خميس العهد', CairoTime.at(2027, 4, 29)),
          'friday': ('الجمعة العظيمة', CairoTime.at(2027, 4, 30)),
          'saturday': ('سبت النور', CairoTime.at(2027, 5, 1)),
        },
      );
      expect(
        {
          'orders': [for (final r in rows) r.order],
          'places': rows.map((r) => r.placeAr).toSet(),
          'inWindow': rows.every((r) => !r.date!.isBefore(CairoTime.at(2027, 4, 25)) && !r.date!.isAfter(CairoTime.at(2027, 5, 1))),
          'validation': validateSeasonProgram(rows),
        },
        {
          'orders': [10, 20, 30, 40, 50, 60, 70, 80, 90, 100],
          'places': {'الكنيسة الكبرى'},
          'inWindow': true,
          'validation': null,
        },
      );
    });

    test('clamps dates to endsAt when season window is shorter than 7 days', () {
      final start = CairoTime.at(2027, 4, 25);
      final end = CairoTime.at(2027, 4, 28);
      final rows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: start, endsAt: end));
      expect(rows.every((r) => !r.date!.isAfter(end)), isTrue);
    });
  });
}

void _registerRevivalBulkTests() {
  group('buildRevivalBulkSchedule', () {
    test('generates 1 editable row per day across a 10-day Revival range', () {
      final res = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: CairoTime.at(2027, 6, 1, 18),
        endsAt: CairoTime.at(2027, 6, 10, 22),
        startTime: '18:30',
        endTime: '21:00',
        placeAr: 'الكنيسة الكبرى',
        serviceType: 'vespers',
      ));

      expect(
        {
          'capped': res.capped,
          'count': res.items.length,
          'firstDate': res.items.first.date,
          'lastDate': res.items.last.date,
          'start': res.items.first.start,
          'end': res.items.first.end,
          'placeAr': res.items.first.placeAr,
          'speakerAr': res.items.first.speakerAr,
          'topicAr': res.items.first.topicAr,
        },
        {
          'capped': false,
          'count': 10,
          'firstDate': CairoTime.at(2027, 6, 1),
          'lastDate': CairoTime.at(2027, 6, 10),
          'start': '18:30',
          'end': '21:00',
          'placeAr': 'الكنيسة الكبرى',
          'speakerAr': '',
          'topicAr': '',
        },
      );
    });

    test('caps generation at 31 days and sets capped = true', () {
      final res = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: CairoTime.at(2027, 1, 1),
        endsAt: CairoTime.at(2027, 2, 15),
        startTime: '18:30',
      ));

      expect((res.capped, res.items.length), (true, maxBulkRevivalDays));
    });

    test('returns empty list when endsAt is before startsAt', () {
      final res = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: CairoTime.at(2027, 6, 10),
        endsAt: CairoTime.at(2027, 6, 1),
        startTime: '18:30',
      ));
      expect((res.items.isEmpty, res.capped), (true, false));
    });
  });
}

void _registerApplyDraftsTests() {
  group('applyScheduleDrafts', () {
    test('append preserves existing rows and replace overwrites them with sequential order', () {
      final existing = [
        SeasonPrayerDraft(uid: 'e1', docId: 'd1', nameAr: 'قداس قديم', date: CairoTime.at(2027, 4, 24), start: '08:00', order: 10),
      ];
      final generated = [
        SeasonPrayerDraft(uid: 'g1', nameAr: 'بصخة ١', date: CairoTime.at(2027, 4, 25), start: '18:00'),
        SeasonPrayerDraft(uid: 'g2', nameAr: 'بصخة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00'),
      ];

      final appended = applyScheduleDrafts(existing, generated, ScheduleApplyMode.append);
      final replaced = applyScheduleDrafts(existing, generated, ScheduleApplyMode.replace);
      expect(
        {'names': appended.map((e) => e.nameAr).toList(), 'orders': appended.map((e) => e.order).toList()},
        {'names': ['قداس قديم', 'بصخة ١', 'بصخة ٢'], 'orders': [10, 20, 30]},
      );
      expect(
        {'names': replaced.map((e) => e.nameAr).toList(), 'orders': replaced.map((e) => e.order).toList()},
        {'names': ['بصخة ١', 'بصخة ٢'], 'orders': [10, 20]},
      );
    });
  });
}

void _registerBatchAndValidationTests() {
  group('buildSeasonProgramBatch & validateSeasonProgram', () {
    test('buildSeasonProgramBatch plans creates, updates, reorders, and deletes with zero orphans', () {
      final d1 = SeasonPrayerDraft(uid: 'u1', docId: 'l1', nameAr: 'صلاة ١', date: CairoTime.at(2027, 4, 25), start: '09:00', order: 10);
      final d2 = SeasonPrayerDraft(uid: 'u2', docId: 'l2', nameAr: 'صلاة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00', order: 20);
      final d3 = SeasonPrayerDraft(uid: 'u3', nameAr: 'صلاة جديدة', date: CairoTime.at(2027, 4, 27), start: '19:00', speakerAr: 'أبونا يوحنا', topicAr: 'التوبة');

      final plan = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [d1, d2],
        current: [d2.withPatch(const SeasonPrayerPatch(topicAr: 'المحبة')), d3],
        seasonKey: 'revival_moses',
        idPrefix: 'sp_s1',
      ));

      final created = plan.updates[('liturgies', 'sp_s1_1')]!;
      expect(
        {
          'deletes': plan.deletes,
          'updateKeys': plan.updates.keys.toSet(),
          'l2Order': plan.updates[('liturgies', 'l2')]!['order'],
          'l2Topic': plan.updates[('liturgies', 'l2')]!['topicAr'],
          'committedIds': plan.committed.map((e) => e.docId).toList(),
          'noChangesAfterCommit': !hasSeasonProgramChanges(plan.committed, plan.committed),
        },
        {
          'deletes': [('liturgies', 'l1')],
          'updateKeys': {('liturgies', 'l2'), ('liturgies', 'sp_s1_1')},
          'l2Order': 10,
          'l2Topic': 'المحبة',
          'committedIds': ['l2', 'sp_s1_1'],
          'noChangesAfterCommit': true,
        },
      );
      expect(
        {
          'seasonKey': created['seasonKey'],
          'speakerAr': created['speakerAr'],
          'visible': created['visible'],
          'deletedAt': created['deletedAt'],
          'replacesDay': created['replacesDay'],
        },
        {
          'seasonKey': 'revival_moses',
          'speakerAr': 'أبونا يوحنا',
          'visible': true,
          'deletedAt': null,
          'replacesDay': false,
        },
      );
    });

    test('validateSeasonProgram catches empty title and invalid times', () {
      final errors = [
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: '', date: CairoTime.at(2027, 4, 25), start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', date: CairoTime.at(2027, 4, 25), start: '99:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', date: CairoTime.at(2027, 4, 25), start: '18:00', end: '18:00')])?.errorKey,
      ];
      expect(errors, ['spErrTitle', 'spErrDate', 'spErrStart', 'spErrEnd']);
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerTimeNormalizationTests();
  _registerHolyWeekTests();
  _registerRevivalBulkTests();
  _registerApplyDraftsTests();
  _registerBatchAndValidationTests();
}
