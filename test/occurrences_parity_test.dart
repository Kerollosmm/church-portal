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
}
