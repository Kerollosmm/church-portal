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
    test('generates complete 13-row Coptic Pascha sequence across Egypt spring DST boundary', () {
      final start = CairoTime.at(2027, 4, 25, 4); // Palm Sunday (before Apr 30 spring DST)
      final end = CairoTime.at(2027, 5, 1, 22); // Bright Saturday (after Apr 30 spring DST)
      final rows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: start, endsAt: end, placeAr: 'الكنيسة الكبرى'));

      expect(rows, hasLength(13));
      expect(
        {
          'palmSunday': (rows[0].nameAr, rows[0].date),
          'generalFuneral': (rows[1].nameAr, rows[1].date),
          'monMorning': rows[2].nameAr.contains('البصخة الصباحية'),
          'monEvening': rows[3].nameAr.contains('البصخة المسائية'),
          'lakkan': (rows[8].nameAr.contains('صلاة اللقان'), rows[8].date),
          'thursday': (rows[9].nameAr, rows[9].date),
          'friday': (rows[10].nameAr, rows[10].date),
          'abuGhalamsees': (rows[11].nameAr.contains('أبو غلمسيس'), rows[11].date),
          'easterEve': (rows[12].nameAr, rows[12].date),
        },
        {
          'palmSunday': ('أحد الشعانين', CairoTime.at(2027, 4, 25)),
          'generalFuneral': ('الجناز العام', CairoTime.at(2027, 4, 25)),
          'monMorning': true,
          'monEvening': true,
          'lakkan': (true, CairoTime.at(2027, 4, 29)),
          'thursday': ('خميس العهد', CairoTime.at(2027, 4, 29)),
          'friday': ('الجمعة العظيمة', CairoTime.at(2027, 4, 30)),
          'abuGhalamsees': (true, CairoTime.at(2027, 5, 1)),
          'easterEve': ('قداس عيد القيامة', CairoTime.at(2027, 5, 1)),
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
          'orders': [for (var i = 1; i <= 13; i++) i * 10],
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

void _registerKiahkAndJonahTests() {
  group('buildKiahkVigilsTemplate', () {
    test('generates paired Saturday-night vigils and Sunday dawn liturgies across Cairo range', () {
      final rows = buildKiahkVigilsTemplate(SeasonTemplateConfig(
        startsAt: CairoTime.at(2026, 12, 10),
        endsAt: CairoTime.at(2027, 1, 6),
        placeAr: 'الكنيسة الكبرى',
      ));
      // Saturdays in [2026-12-10, 2027-01-06]: Dec 12, Dec 19, Dec 26, Jan 2 -> 4 pairs = 8 rows.
      expect(
        {
          'count': rows.length,
          'firstPair': [(rows[0].nameAr, rows[0].date, rows[0].type), (rows[1].nameAr, rows[1].date, rows[1].type)],
          'lastPair': [(rows[6].nameAr, rows[6].date), (rows[7].nameAr, rows[7].date)],
          'validation': validateSeasonProgram(rows),
        },
        {
          'count': 8,
          'firstPair': [
            ('سهرات تسبحة كيهك', CairoTime.at(2026, 12, 12), 'praise'),
            ('قداس فجر الأحد', CairoTime.at(2026, 12, 13), 'mass'),
          ],
          'lastPair': [
            ('سهرات تسبحة كيهك', CairoTime.at(2027, 1, 2)),
            ('قداس فجر الأحد', CairoTime.at(2027, 1, 3)),
          ],
          'validation': null,
        },
      );
    });

    test('returns empty list when range has no Saturday or is inverted', () {
      final noSat = buildKiahkVigilsTemplate(SeasonTemplateConfig(
        startsAt: CairoTime.at(2026, 12, 14), // Monday
        endsAt: CairoTime.at(2026, 12, 16), // Wednesday
      ));
      final inverted = buildKiahkVigilsTemplate(SeasonTemplateConfig(
        startsAt: CairoTime.at(2026, 12, 20),
        endsAt: CairoTime.at(2026, 12, 10),
      ));
      expect((noSat.isEmpty, inverted.isEmpty), (true, true));
    });
  });

  group('buildJonahFastTemplate', () {
    test('generates Mon-Wed afternoon liturgies and Thu Passover anchored in Cairo time', () {
      final rows = buildJonahFastTemplate(SeasonTemplateConfig(
        startsAt: CairoTime.at(2027, 2, 22, 6), // Monday
        endsAt: CairoTime.at(2027, 2, 25, 18), // Thursday
      ));
      expect(
        {
          'count': rows.length,
          'lateCount': rows.where((r) => r.nameAr.contains('قداسات متأخرة')).length,
          'passover': (rows.last.nameAr.contains('قداس فصح يونان'), rows.last.date),
          'dates': [for (final r in rows) r.date],
          'validation': validateSeasonProgram(rows),
        },
        {
          'count': 4,
          'lateCount': 3,
          'passover': (true, CairoTime.at(2027, 2, 25)),
          'dates': [
            CairoTime.at(2027, 2, 22),
            CairoTime.at(2027, 2, 23),
            CairoTime.at(2027, 2, 24),
            CairoTime.at(2027, 2, 25),
          ],
          'validation': null,
        },
      );
    });
  });

  group('template registry lookup', () {
    test('maps holy_week, kiahk, and jonah_fast to primary templates and revivals to null', () {
      expect(
        {
          'holy_week': primaryTemplateForSeasonKey('holy_week')?.kind,
          'kiahk': primaryTemplateForSeasonKey('kiahk')?.kind,
          'jonah_fast': primaryTemplateForSeasonKey('jonah_fast')?.kind,
          'revival_moses': primaryTemplateForSeasonKey('revival_moses'),
          'kiahkSecondary': secondaryTemplatesForSeasonKey('kiahk').map((s) => s.seasonKey).toList(),
        },
        {
          'holy_week': SeasonScheduleTemplateKind.holyWeek,
          'kiahk': SeasonScheduleTemplateKind.kiahk,
          'jonah_fast': SeasonScheduleTemplateKind.jonahFast,
          'revival_moses': null,
          'kiahkSecondary': ['holy_week', 'jonah_fast'],
        },
      );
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
  _registerKiahkAndJonahTests();
  _registerRevivalBulkTests();
  _registerApplyDraftsTests();
  _registerBatchAndValidationTests();
}
