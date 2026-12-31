import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_schedule.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/validators/admin_doc_validator.dart';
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

void _testLegacySundayStartHolyWeek() {
  // Matches seed.json holy-week-2027 (Palm Sunday Apr 25 -> Bright Saturday May 1).
  final start = DateTime.utc(2027, 4, 24, 22, 0); // 2027-04-25 00:00+02:00 Cairo (Sunday)
  final end = CairoTime.at(2027, 5, 1, 18 * 60);
  final rows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: start, endsAt: end));

  expect(rows, hasLength(14));
  expect(
    {
      'palmSunday': (rows[0].nameAr, rows[0].date),
      'generalFuneral': (rows[1].nameAr, rows[1].date),
      'thursday': (rows[9].nameAr, rows[9].date),
      'friday': (rows[10].nameAr, rows[10].date),
      'abuGhalamsees': (rows[11].nameAr, rows[11].date, rows[11].start, rows[11].end),
      'brightSatMass': (rows[12].nameAr, rows[12].date, rows[12].start, rows[12].end),
      'easterEve': (rows[13].nameAr, rows[13].date, rows[13].start, rows[13].end),
      'validation': validateSeasonProgram(rows),
    },
    {
      'palmSunday': ('أحد الشعانين', CairoTime.at(2027, 4, 25)),
      'generalFuneral': ('الجناز العام', CairoTime.at(2027, 4, 25)),
      'thursday': ('خميس العهد', CairoTime.at(2027, 4, 29)),
      'friday': ('الجمعة العظيمة', CairoTime.at(2027, 4, 30)),
      'abuGhalamsees': ('سبت النور — أبو غلمسيس', CairoTime.at(2027, 5, 1), '00:00', '04:00'),
      'brightSatMass': ('قداس سبت النور', CairoTime.at(2027, 5, 1), '04:00', '06:00'),
      'easterEve': ('قداس عيد القيامة', CairoTime.at(2027, 5, 1), '19:00', '00:30'),
      'validation': null,
    },
  );
}

void _registerHolyWeekTests() {
  group('buildHolyWeekTemplate', () {
    test('generates complete 15-row Coptic Pascha sequence across Egypt spring DST boundary', () {
      final start = CairoTime.at(2027, 4, 24, 4); // Lazarus Saturday (before Apr 30 spring DST)
      final end = CairoTime.at(2027, 5, 1, 22); // Bright Saturday (after Apr 30 spring DST)
      final rows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: start, endsAt: end, placeAr: 'الكنيسة الكبرى'));

      expect(rows, hasLength(15));
      expect(
        {
          'lazarusSat': (rows[0].nameAr, rows[0].type, rows[0].date),
          'palmSunday': (rows[1].nameAr, rows[1].date),
          'generalFuneral': (rows[2].nameAr, rows[2].date),
          'monMorning': rows[3].nameAr.contains('البصخة الصباحية'),
          'monEvening': rows[4].nameAr.contains('البصخة المسائية'),
          'lakkan': (rows[9].nameAr.contains('صلاة اللقان'), rows[9].date),
          'thursday': (rows[10].nameAr, rows[10].date),
          'friday': (rows[11].nameAr, rows[11].date),
          'abuGhalamsees': (rows[12].nameAr, rows[12].type, rows[12].date, rows[12].start, rows[12].end),
          'brightSatMass': (rows[13].nameAr, rows[13].type, rows[13].date, rows[13].start, rows[13].end),
          'easterEve': (rows[14].nameAr, rows[14].type, rows[14].date, rows[14].start, rows[14].end),
        },
        {
          'lazarusSat': ('سبت لعازر', 'mass', CairoTime.at(2027, 4, 24)),
          'palmSunday': ('أحد الشعانين', CairoTime.at(2027, 4, 25)),
          'generalFuneral': ('الجناز العام', CairoTime.at(2027, 4, 25)),
          'monMorning': true,
          'monEvening': true,
          'lakkan': (true, CairoTime.at(2027, 4, 29)),
          'thursday': ('خميس العهد', CairoTime.at(2027, 4, 29)),
          'friday': ('الجمعة العظيمة', CairoTime.at(2027, 4, 30)),
          'abuGhalamsees': ('سبت النور — أبو غلمسيس', 'praise', CairoTime.at(2027, 5, 1), '00:00', '04:00'),
          'brightSatMass': ('قداس سبت النور', 'mass', CairoTime.at(2027, 5, 1), '04:00', '06:00'),
          'easterEve': ('قداس عيد القيامة', 'mass', CairoTime.at(2027, 5, 1), '19:00', '00:30'),
        },
      );
      expect(
        {
          'orders': [for (final r in rows) r.order],
          'places': rows.map((r) => r.placeAr).toSet(),
          'inWindow': rows.every((r) => !r.date!.isBefore(CairoTime.at(2027, 4, 24)) && !r.date!.isAfter(CairoTime.at(2027, 5, 1))),
          'validation': validateSeasonProgram(rows),
        },
        {
          'orders': [for (var i = 1; i <= 15; i++) i * 10],
          'places': {'الكنيسة الكبرى'},
          'inWindow': true,
          'validation': null,
        },
      );
    });

    test('clamps dates to endsAt when season window is shorter than 8 days', () {
      final start = CairoTime.at(2027, 4, 24);
      final end = CairoTime.at(2027, 4, 28);
      final rows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: start, endsAt: end));
      expect(rows.every((r) => !r.date!.isAfter(end)), isTrue);
    });

    test('preserves liturgical day alignment for legacy Sunday-start Holy Week windows', _testLegacySundayStartHolyWeek);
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
    test('maps holy_week, kiahk, jonah_fast, and marian to primary templates and generic revivals to null', () {
      expect(
        {
          'holy_week': primaryTemplateForSeasonKey('holy_week')?.kind,
          'kiahk': primaryTemplateForSeasonKey('kiahk')?.kind,
          'jonah_fast': primaryTemplateForSeasonKey('jonah_fast')?.kind,
          'marian': primaryTemplateForSeasonKey('marian')?.kind,
          'marianBtn': primaryTemplateForSeasonKey('marian')?.buttonKey,
          'revival_moses': primaryTemplateForSeasonKey('revival_moses'),
          'kiahkSecondary': secondaryTemplatesForSeasonKey('kiahk').map((s) => s.seasonKey).toList(),
        },
        {
          'holy_week': SeasonScheduleTemplateKind.holyWeek,
          'kiahk': SeasonScheduleTemplateKind.kiahk,
          'jonah_fast': SeasonScheduleTemplateKind.jonahFast,
          'marian': SeasonScheduleTemplateKind.marianRevival,
          'marianBtn': 'sp-marian-btn',
          'revival_moses': null,
          'kiahkSecondary': ['holy_week', 'jonah_fast', 'marian'],
        },
      );
    });
  });
}

