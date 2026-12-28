import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/schedule_snapshot.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:flutter_test/flutter_test.dart';

/// Typed liturgy inputs for schedule index equivalence tests.
final class LiturgyFixture {
  const LiturgyFixture({
    required this.id,
    this.type = 'mass',
    this.weekday,
    this.date,
    this.validFrom,
    this.validUntil,
    this.start = '08:00',
    this.end = '10:00',
    this.placeAr = 'الكنيسة الكبرى',
    this.placeEn = 'Main Church',
    this.seasonKey,
    this.order = 0,
    this.sample = false,
    this.replacesDay = false,
    this.visible = true,
  });

  final String id;
  final String type;
  final int? weekday;
  final DateTime? date;
  final DateTime? validFrom;
  final DateTime? validUntil;
  final String start;
  final String end;
  final String placeAr;
  final String placeEn;
  final String? seasonKey;
  final int order;
  final bool sample;
  final bool replacesDay;
  final bool visible;

  Liturgy build() => Liturgy(
        id: id,
        type: type,
        nameAr: id,
        nameEn: id,
        weekday: weekday,
        date: date,
        validFrom: validFrom,
        validUntil: validUntil,
        start: start,
        end: end,
        placeAr: placeAr,
        placeEn: placeEn,
        seasonKey: seasonKey,
        order: order,
        sample: sample,
        replacesDay: replacesDay,
        visible: visible,
      );
}

Liturgy lit(LiturgyFixture spec) => spec.build();

/// Typed season inputs for schedule index equivalence tests.
final class SeasonFixture {
  const SeasonFixture({
    required this.id,
    required this.key,
    this.startsAt,
    this.endsAt,
    this.active = true,
    this.replacesRegular = true,
    this.replaceDates = const [],
    this.replaceWeekdays = const [],
    this.announceUpcoming = true,
    this.announceFrom,
  });

  final String id;
  final String key;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool active;
  final bool replacesRegular;
  final List<String> replaceDates;
  final List<int> replaceWeekdays;
  final bool announceUpcoming;
  final DateTime? announceFrom;

  Season build() => Season(
        id: id,
        key: key,
        nameAr: id,
        nameEn: id,
        startsAt: startsAt,
        endsAt: endsAt,
        active: active,
        replacesRegular: replacesRegular,
        replaceDates: replaceDates,
        replaceWeekdays: replaceWeekdays,
        announceUpcoming: announceUpcoming,
        announceFrom: announceFrom,
      );
}

Season sea(SeasonFixture spec) => spec.build();

