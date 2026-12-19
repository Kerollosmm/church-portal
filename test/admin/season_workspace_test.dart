import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _during = DateTime.utc(2027, 4, 27, 12);
final _after = DateTime.utc(2027, 5, 2, 12);

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('SeasonWorkspaceBehavior & smart per-season defaults', () {
    test('workspaceDefaultsFor populates smart defaults per season key', () {
      expect(
        PresetRequest.workspaceDefaultsFor('holy_week', hasTheme: true),
        {
          PresetOption.replaceRegular,
          PresetOption.hideMeetings,
          PresetOption.heroMotionOff,
          PresetOption.weddingOff,
          PresetOption.theme,
        },
      );
      expect(
        PresetRequest.workspaceDefaultsFor('great_lent', hasTheme: true),
        {PresetOption.weddingOff, PresetOption.theme},
      );
      expect(PresetRequest.workspaceDefaultsFor('kiahk', hasTheme: true), {PresetOption.theme});
      expect(PresetRequest.workspaceDefaultsFor('revival_moses', hasTheme: false), isEmpty);
      expect(PresetRequest.workspaceDefaultsFor('revival_moses', hasTheme: true), {PresetOption.theme});
      expect(
        PresetRequest.workspaceDefaultsFor('pascha', hasTheme: true),
        {PresetOption.replaceRegular, PresetOption.theme},
      );
      expect(
        PresetRequest.workspaceDefaultsFor('nativity', hasTheme: true),
        {PresetOption.replaceRegular, PresetOption.theme},
      );
    });

    test('manual toggle overrides are preserved when changing season key', () {
      var b = SeasonWorkspaceBehavior.initial(
        seasonKey: 'holy_week',
        isNew: true,
        storedReplacesRegular: null,
        existingPreset: null,
        docId: null,
        hasTheme: true,
      );
      expect(b.replacesRegular, isTrue);
      expect(b.hideMeetings, isTrue);
      expect(b.weddingOff, isTrue);
      expect(b.heroMotionOff, isTrue);
      expect(b.applyTheme, isTrue);

      // Manually customize hideMeetings = false and replacesRegular = false.
      b = b.withToggle(PresetOption.hideMeetings, false);
      b = b.withToggle(PresetOption.replaceRegular, false);

      // Switch to great_lent -> non-customized toggles update (heroMotionOff -> false, weddingOff -> true),
      // while manually customized hideMeetings (false) and replacesRegular (false) stay untouched.
      b = b.withSeasonKey('great_lent', hasTheme: true);
      expect(b.replacesRegular, isFalse);
      expect(b.hideMeetings, isFalse);
      expect(b.weddingOff, isTrue);
      expect(b.heroMotionOff, isFalse);
      expect(b.applyTheme, isTrue);

      // Switch back to holy_week -> heroMotionOff returns to true, customized toggles stay false.
      b = b.withSeasonKey('holy_week', hasTheme: true);
      expect(b.replacesRegular, isFalse);
      expect(b.hideMeetings, isFalse);
      expect(b.heroMotionOff, isTrue);
    });

    test('planWorkspaceSave stages [startsAt, endsAt) preset that auto-applies and auto-reverts', () {
      final season = Season(
        id: 'hw27',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: _start,
        endsAt: _end,
        replacesRegular: true,
        program: const ProgramInfo(attachmentUrl: 'https://drive.google.com/file/d/abc/view'),
      );
      final behavior = SeasonWorkspaceBehavior.initial(
        seasonKey: 'holy_week',
        isNew: true,
        storedReplacesRegular: null,
        existingPreset: null,
        docId: null,
        hasTheme: true,
      ).withLiveUrl('https://youtube.com/live/hw27');

      final writes = planWorkspaceSave(
        seasonId: 'hw27',
        seasonWrite: {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': _start, 'endsAt': _end, 'active': true},
        seasonAfterSave: season,
        behavior: behavior,
        storedFeatures: const {},
        now: _start.subtract(const Duration(days: 2)),
        seasonTheme: ThemePresets.holyWeek,
      );

      expect(writes.keys, containsAll(['seasons/hw27', 'settings/features']));
      expect(writes['seasons/hw27']!['replacesRegular'], isTrue);
      final f = FeatureSettings.fromMap(writes['settings/features']);
      expect(f.seasonPreset, isNotNull);
      expect(f.seasonPreset!.isStaged, isTrue);
      expect(f.seasonPreset!.stagedLiveUrl, 'https://youtube.com/live/hw27');

      // Before startsAt: baseline untouched.
      final before = f.effectiveAt(_start.subtract(const Duration(hours: 1)));
      expect(before.enabled(Sections.meetings), isTrue);
      expect(before.weddingBookingOff, isFalse);
      expect(before.heroMotion, isTrue);
      expect(before.theme, ThemePresets.goldenHour);

      // During [startsAt, endsAt): all enabled toggles apply.
      final active = f.effectiveAt(_during);
      expect(active.enabled(Sections.meetings), isFalse);
      expect(active.weddingBookingOff, isTrue);
      expect(active.heroMotion, isFalse);
      expect(active.theme, ThemePresets.holyWeek);
      expect(active.today.liveUrl, 'https://youtube.com/live/hw27');

      // After endsAt: auto-reverts cleanly.
      final reverted = f.effectiveAt(_after);
      expect(reverted.enabled(Sections.meetings), isTrue);
      expect(reverted.weddingBookingOff, isFalse);
      expect(reverted.heroMotion, isTrue);
      expect(reverted.theme, ThemePresets.goldenHour);
      expect(reverted.today.liveUrl, isEmpty);
    });
  });

  group('Unified Season Workspace widget tests', () {
    testWidgets('RTL layout renders cleanly at 390px mobile and 1366px desktop with zero overflow', (tester) async {
      final def = collectionById('seasons')!;
      final repo = TestAdminBackend(initialCollections: {
        'seasons': [
          AdminDoc('hw27', {
            'key': 'holy_week',
            'nameAr': 'أسبوع الآلام ٢٠٢٧',
            'startsAt': _start,
            'endsAt': _end,
            'active': true,
            'replacesRegular': true,
          }),
        ],
        'liturgies': const [],
      }, initialDocs: {
        'settings/features': {
          'seasonPreset': SeasonPreset(
            seasonId: 'hw27',
            seasonKey: 'holy_week',
            appliedAt: _start.subtract(const Duration(days: 1)),
            startsAt: _start,
            endsAt: _end,
            options: const [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.theme],
            isStaged: true,
          ).toMap(),
        },
      });

      for (final size in [const Size(390, 844), const Size(1366, 900)]) {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;

        await tester.pumpWidget(adminTestApp(
          Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _during)),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'list overflow at $size');
        expect(find.byKey(const ValueKey('seasons-tab-list')), findsNothing);
        expect(find.byKey(const ValueKey('seasons-tab-preset')), findsNothing);
        expect(find.byKey(const ValueKey('season-preset-badge-hw27')), findsOneWidget);

        await tester.tap(find.text('أسبوع الآلام ٢٠٢٧'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('season-behavior-panel')), findsOneWidget);
        expect(find.byKey(const Key('season-theme-swatch')), findsOneWidget);
        expect(find.byKey(const ValueKey('season-swatch-background')), findsOneWidget);
        expect(find.byKey(const ValueKey('season-swatch-surface')), findsOneWidget);
        expect(find.byKey(const ValueKey('season-swatch-primary')), findsOneWidget);
        expect(find.byKey(const ValueKey('season-swatch-accent')), findsOneWidget);
        expect(find.byKey(const Key('season-workspace-schedule')), findsOneWidget);
        expect(find.byKey(const Key('season-workspace-preview')), findsOneWidget);
        expect(Directionality.of(tester.element(find.byKey(const Key('season-behavior-panel')))), TextDirection.rtl);
        expect(tester.takeException(), isNull, reason: 'workspace overflow at $size');
      }
      addTearDown(tester.view.reset);
      expect(def.name, 'seasons');
    });

    testWidgets('selecting season keys populates smart defaults, preserves manual overrides, and saves atomically',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {'seasons': const [], 'liturgies': const []});
      final def = collectionById('seasons')!;

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'إضافة موسم',
          fields: def.fields,
          def: def,
          repo: repo,
          now: () => _start.subtract(const Duration(days: 2)),
          popOnSave: false,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Pick holy_week -> all 5 behavior toggles default ON + theme swatch shown.
      await tester.tap(find.byKey(const ValueKey('field-key')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('أسبوع الآلام (البصخة المقدسة)').last);
      await tester.pumpAndSettle();

      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-replacesRegular'))).value, isTrue);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-hideMeetings'))).value, isTrue);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-weddingOff'))).value, isTrue);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-heroMotionOff'))).value, isTrue);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-theme'))).value, isTrue);
      expect(find.byKey(const Key('season-theme-swatch')), findsOneWidget);

      // Manually turn OFF hideMeetings, then switch key to kiahk -> hideMeetings stays false (customized),
      // while non-customized toggles become non-destructive (replacesRegular/weddingOff/heroMotionOff = false, theme = true).
      await tester.tap(find.byKey(const Key('season-behavior-hideMeetings')));
      await tester.pumpAndSettle();
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-hideMeetings'))).value, isFalse);

      await tester.tap(find.byKey(const ValueKey('field-key')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('شهر كيهك (التسبحة الكيهكية)').last);
      await tester.pumpAndSettle();

      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-replacesRegular'))).value, isFalse);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-hideMeetings'))).value, isFalse);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-weddingOff'))).value, isFalse);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-heroMotionOff'))).value, isFalse);
      expect(tester.widget<AdminStateSwitch>(find.byKey(const Key('season-behavior-theme'))).value, isTrue);

      // Fill required name, PDF URL, and live URL, then Save -> atomic write to seasons/* and settings/features.
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'شهر كيهك ٢٠٢٧');
      await tester.enterText(
        find.byKey(const Key('season-behavior-pdfUrl')),
        'https://drive.google.com/file/d/kiahk/view',
      );
      await tester.enterText(
        find.byKey(const Key('season-behavior-liveUrl')),
        'https://youtube.com/live/kiahk',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(repo.savedPaths.any((p) => p.startsWith('seasons/')), isTrue);
      expect(repo.savedPaths, contains('settings/features'));
      final feat = FeatureSettings.fromMap(repo.docs['settings/features']);
      expect(feat.seasonPreset, isNotNull);
      expect(feat.seasonPreset!.seasonKey, 'kiahk');
      expect(feat.seasonPreset!.has(PresetOption.theme), isTrue);
      expect(feat.seasonPreset!.has(PresetOption.live), isTrue);
      expect(feat.seasonPreset!.has(PresetOption.pdf), isTrue);
      expect(feat.seasonPreset!.has(PresetOption.replaceRegular), isFalse);
      expect(feat.seasonPreset!.stagedLiveUrl, 'https://youtube.com/live/kiahk');
    });
  });
}
