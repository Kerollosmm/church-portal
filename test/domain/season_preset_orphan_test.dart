import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = DateTime.utc(2027, 3, 1, 4);
final _end = DateTime.utc(2027, 4, 20, 22);
final _during = DateTime.utc(2027, 3, 15, 12);
final _after = DateTime.utc(2027, 4, 25, 12);

Season _replacementSeason() => Season(
      id: 'hw27',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: DateTime.utc(2027, 4, 25, 4),
      endsAt: DateTime.utc(2027, 5, 1, 22),
      active: true,
      replacesRegular: false,
    );

PresetRequest _replacementRequest() => const PresetRequest(
      options: {PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.heroMotionOff, PresetOption.theme},
    );

SeasonPreset _stagedOrphan({DateTime? endsAt}) => SeasonPreset(
      seasonId: 'lent27',
      seasonKey: 'great_lent',
      appliedAt: DateTime.utc(2027, 2, 20),
      startsAt: _start,
      endsAt: endsAt ?? _end,
      options: const [PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.theme],
      previous: const {PresetPrev.seasonActive: false, PresetPrev.replacesRegular: false},
      isStaged: true,
    );

SeasonPreset _legacyOrphan() => SeasonPreset(
      seasonId: 'lent27',
      seasonKey: 'great_lent',
      appliedAt: DateTime.utc(2027, 2, 20),
      startsAt: _start,
      endsAt: _end,
      options: const [
        PresetOption.hideMeetings,
        PresetOption.weddingOff,
        PresetOption.heroMotionOff,
        PresetOption.live,
        PresetOption.theme,
      ],
      previous: const {
        PresetPrev.seasonActive: false,
        PresetPrev.meetings: true,
        PresetPrev.weddingBookingOff: false,
        PresetPrev.heroMotion: true,
        PresetPrev.liveUrl: '',
        PresetPrev.liveEndsAt: null,
        PresetPrev.theme: 'goldenHour',
      },
      isStaged: false,
    );

void main() {
  group('planApplyOverExpired orphan replacement', () {
    test('replaces unexpired staged orphaned preset without recreating deleted season doc', () {
      final replacement = _replacementSeason();
      final applied = planApply(
        r: _replacementRequest(),
        season: replacement,
        sections: {Sections.meetings: true},
        sectionKeys: Sections.all,
        heroMotion: true,
        weddingBookingOff: false,
        liveUrl: '',
        liveEndsAt: null,
        now: _during,
        seasonTheme: ThemePresets.holyWeek,
      );
      final merged = planApplyOverExpired(
        applied,
        _stagedOrphan(),
        now: _during,
        sections: {Sections.meetings: true},
        existingOrphaned: true,
      );
      final nextPreset = SeasonPreset.fromMap(merged.features['seasonPreset']);
      expect(
        (nextPreset?.seasonId, merged.restoredSeasons.isEmpty),
        ('hw27', true),
      );
    });

    test('restores legacy live switches underneath new preset and omits deleted season doc', () {
      final replacement = _replacementSeason();
      final applied = planApply(
        r: _replacementRequest(),
        season: replacement,
        sections: {Sections.meetings: false},
        sectionKeys: Sections.all,
        heroMotion: false,
        weddingBookingOff: true,
        liveUrl: 'https://youtu.be/old',
        liveEndsAt: _end,
        now: _during,
        seasonTheme: ThemePresets.holyWeek,
      );
      final merged = planApplyOverExpired(
        applied,
        _legacyOrphan(),
        now: _during,
        sections: {Sections.meetings: false},
        existingOrphaned: true,
      );
      final nextPreset = SeasonPreset.fromMap(merged.features['seasonPreset']);
      expect(
        (
          nextPreset?.seasonId,
          merged.features['heroMotion'],
          merged.features['weddingBookingOff'],
          merged.features['theme'],
          (merged.features['sections'] as Map)['meetings'],
          merged.restoredSeasons.isEmpty,
        ),
        ('hw27', true, false, 'goldenHour', true, true),
      );
    });

    test('never recreates deleted season doc even when orphaned preset is also expired', () {
      final replacement = _replacementSeason();
      final applied = planApply(
        r: _replacementRequest(),
        season: replacement,
        sections: {Sections.meetings: true},
        sectionKeys: Sections.all,
        heroMotion: true,
        weddingBookingOff: false,
        liveUrl: '',
        liveEndsAt: null,
        now: _after,
        seasonTheme: ThemePresets.holyWeek,
      );
      final merged = planApplyOverExpired(
        applied,
        _stagedOrphan(),
        now: _after,
        sections: {Sections.meetings: true},
        existingOrphaned: true,
      );
      expect(merged.restoredSeasons, isEmpty);
    });
  });

  group('planWorkspaceSave orphan handling', () {
    test('unblocks replacement season when existing preset is orphaned (staged)', () {
      final plan = planWorkspaceSave(
        _replacementSeason(),
        _replacementRequest(),
        WorkspaceSaveContext(
          seasonPayload: const {'nameAr': 'أسبوع الآلام', 'active': true},
          now: _during,
          existingPreset: _stagedOrphan(),
          existingPresetOrphaned: true,
          seasonTheme: ThemePresets.holyWeek,
          sections: {for (final k in Sections.all) k: true},
        ),
      );
      final writtenPreset = SeasonPreset.fromMap(plan.docs['settings/features']?['seasonPreset']);
      expect(
        (
          plan.blockedByOtherPreset,
          writtenPreset?.seasonId,
          plan.docs.containsKey('seasons/lent27'),
        ),
        (false, 'hw27', false),
      );
    });

    test('unblocks replacement season and restores legacy switches when orphaned preset is legacy', () {
      final plan = planWorkspaceSave(
        _replacementSeason(),
        _replacementRequest(),
        WorkspaceSaveContext(
          seasonPayload: const {'nameAr': 'أسبوع الآلام', 'active': true},
          now: _during,
          existingPreset: _legacyOrphan(),
          existingPresetOrphaned: true,
          seasonTheme: ThemePresets.holyWeek,
          sections: {for (final k in Sections.all) k: k != Sections.meetings},
        ),
      );
      final features = plan.docs['settings/features']!;
      expect(
        (
          plan.blockedByOtherPreset,
          SeasonPreset.fromMap(features['seasonPreset'])?.seasonId,
          features['heroMotion'],
          features['weddingBookingOff'],
          features['liveUrl'],
          features['theme'],
          plan.docs.containsKey('seasons/lent27'),
        ),
        (false, 'hw27', true, false, '', 'goldenHour', false),
      );
    });

    test('continues blocking unexpired non-orphaned preset owned by another live season', () {
      final plan = planWorkspaceSave(
        _replacementSeason(),
        _replacementRequest(),
        WorkspaceSaveContext(
          seasonPayload: const {'nameAr': 'أسبوع الآلام', 'active': true},
          now: _during,
          existingPreset: _stagedOrphan(),
          existingPresetOrphaned: false,
          seasonTheme: ThemePresets.holyWeek,
          sections: {for (final k in Sections.all) k: true},
        ),
      );
      expect(
        (plan.blockedByOtherPreset, plan.docs.containsKey('settings/features')),
        (true, false),
      );
    });
  });
}
