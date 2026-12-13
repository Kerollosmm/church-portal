import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/domain/today.dart';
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
      final promptBefore = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: lits,
        seasons: [hiddenDraft, gatedFuture, announcedLater],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: now,
      ));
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
      final promptEmptyDraft = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: const [],
        seasons: [emptyReplacingDraft],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: now,
      ));
      expect(promptEmptyDraft, isNot(contains('Holy Week Draft')));

      // On startsAt it appears automatically.
      final promptOnStart = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: lits,
        seasons: [hiddenDraft],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: _cairo(2027, 1, 6, 18, 0),
      ));
      expect(promptOnStart, contains('Nativity Draft'));
    });

    test('buildAssistantInstruction excludes unannounced tomorrow season from Services today and tomorrow', () {
      const settings = ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: '');
      final today = _cairo(2027, 1, 5, 12, 0); // Tuesday before Wed 6 Jan
      final regWed = Liturgy(
        id: 'reg-wed',
        type: 'mass',
        nameAr: 'قداس الأربعاء المعتاد',
        nameEn: 'Regular Wednesday Mass',
        weekday: 3,
        start: '07:00',
        end: '09:00',
      );
      final draftTomorrow = Season(
        id: 'draft-tomorrow',
        key: 'nativity',
        nameAr: 'الميلاد مسودة',
        nameEn: 'Nativity Draft',
        startsAt: _cairo(2027, 1, 6, 0, 0),
        endsAt: _cairo(2027, 1, 7, 23, 59),
        active: true,
        replacesRegular: true,
        announceUpcoming: false,
      );
      final gatedTomorrow = Season(
        id: 'gated-tomorrow',
        key: 'epiphany',
        nameAr: 'الغطاس مؤجل',
        nameEn: 'Epiphany Gated',
        startsAt: _cairo(2027, 1, 6, 0, 0),
        endsAt: _cairo(2027, 1, 7, 23, 59),
        active: true,
        replacesRegular: false,
        announceUpcoming: true,
        announceFrom: _cairo(2027, 1, 5, 20, 0),
      );
      final natMass = Liturgy(
        id: 'nat-tmrw',
        type: 'mass',
        nameAr: 'قداس الميلاد السري',
        nameEn: 'Secret Nativity Mass',
        date: DateTime.utc(2027, 1, 6),
        start: '20:00',
        end: '23:30',
        seasonKey: 'nativity',
      );
      final epMass = Liturgy(
        id: 'ep-tmrw',
        type: 'mass',
        nameAr: 'قداس الغطاس المؤجل',
        nameEn: 'Gated Epiphany Mass',
        date: DateTime.utc(2027, 1, 6),
        start: '18:00',
        end: '19:30',
        seasonKey: 'epiphany',
      );

      final prompt = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: [regWed, natMass, epMass],
        seasons: [draftTomorrow, gatedTomorrow],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: today,
      ));
      expect(prompt, isNot(contains('Secret Nativity Mass')));
      expect(prompt, isNot(contains('Gated Epiphany Mass')));
      expect(prompt, isNot(contains('NOT held (the season replaces them)')));
      expect(prompt, contains('Regular Wednesday Mass'));

      // Once startsAt arrives, the live season IS shown and replaces regular mass.
      final promptLive = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: [regWed, natMass],
        seasons: [draftTomorrow],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: _cairo(2027, 1, 6, 0, 0),
      ));
      expect(promptLive, contains('Secret Nativity Mass'));
      expect(promptLive, contains('NOT held (the season replaces them)'));
    });

    test('seasonListExceptions & assistant omit unannounced future replacements across two same-weekday occurrences', () {
      const settings = ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: '');
      // Moses spans two Wednesdays: 2027-06-23 and 2027-06-30.
      final moses = Season(
        id: 'moses-27',
        key: 'revival_moses',
        nameAr: 'نهضة الأنبا موسى',
        nameEn: 'St Moses Revival',
        startsAt: _cairo(2027, 6, 22, 0, 0),
        endsAt: _cairo(2027, 7, 1, 23, 59),
        active: true,
        replacesRegular: false,
        announceUpcoming: true,
      );
      // Apostles starts before the second Wednesday (2027-06-28), unannounced on 2027-06-22.
      final apostlesDraft = Season(
        id: 'apostles-27',
        key: 'apostles',
        nameAr: 'صوم الرسل مسودة',
        nameEn: 'Apostles Draft',
        startsAt: _cairo(2027, 6, 28, 0, 0),
        endsAt: _cairo(2027, 7, 11, 23, 59),
        active: true,
        replacesRegular: false,
        announceUpcoming: false,
      );
      final mosesSample = Liturgy(
        id: 'rev-moses-3',
        type: 'other',
        nameAr: 'عشية الأربعاء عينة',
        nameEn: 'Wednesday Revival Sample',
        weekday: 3,
        start: '18:30',
        end: '21:00',
        seasonKey: 'revival_moses',
        sample: true,
      );
      final apostlesReal = Liturgy(
        id: 'ap-wed-2',
        type: 'other',
        nameAr: 'نهضة الرسل الخاصة',
        nameEn: 'Apostles Special Revival',
        date: DateTime.utc(2027, 6, 30),
        start: '18:30',
        end: '21:00',
        seasonKey: 'apostles',
        sample: false,
      );
      final allLits = [mosesSample, apostlesReal];
      final nowBefore = _cairo(2027, 6, 22, 11, 0);

      expect(
        seasonListExceptions(mosesSample, moses, allLits, seasons: [moses, apostlesDraft], from: nowBefore),
        isEmpty,
      );
      final promptBefore = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: allLits,
        seasons: [moses, apostlesDraft],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: nowBefore,
      ));
      expect(promptBefore, contains('Wednesday Revival Sample'));
      expect(promptBefore, isNot(contains('not on 2027-06-30')));
      expect(promptBefore, isNot(contains('Apostles Special Revival')));

      // Also when an unannounced future season covers EVERY occurrence of a sample,
      // seasonalSchedule(now:) must keep the announced sample visible.
      final apostlesFullCover = Liturgy(
        id: 'ap-wed-all',
        type: 'other',
        nameAr: 'نهضة الرسل الأسبوعية',
        nameEn: 'Apostles Weekly Revival',
        weekday: 3,
        start: '18:30',
        end: '21:00',
        seasonKey: 'apostles',
        sample: false,
      );
      final mosesOnlyFirst = Season(
        id: 'moses-short',
        key: 'revival_moses',
        nameAr: 'نهضة الأنبا موسى',
        nameEn: 'St Moses Revival',
        startsAt: _cairo(2027, 6, 29, 0, 0),
        endsAt: _cairo(2027, 7, 1, 23, 59),
        active: true,
        replacesRegular: false,
        announceUpcoming: true,
      );
      expect(
        seasonalSchedule([mosesOnlyFirst, apostlesDraft], [mosesSample, apostlesFullCover], now: nowBefore)[mosesOnlyFirst]
            ?.map((l) => l.id),
        ['rev-moses-3'],
      );

      // Once Apostles starts on 2027-06-28, the 2027-06-30 exception appears.
      final nowLive = _cairo(2027, 6, 28, 0, 0);
      final exLive = seasonListExceptions(mosesSample, moses, allLits, seasons: [moses, apostlesDraft], from: nowLive);
      expect(exLive.map((e) => e.by.id), ['ap-wed-2']);
      final promptLive = buildAssistantInstruction(AssistantPromptData(
        settings: settings,
        liturgies: allLits,
        seasons: [moses, apostlesDraft],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: nowLive,
      ));
      expect(promptLive, contains('not on 2027-06-30: replaced by'));
      expect(promptLive, contains('Apostles Special Revival'));
    });

    test('computeNextMass hides unannounced draft seasons in 7-day lookahead and keeps regular masses', () {
      final regFri = Liturgy(
        id: 'reg-fri',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Regular Friday Mass',
        weekday: 5,
        start: '07:00',
        end: '09:00',
      );
      final draftFri = Season(
        id: 'draft-fri',
        key: 'nativity',
        nameAr: 'عيد الميلاد مسودة',
        nameEn: 'Nativity Draft',
        startsAt: _cairo(2027, 1, 8, 0, 0), // Friday, 2 days ahead
        endsAt: _cairo(2027, 1, 9, 23, 59),
        active: true,
        replacesRegular: true,
        announceUpcoming: false,
      );
      final gatedFri = Season(
        id: 'gated-fri',
        key: 'epiphany',
        nameAr: 'الغطاس مؤجل',
        nameEn: 'Epiphany Gated',
        startsAt: _cairo(2027, 1, 8, 0, 0),
        endsAt: _cairo(2027, 1, 9, 23, 59),
        active: true,
        replacesRegular: true,
        announceUpcoming: true,
        announceFrom: _cairo(2027, 1, 7, 12, 0),
      );
      final draftMass = Liturgy(
        id: 'draft-fri-mass',
        type: 'mass',
        nameAr: 'قداس مسودة',
        nameEn: 'Draft Mass',
        date: DateTime.utc(2027, 1, 8),
        start: '06:00',
        end: '08:00',
        seasonKey: 'nativity',
      );
      final gatedMass = Liturgy(
        id: 'gated-fri-mass',
        type: 'mass',
        nameAr: 'قداس مؤجل',
        nameEn: 'Gated Mass',
        date: DateTime.utc(2027, 1, 8),
        start: '06:00',
        end: '08:00',
        seasonKey: 'epiphany',
      );

      final before = _cairo(2027, 1, 6, 12, 0);
      final resDraft = computeNextMass(liturgies: [regFri, draftMass], seasons: [draftFri], now: before);
      expect(resDraft.next?.liturgy.id, 'reg-fri');
      expect(resDraft.activeSeasons, isEmpty);

      final resGated = computeNextMass(liturgies: [regFri, gatedMass], seasons: [gatedFri], now: before);
      expect(resGated.next?.liturgy.id, 'reg-fri');

      // Once announceFrom passes, gatedMass becomes visible.
      final afterAf = computeNextMass(
        liturgies: [regFri, gatedMass],
        seasons: [gatedFri],
        now: _cairo(2027, 1, 7, 12, 0),
      );
      expect(afterAf.next?.liturgy.id, 'gated-fri-mass');

      // Once startsAt arrives, draftFri becomes visible even with announceUpcoming: false.
      final atStart = computeNextMass(
        liturgies: [regFri, draftMass],
        seasons: [draftFri],
        now: _cairo(2027, 1, 8, 0, 0),
      );
      expect(atStart.next?.liturgy.id, 'draft-fri-mass');
      expect(atStart.activeSeasons.map((s) => s.id), ['draft-fri']);
    });

    test('day helpers (occurrencesForDay, effectiveLiturgiesForDay, regularSupersededOn, occurrencesAround, programmeServiceAt) gate on now unless includeUnannounced is true', () {
      final regFri = Liturgy(
        id: 'reg-fri',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Regular Friday Mass',
        weekday: 5,
        start: '07:00',
        end: '09:00',
        placeAr: 'الكنيسة الكبرى',
        placeEn: 'Main Church',
      );
      final draftFri = Season(
        id: 'draft-fri',
        key: 'nativity',
        nameAr: 'عيد الميلاد مسودة',
        nameEn: 'Nativity Draft',
        startsAt: _cairo(2027, 1, 8, 18, 0),
        endsAt: _cairo(2027, 1, 9, 23, 59),
        active: true,
        replacesRegular: true,
        announceUpcoming: false,
      );
      final draftEvening = Liturgy(
        id: 'draft-fri-eve',
        type: 'mass',
        nameAr: 'قداس مسودة',
        nameEn: 'Draft Mass',
        date: DateTime.utc(2027, 1, 8),
        start: '19:00',
        end: '21:00',
        placeAr: 'الكنيسة الكبرى',
        placeEn: 'Main Church',
        seasonKey: 'nativity',
        program: const ProgramInfo(speakerAr: 'أبونا فلان', speakerEn: 'Fr. Example'),
      );
      final draftParallel = Liturgy(
        id: 'draft-fri-youth',
        type: 'other',
        nameAr: 'اجتماع مسودة',
        nameEn: 'Draft Youth',
        date: DateTime.utc(2027, 1, 8),
        start: '19:00',
        end: '21:00',
        placeAr: 'القاعة السفلية',
        placeEn: 'Lower Hall',
        seasonKey: 'nativity',
      );
      final allLits = [regFri, draftEvening, draftParallel];
      final friDay = _cairo(2027, 1, 8);
      final beforeStartMorning = _cairo(2027, 1, 8, 10, 0);

      // Before startsAt (10:00 on the same day as 18:00 startsAt): unannounced season is hidden
      // from visitor day views even when looking at the start day itself.
      expect(
        occurrencesForDay(liturgies: allLits, seasons: [draftFri], day: friDay, dayOffset: 0, now: beforeStartMorning)
            .map((o) => o.liturgy.id),
        ['reg-fri'],
      );
      expect(
        effectiveLiturgiesForDay(liturgies: allLits, seasons: [draftFri], day: friDay, now: beforeStartMorning)
            .map((l) => l.id),
        ['reg-fri'],
      );
      expect(
        regularSupersededOn(liturgies: allLits, seasons: [draftFri], day: friDay, now: beforeStartMorning),
        isEmpty,
      );
      expect(
        occurrencesAround(liturgies: allLits, seasons: [draftFri], day: friDay, dayOffset: 0, now: beforeStartMorning)
            .any((o) => o.liturgy.seasonKey == 'nativity'),
        isFalse,
      );
      // ADR-173: programmeServiceAt surfaces same-day active seasons starting later today
      // even when announceUpcoming is false (while keeping future-day unannounced seasons hidden).
      expect(programmeServiceAt(beforeStartMorning, allLits, [draftFri])?.liturgy.id, 'draft-fri-eve');
      expect(programmeServiceAt(_cairo(2027, 1, 7, 10, 0), allLits, [draftFri]), isNull);

      // Admin preview path (includeUnannounced: true) still sees the draft season on that date.
      expect(
        occurrencesForDay(
          liturgies: allLits,
          seasons: [draftFri],
          day: friDay,
          dayOffset: 0,
          now: beforeStartMorning,
          includeUnannounced: true,
        ).map((o) => o.liturgy.id),
        ['reg-fri', 'draft-fri-eve', 'draft-fri-youth'],
      );
      expect(
        regularSupersededOn(
          liturgies: allLits,
          seasons: [draftFri],
          day: friDay,
          now: beforeStartMorning,
          includeUnannounced: true,
        ),
        isEmpty, // 07:00 is before 18:00 startsAt
      );

      // At startsAt (18:00): live season becomes visible immediately.
      final atStart = _cairo(2027, 1, 8, 18, 0);
      expect(
        occurrencesForDay(liturgies: allLits, seasons: [draftFri], day: friDay, dayOffset: 0, now: atStart)
            .map((o) => o.liturgy.id),
        ['reg-fri', 'draft-fri-eve', 'draft-fri-youth'],
      );
      expect(programmeServiceAt(atStart, allLits, [draftFri])?.liturgy.id, 'draft-fri-eve');
    });
  });
}
