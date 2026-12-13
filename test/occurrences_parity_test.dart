import 'dart:convert';
import 'dart:io';

import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/push.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('60-day calendar parity suite (ADR-060)', () {
    final fixtureFile = File('test/fixtures/occurrences_parity_60d.json');
    late List<dynamic> fixture;

    setUpAll(() {
      expect(fixtureFile.existsSync(), isTrue, reason: 'fixture file must exist');
      fixture = jsonDecode(fixtureFile.readAsStringSync()) as List<dynamic>;
    });

    test('fixture contains expected occurrences across 60 days', () {
      expect(fixture.length, 21);
    });

    test('topicKey, sourceOf, and CairoTime match 100% with fixture data', () {
      for (final item in fixture.cast<Map<String, dynamic>>()) {
        final rawKey = item['rawEventKey'] as String;
        final expectedTopicKey = item['topicKey'] as String;
        final expectedSource = item['source'] as String;
        final cairoDate = item['cairoDate'] as String;
        final start = item['start'] as String;
        final expectedUtc = item['startsAtUtc'] as String;

        // 1. Topic key parity
        expect(topicKey(rawKey), equals(expectedTopicKey), reason: 'topicKey mismatch for $rawKey');

        // 2. Source mapping parity
        expect(PushSettings.sourceOf(rawKey), equals(expectedSource), reason: 'source mismatch for $rawKey');

        // 3. Cairo wall-time to UTC instant parity
        final parts = cairoDate.split('-').map(int.parse).toList();
        final timeParts = start.split(':').map(int.parse).toList();
        final cairoInstant = CairoTime.at(parts[0], parts[1], parts[2], timeParts[0] * 60 + timeParts[1]);
        expect(cairoInstant.toUtc().toIso8601String(), equals(expectedUtc),
            reason: 'UTC instant mismatch on $cairoDate $start (DST check)');
      }
    });

    test('DST transition verification: pre-DST vs post-DST UTC shifts', () {
      final preDst = fixture.firstWhere((it) => it['cairoDate'] == '2027-04-23' && it['start'] == '06:30');
      final postDst = fixture.firstWhere((it) => it['cairoDate'] == '2027-04-30' && it['start'] == '06:30');

      expect(preDst['startsAtUtc'], equals('2027-04-23T04:30:00.000Z'));
      expect(postDst['startsAtUtc'], equals('2027-04-30T03:30:00.000Z'));
    });

    test('report-only 60-day schedule expansion Stopwatch microbenchmark (PR 8.2f)', () {
      final seedJson = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      final liturgies = [
        for (final e in (seedJson['liturgies'] as Map<String, dynamic>).entries)
          Liturgy.fromMap(e.key, e.value as Map<String, dynamic>),
      ];
      final seasons = [
        for (final e in (seedJson['seasons'] as Map<String, dynamic>).entries)
          Season.fromMap(e.key, e.value as Map<String, dynamic>),
      ];
      final startDay = CairoTime.at(2027, 4, 1, 0);
      final now = CairoTime.at(2027, 4, 1, 8 * 60);

      final swOccurrences = Stopwatch()..start();
      var totalOccurrences = 0;
      for (var iter = 0; iter < 10; iter++) {
        for (var offset = 0; offset < 60; offset++) {
          final day = CairoTime.at(startDay.year, startDay.month, startDay.day + offset);
          totalOccurrences += occurrencesForDay(
            liturgies: liturgies,
            seasons: seasons,
            day: day,
            dayOffset: offset,
            now: now,
          ).length;
        }
      }
      swOccurrences.stop();

      final window = ValidityWindow(
        validFrom: CairoTime.at(2027, 4, 15, 0),
        validUntil: CairoTime.at(2027, 5, 15, 0),
      );
      final swWeekly = Stopwatch()..start();
      DateTime? lastWeekly;
      for (var i = 0; i < 1000; i++) {
        lastWeekly = nextValidWeeklyStart(
          const [1, 3, 5, 7],
          7 * 60 + 30,
          now,
          window: window,
        );
      }
      swWeekly.stop();

      // Report-only (never assert wall-clock thresholds in CI).
      // ignore: avoid_print
      print('PR 8.2f Stopwatch: 10x60d occurrencesForDay=$totalOccurrences '
          '(${swOccurrences.elapsedMilliseconds} ms), '
          '1000x nextValidWeeklyStart=$lastWeekly (${swWeekly.elapsedMilliseconds} ms)');
      expect(totalOccurrences, greaterThan(0));
      expect(lastWeekly, isNotNull);
    });
  });

  group('Phase 10 PR-1a: half-open [startsAt, endsAt), Cairo DST & overnight vigil parity', () {
    final parityFile = File('test/fixtures/seasons_time_parity.json');
    late Map<String, dynamic> parity;

    setUpAll(() {
      parity = jsonDecode(parityFile.readAsStringSync()) as Map<String, dynamic>;
    });

    Season seasonFromFixture(Map<String, dynamic> m) => Season.fromMap(m['id'] as String, m);

    Liturgy litFromFixture(Map<String, dynamic> m) => Liturgy.fromMap(m['id'] as String, m);

    dynamic parseCairoDay(String iso) {
      final p = iso.split('-').map(int.parse).toList();
      return CairoTime.at(p[0], p[1], p[2]);
    }

    test('Holy Week -> Pascha 18:00 half-open transition: only Pascha active at 18:00', () {
      final t = parity['halfOpenTransition'] as Map<String, dynamic>;
      final hw = seasonFromFixture(t['holyWeek'] as Map<String, dynamic>);
      final pascha = seasonFromFixture(t['pascha'] as Map<String, dynamic>);
      final instant = DateTime.parse(t['boundaryInstant'] as String);
      final day = parseCairoDay(t['boundaryDate'] as String);
      final lits = [for (final l in t['liturgies'] as List) litFromFixture(l as Map<String, dynamic>)];

      expect(isSeasonActiveAt(hw, instant), isFalse);
      expect(isSeasonActiveAt(pascha, instant), isTrue);

      final occ = occurrencesForDay(
        liturgies: lits,
        seasons: [hw, pascha],
        day: day,
        dayOffset: 0,
        now: day,
      );
      expect(occ.map((o) => o.liturgy.id).toList(), equals(List<String>.from(t['expectedIds'] as List)));
    });

    test('season ending at 00:00 today has ended before today', () {
      final m = parity['midnightBoundary'] as Map<String, dynamic>;
      final s = seasonFromFixture(m['season'] as Map<String, dynamic>);
      final day = parseCairoDay(m['day'] as String);

      expect(seasonEndedBeforeToday(s, day), isTrue);
      expect(isSeasonActiveOnDay(s, day), isFalse);
    });

    test('Cairo DST spring-forward and fall-back calendar stepping & overnight vigil end', () {
      for (final raw in parity['cairoDstCases'] as List) {
        final c = raw as Map<String, dynamic>;
        final start = CairoTime.fromInstant(DateTime.parse(c['startInstant'] as String));
        final offset = c['offsetDays'] as int;
        final stepped = CairoTime.at(start.year, start.month, start.day + offset);
        final steppedIso =
            '${stepped.year}-${stepped.month.toString().padLeft(2, '0')}-${stepped.day.toString().padLeft(2, '0')}';
        expect(steppedIso, equals(c['expectedCairoDate']), reason: c['name'] as String);

        final endParts = (c['vigilEnd'] as String).split(':').map(int.parse).toList();
        final vigilEnd = CairoTime.at(start.year, start.month, start.day + 1, endParts[0] * 60 + endParts[1]);
        expect(vigilEnd.toUtc().toIso8601String(), equals(c['expectedVigilEndUtc']), reason: c['name'] as String);

        if (c['openEndedStart'] != null) {
          final openParts = (c['openEndedStart'] as String).split(':').map(int.parse).toList();
          final openLit = litFromFixture({
            'id': 'open-dst',
            'date': '2027-04-29',
            'start': c['openEndedStart'],
            'type': 'mass',
            'nameAr': 'سهرة',
            'nameEn': 'Vigil',
          });
          final occ = buildLiturgyOccurrence(openLit, CairoTime.at(start.year, start.month, start.day), 0);
          expect(occ, isNotNull);
          expect(occ!.end.toUtc().toIso8601String(), equals(c['expectedOpenEndedEndUtc']));
          expect(openParts.length, 2);
        }
      }
    });

    test('running overnight occurrence stays visible & suppresses 04:00 after season ends at 00:00', () {
      final s = seasonFromFixture({
        'id': 'ends-mid',
        'key': 'mary_fast',
        'active': true,
        'replacesRegular': false,
        'startsAt': '2027-05-01T00:00:00+03:00',
        'endsAt': '2027-05-02T00:00:00+03:00',
      });
      final vigil = litFromFixture({
        'id': 'vigil-mid',
        'seasonKey': 'mary_fast',
        'date': '2027-05-01',
        'start': '22:00',
        'end': '05:00',
        'type': 'mass',
        'nameAr': 'سهرة',
        'nameEn': 'Vigil',
      });
      final reg0400 = litFromFixture({
        'id': 'reg-0400-sun',
        'weekday': 7,
        'start': '04:00',
        'end': '06:00',
        'type': 'mass',
        'nameAr': 'قداس باكر',
        'nameEn': 'Early Mass',
      });
      final now = CairoTime.at(2027, 5, 2, 60); // 2027-05-02 01:00 Cairo (after endsAt 00:00)
      final next = computeNextMass(liturgies: [vigil, reg0400], seasons: [s], now: now);
      expect(next.happeningNow?.liturgy.id, equals('vigil-mid'));
      final occToday = occurrencesForDay(
        liturgies: [vigil, reg0400],
        seasons: [s],
        day: CairoTime.at(2027, 5, 2),
        dayOffset: 0,
        now: now,
      );
      expect(occToday.map((o) => o.liturgy.id), isNot(contains('reg-0400-sun')));
    });

    test('overnight vigil from day - 1 suppresses overlapping 04:00 regular service on day', () {
      final v = parity['overnightVigilSuppression'] as Map<String, dynamic>;
      final s = seasonFromFixture(v['season'] as Map<String, dynamic>);
      final day = parseCairoDay(v['day'] as String);
      final lits = [for (final l in v['liturgies'] as List) litFromFixture(l as Map<String, dynamic>)];

      final occ = occurrencesForDay(
        liturgies: lits,
        seasons: [s],
        day: day,
        dayOffset: 0,
        now: day,
      );
      expect(occ.map((o) => o.liturgy.id).toList(), equals(List<String>.from(v['expectedIdsOnDay'] as List)));
    });

    test('cross-season sample:true service is suppressed by overlapping real service of another season', () {
      final cs = parity['crossSeasonSampleSuppression'] as Map<String, dynamic>;
      final seasons = [for (final s in cs['seasons'] as List) seasonFromFixture(s as Map<String, dynamic>)];
      final day = parseCairoDay(cs['day'] as String);
      final lits = [for (final l in cs['liturgies'] as List) litFromFixture(l as Map<String, dynamic>)];

      final occ = occurrencesForDay(
        liturgies: lits,
        seasons: seasons,
        day: day,
        dayOffset: 0,
        now: day,
      );
      expect(occ.map((o) => o.liturgy.id).toList(), equals(List<String>.from(cs['expectedIdsOnDay'] as List)));
    });

    test('weekday-shifted fast: Great Lent replaces Mon–Fri, Sat/Sun stay regular, Annunciation overrides one date', () {
      final w = parity['shiftedFastWeekdays'] as Map<String, dynamic>;
      final season = seasonFromFixture(w['season'] as Map<String, dynamic>);
      final lits = [for (final l in w['liturgies'] as List) litFromFixture(l as Map<String, dynamic>)];

      for (final key in ['weekday', 'sunday']) {
        final c = w[key] as Map<String, dynamic>;
        final day = parseCairoDay(c['day'] as String);
        final occ = occurrencesForDay(
          liturgies: lits,
          seasons: [season],
          day: day,
          dayOffset: 0,
          now: day,
        );
        expect(occ.map((o) => o.liturgy.id).toList(), equals(List<String>.from(c['expectedIds'] as List)),
            reason: c['day'] as String);
      }

      final a = w['annunciation'] as Map<String, dynamic>;
      final annunciation = seasonFromFixture(a['season'] as Map<String, dynamic>);
      final aLits = [for (final l in a['liturgies'] as List) litFromFixture(l as Map<String, dynamic>)];
      final aDay = parseCairoDay(a['day'] as String);
      final aOcc = occurrencesForDay(
        liturgies: aLits,
        seasons: [annunciation],
        day: aDay,
        dayOffset: 0,
        now: aDay,
      );
      expect(aOcc.map((o) => o.liturgy.id).toList(), equals(List<String>.from(a['expectedIds'] as List)));
    });

    test("Jonah's Fast is its own key: generic fast liturgies never leak into it", () {
      final j = parity['jonahFastIsolation'] as Map<String, dynamic>;
      final season = seasonFromFixture(j['season'] as Map<String, dynamic>);
      final day = parseCairoDay(j['day'] as String);
      final lits = [for (final l in j['liturgies'] as List) litFromFixture(l as Map<String, dynamic>)];

      final occ = occurrencesForDay(
        liturgies: lits,
        seasons: [season],
        day: day,
        dayOffset: 0,
        now: day,
      );
      expect(occ.map((o) => o.liturgy.id).toList(), equals(List<String>.from(j['expectedIds'] as List)));
    });
  });

  group('ADR-174: deterministic real-season precedence', () {
    Liturgy makeLit(String id, String seasonKey, {String start = '08:00', String end = '10:00', DateTime? date}) =>
        Liturgy(
          id: id,
          type: 'mass',
          nameAr: 'خدمة $id',
          nameEn: 'Service $id',
          weekday: date == null ? 5 : null,
          date: date,
          start: start,
          end: end,
          seasonKey: seasonKey,
        );

    Season makeSeason(
      String id,
      String key, {
      DateTime? startsAt,
      DateTime? endsAt,
      bool replacesRegular = true,
    }) =>
        Season(
          id: id,
          key: key,
          nameAr: 'موسم $id',
          nameEn: 'Season $id',
          startsAt: startsAt,
          endsAt: endsAt,
          replacesRegular: replacesRegular,
        );

    test('replacing season suppresses overlapping additive real season at active times only', () {
      final day = CairoTime.at(2027, 4, 30);
      final replacing = makeSeason('hw', 'holy_week', startsAt: CairoTime.at(2027, 4, 25), endsAt: CairoTime.at(2027, 4, 30, 12 * 60));
      final additive = makeSeason('lent', 'great_lent', startsAt: CairoTime.at(2027, 3, 1), endsAt: CairoTime.at(2027, 5, 2), replacesRegular: false);
      final lits = [
        makeLit('hw-morning', 'holy_week', start: '08:00', end: '10:00'),
        makeLit('lent-morning', 'great_lent', start: '08:00', end: '10:00'),
        makeLit('lent-evening', 'great_lent', start: '18:00', end: '20:00'),
      ];
      final ids = occurrencesForDay(liturgies: lits, seasons: [additive, replacing], day: day, dayOffset: 0, now: day)
          .map((o) => o.liturgy.id)
          .toList();
      expect(ids, ['hw-morning', 'lent-evening']);
    });

    test('multiple replacing seasons pick bounded before unbounded, then shorter duration', () {
      final day = CairoTime.at(2027, 4, 30);
      final unbounded = makeSeason('unbounded', 'fast');
      final longBounded = makeSeason('long', 'great_lent', startsAt: CairoTime.at(2027, 3, 1), endsAt: CairoTime.at(2027, 5, 2));
      final shortBounded = makeSeason('short', 'holy_week', startsAt: CairoTime.at(2027, 4, 25), endsAt: CairoTime.at(2027, 5, 2));
      final lits = [
        makeLit('u-mass', 'fast'),
        makeLit('l-mass', 'great_lent'),
        makeLit('s-mass', 'holy_week'),
      ];
      final boundedVsUnbounded = occurrencesForDay(liturgies: lits, seasons: [unbounded, longBounded], day: day, dayOffset: 0, now: day)
          .map((o) => o.liturgy.id)
          .toList();
      final shorterWins = occurrencesForDay(liturgies: lits, seasons: [unbounded, longBounded, shortBounded], day: day, dayOffset: 0, now: day)
          .map((o) => o.liturgy.id)
          .toList();
      expect([boundedVsUnbounded, shorterWins], [['l-mass'], ['s-mass']]);
    });

    test('equal-duration replacing seasons tie-break by latest startsAt, then key, then id', () {
      final day = CairoTime.at(2027, 4, 30);
      final earlier = makeSeason('s-early', 'apostles', startsAt: CairoTime.at(2027, 4, 28), endsAt: CairoTime.at(2027, 5, 2));
      final later = makeSeason('s-late', 'summer', startsAt: CairoTime.at(2027, 4, 29), endsAt: CairoTime.at(2027, 5, 3));
      final sameA = makeSeason('s-b', 'epiphany', startsAt: CairoTime.at(2027, 4, 29), endsAt: CairoTime.at(2027, 5, 3));
      final sameId1 = makeSeason('id-a', 'epiphany', startsAt: CairoTime.at(2027, 4, 29), endsAt: CairoTime.at(2027, 5, 3));
      final lits = [
        makeLit('m-early', 'apostles'),
        makeLit('m-late', 'summer'),
        makeLit('m-epi', 'epiphany'),
      ];
      final latestWins = occurrencesForDay(liturgies: lits, seasons: [earlier, later], day: day, dayOffset: 0, now: day)
          .map((o) => o.liturgy.id)
          .toList();
      final keyWins = occurrencesForDay(liturgies: lits, seasons: [later, sameA], day: day, dayOffset: 0, now: day)
          .map((o) => o.liturgy.id)
          .toList();
      final idTie = occurrencesForDay(liturgies: lits, seasons: [sameA, sameId1], day: day, dayOffset: 0, now: day)
          .map((o) => o.liturgy.id)
          .toList();
      expect([latestWins, keyWins, idTie], [['m-late'], ['m-epi'], ['m-epi']]);
    });
  });
}
