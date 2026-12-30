// ADR-142: the pure-Dart day snapshot and next-mass presentation shared by
// the public cards and the admin schedule preview, plus the season-aware
// parallel-hall pairing.
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/schedule_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _at(DateTime d, [int hm = 0]) => CairoTime.at(d.year, d.month, d.day, hm);

List<String> liturgyIds(Iterable<Liturgy> list) => [for (final l in list) l.id];

List<String> occurrenceIds(Iterable<LiturgyOccurrence> list) => [for (final o in list) o.liturgy.id];

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('resolveDayScheduleSnapshot', () {
    test('a vigil begun the day before stays listed while it runs after midnight', () {
      // Sunday 2 May 2027, 00:30 Cairo: an overnight Pascha vigil from the
      // day before is still running, and a lower-hall service started at 00:00.
      final day = _at(DateTime(2027, 5, 2));
      final pascha = Season(
        id: 'pascha',
        key: 'pascha',
        nameAr: 'موسم pascha',
        nameEn: 'pascha',
        startsAt: DateTime.utc(2027, 5, 1),
        endsAt: DateTime.utc(2027, 6, 1),
        replacesRegular: false,
      );
      final vigil = Liturgy(
        id: 'vigil',
        type: 'mass',
        nameAr: 'صلاة vigil',
        nameEn: 'vigil',
        date: DateTime(2027, 5, 1),
        start: '22:30',
        end: '03:30',
        seasonKey: 'pascha',
        program: const ProgramInfo(venue: 'main'),
      );
      final early = Liturgy(
        id: 'early',
        type: 'mass',
        nameAr: 'صلاة early',
        nameEn: 'early',
        date: DateTime(2027, 5, 2),
        start: '00:00',
        end: '02:00',
        seasonKey: 'pascha',
        program: const ProgramInfo(venue: 'lower'),
      );
      const sundayMass = Liturgy(
        id: 'sunday-mass',
        type: 'mass',
        nameAr: 'صلاة sunday-mass',
        nameEn: 'sunday-mass',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );

      final snapshot = resolveDayScheduleSnapshot(
        ScheduleSource(liturgies: [vigil, early, sundayMass], seasons: [pascha]),
        day: day,
        simInstant: _at(DateTime(2027, 5, 2), 30),
      );

      expect(snapshot.dayStart, day);
      expect(snapshot.seasonsInEffect, [pascha]);
      expect(occurrenceIds(snapshot.ongoingFromPreviousDay), ['vigil']);
      expect(occurrenceIds(snapshot.occurrences), ['early', 'sunday-mass']);
      expect(snapshot.supersededRegular, isEmpty);
      expect(snapshot.nextPresentation.result.next?.liturgy.id, 'sunday-mass');

      final vigilOccurrence = snapshot.ongoingFromPreviousDay.single;
      final vigilKey = occurrenceSnapshotKey(vigilOccurrence);
      expect(vigilKey, 'vigil@${vigilOccurrence.start.millisecondsSinceEpoch}');
      expect(occurrenceIds(snapshot.parallelByOccurrenceKey[vigilKey]!), ['early']);
      final massKey = occurrenceSnapshotKey(snapshot.occurrences.last);
      expect(snapshot.parallelByOccurrenceKey[massKey], isEmpty);
    });

    test('a replacing season names the regular masses it supersedes that day', () {
      final day = _at(DateTime(2027, 3, 12));
      final lent = Season(
        id: 'lent',
        key: 'lent',
        nameAr: 'موسم lent',
        nameEn: 'lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
      );
      final regular = Liturgy(
        id: 'regular',
        type: 'mass',
        nameAr: 'صلاة regular',
        nameEn: 'regular',
        weekday: day.weekday,
        start: '07:00',
        end: '09:00',
      );
      final lentMass = Liturgy(
        id: 'lent-mass',
        type: 'mass',
        nameAr: 'صلاة lent-mass',
        nameEn: 'lent-mass',
        weekday: day.weekday,
        start: '08:00',
        end: '10:00',
        seasonKey: 'lent',
      );

      final snapshot = resolveDayScheduleSnapshot(
        ScheduleSource(liturgies: [regular, lentMass], seasons: [lent]),
        day: day,
        simInstant: _at(DateTime(2027, 3, 12), 7 * 60),
      );

      expect(liturgyIds(snapshot.supersededRegular), ['regular']);
      expect(occurrenceIds(snapshot.occurrences), ['lent-mass']);
      expect(snapshot.seasonsInEffect, [lent]);
    });

    test('announcement flags are judged at the simulated instant on the stored seasons', () {
      final day = _at(DateTime(2026, 11, 29));
      final nativity = Season(
        id: 'nativity',
        key: 'nativity',
        nameAr: 'موسم nativity',
        nameEn: 'nativity',
        startsAt: DateTime.utc(2026, 12, 1),
        endsAt: DateTime.utc(2026, 12, 10),
        announceFrom: DateTime.utc(2026, 11, 15),
      );
      final storedLent = Season(
        id: 'lent',
        key: 'lent',
        nameAr: 'موسم lent',
        nameEn: 'lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
        active: false,
      );

      DayScheduleSnapshot snapshotAt(DateTime simInstant) => resolveDayScheduleSnapshot(
            ScheduleSource(liturgies: const [], seasons: [seasonForcedActive(storedLent)]),
            storedSeasons: [nativity, storedLent],
            day: day,
            simInstant: simInstant,
          );

      // Before the announcement window opens, nothing is announced.
      expect(snapshotAt(_at(DateTime(2026, 11, 10))).announcedBySeasonId, {'nativity': false, 'lent': false});
      // Inside it, the stored season is announced; the stored-inactive one stays off.
      expect(snapshotAt(_at(DateTime(2026, 11, 20))).announcedBySeasonId, {'nativity': true, 'lent': false});
    });
  });

  group('resolveNextMassPresentation', () {
    test('parallel halls are split into same-time and then lines', () {
      const mass = Liturgy(
        id: 'mass',
        type: 'mass',
        nameAr: 'صلاة mass',
        nameEn: 'mass',
        weekday: 5,
        start: '18:00',
        end: '20:00',
        program: ProgramInfo(venue: 'main'),
      );
      const youth = Liturgy(
        id: 'youth',
        type: 'vespers',
        nameAr: 'صلاة youth',
        nameEn: 'youth',
        weekday: 5,
        start: '17:30',
        end: '19:30',
        program: ProgramInfo(venue: 'lower'),
      );
      const later = Liturgy(
        id: 'later',
        type: 'mass',
        nameAr: 'صلاة later',
        nameEn: 'later',
        weekday: 5,
        start: '19:00',
        end: '20:00',
        program: ProgramInfo(venue: 'services'),
      );

      final presentation = resolveNextMassPresentation(
        const ScheduleSource(liturgies: [mass, youth, later], seasons: []),
        now: _at(DateTime(2027, 4, 30), 17 * 60),
      );

      expect(presentation.result.next?.liturgy.id, 'mass');
      expect(presentation.nowParallel, isEmpty);
      expect(liturgyIds(presentation.nextParallelSameTime), ['youth']);
      expect(occurrenceIds(presentation.nextParallelThen), ['later']);
      expect(presentation.nextParallelThen.single.start, _at(DateTime(2027, 4, 30), 19 * 60));
    });

    test('a hall already named in the now box is not repeated under the next service', () {
      final revival = Season(
        id: 'revival',
        key: 'revival',
        nameAr: 'موسم revival',
        nameEn: 'revival',
        startsAt: DateTime.utc(2027, 4, 1),
        endsAt: DateTime.utc(2027, 5, 31),
        replacesRegular: false,
      );
      const mass = Liturgy(
        id: 'mass',
        type: 'mass',
        nameAr: 'صلاة mass',
        nameEn: 'mass',
        weekday: 5,
        start: '18:00',
        end: '20:00',
        program: ProgramInfo(venue: 'main'),
      );
      const youth = Liturgy(
        id: 'youth',
        type: 'vespers',
        nameAr: 'صلاة youth',
        nameEn: 'youth',
        weekday: 5,
        start: '17:30',
        end: '19:30',
        seasonKey: 'revival',
        program: ProgramInfo(venue: 'lower'),
      );
      const later = Liturgy(
        id: 'later',
        type: 'mass',
        nameAr: 'صلاة later',
        nameEn: 'later',
        weekday: 5,
        start: '19:00',
        end: '20:00',
        program: ProgramInfo(venue: 'services'),
      );

      final presentation = resolveNextMassPresentation(
        ScheduleSource(liturgies: [mass, youth, later], seasons: [revival]),
        now: _at(DateTime(2027, 4, 30), 18 * 60 + 30),
      );

      // The youth service (17:30) and the main mass (18:00) run in parallel
      // right now; the earlier one is the «يُقام الآن» box's service.
      expect(presentation.result.happeningNow?.liturgy.id, 'youth');
      expect(liturgyIds(presentation.nowParallel), ['mass']);
      // They are already named above, so the next service must not repeat them.
      expect(presentation.nextParallelSameTime, isEmpty);
      expect(presentation.nextParallelThen, isEmpty);
    });
  });

  group('parallelSeasonalServices', () {
  test('disjoint and touching season windows never cross-pair undated weekly services', () {
      for (final secondWindow in [
        (id: 'apostles', start: DateTime.utc(2027, 6, 1), end: DateTime.utc(2027, 7, 10)),
        (id: 'pascha', start: DateTime.utc(2027, 3, 20), end: DateTime.utc(2027, 4, 20)),
      ]) {
        final lent = Season(
          id: 'lent',
          key: 'lent',
          nameAr: 'الصوم الكبير',
          nameEn: 'lent',
          startsAt: DateTime.utc(2027, 3, 1),
          endsAt: DateTime.utc(2027, 3, 20),
          replacesRegular: false,
        );
        final other = Season(
          id: secondWindow.id,
          key: secondWindow.id,
          nameAr: 'موسم ${secondWindow.id}',
          nameEn: secondWindow.id,
          startsAt: secondWindow.start,
          endsAt: secondWindow.end,
          replacesRegular: false,
        );
        final grouped = {
          lent: [
            const Liturgy(
              id: 'lent-fri',
              type: 'mass',
              nameAr: 'صلاة lent-fri',
              nameEn: 'lent-fri',
              weekday: 5,
              start: '07:00',
              end: '09:00',
              seasonKey: 'lent',
              program: ProgramInfo(venue: 'main'),
            ),
          ],
          other: [
            Liturgy(
              id: '${secondWindow.id}-fri',
              type: 'mass',
              nameAr: 'صلاة ${secondWindow.id}-fri',
              nameEn: '${secondWindow.id}-fri',
              weekday: 5,
              start: '07:00',
              end: '09:00',
              seasonKey: secondWindow.id,
              program: const ProgramInfo(venue: 'lower'),
            ),
          ],
        };

        expect(parallelSeasonalServices(grouped, ProgramOptions.defaults), isEmpty, reason: secondWindow.id);
      }
    });

    test('two overlapping seasons pair their concurrent services', () {
      final lent = Season(
        id: 'lent',
        key: 'lent',
        nameAr: 'موسم lent',
        nameEn: 'lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
        replacesRegular: false,
      );
      final revival = Season(
        id: 'revival',
        key: 'revival',
        nameAr: 'موسم revival',
        nameEn: 'revival',
        startsAt: DateTime.utc(2027, 3, 10),
        endsAt: DateTime.utc(2027, 4, 1),
        replacesRegular: false,
      );
      final grouped = {
        lent: [
          const Liturgy(
            id: 'lent-fri',
            type: 'mass',
            nameAr: 'صلاة lent-fri',
            nameEn: 'lent-fri',
            weekday: 5,
            start: '07:00',
            end: '09:00',
            seasonKey: 'lent',
            program: ProgramInfo(venue: 'main'),
          ),
        ],
        revival: [
          const Liturgy(
            id: 'revival-fri',
            type: 'mass',
            nameAr: 'صلاة revival-fri',
            nameEn: 'revival-fri',
            weekday: 5,
            start: '07:00',
            end: '09:00',
            seasonKey: 'revival',
            program: ProgramInfo(venue: 'lower'),
          ),
        ],
      };

      final parallel = parallelSeasonalServices(grouped, ProgramOptions.defaults);

      expect(liturgyIds(parallel['lent-fri']!), ['revival-fri']);
      expect(liturgyIds(parallel['revival-fri']!), ['lent-fri']);
    });

    test('two halls of one season pair without any date reasoning', () {
      final lent = Season(
        id: 'lent',
        key: 'lent',
        nameAr: 'موسم lent',
        nameEn: 'lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
        replacesRegular: false,
      );
      final grouped = {
        lent: const [
          Liturgy(
            id: 'lent-main',
            type: 'mass',
            nameAr: 'صلاة lent-main',
            nameEn: 'lent-main',
            weekday: 5,
            start: '07:00',
            end: '09:00',
            seasonKey: 'lent',
            program: ProgramInfo(venue: 'main'),
          ),
          Liturgy(
            id: 'lent-lower',
            type: 'mass',
            nameAr: 'صلاة lent-lower',
            nameEn: 'lent-lower',
            weekday: 5,
            start: '07:00',
            end: '09:00',
            seasonKey: 'lent',
            program: ProgramInfo(venue: 'lower'),
          ),
        ],
      };

      final parallel = parallelSeasonalServices(grouped, ProgramOptions.defaults);

      expect(liturgyIds(parallel['lent-main']!), ['lent-lower']);
      expect(liturgyIds(parallel['lent-lower']!), ['lent-main']);
    });

    test('preserves parallel halls when an undated liturgy appears in both 2027 and 2028 seasons', () {
      final lent2027 = Season(
        id: 'lent-2027',
        key: 'lent',
        nameAr: 'صوم 2027',
        nameEn: 'Lent 2027',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 3, 20),
        replacesRegular: false,
      );
      final lent2028 = Season(
        id: 'lent-2028',
        key: 'lent',
        nameAr: 'صوم 2028',
        nameEn: 'Lent 2028',
        startsAt: DateTime.utc(2028, 3, 1),
        endsAt: DateTime.utc(2028, 3, 20),
        replacesRegular: false,
      );
      final revival2027 = Season(
        id: 'revival-2027',
        key: 'revival',
        nameAr: 'نهضة 2027',
        nameEn: 'Revival 2027',
        startsAt: DateTime.utc(2027, 3, 10),
        endsAt: DateTime.utc(2027, 4, 1),
        replacesRegular: false,
      );
      const sharedLent = Liturgy(
        id: 'lent-fri',
        type: 'mass',
        nameAr: 'صلاة lent-fri',
        nameEn: 'lent-fri',
        weekday: 5,
        start: '07:00',
        end: '09:00',
        seasonKey: 'lent',
        program: ProgramInfo(venue: 'main'),
      );
      const revivalService = Liturgy(
        id: 'revival-fri',
        type: 'mass',
        nameAr: 'صلاة revival-fri',
        nameEn: 'revival-fri',
        weekday: 5,
        start: '07:00',
        end: '09:00',
        seasonKey: 'revival',
        program: ProgramInfo(venue: 'lower'),
      );
      final grouped = {
        lent2027: const [sharedLent],
        revival2027: const [revivalService],
        lent2028: const [sharedLent],
      };

      final parallel = parallelSeasonalServices(grouped, ProgramOptions.defaults);

      expect(liturgyIds(parallel['lent-fri']!), ['revival-fri']);
      expect(liturgyIds(parallel['revival-fri']!), ['lent-fri']);
    });

    // touching season windows covered in the parameterized test above
  });

  group('seasonForcedActive', () {
    test('returns already-active season unchanged', () {
      final active = Season(
        id: 'lent',
        key: 'lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 4, 18),
        active: true,
        updatedAt: DateTime.utc(2027, 2, 10, 12),
      );
      expect(identical(seasonForcedActive(active), active), isTrue);
    });

    test('activates inactive season while preserving all fields including updatedAt', () {
      final stamp = DateTime.utc(2027, 2, 10, 12);
      final inactive = Season(
        id: 'lent-draft',
        key: 'lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: DateTime.utc(2027, 3, 1),
        endsAt: DateTime.utc(2027, 4, 18),
        active: false,
        replacesRegular: false,
        replaceDates: const ['2027-04-07'],
        replaceWeekdays: const [1, 2, 3, 4, 5],
        image: const MediaImage.url('/media/lent.webp', alt: 'Lent'),
        imageStyle: 'banner',
        program: const ProgramInfo(venue: 'main'),
        announceUpcoming: false,
        announceFrom: DateTime.utc(2027, 2, 20),
        updatedAt: stamp,
      );

      final forced = seasonForcedActive(inactive);
      expect(
        (
          forced.id,
          forced.key,
          forced.nameAr,
          forced.nameEn,
          forced.startsAt,
          forced.endsAt,
          forced.active,
          forced.replacesRegular,
          forced.replaceDates,
          forced.replaceWeekdays,
          forced.image,
          forced.imageStyle,
          forced.program,
          forced.announceUpcoming,
          forced.announceFrom,
          forced.updatedAt,
        ),
        (
          inactive.id,
          inactive.key,
          inactive.nameAr,
          inactive.nameEn,
          inactive.startsAt,
          inactive.endsAt,
          true,
          inactive.replacesRegular,
          inactive.replaceDates,
          inactive.replaceWeekdays,
          inactive.image,
          inactive.imageStyle,
          inactive.program,
          inactive.announceUpcoming,
          inactive.announceFrom,
          stamp,
        ),
      );

      const withoutStamp = Season(id: 'draft-null', key: 'draft', nameAr: 'مسودة', nameEn: 'Draft', active: false);
      final forcedNull = seasonForcedActive(withoutStamp);
      expect((forcedNull.active, forcedNull.updatedAt), (true, null));
    });
  });
}
