import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/validators/admin_doc_validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('overlappingActiveSeasons — malformed vs blank vs overlapping dates', () {
    final sibling = AdminDoc('hw', {
      'key': SeasonKeys.holyWeek,
      'nameAr': 'أسبوع الآلام',
      'startsAt': CairoTime.at(2026, 4, 5, 0).toUtc(),
      'endsAt': CairoTime.at(2026, 4, 11, 23 * 60 + 59).toUtc(),
      'active': true,
    });
    final siblings = [sibling];

    test('short-circuits to empty list when startsAt or endsAt is malformed non-empty text', () {
      for (final bad in const ['2026-0', '2026-99-99', '2026-02-30', 'not-a-date', '2026-04-12 25:00']) {
        expect(
          overlappingActiveSeasons(
            {'active': true, 'startsAt': bad, 'endsAt': '2026-04-10 12:00'},
            existingDocs: siblings,
          ),
          isEmpty,
          reason: 'malformed startsAt=$bad in data',
        );
        expect(
          overlappingActiveSeasons(
            {'active': true, 'startsAt': '2026-04-06 00:00', 'endsAt': bad},
            existingDocs: siblings,
          ),
          isEmpty,
          reason: 'malformed endsAt=$bad in data',
        );
        expect(
          overlappingActiveSeasons(
            {'active': true, 'startsAt': null, 'endsAt': CairoTime.at(2026, 4, 10).toUtc()},
            existingDocs: siblings,
            rawStartsAt: bad,
          ),
          isEmpty,
          reason: 'malformed rawStartsAt=$bad',
        );
        expect(
          overlappingActiveSeasons(
            {'active': true, 'startsAt': CairoTime.at(2026, 4, 6).toUtc(), 'endsAt': null},
            existingDocs: siblings,
            rawEndsAt: bad,
          ),
          isEmpty,
          reason: 'malformed rawEndsAt=$bad',
        );
      }
    });

    test('preserves valid open-ended season behavior when startsAt or endsAt is intentionally blank or null', () {
      expect(
        overlappingActiveSeasons(
          {'active': true, 'startsAt': '', 'endsAt': CairoTime.at(2026, 4, 10).toUtc()},
          existingDocs: siblings,
        ),
        hasLength(1),
      );
      expect(
        overlappingActiveSeasons(
          {'active': true, 'startsAt': CairoTime.at(2026, 4, 6).toUtc(), 'endsAt': '   '},
          existingDocs: siblings,
        ),
        hasLength(1),
      );
      expect(
        overlappingActiveSeasons(
          {'active': true, 'startsAt': null, 'endsAt': null},
          existingDocs: siblings,
          rawStartsAt: '',
          rawEndsAt: '',
        ),
        hasLength(1),
      );
    });

    test('warns on truly overlapping valid dates and ignores non-overlapping valid dates', () {
      expect(
        overlappingActiveSeasons(
          {'active': true, 'startsAt': '2026-04-08 00:00', 'endsAt': '2026-04-15 23:59'},
          existingDocs: siblings,
        ),
        hasLength(1),
      );
      expect(
        overlappingActiveSeasons(
          {'active': true, 'startsAt': '2026-04-12 00:00', 'endsAt': '2026-04-17 23:59'},
          existingDocs: siblings,
        ),
        isEmpty,
      );
    });
  });

  group('evaluateSeasonReplaceGuardrails', () {
    final now = CairoTime.at(2026, 4, 1, 10).toUtc();

    Season mkSeason(String key, DateTime? start, DateTime? end, {bool replacesRegular = true}) => Season(
          id: 's-$key',
          key: key,
          nameAr: 'موسم',
          nameEn: 'Season',
          startsAt: start,
          endsAt: end,
          replacesRegular: replacesRegular,
        );

    test('returns no warnings when replacesRegular is false', () {
      final res = evaluateSeasonReplaceGuardrails(
        season: mkSeason('resurrection', CairoTime.at(2026, 4, 12).toUtc(), CairoTime.at(2026, 4, 17).toUtc(), replacesRegular: false),
        replacesRegular: false,
        linkedPrayerCount: 0,
        now: now,
      );
      expect(res.hasAnyWarning, isFalse);
      expect(res.zeroPrayersWarning, isFalse);
      expect(res.longReplaceDays, isNull);
    });

    test('fires both 0-prayer and >3-day warnings across resurrection/pascha and all other season keys', () {
      for (final key in const [
        'resurrection',
        SeasonKeys.pascha,
        SeasonKeys.holyWeek,
        SeasonKeys.greatLent,
        SeasonKeys.kiahk,
        SeasonKeys.revivalMoses,
      ]) {
        final fiveDays = evaluateSeasonReplaceGuardrails(
          season: mkSeason(key, CairoTime.at(2026, 4, 12).toUtc(), CairoTime.at(2026, 4, 17).toUtc()),
          replacesRegular: true,
          linkedPrayerCount: 0,
          now: now,
        );
        expect(fiveDays.zeroPrayersWarning, isTrue, reason: key);
        expect(fiveDays.longReplaceDays, 5, reason: key);
        expect(fiveDays.hasAnyWarning, isTrue, reason: key);
      }
    });

    test('triggers only zeroPrayersWarning for <=3 days with 0 prayers, and only longReplaceDays for >3 days with >=1 prayer', () {
      final shortZero = evaluateSeasonReplaceGuardrails(
        season: mkSeason(SeasonKeys.pascha, CairoTime.at(2026, 4, 12).toUtc(), CairoTime.at(2026, 4, 15).toUtc()),
        replacesRegular: true,
        linkedPrayerCount: 0,
        now: now,
      );
      expect(shortZero.zeroPrayersWarning, isTrue);
      expect(shortZero.longReplaceDays, isNull);

      final longWithPrayers = evaluateSeasonReplaceGuardrails(
        season: mkSeason(SeasonKeys.pascha, CairoTime.at(2026, 4, 12).toUtc(), CairoTime.at(2026, 4, 17).toUtc()),
        replacesRegular: true,
        linkedPrayerCount: 3,
        now: now,
      );
      expect(longWithPrayers.zeroPrayersWarning, isFalse);
      expect(longWithPrayers.longReplaceDays, 5);

      final shortWithPrayers = evaluateSeasonReplaceGuardrails(
        season: mkSeason(SeasonKeys.nativity, CairoTime.at(2026, 4, 12).toUtc(), CairoTime.at(2026, 4, 14).toUtc()),
        replacesRegular: true,
        linkedPrayerCount: 2,
        now: now,
      );
      expect(shortWithPrayers.hasAnyWarning, isFalse);
    });
  });
}
