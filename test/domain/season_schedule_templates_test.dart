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

void _registerBatchPlanningTests() {
  group('buildSeasonProgramBatch', () {
    test('plans creates, field-level updates, reorders, and soft-deletes with zero hard deletes', () {
      final deletedAt = DateTime.utc(2027, 4, 20, 10);
      final d1 = SeasonPrayerDraft(uid: 'u1', docId: 'l1', nameAr: 'صلاة ١', date: CairoTime.at(2027, 4, 25), start: '09:00', seasonKey: 'revival_moses', order: 10);
      final d2 = SeasonPrayerDraft(uid: 'u2', docId: 'l2', nameAr: 'صلاة ٢', date: CairoTime.at(2027, 4, 26), start: '18:00', speakerAr: 'الواعظ القديم', seasonKey: 'revival_moses', order: 20);
      final d3 = SeasonPrayerDraft(uid: 'u3', nameAr: 'صلاة جديدة', date: CairoTime.at(2027, 4, 27), start: '19:00', speakerAr: 'أبونا يوحنا', topicAr: 'التوبة');

      final plan = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [d1, d2],
        current: [d2.withPatch(const SeasonPrayerPatch(topicAr: 'المحبة')), d3],
        seasonKey: 'revival_moses',
        idPrefix: 'sp_s1',
        deletedAt: deletedAt,
      ));

      final created = plan.creates[('liturgies', 'sp_s1_1')]!;
      expect(
        {
          'createKeys': plan.creates.keys.toSet(),
          'updateKeys': plan.updates.keys.toSet(),
          'softDeleted': plan.updates[('liturgies', 'l1')],
          'l2Diff': plan.updates[('liturgies', 'l2')],
          'committedIds': plan.committed.map((e) => e.docId).toList(),
          'noChangesAfterCommit': !hasSeasonProgramChanges(plan.committed, plan.committed),
        },
        {
          'createKeys': {('liturgies', 'sp_s1_1')},
          'updateKeys': {('liturgies', 'l1'), ('liturgies', 'l2')},
          'softDeleted': {'deletedAt': deletedAt},
          'l2Diff': {'topicAr': 'المحبة', 'order': 10},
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
  });
}

void _registerBatchPolicyAndRetryTests() {
  group('buildSeasonProgramBatch policy & chunk progress', () {
    test('honors Keep-services membership policy and preserves unrelated fields on edit', () {
      final orig = SeasonPrayerDraft(uid: 'u1', docId: 'l1', nameAr: 'صلاة ١', date: CairoTime.at(2027, 4, 25), start: '09:00', speakerAr: 'أبونا بولس', seasonKey: 'holy_week', order: 10);
      final added = SeasonPrayerDraft(uid: 'u2', nameAr: 'صلاة كيهك', date: CairoTime.at(2027, 4, 26), start: '18:00');
      final keepPlan = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: [orig],
        current: [orig.withPatch(const SeasonPrayerPatch(nameAr: 'صلاة معدلة')), added],
        seasonKey: 'kiahk',
        idPrefix: 'sp_k1',
        membershipPolicy: SeasonMembershipPolicy.keepExisting,
      ));
      expect(
        {
          'existingDiff': keepPlan.updates[('liturgies', 'l1')],
          'existingCommittedKey': keepPlan.committed.first.seasonKey,
          'newSeasonKey': keepPlan.creates[('liturgies', 'sp_k1_1')]!['seasonKey'],
        },
        {
          'existingDiff': {'nameAr': 'صلاة معدلة'},
          'existingCommittedKey': 'holy_week',
          'newSeasonKey': 'kiahk',
        },
      );
    });

    test('retains allocated IDs and tracks chunk progress across partial batch failures', () {
      final rows = [
        for (var i = 0; i < 401; i++)
          SeasonPrayerDraft(uid: 'r_$i', nameAr: 'صلاة $i', date: CairoTime.at(2027, 4, 25), start: '18:00'),
      ];
      final plan1 = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: const [],
        current: rows,
        seasonKey: 'kiahk',
        idPrefix: 'sp_t1',
      ));
      final chunk1Ids = {for (var i = 0; i < 400; i++) 'sp_t1_$i'};
      final progress = advanceSeasonProgramProgress(
        SeasonProgramProgress(initial: const [], drafts: rows, allocatedIds: plan1.allocatedIds),
        plan1,
        chunk1Ids,
      );
      final plan2 = buildSeasonProgramBatch(SeasonProgramBatchRequest(
        initial: progress.initial,
        current: progress.drafts,
        seasonKey: 'kiahk',
        idPrefix: 'sp_t2',
        allocatedIds: progress.allocatedIds,
      ));
      expect(
        {
          'plan1Creates': plan1.creates.length,
          'remainingCreates': plan2.creates.keys.toList(),
          'remainingUpdates': plan2.updates.length,
          'committedCount': plan2.committed.length,
        },
        {
          'plan1Creates': 401,
          'remainingCreates': [('liturgies', 'sp_t1_400')],
          'remainingUpdates': 0,
          'committedCount': 401,
        },
      );
    });
  });
}

void _registerValidationTests() {
  group('validateSeasonProgram & validateRevivalBulkConfig', () {
    test('catches empty title, invalid times, and field length limits', () {
      final d = CairoTime.at(2027, 4, 25);
      final errors = [
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: '', date: d, start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', date: d, start: '99:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', date: d, start: '18:00', end: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'أ' * 301, date: d, start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', placeAr: 'م' * 301, date: d, start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', speakerAr: 'و' * 201, date: d, start: '18:00')])?.errorKey,
        validateSeasonProgram([SeasonPrayerDraft(uid: '1', nameAr: 'صلاة', topicAr: 'ع' * 301, date: d, start: '18:00')])?.errorKey,
      ];
      expect(errors, ['spErrTitle', 'spErrDate', 'spErrStart', 'spErrEnd', 'spErrTitleLen', 'spErrPlaceLen', 'spErrSpeakerLen', 'spErrTopicLen']);

      final atLimit = validateSeasonProgram([
        SeasonPrayerDraft(uid: '1', nameAr: 'أ' * 300, placeAr: 'م' * 300, speakerAr: 'و' * 200, topicAr: 'ع' * 300, date: d, start: '18:00'),
      ]);
      final bulkErr = validateRevivalBulkConfig(RevivalBulkConfig(
        startsAt: d,
        endsAt: CairoTime.at(2027, 5, 4),
        startTime: '18:30',
        titlePrefix: 'أ' * 292,
      ));
      final bulkOk = validateRevivalBulkConfig(RevivalBulkConfig(
        startsAt: d,
        endsAt: CairoTime.at(2027, 5, 4),
        startTime: '18:30',
        titlePrefix: 'أ' * 289,
        placeAr: 'م' * 300,
      ));
      expect((atLimit, bulkErr, bulkOk), (null, 'spErrBulkTitleLen', null));
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerTimeNormalizationTests();
  _registerHolyWeekTests();
  _registerRevivalBulkTests();
  _registerApplyDraftsTests();
  _registerBatchPlanningTests();
  _registerBatchPolicyAndRetryTests();
  _registerValidationTests();
}
