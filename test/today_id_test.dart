import 'dart:math';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/today.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DayEvent persistent ID & NFC normalization (ADR-059)', () {
    test('nfcNormalizeArabic canonically composes decomposed Arabic sequences', () {
      // \u0627\u0653 -> \u0622 (Alif with Madda above)
      expect(nfcNormalizeArabic('\u0627\u0653'), '\u0622');

      // \u0627\u0654 -> \u0623 (Alif with Hamza above)
      expect(nfcNormalizeArabic('\u0627\u0654'), '\u0623');

      // \u0648\u0654 -> \u0624 (Waw with Hamza above)
      expect(nfcNormalizeArabic('\u0648\u0654'), '\u0624');

      // \u0627\u0655 -> \u0625 (Alif with Hamza below)
      expect(nfcNormalizeArabic('\u0627\u0655'), '\u0625');

      // \u064A\u0654 -> \u0626 (Yeh with Hamza above)
      expect(nfcNormalizeArabic('\u064A\u0654'), '\u0626');

      // \u0647\u0654 -> \u06C0 (Heh with Hamza above)
      expect(nfcNormalizeArabic('\u0647\u0654'), '\u06C0');

      // Already composed string remains unchanged
      const composed = 'كنيسة القديسين مكسيموس ودوماديوس والأنبا موسى الأسود';
      expect(nfcNormalizeArabic(composed), composed);
    });

    test('nfcNormalizeArabic sorts contiguous harakat by Canonical Combining Class (CCC)', () {
      // Fatha (\u064E, CCC 27) and Shadda (\u0651, CCC 33)
      // Regardless of input order, Canonical Combining Class sorts \u0651 (33) after \u064E (27)?
      // Actually Shadda is 33, Fatha is 27. So Fatha then Shadda: 27 <= 33.
      // If entered as Shadda (33) then Fatha (27), stable sort puts Fatha (27) before Shadda (33).
      final s1 = nfcNormalizeArabic('\u0645\u0651\u064E'); // Meem + Shadda + Fatha
      final s2 = nfcNormalizeArabic('\u0645\u064E\u0651'); // Meem + Fatha + Shadda
      expect(s1, equals(s2));
    });

    test('computeHashId produces deterministic 10-char lowercase hex SHA-1 prefix matching JS NFC', () {
      final hash1 = DayEvent.computeHashId('2026-11-05', '18:30', 'الليلة الرابعة');
      final hash2 = DayEvent.computeHashId('2026-11-05', '18:30', 'الليلة الرابعة');
      expect(hash1, equals(hash2));
      expect(hash1, matches(RegExp(r'^[0-9a-f]{10}$')));

      // Trimming whitespace does not change hash
      final hashTrimmed = DayEvent.computeHashId('  2026-11-05  ', '  18:30  ', '  الليلة الرابعة  ');
      expect(hashTrimmed, equals(hash1));
    });

    test('generateRandomId returns 8-character [a-z0-9]{8} string', () {
      final rng = Random(42);
      final id1 = DayEvent.generateRandomId(rng);
      final id2 = DayEvent.generateRandomId(rng);

      expect(id1.length, 8);
      expect(id1, matches(RegExp(r'^[a-z0-9]{8}$')));
      expect(id2.length, 8);
      expect(id2, matches(RegExp(r'^[a-z0-9]{8}$')));
      expect(id1, isNot(equals(id2)));
    });

    test('DayEvent.fromStored parses 17th id field when present and valid', () {
      // 17 fields: last field is random 8-char id 'abc12345'
      const raw17 = '2026-11-05\u001f\u001f18:30\u001f21:30\u001fنهضة\u001fRevival\u001fابونا\u001fFr\u001fموضوع\u001fTopic\u001fملاحظة\u001fNote\u001f/contact\u001fhttps://drive.google.com/pdf\u001fبرنامج\u001fProgram\u001fabc12345';
      final event = DayEvent.fromStored(raw17)!;

      expect(event.id, 'abc12345');
      expect(event.titleAr, 'نهضة');
      expect(event.start, '18:30');
    });

    test('DayEvent.fromStored falls back to 10-char SHA-1 prefix on legacy 13 or 16-field rows', () {
      // 16 fields (no 17th id)
      const raw16 = '2026-11-05\u001f\u001f18:30\u001f21:30\u001fالليلة الرابعة\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f';
      final event = DayEvent.fromStored(raw16)!;

      final expectedHash = DayEvent.computeHashId('2026-11-05', '18:30', 'الليلة الرابعة');
      expect(event.id, equals(expectedHash));
      expect(event.id.length, 10);
      expect(event.id, matches(RegExp(r'^[0-9a-f]{10}$')));
    });

    test('DayEvent.fromStored replaces invalid 17th id with computeHashId fallback', () {
      // 17th field with invalid characters (uppercase or symbols)
      const rawBadId = '2026-11-05\u001f\u001f18:30\u001f21:30\u001fنهضة\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001fBAD_ID!';
      final event = DayEvent.fromStored(rawBadId)!;

      final expectedHash = DayEvent.computeHashId('2026-11-05', '18:30', 'نهضة');
      expect(event.id, equals(expectedHash));
    });
  });

  group('PR 8.2e parity locks & report-only Stopwatch benchmark', () {
    test('nfcNormalizeArabic handles empty and plain strings', () {
      expect(nfcNormalizeArabic(''), '');
      expect(nfcNormalizeArabic('St. Maximus'), 'St. Maximus');
    });

    test('nfcNormalizeArabic preserves canonical order across 3 marks and equal CCC', () {
      // 3 combining marks: Shadda (33), Fatha (30), Maddah above (230)
      final perm1 = nfcNormalizeArabic('\u0645\u0653\u0651\u064E');
      final perm2 = nfcNormalizeArabic('\u0645\u064E\u0651\u0653');
      expect(perm1, '\u0645\u064E\u0651\u0653');
      expect(perm1, equals(perm2));

      // Same CCC preserves relative order (Hamza below 220, Subscript Alef 220)
      expect(nfcNormalizeArabic('\u0628\u0655\u0656'), '\u0628\u0655\u0656');
    });

    test('DayEvent.fromStored rejects invalid inputs', () {
      expect(DayEvent.fromStored(null), isNull);
      expect(DayEvent.fromStored('not-a-date\u001f\u001f\u001f\u001fTitle'), isNull);
      expect(DayEvent.fromStored('2026-11-05\u001f\u001f\u001f\u001f   '), isNull);
    });

    test('DayEvent.fromStored parses map format with order and overnight flag', () {
      final fromMap = DayEvent.fromStored(3, {
        'date': '2026-11-05',
        'start': '22:00',
        'end': '02:00',
        'titleAr': 'سهرات كيهك',
        'id': 'kiahk123',
      })!;
      expect(fromMap.order, 3);
      expect(fromMap.id, 'kiahk123');
      expect(fromMap.overnight, isTrue);

      final afterMidnight = CairoTime.at(2026, 11, 6, 1 * 60 + 30);
      expect(fromMap.reminderDay(afterMidnight), DateTime.utc(2026, 11, 5));
    });

    test('DayEvent.reminderDay rolls multi-day non-overnight events after end', () {
      final multiDay = DayEvent(
        id: 'multi001',
        titleAr: 'نهضة',
        date: DateTime(2026, 11, 5),
        endDate: DateTime(2026, 11, 7),
        start: '18:00',
        end: '20:00',
      );
      expect(multiDay.reminderDay(CairoTime.at(2026, 11, 5, 19 * 60)), DateTime.utc(2026, 11, 5));
      expect(multiDay.reminderDay(CairoTime.at(2026, 11, 5, 20 * 60 + 5)), DateTime.utc(2026, 11, 6));
    });

    test('SynaxariumData.fromMap filters empty days and invalid days type', () {
      final data = SynaxariumData.fromMap({
        'fetchedAt': '2026-11-05T10:00:00Z',
        'days': {
          '2026-11-05': {
            'feastAr': 'عيد',
            'ar': ['تذكار'],
          },
          '2026-11-06': <String, dynamic>{},
        },
      });
      expect(data.days.length, 1);
      expect(data.days['2026-11-05']?.feastAr, 'عيد');
      expect(SynaxariumData.fromMap({'days': 'invalid'}).days, isEmpty);
    });

    test('resolveTopEvent returns null when topEvent is off and picks church event first', () {
      final now = CairoTime.at(2026, 11, 5, 17 * 60);
      final event = DayEvent(
        id: 'ev1',
        titleAr: 'نهضة الشفعاء',
        titleEn: 'Intercessors Revival',
        date: DateTime(2026, 11, 5),
        start: '18:00',
        end: '21:00',
      );
      expect(
        resolveTopEvent(now: now, settings: const TodaySettings(topEvent: false), events: [event]),
        isNull,
      );
      final t1 = resolveTopEvent(now: now, settings: const TodaySettings(), events: [event])!;
      expect(t1.kind, TopEventKind.church);
      expect(t1.titleAr, 'نهضة الشفعاء');
    });

    test('resolveTopEvent falls back to programme service then Katameros feast', () {
      final now = CairoTime.at(2026, 11, 5, 17 * 60);
      final season = Season(
        id: 's1',
        key: 'kiahk',
        nameAr: 'كيهك',
        nameEn: 'Kiahk',
        startsAt: CairoTime.at(2026, 11, 1, 0),
        endsAt: CairoTime.at(2026, 11, 30, 23 * 60 + 59),
        active: true,
        replacesRegular: false,
      );
      final liturgy = Liturgy(
        id: 'l1',
        type: 'praise',
        nameAr: 'تسبحة كيهك',
        nameEn: 'Kiahk Praise',
        weekday: 4,
        start: '19:00',
        end: '22:00',
        seasonKey: 'kiahk',
        program: const ProgramInfo(speakerAr: 'أبونا فلان', topicAr: 'موضوع'),
      );
      final synaxarium = SynaxariumData(
        days: {
          '2026-11-05': const SynaxariumDay(
            feastAr: 'عيد القديس',
            ar: ['تذكار 1', 'تذكار 2', 'تذكار 3'],
          ),
        },
      );

      final t2 = resolveTopEvent(
        now: now,
        settings: const TodaySettings(),
        events: const [],
        synaxarium: synaxarium,
        liturgies: [liturgy],
        seasons: [season],
      )!;
      expect(t2.kind, TopEventKind.service);
      expect(t2.tonight, isTrue);

      final t3 = resolveTopEvent(
        now: now,
        settings: const TodaySettings(topEventServices: false),
        events: const [],
        synaxarium: synaxarium,
        liturgies: [liturgy],
        seasons: [season],
      )!;
      expect(t3.kind, TopEventKind.feast);
      expect(t3.linesAr, ['تذكار 1', 'تذكار 2']);
    });

    test('report-only 10,000-iteration Stopwatch microbenchmark', () {
      final now = CairoTime.at(2026, 11, 5, 17 * 60);
      final seasons = [
        for (var i = 0; i < 6; i++)
          Season(
            id: 's$i',
            key: 'season_$i',
            nameAr: 'موسم $i',
            nameEn: 'Season $i',
            startsAt: CairoTime.at(2026, 11, 1, 0),
            endsAt: CairoTime.at(2026, 11, 30, 23 * 60),
            active: i == 5,
            replacesRegular: false,
          ),
      ];
      final liturgies = [
        Liturgy(
          id: 'l1',
          type: 'praise',
          nameAr: 'تسبحة كيهك',
          nameEn: 'Kiahk Praise',
          weekday: 4,
          start: '19:00',
          end: '22:00',
          seasonKey: 'season_5',
          program: const ProgramInfo(speakerAr: 'أبونا', topicAr: 'موضوع'),
        ),
      ];
      const rawStored =
          '2026-11-05\u001f\u001f18:30\u001f21:30\u001fالليلة الرابعة\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f\u001f';
      const arabicInput = '\u0645\u0653\u0651\u064E كنيسة القديسين \u0627\u0654\u0644\u0623\u0646\u0628\u0627';

      final swNfc = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        nfcNormalizeArabic(arabicInput);
      }
      swNfc.stop();

      final swStored = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        DayEvent.fromStored(rawStored);
      }
      swStored.stop();

      final swProg = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        programmeServiceAt(now, liturgies, seasons);
      }
      swProg.stop();

      final swTop = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        resolveTopEvent(
          now: now,
          settings: const TodaySettings(),
          events: const [],
          liturgies: liturgies,
          seasons: seasons,
        );
      }
      swTop.stop();

      // Report-only (never asserted in CI).
      // ignore: avoid_print
      print('PR8.2e_BENCH nfc=${swNfc.elapsedMilliseconds}ms '
          'fromStored=${swStored.elapsedMilliseconds}ms '
          'programmeServiceAt=${swProg.elapsedMilliseconds}ms '
          'resolveTopEvent=${swTop.elapsedMilliseconds}ms');
    });
  });
}
