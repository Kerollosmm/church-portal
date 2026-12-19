import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('normalizeSeasonHm & isValidSeasonHm', () {
    test('normalises single-digit hours and Arabic-Indic digits', () {
      expect(normalizeSeasonHm('7:00'), '07:00');
      expect(normalizeSeasonHm('٦:٣٠'), '06:30');
      expect(normalizeSeasonHm(' ١٨:٣٠ '), '18:30');
      expect(isValidSeasonHm('7:05'), isTrue);
      expect(isValidSeasonHm('٢١:٠٠'), isTrue);
      expect(isValidSeasonHm('25:00'), isFalse);
      expect(isValidSeasonHm('abc'), isFalse);
    });
  });

  group('buildHolyWeekTemplate', () {
    test('generates canonical 10-row Coptic Holy Week sequence inside [startsAt, endsAt]', () {
      final start = CairoTime.at(2027, 4, 25, 4); // Palm Sunday
      final end = CairoTime.at(2027, 5, 1, 22); // Bright Saturday
      final rows = buildHolyWeekTemplate(startsAt: start, endsAt: end, placeAr: 'الكنيسة الكبرى');

      expect(rows, hasLength(10));
      expect(rows.first.nameAr, 'أحد الشعانين');
      expect(rows.first.date, CairoTime.at(2027, 4, 25));
      expect(rows[1].nameAr, contains('البصخة الصباحية'));
      expect(rows[2].nameAr, contains('البصخة المسائية'));
      expect(rows[7].nameAr, 'خميس العهد');
      expect(rows[7].date, CairoTime.at(2027, 4, 29));
      expect(rows[8].nameAr, 'الجمعة العظيمة');
      expect(rows[8].date, CairoTime.at(2027, 4, 30));
      expect(rows[9].nameAr, 'سبت النور');
      expect(rows[9].date, CairoTime.at(2027, 5, 1));
      for (var i = 0; i < rows.length; i++) {
        expect(rows[i].order, (i + 1) * 10);
        expect(rows[i].placeAr, 'الكنيسة الكبرى');
        expect(rows[i].date!.isBefore(CairoTime.at(2027, 4, 25)), isFalse);
        expect(rows[i].date!.isAfter(CairoTime.at(2027, 5, 1)), isFalse);
      }
      expect(validateSeasonProgram(rows), isNull);
    });

    test('clamps dates to endsAt when season window is shorter than 7 days', () {
      final start = CairoTime.at(2027, 4, 25);
      final end = CairoTime.at(2027, 4, 28);
      final rows = buildHolyWeekTemplate(startsAt: start, endsAt: end);
      for (final r in rows) {
        expect(r.date!.isAfter(end), isFalse);
      }
    });
  });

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

      expect(res.capped, isFalse);
      expect(res.items, hasLength(10));
      expect(res.items.first.date, CairoTime.at(2027, 6, 1));
      expect(res.items.last.date, CairoTime.at(2027, 6, 10));
      expect(res.items.first.start, '18:30');
      expect(res.items.first.end, '21:00');
      expect(res.items.first.placeAr, 'الكنيسة الكبرى');
      expect(res.items.first.speakerAr, isEmpty);
      expect(res.items.first.topicAr, isEmpty);
    });

    test('caps generation at 31 days and sets capped = true', () {
      final res = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: CairoTime.at(2027, 1, 1),
        endsAt: CairoTime.at(2027, 2, 15),
        startTime: '18:30',
      ));

      expect(res.capped, isTrue);
      expect(res.items, hasLength(maxBulkRevivalDays));
    });

    test('returns empty list when endsAt is before startsAt', () {
      final res = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: CairoTime.at(2027, 6, 10),
        endsAt: CairoTime.at(2027, 6, 1),
        startTime: '18:30',
      ));
      expect(res.items, isEmpty);
      expect(res.capped, isFalse);
    });
  });

  group('applyScheduleDrafts & buildSeasonProgramBatch', () {
    test('append preserves existing rows and replace overwrites them with sequential order', () {
      final existing = [
        SeasonPrayerDraft(uid: 'e1', docId: 'd1', nameAr: 'قداس قديم', date: CairoTime.at(2027, 4, 24), start: '08:00', order: 10),
      ];
      final generated = [
        SeasonPrayerDraft(uid: 'g1', nameAr: 'بصخة ١', date: CairoTime.at(2027, 4, 25), start: '18:00'),
        SeasonPrayerDraft(uid: 'g2', nameAr: 'بصخة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00'),
      ];

      final appended = applyScheduleDrafts(existing, generated, ScheduleApplyMode.append);
      expect(appended.map((e) => e.nameAr).toList(), ['قداس قديم', 'بصخة ١', 'بصخة ٢']);
      expect(appended.map((e) => e.order).toList(), [10, 20, 30]);

      final replaced = applyScheduleDrafts(existing, generated, ScheduleApplyMode.replace);
      expect(replaced.map((e) => e.nameAr).toList(), ['بصخة ١', 'بصخة ٢']);
      expect(replaced.map((e) => e.order).toList(), [10, 20]);
    });

    test('buildSeasonProgramBatch plans creates, updates, reorders, and deletes with zero orphans', () {
      final d1 = SeasonPrayerDraft(uid: 'u1', docId: 'l1', nameAr: 'صلاة ١', date: CairoTime.at(2027, 4, 25), start: '09:00', order: 10);
      final d2 = SeasonPrayerDraft(uid: 'u2', docId: 'l2', nameAr: 'صلاة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00', order: 20);
      final d3 = SeasonPrayerDraft(uid: 'u3', nameAr: 'صلاة جديدة', date: CairoTime.at(2027, 4, 27), start: '19:00', speakerAr: 'أبونا يوحنا', topicAr: 'التوبة');

      // Delete l1, keep l2 with edited topic (now order 10), add new d3 (order 20).
      final plan = buildSeasonProgramBatch(
        initial: [d1, d2],
        current: [d2.copyWith(topicAr: 'المحبة'), d3],
        seasonKey: 'revival_moses',
        idPrefix: 'sp_s1',
      );

      expect(plan.deletes, [('liturgies', 'l1')]);
      expect(plan.updates.keys, containsAll([('liturgies', 'l2'), ('liturgies', 'sp_s1_1')]));
      expect(plan.updates[('liturgies', 'l2')]!['order'], 10);
      expect(plan.updates[('liturgies', 'l2')]!['topicAr'], 'المحبة');
      final created = plan.updates[('liturgies', 'sp_s1_1')]!;
      expect(created['seasonKey'], 'revival_moses');
      expect(created['speakerAr'], 'أبونا يوحنا');
      expect(created['visible'], isTrue);
      expect(created['deletedAt'], isNull);
      expect(created['replacesDay'], isFalse);
      expect(plan.committed.map((e) => e.docId).toList(), ['l2', 'sp_s1_1']);
      expect(hasSeasonProgramChanges(plan.committed, plan.committed), isFalse);
    });

    test('validateSeasonProgram catches empty title and invalid times', () {
      expect(validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: '', date: CairoTime.at(2027, 4, 25), start: '18:00')])?.errorKey, 'spErrTitle');
      expect(validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', start: '18:00')])?.errorKey, 'spErrDate');
      expect(validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', date: CairoTime.at(2027, 4, 25), start: '99:00')])?.errorKey, 'spErrStart');
      expect(validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', date: CairoTime.at(2027, 4, 25), start: '18:00', end: '18:00')])?.errorKey, 'spErrEnd');
    });
  });
}
