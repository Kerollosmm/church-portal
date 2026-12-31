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

SeasonPreset _stagedOrphan() => SeasonPreset(
      seasonId: 'lent27',
      seasonKey: 'great_lent',
      appliedAt: DateTime.utc(2027, 2, 20),
      startsAt: _start,
      endsAt: _end,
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

PresetWrites _applyOverOrphan({
  required SeasonPreset existing,
  required DateTime now,
  bool legacyLive = false,
}) {
  final sections = {Sections.meetings: !legacyLive};
  final applied = planApply(
    r: _replacementRequest(),
    season: _replacementSeason(),
    sections: sections,
    sectionKeys: Sections.all,
    heroMotion: !legacyLive,
    weddingBookingOff: legacyLive,
    liveUrl: legacyLive ? 'https://youtu.be/old' : '',
    liveEndsAt: legacyLive ? _end : null,
    now: now,
    seasonTheme: ThemePresets.holyWeek,
  );
  return planApplyOverExpired(
    applied,
    existing,
    now: now,
    sections: sections,
    existingOrphaned: true,
  );
}

WorkspaceSavePlan _planOrphanWorkspaceSave({
  required SeasonPreset existing,
  required bool orphaned,
  bool meetingsVisible = true,
}) =>
    planWorkspaceSave(
      _replacementSeason(),
      _replacementRequest(),
      WorkspaceSaveContext(
        seasonPayload: const {'nameAr': 'أسبوع الآلام', 'active': true},
        now: _during,
        existingPreset: existing,
        existingPresetOrphaned: orphaned,
        seasonTheme: ThemePresets.holyWeek,
        sections: {for (final k in Sections.all) k: k != Sections.meetings || meetingsVisible},
      ),
    );

void _testPlanApplyOverExpired() {
  group('planApplyOverExpired orphan replacement', () {
    test('replaces unexpired staged orphaned preset without recreating deleted season doc', () {
      final merged = _applyOverOrphan(existing: _stagedOrphan(), now: _during);
      final nextPreset = SeasonPreset.fromMap(merged.features['seasonPreset']);
      expect((nextPreset?.seasonId, merged.restoredSeasons.isEmpty), ('hw27', true));
    });

    test('restores legacy live switches underneath new preset and omits deleted season doc', () {
      final merged = _applyOverOrphan(existing: _legacyOrphan(), now: _during, legacyLive: true);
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
      final merged = _applyOverOrphan(existing: _stagedOrphan(), now: _after);
      expect(merged.restoredSeasons, isEmpty);
    });
  });
}

void _testPlanWorkspaceSave() {
  group('planWorkspaceSave orphan handling', () {
    test('unblocks replacement season when existing preset is orphaned (staged)', () {
      final plan = _planOrphanWorkspaceSave(existing: _stagedOrphan(), orphaned: true);
      final writtenPreset = SeasonPreset.fromMap(plan.docs['settings/features']?['seasonPreset']);
      expect(
        (plan.blockedByOtherPreset, writtenPreset?.seasonId, plan.docs.containsKey('seasons/lent27')),
        (false, 'hw27', false),
      );
    });

    test('unblocks replacement season and restores legacy switches when orphaned preset is legacy', () {
      final plan = _planOrphanWorkspaceSave(existing: _legacyOrphan(), orphaned: true, meetingsVisible: false);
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
      final plan = _planOrphanWorkspaceSave(existing: _stagedOrphan(), orphaned: false);
      expect((plan.blockedByOtherPreset, plan.docs.containsKey('settings/features')), (true, false));
    });
  });
}

void main() {
  _testPlanApplyOverExpired();
  _testPlanWorkspaceSave();
}
