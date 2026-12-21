import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2027, 4, 1, 10);
final _start = DateTime.utc(2027, 4, 12, 4);
final _end = DateTime.utc(2027, 4, 17, 22);

Season _season({
  String id = 'pas27',
  String key = SeasonKeys.pascha,
  bool active = false,
  bool replacesRegular = true,
  DateTime? startsAt,
  DateTime? endsAt,
}) =>
    Season(
      id: id,
      key: key,
      nameAr: 'عيد القيامة',
      nameEn: 'Resurrection',
      startsAt: startsAt ?? _start,
      endsAt: endsAt ?? _end,
      active: active,
      replacesRegular: replacesRegular,
    );

SeasonPreset _otherActivePreset() => SeasonPreset(
      seasonId: 'lent27',
      seasonKey: SeasonKeys.greatLent,
      startsAt: _now.subtract(const Duration(days: 5)),
      endsAt: _end,
      options: const [PresetOption.weddingOff, PresetOption.theme],
      isStaged: true,
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Wave 4B: draft season preset write gating', () {
    test('saving inactive draft writes only seasons/{id} and leaves another active preset untouched', () {
      final draft = _season(active: false, replacesRegular: true);
      final req = const PresetRequest(
        options: {PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.theme},
      );
      final payload = {'key': SeasonKeys.pascha, 'nameAr': 'مسودة القيامة', 'active': false, 'replacesRegular': true};
      final plan = planWorkspaceSave(
        draft,
        req,
        WorkspaceSaveContext(
          seasonPayload: payload,
          now: _now,
          existingPreset: _otherActivePreset(),
          seasonTheme: ThemePresets.resurrection,
        ),
      );
      expect(plan.blockedByOtherPreset, isFalse);
      expect(plan.docs, {'seasons/pas27': payload});
    });

    test('deactivating a season that owns a legacy preset restores its live switches and clears seasonPreset', () {
      final legacyOwn = SeasonPreset(
        seasonId: 'pas27',
        seasonKey: SeasonKeys.pascha,
        startsAt: _start,
        endsAt: _end,
        options: const [PresetOption.hideMeetings, PresetOption.heroMotionOff],
        previous: const {PresetPrev.meetings: true, PresetPrev.heroMotion: true},
      );
      final plan = planWorkspaceSave(
        _season(active: false),
        const PresetRequest(options: {PresetOption.hideMeetings, PresetOption.heroMotionOff}),
        WorkspaceSaveContext(
          seasonPayload: const {'active': false},
          now: _now,
          existingPreset: legacyOwn,
          sections: const {Sections.meetings: false},
        ),
      );
      expect((plan.blockedByOtherPreset, plan.docs['settings/features']?['seasonPreset'], plan.docs['settings/features']?['heroMotion']), (false, null, true));
      expect((plan.docs['settings/features']?['sections'] as Map?)?['meetings'], isTrue);
    });

    test('activating a draft stages seasonPreset and respects 0-prayer and >3-day replace guardrails', () {
      final activeDraft = _season(active: true, replacesRegular: true);
      final zeroGuard = evaluateSeasonReplaceGuardrails(
        season: activeDraft,
        replacesRegular: true,
        linkedPrayerCount: 0,
        now: _now,
      );
      final longGuard = evaluateSeasonReplaceGuardrails(
        season: activeDraft,
        replacesRegular: true,
        linkedPrayerCount: 2,
        now: _now,
      );
      expect((zeroGuard.zeroPrayersBlocked, longGuard.zeroPrayersBlocked, longGuard.hasConfirmableWarning), (true, false, true));

      final plan = planWorkspaceSave(
        activeDraft,
        const PresetRequest(options: {PresetOption.replaceRegular, PresetOption.theme}),
        WorkspaceSaveContext(
          seasonPayload: const {'active': true},
          now: _now,
          seasonTheme: ThemePresets.resurrection,
        ),
      );
      final staged = SeasonPreset.fromMap(plan.docs['settings/features']?['seasonPreset'])!;
      expect((staged.seasonId, staged.isStaged), ('pas27', true));
      expect(staged.options, [PresetOption.replaceRegular, PresetOption.theme]);
    });
  });
}