void _registerMarianAndDynamicAnchorTests() {
  group('buildMarianRevivalTemplate', () {
    test('generates 15 evening revivals (1-15 Mesra) with Western numerals plus Assumption liturgy (16 Mesra)', () {
      final rows = buildMarianRevivalTemplate(SeasonTemplateConfig(
        fallbackAnchor: CairoTime.at(2027, 7, 15),
        placeAr: 'الكنيسة الكبرى',
      ));
      expect(rows, hasLength(16));
      expect(
        {
          'first': (rows.first.type, rows.first.nameAr, rows.first.date, rows.first.start, rows.first.end),
          'day15': (rows[14].type, rows[14].nameAr, rows[14].date),
          'assumption': (rows.last.type, rows.last.nameAr, rows.last.date, rows.last.start, rows.last.end),
          'vespersCount': rows.where((r) => r.type == 'vespers').length,
          'massCount': rows.where((r) => r.type == 'mass').length,
          'places': rows.map((r) => r.placeAr).toSet(),
          'validation': validateSeasonProgram(rows),
        },
        {
          'first': ('vespers', 'نهضة صوم السيدة العذراء — اليوم 1', CairoTime.at(2027, 8, 7), '18:30', '21:00'),
          'day15': ('vespers', 'نهضة صوم السيدة العذراء — اليوم 15', CairoTime.at(2027, 8, 21)),
          'assumption': ('mass', 'قداس عيد صعود جسد السيدة العذراء', CairoTime.at(2027, 8, 22), '07:00', '10:00'),
          'vespersCount': 15,
          'massCount': 1,
          'places': {'الكنيسة الكبرى'},
          'validation': null,
        },
      );
    });

    test('respects explicit startsAt/endsAt overrides and inverted range guard', () {
      final custom = buildMarianRevivalTemplate(SeasonTemplateConfig(
        startsAt: CairoTime.at(2028, 8, 7),
        endsAt: CairoTime.at(2028, 8, 15),
      ));
      final inv = buildMarianRevivalTemplate(SeasonTemplateConfig(
        startsAt: CairoTime.at(2028, 8, 22),
        endsAt: CairoTime.at(2028, 8, 7),
      ));
      expect((custom.length, custom.every((r) => !r.date!.isAfter(CairoTime.at(2028, 8, 15))), inv.isEmpty), (16, true, true));
    });
  });

  group('dynamic multi-year liturgical fallback derivation', () {
    test('derives upcoming Holy Week and Jonah Fast dates for 2026, 2027, 2028 and rolls over after season ends', () {
      expect(
        {
          'hw2026': buildHolyWeekTemplate(HolyWeekConfig(fallbackAnchor: CairoTime.at(2026, 3, 1))).first.date,
          'hw2026LastDay': buildHolyWeekTemplate(HolyWeekConfig(fallbackAnchor: CairoTime.at(2026, 4, 11))).first.date,
          'hw2026Rollover': buildHolyWeekTemplate(HolyWeekConfig(fallbackAnchor: CairoTime.at(2026, 4, 12))).first.date,
          'hw2027': buildHolyWeekTemplate(HolyWeekConfig(fallbackAnchor: CairoTime.at(2027, 1, 15))).first.date,
          'hw2027Rollover': buildHolyWeekTemplate(HolyWeekConfig(fallbackAnchor: CairoTime.at(2027, 5, 2))).first.date,
          'hw2028': buildHolyWeekTemplate(HolyWeekConfig(fallbackAnchor: CairoTime.at(2028, 2, 1))).first.date,
          'jf2026': buildJonahFastTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2026, 1, 10))).first.date,
          'jf2026Rollover': buildJonahFastTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2026, 2, 6))).first.date,
          'jf2027': buildJonahFastTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2027, 2, 25))).first.date,
          'jf2027Rollover': buildJonahFastTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2027, 2, 26))).first.date,
        },
        {
          'hw2026': CairoTime.at(2026, 4, 4), // Easter 2026-04-12 minus 8
          'hw2026LastDay': CairoTime.at(2026, 4, 4),
          'hw2026Rollover': CairoTime.at(2027, 4, 24), // Easter 2027-05-02 minus 8
          'hw2027': CairoTime.at(2027, 4, 24),
          'hw2027Rollover': CairoTime.at(2028, 4, 8), // Easter 2028-04-16 minus 8
          'hw2028': CairoTime.at(2028, 4, 8),
          'jf2026': CairoTime.at(2026, 2, 2), // Easter 2026-04-12 minus 69
          'jf2026Rollover': CairoTime.at(2027, 2, 22), // Easter 2027-05-02 minus 69
          'jf2027': CairoTime.at(2027, 2, 22),
          'jf2027Rollover': CairoTime.at(2028, 2, 7), // Easter 2028-04-16 minus 69
        },
      );
    });

    test('derives upcoming Kiahk (leap & non-leap Coptic years) and St. Mary Revival dates with post-end rollover', () {
      // Coptic 1743 (1 Kiahk = 2026-12-10, 28 Kiahk = 2027-01-06; first Sat = 2026-12-12)
      // Coptic 1744 (leap year after 1743: 1 Kiahk = 2027-12-11, 28 Kiahk = 2028-01-07; first Sat = 2027-12-11)
      // Coptic 1745 (1 Kiahk = 2028-12-10, 28 Kiahk = 2029-01-06; first Sat = 2028-12-16)
      expect(
        {
          'kiahk1743': buildKiahkVigilsTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2026, 10, 1))).first.date,
          'kiahk1743Rollover': buildKiahkVigilsTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2027, 1, 7))).first.date,
          'kiahk1744': buildKiahkVigilsTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2027, 11, 1))).first.date,
          'kiahk1744Rollover': buildKiahkVigilsTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2028, 1, 8))).first.date,
          'marian2027': buildMarianRevivalTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2027, 8, 22))).first.date,
          'marian2027Rollover': buildMarianRevivalTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2027, 8, 23))).first.date,
          'marian2028': buildMarianRevivalTemplate(SeasonTemplateConfig(fallbackAnchor: CairoTime.at(2028, 3, 1))).first.date,
        },
        {
          'kiahk1743': CairoTime.at(2026, 12, 12),
          'kiahk1743Rollover': CairoTime.at(2027, 12, 11),
          'kiahk1744': CairoTime.at(2027, 12, 11),
          'kiahk1744Rollover': CairoTime.at(2028, 12, 16),
          'marian2027': CairoTime.at(2027, 8, 7),
          'marian2027Rollover': CairoTime.at(2028, 8, 7),
          'marian2028': CairoTime.at(2028, 8, 7),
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
    test('buildSeasonProgramBatch plans creates, updates, reorders, and soft-deletes with zero hard deletes', () {
      final d1 = SeasonPrayerDraft(uid: 'u1', docId: 'l1', nameAr: 'صلاة ١', date: CairoTime.at(2027, 4, 25), start: '09:00', order: 10);
      final d2 = SeasonPrayerDraft(uid: 'u2', docId: 'l2', nameAr: 'صلاة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00', order: 20);
      final d3 = SeasonPrayerDraft(uid: 'u3', nameAr: 'صلاة جديدة', date: CairoTime.at(2027, 4, 27), start: '19:00', speakerAr: 'أبونا يوحنا', topicAr: 'التوبة');
      final deletedAt = DateTime.utc(2027, 4, 20, 12);

      final plan = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [d1, d2],
        current: [d2.withPatch(const SeasonPrayerPatch(topicAr: 'المحبة')), d3],
        seasonKey: 'revival_moses',
        idPrefix: 'sp_s1',
        deletedAt: deletedAt,
      ));

      final created = plan.updates[('liturgies', 'sp_s1_1')]!;
      final softDeleted = plan.updates[('liturgies', 'l1')]!;
      expect(
        {
          'deletes': plan.deletes,
          'updateKeys': plan.updates.keys.toSet(),
          'l1SoftDelete': softDeleted,
          'l2Order': plan.updates[('liturgies', 'l2')]!['order'],
          'l2Topic': plan.updates[('liturgies', 'l2')]!['topicAr'],
          'committedIds': plan.committed.map((e) => e.docId).toList(),
          'noChangesAfterCommit': !hasSeasonProgramChanges(plan.committed, plan.committed),
        },
        {
          'deletes': const <(String, String)>[],
          'updateKeys': {('liturgies', 'l1'), ('liturgies', 'l2'), ('liturgies', 'sp_s1_1')},
          'l1SoftDelete': {'deletedAt': deletedAt},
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

    test('buildSeasonProgramBatch emits minimal patches for unchanged moved rows, rollbackUpdates, and skips unchanged rows on same key', () {
      final d1 = SeasonPrayerDraft(uid: 'u1', docId: 'l1', nameAr: 'صلاة ١', date: CairoTime.at(2027, 4, 25), start: '09:00', order: 10);
      final d2 = SeasonPrayerDraft(uid: 'u2', docId: 'l2', nameAr: 'صلاة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00', order: 20);
      final d3 = SeasonPrayerDraft(uid: 'u3', docId: 'l3', nameAr: 'صلاة ٣', date: CairoTime.at(2027, 4, 27), start: '19:00', order: 30);
      final dReordered = SeasonPrayerDraft(uid: 'u5', docId: 'l5', nameAr: 'صلاة ٥', date: CairoTime.at(2027, 4, 29), start: '21:00', order: 99);
      final d4 = SeasonPrayerDraft(uid: 'u4', nameAr: 'صلاة مضافة', date: CairoTime.at(2027, 4, 28), start: '20:00');
      final deletedAt = DateTime.utc(2027, 4, 20, 12);

      final rekeyPlan = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [d1, d2, d3, dReordered],
        current: [d1, d2.withPatch(const SeasonPrayerPatch(nameAr: 'صلاة ٢ معدلة')), dReordered, d4],
        seasonKey: 'apostles',
        previousSeasonKey: 'fast',
        idPrefix: 'sp_s1',
        deletedAt: deletedAt,
      ));

      expect(rekeyPlan.deletes, isEmpty);
      expect(rekeyPlan.updates.keys.toSet(), {
        ('liturgies', 'l1'),
        ('liturgies', 'l2'),
        ('liturgies', 'l3'),
        ('liturgies', 'l5'),
        ('liturgies', 'sp_s1_3'),
      });
      // Unchanged content & unchanged order -> seasonKey only (never overwrites concurrent edits).
      expect(rekeyPlan.updates[('liturgies', 'l1')], {'seasonKey': 'apostles'});
      // Unchanged content & changed order (99 -> 30) -> seasonKey and order only.
      expect(rekeyPlan.updates[('liturgies', 'l5')], {'seasonKey': 'apostles', 'order': 30});
      // Edited row -> full payload with updated fields.
      expect(rekeyPlan.updates[('liturgies', 'l2')]!['seasonKey'], 'apostles');
      expect(rekeyPlan.updates[('liturgies', 'l2')]!['nameAr'], 'صلاة ٢ معدلة');
      // Soft-deleted row & newly created row.
      expect(rekeyPlan.updates[('liturgies', 'l3')], {'deletedAt': deletedAt});
      expect(rekeyPlan.updates[('liturgies', 'sp_s1_3')]!['seasonKey'], 'apostles');
      expect(rekeyPlan.updates[('liturgies', 'sp_s1_3')]!['replacesDay'], isFalse);

      // Rollback updates restore moved rows to previousSeasonKey, un-delete soft-deleted rows, and soft-delete new rows.
      // Edited rows restore their original content (not just the key); order-only moves restore order.
      expect(rekeyPlan.rollbackUpdates, {
        ('liturgies', 'l1'): {'seasonKey': 'fast'},
        ('liturgies', 'l2'): d2.toFirestoreMap(const SeasonWriteContext(seasonKey: 'fast', order: 20, isCreate: false)),
        ('liturgies', 'l3'): {'deletedAt': null},
        ('liturgies', 'l5'): {'seasonKey': 'fast', 'order': 99},
        ('liturgies', 'sp_s1_3'): {'deletedAt': deletedAt},
      });
      expect(rekeyPlan.rollbackUpdates[('liturgies', 'l2')]!['nameAr'], 'صلاة ٢');

      final sameKeyPlan = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [d1, d2],
        current: [d1, d2.withPatch(const SeasonPrayerPatch(nameAr: 'صلاة ٢ معدلة'))],
        seasonKey: 'fast',
        previousSeasonKey: 'fast',
        idPrefix: 'sp_s1',
        deletedAt: deletedAt,
      ));
      expect(sameKeyPlan.updates.keys.toSet(), {('liturgies', 'l2')});
      expect(sameKeyPlan.updates[('liturgies', 'l2')]!['seasonKey'], 'fast');
      // Same-key saves still get a compensating rollback for partially committed chunks.
      expect(sameKeyPlan.rollbackUpdates, {
        ('liturgies', 'l2'): d2.toFirestoreMap(const SeasonWriteContext(seasonKey: 'fast', order: 20, isCreate: false)),
      });

      final sameKeyCreateDelete = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [d1, d2],
        current: [d1, d4],
        seasonKey: 'fast',
        idPrefix: 'sp_s1',
        deletedAt: deletedAt,
      ));
      expect(sameKeyCreateDelete.rollbackUpdates, {
        ('liturgies', 'l2'): {'deletedAt': null},
        ('liturgies', 'sp_s1_1'): {'deletedAt': deletedAt},
      });
    });

    test('detachSeasonDrafts clears docId, preserves sample provenance, and prefixes uid without double-prefixing', () {
      final orig = [
        SeasonPrayerDraft(uid: 'doc_l1', docId: 'l1', nameAr: 'بصخة', weekday: 1, start: '18:00', order: 10, sample: true),
        SeasonPrayerDraft(uid: 'tpl_hw_0', docId: 'l2', nameAr: 'قداس', date: CairoTime.at(2027, 4, 25), start: '09:00', order: 20),
      ];
      final detached = detachSeasonDrafts(orig);
      expect(detached.map((d) => d.docId).toList(), [null, null]);
      expect(detached.map((d) => d.uid).toList(), ['tpl_doc_l1', 'tpl_hw_0']);
      expect(detached.map((d) => d.nameAr).toList(), ['بصخة', 'قداس']);
      expect(detached.map((d) => d.sample).toList(), [true, false]);
      expect(detached.first.withPatch(const SeasonPrayerPatch(nameAr: 'بصخة معدّلة')).sample, isTrue);
      expect(detached.first.toFirestoreMap(const SeasonWriteContext(seasonKey: 'holy_week', order: 10, isCreate: true)).containsKey('sample'), isFalse);
      expect(orig.first.docId, 'l1');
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

void _registerCairoBoundsAndValidatorTests() {
  group('Cairo range bounds, inclusive last day, and zero gap days', () {
    List<String> ymds(List<SeasonPrayerDraft> items) => [
          for (final it in items)
            if (it.date != null)
              () {
                final c = CairoTime.calendarDate(it.date!);
                return '${c.year}-${c.month.toString().padLeft(2, '0')}-${c.day.toString().padLeft(2, '0')}';
              }(),
        ];

    test('Holy Week, Jonah, Kiahk, and Revival respect UTC-to-Cairo boundaries with zero 2027 leaks or gaps', () {
      // UTC late-night timestamps map to Cairo next calendar day (UTC+2 / UTC+3).
      final hw = buildHolyWeekTemplate(HolyWeekConfig(
        startsAt: DateTime.utc(2026, 4, 3, 22, 0), // 2026-04-04 00:00 Cairo (Lazarus Saturday)
        endsAt: DateTime.utc(2026, 4, 11, 21, 59), // 2026-04-11 23:59 Cairo (Bright Saturday)
      ));
      expect(ymds(hw).toSet(), {
        '2026-04-04', '2026-04-05', '2026-04-06', '2026-04-07', '2026-04-08', '2026-04-09', '2026-04-10', '2026-04-11',
      });
      expect(ymds(hw).any((d) => d.startsWith('2027-')), isFalse);

      final jonah = buildJonahFastTemplate(SeasonTemplateConfig(
        startsAt: DateTime.utc(2026, 2, 1, 22, 0), // 2026-02-02 00:00 Cairo
        endsAt: DateTime.utc(2026, 2, 5, 21, 59), // 2026-02-05 23:59 Cairo
      ));
      expect(ymds(jonah), ['2026-02-02', '2026-02-03', '2026-02-04', '2026-02-05']);

      final kiahk = buildKiahkVigilsTemplate(SeasonTemplateConfig(
        startsAt: DateTime.utc(2026, 12, 9, 22, 0), // 2026-12-10 Cairo
        endsAt: DateTime.utc(2026, 12, 26, 21, 59), // 2026-12-26 Cairo (Saturday, inclusive)
      ));
      expect(ymds(kiahk), ['2026-12-12', '2026-12-13', '2026-12-19', '2026-12-20', '2026-12-26']);

      // Revival across Egypt fall-back DST (last Thursday of Oct 2026: Oct 29).
      final rev = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: DateTime.utc(2026, 10, 27, 21, 0), // 2026-10-28 00:00+03:00 Cairo
        endsAt: DateTime.utc(2026, 11, 1, 21, 59), // 2026-11-01 23:59+02:00 Cairo
        startTime: '18:30',
      ));
      expect(ymds(rev.items), ['2026-10-28', '2026-10-29', '2026-10-30', '2026-10-31', '2026-11-01']);
    });

    test('inverted ranges return empty for offset templates and do not rebase drafts', () {
      final invStart = CairoTime.at(2026, 4, 12);
      final invEnd = CairoTime.at(2026, 4, 5);
      expect(buildHolyWeekTemplate(HolyWeekConfig(startsAt: invStart, endsAt: invEnd)), isEmpty);
      expect(buildJonahFastTemplate(SeasonTemplateConfig(startsAt: invStart, endsAt: invEnd)), isEmpty);
      final sample = [SeasonPrayerDraft(uid: 'a', nameAr: 'صلاة', date: CairoTime.at(2027, 4, 25))];
      expect(rebaseSeasonDraftsToWindow(sample, SeasonDateWindow(startsAt: invStart, endsAt: invEnd)).rebased, isFalse);
    });

    test('countOutOfRangeSeasonDrafts and validator match public [startsAt, endsAt) bounds', () {
      final items = [
        SeasonPrayerDraft(uid: '1', nameAr: 'أول', date: CairoTime.at(2026, 4, 5), start: '07:00'),
        SeasonPrayerDraft(uid: '2', nameAr: 'آخر', date: CairoTime.at(2026, 4, 11), start: '19:00'),
        SeasonPrayerDraft(uid: '3', nameAr: 'خارج', date: CairoTime.at(2026, 4, 12), start: '07:00'),
        const SeasonPrayerDraft(uid: '4', nameAr: 'أسبوعي', weekday: 1),
      ];
      expect(countOutOfRangeSeasonDrafts(items, CairoTime.at(2026, 4, 5), CairoTime.at(2026, 4, 11)), 2);
      expect(countOutOfRangeSeasonDrafts(items, CairoTime.at(2026, 4, 5), CairoTime.at(2026, 4, 11, 23 * 60 + 59)), 1);

      final def = collectionById('liturgies')!;
      final midnightEnd = Season(
        id: 'hw26_mid', key: 'holy_week', nameAr: 'أسبوع الآلام', nameEn: 'Holy Week',
        startsAt: CairoTime.at(2026, 4, 5), endsAt: CairoTime.at(2026, 4, 11), active: true,
      );
      final dayEnd = Season(
        id: 'hw26_eod', key: 'holy_week', nameAr: 'أسبوع الآلام', nameEn: 'Holy Week',
        startsAt: CairoTime.at(2026, 4, 5), endsAt: CairoTime.at(2026, 4, 11, 23 * 60 + 59), active: true,
      );
      final apr11Eve = Liturgy(
        id: 'p_apr11', type: 'mass', nameAr: 'قداس', nameEn: 'Mass',
        date: CairoTime.at(2026, 4, 11), start: '19:00', end: '21:00', seasonKey: 'holy_week',
      );
      final apr12Morn = Liturgy(
        id: 'p_apr12', type: 'mass', nameAr: 'قداس', nameEn: 'Mass',
        date: CairoTime.at(2026, 4, 12), start: '07:00', end: '09:00', seasonKey: 'holy_week',
      );
      final apr11Data = {'nameAr': 'قداس', 'date': CairoTime.at(2026, 4, 11), 'start': '19:00', 'seasonKey': 'holy_week'};
      final apr12Data = {'nameAr': 'قداس', 'date': CairoTime.at(2026, 4, 12), 'start': '07:00', 'seasonKey': 'holy_week'};

      // Midnight endsAt is exclusive in countOutOfRangeSeasonDrafts, admin validation, and public filtering.
      expect(validateDocument(def, apr11Data, seasons: [midnightEnd]), 'seasonalLiturgyOutsideWindow');
      expect(isSeasonActiveAt(midnightEnd, CairoTime.at(2026, 4, 11, 19 * 60)), isFalse);
      expect(seasonalSchedule([midnightEnd], [apr11Eve], now: CairoTime.at(2026, 4, 11, 10)), isEmpty);

      // End-of-day endsAt (23:59 Cairo) includes April 11 19:00 and excludes April 12 07:00 across templates, validator, & public.
      expect(validateDocument(def, apr11Data, seasons: [dayEnd]), isNull);
      expect(isSeasonActiveAt(dayEnd, CairoTime.at(2026, 4, 11, 19 * 60)), isTrue);
      expect(seasonalSchedule([dayEnd], [apr11Eve, apr12Morn], now: CairoTime.at(2026, 4, 11, 10))[dayEnd]?.map((l) => l.id), ['p_apr11']);
      expect(validateDocument(def, apr12Data, seasons: [dayEnd]), 'seasonalLiturgyOutsideWindow');
      expect(seasonalSchedule([dayEnd], [apr12Morn], now: CairoTime.at(2026, 4, 11, 10)), isEmpty);

      // Generated Holy Week template for [startsAt, endsAt=23:59] fits validator, out-of-range check, and public display.
      final hwDrafts = buildHolyWeekTemplate(HolyWeekConfig(startsAt: dayEnd.startsAt, endsAt: dayEnd.endsAt));
      expect(countOutOfRangeSeasonDrafts(hwDrafts, dayEnd.startsAt, dayEnd.endsAt), 0);
      final hwLiturgies = [
        for (var i = 0; i < hwDrafts.length; i++)
          Liturgy.fromMap('hw_$i', hwDrafts[i].toFirestoreMap(SeasonWriteContext(seasonKey: 'holy_week', order: (i + 1) * 10, isCreate: true))),
      ];
      expect(hwDrafts.every((d) => validateDocument(def, d.toFirestoreMap(const SeasonWriteContext(seasonKey: 'holy_week', order: 10, isCreate: true)), seasons: [dayEnd]) == null), isTrue);
      expect(seasonalSchedule([dayEnd], hwLiturgies, now: CairoTime.at(2026, 4, 5, 10))[dayEnd]?.length, hwDrafts.length);
    });

    test('all five builders and rebaser respect half-open midnight and April DST spring-forward endsAt bounds', () {
      final litDef = collectionById('liturgies')!;
      void expectAllValidInSeason(List<SeasonPrayerDraft> drafts, Season season) {
        expect(countOutOfRangeSeasonDrafts(drafts, season.startsAt, season.endsAt), 0);
        for (final d in drafts) {
          final map = d.toFirestoreMap(SeasonWriteContext(seasonKey: season.key, order: d.order, isCreate: true));
          expect(validateDocument(litDef, map, seasons: [season]), isNull, reason: '${season.key} ${d.nameAr} ${d.date}');
        }
      }

      // 1. Holy Week: half-open [Palm Sunday Apr 5 00:00, Easter Sunday Apr 12 00:00) -> last day Apr 11;
      //    shortened window [Apr 20 00:00, Apr 24 00:00 (01:00 EEST)) -> clamps to Apr 23.
      final hwMidnight = Season(
        id: 'hw-mid', key: 'holy_week', nameAr: 'أسبوع الآلام', nameEn: 'Holy Week',
        startsAt: CairoTime.at(2026, 4, 5).toUtc(), endsAt: CairoTime.at(2026, 4, 12).toUtc(), active: true,
      );
      final hwRows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: hwMidnight.startsAt, endsAt: hwMidnight.endsAt));
      expect(ymds(hwRows).contains('2026-04-12'), isFalse);
      expect(ymds(hwRows).last, '2026-04-11');
      expectAllValidInSeason(hwRows, hwMidnight);

      final hwEndAnchored = buildHolyWeekTemplate(HolyWeekConfig(endsAt: CairoTime.at(2026, 4, 12).toUtc()));
      expect((ymds(hwEndAnchored).first, ymds(hwEndAnchored).last), ('2026-04-04', '2026-04-11'));

      final hwDst = Season(
        id: 'hw-dst', key: 'holy_week', nameAr: 'أسبوع الآلام', nameEn: 'Holy Week',
        startsAt: CairoTime.at(2026, 4, 20).toUtc(), endsAt: DateTime.utc(2026, 4, 23, 22, 0), active: true,
      );
      final hwDstRows = buildHolyWeekTemplate(HolyWeekConfig(startsAt: hwDst.startsAt, endsAt: hwDst.endsAt));
      expect(ymds(hwDstRows).contains('2026-04-24'), isFalse);
      expect(ymds(hwDstRows).last, '2026-04-23');
      expectAllValidInSeason(hwDstRows, hwDst);

      // 2. Jonah's Fast: half-open midnight and April DST spring-forward bounds.
      final jfMidnight = Season(
        id: 'jf-mid', key: 'jonah_fast', nameAr: 'صوم يونان', nameEn: "Jonah's Fast",
        startsAt: CairoTime.at(2026, 2, 2).toUtc(), endsAt: CairoTime.at(2026, 2, 4).toUtc(), active: true,
      );
      final jfRows = buildJonahFastTemplate(SeasonTemplateConfig(startsAt: jfMidnight.startsAt, endsAt: jfMidnight.endsAt));
      expect(ymds(jfRows), ['2026-02-02', '2026-02-03', '2026-02-03', '2026-02-03']);
      expectAllValidInSeason(jfRows, jfMidnight);

      final jfEndAnchored = buildJonahFastTemplate(SeasonTemplateConfig(endsAt: DateTime.utc(2026, 4, 23, 22, 0)));
      expect(ymds(jfEndAnchored), ['2026-04-20', '2026-04-21', '2026-04-22', '2026-04-23']);

      // 3. Kiahk Vigils: midnight end on Sunday excludes Sunday dawn liturgy; midnight end on Saturday excludes Saturday vigil.
      final kiahkSunEnd = Season(
        id: 'k-sun', key: 'kiahk', nameAr: 'كيهك', nameEn: 'Kiahk',
        startsAt: CairoTime.at(2026, 12, 10).toUtc(), endsAt: CairoTime.at(2026, 12, 27).toUtc(), active: true,
      );
      final kiahkSunRows = buildKiahkVigilsTemplate(SeasonTemplateConfig(startsAt: kiahkSunEnd.startsAt, endsAt: kiahkSunEnd.endsAt));
      expect(ymds(kiahkSunRows), ['2026-12-12', '2026-12-13', '2026-12-19', '2026-12-20', '2026-12-26']);
      expectAllValidInSeason(kiahkSunRows, kiahkSunEnd);

      final kiahkSatEnd = Season(
        id: 'k-sat', key: 'kiahk', nameAr: 'كيهك', nameEn: 'Kiahk',
        startsAt: CairoTime.at(2026, 12, 10).toUtc(), endsAt: CairoTime.at(2026, 12, 26).toUtc(), active: true,
      );
      final kiahkSatRows = buildKiahkVigilsTemplate(SeasonTemplateConfig(startsAt: kiahkSatEnd.startsAt, endsAt: kiahkSatEnd.endsAt));
      expect(ymds(kiahkSatRows), ['2026-12-12', '2026-12-13', '2026-12-19', '2026-12-20']);
      expectAllValidInSeason(kiahkSatRows, kiahkSatEnd);

      // 4. Revival Bulk: midnight end emits 7 rows (not 8); single-day midnight-to-midnight emits 1; April DST ends Apr 23; 01:01 EEST includes Apr 24.
      final revMidnight = Season(
        id: 'rev-mid', key: 'revival_moses', nameAr: 'نهضة', nameEn: 'Revival',
        startsAt: CairoTime.at(2026, 6, 25).toUtc(), endsAt: CairoTime.at(2026, 7, 2).toUtc(), active: true,
      );
      final revRows = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: revMidnight.startsAt!, endsAt: revMidnight.endsAt!, startTime: '18:30',
      ));
      expect(ymds(revRows.items), ['2026-06-25', '2026-06-26', '2026-06-27', '2026-06-28', '2026-06-29', '2026-06-30', '2026-07-01']);
      expectAllValidInSeason(revRows.items, revMidnight);

      final singleDayRev = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: CairoTime.at(2026, 4, 23).toUtc(), endsAt: DateTime.utc(2026, 4, 23, 22, 0), startTime: '18:30',
      ));
      expect(ymds(singleDayRev.items), ['2026-04-23']);

      final dstRev = Season(
        id: 'rev-dst', key: 'revival_moses', nameAr: 'نهضة', nameEn: 'Revival',
        startsAt: CairoTime.at(2026, 4, 20).toUtc(), endsAt: DateTime.utc(2026, 4, 23, 22, 0), active: true,
      );
      final dstRevRows = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: dstRev.startsAt!, endsAt: dstRev.endsAt!, startTime: '18:30',
      ));
      expect(ymds(dstRevRows.items), ['2026-04-20', '2026-04-21', '2026-04-22', '2026-04-23']);
      expectAllValidInSeason(dstRevRows.items, dstRev);

      final dstAfterStartSeason = Season(
        id: 'rev-dst-after', key: 'revival_moses', nameAr: 'نهضة', nameEn: 'Revival',
        startsAt: CairoTime.at(2026, 4, 23).toUtc(), endsAt: CairoTime.at(2026, 4, 24, 61).toUtc(), active: true,
      );
      final dstAfterStartRev = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: dstAfterStartSeason.startsAt!, endsAt: dstAfterStartSeason.endsAt!, startTime: '01:00',
      ));
      expect(ymds(dstAfterStartRev.items), ['2026-04-23', '2026-04-24']);
      expectAllValidInSeason(dstAfterStartRev.items, dstAfterStartSeason);

      // On Egypt's April DST spring-forward day, 00:30 does not exist and resolves to 01:30 EEST (after 01:01 end).
      final dstGapRev = buildRevivalBulkSchedule(RevivalBulkConfig(
        startsAt: dstAfterStartSeason.startsAt!, endsAt: dstAfterStartSeason.endsAt!, startTime: '00:30',
      ));
      expect(ymds(dstGapRev.items), ['2026-04-23', '2026-04-24']);
      expect(countOutOfRangeSeasonDrafts(dstGapRev.items, dstAfterStartSeason.startsAt, dstAfterStartSeason.endsAt), 1);
      expect(
        validateDocument(
          litDef,
          dstGapRev.items.last.toFirestoreMap(SeasonWriteContext(seasonKey: dstAfterStartSeason.key, order: dstGapRev.items.last.order, isCreate: true)),
          seasons: [dstAfterStartSeason],
        ),
        'seasonalLiturgyOutsideWindow',
      );

      // 5. rebaseSeasonDraftsToWindow: exclusive midnight / April DST end day triggers rebase and clamps to inclusive day.
      final draftsOnExclusiveDay = [
        SeasonPrayerDraft(uid: 'r1', docId: 'd1', nameAr: 'أول', date: CairoTime.at(2026, 4, 20), start: '18:00', order: 10),
        SeasonPrayerDraft(uid: 'r2', docId: 'd2', nameAr: 'خارج', date: CairoTime.at(2026, 4, 24), start: '18:00', order: 20),
      ];
      final rebasedDst = rebaseSeasonDraftsToWindow(
        draftsOnExclusiveDay,
        SeasonDateWindow(startsAt: dstRev.startsAt, endsAt: dstRev.endsAt),
      );
      expect(rebasedDst.rebased, isTrue);
      expect(ymds(rebasedDst.items), ['2026-04-20', '2026-04-23']);
      expectAllValidInSeason(rebasedDst.items, dstRev);

      final endAnchoredRebase = rebaseSeasonDraftsToWindow(
        [
          SeasonPrayerDraft(uid: 'e1', nameAr: 'أول', date: CairoTime.at(2027, 4, 1), start: '18:00', order: 10),
          SeasonPrayerDraft(uid: 'e2', nameAr: 'آخر', date: CairoTime.at(2027, 4, 4), start: '18:00', order: 20),
        ],
        SeasonDateWindow(endsAt: DateTime.utc(2026, 4, 23, 22, 0)),
      );
      expect(endAnchoredRebase.rebased, isTrue);
      expect(ymds(endAnchoredRebase.items), ['2026-04-20', '2026-04-23']);
    });

    test('unrebased same-window drafts keep docIds for 1-update/1-create diffs while shifted windows detach', () {
      final loaded = [
        for (var i = 0; i < 5; i++)
          SeasonPrayerDraft(
            uid: 'doc_l${i + 1}',
            docId: 'l${i + 1}',
            nameAr: 'صلاة ${i + 1}',
            date: CairoTime.at(2027, 4, 25 + i),
            start: '18:00',
            order: (i + 1) * 10,
          ),
      ];
      final sameWindow = SeasonDateWindow(startsAt: CairoTime.at(2027, 4, 25), endsAt: CairoTime.at(2027, 5, 2));
      final sameRes = rebaseSeasonDraftsToWindow(loaded, sameWindow);
      expect((sameRes.rebased, sameRes.items.map((d) => d.docId).join(',')), (false, 'l1,l2,l3,l4,l5'));

      final edited = List<SeasonPrayerDraft>.of(sameRes.items);
      edited[1] = edited[1].withPatch(const SeasonPrayerPatch(start: '19:30'));
      final editPlan = buildSeasonProgramBatch(
        SeasonProgramBatchRequest(initial: sameRes.items, current: edited, seasonKey: 'holy_week', idPrefix: 'sp_edit'),
      );
      expect((editPlan.updates.keys.single, editPlan.updates[('liturgies', 'l2')]?['start']), (('liturgies', 'l2'), '19:30'));

      final added = [
        ...sameRes.items,
        SeasonPrayerDraft(uid: 'new_6', nameAr: 'صلاة جديدة', date: CairoTime.at(2027, 4, 30), start: '20:00', order: 60),
      ];
      final addPlan = buildSeasonProgramBatch(
        SeasonProgramBatchRequest(initial: sameRes.items, current: added, seasonKey: 'holy_week', idPrefix: 'sp_add'),
      );
      expect(addPlan.updates.keys.toList(), [('liturgies', 'sp_add_5')]);

      final futureWindow = SeasonDateWindow(startsAt: CairoTime.at(2028, 4, 16), endsAt: CairoTime.at(2028, 4, 23));
      final shiftedRes = rebaseSeasonDraftsToWindow(loaded, futureWindow);
      final shiftedPlan = buildSeasonProgramBatch(
        SeasonProgramBatchRequest(initial: const [], current: shiftedRes.items, seasonKey: 'holy_week', idPrefix: 'sp_2028'),
      );
      expect(
        (shiftedRes.rebased, shiftedRes.items.every((d) => d.docId == null), shiftedPlan.updates.length, shiftedPlan.updates.keys.every((k) => k.$2.startsWith('sp_2028_'))),
        (true, true, 5, true),
      );
    });

    test('reconcileRestoredSeasonDrafts restores legacy detached docIds and leaves new or shifted rows detached', () {
      final initial = [
        for (var i = 0; i < 3; i++)
          SeasonPrayerDraft(
            uid: 'doc_l${i + 1}',
            docId: 'l${i + 1}',
            nameAr: 'صلاة ${i + 1}',
            date: CairoTime.at(2027, 4, 25 + i),
            start: '18:00',
            order: (i + 1) * 10,
          ),
      ];
      final legacyDetached = detachSeasonDrafts(initial);
      final reconciled = reconcileRestoredSeasonDrafts(legacyDetached, initial);
      expect(
        (hasSeasonProgramChanges(initial, reconciled), reconciled.map((d) => d.docId).join(','), reconciled.map((d) => d.uid).join(',')),
        (false, 'l1,l2,l3', 'doc_l1,doc_l2,doc_l3'),
      );

      final editedAndAdded = [
        legacyDetached[0],
        legacyDetached[1].withPatch(const SeasonPrayerPatch(start: '19:30')),
        legacyDetached[2],
        SeasonPrayerDraft(uid: 'add_1', nameAr: 'جديدة', date: CairoTime.at(2027, 4, 28), start: '20:00', order: 40),
      ];
      final reconciledEdits = reconcileRestoredSeasonDrafts(editedAndAdded, initial);
      final plan = buildSeasonProgramBatch(
        SeasonProgramBatchRequest(initial: initial, current: reconciledEdits, seasonKey: 'holy_week', idPrefix: 'sp_rec'),
      );
      expect(
        (
          plan.updates.keys.map((k) => '${k.$1}/${k.$2}').join(','),
          plan.updates[('liturgies', 'l2')]?['start'],
          reconcileRestoredSeasonDrafts(legacyDetached, const []).every((d) => d.docId == null),
        ),
        ('liturgies/l2,liturgies/sp_rec_3', '19:30', true),
      );
    });

    test('isSeasonDraftInWindow scopes dated drafts to Cairo [startsAt, endsAt) and preserves undated or unbounded', () {
      final start = CairoTime.at(2027, 4, 24);
      final endMid = CairoTime.at(2027, 5, 2); // exclusive midnight -> inclusive May 1
      final d2026 = SeasonPrayerDraft(uid: 'y26', nameAr: 'بصخة 2026', date: CairoTime.at(2026, 4, 5));
      final dStart = SeasonPrayerDraft(uid: 's', nameAr: 'سبت لعازر', date: CairoTime.at(2027, 4, 24));
      final dLast = SeasonPrayerDraft(uid: 'l', nameAr: 'عيد القيامة', date: CairoTime.at(2027, 5, 1));
      final dAfter = SeasonPrayerDraft(uid: 'a', nameAr: 'شم النسيم', date: CairoTime.at(2027, 5, 2));
      const dUndated = SeasonPrayerDraft(uid: 'u', nameAr: 'قداس أسبوعي', weekday: 3);

      expect(
        {
          'priorYear': isSeasonDraftInWindow(d2026, start, endMid),
          'startDay': isSeasonDraftInWindow(dStart, start, endMid),
          'inclusiveEndDay': isSeasonDraftInWindow(dLast, start, endMid),
          'exclusiveEndDay': isSeasonDraftInWindow(dAfter, start, endMid),
          'undated': isSeasonDraftInWindow(dUndated, start, endMid),
          'unboundedEnd': isSeasonDraftInWindow(dAfter, start, null),
          'unboundedStart': isSeasonDraftInWindow(d2026, null, endMid),
          'bothNull': isSeasonDraftInWindow(d2026, null, null),
        },
        {
          'priorYear': false,
          'startDay': true,
          'inclusiveEndDay': true,
          'exclusiveEndDay': false,
          'undated': true,
          'unboundedEnd': true,
          'unboundedStart': true,
          'bothNull': true,
        },
      );

      // April DST spring-forward: 2026-04-23 22:00 UTC is 2026-04-24 01:00 EEST (start of day -> exclusive).
      final dstEnd = DateTime.utc(2026, 4, 23, 22, 0);
      expect(isSeasonDraftInWindow(SeasonPrayerDraft(uid: 'dst1', date: CairoTime.at(2026, 4, 23)), CairoTime.at(2026, 4, 20), dstEnd), isTrue);
      expect(isSeasonDraftInWindow(SeasonPrayerDraft(uid: 'dst2', date: CairoTime.at(2026, 4, 24)), CairoTime.at(2026, 4, 20), dstEnd), isFalse);
    });

    test('latestSeasonProgramDrafts isolates latest year cluster and keeps cross-year Kiahk intact', () {
      final multiYearHw = [
        SeasonPrayerDraft(uid: 'hw26_1', docId: 'hw26_1', nameAr: 'أحد الشعانين 2026', date: CairoTime.at(2026, 4, 5)),
        SeasonPrayerDraft(uid: 'hw27_1', docId: 'hw27_1', nameAr: 'أحد الشعانين 2027', date: CairoTime.at(2027, 4, 25)),
        SeasonPrayerDraft(uid: 'hw27_2', docId: 'hw27_2', nameAr: 'الجمعة العظيمة 2027', date: CairoTime.at(2027, 4, 30)),
        const SeasonPrayerDraft(uid: 'hw_u', docId: 'hw_u', nameAr: 'صلاة عامة', weekday: 5),
      ];
      expect(latestSeasonProgramDrafts(multiYearHw).map((d) => d.uid).toList(), ['hw27_1', 'hw27_2', 'hw_u']);

      final crossYearKiahk = [
        SeasonPrayerDraft(uid: 'k25', date: CairoTime.at(2025, 12, 20)),
        SeasonPrayerDraft(uid: 'k26_dec', date: CairoTime.at(2026, 12, 19)),
        SeasonPrayerDraft(uid: 'k27_jan', date: CairoTime.at(2027, 1, 2)),
      ];
      expect(latestSeasonProgramDrafts(crossYearKiahk).map((d) => d.uid).toList(), ['k26_dec', 'k27_jan']);
    });

    test('reconcileSeasonProgramWindow refreshes expanded/shrunk windows while preserving staged edits', () {
      final dLaz = SeasonPrayerDraft(uid: 'doc_laz', docId: 'laz', nameAr: 'سبت لعازر', date: CairoTime.at(2027, 4, 24), order: 10);
      final dEaster = SeasonPrayerDraft(uid: 'doc_eas', docId: 'eas', nameAr: 'عيد القيامة', date: CairoTime.at(2027, 5, 1), order: 20);
      final dMay2 = SeasonPrayerDraft(uid: 'doc_m2', docId: 'm2', nameAr: 'شم النسيم', date: CairoTime.at(2027, 5, 2), order: 30);
      final all = [dLaz, dEaster, dMay2];

      // Expanding window with no staged edits brings in May 2.
      final expanded = reconcileSeasonProgramWindow(
        allCandidates: all,
        previousInitial: [dLaz, dEaster],
        currentDrafts: [dLaz, dEaster],
        window: SeasonDateWindow(startsAt: CairoTime.at(2027, 4, 24), endsAt: CairoTime.at(2027, 5, 3)),
      );
      expect(
        {'init': expanded.initial.map((d) => d.docId).toList(), 'cur': expanded.current.map((d) => d.docId).toList()},
        {'init': ['laz', 'eas', 'm2'], 'cur': ['laz', 'eas', 'm2']},
      );

      // Expanding window with staged edits (edit laz, delete eas, add unsaved) preserves them and adds May 2.
      final dLazEdited = dLaz.withPatch(const SeasonPrayerPatch(nameAr: 'سبت لعازر معدّل'));
      final dNew = SeasonPrayerDraft(uid: 'add_1', nameAr: 'صلاة جديدة', date: CairoTime.at(2027, 4, 26), order: 30);
      final expandedEdited = reconcileSeasonProgramWindow(
        allCandidates: all,
        previousInitial: [dLaz, dEaster],
        currentDrafts: [dLazEdited, dNew],
        window: SeasonDateWindow(startsAt: CairoTime.at(2027, 4, 24), endsAt: CairoTime.at(2027, 5, 3)),
      );
      expect(
        {
          'init': expandedEdited.initial.map((d) => d.docId).toList(),
          'curNames': expandedEdited.current.map((d) => d.nameAr).toList(),
        },
        {
          'init': ['laz', 'eas', 'm2'],
          'curNames': ['سبت لعازر معدّل', 'صلاة جديدة', 'شم النسيم'],
        },
      );

      // Narrowing window keeps already-loaded rows so out-of-range warnings display without auto-deleting them,
      // while never-loaded out-of-window candidates stay outside the deletion baseline.
      final d2026 = SeasonPrayerDraft(uid: 'doc_26', docId: 'y26', nameAr: 'بصخة 2026', date: CairoTime.at(2026, 4, 5), order: 5);
      final narrowed = reconcileSeasonProgramWindow(
        allCandidates: [d2026, ...all],
        previousInitial: [dLaz, dEaster],
        currentDrafts: [dLazEdited, dEaster],
        window: SeasonDateWindow(startsAt: CairoTime.at(2027, 4, 24), endsAt: CairoTime.at(2027, 5, 1)),
      );
      expect(
        {'init': narrowed.initial.map((d) => d.docId).toList(), 'cur': narrowed.current.map((d) => d.docId).toList()},
        {'init': ['laz', 'eas'], 'cur': ['laz', 'eas']},
      );
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerTimeNormalizationTests();
  _registerHolyWeekTests();
  _registerKiahkAndJonahTests();
  _registerMarianAndDynamicAnchorTests();
  _registerRevivalBulkTests();
  _registerApplyDraftsTests();
  _registerBatchAndValidationTests();
  _registerCairoBoundsAndValidatorTests();
}
