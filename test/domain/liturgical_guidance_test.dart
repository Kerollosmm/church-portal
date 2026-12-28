import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_notices.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/coptic_feasts.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/liturgical_guidance.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:flutter_test/flutter_test.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
  nameEn: 'St. Maximos & St. Domadius Church',
  addressAr: 'آخر شارع 45، العصافرة قبلي، الإسكندرية',
  addressEn: 'End of St. 45, El-Asafra, Alexandria',
);

bool _allEnabled(String _) => true;

Matcher _containsAllSubstrings(List<String> expected) =>
    allOf([for (final s in expected) contains(s)]);

void main() {
  setUpAll(CairoTime.ensureInitialized);

  _registerRule2Tests();
  _registerPauseNoticeTests();
  _registerSuggestionTests();
  _registerAssistantContextTests();
}

void _registerRule2Tests() {
  group('Coptic liturgical Rule #2 wording', () {
    test('copticWeddingLockoutPromptRule covers all fasting seasons, Wed/Fri, and universal condolence access', () {
      expect(
        copticWeddingLockoutPromptRule,
        _containsAllSubstrings(const [
          'Great Lent',
          'Holy Week',
          'Nativity Fast',
          'Kiahk',
          "Jonah's Fast",
          "Apostles' Fast",
          "St. Mary's Fast",
          'Wednesdays and Fridays',
          'Condolence (عزاء)',
          'remain open in every season',
        ]),
      );
    });

    test('calendarWeddingLockoutNote mentions fasting lockout and condolence availability on fast and plain days', () {
      final notes = [
        calendarWeddingLockoutNote(const CopticFast('الصوم الكبير', 'Great Lent')),
        calendarWeddingLockoutNote(null),
      ];
      final expected = _containsAllSubstrings(const [
        'Wednesdays and Fridays',
        'عزاء',
        'remain open in every season',
      ]);
      expect(notes, everyElement(expected));
    });
  });
}

void _registerPauseNoticeTests() {
  group('contactWeddingPauseNotice', () {
    test('reuses SeasonPresetNotice season name and Cairo resume bound in Arabic and English', () {
      final notice = SeasonPresetNotice(
        seasonId: 'hw-2027',
        seasonKey: SeasonKeys.holyWeek,
        seasonNameAr: 'أسبوع الآلام المقدس',
        seasonNameEn: 'Holy Week',
        phase: SeasonPresetPhase.running,
        isStaged: false,
        hideMeetings: true,
        weddingOff: true,
        startsAt: CairoTime.at(2027, 4, 25).toUtc(),
        endsAt: CairoTime.at(2027, 5, 2, 23 * 60 + 59).toUtc(),
      );

      final ar = contactWeddingPauseNotice(arabic: true, presetNotice: notice);
      final en = contactWeddingPauseNotice(arabic: false, presetNotice: notice);

      expect(ar, _containsAllSubstrings(const ['أسبوع الآلام المقدس', '2027-05-02', 'العزاء']));
      expect(en, _containsAllSubstrings(const ['Holy Week', '2027-05-02', 'Condolence (عزاء)']));
    });

    test('falls back cleanly to active fasting season, calendar fast, or generic manual pause', () {
      final season = Season(
        id: 'marian-2026',
        key: SeasonKeys.marian,
        nameAr: 'صوم السيدة العذراء',
        nameEn: "St. Mary's Fast",
        startsAt: CairoTime.at(2026, 8, 7).toUtc(),
        endsAt: CairoTime.at(2026, 8, 22).toUtc(),
      );
      final fromSeasonEn = contactWeddingPauseNotice(arabic: false, activeFastingSeason: season);
      expect(fromSeasonEn, _containsAllSubstrings(const ["St. Mary's Fast", 'resumes after 2026-08-21', 'Condolence (عزاء)']));

      final fromFastAr = contactWeddingPauseNotice(
        arabic: true,
        activeFast: const CopticFast('صوم الميلاد المجيد', 'Nativity Fast'),
      );
      expect(fromFastAr, _containsAllSubstrings(const ['صوم الميلاد المجيد', 'العزاء']));

      final genericAr = contactWeddingPauseNotice(arabic: true);
      final genericEn = contactWeddingPauseNotice(arabic: false);
      expect(genericAr, _containsAllSubstrings(const ['الأفراح', 'العزاء']));
      expect(genericEn, _containsAllSubstrings(const ['Wedding (فرح)', 'Condolence (عزاء)']));
    });

    test('formats inclusive end date for midnight and April DST spring-forward endsAt while preserving non-midnight endsAt', () {
      // April DST spring-forward Friday: 2026-04-24 01:00 EEST == 2026-04-23T22:00:00Z -> resumes after 2026-04-23
      final dstPreset = SeasonPresetNotice(
        seasonId: 'gl-2026',
        seasonKey: SeasonKeys.greatLent,
        seasonNameAr: 'الصوم الكبير',
        seasonNameEn: 'Great Lent',
        phase: SeasonPresetPhase.running,
        isStaged: false,
        hideMeetings: false,
        weddingOff: true,
        startsAt: CairoTime.at(2026, 4, 15).toUtc(),
        endsAt: DateTime.utc(2026, 4, 23, 22, 0),
      );
      expect(
        contactWeddingPauseNotice(arabic: true, presetNotice: dstPreset),
        _containsAllSubstrings(const ['الصوم الكبير', 'يُستأنف بعد 2026-04-23', 'العزاء']),
      );
      expect(
        contactWeddingPauseNotice(arabic: false, presetNotice: dstPreset),
        _containsAllSubstrings(const ['Great Lent', 'resumes after 2026-04-23', 'Condolence (عزاء)']),
      );

      // 01:01 EEST on spring-forward Friday keeps 2026-04-24
      final dstAfterStartSeason = Season(
        id: 'gl-2026-after',
        key: SeasonKeys.greatLent,
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: CairoTime.at(2026, 4, 15).toUtc(),
        endsAt: CairoTime.at(2026, 4, 24, 61).toUtc(),
      );
      expect(
        contactWeddingPauseNotice(arabic: true, activeFastingSeason: dstAfterStartSeason),
        contains('يُستأنف بعد 2026-04-24'),
      );
      expect(
        contactWeddingPauseNotice(arabic: false, activeFastingSeason: dstAfterStartSeason),
        contains('resumes after 2026-04-24'),
      );
    });
  });
}

