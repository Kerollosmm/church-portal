import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:flutter_test/flutter_test.dart';

void _expectContainsAll(String text, List<String> needles) {
  for (final needle in needles) {
    expect(text, contains(needle));
  }
}

void _expectOmitsAll(String text, List<String> needles) {
  for (final needle in needles) {
    expect(text, isNot(contains(needle)));
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  const baseSettings = ChurchSettings(
    nameAr: 'كنيسة مكسيموس ودوماديوس',
    nameEn: 'St. Maximus & St. Domadius Church',
    addressAr: 'العصافرة قبلي',
    addressEn: 'El-Asafra Qebly',
  );

  AssistantPromptData makeData({
    required DateTime now,
    List<Liturgy> liturgies = const [],
    List<Season> seasons = const [],
    FeatureSettings features = FeatureSettings.defaults,
    AssistantSettings assistant = AssistantSettings.defaults,
  }) =>
      AssistantPromptData(
        settings: baseSettings,
        liturgies: liturgies,
        seasons: seasons,
        meetings: const [],
        activities: const [],
        facilities: const [],
        features: features,
        assistant: assistant,
        now: now,
      );

  group('live season summary & grounding', () {
    test('no active season + upcoming season emits Arabic empty line and next season countdown', () {
      final now = CairoTime.at(2026, 12, 4, 14 * 60 + 30);
      final holyWeek = Season(
        id: 'holy-week-2027',
        key: 'holy-week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2027, 4, 25, 0),
        endsAt: CairoTime.at(2027, 5, 1, 23 * 60 + 59),
        replacesRegular: true,
      );
      final unannounced = Season(
        id: 'hidden-fast',
        key: 'hidden-fast',
        nameAr: 'صوم مخفي',
        nameEn: 'Hidden Fast',
        startsAt: CairoTime.at(2027, 2, 1, 0),
        endsAt: CairoTime.at(2027, 3, 1, 23 * 60 + 59),
        announceUpcoming: false,
      );
      final futureAnnounce = Season(
        id: 'delayed-fast',
        key: 'delayed-fast',
        nameAr: 'صوم مؤجل',
        nameEn: 'Delayed Fast',
        startsAt: CairoTime.at(2027, 2, 15, 0),
        endsAt: CairoTime.at(2027, 3, 1, 23 * 60 + 59),
        announceFrom: CairoTime.at(2027, 1, 1, 0),
      );

      final prompt = buildAssistantInstruction(makeData(
        now: now,
        seasons: [holyWeek, unannounced, futureAnnounce],
      ));

      _expectContainsAll(prompt, [
        'Current church season: none (لا يوجد موسم جاري حاليًا).',
        'Next upcoming season: Holy Week (أسبوع الآلام), starts 2027-04-25 (in 142 days).',
        'answer ONLY from the Current/Next church season lines, "Holy seasons", "Services today and the next 7 days", '
            '"Weekly liturgy schedule (regular)", and "Special one-off services" below',
      ]);
      _expectOmitsAll(prompt, ['Hidden Fast', 'Delayed Fast']);
    });

    test('active season emits Cairo bounds and next upcoming season', () {
      final now = CairoTime.at(2027, 1, 6, 12 * 60);
      final nativity = Season(
        id: 'nativity-2027',
        key: 'nativity',
        nameAr: 'عيد الميلاد',
        nameEn: 'Nativity Feast',
        startsAt: CairoTime.at(2027, 1, 6, 18 * 60),
        endsAt: CairoTime.at(2027, 1, 7, 12 * 60),
        replacesRegular: true,
      );
      final activeFast = Season(
        id: 'nativity-fast',
        key: 'nativity-fast',
        nameAr: 'صوم الميلاد',
        nameEn: 'Nativity Fast',
        startsAt: CairoTime.at(2026, 11, 25, 0),
        endsAt: CairoTime.at(2027, 1, 6, 17 * 60 + 59),
      );

      final prompt = buildAssistantInstruction(makeData(
        now: now,
        seasons: [activeFast, nativity],
      ));

      _expectContainsAll(prompt, [
        'Current church season: Nativity Fast (صوم الميلاد) (2026-11-25 -> 2027-01-06 17:59).',
        'Next upcoming season: Nativity Feast (عيد الميلاد), starts today 2027-01-06 18:00 (in 0 days).',
      ]);
    });

    test('no active season and no upcoming season emits explicit none announced', () {
      final prompt = buildAssistantInstruction(makeData(
        now: CairoTime.at(2026, 12, 4, 10 * 60),
      ));

      _expectContainsAll(prompt, [
        'Current church season: none (لا يوجد موسم جاري حاليًا).',
        'Next upcoming season: none announced (لا يوجد موسم قادم مُعلن حاليًا).',
      ]);
    });

    test('Sections.schedule disabled omits season lines, 7-day schedule, and grounding rule', () {
      final offSchedule = FeatureSettings.defaults.copyWith(
        sections: {...FeatureSettings.defaults.sections, Sections.schedule: false},
      );
      final holyWeek = Season(
        id: 'hw',
        key: 'holy-week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2027, 4, 25, 0),
        endsAt: CairoTime.at(2027, 5, 1, 23 * 60 + 59),
      );

      final prompt = buildAssistantInstruction(makeData(
        now: CairoTime.at(2026, 12, 4, 10 * 60),
        seasons: [holyWeek],
        features: offSchedule,
      ));

      _expectOmitsAll(prompt, [
        'Current church season:',
        'Next upcoming season:',
        'Services today and the next 7 days',
        'Current/Next church season lines',
      ]);
    });
  });

  group('7-day liturgy window, Cairo midnight, and [UNCONFIRMED]', () {
    test('includes today + next 7 days with tomorrow present/absent, dated one-off, and overnight continuation', () {
      final liturgies = [
        const Liturgy(
          id: 'sun-mass',
          nameAr: 'قداس الأحد',
          nameEn: 'Sunday Liturgy',
          type: 'mass',
          weekday: 7,
          start: '07:00',
          end: '09:30',
        ),
        Liturgy(
          id: 'thu-vigil',
          nameAr: 'سهرية خاصة',
          nameEn: 'Special Vigil',
          type: 'vespers',
          date: CairoTime.at(2026, 12, 10, 0),
          start: '22:00',
          end: '02:00',
        ),
      ];

      final prompt = buildAssistantInstruction(makeData(
        now: CairoTime.at(2026, 12, 4, 10 * 60),
        liturgies: liturgies,
      ));

      _expectContainsAll(prompt, [
        '## Services today and the next 7 days (exactly as the website shows them)',
        '- Today 2026-12-04 (Friday): no services listed.',
        '- Tomorrow 2026-12-05 (Saturday): no services listed.',
        '- 2026-12-06 (Sunday): Sunday Liturgy (قداس الأحد) [mass] 07:00 AM – 09:30 AM',
        '- 2026-12-10 (Thursday): Special Vigil (سهرية خاصة) [vespers] 10:00 PM – 02:00 AM (ends the next morning, after midnight)',
        '- 2026-12-11 (Friday): [CONTINUES from the evening before, until 02:00 AM] Special Vigil',
      ]);
    });

    test('Cairo midnight boundary shifts Today/Tomorrow, days remaining, and active season at 22:00 UTC', () {
      final season = Season(
        id: 'midnight-season',
        key: 'test-fast',
        nameAr: 'صوم تجريبي',
        nameEn: 'Test Fast',
        startsAt: CairoTime.at(2026, 12, 5, 0),
        endsAt: CairoTime.at(2026, 12, 10, 23 * 60 + 59),
      );

      final beforeMidnight = buildAssistantInstruction(makeData(
        now: DateTime.utc(2026, 12, 4, 21, 59),
        seasons: [season],
      ));
      final atMidnight = buildAssistantInstruction(makeData(
        now: DateTime.utc(2026, 12, 4, 22, 0),
        seasons: [season],
      ));

      _expectContainsAll(beforeMidnight, [
        'Today in Cairo: 2026-12-04 (Friday)',
        'Current church season: none (لا يوجد موسم جاري حاليًا).',
        'Next upcoming season: Test Fast (صوم تجريبي), starts 2026-12-05 (in 1 day).',
      ]);
      _expectContainsAll(atMidnight, [
        'Today in Cairo: 2026-12-05 (Saturday)',
        'Current church season: Test Fast (صوم تجريبي) (2026-12-05 -> 2026-12-10).',
        'Next upcoming season: none announced (لا يوجد موسم قادم مُعلن حاليًا).',
      ]);
    });

    test('[UNCONFIRMED] handling is preserved across 7-day schedule when mentionUnconfirmed toggles', () {
      const sampleMass = Liturgy(
        id: 'sample-mon',
        nameAr: 'قداس الإثنين',
        nameEn: 'Monday Liturgy',
        type: 'mass',
        weekday: 1,
        start: '07:00',
        end: '09:00',
        sample: true,
      );

      final withTag = buildAssistantInstruction(makeData(
        now: CairoTime.at(2026, 12, 4, 10 * 60),
        liturgies: const [sampleMass],
        assistant: const AssistantSettings(mentionUnconfirmed: true),
      ));
      final withoutTag = buildAssistantInstruction(makeData(
        now: CairoTime.at(2026, 12, 4, 10 * 60),
        liturgies: const [sampleMass],
        assistant: const AssistantSettings(mentionUnconfirmed: false),
      ));

      expect(withTag, contains('- 2026-12-07 (Monday): [UNCONFIRMED] Monday Liturgy'));
      expect(withoutTag, contains('- 2026-12-07 (Monday): Monday Liturgy'));
      expect(withoutTag, isNot(contains('[UNCONFIRMED] ')));
    });
  });

  group('Bug 2: Ask prompt season settings consistency', () {
    test('additive Kiahk season reflects BOTH active season prayers and regular weekly masses cleanly', () {
      final now = CairoTime.at(2027, 1, 2, 10 * 60); // Saturday
      final kiahk = Season(
        id: 'kiahk-2027',
        key: 'kiahk',
        nameAr: 'كيهك',
        nameEn: 'Kiahk',
        startsAt: CairoTime.at(2026, 12, 10),
        endsAt: CairoTime.at(2027, 1, 6, 23 * 60 + 59),
        replacesRegular: false,
        active: true,
      );
      const kiahkPraise = Liturgy(
        id: 'kiahk-praise',
        type: 'praise',
        nameAr: 'تسبحة كيهك',
        nameEn: 'Kiahk Praise',
        seasonKey: 'kiahk',
        weekday: 6,
        start: '20:00',
        end: '23:00',
      );
      const regularSun = Liturgy(
        id: 'reg-sun',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Liturgy',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );

      final prompt = buildAssistantInstruction(makeData(
        now: now,
        liturgies: const [kiahkPraise, regularSun],
        seasons: [kiahk],
      ));

      _expectContainsAll(prompt, [
        'Current church season: Kiahk (كيهك)',
        '[ADDITIVE — regular services continue] [ACTIVE NOW]',
        'Kiahk Praise (تسبحة كيهك)',
        'Sunday Liturgy (قداس الأحد)',
      ]);
    });

    test('running SeasonPreset with PresetOption.replaceRegular treats matching active season as replacing regular', () {
      final now = CairoTime.at(2027, 1, 6, 10 * 60); // Wednesday
      final nativity = Season(
        id: 'nativity-2027',
        key: 'nativity',
        nameAr: 'عيد الميلاد',
        nameEn: 'Nativity Feast',
        startsAt: CairoTime.at(2027, 1, 5),
        endsAt: CairoTime.at(2027, 1, 8),
        replacesRegular: false,
        active: true,
      );
      const nativityMass = Liturgy(
        id: 'nat-1',
        type: 'mass',
        nameAr: 'قداس العيد',
        nameEn: 'Feast Mass',
        seasonKey: 'nativity',
        date: null,
        weekday: 3,
        start: '19:00',
        end: '22:00',
      );
      const regularWed = Liturgy(
        id: 'reg-wed',
        type: 'mass',
        nameAr: 'قداس الأربعاء المعتاد',
        nameEn: 'Regular Wednesday Mass',
        weekday: 3,
        start: '07:00',
        end: '09:00',
      );
      final features = FeatureSettings(
        seasonPreset: SeasonPreset(
          seasonId: 'nativity-2027',
          seasonKey: 'nativity',
          options: const [PresetOption.replaceRegular],
          startsAt: CairoTime.at(2027, 1, 5),
          endsAt: CairoTime.at(2027, 1, 8),
          appliedAt: CairoTime.at(2027, 1, 4),
        ),
      );

      final prompt = buildAssistantInstruction(makeData(
        now: now,
        liturgies: const [nativityMass, regularWed],
        seasons: [nativity],
        features: features,
      ));

      expect(prompt, contains('[REPLACES regular schedule] [ACTIVE NOW]'));
      final sevenDayStart = prompt.indexOf('## Services today and the next 7 days');
      final sevenDaySection = prompt.substring(sevenDayStart);
      expect(sevenDaySection, contains('- Today 2027-01-06 (Wednesday): Feast Mass'));
      expect(sevenDaySection, contains('NOT held (the season replaces them): Regular Wednesday Mass'));
      expect(sevenDaySection, isNot(contains('- Today 2027-01-06 (Wednesday): Regular Wednesday Mass')));
    });

    test('active unbounded season appears before later future announced season in Holy seasons', () {
      final now = CairoTime.at(2027, 1, 20, 10 * 60);
      const unboundedActive = Season(
        id: 'kiahk-open',
        key: 'kiahk',
        nameAr: 'كيهك المفتوح',
        nameEn: 'Active Open Kiahk',
        replacesRegular: false,
        active: true,
      );
      final futureSeason = Season(
        id: 'future-hw',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام القادم',
        nameEn: 'Future Holy Week',
        startsAt: CairoTime.at(2027, 4, 25),
        endsAt: CairoTime.at(2027, 5, 2),
        announceUpcoming: true,
        replacesRegular: true,
        active: true,
      );
      const activePrayer = Liturgy(
        id: 'kp1',
        type: 'praise',
        nameAr: 'تسبحة',
        nameEn: 'Kiahk Vigil',
        seasonKey: 'kiahk',
        weekday: 3,
        start: '19:00',
        end: '21:00',
      );
      const futurePrayer = Liturgy(
        id: 'hp1',
        type: 'praise',
        nameAr: 'بصخة',
        nameEn: 'Pascha',
        seasonKey: 'holy_week',
        weekday: 1,
        start: '18:00',
        end: '20:00',
      );

      final prompt = buildAssistantInstruction(makeData(
        now: now,
        liturgies: const [activePrayer, futurePrayer],
        seasons: [futureSeason, unboundedActive],
      ));

      final idxActive = prompt.indexOf('### Active Open Kiahk');
      final idxFuture = prompt.indexOf('### Future Holy Week');
      expect(idxActive, greaterThan(0));
      expect(idxFuture, greaterThan(idxActive));
    });
  });
}
