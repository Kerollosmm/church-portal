import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0]) =>
    CairoTime.at(y, m, d, h * 60 + min);

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Season.fromMap announce fields (#142)', () {
    test('missing announceUpcoming defaults to true and announceFrom defaults to null', () {
      final s = Season.fromMap('s1', {
        'key': 'nativity',
        'nameAr': 'عيد الميلاد',
        'nameEn': 'Nativity',
        'active': true,
      });
      expect(s.announceUpcoming, isTrue);
      expect(s.announceFrom, isNull);
    });

    test('parses explicit announceUpcoming: false and announceFrom', () {
      final af = DateTime.utc(2026, 12, 20, 10);
      final s = Season.fromMap('s1', {
        'key': 'nativity',
        'nameAr': 'عيد الميلاد',
        'nameEn': 'Nativity',
        'active': true,
        'announceUpcoming': false,
        'announceFrom': af,
      });
      expect(s.announceUpcoming, isFalse);
      expect(s.announceFrom, af);
    });
  });

  group('isSeasonAnnounced', () {
    final starts = _cairo(2027, 1, 6, 18, 0);
    final ends = _cairo(2027, 1, 7, 23, 59);
    final af = _cairo(2027, 1, 1, 9, 0);

    test('inactive season is never announced', () {
      final s = Season(
        id: 's1',
        key: 'nativity',
        nameAr: 'الميلاد',
        nameEn: 'Nativity',
        startsAt: starts,
        endsAt: ends,
        active: false,
        announceUpcoming: true,
      );
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 2)), isFalse);
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 6, 20)), isFalse);
    });

    test('future active season with announceUpcoming: false is hidden before startsAt, then auto-activates on startsAt', () {
      final s = Season(
        id: 's1',
        key: 'nativity',
        nameAr: 'الميلاد',
        nameEn: 'Nativity',
        startsAt: starts,
        endsAt: ends,
        active: true,
        announceUpcoming: false,
      );
      expect(isSeasonAnnounced(s, _cairo(2026, 12, 15)), isFalse);
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 6, 17, 59)), isFalse);
      // Automatically announced/live once startsAt is reached.
      expect(isSeasonAnnounced(s, starts), isTrue);
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 7, 12, 0)), isTrue);
      // Ended before today -> false.
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 8, 0, 1)), isFalse);
    });

    test('future active season with announceUpcoming: true and announceFrom gates by announceFrom', () {
      final s = Season(
        id: 's1',
        key: 'nativity',
        nameAr: 'الميلاد',
        nameEn: 'Nativity',
        startsAt: starts,
        endsAt: ends,
        active: true,
        announceUpcoming: true,
        announceFrom: af,
      );
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 1, 8, 59)), isFalse);
      expect(isSeasonAnnounced(s, af), isTrue);
      expect(isSeasonAnnounced(s, _cairo(2027, 1, 3)), isTrue);
    });
  });

  group('nextUpcomingSeason & seasonalSchedule', () {
    final now = _cairo(2026, 12, 15, 10, 0);
    final hiddenDraft = Season(
      id: 'draft-nat',
      key: 'nativity',
      nameAr: 'عيد الميلاد مسودة',
      nameEn: 'Nativity Draft',
      startsAt: _cairo(2027, 1, 6, 18, 0),
      endsAt: _cairo(2027, 1, 7, 23, 59),
      active: true,
      announceUpcoming: false,
    );
    final gatedFuture = Season(
      id: 'gated-epiphany',
      key: 'epiphany',
      nameAr: 'عيد الغطاس',
      nameEn: 'Epiphany',
      startsAt: _cairo(2027, 1, 19, 0, 0),
      endsAt: _cairo(2027, 1, 19, 23, 59),
      active: true,
      announceUpcoming: true,
      announceFrom: _cairo(2027, 1, 10, 0, 0),
    );
    final announcedLater = Season(
      id: 'lent',
      key: 'great_lent',
      nameAr: 'الصوم الكبير',
      nameEn: 'Great Lent',
      startsAt: _cairo(2027, 2, 15, 0, 0),
      endsAt: _cairo(2027, 4, 3, 23, 59),
      active: true,
      announceUpcoming: true,
    );
    final lits = [
      Liturgy(
        id: 'l-nat',
        type: 'mass',
        nameAr: 'قداس الميلاد',
        nameEn: 'Nativity Mass',
        date: DateTime.utc(2027, 1, 6),
        start: '20:00',
        end: '23:30',
        seasonKey: 'nativity',
      ),
      Liturgy(
        id: 'l-ep',
        type: 'mass',
        nameAr: 'قداس الغطاس',
        nameEn: 'Epiphany Mass',
        date: DateTime.utc(2027, 1, 19),
        start: '07:00',
        end: '09:30',
        seasonKey: 'epiphany',
      ),
      Liturgy(
        id: 'l-lent',
        type: 'mass',
        nameAr: 'قداس الصوم',
        nameEn: 'Lent Mass',
        weekday: 1,
        start: '07:00',
        end: '09:00',
        seasonKey: 'great_lent',
      ),
    ];

    test('nextUpcomingSeason skips unannounced and pre-announceFrom seasons', () {
      expect(nextUpcomingSeason([hiddenDraft, gatedFuture, announcedLater], now)?.id, 'lent');
      expect(nextUpcomingSeason([hiddenDraft, gatedFuture], now), isNull);
      // After gatedFuture's announceFrom, it becomes next upcoming.
      expect(nextUpcomingSeason([hiddenDraft, gatedFuture, announcedLater], _cairo(2027, 1, 10, 0, 0))?.id,
          'gated-epiphany');
    });

    test('seasonalSchedule(now:) excludes unannounced future seasons until announceFrom / startsAt', () {
      final before = seasonalSchedule([hiddenDraft, gatedFuture, announcedLater], lits, now: now);
      expect(before.keys.map((s) => s.id), ['lent']);

      final afterAf = seasonalSchedule([hiddenDraft, gatedFuture, announcedLater], lits,
          now: _cairo(2027, 1, 10, 0, 0));
      expect(afterAf.keys.map((s) => s.id), ['gated-epiphany', 'lent']);

      // On startsAt, hiddenDraft activates automatically.
      final onStart = seasonalSchedule([hiddenDraft, gatedFuture, announcedLater], lits,
          now: _cairo(2027, 1, 6, 18, 0));
      expect(onStart.keys.map((s) => s.id), ['draft-nat', 'lent']);
    });

    test('searchSite excludes services of unannounced future seasons until announced/started', () {
      final hidden = searchSite(
        'الميلاد',
        SiteSearchInput(now: now, seasons: [hiddenDraft], liturgies: lits),
      );
      expect(hidden, isEmpty);

      final gated = searchSite(
        'الغطاس',
        SiteSearchInput(now: now, seasons: [gatedFuture], liturgies: lits),
      );
      expect(gated, isEmpty);

      final atAf = searchSite(
        'الغطاس',
        SiteSearchInput(now: _cairo(2027, 1, 10, 0, 0), seasons: [gatedFuture], liturgies: lits),
      );
      expect(atAf, isNotEmpty);

      final live = searchSite(
        'الميلاد',
        SiteSearchInput(now: _cairo(2027, 1, 6, 18, 0), seasons: [hiddenDraft], liturgies: lits),
      );
      expect(live, isNotEmpty);
    });

    test('buildAssistantInstruction omits unannounced future seasons (even empty replacing ones) until announced', () {
      const settings = ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: '');
      final promptBefore = buildAssistantInstruction(
        settings: settings,
        liturgies: lits,
        seasons: [hiddenDraft, gatedFuture, announcedLater],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: now,
      );
      expect(promptBefore, isNot(contains('Nativity Draft')));
      expect(promptBefore, isNot(contains('عيد الميلاد مسودة')));
      expect(promptBefore, isNot(contains('Epiphany')));
      expect(promptBefore, contains('Great Lent'));

      // Even an unannounced replacing season with NO liturgies must be omitted before startsAt.
      final emptyReplacingDraft = Season(
        id: 'empty-draft',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام مسودة',
        nameEn: 'Holy Week Draft',
        startsAt: _cairo(2027, 4, 25),
        endsAt: _cairo(2027, 5, 1),
        active: true,
        replacesRegular: true,
        announceUpcoming: false,
      );
      final promptEmptyDraft = buildAssistantInstruction(
        settings: settings,
        liturgies: const [],
        seasons: [emptyReplacingDraft],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: now,
      );
      expect(promptEmptyDraft, isNot(contains('Holy Week Draft')));

      // On startsAt it appears automatically.
      final promptOnStart = buildAssistantInstruction(
        settings: settings,
        liturgies: lits,
        seasons: [hiddenDraft],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: _cairo(2027, 1, 6, 18, 0),
      );
      expect(promptOnStart, contains('Nativity Draft'));
    });
  });
}