List<String> _occKeys(Iterable<LiturgyOccurrence> list) => [
      for (final o in list)
        '${o.liturgy.id}@${o.start.millisecondsSinceEpoch}-${o.end.millisecondsSinceEpoch}:${o.dayOffset}',
    ];

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('MergedTimeIntervals', () {
    test('empty, single, overlapping, touching, and disjoint intervals', () {
      expect(MergedTimeIntervals.empty.isEmpty, isTrue);
      expect(MergedTimeIntervals.empty.overlapsMs(0, 100), isFalse);

      final day = CairoTime.at(2026, 6, 1);
      final o1 = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'a', weekday: 1, start: '06:00', end: '08:00')), day, 0)!;
      final o2 = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'b', weekday: 1, start: '07:30', end: '09:30')), day, 0)!;
      final o3 = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'c', weekday: 1, start: '09:30', end: '11:00')), day, 0)!;
      final o4 = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'd', weekday: 1, start: '14:00', end: '16:00')), day, 0)!;

      final merged = MergedTimeIntervals.fromOccurrences([o4, o2, o1, o3]);
      expect(merged.isEmpty, isFalse);

      // Inside merged [06:00, 11:00)
      final probeHit = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'p1', weekday: 1, start: '08:30', end: '10:00')), day, 0)!;
      expect(merged.overlapsOccurrence(probeHit), isTrue);

      // Gap [11:00, 14:00) — touching endpoints must not overlap
      final probeGap = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'p2', weekday: 1, start: '11:00', end: '14:00')), day, 0)!;
      expect(merged.overlapsOccurrence(probeGap), isFalse);

      // Touching start of [14:00, 16:00)
      final probeHit2 = buildLiturgyOccurrence(lit(LiturgyFixture(id: 'p3', weekday: 1, start: '15:59', end: '17:00')), day, 0)!;
      expect(merged.overlapsOccurrence(probeHit2), isTrue);
    });
  });

  group('ScheduleIndex differential equivalence', () {
    test('Cairo DST spring-forward (2026-04-24) and fall-back (2026-10-29) overnight vigils and parallelServices', () {
      final dstSeasonSpring = sea(SeasonFixture(
        id: 'spring-vigil',
        key: 'spring_vigil',
        startsAt: CairoTime.at(2026, 4, 23, 0),
        endsAt: CairoTime.at(2026, 4, 25, 0),
        replacesRegular: false,
      ));
      final dstSeasonFall = sea(SeasonFixture(
        id: 'fall-vigil',
        key: 'fall_vigil',
        startsAt: CairoTime.at(2026, 10, 28, 0),
        endsAt: CairoTime.at(2026, 10, 30, 0),
        replacesRegular: false,
      ));
      final lits = [
        // Spring forward night: Thu Apr 23 22:00 -> Fri Apr 24 03:00
        lit(LiturgyFixture(id: 'vigil-spring', seasonKey: 'spring_vigil', date: DateTime(2026, 4, 23), start: '22:00', end: '03:00', placeAr: 'الكنيسة الكبرى')),
        lit(LiturgyFixture(id: 'early-spring', weekday: 5, start: '02:00', end: '04:00', placeAr: 'قاعة الأنبا موسى')),
        lit(LiturgyFixture(id: 'dated-parallel-spring', date: DateTime(2026, 4, 24), start: '02:00', end: '04:00', placeAr: 'قاعة العذراء')),
        // Fall back night: Thu Oct 29 22:00 -> Fri Oct 30 03:00
        lit(LiturgyFixture(id: 'vigil-fall', seasonKey: 'fall_vigil', date: DateTime(2026, 10, 29), start: '22:00', end: '03:00', placeAr: 'الكنيسة الكبرى')),
        lit(LiturgyFixture(id: 'early-fall', weekday: 5, start: '02:00', end: '04:00', placeAr: 'قاعة الأنبا موسى')),
        lit(LiturgyFixture(id: 'dated-parallel-fall', date: DateTime(2026, 10, 30), start: '02:00', end: '04:00', placeAr: 'قاعة العذراء')),
      ];
      final seasons = [dstSeasonSpring, dstSeasonFall];
      final idx = ScheduleIndex(liturgies: lits, seasons: seasons);

      for (final startDay in [CairoTime.at(2026, 4, 22), CairoTime.at(2026, 10, 28)]) {
        final rangeOut = occurrencesForDayRange(
          liturgies: lits,
          seasons: seasons,
          startDay: startDay,
          dayCount: 4,
          now: startDay,
          index: idx,
        );
        final individual = <LiturgyOccurrence>[
          for (var d = 0; d < 4; d++)
            ...occurrencesForDay(
              liturgies: lits,
              seasons: seasons,
              day: CairoTime.at(startDay.year, startDay.month, startDay.day + d),
              dayOffset: d,
              now: startDay,
            ),
        ];
        expect(_occKeys(rangeOut), equals(_occKeys(individual)));

        // Verify dated overnight vigil pairs with next-day early service across DST boundary
        final parallels = parallelServices(lits);
        expect(parallels['vigil-spring']?.map((l) => l.id), contains('dated-parallel-spring'));
        expect(parallels['vigil-fall']?.map((l) => l.id), contains('dated-parallel-fall'));
      }
    });

    test('overnight vigil spanning season end boundary at 00:00 stays consistent across range sweep and snapshot', () {
      final endingSeason = sea(SeasonFixture(
        id: 'feast-eve',
        key: 'feast_eve',
        startsAt: CairoTime.at(2026, 5, 1, 0),
        endsAt: CairoTime.at(2026, 5, 2, 0), // ends at midnight May 2
        replacesRegular: false,
      ));
      final lits = [
        lit(LiturgyFixture(id: 'eve-vigil', seasonKey: 'feast_eve', date: DateTime(2026, 5, 1), start: '21:00', end: '04:30', placeAr: 'الكنيسة الكبرى')),
        lit(LiturgyFixture(id: 'reg-early', weekday: 6, start: '04:00', end: '06:00', placeAr: 'الكنيسة الكبرى')),
        lit(LiturgyFixture(id: 'reg-late', weekday: 6, start: '08:00', end: '10:00', placeAr: 'قاعة الأنبا موسى')),
      ];
      final seasons = [endingSeason];
      final idx = ScheduleIndex(liturgies: lits, seasons: seasons);
      final may2Morning = CairoTime.at(2026, 5, 2, 2 * 60); // 02:00 on May 2

      // Range sweep starting May 1 -> May 2
      final rangeOut = occurrencesForDayRange(
        liturgies: lits,
        seasons: seasons,
        startDay: CairoTime.at(2026, 5, 1),
        dayCount: 2,
        now: may2Morning,
        index: idx,
      );
      final directMay1 = occurrencesForDay(liturgies: lits, seasons: seasons, day: CairoTime.at(2026, 5, 1), dayOffset: 0, now: may2Morning);
      final directMay2 = occurrencesForDay(liturgies: lits, seasons: seasons, day: CairoTime.at(2026, 5, 2), dayOffset: 1, now: may2Morning);
      expect(_occKeys(rangeOut), equals(_occKeys([...directMay1, ...directMay2])));
      // Early regular mass (04:00) is suppressed by carryover vigil (ends 04:30), late (08:00) survives
      expect(directMay2.map((o) => o.liturgy.id), equals(['reg-late']));

      // Snapshot on May 2 at 02:00 shows eve-vigil as ongoingFromPreviousDay
      final source = ScheduleSource(liturgies: lits, seasons: seasons, includeUnannounced: false);
      final snapIndexed = resolveDayScheduleSnapshot(source, day: CairoTime.at(2026, 5, 2), simInstant: may2Morning, index: idx);
      final snapFresh = resolveDayScheduleSnapshot(source, day: CairoTime.at(2026, 5, 2), simInstant: may2Morning);
      expect(snapIndexed.ongoingFromPreviousDay.map((o) => o.liturgy.id), equals(['eve-vigil']));
      expect(_occKeys(snapIndexed.occurrences), equals(_occKeys(snapFresh.occurrences)));
      expect(snapIndexed.supersededRegular.map((l) => l.id), equals(['reg-early']));
    });

    test('parallelSeasonalServices handles disjoint, touching exclusive endsAt, overlapping, and open-ended seasons', () {
      final s1 = sea(SeasonFixture(id: 's1', key: 'k1', startsAt: CairoTime.at(2026, 3, 1), endsAt: CairoTime.at(2026, 4, 1)));
      final s2Touching = sea(SeasonFixture(id: 's2', key: 'k2', startsAt: CairoTime.at(2026, 4, 1), endsAt: CairoTime.at(2026, 5, 1)));
      final s3Overlap = sea(SeasonFixture(id: 's3', key: 'k3', startsAt: CairoTime.at(2026, 3, 15), endsAt: CairoTime.at(2026, 4, 15)));
      final s4Open = sea(SeasonFixture(id: 's4', key: 'k4', startsAt: null, endsAt: null));

      final l1 = lit(LiturgyFixture(id: 'l1', seasonKey: 'k1', weekday: 5, start: '08:00', end: '10:00', placeAr: 'قاعة ١'));
      final l2 = lit(LiturgyFixture(id: 'l2', seasonKey: 'k2', weekday: 5, start: '08:00', end: '10:00', placeAr: 'قاعة ٢'));
      final l3 = lit(LiturgyFixture(id: 'l3', seasonKey: 'k3', weekday: 5, start: '08:00', end: '10:00', placeAr: 'قاعة ٣'));
      final l4 = lit(LiturgyFixture(id: 'l4', seasonKey: 'k4', weekday: 5, start: '08:00', end: '10:00', placeAr: 'قاعة ٤'));
      final l1SameSeason = lit(LiturgyFixture(id: 'l1b', seasonKey: 'k1', weekday: 5, start: '08:30', end: '10:30', placeAr: 'قاعة ٥'));

      final grouped = <Season, List<Liturgy>>{
        s1: [l1, l1SameSeason],
        s2Touching: [l2],
        s3Overlap: [l3],
        s4Open: [l4],
      };

      final result = parallelSeasonalServices(grouped);
      // s1 & s2Touching touch at Apr 1 (exclusive endsAt) -> must NOT pair
      expect(result['l1']?.map((l) => l.id), isNot(contains('l2')));
      expect(result['l2']?.map((l) => l.id), isNot(contains('l1')));
      // s1 & s1SameSeason same season -> MUST pair
      expect(result['l1']?.map((l) => l.id), contains('l1b'));
      // s1 & s3Overlap overlap -> MUST pair
      expect(result['l1']?.map((l) => l.id), contains('l3'));
      // s2Touching & s3Overlap overlap -> MUST pair
      expect(result['l2']?.map((l) => l.id), contains('l3'));
      // s4Open (open-ended null bounds) overlaps everything -> MUST pair with all
      expect(result['l4']?.map((l) => l.id).toSet(), equals({'l1', 'l1b', 'l2', 'l3'}));
    });

    test('resolveDayScheduleSnapshot preserves includeUnannounced: false for supersededRegular and sweep-line parallels', () {
      // Unannounced future season (announceUpcoming: false) active on preview day 2026-06-10
      // while simInstant is BEFORE startsAt (2026-06-01) so isSeasonAnnounced is false!
      final unannounced = sea(SeasonFixture(
        id: 'future-unannounced',
        key: 'future_u',
        startsAt: CairoTime.at(2026, 6, 10, 0),
        endsAt: CairoTime.at(2026, 6, 12, 0),
        replacesRegular: true,
        announceUpcoming: false,
      ));
      final lits = [
        lit(LiturgyFixture(id: 'reg-wed-1', weekday: 3, start: '07:00', end: '09:00', placeAr: 'الكنيسة الكبرى')),
        lit(LiturgyFixture(id: 'reg-wed-2', weekday: 3, start: '07:30', end: '09:30', placeAr: 'قاعة الأنبا موسى')),
        lit(LiturgyFixture(id: 'seas-wed-1', seasonKey: 'future_u', date: DateTime(2026, 6, 10), start: '08:00', end: '10:00', placeAr: 'الكنيسة الكبرى')),
        lit(LiturgyFixture(id: 'seas-wed-2', seasonKey: 'future_u', date: DateTime(2026, 6, 10), start: '08:30', end: '10:30', placeAr: 'قاعة العذراء')),
      ];
      final seasons = [unannounced];
      final idx = ScheduleIndex(liturgies: lits, seasons: seasons);
      final source = ScheduleSource(liturgies: lits, seasons: seasons, includeUnannounced: true);

      final previewDay = CairoTime.at(2026, 6, 10);
      final simBeforeStart = CairoTime.at(2026, 6, 1, 9 * 60);
      final snap = resolveDayScheduleSnapshot(source, day: previewDay, simInstant: simBeforeStart, index: idx);

      // With includeUnannounced: true, occurrences show the unannounced season's services
      expect(snap.occurrences.map((o) => o.liturgy.id), equals(['seas-wed-1', 'seas-wed-2']));
      // supersededRegular MUST still evaluate with includeUnannounced: false -> regular masses are NOT superseded at simBeforeStart
      expect(snap.supersededRegular, isEmpty);

      // Verify sweep-line parallelByOccurrenceKey matches parallelOccurrencesOf for every shown occurrence
      final around = occurrencesAround(
        liturgies: lits,
        seasons: seasons,
        day: previewDay,
        dayOffset: 0,
        now: simBeforeStart,
        includeUnannounced: true,
      );
      for (final o in [...snap.ongoingFromPreviousDay, ...snap.occurrences]) {
        final expected = parallelOccurrencesOf(o, around, source.opts);
        final actual = snap.parallelByOccurrenceKey[occurrenceSnapshotKey(o)] ?? const [];
        expect(_occKeys(actual), equals(_occKeys(expected)));
      }
    });

    test('weekday-shifted fasts (replaceWeekdays), feast-night replaceDates, and regular replacesDay', () {
      final lent = sea(SeasonFixture(
        id: 'lent',
        key: 'lent',
        startsAt: CairoTime.at(2026, 2, 16, 0),
        endsAt: CairoTime.at(2026, 4, 4, 0),
        replacesRegular: false,
        replaceWeekdays: const [1, 2, 3, 4, 5],
        replaceDates: const ['2026-03-29'], // Sunday feast override
      ));
      final lits = [
        lit(LiturgyFixture(id: 'reg-mon', weekday: 1, start: '07:00', end: '09:00')),
        lit(LiturgyFixture(id: 'reg-sun', weekday: 7, start: '07:00', end: '09:00')),
        lit(LiturgyFixture(id: 'reg-sat-1', weekday: 6, start: '07:00', end: '09:00')),
        lit(LiturgyFixture(id: 'reg-sat-2', weekday: 6, start: '09:00', end: '11:00', sample: true)),
        lit(LiturgyFixture(id: 'reg-sat-override', date: DateTime(2026, 3, 28), start: '08:00', end: '10:00', replacesDay: true)),
        lit(LiturgyFixture(id: 'lent-mon', seasonKey: 'lent', weekday: 1, start: '12:00', end: '14:00')),
        lit(LiturgyFixture(id: 'lent-annunc', seasonKey: 'lent', date: DateTime(2026, 3, 29), start: '08:00', end: '10:00')),
      ];
      final seasons = [lent];
      final idx = ScheduleIndex(liturgies: lits, seasons: seasons);
      final now = CairoTime.at(2026, 3, 20, 8 * 60);

      for (final day in [
        CairoTime.at(2026, 3, 23), // Mon: replaced by replaceWeekdays
        CairoTime.at(2026, 3, 28), // Sat: regular replacesDay hides reg-sat-1 & reg-sat-2
        CairoTime.at(2026, 3, 29), // Sun: replaced by replaceDates
        CairoTime.at(2026, 3, 22), // Sun: regular stays
      ]) {
        final occIdx = occurrencesForDay(liturgies: lits, seasons: seasons, day: day, dayOffset: 0, now: now, index: idx);
        final occRaw = occurrencesForDay(liturgies: lits, seasons: seasons, day: day, dayOffset: 0, now: now);
        expect(_occKeys(occIdx), equals(_occKeys(occRaw)));

        final supIdx = regularSupersededOn(liturgies: lits, seasons: seasons, day: day, now: now, index: idx);
        final supRaw = regularSupersededOn(liturgies: lits, seasons: seasons, day: day, now: now);
        expect(supIdx.map((l) => l.id), equals(supRaw.map((l) => l.id)));
      }
    });

    test('seasons longer than 400 days enforce exact 400-day horizon in seasonalSchedule and seasonListExceptions', () {
      // 405-day season starting Monday 2026-01-05 (day 0) -> day 399 is 2027-02-08 (Monday), day 406 is 2027-02-15 (Monday)
      final longSeason = sea(SeasonFixture(
        id: 'long-sample',
        key: 'long_s',
        startsAt: CairoTime.at(2026, 1, 5, 0),
        endsAt: CairoTime.at(2027, 2, 20, 23 * 60),
      ));
      final overridingSeason = sea(SeasonFixture(
        id: 'other-real',
        key: 'other_r',
        startsAt: CairoTime.at(2026, 1, 1, 0),
        endsAt: CairoTime.at(2027, 3, 1, 0),
      ));
      final sampleMon = lit(LiturgyFixture(id: 'sample-mon', seasonKey: 'long_s', weekday: 1, start: '08:00', end: '10:00', sample: true));
      // Real service in another season on EVERY Monday -> hides sampleMon on all days in [0..399],
      // but because longSeason extends past 400 days, _hasVisibleWeekdayInWindow must still return true!
      final blockerMon = lit(LiturgyFixture(id: 'blocker-mon', seasonKey: 'other_r', weekday: 1, start: '08:00', end: '10:00', sample: false));

      final lits = [sampleMon, blockerMon];
      final seasons = [longSeason, overridingSeason];
      final idx = ScheduleIndex(liturgies: lits, seasons: seasons);

      final sched = seasonalSchedule([longSeason], lits, context: seasons, index: idx);
      expect(sched[longSeason]?.map((l) => l.id), equals(['sample-mon']));

      // seasonListExceptions must cap at 400 days (days 0..399 from 2026-01-05 = 2027-02-08 inclusive, not 2027-02-15)
      final excs = seasonListExceptions(sampleMon, longSeason, lits, seasons: seasons, index: idx);
      expect(excs.first.date, equals(DateTime(2026, 1, 5)));
      expect(excs.last.date, equals(DateTime(2027, 2, 8)));
      expect(excs.length, equals(58)); // Mondays at day 0, 7, ..., 399 (399 / 7 + 1 = 58)
    });

    test('computeLiturgyOccurrences 60-day sweep matches day-by-day occurrencesForDay', () {
      final season = sea(SeasonFixture(
        id: 'kiahk',
        key: 'kiahk',
        startsAt: CairoTime.at(2026, 12, 10, 0),
        endsAt: CairoTime.at(2027, 1, 7, 0),
        replacesRegular: false,
      ));
      final lits = [
        lit(LiturgyFixture(id: 'kiahk-sat-vigil', seasonKey: 'kiahk', weekday: 6, start: '21:00', end: '04:00')),
        lit(LiturgyFixture(id: 'reg-sun-early', weekday: 7, start: '03:00', end: '05:00')),
        lit(LiturgyFixture(id: 'reg-sun-late', weekday: 7, start: '08:00', end: '10:00')),
        lit(LiturgyFixture(id: 'reg-wed', weekday: 3, start: '07:00', end: '09:00')),
      ];
      final seasons = [season];
      final cNow = CairoTime.at(2026, 12, 1, 8 * 60);

      final swept = computeLiturgyOccurrences(lits, seasons, cNow);
      final direct = <LiturgyOccurrence>[
        for (var d = 0; d < 60; d++)
          ...occurrencesForDay(
            liturgies: lits,
            seasons: seasons,
            day: CairoTime.at(cNow.year, cNow.month, cNow.day + d),
            dayOffset: d,
            now: cNow,
          ),
      ];
      expect(_occKeys(swept), equals(_occKeys(direct)));
    });

    test('computeLiturgyOccurrences suppresses regular liturgies for unannounced active future replacing seasons while ignoring drafts and honoring mid-day startsAt', () {
      // Planning from Sunday 2026-04-05 06:00 Cairo.
      final cNow = CairoTime.at(2026, 4, 5, 6 * 60);

      // Active replacing season starting Sunday 2026-04-12 at 12:00 (mid-day) with announceUpcoming: false.
      final unannouncedHolyWeek = sea(SeasonFixture(
        id: 'hw-unannounced',
        key: 'holy_week',
        startsAt: CairoTime.at(2026, 4, 12, 12 * 60),
        endsAt: CairoTime.at(2026, 4, 18, 23 * 60 + 59),
        active: true,
        replacesRegular: true,
        announceUpcoming: false,
      ));

      // Active replacing season starting Wednesday 2026-04-22 with announceUpcoming: true but future announceFrom.
      final futureAnnounceSeason = sea(SeasonFixture(
        id: 'future-announce',
        key: 'revival',
        startsAt: CairoTime.at(2026, 4, 22, 0),
        endsAt: CairoTime.at(2026, 4, 23, 0),
        active: true,
        replacesRegular: true,
        announceUpcoming: true,
        announceFrom: CairoTime.at(2026, 4, 20, 0),
      ));

      // Inactive draft replacing season covering Wednesday 2026-04-29: must be ignored.
      final inactiveDraft = sea(SeasonFixture(
        id: 'draft-season',
        key: 'draft',
        startsAt: CairoTime.at(2026, 4, 29, 0),
        endsAt: CairoTime.at(2026, 4, 30, 0),
        active: false,
        replacesRegular: true,
        announceUpcoming: false,
      ));

      final lits = [
        lit(LiturgyFixture(id: 'reg-sun-morning', weekday: 7, start: '08:00', end: '10:00')),
        lit(LiturgyFixture(id: 'reg-sun-evening', weekday: 7, start: '18:00', end: '20:00')),
        lit(LiturgyFixture(id: 'reg-wed', weekday: 3, start: '07:00', end: '09:00')),
        // Visible seasonal prayers inside each active replacing season's window (on other days/times)
        // so the season is effective while leaving the tested regular-mass slots replaced.
        lit(LiturgyFixture(
          id: 'hw-pascha-mon',
          seasonKey: 'holy_week',
          date: DateTime.utc(2026, 4, 13),
          start: '17:00',
          end: '20:00',
        )),
        lit(LiturgyFixture(
          id: 'revival-evening',
          seasonKey: 'revival',
          date: DateTime.utc(2026, 4, 22),
          start: '18:00',
          end: '20:00',
        )),
        lit(LiturgyFixture(
          id: 'draft-prayer',
          seasonKey: 'draft',
          date: DateTime.utc(2026, 4, 29),
          start: '18:00',
          end: '20:00',
        )),
      ];

      final occs = computeLiturgyOccurrences(
        lits,
        [unannouncedHolyWeek, futureAnnounceSeason, inactiveDraft],
        cNow,
      );

      bool hasOcc(String id, String iso) =>
          occs.any((o) => o.liturgy.id == id && isoDate(o.start) == iso);

      // Mid-day startsAt on 2026-04-12 12:00: 08:00 regular mass is preserved, 18:00 is suppressed.
      expect(hasOcc('reg-sun-morning', '2026-04-12'), isTrue);
      expect(hasOcc('reg-sun-evening', '2026-04-12'), isFalse);

      // Wednesday 2026-04-15 is inside unannouncedHolyWeek -> suppressed.
      expect(hasOcc('reg-wed', '2026-04-15'), isFalse);

      // Wednesday 2026-04-22 is inside futureAnnounceSeason (future announceFrom) -> suppressed.
      expect(hasOcc('reg-wed', '2026-04-22'), isFalse);

      // Wednesday 2026-04-29 is inside inactiveDraft (active: false) -> preserved.
      expect(hasOcc('reg-wed', '2026-04-29'), isTrue);
    });
  });
}