void _registerSuggestionTests() {
  group('defaultAssistantSuggestions', () {
    test('adapts to holy_week by showing Pascha prompts and omitting weekly masses and Sunday school', () {
      final ar = defaultAssistantSuggestions(
        arabic: true,
        enabled: _allEnabled,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
      );
      final en = defaultAssistantSuggestions(
        arabic: false,
        enabled: _allEnabled,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
      );

      expect(
        ar.join('\n'),
        allOf([
          contains('البصخة'),
          contains('خميس العهد'),
          isNot(contains('مدارس الأحد')),
          isNot(contains('قداسات بكرة')),
        ]),
      );
      expect(
        en.join('\n'),
        allOf([
          contains('Pascha'),
          contains('Covenant Thursday'),
          isNot(contains('Sunday school')),
          isNot(contains("tomorrow's liturgy")),
        ]),
      );
    });

    test('adapts to kiahk, great_lent, revival_mary/marian, and resurrection/pascha', () {
      const cases = [
        (false, SeasonKeys.kiahk, 'Kiahk'),
        (true, SeasonKeys.greatLent, 'الصوم الكبير'),
        (false, 'revival_mary', "St. Mary's Fast"),
        (false, SeasonKeys.marian, "St. Mary's Fast"),
        (false, 'resurrection', 'Resurrection'),
        (false, SeasonKeys.pascha, 'Resurrection'),
      ];
      for (final (arabic, key, expected) in cases) {
        final result = defaultAssistantSuggestions(
          arabic: arabic,
          enabled: _allEnabled,
          activeSeasonKeys: [key],
        );
        expect(result.join('\n'), contains(expected), reason: key);
      }
    });

    test('adapts to all 13 canonical liturgical SeasonKeys with bilingual non-default chips and section gating', () {
      final defaultAr = defaultAssistantSuggestions(arabic: true, enabled: _allEnabled);
      final defaultEn = defaultAssistantSuggestions(arabic: false, enabled: _allEnabled);
      final liturgicalKeys = [for (final k in SeasonKeys.all) if (k != SeasonKeys.summer) k];
      expect(liturgicalKeys, hasLength(13));

      for (final key in liturgicalKeys) {
        final ar = defaultAssistantSuggestions(arabic: true, enabled: _allEnabled, activeSeasonKeys: [key]);
        final en = defaultAssistantSuggestions(arabic: false, enabled: _allEnabled, activeSeasonKeys: [key]);
        expect(ar, isNotEmpty, reason: '$key ar');
        expect(en, isNotEmpty, reason: '$key en');
        expect(ar, isNot(equals(defaultAr)), reason: '$key ar should not fall back to defaults');
        expect(en, isNot(equals(defaultEn)), reason: '$key en should not fall back to defaults');
        expect(ar.join('\n'), isNot(contains('مدارس الأحد')), reason: '$key ar should omit Sunday school default');
        expect(en.join('\n'), isNot(contains('Sunday school')), reason: '$key en should omit Sunday school default');

        // Section gating: disabling all sections yields empty list; disabling schedule removes schedule prompts.
        expect(
          defaultAssistantSuggestions(arabic: true, enabled: (_) => false, activeSeasonKeys: [key]),
          isEmpty,
          reason: '$key disabled all',
        );
        final withoutSchedule = defaultAssistantSuggestions(
          arabic: false,
          enabled: (section) => section != Sections.schedule,
          activeSeasonKeys: [key],
        );
        expect(withoutSchedule.length, lessThan(en.length), reason: '$key schedule gating');
      }

      // Summer (non-liturgical) still falls back to default suggestions.
      expect(
        defaultAssistantSuggestions(arabic: false, enabled: _allEnabled, activeSeasonKeys: const [SeasonKeys.summer]),
        equals(defaultEn),
      );
    });

    test('adapts to newly added seasons, custom revival_* fallback, priority order, and contactForm gating', () {
      const cases = [
        (true, SeasonKeys.nativity, 'عيد الميلاد'),
        (false, SeasonKeys.nativity, 'Nativity Eve'),
        (true, SeasonKeys.epiphany, 'اللقان'),
        (false, SeasonKeys.epiphany, 'Lakkan'),
        (true, SeasonKeys.nayrouz, 'عيد النيروز'),
        (false, SeasonKeys.nayrouz, 'Nayrouz'),
        (true, SeasonKeys.fast, 'قداسات الصوم'),
        (false, SeasonKeys.fast, 'wedding hall booking'),
        (true, SeasonKeys.jonahFast, 'صوم يونان'),
        (false, SeasonKeys.jonahFast, "Jonah's Fast"),
        (true, SeasonKeys.revivalMaximus, 'مكسيموس ودوماديوس'),
        (false, SeasonKeys.revivalMaximus, 'St. Maximus & Domadius'),
        (true, SeasonKeys.revivalMoses, 'الأنبا موسى الأسود'),
        (false, SeasonKeys.revivalMoses, 'St. Moses the Black'),
        (true, 'revival_george', 'نهضة وقداسات الكنيسة'),
        (false, 'revival_george', 'evening revival'),
      ];
      for (final (arabic, key, expected) in cases) {
        final result = defaultAssistantSuggestions(
          arabic: arabic,
          enabled: _allEnabled,
          activeSeasonKeys: [key],
        );
        expect(result.join('\n'), contains(expected), reason: '$key ($arabic)');
      }

      // Liturgical priority: holy_week beats major feasts, major feasts beat fasts and revivals.
      expect(
        defaultAssistantSuggestions(
          arabic: false,
          enabled: _allEnabled,
          activeSeasonKeys: const [SeasonKeys.revivalMaximus, SeasonKeys.nativity, SeasonKeys.holyWeek],
        ).join('\n'),
        contains('Pascha'),
      );
      expect(
        defaultAssistantSuggestions(
          arabic: false,
          enabled: _allEnabled,
          activeSeasonKeys: const [SeasonKeys.revivalMaximus, SeasonKeys.fast, SeasonKeys.nativity],
        ).join('\n'),
        contains('Nativity Eve'),
      );

      // Disabling Sections.contactForm hides the wedding hall lockout chip during fast and jonah_fast.
      for (final key in const [SeasonKeys.fast, SeasonKeys.jonahFast]) {
        final noForm = defaultAssistantSuggestions(
          arabic: false,
          enabled: (section) => section != Sections.contactForm,
          activeSeasonKeys: [key],
        );
        expect(noForm.join('\n'), isNot(contains('wedding hall')), reason: '$key contactForm gating');
      }
    });

    test('returns default suggestions when no special season is active and respects section gating', () {
      final defaultsEn = defaultAssistantSuggestions(arabic: false, enabled: _allEnabled);
      expect(defaultsEn, containsAll(["What are tomorrow's liturgy times?", 'Sunday school schedule']));

      final gated = defaultAssistantSuggestions(
        arabic: false,
        enabled: (section) => section != Sections.schedule && section != Sections.dailyVerse,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
      );
      expect(gated, ['Church address & directions']);
    });
  });
}

void _registerAssistantContextTests() {
  group('assistant_context.dart Rule #2 grounding', () {
    test('churchCalendarLine always includes wedding lockout and condolence availability', () {
      final lines = [
        churchCalendarLine(FeatureSettings.defaults, DateTime.utc(2026, 10, 8, 10)),
        churchCalendarLine(FeatureSettings.defaults, DateTime.utc(2027, 3, 15, 10)),
      ];
      final expected = _containsAllSubstrings(const [
        'Wednesdays and Fridays',
        'عزاء',
        'remain open in every season',
      ]);
      expect(lines, everyElement(expected));
    });

    test('buildAssistantInstruction includes Rule #2 even when weddingBookingOff is false', () {
      final prompt = buildAssistantInstruction(AssistantPromptData(
        settings: _church,
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: DateTime.utc(2026, 10, 8, 10),
        features: const FeatureSettings(weddingBookingOff: false),
      ));
      expect(prompt, contains(copticWeddingLockoutPromptRule));
    });
  });
}
