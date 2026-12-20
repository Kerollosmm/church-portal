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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Coptic liturgical Rule #2 wording', () {
    test('copticWeddingLockoutPromptRule covers all fasting seasons, Wed/Fri, and universal condolence access', () {
      expect(copticWeddingLockoutPromptRule, contains('Great Lent'));
      expect(copticWeddingLockoutPromptRule, contains('Holy Week'));
      expect(copticWeddingLockoutPromptRule, contains('Nativity Fast'));
      expect(copticWeddingLockoutPromptRule, contains('Kiahk'));
      expect(copticWeddingLockoutPromptRule, contains('Jonah\'s Fast'));
      expect(copticWeddingLockoutPromptRule, contains('Apostles\' Fast'));
      expect(copticWeddingLockoutPromptRule, contains('St. Mary\'s Fast'));
      expect(copticWeddingLockoutPromptRule, contains('Wednesdays and Fridays'));
      expect(copticWeddingLockoutPromptRule, contains('Condolence (عزاء)'));
      expect(copticWeddingLockoutPromptRule, contains('remain open in every season'));
    });

    test('calendarWeddingLockoutNote mentions fasting lockout and condolence availability on fast and plain days', () {
      final fastNote = calendarWeddingLockoutNote(const CopticFast('الصوم الكبير', 'Great Lent'));
      final plainNote = calendarWeddingLockoutNote(null);
      for (final note in [fastNote, plainNote]) {
        expect(note, contains('Wednesdays and Fridays'));
        expect(note, contains('عزاء'));
        expect(note, contains('remain open in every season'));
      }
    });
  });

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

      expect(ar, contains('أسبوع الآلام المقدس'));
      expect(ar, contains('2027-05-02'));
      expect(ar, contains('العزاء'));
      expect(en, contains('Holy Week'));
      expect(en, contains('2027-05-02'));
      expect(en, contains('Condolence (عزاء)'));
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
      expect(fromSeasonEn, contains("St. Mary's Fast"));
      expect(fromSeasonEn, contains('2026-08-22'));
      expect(fromSeasonEn, contains('Condolence (عزاء)'));

      final fromFastAr = contactWeddingPauseNotice(
        arabic: true,
        activeFast: const CopticFast('صوم الميلاد المجيد', 'Nativity Fast'),
      );
      expect(fromFastAr, contains('صوم الميلاد المجيد'));
      expect(fromFastAr, contains('العزاء'));

      final genericAr = contactWeddingPauseNotice(arabic: true);
      final genericEn = contactWeddingPauseNotice(arabic: false);
      expect(genericAr, contains('الأفراح'));
      expect(genericAr, contains('العزاء'));
      expect(genericEn, contains('Wedding (فرح)'));
      expect(genericEn, contains('Condolence (عزاء)'));
    });
  });

  group('defaultAssistantSuggestions', () {
    bool allEnabled(String _) => true;

    test('adapts to holy_week by showing Pascha prompts and omitting weekly masses and Sunday school', () {
      final ar = defaultAssistantSuggestions(
        arabic: true,
        enabled: allEnabled,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
      );
      final en = defaultAssistantSuggestions(
        arabic: false,
        enabled: allEnabled,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
      );

      expect(ar.any((s) => s.contains('البصخة')), isTrue);
      expect(ar.any((s) => s.contains('خميس العهد')), isTrue);
      expect(ar.any((s) => s.contains('مدارس الأحد')), isFalse);
      expect(ar.any((s) => s.contains('قداسات بكرة')), isFalse);

      expect(en.any((s) => s.contains('Pascha')), isTrue);
      expect(en.any((s) => s.contains('Covenant Thursday')), isTrue);
      expect(en.any((s) => s.contains('Sunday school')), isFalse);
      expect(en.any((s) => s.contains("tomorrow's liturgy")), isFalse);
    });

    test('adapts to kiahk, great_lent, revival_mary/marian, and resurrection/pascha', () {
      final kiahkEn = defaultAssistantSuggestions(
        arabic: false,
        enabled: allEnabled,
        activeSeasonKeys: const [SeasonKeys.kiahk],
      );
      expect(kiahkEn.any((s) => s.contains('Kiahk')), isTrue);

      final lentAr = defaultAssistantSuggestions(
        arabic: true,
        enabled: allEnabled,
        activeSeasonKeys: const [SeasonKeys.greatLent],
      );
      expect(lentAr.any((s) => s.contains('الصوم الكبير')), isTrue);

      for (final key in const ['revival_mary', SeasonKeys.marian]) {
        final maryEn = defaultAssistantSuggestions(
          arabic: false,
          enabled: allEnabled,
          activeSeasonKeys: [key],
        );
        expect(maryEn.any((s) => s.contains("St. Mary's Fast")), isTrue, reason: key);
      }

      for (final key in const ['resurrection', SeasonKeys.pascha]) {
        final resEn = defaultAssistantSuggestions(
          arabic: false,
          enabled: allEnabled,
          activeSeasonKeys: [key],
        );
        expect(resEn.any((s) => s.contains('Resurrection')), isTrue, reason: key);
      }
    });

    test('returns default suggestions when no special season is active and respects section gating', () {
      final defaultsEn = defaultAssistantSuggestions(arabic: false, enabled: allEnabled);
      expect(defaultsEn, contains("What are tomorrow's liturgy times?"));
      expect(defaultsEn, contains('Sunday school schedule'));

      final gated = defaultAssistantSuggestions(
        arabic: false,
        enabled: (section) => section != Sections.schedule && section != Sections.dailyVerse,
        activeSeasonKeys: const [SeasonKeys.holyWeek],
      );
      expect(gated, ['Church address & directions']);
    });
  });

  group('assistant_context.dart Rule #2 grounding', () {
    test('churchCalendarLine always includes wedding lockout and condolence availability', () {
      final plainLine = churchCalendarLine(FeatureSettings.defaults, DateTime.utc(2026, 10, 8, 10));
      final fastLine = churchCalendarLine(FeatureSettings.defaults, DateTime.utc(2027, 3, 15, 10));
      for (final line in [plainLine, fastLine]) {
        expect(line, contains('Wednesdays and Fridays'));
        expect(line, contains('عزاء'));
        expect(line, contains('remain open in every season'));
      }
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
