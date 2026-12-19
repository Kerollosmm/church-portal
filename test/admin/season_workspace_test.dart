import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _before = DateTime.utc(2027, 4, 20, 10);
final _during = DateTime.utc(2027, 4, 27, 14);
final _after = DateTime.utc(2027, 5, 2, 10);

class _AtomicBackend extends TestAdminBackend {
  final List<Map<String, Map<String, dynamic>>> atomicBatches = [];

  _AtomicBackend({super.initialCollections, super.initialDocs});

  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async {
    atomicBatches.add({for (final e in writes.entries) e.key: Map<String, dynamic>.from(e.value)});
    await super.saveDocs(writes);
  }
}

bool _switchVal(WidgetTester tester, Key key) =>
    tester.widget<AdminStateSwitch>(find.byKey(key)).value;

Future<void> _selectSeasonKey(WidgetTester tester, String labelFragment) async {
  await tester.ensureVisible(find.byKey(const ValueKey('field-key')));
  await tester.tap(find.byKey(const ValueKey('field-key')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining(labelFragment).last);
  await tester.pumpAndSettle();
}

Future<void> _openNewSeasonWorkspace(
  WidgetTester tester,
  AdminBackend repo, {
  Size size = const Size(1366, 2400),
  Locale locale = const Locale('ar'),
  DateTime? now,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(adminTestApp(
    Scaffold(body: SeasonsHubScreen(repo: repo, now: () => now ?? _before)),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('admin-add-seasons')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('planWorkspaceSave domain logic', () {
    final season = Season(
      id: 'hw27',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: _start,
      endsAt: _end,
      active: true,
      replacesRegular: false,
    );

    test('stages options, applies in [startsAt, endsAt), and auto-reverts after endsAt', () {
      final req = PresetRequest(
        options: PresetRequest.workspaceDefaultsFor('holy_week', seasonTheme: ThemePresets.holyWeek)
          ..addAll({PresetOption.live, PresetOption.pdf}),
        liveUrl: 'https://youtu.be/pascha-live',
        attachmentUrl: 'https://drive.google.com/file/d/hw/view',
      );
      final plan = planWorkspaceSave(
        season,
        req,
        WorkspaceSaveContext(
          seasonPayload: {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'active': true},
          now: _before,
          seasonTheme: ThemePresets.holyWeek,
          liveEnd: _end,
        ),
      );

      expect(plan.blockedByOtherPreset, isFalse);
      expect(plan.docs.keys, containsAll(['settings/features', 'seasons/hw27']));
      expect(plan.docs['seasons/hw27']!['replacesRegular'], isTrue);

      final features = FeatureSettings.fromMap(plan.docs['settings/features']);
      // Before start: untouched baseline.
      final beforeEff = features.effectiveAt(_before);
      expect(beforeEff.enabled(Sections.meetings), isTrue);
      expect(beforeEff.heroMotion, isTrue);
      expect(beforeEff.weddingBookingOff, isFalse);
      expect(beforeEff.today.liveUrl, isEmpty);

      // During [startsAt, endsAt): all staged rules active.
      final duringEff = features.effectiveAt(_during);
      expect(duringEff.enabled(Sections.meetings), isFalse);
      expect(duringEff.heroMotion, isFalse);
      expect(duringEff.weddingBookingOff, isTrue);
      expect(duringEff.theme, ThemePresets.holyWeek);
      expect(duringEff.today.liveUrl, 'https://youtu.be/pascha-live');

      // After endsAt: clean auto-revert.
      final afterEff = features.effectiveAt(_after);
      expect(afterEff.enabled(Sections.meetings), isTrue);
      expect(afterEff.heroMotion, isTrue);
      expect(afterEff.weddingBookingOff, isFalse);
      expect(afterEff.today.liveUrl, isEmpty);
    });

    test('protects another season active preset while replacing an expired one', () {
      final activeOther = SeasonPreset(
        seasonId: 'other',
        seasonKey: 'great_lent',
        startsAt: _before.subtract(const Duration(days: 5)),
        endsAt: _end,
        options: const [PresetOption.weddingOff],
        isStaged: true,
      );
      final draft = const PresetRequest(options: {PresetOption.hideMeetings});
      final blocked = planWorkspaceSave(
        season,
        draft,
        WorkspaceSaveContext(
          seasonPayload: {'nameAr': 'أسبوع الآلام'},
          now: _before,
          existingPreset: activeOther,
        ),
      );
      expect(blocked.blockedByOtherPreset, isTrue);
      expect(blocked.docs.containsKey('settings/features'), isFalse);

      final expiredOther = SeasonPreset(
        seasonId: 'old',
        seasonKey: 'nativity',
        startsAt: DateTime.utc(2026, 12, 1),
        endsAt: DateTime.utc(2027, 1, 8),
        options: const [PresetOption.replaceRegular],
        previous: const {PresetPrev.seasonActive: false, PresetPrev.replacesRegular: false},
        isStaged: true,
      );
      final replaced = planWorkspaceSave(
        season,
        draft,
        WorkspaceSaveContext(
          seasonPayload: {'nameAr': 'أسبوع الآلام'},
          now: _before,
          existingPreset: expiredOther,
        ),
      );
      expect(replaced.blockedByOtherPreset, isFalse);
      expect(replaced.docs.keys, containsAll(['settings/features', 'seasons/hw27', 'seasons/old']));
    });
  });

  group('Unified Season Workspace widget flows', () {
    testWidgets('SeasonsHubScreen shows preset status badge and no two-tab split', (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _AtomicBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': _end,
              'active': true,
            }),
          ],
        },
        initialDocs: {
          'settings/features': {
            'seasonPreset': SeasonPreset(
              seasonId: 'hw',
              seasonKey: 'holy_week',
              startsAt: _start,
              endsAt: _end,
              options: const [PresetOption.hideMeetings],
              isStaged: true,
            ).toMap(),
          },
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: SeasonsHubScreen(repo: repo, now: () => _before)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('seasons-tab-list')), findsNothing);
      expect(find.byKey(const ValueKey('seasons-tab-preset')), findsNothing);
      expect(find.text('تجهيز مجدول'), findsOneWidget);
    });

    testWidgets('selecting season keys populates defaults, theme swatches, and preserves manual overrides', (tester) async {
      final repo = _AtomicBackend();
      await _openNewSeasonWorkspace(tester, repo, locale: const Locale('en'));

      // New season starts unselected (no implicit holy_week default).
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-weddingOff')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-heroMotionOff')), isFalse);

      // Selecting Holy Week populates all 4 behavior toggles + theme on, with 4 swatches.
      await _selectSeasonKey(tester, 'Holy Week');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-weddingOff')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-heroMotionOff')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-theme')), isTrue);
      expect(find.byKey(const ValueKey('ws-swatch-background')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-swatch-surface')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-swatch-primary')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-swatch-accent')), findsOneWidget);

      // Select Kiahk -> non-destructive schedule/meetings/hero + fasting weddingOff + fasting theme swatch.
      await _selectSeasonKey(tester, 'Kiahk');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-weddingOff')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-heroMotionOff')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-theme')), isTrue);
      expect(find.byKey(const ValueKey('ws-theme-swatch-fasting')), findsOneWidget);

      // Select Resurrection (pascha) -> replacesRegular on, resurrection theme swatch.
      await _selectSeasonKey(tester, 'Resurrection');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-weddingOff')), isFalse);
      expect(find.byKey(const ValueKey('ws-theme-swatch-resurrection')), findsOneWidget);

      // Manually customize hideMeetings to true, then switch to Revival -> manual override is preserved!
      await tester.ensureVisible(find.byKey(const ValueKey('ws-opt-hideMeetings')));
      await tester.tap(find.byKey(const ValueKey('ws-opt-hideMeetings')));
      await tester.pumpAndSettle();
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isTrue);

      await _selectSeasonKey(tester, 'Moses');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isTrue);
      expect(find.byKey(const Key('ws-no-theme-note')), findsOneWidget);
    });

    testWidgets('atomic save persists season doc and staged preset together, with inline schedule & preview', (tester) async {
      final repo = _AtomicBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00'}),
          ],
        },
      );
      await _openNewSeasonWorkspace(tester, repo, locale: const Locale('ar'));
      await _selectSeasonKey(tester, 'أسبوع الآلام');

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام ٢٠٢٧');
      await tester.enterText(find.byKey(const ValueKey('ws-pdf-url')), 'https://drive.google.com/file/d/hw/view');
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/hw-live');
      await tester.pumpAndSettle();

      // Inline visitor preview opens directly from the workspace.
      await tester.ensureVisible(find.byKey(const Key('ws-visitor-preview')));
      await tester.tap(find.byKey(const Key('ws-visitor-preview')));
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
      await tester.pumpAndSettle();

      // Inline schedule entry point opens seasonal prayers directly from the workspace.
      await tester.ensureVisible(find.byKey(const Key('ws-manage-schedule')));
      await tester.tap(find.byKey(const Key('ws-manage-schedule')));
      await tester.pumpAndSettle();
      expect(find.text('إدارة صلوات الموسم'), findsOneWidget);
      Navigator.of(tester.element(find.text('إدارة صلوات الموسم'))).pop();
      await tester.pumpAndSettle();

      // Save atomically.
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(repo.atomicBatches, hasLength(1));
      final batch = repo.atomicBatches.single;
      expect(batch.containsKey('settings/features'), isTrue);
      final seasonKeyPath = batch.keys.firstWhere((k) => k.startsWith('seasons/'));
      expect(batch[seasonKeyPath]!['nameAr'], 'أسبوع الآلام ٢٠٢٧');
      expect(batch[seasonKeyPath]!['replacesRegular'], isTrue);
      final staged = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
      expect(staged.isStaged, isTrue);
      expect(staged.stagedLiveUrl, 'https://youtu.be/hw-live');
      expect(staged.options, containsAll([PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.heroMotionOff, PresetOption.theme, PresetOption.live, PresetOption.pdf]));
    });

    for (final width in [390.0, 1366.0]) {
      testWidgets('RTL Arabic layout renders without overflow at ${width.toInt()}px', (tester) async {
        final repo = _AtomicBackend();
        await _openNewSeasonWorkspace(tester, repo, size: Size(width, 2200), locale: const Locale('ar'));
        expect(find.text('اختر نوع الموسم'), findsOneWidget);
        await _selectSeasonKey(tester, 'أسبوع الآلام');
        expect(Directionality.of(tester.element(find.byKey(const Key('season-behavior-panel')))), TextDirection.rtl);
        expect(find.byKey(const Key('season-behavior-panel')), findsOneWidget);
        expect(find.byKey(const ValueKey('ws-theme-swatch-holyWeek')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
