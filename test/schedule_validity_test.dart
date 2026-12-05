import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/widgets/cards.dart' show nextLiturgyOccurrence;
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0]) =>
    CairoTime.at(y, m, d, h * 60 + min);

Liturgy _lit(
  String id, {
  String type = 'mass',
  int? weekday = 5,
  DateTime? date,
  String start = '07:00',
  String end = '09:00',
  String? seasonKey,
  DateTime? validFrom,
  DateTime? validUntil,
  bool visible = true,
}) =>
    Liturgy(
      id: id,
      visible: visible,
      type: type,
      nameAr: 'قداس $id',
      nameEn: 'Liturgy $id',
      weekday: weekday,
      date: date,
      start: start,
      end: end,
      seasonKey: seasonKey,
      validFrom: validFrom,
      validUntil: validUntil,
    );

Meeting _mtg(
  String id, {
  int? weekday = 5,
  String start = '18:00',
  String end = '19:30',
  DateTime? validFrom,
  DateTime? validUntil,
  bool visible = true,
}) =>
    Meeting(
      id: id,
      visible: visible,
      stage: 'youth',
      nameAr: 'اجتماع $id',
      nameEn: 'Meeting $id',
      weekday: weekday,
      start: start,
      end: end,
      validFrom: validFrom,
      validUntil: validUntil,
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('models validFrom / validUntil parsing (#163)', () {
    test('Liturgy.fromMap and Meeting.fromMap parse validFrom and validUntil', () {
      final fromUtc = DateTime.utc(2026, 11, 14, 22, 0); // 2026-11-15 00:00 Cairo
      final untilUtc = DateTime.utc(2026, 12, 19, 22, 0); // 2026-12-20 00:00 Cairo

      final l = Liturgy.fromMap('l1', {
        'type': 'mass',
        'nameAr': 'قداس',
        'weekday': 5,
        'start': '07:00',
        'validFrom': fromUtc,
        'validUntil': untilUtc.toIso8601String(),
      });
      expect(l.validFrom, fromUtc);
      expect(l.validUntil, untilUtc);

      final m = Meeting.fromMap('m1', {
        'stage': 'youth',
        'nameAr': 'اجتماع',
        'weekday': 5,
        'start': '18:00',
        'validFrom': fromUtc.toIso8601String(),
        'validUntil': untilUtc,
      });
      expect(m.validFrom, fromUtc);
      expect(m.validUntil, untilUtc);

      final lDefault = Liturgy.fromMap('l2', {'nameAr': 'قداس', 'start': '07:00'});
      expect(lDefault.validFrom, isNull);
      expect(lDefault.validUntil, isNull);
    });
  });

  group('isWithinValidityDates (#163)', () {
    final from = DateTime.utc(2026, 11, 14, 22, 0); // 2026-11-15 Cairo
    final until = DateTime.utc(2026, 11, 29, 22, 0); // 2026-11-30 Cairo

    test('unbounded (both null) is always true', () {
      expect(isWithinValidityDates(null, null, _cairo(2026, 1, 1)), isTrue);
      expect(isWithinValidityDates(null, null, _cairo(2030, 12, 31)), isTrue);
    });

    test('inclusive start and end bounds', () {
      expect(isWithinValidityDates(from, until, _cairo(2026, 11, 14, 23, 59)), isFalse);
      expect(isWithinValidityDates(from, until, _cairo(2026, 11, 15, 0, 0)), isTrue);
      expect(isWithinValidityDates(from, until, _cairo(2026, 11, 22, 12, 0)), isTrue);
      expect(isWithinValidityDates(from, until, _cairo(2026, 11, 30, 23, 59)), isTrue);
      expect(isWithinValidityDates(from, until, _cairo(2026, 12, 1, 0, 0)), isFalse);
    });

    test('single-day window validFrom == validUntil is inclusive on that day', () {
      final oneDay = DateTime.utc(2026, 11, 19, 22, 0); // 2026-11-20 Cairo
      expect(isWithinValidityDates(oneDay, oneDay, _cairo(2026, 11, 19, 23, 59)), isFalse);
      expect(isWithinValidityDates(oneDay, oneDay, _cairo(2026, 11, 20, 12, 0)), isTrue);
      expect(isWithinValidityDates(oneDay, oneDay, _cairo(2026, 11, 21, 0, 0)), isFalse);
    });

    test('open-ended validFrom-only and validUntil-only', () {
      expect(isWithinValidityDates(from, null, _cairo(2026, 11, 14)), isFalse);
      expect(isWithinValidityDates(from, null, _cairo(2026, 11, 15)), isTrue);
      expect(isWithinValidityDates(from, null, _cairo(2030, 1, 1)), isTrue);

      expect(isWithinValidityDates(null, until, _cairo(2020, 1, 1)), isTrue);
      expect(isWithinValidityDates(null, until, _cairo(2026, 11, 30)), isTrue);
      expect(isWithinValidityDates(null, until, _cairo(2026, 12, 1)), isFalse);
    });

    test('Cairo midnight boundary with UTC timestamps (EET UTC+2)', () {
      // 2026-11-14T21:59:59Z -> 2026-11-14 23:59:59 Cairo
      expect(isWithinValidityDates(from, until, DateTime.utc(2026, 11, 14, 21, 59, 59)), isFalse);
      // 2026-11-14T22:00:00Z -> 2026-11-15 00:00:00 Cairo
      expect(isWithinValidityDates(from, until, DateTime.utc(2026, 11, 14, 22, 0, 0)), isTrue);
      // 2026-11-30T21:59:59Z -> 2026-11-30 23:59:59 Cairo
      expect(isWithinValidityDates(from, until, DateTime.utc(2026, 11, 30, 21, 59, 59)), isTrue);
      // 2026-11-30T22:00:00Z -> 2026-12-01 00:00:00 Cairo
      expect(isWithinValidityDates(from, until, DateTime.utc(2026, 11, 30, 22, 0, 0)), isFalse);
    });

    test('DST transitions (spring forward 2026-04-24, fall back 2026-10-29)', () {
      // Spring forward: 2026-04-24 00:00 EET -> 01:00 EEST (last Friday of April)
      // Midnight on 2026-04-24 in Cairo is 2026-04-23T22:00:00Z (UTC+2 -> jumps to +3).
      // Midnight on 2026-04-25 in Cairo (EEST UTC+3) is 2026-04-24T21:00:00Z.
      final springFrom = DateTime.utc(2026, 4, 23, 22, 0); // 2026-04-24 Cairo
      final springUntil = DateTime.utc(2026, 4, 24, 21, 0); // 2026-04-25 Cairo
      expect(isWithinValidityDates(springFrom, springUntil, DateTime.utc(2026, 4, 23, 21, 59)), isFalse);
      expect(isWithinValidityDates(springFrom, springUntil, DateTime.utc(2026, 4, 23, 22, 0)), isTrue);
      expect(isWithinValidityDates(springFrom, springUntil, DateTime.utc(2026, 4, 25, 20, 59)), isTrue);
      expect(isWithinValidityDates(springFrom, springUntil, DateTime.utc(2026, 4, 25, 21, 0)), isFalse);

      // Fall back: 2026-10-29 24:00 EEST -> 23:00 EET (last Thursday of October)
      // 2026-10-29 00:00 Cairo (EEST UTC+3) is 2026-10-28T21:00:00Z.
      // 2026-10-30 00:00 Cairo (EET UTC+2) is 2026-10-29T22:00:00Z.
      final fallFrom = DateTime.utc(2026, 10, 28, 21, 0); // 2026-10-29 Cairo
      final fallUntil = DateTime.utc(2026, 10, 29, 22, 0); // 2026-10-30 Cairo
      expect(isWithinValidityDates(fallFrom, fallUntil, DateTime.utc(2026, 10, 28, 20, 59)), isFalse);
      expect(isWithinValidityDates(fallFrom, fallUntil, DateTime.utc(2026, 10, 28, 21, 0)), isTrue);
      expect(isWithinValidityDates(fallFrom, fallUntil, DateTime.utc(2026, 10, 30, 21, 59)), isTrue);
      expect(isWithinValidityDates(fallFrom, fallUntil, DateTime.utc(2026, 10, 30, 22, 0)), isFalse);
    });
  });

  group('nextValidWeeklyStart (#163)', () {
    test('returns earliest valid occurrence inside [validFrom, validUntil]', () {
      // 2026-11-16 is Monday (weekday 1); target is Friday (weekday 5) at 18:00
      final now = _cairo(2026, 11, 16, 10, 0);
      expect(
        nextValidWeeklyStart([5], 18 * 60, now),
        _cairo(2026, 11, 20, 18, 0),
      );

      // validFrom is next month (2026-12-01, Tuesday) -> next Friday is 2026-12-04
      expect(
        nextValidWeeklyStart(
          [5],
          18 * 60,
          now,
          window: ValidityWindow(validFrom: DateTime(2026, 12, 1), validUntil: DateTime(2026, 12, 31)),
        ),
        _cairo(2026, 12, 4, 18, 0),
      );

      // validFrom exactly on target Friday 2026-11-20 -> returns 2026-11-20
      expect(
        nextValidWeeklyStart(
          [5],
          18 * 60,
          now,
          window: ValidityWindow(validFrom: DateTime(2026, 11, 20), validUntil: DateTime(2026, 11, 20)),
        ),
        _cairo(2026, 11, 20, 18, 0),
      );

      // Multiple weekdays: skips invalid early day and picks first valid weekday
      expect(
        nextValidWeeklyStart(
          [2, 5],
          18 * 60,
          _cairo(2026, 11, 16, 10, 0),
          window: ValidityWindow(validFrom: DateTime(2026, 11, 18)), // skips Tue 17, picks Fri 20
        ),
        _cairo(2026, 11, 20, 18, 0),
      );
    });

    test('returns null when past validUntil or no occurrence falls before validUntil', () {
      // Already past validUntil
      expect(
        nextValidWeeklyStart(
          [5],
          18 * 60,
          _cairo(2026, 11, 21, 10, 0),
          window: ValidityWindow(validUntil: DateTime(2026, 11, 20)),
        ),
        isNull,
      );

      // Today is Friday 2026-11-20 19:00 (past 18:00 start), validUntil is 2026-11-25 (next Fri is 27)
      expect(
        nextValidWeeklyStart(
          [5],
          18 * 60,
          _cairo(2026, 11, 20, 19, 0),
          window: ValidityWindow(validUntil: DateTime(2026, 11, 25)),
        ),
        isNull,
      );

      // Inverted window validUntil < validFrom -> null
      expect(
        nextValidWeeklyStart(
          [5],
          18 * 60,
          _cairo(2026, 11, 16, 10, 0),
          window: ValidityWindow(validFrom: DateTime(2026, 11, 25), validUntil: DateTime(2026, 11, 20)),
        ),
        isNull,
      );
    });
  });

  group('schedule consumers & nextLiturgyOccurrence (#163)', () {
    final from = DateTime(2026, 11, 13); // Friday
    final until = DateTime(2026, 11, 20); // Friday

    test('occurrencesForDay & computeNextMass honor validity on regular weekly liturgies only', () {
      final reg = _lit('reg', weekday: 5, start: '07:00', end: '09:00', validFrom: from, validUntil: until);
      final dated = _lit(
        'dated',
        weekday: null,
        date: DateTime(2026, 11, 27),
        start: '12:00',
        end: '14:00',
        validFrom: from,
        validUntil: until, // ignored on dated one-off
      );
      final seasonal = _lit(
        'seas',
        weekday: 5,
        seasonKey: 'nativity',
        start: '08:00',
        end: '10:00',
        validFrom: DateTime(2020, 1, 1),
        validUntil: DateTime(2020, 1, 2), // ignored on seasonal
      );
      final season = Season(
        id: 's1',
        key: 'nativity',
        nameAr: 'عيد الميلاد',
        nameEn: 'Nativity',
        startsAt: _cairo(2026, 11, 27, 0, 0),
        endsAt: _cairo(2026, 11, 27, 23, 59),
        active: true,
        replacesRegular: false,
      );

      // Before validFrom (2026-11-06 is Friday)
      expect(
        occurrencesForDay(liturgies: [reg], seasons: const [], day: _cairo(2026, 11, 6), dayOffset: 0),
        isEmpty,
      );
      // On validFrom (2026-11-13 is Friday)
      expect(
        occurrencesForDay(liturgies: [reg], seasons: const [], day: _cairo(2026, 11, 13), dayOffset: 0)
            .map((o) => o.liturgy.id),
        ['reg'],
      );
      // On validUntil (2026-11-20 is Friday)
      expect(
        occurrencesForDay(liturgies: [reg], seasons: const [], day: _cairo(2026, 11, 20), dayOffset: 0)
            .map((o) => o.liturgy.id),
        ['reg'],
      );
      // After validUntil (2026-11-27 is Friday): regular excluded, dated & seasonal kept!
      expect(
        occurrencesForDay(
          liturgies: [reg, dated, seasonal],
          seasons: [season],
          day: _cairo(2026, 11, 27),
          dayOffset: 0,
        ).map((o) => o.liturgy.id),
        ['seas', 'dated'],
      );

      // computeNextMass: on Wed 2026-11-11, next valid Fri is 2026-11-13
      final beforeStart = computeNextMass(liturgies: [reg], seasons: const [], now: _cairo(2026, 11, 11, 10, 0));
      expect(beforeStart.next?.start, _cairo(2026, 11, 13, 7, 0));

      // computeNextMass: on Sat 2026-11-21 (after validUntil), no next regular mass
      final afterEnd = computeNextMass(liturgies: [reg], seasons: const [], now: _cairo(2026, 11, 21, 10, 0));
      expect(afterEnd.next, isNull);
    });

    test('regularLiturgiesForTab and vespersAndPraise filter when now != null and stay compatible when now == null', () {
      final reg = _lit('reg', weekday: 5, start: '07:00', validFrom: from, validUntil: until);
      final vespers = _lit('vesp', type: 'vespers', weekday: 6, start: '18:00', validFrom: from, validUntil: until);
      final datedVespers = _lit(
        'dvesp',
        type: 'vespers',
        weekday: null,
        date: DateTime(2026, 11, 28),
        start: '18:00',
        validFrom: from,
        validUntil: until, // ignored on dated
      );

      // Backward compatibility when now == null
      expect(regularLiturgiesForTab([reg], ScheduleTab.friday).map((l) => l.id), ['reg']);
      expect(vespersAndPraise([vespers, datedVespers]).map((l) => l.id), ['dvesp', 'vesp']);

      // Before validFrom
      final before = _cairo(2026, 11, 10, 12, 0);
      expect(regularLiturgiesForTab([reg], ScheduleTab.friday, now: before), isEmpty);
      expect(vespersAndPraise([vespers, datedVespers], now: before).map((l) => l.id), ['dvesp']);

      // Inside window
      final inside = _cairo(2026, 11, 15, 12, 0);
      expect(regularLiturgiesForTab([reg], ScheduleTab.friday, now: inside).map((l) => l.id), ['reg']);
      expect(vespersAndPraise([vespers, datedVespers], now: inside).map((l) => l.id), ['dvesp', 'vesp']);

      // After validUntil
      final after = _cairo(2026, 11, 25, 12, 0);
      expect(regularLiturgiesForTab([reg], ScheduleTab.friday, now: after), isEmpty);
      expect(vespersAndPraise([vespers, datedVespers], now: after).map((l) => l.id), ['dvesp']);
    });

    test('nextLiturgyOccurrence respects regular liturgy validity window', () {
      final reg = _lit('reg', weekday: 5, start: '07:00', validFrom: from, validUntil: until);
      // On Thu 2026-11-19 (inside window), Fri 2026-11-20 is <= validUntil
      expect(nextLiturgyOccurrence(reg, _cairo(2026, 11, 19, 12, 0)), _cairo(2026, 11, 20, 7, 0));
      // On Fri 2026-11-20 08:00 (after today's mass, next Fri is 2026-11-27 > validUntil) -> null
      expect(nextLiturgyOccurrence(reg, _cairo(2026, 11, 20, 8, 0)), isNull);
    });
  });

  group('computeMeetingOccurrences & PlannerSnapshot serialization (#163)', () {
    test('computeMeetingOccurrences omits days outside [validFrom, validUntil]', () {
      final cNow = _cairo(2026, 11, 10, 10, 0);
      final m = _mtg(
        'm-win',
        weekday: 5, // Fridays: Nov 13, Nov 20, Nov 27, Dec 4...
        start: '18:00',
        end: '19:30',
        validFrom: DateTime(2026, 11, 15),
        validUntil: DateTime(2026, 11, 27),
      );
      final occ = computeMeetingOccurrences([m], cNow);
      expect(occ.map((o) => CairoTime.calendarDate(o.start)).toList(), [
        DateTime(2026, 11, 20),
        DateTime(2026, 11, 27),
      ]);
    });

    test('PlannerSnapshot round-trips validFrom and validUntil for Liturgy and Meeting', () {
      final from = DateTime.utc(2026, 11, 14, 22, 0);
      final until = DateTime.utc(2026, 12, 14, 22, 0);
      final snap = PlannerSnapshot(
        savedAt: DateTime.utc(2026, 11, 15, 8, 0),
        pushPrefs: PushPrefs(updatedAt: DateTime.utc(2026, 11, 15, 8, 0)),
        features: FeatureSettings.defaults,
        reminders: const [],
        verseConfig: const DailyVerseConfig(),
        verses: const [],
        liturgies: [_lit('l1', validFrom: from, validUntil: until)],
        meetings: [_mtg('m1', validFrom: from, validUntil: until)],
        seasons: const [],
      );
      final roundTrip = PlannerSnapshot.fromJson(snap.toJson());
      expect(roundTrip.liturgies.single.validFrom, from);
      expect(roundTrip.liturgies.single.validUntil, until);
      expect(roundTrip.meetings.single.validFrom, from);
      expect(roundTrip.meetings.single.validUntil, until);
    });
  });

  group('site_search and assistant_context (#163)', () {
    final from = DateTime(2026, 11, 15);
    final until = DateTime(2026, 11, 25);

    test('searchSite excludes regular liturgies and weekly meetings outside validity window', () {
      final lValid = _lit('valid', weekday: 5, validFrom: from, validUntil: until);
      final lFuture = _lit('future', weekday: 5, validFrom: DateTime(2026, 12, 1));
      final lPast = _lit('past', weekday: 5, validUntil: DateTime(2026, 11, 10));
      final mValid = _mtg('valid', weekday: 5, validFrom: from, validUntil: until);
      final mPast = _mtg('past', weekday: 5, validUntil: DateTime(2026, 11, 10));

      final input = SiteSearchInput(
        now: _cairo(2026, 11, 20, 12, 0),
        liturgies: [lValid, lFuture, lPast],
        meetings: [mValid, mPast],
      );
      final litHits = searchSite('قداس', input).expand((g) => g.items).map((r) => r.id).toList();
      expect(litHits, ['valid']);

      final mtgHits = searchSite('اجتماع', input).expand((g) => g.items).map((r) => r.id).toList();
      expect(mtgHits, ['valid']);
    });

    test('buildAssistantInstruction excludes regular liturgies and weekly meetings outside validity window', () {
      final lActive = _lit('active', weekday: 5, validFrom: from, validUntil: until);
      final lExpired = _lit('expired', weekday: 5, validUntil: DateTime(2026, 11, 10));
      final lFuture = _lit('upcoming', weekday: 5, validFrom: DateTime(2026, 12, 1));
      final mActive = _mtg('active', weekday: 5, validFrom: from, validUntil: until);
      final mExpired = _mtg('expired', weekday: 5, validUntil: DateTime(2026, 11, 10));

      final prompt = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(
          nameAr: 'كنيسة',
          nameEn: 'Church',
          addressAr: 'العنوان',
          addressEn: 'Address',
        ),
        liturgies: [lActive, lExpired, lFuture],
        seasons: const [],
        meetings: [mActive, mExpired],
        activities: const [],
        facilities: const [],
        now: _cairo(2026, 11, 20, 12, 0), // Friday inside [Nov 15, Nov 25]
      ));
      expect(prompt, contains('Liturgy active'));
      expect(prompt, isNot(contains('Liturgy expired')));
      expect(prompt, isNot(contains('Liturgy upcoming')));
      expect(prompt, contains('Meeting active'));
      expect(prompt, isNot(contains('Meeting expired')));
    });
  });

  group('isExpiredAdminDoc and validateDocument (#163)', () {
    test('isExpiredAdminDoc marks regular liturgies and weekly meetings expired when validUntil < today Cairo', () {
      final nowCairo = _cairo(2026, 11, 20, 14, 0);
      // Yesterday -> expired
      expect(
        isExpiredAdminDoc('liturgies', {'weekday': 5, 'start': '07:00', 'validUntil': DateTime(2026, 11, 19)}, nowCairo),
        isTrue,
      );
      expect(
        isExpiredAdminDoc('meetings', {'weekday': 5, 'start': '18:00', 'validUntil': DateTime(2026, 11, 19)}, nowCairo),
        isTrue,
      );
      // Today -> NOT expired (inclusive)
      expect(
        isExpiredAdminDoc('liturgies', {'weekday': 5, 'start': '07:00', 'validUntil': DateTime(2026, 11, 20)}, nowCairo),
        isFalse,
      );
      expect(
        isExpiredAdminDoc('meetings', {'weekday': 5, 'start': '18:00', 'validUntil': DateTime(2026, 11, 20)}, nowCairo),
        isFalse,
      );
      // Ignored on seasonal / dated liturgies and non-weekly meetings
      expect(
        isExpiredAdminDoc(
          'liturgies',
          {'weekday': 5, 'seasonKey': 'nativity', 'start': '07:00', 'validUntil': DateTime(2026, 11, 19)},
          nowCairo,
        ),
        isFalse,
      );
      expect(
        isExpiredAdminDoc(
          'liturgies',
          {'date': DateTime(2026, 11, 25), 'start': '07:00', 'validUntil': DateTime(2026, 11, 19)},
          nowCairo,
        ),
        isFalse,
      );
      expect(
        isExpiredAdminDoc('meetings', {'stage': 'youth', 'validUntil': DateTime(2026, 11, 19)}, nowCairo),
        isFalse,
      );
    });

    test('validateDocument rejects validUntil < validFrom with endDateBeforeStart on liturgies and meetings', () {
      final litDef = collectionById('liturgies')!;
      final mtgDef = collectionById('meetings')!;

      expect(
        validateDocument(litDef, {
          'nameAr': 'قداس',
          'weekday': 5,
          'start': '07:00',
          'validFrom': DateTime(2026, 11, 20),
          'validUntil': DateTime(2026, 11, 19),
        }),
        'endDateBeforeStart',
      );
      expect(
        validateDocument(mtgDef, {
          'stage': 'youth',
          'nameAr': 'اجتماع',
          'weekday': 5,
          'validFrom': DateTime(2026, 11, 20),
          'validUntil': DateTime(2026, 11, 19),
        }),
        'endDateBeforeStart',
      );

      // Equal dates (single-day inclusive) and valid order are accepted
      expect(
        validateDocument(litDef, {
          'nameAr': 'قداس',
          'weekday': 5,
          'start': '07:00',
          'validFrom': DateTime(2026, 11, 20),
          'validUntil': DateTime(2026, 11, 20),
        }),
        isNull,
      );
      expect(
        validateDocument(mtgDef, {
          'stage': 'youth',
          'nameAr': 'اجتماع',
          'weekday': 5,
          'validFrom': DateTime(2026, 11, 20),
          'validUntil': DateTime(2026, 11, 25),
        }),
        isNull,
      );
    });
  });

  group('ValidityWindow (PR 8.2f)', () {
    test('normalizes Cairo calendar bounds and checks contains', () {
      final w = ValidityWindow(
        validFrom: _cairo(2026, 11, 10, 14, 0),
        validUntil: _cairo(2026, 11, 12, 8, 0),
      );
      expect(w.fromCal, DateTime(2026, 11, 10));
      expect(w.contains(_cairo(2026, 11, 9, 23, 59)), isFalse);
      expect(w.contains(_cairo(2026, 11, 10, 0, 1)), isTrue);
    });

    test('checks isExpired and inverted bounds', () {
      final w = ValidityWindow(
        validFrom: _cairo(2026, 11, 10, 14, 0),
        validUntil: _cairo(2026, 11, 12, 8, 0),
      );
      expect(w.isExpired(DateTime(2026, 11, 12)), isFalse);
      expect(w.isExpired(DateTime(2026, 11, 13)), isTrue);

      final inverted = ValidityWindow(
        validFrom: _cairo(2026, 11, 15, 0, 0),
        validUntil: _cairo(2026, 11, 10, 0, 0),
      );
      expect(inverted.isInverted, isTrue);
      expect(inverted.contains(_cairo(2026, 11, 12, 12, 0)), isFalse);
    });
  });
}
