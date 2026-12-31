import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart' show formatAdminError;
import 'package:church_portal/ui/admin/collection_list.dart' show readFreshUpdatedAt;
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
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
  final List<List<String>> freshReadPaths = [];
  final List<({AdminRevision rev, DateTime? expectedDocUpdatedAt})> revisionSaves = [];
  DateTime? stampOnSaveDocs;
  List<DateTime> stampSequence = const [];
  int _stampIndex = 0;
  void Function(List<String> paths)? onBeforeSaveDocsFresh;
  void Function(Map<String, Map<String, dynamic>> writes)? onAfterSaveDocs;
  VoidCallback? onBeforeFailBatch;
  int? failBatchAtCall;
  int _batchAttempt = 0;

  _AtomicBackend({super.initialCollections, super.initialDocs});

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan,
  ) {
    freshReadPaths.add(List<String>.of(paths));
    onBeforeSaveDocsFresh?.call(paths);
    return super.saveDocsFresh(paths, plan);
  }

  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async {
    atomicBatches.add({for (final e in writes.entries) e.key: Map<String, dynamic>.from(e.value)});
    final stamp = _stampIndex < stampSequence.length ? stampSequence[_stampIndex++] : stampOnSaveDocs;
    final merged = {
      for (final e in writes.entries) e.key: _mergeFirestoreDoc(docs[e.key], e.value, stamp),
    };
    await super.saveDocs(merged);
    onAfterSaveDocs?.call(writes);
  }

  Map<String, dynamic> _mergeFirestoreDoc(
    Map<String, dynamic>? existing,
    Map<String, dynamic> patch,
    DateTime? stamp,
  ) {
    final out = <String, dynamic>{...?existing};
    for (final entry in patch.entries) {
      if (entry.value is RevisionDeleteField) {
        out.remove(entry.key);
      } else {
        out[entry.key] = entry.value;
      }
    }
    if (stamp != null) {
      out['updatedAt'] = stamp;
      out['updatedBy'] = actor;
    }
    return out;
  }

  DateTime? batchStamp;

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    if (failBatchAtCall != null && ++_batchAttempt == failBatchAtCall) {
      onBeforeFailBatch?.call();
      throw StateError('chunk write failed');
    }
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
    if (batchStamp != null) {
      for (final e in updates.entries) {
        final path = '${e.key.$1}/${e.key.$2}';
        docs[path] = _mergeFirestoreDoc(docs[path], e.value, batchStamp);
      }
      for (final d in deletes) {
        docs.remove('${d.$1}/${d.$2}');
      }
    }
  }

  @override
  Future<AdminRevision?> saveRevision(
    AdminRevision revision, {
    DateTime? expectedDocUpdatedAt,
  }) async {
    revisionSaves.add((rev: revision, expectedDocUpdatedAt: expectedDocUpdatedAt));
    return revision;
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

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _openExistingSeasonWorkspace(
  WidgetTester tester,
  AdminBackend repo,
  String titleText, {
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

  await tester.tap(find.text(titleText));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerPlanWorkspaceTests();
  _registerWorkspaceWidgetTests();
  _registerRekeyKeepRebindTests();
}

void _registerPlanWorkspaceTests() {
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
    final inactiveSeason = Season(
      id: 'hw27',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: _start,
      endsAt: _end,
      active: false,
      replacesRegular: true,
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

    test('inactive season writes only seasons/{id} and omits settings/features when unowned', () {
      final req = PresetRequest(
        options: PresetRequest.workspaceDefaultsFor('holy_week', seasonTheme: ThemePresets.holyWeek),
      );
      final plan = planWorkspaceSave(
        inactiveSeason,
        req,
        WorkspaceSaveContext(
          seasonPayload: {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'active': false},
          now: _before,
          seasonTheme: ThemePresets.holyWeek,
        ),
      );
      expect(plan.blockedByOtherPreset, isFalse);
      expect(plan.docs.keys, ['seasons/hw27']);
      expect(plan.docs.containsKey('settings/features'), isFalse);
    });

    test('inactive season is never blocked by another season active preset', () {
      final activeOther = SeasonPreset(
        seasonId: 'other',
        seasonKey: 'great_lent',
        startsAt: _before.subtract(const Duration(days: 5)),
        endsAt: _end,
        options: const [PresetOption.weddingOff],
        isStaged: true,
      );
      final plan = planWorkspaceSave(
        inactiveSeason,
        const PresetRequest(options: {PresetOption.hideMeetings, PresetOption.weddingOff}),
        WorkspaceSaveContext(
          seasonPayload: {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'active': false},
          now: _before,
          existingPreset: activeOther,
        ),
      );
      expect(plan.blockedByOtherPreset, isFalse);
      expect(plan.docs.keys, ['seasons/hw27']);
      expect(plan.docs.containsKey('settings/features'), isFalse);
    });

    test('deactivating a season that owns seasonPreset atomically clears settings/features.seasonPreset', () {
      final ownPreset = SeasonPreset(
        seasonId: 'hw27',
        seasonKey: 'holy_week',
        startsAt: _start,
        endsAt: _end,
        options: const [PresetOption.hideMeetings, PresetOption.weddingOff],
        isStaged: true,
      );
      final plan = planWorkspaceSave(
        inactiveSeason,
        const PresetRequest(options: {PresetOption.hideMeetings, PresetOption.weddingOff}),
        WorkspaceSaveContext(
          seasonPayload: {'active': false},
          now: _before,
          existingPreset: ownPreset,
        ),
      );
      expect(plan.blockedByOtherPreset, isFalse);
      expect(plan.docs.keys, containsAll(['settings/features', 'seasons/hw27']));
      expect(plan.docs['seasons/hw27'], {'active': false});
      expect(plan.docs['settings/features'], {'seasonPreset': null});
    });
  });
}

void _registerWorkspaceWidgetTests() {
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

      // Select Kiahk -> non-destructive schedule/meetings/hero + fasting weddingOff + kiahk theme swatch.
      await _selectSeasonKey(tester, 'Kiahk');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-weddingOff')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-heroMotionOff')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-theme')), isTrue);
      expect(find.byKey(const ValueKey('ws-theme-swatch-kiahk')), findsOneWidget);

      // Select Resurrection (pascha) -> replacesRegular on, resurrection theme swatch.
      await _selectSeasonKey(tester, 'Resurrection');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isTrue);
      expect(_switchVal(tester, const ValueKey('ws-opt-weddingOff')), isFalse);
      expect(find.byKey(const ValueKey('ws-theme-swatch-resurrection')), findsOneWidget);

      // Manually customize hideMeetings after activating (site-wide toggles are disabled in draft mode),
      // then switch to Revival -> manual override is preserved!
      await _tapKey(tester, const ValueKey('field-active'));
      await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isTrue);

      await _selectSeasonKey(tester, 'Moses');
      expect(_switchVal(tester, const ValueKey('field-replacesRegular')), isFalse);
      expect(_switchVal(tester, const ValueKey('ws-opt-hideMeetings')), isTrue);
      expect(find.byKey(const Key('ws-no-theme-note')), findsOneWidget);
    });

    testWidgets('saving a new inactive draft persists only seasons/{id} and shows draft-only notice', (tester) async {
      final repo = _AtomicBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00'}),
          ],
        },
        initialDocs: {
          'settings/features': {
            'seasonPreset': SeasonPreset(
              seasonId: 'other',
              seasonKey: 'great_lent',
              startsAt: _before.subtract(const Duration(days: 3)),
              endsAt: _end,
              options: const [PresetOption.weddingOff],
              isStaged: true,
            ).toMap(),
          },
        },
      );
      await _openNewSeasonWorkspace(tester, repo, locale: const Locale('ar'));
      expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);
      expect(find.byKey(const Key('ws-other-preset-warn')), findsNothing);

      await _selectSeasonKey(tester, 'أسبوع الآلام');
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'مسودة أسبوع الآلام');
      await tester.pumpAndSettle();

      await _tapKey(tester, const ValueKey('unsaved-bar-save'));

      expect(repo.atomicBatches, hasLength(1));
      final batch = repo.atomicBatches.single;
      expect(batch.containsKey('settings/features'), isFalse);
      final seasonKeyPath = batch.keys.single;
      expect(seasonKeyPath, startsWith('seasons/'));
      expect(batch[seasonKeyPath]!['active'], isFalse);
      expect(batch[seasonKeyPath]!['nameAr'], 'مسودة أسبوع الآلام');
    });

    testWidgets('atomic save persists active season doc and staged preset together, with draft preview & inline schedule', (tester) async {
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
      await tester.pumpAndSettle();

      // Draft-only banner is visible while active is off, ws-live-url is disabled,
      // and visitor preview still simulates staged overrides locally.
      expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).enabled, isFalse);
      await tester.ensureVisible(find.byKey(const Key('ws-visitor-preview')));
      await tester.tap(find.byKey(const Key('ws-visitor-preview')));
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
      final sheet = tester.widget<ScheduleDatePreviewSheet>(find.byType(ScheduleDatePreviewSheet));
      expect(sheet.features.seasonPreset?.isStaged, isTrue);
      expect(sheet.features.seasonPreset?.options, containsAll([PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.heroMotionOff, PresetOption.theme]));
      expect(sheet.seasons.firstWhere((s) => s.key == 'holy_week').active, isTrue);
      expect(repo.atomicBatches, isEmpty);
      Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
      await tester.pumpAndSettle();

      // Inline schedule entry point opens seasonal prayers directly from the workspace.
      await tester.ensureVisible(find.byKey(const Key('ws-manage-schedule')));
      await tester.tap(find.byKey(const Key('ws-manage-schedule')));
      await tester.pumpAndSettle();
      expect(find.text('إدارة صلوات الموسم'), findsOneWidget);
      Navigator.of(tester.element(find.text('إدارة صلوات الموسم'))).pop();
      await tester.pumpAndSettle();

      // Enable active before saving so ws-live-url unlocks and settings/features.seasonPreset is staged atomically.
      await _tapKey(tester, const ValueKey('field-active'));
      expect(find.byKey(const Key('ws-draft-only-notice')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-live-url'))).enabled, isTrue);
      await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/hw-live');
      await tester.pumpAndSettle();

      await _tapKey(tester, const ValueKey('unsaved-bar-save'));

      expect(repo.atomicBatches, hasLength(1));
      final batch = repo.atomicBatches.single;
      expect(batch.containsKey('settings/features'), isTrue);
      final seasonKeyPath = batch.keys.firstWhere((k) => k.startsWith('seasons/'));
      expect(batch[seasonKeyPath]!['active'], isTrue);
      expect(batch[seasonKeyPath]!['nameAr'], 'أسبوع الآلام ٢٠٢٧');
      expect(batch[seasonKeyPath]!['replacesRegular'], isTrue);
      final staged = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
      expect(staged.isStaged, isTrue);
      expect(staged.stagedLiveUrl, 'https://youtu.be/hw-live');
      expect(staged.options, containsAll([PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.heroMotionOff, PresetOption.theme, PresetOption.live, PresetOption.pdf]));
    });

    testWidgets('activating an existing inactive season without editing behavior toggles stages seasonPreset', (tester) async {
      final shortEnd = _start.add(const Duration(days: 2));
      final repo = _AtomicBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': shortEnd,
              'active': false,
              'replacesRegular': true,
            }),
          ],
          'liturgies': [
            AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00'}),
          ],
        },
      );
      await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام');
      expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);

      await _tapKey(tester, const ValueKey('field-active'));
      expect(find.byKey(const Key('ws-draft-only-notice')), findsNothing);

      await _tapKey(tester, const ValueKey('unsaved-bar-save'));

      expect(repo.atomicBatches, hasLength(1));
      final batch = repo.atomicBatches.single;
      expect(batch['seasons/hw']!['active'], isTrue);
      final staged = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
      expect(staged.seasonId, 'hw');
      expect(staged.isStaged, isTrue);
      expect(staged.options, contains(PresetOption.replaceRegular));
    });

    testWidgets('deactivating a previously staged season atomically clears settings/features.seasonPreset', (tester) async {
      final shortEnd = _start.add(const Duration(days: 2));
      final repo = _AtomicBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('hw', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'startsAt': _start,
              'endsAt': shortEnd,
              'active': true,
              'replacesRegular': true,
            }),
          ],
          'liturgies': [
            AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00'}),
          ],
        },
        initialDocs: {
          'settings/features': {
            'seasonPreset': SeasonPreset(
              seasonId: 'hw',
              seasonKey: 'holy_week',
              startsAt: _start,
              endsAt: shortEnd,
              options: const [PresetOption.replaceRegular, PresetOption.hideMeetings],
              isStaged: true,
            ).toMap(),
          },
        },
      );
      await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام');
      expect(find.byKey(const Key('ws-draft-only-notice')), findsNothing);

      await _tapKey(tester, const ValueKey('field-active'));
      expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);

      await _tapKey(tester, const ValueKey('unsaved-bar-save'));
      expect(find.byKey(const Key('ws-pause-confirm-dialog')), findsOneWidget);
      await _tapKey(tester, const Key('ws-pause-confirm-ok'));

      expect(repo.atomicBatches, hasLength(1));
      final batch = repo.atomicBatches.single;
      expect(batch['seasons/hw']!['active'], isFalse);
      expect(batch['settings/features'], {'seasonPreset': null});
    });

    testWidgets('editing an existing inactive draft preserves season fields with zero writes to live seasonPreset', _testEditInactiveDraftPreservesOtherPreset);

    testWidgets('deactivating an active season that does not own seasonPreset leaves another active preset untouched', _testDeactivateUnownedLeavesOtherPreset);

    testWidgets('activating an existing inactive fast draft stages seasonal defaults into seasonPreset', _testActivateInactiveKiahkDraftStagesDefaults);

    testWidgets('draft to active transition hard-blocks 0-prayer replacement with zero writes', _testDraftToActiveZeroPrayersBlocked);

    testWidgets('draft to active transition enforces >3-day replace guardrail before staging preset', _testDraftToActiveLongReplaceGuardrail);

    testWidgets('new season rebased liturgy stays detached when deleted and existing season removes via soft-delete', _testDetachedNewSeasonAndSoftDelete);

    testWidgets('new replacing season with only detached sample weekday prayer blocks activation', _testDetachedSamplePrayerBlocksActivation);

    testWidgets('ADR-045 sample suppression hides sample drafts in Visitor Preview and ignores sample end times in stagedLiveEndsAt', _testSampleSuppressionInPreviewAndLiveEnd);

    testWidgets('Visitor Preview displays sample drafts when a season has only sample services', _testSampleOnlySeasonVisibleInPreview);

    test('commitSeasonWorkspaceSave rejects stale season, folds <=400 liturgies, and rolls back >400 chunk failure', _testSeasonWorkspaceAtomicityAndRollback);

    test('season rollback guards unknown stamps, independent docs, and new-season soft-delete atomically', _testSeasonRollbackConcurrencyGuards);

    testWidgets('readFreshUpdatedAt rejects foreign commit and DocEditor skips saveRevision on mismatch', _testReadFreshRejectsForeignCommit);

    testWidgets('existing season save refreshes _loadedUpdatedAt before post-save saveRevision', _testSeasonSaveRefreshesUpdatedAtForRevision);

    testWidgets('rekeying an existing season with Move services preserves behavior toggles, live URL, preset, and inline program edits', _testRekeyMoveServicesPreservesWorkspaceAndProgram);

    testWidgets('rekeying an existing season with Move computes liveEnd from both moved drafts and existing destination services', _testRekeyMoveLiveEndIncludesExistingDestinationServices);

    test('chunked season-key move failure rolls back both season doc and committed liturgy chunks to one key', _testChunkedMoveRollbackRestoresCommittedLiturgyKeys);

    test('chunked liturgy rollback checks committed versions transactionally and preserves concurrent edits', _testChunkedLiturgyRollbackSkipsConcurrentEditsAndReports);

    test('commitSeasonWorkspaceSave rejects soft-deleted target and skips soft-deleted expiredOther rollover', _testSoftDeleteGuardsInWorkspaceCommit);

    test('commitSeasonWorkspaceSave retries unread expiredOther after concurrent preset change and aborts on thrashing', _testConcurrentExpiredPresetChangeRetryAndConflict);

    test('restoreSeasonWorkspacePreset clears settings/features without mutating soft-deleted season', _testRestoreSkipsSoftDeletedSeason);

    testWidgets('formatAdminError and DocEditor surface localized PresetConflict on soft-deleted season save', _testDocEditorSurfacesPresetConflictOnSoftDeletedSeason);

    testWidgets('rekeying an existing season with Keep saves workspace under new key without splitting program rows and reloads on popOnSave=false', _testRekeyKeepPreservesOldProgramGroupingAndReloads);

    testWidgets('rekeying an existing season with zero linked services saves newly added inline prayer under newSeasonKey', _testRekeyZeroLinkedServicesSavesNewPrayerUnderNewKey);

    testWidgets('rekeying an active replacing season with Keep blocks activation when newSeasonKey has zero prayers', _testRekeyKeepBlocksZeroPrayerReplacement);

    testWidgets('blocked preset save on existing active season preserves dirty state and retries after clearing other preset', _testBlockedPresetExistingSeasonStaysDirtyAndRetries);

    testWidgets('blocked preset save when activating inactive season draft preserves default options as dirty and retries', _testBlockedPresetActivatingInactiveSeasonStaysDirtyAndRetries);

    testWidgets('blocked preset save on new active season preserves dirty state and retries without duplicate doc', _testBlockedPresetNewSeasonStaysDirtyAndRetries);

    testWidgets('reverting blocked preset toggle back off clears unsaved state', _testBlockedPresetRevertToggleClearsDirty);

    testWidgets('blocked first save on new season prompts move-or-keep for session-created prayer on rekey', _testBlockedFirstSaveNewSeasonRekeyPromptsMoveForSessionPrayer);

    testWidgets('blocked activation-only save with PDF attachment keeps Save bar visible and retries preset', _testBlockedActivationOnlyPdfPresetStaysDirtyAndRetries);

    for (final width in [390.0, 1366.0]) {
      testWidgets('RTL Arabic layout renders draft-only notice without overflow at ${width.toInt()}px', (tester) async {
        final repo = _AtomicBackend();
        await _openNewSeasonWorkspace(tester, repo, size: Size(width, 2200), locale: const Locale('ar'));
        expect(find.text('اختر نوع الموسم'), findsOneWidget);
        await _selectSeasonKey(tester, 'أسبوع الآلام');
        expect(Directionality.of(tester.element(find.byKey(const Key('season-behavior-panel')))), TextDirection.rtl);
        expect(find.byKey(const Key('season-behavior-panel')), findsOneWidget);
        expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);
        expect(find.byKey(const ValueKey('ws-theme-swatch-holyWeek')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

Map<String, dynamic> _otherActiveFeaturesDoc() => {
      'seasonPreset': SeasonPreset(
        seasonId: 'lent27',
        seasonKey: 'great_lent',
        startsAt: _before.subtract(const Duration(days: 5)),
        endsAt: _end,
        options: const [PresetOption.weddingOff, PresetOption.theme],
        isStaged: true,
      ).toMap(),
    };

Future<void> _testEditInactiveDraftPreservesOtherPreset(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hwDraft', {
          'key': 'holy_week',
          'nameAr': 'مسودة أسبوع الآلام',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': false,
          'replacesRegular': false,
        }),
      ],
    },
    initialDocs: {'settings/features': _otherActiveFeaturesDoc()},
  );

  await _openExistingSeasonWorkspace(tester, repo, 'مسودة أسبوع الآلام');
  expect(find.byKey(const Key('ws-draft-only-notice')), findsOneWidget);

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'مسودة محدثة');
  await tester.enterText(find.byKey(const ValueKey('ws-pdf-url')), 'https://drive.google.com/file/d/draft/view');
  await tester.pumpAndSettle();
  expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('ws-opt-hideMeetings'))).onChanged, isNull);
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, isEmpty);
  expect(repo.docSaves.any((e) => e.$1 == 'settings/features'), isFalse);
  expect(repo.savedDocs, hasLength(1));
  final saved = repo.savedDocs.single;
  expect((saved.collection, saved.id, saved.data['nameAr'], saved.data['attachmentUrl']),
      ('seasons', 'hwDraft', 'مسودة محدثة', 'https://drive.google.com/file/d/draft/view'));
  expect(SeasonPreset.fromMap(repo.docs['settings/features']?['seasonPreset'])?.seasonId, 'lent27');
}

Future<void> _testDeactivateUnownedLeavesOtherPreset(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('rev27', {
          'key': 'revival_moses',
          'nameAr': 'نهضة الأنبا موسى',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': true,
          'replacesRegular': false,
        }),
      ],
    },
    initialDocs: {'settings/features': _otherActiveFeaturesDoc()},
  );

  await _openExistingSeasonWorkspace(tester, repo, 'نهضة الأنبا موسى');
  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  expect((batch.containsKey('settings/features'), batch['seasons/rev27']?['active']), (false, false));
  expect(SeasonPreset.fromMap(repo.docs['settings/features']?['seasonPreset'])?.seasonId, 'lent27');
}

Future<void> _testActivateInactiveKiahkDraftStagesDefaults(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('kiahk27', {
          'key': 'kiahk',
          'nameAr': 'شهر كيهك',
          'startsAt': _start,
          'endsAt': _end,
          'active': false,
          'replacesRegular': false,
        }),
      ],
    },
  );

  await _openExistingSeasonWorkspace(tester, repo, 'شهر كيهك');
  expect((_switchVal(tester, const ValueKey('field-replacesRegular')), _switchVal(tester, const ValueKey('ws-opt-weddingOff')), _switchVal(tester, const ValueKey('ws-opt-theme'))),
      (false, true, true));

  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  final staged = SeasonPreset.fromMap(batch['settings/features']?['seasonPreset'])!;
  expect((batch['seasons/kiahk27']?['active'], staged.seasonId, staged.isStaged), (true, 'kiahk27', true));
  expect(staged.options, containsAll([PresetOption.weddingOff, PresetOption.theme]));
  expect(staged.options, isNot(contains(PresetOption.replaceRegular)));
}

Future<void> _testDraftToActiveZeroPrayersBlocked(WidgetTester tester) async {
  final emptyRepo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('pas27', {
          'key': 'pascha',
          'nameAr': 'عيد القيامة ٢٠٢٧',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 5)),
          'active': false,
          'replacesRegular': true,
        }),
      ],
    },
  );
  await _openExistingSeasonWorkspace(tester, emptyRepo, 'عيد القيامة ٢٠٢٧');
  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(emptyRepo.atomicBatches, isEmpty);
}

Future<void> _testDraftToActiveLongReplaceGuardrail(WidgetTester tester) async {
  final readyRepo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('pas27', {
          'key': 'pascha',
          'nameAr': 'عيد القيامة ٢٠٢٧',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 5)),
          'active': false,
          'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('p1', {'nameAr': 'قداس القيامة', 'seasonKey': 'pascha', 'weekday': 7, 'start': '07:00', 'visible': true}),
      ],
    },
  );
  await _openExistingSeasonWorkspace(tester, readyRepo, 'عيد القيامة ٢٠٢٧');
  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonReplaceGuardrailDialog')), findsOneWidget);
  expect(find.byKey(const Key('presetReplaceLongWarn')), findsOneWidget);

  await _tapKey(tester, const Key('seasonReplaceGuardrailConfirm'));
  expect(readyRepo.atomicBatches, hasLength(1));
  final batch = readyRepo.atomicBatches.single;
  final staged = SeasonPreset.fromMap(batch['settings/features']?['seasonPreset'])!;
  expect((batch['seasons/pas27']?['active'], staged.seasonId, staged.isStaged), (true, 'pas27', true));
  expect(staged.options, containsAll([PresetOption.replaceRegular, PresetOption.theme]));
}

Future<void> _testDetachedNewSeasonAndSoftDelete(WidgetTester tester) async {
  // 1) New season auto-loads prior-year dated liturgy l1 rebased & detached: deleting it emits zero writes to l1.
  final newRepo = _AtomicBackend(
    initialCollections: {
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'date': DateTime.utc(2026, 4, 6), 'start': '18:00', 'visible': true}),
      ],
    },
  );
  await _openNewSeasonWorkspace(tester, newRepo, locale: const Locale('ar'));
  await _selectSeasonKey(tester, 'أسبوع الآلام');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام الجديد');
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('sp-del-0'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(newRepo.atomicBatches, hasLength(1));
  expect(newRepo.batchCalls, isEmpty);
  expect(newRepo.collections['liturgies']!.single.data['deletedAt'], isNull);

  // 2) Existing season removing its own liturgy emits soft-delete update with empty deletes.
  final existingRepo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hw27', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام ٢٠٢٧',
          'startsAt': _start,
          'endsAt': _end,
          'active': false,
          'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
  );
  await _openExistingSeasonWorkspace(tester, existingRepo, 'أسبوع الآلام ٢٠٢٧');
  await _tapKey(tester, const Key('sp-del-0'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(existingRepo.batchCalls, isEmpty);
  expect(existingRepo.atomicBatches, hasLength(1));
  final batch = existingRepo.atomicBatches.single;
  expect(batch.containsKey('seasons/hw27'), isFalse);
  expect(batch['liturgies/l1']?.containsKey('visible'), isFalse);
  expect(batch['liturgies/l1']?['deletedAt'], isA<DateTime>());
}

Future<void> _testSeasonWorkspaceAtomicityAndRollback() async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final season = Season(
    id: 'hw',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: _start,
    endsAt: _end,
    active: true,
    replacesRegular: true,
  );
  const req = PresetRequest(options: {PresetOption.replaceRegular});

  // 1) Stale expectedUpdatedAt rejects immediately with zero writes.
  final staleRepo = _AtomicBackend(
    initialDocs: {
      'seasons/hw': {'key': 'holy_week', 'nameAr': 'قديم', 'updatedAt': t2},
      'settings/features': {'theme': 'goldenHour'},
    },
  );
  await expectLater(
    commitSeasonWorkspaceSave(
      staleRepo,
      season,
      req,
      seasonPayload: const {'nameAr': 'معدل'},
      now: _before,
      expectedExists: true,
      expectedUpdatedAt: t1,
      liturgyUpdates: const {('liturgies', 'l1'): {'nameAr': 'صلاة', 'deletedAt': null}},
    ),
    throwsA(isA<StaleDocumentException>()),
  );
  expect(staleRepo.atomicBatches, isEmpty);
  expect(staleRepo.batchCalls, isEmpty);

  // 2) <= 400 ops folds liturgies/* into the single saveDocsFresh batch.
  final foldedRepo = _AtomicBackend(
    initialDocs: {
      'seasons/hw': {'key': 'holy_week', 'nameAr': 'قديم', 'updatedAt': t1},
      'settings/features': {'theme': 'goldenHour'},
    },
  )..stampOnSaveDocs = t2;
  final foldedRes = await commitSeasonWorkspaceSave(
    foldedRepo,
    season,
    req,
    seasonPayload: const {'nameAr': 'معدل'},
    now: _before,
    expectedExists: true,
    expectedUpdatedAt: t1,
    liturgyUpdates: const {('liturgies', 'l1'): {'nameAr': 'صلاة', 'deletedAt': null}},
  );
  expect(foldedRes.updatedAt, t2);
  expect(foldedRepo.atomicBatches, hasLength(1));
  expect(foldedRepo.batchCalls, isEmpty);
  expect(foldedRepo.atomicBatches.single.keys, containsAll(['settings/features', 'seasons/hw', 'liturgies/l1']));

  // 3) > 400 ops chunks liturgies/* and rolls back pre-save season/settings on chunk failure,
  // returning recoveredUpdatedAt so the editor can retry.
  final manyLiturgies = <(String, String), Map<String, dynamic>>{
    for (var i = 0; i < 405; i++) ('liturgies', 'l$i'): {'nameAr': 'صلاة $i', 'deletedAt': null},
  };
  final t4 = DateTime.utc(2027, 4, 1, 12);
  final chunkFailRepo = _AtomicBackend(
    initialDocs: {
      'seasons/hw': {'key': 'holy_week', 'nameAr': 'قديم', 'updatedAt': t1},
      'settings/features': {'theme': 'goldenHour', 'updatedAt': t1},
    },
  )
    ..stampSequence = [t3, t4]
    ..failBatchAtCall = 2;
  SeasonWorkspaceRollbackException? rbErr;
  try {
    await commitSeasonWorkspaceSave(
      chunkFailRepo,
      season,
      req,
      seasonPayload: const {'nameAr': 'معدل'},
      now: _before,
      expectedExists: true,
      expectedUpdatedAt: t1,
      liturgyUpdates: manyLiturgies,
    );
  } on SeasonWorkspaceRollbackException catch (e) {
    rbErr = e;
  }
  expect(rbErr, isNotNull);
  expect(
    rbErr!.cause,
    isA<PartialBatchException>()
        .having((e) => e.committed, 'committed', 400)
        .having((e) => e.total, 'total', 405)
        .having((e) => e.cause, 'cause', isA<StateError>()),
  );
  expect(rbErr.recoveredUpdatedAt, t4);
  expect(chunkFailRepo.atomicBatches, hasLength(2));
  final rollback = chunkFailRepo.atomicBatches.last;
  expect(rollback['seasons/hw']?['nameAr'], 'قديم');
  expect(rollback['seasons/hw']?['replacesRegular'], isA<RevisionDeleteField>());
  expect(rollback['settings/features']?['seasonPreset'], isA<RevisionDeleteField>());
}

Future<void> _testSeasonRollbackConcurrencyGuards() async {
  final season = Season(
    id: 'hw',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: _start,
    endsAt: _end,
    active: true,
    replacesRegular: true,
  );
  const req = PresetRequest(options: {PresetOption.replaceRegular});
  final many = <(String, String), Map<String, dynamic>>{
    for (var i = 0; i < 405; i++) ('liturgies', 'l$i'): {'nameAr': 'صلاة $i', 'deletedAt': null},
  };
  await _verifySkipRollbackOnUnknownStamp(season, req, many);
  await _verifyPerDocRollbackGuard(season, req, many);
  await _verifyNewSeasonAtomicSoftDelete(season, req, many);
}

Future<void> _verifySkipRollbackOnUnknownStamp(
  Season season,
  PresetRequest req,
  Map<(String, String), Map<String, dynamic>> many,
) async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final repo = _AtomicBackend(
    initialDocs: {
      'seasons/hw': {'key': 'holy_week', 'nameAr': 'قديم', 'updatedAt': t1},
      'settings/features': {'theme': 'goldenHour', 'updatedAt': t1},
    },
  )..failBatchAtCall = 2; // No stampOnSaveDocs => readFreshUpdatedAt returns null.
  SeasonWorkspaceRollbackException? err;
  try {
    await commitSeasonWorkspaceSave(
      repo, season, req,
      seasonPayload: const {'nameAr': 'معدل'},
      now: _before, expectedExists: true, expectedUpdatedAt: t1, liturgyUpdates: many,
    );
  } on SeasonWorkspaceRollbackException catch (e) {
    err = e;
  }
  expect(err?.recoveredUpdatedAt, isNull);
  expect(repo.atomicBatches.last, isEmpty);
}

Future<void> _verifyPerDocRollbackGuard(
  Season season,
  PresetRequest req,
  Map<(String, String), Map<String, dynamic>> many,
) async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final t4 = DateTime.utc(2027, 4, 1, 12);
  final repo = _AtomicBackend(
    initialDocs: {
      'seasons/hw': {'key': 'holy_week', 'nameAr': 'قديم', 'updatedAt': t1},
      'settings/features': {'theme': 'goldenHour', 'updatedAt': t1},
    },
  )
    ..stampSequence = [t2, t4]
    ..failBatchAtCall = 2;
  repo.onBeforeFailBatch = () {
    // Another admin edits settings/features right before chunk failure.
    repo.docs['settings/features'] = {
      ...?repo.docs['settings/features'],
      'seasonPreset': {'seasonId': 'other', 'seasonKey': 'kiahk'},
      'updatedAt': t3,
      'updatedBy': 'other@church.org',
    };
  };
  SeasonWorkspaceRollbackException? err;
  try {
    await commitSeasonWorkspaceSave(
      repo, season, req,
      seasonPayload: const {'nameAr': 'معدل'},
      now: _before, expectedExists: true, expectedUpdatedAt: t1, liturgyUpdates: many,
    );
  } on SeasonWorkspaceRollbackException catch (e) {
    err = e;
  }
  expect(err?.recoveredUpdatedAt, t4);
  expect(repo.atomicBatches.last.containsKey('seasons/hw'), isTrue);
  expect(repo.atomicBatches.last.containsKey('settings/features'), isFalse);
  expect(repo.docs['settings/features']?['updatedBy'], 'other@church.org');
}

Future<void> _verifyNewSeasonAtomicSoftDelete(
  Season season,
  PresetRequest req,
  Map<(String, String), Map<String, dynamic>> many,
) async {
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final cleanRepo = _AtomicBackend(initialDocs: {'settings/features': {'theme': 'goldenHour'}})
    ..stampSequence = [t2, t3]
    ..failBatchAtCall = 2;
  await expectLater(
    commitSeasonWorkspaceSave(
      cleanRepo, season, req,
      seasonPayload: const {'nameAr': 'جديد', 'active': true},
      now: _before, expectedExists: false, liturgyUpdates: many,
    ),
    throwsA(isA<SeasonWorkspaceRollbackException>()),
  );
  expect(cleanRepo.deletedIds, isEmpty);
  expect(cleanRepo.atomicBatches.last['seasons/hw']?['active'], isFalse);
  expect(cleanRepo.atomicBatches.last['seasons/hw']?['deletedAt'], _before.toUtc());

  final racedRepo = _AtomicBackend(initialDocs: {'settings/features': {'theme': 'goldenHour'}})
    ..stampSequence = [t2, t3]
    ..failBatchAtCall = 2;
  racedRepo.onBeforeFailBatch = () {
    racedRepo.docs['seasons/hw'] = {
      ...?racedRepo.docs['seasons/hw'],
      'nameAr': 'عدلها مشرف آخر',
      'updatedAt': t3,
      'updatedBy': 'other@church.org',
    };
  };
  await expectLater(
    commitSeasonWorkspaceSave(
      racedRepo, season, req,
      seasonPayload: const {'nameAr': 'جديد', 'active': true},
      now: _before, expectedExists: false, liturgyUpdates: many,
    ),
    throwsA(isA<SeasonWorkspaceRollbackException>()),
  );
  expect(racedRepo.deletedIds, isEmpty);
  expect(racedRepo.atomicBatches.last.containsKey('seasons/hw'), isFalse);
  expect(racedRepo.docs['seasons/hw']?['nameAr'], 'عدلها مشرف آخر');
}

Future<void> _testReadFreshRejectsForeignCommit(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final directRepo = _AtomicBackend(
    initialDocs: {
      'seasons/hw': {'nameAr': 'تعديل مشرف آخر', 'updatedAt': t2, 'updatedBy': 'other@church.org'},
    },
  );
  final stamp = await readFreshUpdatedAt(
    directRepo,
    'seasons/hw',
    previousUpdatedAt: t1,
    expectedFields: const {'nameAr': 'تعديلي'},
    expectedUpdatedBy: directRepo.actor,
  );
  expect((stamp.updatedAt, stamp.mismatched), (null, true));

  final editorRepo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hw', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': true,
          'replacesRegular': true,
          'updatedAt': t1,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: {
      'seasons/hw': {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'startsAt': _start,
        'endsAt': _start.add(const Duration(days: 2)),
        'active': true,
        'replacesRegular': true,
        'updatedAt': t1,
      },
      'settings/features': {'theme': 'goldenHour'},
    },
  )..stampSequence = [t2];
  editorRepo.onAfterSaveDocs = (_) {
    editorRepo.docs['seasons/hw'] = {
      ...?editorRepo.docs['seasons/hw'],
      'nameAr': 'تعديل مشرف آخر',
      'updatedAt': t3,
      'updatedBy': 'other@church.org',
    };
  };
  await _openExistingSeasonWorkspace(tester, editorRepo, 'أسبوع الآلام');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'تعديلي');
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(editorRepo.revisionSaves, isEmpty);
}

Future<void> _testSeasonSaveRefreshesUpdatedAtForRevision(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hw', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': true,
          'replacesRegular': true,
          'updatedAt': t1,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: {
      'seasons/hw': {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'startsAt': _start,
        'endsAt': _start.add(const Duration(days: 2)),
        'active': true,
        'replacesRegular': true,
        'updatedAt': t1,
      },
      'settings/features': {'theme': 'goldenHour'},
    },
  )..stampOnSaveDocs = t2;

  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام المحدث');
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  expect(repo.revisionSaves, hasLength(1));
  expect(repo.revisionSaves.single.expectedDocUpdatedAt, t2);
}

Future<void> _testDetachedSamplePrayerBlocksActivation(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'liturgies': [
        AdminDoc('s1', {'nameAr': 'بصخة تجريبية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true, 'sample': true}),
      ],
    },
  );
  await _openNewSeasonWorkspace(tester, repo, locale: const Locale('ar'));
  await _selectSeasonKey(tester, 'أسبوع الآلام');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام التجريبي');
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(repo.atomicBatches, isEmpty);
  expect(repo.batchCalls, isEmpty);
}

Future<void> _testRekeyMoveServicesPreservesWorkspaceAndProgram(WidgetTester tester) async {
  final shortEnd = _start.add(const Duration(days: 2));
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast',
          'nameAr': 'صوم الرسل',
          'startsAt': _start,
          'endsAt': shortEnd,
          'active': true,
          'replacesRegular': false,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'قداس ١', 'seasonKey': 'fast', 'weekday': 1, 'start': '07:00', 'order': 10, 'visible': true}),
        AdminDoc('l2', {'nameAr': 'قداس ٢', 'seasonKey': 'fast', 'weekday': 3, 'start': '08:00', 'order': 20, 'visible': true}),
        AdminDoc('l3', {'nameAr': 'قداس ٣', 'seasonKey': 'fast', 'weekday': 5, 'start': '09:00', 'order': 30, 'visible': true}),
      ],
    },
    initialDocs: {
      'settings/features': {
        'theme': 'goldenHour',
        'seasonPreset': SeasonPreset(
          seasonId: 's1',
          seasonKey: 'fast',
          startsAt: _start,
          endsAt: shortEnd,
          options: const [PresetOption.weddingOff],
          isStaged: true,
        ).toMap(),
      },
    },
  );

  await _openExistingSeasonWorkspace(tester, repo, 'صوم الرسل', locale: const Locale('en'));

  // Rekey from 'fast' to 'apostles', toggle behavior, edit live URL, and edit/delete/add inline prayers.
  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/apostles-live');
  await tester.pumpAndSettle();

  // Edit l1, keep l2 unchanged, delete l3 (index 2), add a new prayer row.
  await tester.ensureVisible(find.byKey(const Key('sp-name-doc_l1')));
  await tester.enterText(find.byKey(const Key('sp-name-doc_l1')), 'قداس ١ معدّل');
  await tester.pumpAndSettle();
  await _tapKey(tester, const Key('sp-del-2'));
  await _tapKey(tester, const Key('sp-add-btn'));
  final addedNameField = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-name-add_'),
  );
  await tester.ensureVisible(addedNameField);
  await tester.enterText(addedNameField, 'قداس مضاف');
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonKeyChange-move'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  expect(batch['seasons/s1']!['key'], 'apostles');

  final preset = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
  expect(preset.seasonKey, 'apostles');
  expect(preset.options, containsAll([PresetOption.weddingOff, PresetOption.hideMeetings, PresetOption.live]));
  expect(preset.stagedLiveUrl, 'https://youtu.be/apostles-live');

  // l1 (edited) writes full row; l2 (unchanged) writes seasonKey only so concurrent edits are not clobbered.
  expect(batch['liturgies/l1']!['seasonKey'], 'apostles');
  expect(batch['liturgies/l1']!['nameAr'], 'قداس ١ معدّل');
  expect(batch['liturgies/l2'], {'seasonKey': 'apostles'});
  expect(batch['liturgies/l3'], {'deletedAt': _before.toUtc()});
  final createdKeys = batch.keys.where((k) => k.startsWith('liturgies/sp_s1_')).toList();
  expect(createdKeys, hasLength(1));
  expect(batch[createdKeys.single]!['seasonKey'], 'apostles');
  expect(batch[createdKeys.single]!['nameAr'], 'قداس مضاف');
}

Future<void> _testRekeyKeepPreservesOldProgramGroupingAndReloads(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final shortEnd = _start.add(const Duration(days: 2));
  final duringDay = DateTime.utc(2027, 4, 26, 8); // Monday (weekday 1)
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast',
          'nameAr': 'صوم الرسل',
          'startsAt': _start,
          'endsAt': shortEnd,
          'active': true,
          'replacesRegular': false,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'قداس قديم ١', 'seasonKey': 'fast', 'weekday': 1, 'start': '07:00', 'end': '09:00', 'order': 10, 'visible': true}),
        AdminDoc('l2', {'nameAr': 'قداس قديم ٢', 'seasonKey': 'fast', 'weekday': 3, 'start': '08:00', 'end': '10:00', 'order': 20, 'visible': true}),
        AdminDoc('l_new', {'nameAr': 'قداس الرسل', 'seasonKey': 'apostles', 'weekday': 1, 'start': '18:00', 'end': '20:00', 'order': 10, 'visible': true}),
      ],
    },
    initialDocs: {
      'settings/features': {
        'theme': 'goldenHour',
        'seasonPreset': SeasonPreset(
          seasonId: 's1',
          seasonKey: 'fast',
          startsAt: _start,
          endsAt: shortEnd,
          options: const [PresetOption.weddingOff],
          isStaged: true,
        ).toMap(),
      },
    },
  );
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صوم الرسل',
      fields: def.fields,
      def: def,
      docId: 's1',
      data: repo.collections['seasons']!.single.data,
      linkedServices: repo.collections['liturgies']!,
      repo: repo,
      features: FeatureSettings.fromMap(repo.docs['settings/features']),
      now: () => duringDay,
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  // Rekey from 'fast' to 'apostles', toggle behavior, add live URL, and edit l1 inline.
  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/apostles-keep');
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const Key('sp-name-doc_l1')));
  await tester.enterText(find.byKey(const Key('sp-name-doc_l1')), 'قداس قديم ١ معدّل');
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  expect(batch['seasons/s1']!['key'], 'apostles');

  final preset = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
  expect(preset.seasonKey, 'apostles');
  expect(preset.options, containsAll([PresetOption.weddingOff, PresetOption.hideMeetings, PresetOption.live]));
  expect(preset.stagedLiveUrl, 'https://youtu.be/apostles-keep');

  // liveEnd must be computed against 'apostles' liturgy (ends 20:00 Cairo -> 20:30 Cairo), not unmoved 'fast' (09:00).
  final expectedLiveEnd = presetLiveEnd(
    season: Season.fromMap('s1', {...repo.collections['seasons']!.single.data, 'key': 'apostles'}),
    liturgies: [Liturgy.fromMap('l_new', repo.collections['liturgies']![2].data)],
    now: duringDay,
  );
  expect(preset.stagedLiveEndsAt, expectedLiveEnd);

  // Persisted oldSeasonKey ('fast') liturgies remain completely untouched on rekey-keep.
  expect((batch.containsKey('liturgies/l1'), batch.containsKey('liturgies/l2')), (false, false));

  // Since popOnSave == false, the inline program panel reloaded prayers for 'apostles'.
  expect(find.byKey(const Key('sp-row-doc_l_new')), findsOneWidget);
  expect(find.byKey(const Key('sp-row-doc_l1')), findsNothing);
}

Future<void> _testRekeyZeroLinkedServicesSavesNewPrayerUnderNewKey(WidgetTester tester) async {
  final shortEnd = _start.add(const Duration(days: 2));
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast',
          'nameAr': 'صوم الرسل',
          'startsAt': _start,
          'endsAt': shortEnd,
          'active': true,
          'replacesRegular': false,
        }),
      ],
      'liturgies': const [],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );

  await _openExistingSeasonWorkspace(tester, repo, 'صوم الرسل', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const Key('sp-add-btn'));
  final addedNameField = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-name-add_'),
  );
  await tester.ensureVisible(addedNameField);
  await tester.enterText(addedNameField, 'قداس جديد للرسل');
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsNothing);

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  expect(batch['seasons/s1']!['key'], 'apostles');
  final createdKeys = batch.keys.where((k) => k.startsWith('liturgies/sp_s1_')).toList();
  expect(createdKeys, hasLength(1));
  expect(batch[createdKeys.single]!['seasonKey'], 'apostles');
  expect(batch[createdKeys.single]!['nameAr'], 'قداس جديد للرسل');
}

Future<void> _testRekeyKeepBlocksZeroPrayerReplacement(WidgetTester tester) async {
  final shortEnd = _start.add(const Duration(days: 2));
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': _start,
          'endsAt': shortEnd,
          'active': true,
          'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );

  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  // Rekey to 'apostles' (which has 0 liturgies) and choose Keep -> replace-regular guardrail must block!
  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(repo.atomicBatches, isEmpty);
  expect(repo.batchCalls, isEmpty);
}

Future<void> _testRekeyMoveLiveEndIncludesExistingDestinationServices(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final shortEnd = _start.add(const Duration(days: 2));
  final duringDay = DateTime.utc(2027, 4, 26, 8); // Monday (weekday 1)
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast',
          'nameAr': 'صوم الرسل',
          'startsAt': _start,
          'endsAt': shortEnd,
          'active': true,
          'replacesRegular': false,
        }),
      ],
      'liturgies': [
        AdminDoc('l_moved', {'nameAr': 'عشية منقولة', 'seasonKey': 'fast', 'weekday': 1, 'start': '18:00', 'end': '20:00', 'order': 10, 'visible': true}),
        AdminDoc('l_dest', {'nameAr': 'تسبحة الرسل', 'seasonKey': 'apostles', 'weekday': 1, 'start': '21:00', 'end': '23:00', 'order': 10, 'visible': true}),
        AdminDoc('l_dest_deleted', {'nameAr': 'محذوفة', 'seasonKey': 'apostles', 'weekday': 1, 'start': '22:00', 'end': '23:45', 'order': 20, 'visible': true, 'deletedAt': DateTime.utc(2027, 4, 1)}),
      ],
    },
    initialDocs: {
      'settings/features': {
        'theme': 'goldenHour',
        'seasonPreset': SeasonPreset(
          seasonId: 's1',
          seasonKey: 'fast',
          startsAt: _start,
          endsAt: shortEnd,
          options: const [PresetOption.weddingOff],
          isStaged: true,
        ).toMap(),
      },
    },
  );
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صوم الرسل',
      fields: def.fields,
      def: def,
      docId: 's1',
      data: repo.collections['seasons']!.single.data,
      linkedServices: repo.collections['liturgies']!,
      repo: repo,
      features: FeatureSettings.fromMap(repo.docs['settings/features']),
      now: () => duringDay,
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await _selectSeasonKey(tester, 'Apostles');
  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/apostles-move');
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonKeyChange-move'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  final preset = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
  // Expected live end uses the later existing destination service (23:00 -> 23:30 Cairo), not 20:30.
  final expectedLiveEnd = presetLiveEnd(
    season: Season.fromMap('s1', {...repo.collections['seasons']!.single.data, 'key': 'apostles'}),
    liturgies: [
      Liturgy.fromMap('l_moved', {...repo.collections['liturgies']![0].data, 'seasonKey': 'apostles'}),
      Liturgy.fromMap('l_dest', repo.collections['liturgies']![1].data),
    ],
    now: duringDay,
  );
  expect(preset.stagedLiveEndsAt, expectedLiveEnd);
  expect(batch['liturgies/l_moved'], {'seasonKey': 'apostles'});
}

Future<void> _testChunkedMoveRollbackRestoresCommittedLiturgyKeys() async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final season = Season(
    id: 's1',
    key: 'apostles',
    nameAr: 'صوم الرسل',
    nameEn: "Apostles' Fast",
    startsAt: _start,
    endsAt: _end,
    active: true,
    replacesRegular: false,
  );
  const req = PresetRequest(options: {PresetOption.weddingOff});
  final liturgyUpdates = <(String, String), Map<String, dynamic>>{
    for (var i = 0; i < 405; i++) ('liturgies', 'l$i'): {'seasonKey': 'apostles'},
  };
  final liturgyRollbackUpdates = <(String, String), Map<String, dynamic>>{
    for (var i = 0; i < 405; i++) ('liturgies', 'l$i'): {'seasonKey': 'fast'},
  };
  final repo = _AtomicBackend(
    initialDocs: {
      'seasons/s1': {'key': 'fast', 'nameAr': 'صوم الرسل', 'updatedAt': t1},
      'settings/features': {'theme': 'goldenHour', 'updatedAt': t1},
      for (var i = 0; i < 405; i++) 'liturgies/l$i': {'seasonKey': 'fast', 'updatedAt': t1},
    },
  )
    ..stampSequence = [t2, t3]
    ..batchStamp = t2
    ..failBatchAtCall = 2;

  SeasonWorkspaceRollbackException? rbErr;
  try {
    await commitSeasonWorkspaceSave(
      repo,
      season,
      req,
      seasonPayload: const {'key': 'apostles'},
      now: _before,
      expectedExists: true,
      expectedUpdatedAt: t1,
      liturgyUpdates: liturgyUpdates,
      liturgyRollbackUpdates: liturgyRollbackUpdates,
    );
  } on SeasonWorkspaceRollbackException catch (e) {
    rbErr = e;
  }

  expect(rbErr, isNotNull);
  expect(rbErr!.recoveredUpdatedAt, t3);
  // Season doc rolled back to 'fast'.
  expect(repo.atomicBatches[1]['seasons/s1']?['key'], 'fast');
  // Forward batch call: chunk 1 (400 writes to 'apostles') succeeded, chunk 2 threw before recording.
  expect(repo.batchCalls, hasLength(1));
  // Compensation ran transactionally in 200-doc chunks across the 400 committed liturgies.
  expect(repo.atomicBatches.length, 4);
  final revertedKeys = {
    ...repo.atomicBatches[2].keys,
    ...repo.atomicBatches[3].keys,
  };
  expect(revertedKeys, {for (var i = 0; i < 400; i++) 'liturgies/l$i'});
  expect(
    [for (var i = 0; i < 405; i++) repo.docs['liturgies/l$i']?['seasonKey']].every((k) => k == 'fast'),
    isTrue,
  );
}

Future<void> _testChunkedLiturgyRollbackSkipsConcurrentEditsAndReports() async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final tOther = DateTime.utc(2027, 4, 1, 10, 30);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final season = Season(
    id: 's1',
    key: 'apostles',
    nameAr: 'صوم الرسل',
    nameEn: "Apostles' Fast",
    startsAt: _start,
    endsAt: _end,
    active: true,
    replacesRegular: false,
  );
  const req = PresetRequest(options: {PresetOption.weddingOff});
  final liturgyUpdates = <(String, String), Map<String, dynamic>>{
    for (var i = 0; i < 405; i++) ('liturgies', 'l$i'): {'seasonKey': 'apostles'},
  };
  final liturgyRollbackUpdates = <(String, String), Map<String, dynamic>>{
    for (var i = 0; i < 405; i++) ('liturgies', 'l$i'): {'seasonKey': 'fast'},
  };
  final repo = _AtomicBackend(
    initialDocs: {
      'seasons/s1': {'key': 'fast', 'nameAr': 'صوم الرسل', 'updatedAt': t1},
      'settings/features': {'theme': 'goldenHour', 'updatedAt': t1},
      for (var i = 0; i < 405; i++) 'liturgies/l$i': {'seasonKey': 'fast', 'updatedAt': t1},
    },
  )
    ..stampSequence = [t2, t3]
    ..batchStamp = t2
    ..failBatchAtCall = 2;
  repo.onBeforeFailBatch = () {
    // Another admin edits l42 after chunk 1 committed and before chunk 2 fails.
    repo.docs['liturgies/l42'] = {
      'seasonKey': 'kiahk',
      'updatedAt': tOther,
      'updatedBy': 'other@church.org',
    };
  };

  final reported = <Object>[];
  ErrorReporting.debugSink = (error, _, _) => reported.add(error);
  addTearDown(() => ErrorReporting.debugSink = null);

  await expectLater(
    commitSeasonWorkspaceSave(
      repo,
      season,
      req,
      seasonPayload: const {'key': 'apostles'},
      now: _before,
      expectedExists: true,
      expectedUpdatedAt: t1,
      liturgyUpdates: liturgyUpdates,
      liturgyRollbackUpdates: liturgyRollbackUpdates,
    ),
    throwsA(isA<SeasonWorkspaceRollbackException>()),
  );

  // Concurrent edit on l42 is preserved; untouched committed liturgies roll back to 'fast'.
  expect(repo.docs['liturgies/l42']?['seasonKey'], 'kiahk');
  expect(repo.docs['liturgies/l42']?['updatedBy'], 'other@church.org');
  expect(repo.docs['liturgies/l0']?['seasonKey'], 'fast');
  expect(repo.docs['liturgies/l399']?['seasonKey'], 'fast');
  expect(
    reported.any((e) => e.toString().contains('liturgies/l42')),
    isTrue,
  );
}

Season _sampleActiveSeason(String id, {String key = 'apostles'}) => Season(
      id: id,
      key: key,
      nameAr: 'صوم الرسل',
      nameEn: "Apostles' Fast",
      startsAt: _start,
      endsAt: _end,
      active: true,
      replacesRegular: false,
    );

Future<void> _testSoftDeleteGuardsInWorkspaceCommit() async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final deletedAt = DateTime.utc(2027, 4, 1, 10);
  final season = _sampleActiveSeason('s1');
  const req = PresetRequest(options: {PresetOption.weddingOff});

  for (final expectedAt in [null, t1]) {
    final repo = _AtomicBackend(initialDocs: {
      'seasons/s1': {'key': 'apostles', 'nameAr': 'صوم الرسل', 'updatedAt': t1, 'deletedAt': deletedAt},
      'settings/features': {'theme': 'goldenHour'},
    });
    await expectLater(
      commitSeasonWorkspaceSave(
        repo,
        season,
        req,
        seasonPayload: const {'nameAr': 'تعديل'},
        now: _before,
        expectedExists: true,
        expectedUpdatedAt: expectedAt,
      ),
      throwsA(isA<PresetConflict>()),
    );
    expect(repo.atomicBatches, isEmpty);
  }

  final expiredPreset = SeasonPreset(
    seasonId: 'old_hw',
    seasonKey: 'holy_week',
    startsAt: DateTime.utc(2027, 3, 1),
    endsAt: DateTime.utc(2027, 3, 10),
    options: const [PresetOption.weddingOff],
    previous: const {PresetPrev.weddingBookingOff: false, PresetPrev.seasonActive: false},
    isStaged: false,
  );
  final rolloverRepo = _AtomicBackend(initialDocs: {
    'seasons/s1': {'key': 'apostles', 'nameAr': 'صوم الرسل', 'updatedAt': t1, 'deletedAt': null},
    'seasons/old_hw': {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'active': true, 'deletedAt': deletedAt},
    'settings/features': {'seasonPreset': expiredPreset.toMap()},
  });
  await commitSeasonWorkspaceSave(
    rolloverRepo,
    season,
    req,
    seasonPayload: const {'active': true},
    now: _before,
    expectedExists: true,
    expectedUpdatedAt: t1,
  );
  expect(rolloverRepo.atomicBatches.single.keys, unorderedEquals(['settings/features', 'seasons/s1']));
  expect(SeasonPreset.fromMap(rolloverRepo.docs['settings/features']?['seasonPreset'])?.seasonId, 's1');
  expect(rolloverRepo.docs['seasons/old_hw']?['active'], isTrue);
}

SeasonPreset _expiredPresetFor(String id) => SeasonPreset(
      seasonId: id,
      seasonKey: 'holy_week',
      startsAt: DateTime.utc(2027, 3, 1),
      endsAt: DateTime.utc(2027, 3, 10),
      options: const [PresetOption.weddingOff],
      previous: const {PresetPrev.weddingBookingOff: false, PresetPrev.seasonActive: false},
      isStaged: false,
    );

Future<void> _testConcurrentExpiredPresetChangeRetryAndConflict() async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final season = _sampleActiveSeason('s1');
  const req = PresetRequest(options: {PresetOption.weddingOff});

  // 1. Live expired season Y introduced concurrently: retries with seasons/Y and restores it.
  final liveRepo = _AtomicBackend(initialDocs: {
    'seasons/s1': {'key': 'apostles', 'nameAr': 'صوم الرسل', 'updatedAt': t1, 'deletedAt': null},
    'seasons/y_live': {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'active': true, 'deletedAt': null},
    'settings/features': {'theme': 'goldenHour'},
  });
  liveRepo.onBeforeSaveDocsFresh = (_) {
    if (liveRepo.freshReadPaths.length == 1) {
      liveRepo.docs['settings/features'] = {'seasonPreset': _expiredPresetFor('y_live').toMap()};
    }
  };
  await commitSeasonWorkspaceSave(liveRepo, season, req,
      seasonPayload: const {'active': true}, now: _before, expectedExists: true, expectedUpdatedAt: t1);
  expect((liveRepo.freshReadPaths.length, liveRepo.atomicBatches.length), (2, 1));
  expect(liveRepo.freshReadPaths[1], contains('seasons/y_live'));
  expect(liveRepo.atomicBatches.single.keys, unorderedEquals(['settings/features', 'seasons/s1', 'seasons/y_live']));
  expect((liveRepo.docs['seasons/y_live']?['active'], SeasonPreset.fromMap(liveRepo.docs['settings/features']?['seasonPreset'])?.seasonId), (false, 's1'));

  // 2. Soft-deleted expired season Y introduced concurrently: retries, reads it, and skips writing it.
  final deletedRepo = _AtomicBackend(initialDocs: {
    'seasons/s1': {'key': 'apostles', 'nameAr': 'صوم الرسل', 'updatedAt': t1, 'deletedAt': null},
    'seasons/y_del': {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'active': true, 'deletedAt': DateTime.utc(2027, 4, 1, 10)},
    'settings/features': {'theme': 'goldenHour'},
  });
  deletedRepo.onBeforeSaveDocsFresh = (_) {
    if (deletedRepo.freshReadPaths.length == 1) {
      deletedRepo.docs['settings/features'] = {'seasonPreset': _expiredPresetFor('y_del').toMap()};
    }
  };
  await commitSeasonWorkspaceSave(deletedRepo, season, req,
      seasonPayload: const {'active': true}, now: _before, expectedExists: true, expectedUpdatedAt: t1);
  expect((deletedRepo.freshReadPaths.length, deletedRepo.atomicBatches.length), (2, 1));
  expect(deletedRepo.atomicBatches.single.keys, unorderedEquals(['settings/features', 'seasons/s1']));
  expect(deletedRepo.docs['seasons/y_del']?['active'], isTrue);

  // 3. Preset changes on every retry: aborts with PresetConflict and zero writes.
  final thrashRepo = _AtomicBackend(initialDocs: {
    'seasons/s1': {'key': 'apostles', 'nameAr': 'صوم الرسل', 'updatedAt': t1, 'deletedAt': null},
    'settings/features': {'theme': 'goldenHour'},
  });
  thrashRepo.onBeforeSaveDocsFresh = (_) {
    thrashRepo.docs['settings/features'] = {'seasonPreset': _expiredPresetFor('y_${thrashRepo.freshReadPaths.length}').toMap()};
  };
  await expectLater(
    commitSeasonWorkspaceSave(thrashRepo, season, req,
        seasonPayload: const {'active': true}, now: _before, expectedExists: true, expectedUpdatedAt: t1),
    throwsA(isA<PresetConflict>()),
  );
  expect((thrashRepo.freshReadPaths.length, thrashRepo.atomicBatches.isEmpty), (3, true));
}

Future<void> _testRestoreSkipsSoftDeletedSeason() async {
  final preset = SeasonPreset(
    seasonId: 'hw27',
    seasonKey: 'holy_week',
    startsAt: _start,
    endsAt: _end,
    options: const [PresetOption.weddingOff],
    previous: const {PresetPrev.weddingBookingOff: false, PresetPrev.seasonActive: false},
    isStaged: false,
  );
  final repo = _AtomicBackend(initialDocs: {
    'settings/features': {'seasonPreset': preset.toMap(), 'weddingBookingOff': true},
    'seasons/hw27': {'key': 'holy_week', 'active': true, 'deletedAt': DateTime.utc(2027, 4, 2)},
  });

  final restored = await restoreSeasonWorkspacePreset(repo, 'hw27');
  expect(restored, isEmpty);
  expect(repo.atomicBatches.single.keys, ['settings/features']);
  expect(repo.docs['settings/features']?['seasonPreset'], isNull);
  expect(repo.docs['seasons/hw27']?['active'], isTrue);
}

Future<void> _testDocEditorSurfacesPresetConflictOnSoftDeletedSeason(WidgetTester tester) async {
  expect(formatAdminError(const PresetConflict(), isAr: true), adminStrings['presetConflict']![0]);
  expect(formatAdminError(const PresetConflict(), isAr: false), adminStrings['presetConflict']![1]);
  expect(formatAdminError(const PresetConflict(replaceChanged: true), isAr: true), adminStrings['presetReplaceChanged']![0]);
  expect(formatAdminError(const PresetConflict(replaceChanged: true), isAr: false), adminStrings['presetReplaceChanged']![1]);

  tester.view.physicalSize = const Size(1366, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final t1 = DateTime.utc(2027, 4, 1, 9);
  final initial = <String, dynamic>{
    'key': 'apostles',
    'nameAr': 'صوم الرسل',
    'nameEn': "Apostles' Fast",
    'startsAt': _start,
    'endsAt': _end,
    'active': true,
    'replacesRegular': false,
    'updatedAt': t1,
    'deletedAt': null,
  };
  final repo = _AtomicBackend(
    initialCollections: {'seasons': [AdminDoc('s1', Map<String, dynamic>.of(initial))], 'liturgies': const []},
    initialDocs: {'seasons/s1': Map<String, dynamic>.of(initial), 'settings/features': {'theme': 'goldenHour'}},
  );
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صوم الرسل',
      fields: def.fields,
      def: def,
      docId: 's1',
      data: initial,
      linkedServices: const [],
      repo: repo,
      features: FeatureSettings.fromMap(repo.docs['settings/features']),
      now: () => _before,
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  // Another admin soft-deletes the season concurrently before save.
  repo.docs['seasons/s1'] = {...initial, 'deletedAt': DateTime.utc(2027, 4, 1, 10)};
  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/deleted-season');
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(repo.atomicBatches, isEmpty);
  expect(find.text(adminStrings['presetConflict']![0]), findsWidgets);
}

const _blockedPresetWarnAr = 'يوجد تجهيز نشط لموسم آخر حاليًا؛ سيُحفظ هذا الموسم دون تغيير التجهيز النشط.';

Map<String, Map<String, dynamic>> _otherActiveInitialDocs() => {
      'settings/features': _otherActiveFeaturesDoc(),
      'seasons/lent27': {
        'key': 'great_lent',
        'nameAr': 'الصوم الكبير',
        'startsAt': _before.subtract(const Duration(days: 5)),
        'endsAt': _end,
        'active': true,
      },
    };

Future<void> _testBlockedPresetExistingSeasonStaysDirtyAndRetries(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 4, 1, 9);
  final t2 = DateTime.utc(2027, 4, 1, 10);
  final t3 = DateTime.utc(2027, 4, 1, 11);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hw', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': true,
          'replacesRegular': false,
          'updatedAt': t1,
        }),
      ],
    },
    initialDocs: _otherActiveInitialDocs(),
  )..stampSequence = [t2, t3];

  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام المحدث');
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/hw-live');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final firstBatch = repo.atomicBatches.single;
  expect((firstBatch.containsKey('settings/features'), firstBatch['seasons/hw']?['nameAr']), (false, 'أسبوع الآلام المحدث'));
  expect(find.descendant(of: find.byType(SnackBar), matching: find.text(_blockedPresetWarnAr)), findsOneWidget);
  expect((find.descendant(of: find.byType(SnackBar), matching: find.text('تم الحفظ')).evaluate().isEmpty, find.byType(DocEditor).evaluate().length, find.byKey(const ValueKey('unsaved-bar-save')).evaluate().length),
      (true, 1, 1));

  await repo.saveDoc('settings/features', {'seasonPreset': null});
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(2));
  final retryBatch = repo.atomicBatches.last;
  final staged = SeasonPreset.fromMap(retryBatch['settings/features']?['seasonPreset'])!;
  expect((retryBatch['seasons/hw']?.containsKey('nameAr') ?? false, staged.seasonId, staged.stagedLiveUrl), (false, 'hw', 'https://youtu.be/hw-live'));
  expect(staged.options, containsAll([PresetOption.hideMeetings, PresetOption.live]));
  expect((find.byType(DocEditor).evaluate().isEmpty, find.text('لا توجد تغييرات للحفظ').evaluate().isEmpty), (true, true));
}

Future<void> _testBlockedPresetNewSeasonStaysDirtyAndRetries(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 4, 1, 10);
  final t2 = DateTime.utc(2027, 4, 1, 11);
  final repo = _AtomicBackend(
    initialDocs: _otherActiveInitialDocs(),
  )..stampSequence = [t1, t2];

  await _openNewSeasonWorkspace(tester, repo, locale: const Locale('ar'));
  await _selectSeasonKey(tester, 'كيهك');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'شهر كيهك ٢٠٢٧');
  await _tapKey(tester, const ValueKey('field-active'));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/kiahk-live');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final firstBatch = repo.atomicBatches.single;
  final createdPath = firstBatch.keys.single;
  final createdId = createdPath.substring('seasons/'.length);
  expect((createdPath.startsWith('seasons/'), firstBatch.containsKey('settings/features')), (true, false));
  expect(find.descendant(of: find.byType(SnackBar), matching: find.text(_blockedPresetWarnAr)), findsOneWidget);
  expect((find.byType(DocEditor).evaluate().length, find.byKey(const ValueKey('unsaved-bar-save')).evaluate().length), (1, 1));

  await repo.saveDoc('settings/features', {'seasonPreset': null});
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(2));
  final retryBatch = repo.atomicBatches.last;
  final staged = SeasonPreset.fromMap(retryBatch['settings/features']?['seasonPreset'])!;
  final createdSeasonPaths = repo.docs.keys.where((k) => k.startsWith('seasons/') && k != 'seasons/lent27').toList();
  expect((createdSeasonPaths.length, createdSeasonPaths.single, staged.seasonId, staged.stagedLiveUrl), (1, createdPath, createdId, 'https://youtu.be/kiahk-live'));
  expect(staged.options, containsAll([PresetOption.weddingOff, PresetOption.theme, PresetOption.live]));
  expect((find.byType(DocEditor).evaluate().isEmpty, find.text('لا توجد تغييرات للحفظ').evaluate().isEmpty), (true, true));
}

Future<void> _testBlockedPresetRevertToggleClearsDirty(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('hw', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': true,
          'replacesRegular': false,
        }),
      ],
    },
    initialDocs: _otherActiveInitialDocs(),
  );

  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام');
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const ValueKey('unsaved-bar-save')), findsOneWidget);

  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  expect(find.byKey(const ValueKey('unsaved-bar-save')), findsNothing);
}

Future<void> _testBlockedPresetActivatingInactiveSeasonStaysDirtyAndRetries(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 12, 1, 9);
  final t2 = DateTime.utc(2027, 12, 1, 10);
  final t3 = DateTime.utc(2027, 12, 1, 11);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('kh', {
          'key': 'kiahk',
          'nameAr': 'شهر كيهك',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': false,
          'replacesRegular': false,
          'updatedAt': t1,
        }),
      ],
    },
    initialDocs: _otherActiveInitialDocs(),
  )..stampSequence = [t2, t3];

  await _openExistingSeasonWorkspace(tester, repo, 'شهر كيهك');
  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final firstBatch = repo.atomicBatches.single;
  expect((firstBatch.containsKey('settings/features'), firstBatch['seasons/kh']?['active']), (false, true));
  expect((find.byType(DocEditor).evaluate().length, find.byKey(const ValueKey('unsaved-bar-save')).evaluate().length), (1, 1));

  await repo.saveDoc('settings/features', {'seasonPreset': null});
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(2));
  final retryBatch = repo.atomicBatches.last;
  final staged = SeasonPreset.fromMap(retryBatch['settings/features']?['seasonPreset'])!;
  expect((retryBatch['seasons/kh']?.containsKey('active') ?? false, staged.seasonId), (false, 'kh'));
  expect(staged.options, containsAll([PresetOption.weddingOff, PresetOption.theme]));
  expect((find.byType(DocEditor).evaluate().isEmpty, find.text('لا توجد تغييرات للحفظ').evaluate().isEmpty), (true, true));
}

Future<void> _testBlockedFirstSaveNewSeasonRekeyPromptsMoveForSessionPrayer(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 4, 1, 10);
  final t2 = DateTime.utc(2027, 4, 1, 11);
  final repo = _AtomicBackend(
    initialDocs: _otherActiveInitialDocs(),
  )..stampSequence = [t1, t2];

  await _openNewSeasonWorkspace(tester, repo, locale: const Locale('en'));
  await _selectSeasonKey(tester, 'Kiahk');
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'شهر كيهك ٢٠٢٧');
  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('ws-opt-hideMeetings'));
  await _tapKey(tester, const Key('sp-add-btn'));
  final addedNameField = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-name-add_'),
  );
  await tester.ensureVisible(addedNameField);
  await tester.enterText(addedNameField, 'قداس صوم جديد');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final firstBatch = repo.atomicBatches.single;
  final seasonPath = firstBatch.keys.singleWhere((k) => k.startsWith('seasons/'));
  final prayerPath = firstBatch.keys.singleWhere((k) => k.startsWith('liturgies/sp_'));
  expect((firstBatch.containsKey('settings/features'), firstBatch[prayerPath]?['seasonKey']), (false, 'kiahk'));
  expect((find.byType(DocEditor).evaluate().length, find.byKey(const ValueKey('unsaved-bar-save')).evaluate().length), (1, 1));

  await repo.saveDoc('settings/features', {'seasonPreset': null});
  await tester.pumpAndSettle();
  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonKeyChange-move'));

  expect(repo.atomicBatches, hasLength(2));
  final retryBatch = repo.atomicBatches.last;
  final staged = SeasonPreset.fromMap(retryBatch['settings/features']?['seasonPreset'])!;
  expect((retryBatch[seasonPath]?['key'], retryBatch[prayerPath]?['seasonKey'], staged.seasonKey), ('apostles', 'apostles', 'apostles'));
  expect((staged.options.contains(PresetOption.hideMeetings), find.byType(DocEditor).evaluate().isEmpty), (true, true));
}

Future<void> _testBlockedActivationOnlyPdfPresetStaysDirtyAndRetries(WidgetTester tester) async {
  final t1 = DateTime.utc(2027, 6, 1, 9);
  final t2 = DateTime.utc(2027, 6, 1, 10);
  final t3 = DateTime.utc(2027, 6, 1, 11);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('f1', {
          'key': 'fast',
          'nameAr': 'صوم الرسل',
          'startsAt': _start,
          'endsAt': _start.add(const Duration(days: 2)),
          'active': false,
          'replacesRegular': false,
          'attachmentUrl': 'https://drive.google.com/file/d/fast/view',
          'updatedAt': t1,
        }),
      ],
    },
    initialDocs: _otherActiveInitialDocs(),
  )..stampSequence = [t2, t3];

  await _openExistingSeasonWorkspace(tester, repo, 'صوم الرسل');
  await _tapKey(tester, const ValueKey('field-active'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final firstBatch = repo.atomicBatches.single;
  expect((firstBatch.containsKey('settings/features'), firstBatch['seasons/f1']?['active']), (false, true));
  expect((find.byType(DocEditor).evaluate().length, find.byKey(const ValueKey('unsaved-bar-save')).evaluate().length), (1, 1));

  await repo.saveDoc('settings/features', {'seasonPreset': null});
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(2));
  final retryBatch = repo.atomicBatches.last;
  final staged = SeasonPreset.fromMap(retryBatch['settings/features']?['seasonPreset'])!;
  expect((retryBatch['seasons/f1']?.containsKey('active') ?? false, staged.seasonId, staged.options.contains(PresetOption.pdf)), (false, 'f1', true));
  expect((find.byType(DocEditor).evaluate().isEmpty, find.text('لا توجد تغييرات للحفظ').evaluate().isEmpty), (true, true));
}

void _registerRekeyKeepRebindTests() {
  group('Season Workspace rekey-keep rebinding', () {
    testWidgets('Scenario A1: replacing rekey-keep recovers via Apply template', _testRekeyKeepReplacingApplyTemplate);
    testWidgets('Scenario A2: replacing rekey-keep recovers via Jump to program', _testRekeyKeepReplacingJumpAdd);
    testWidgets('Scenario B: non-replacing rekey-keep commits new prayer under destination key', _testRekeyKeepNonReplacingNewPrayer);
    testWidgets('rekey-keep zero-prayers dialog hides oldSeasonKey hidden prayers', _testRekeyKeepHidesOldHiddenCount);
    testWidgets('rekey-keep zero-prayers dialog unhides only destination hidden prayers', _testRekeyKeepUnhidesDestOnly);
    testWidgets('rekey-keep live-end and preview reflect destination staged prayers', _testRekeyKeepLiveEndAndPreview);
    testWidgets('reverting Season Type clears rekey-keep banner and restores old prayers', _testRekeyKeepRevertKeyRestoresOld);
    testWidgets('restoring local draft preserves rekey-keep binding and destination baseline', _testRekeyKeepDraftRestorePreservesBinding);
    testWidgets('changing destination key invalidates pending prayer removal undo', _testRekeyKeepUndoInvalidatedOnKeyChange);
    testWidgets('choosing Keep schedules draft persistence even after prior timer flush', _testRekeyKeepPersistsDraftAfterTimerFlushBeforeKeep);
    testWidgets('reselecting original Season Type preserves staged unsaved prayers', _testRekeyKeepRevertKeyPreservesStagedPrayers);
  });
}

Future<void> _addAndNameSeasonPrayer(WidgetTester tester, String name) async {
  await _tapKey(tester, const Key('sp-add-btn'));
  final field = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-name-add_'),
  ).last;
  await tester.ensureVisible(field);
  await tester.enterText(field, name);
  await tester.pumpAndSettle();
}

Future<void> _testRekeyKeepReplacingApplyTemplate(WidgetTester tester) async {
  final satStart = DateTime.utc(2027, 5, 1, 4);
  final sunEnd = DateTime.utc(2027, 5, 2, 20);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': satStart, 'endsAt': sunEnd, 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Kiahk');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  await _tapKey(tester, const Key('seasonZeroPrayersApplyTemplate'));
  expect(find.byKey(const Key('sp-rekey-keep-banner')), findsOneWidget);

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  final created = batch.keys.where((k) => k.startsWith('liturgies/sp_s1_')).toList();
  expect((batch['seasons/s1']?['key'], batch.containsKey('liturgies/l1'), created.isNotEmpty), ('kiahk', false, true));
  expect(created.every((k) => batch[k]?['seasonKey'] == 'kiahk'), isTrue);
}

Future<void> _testRekeyKeepReplacingJumpAdd(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);

  await _tapKey(tester, const Key('seasonZeroPrayersJumpProgram'));
  expect(find.byKey(const Key('sp-rekey-keep-banner')), findsOneWidget);
  await _addAndNameSeasonPrayer(tester, 'قداس صوم الرسل');

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  final created = batch.keys.where((k) => k.startsWith('liturgies/sp_s1_')).single;
  expect((batch['seasons/s1']?['key'], batch.containsKey('liturgies/l1')), ('apostles', false));
  expect((batch[created]?['seasonKey'], batch[created]?['nameAr']), ('apostles', 'قداس صوم الرسل'));
}

Future<void> _testRekeyKeepNonReplacingNewPrayer(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast', 'nameAr': 'صوم',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': false,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'قداس الصوم', 'seasonKey': 'fast', 'weekday': 1, 'start': '08:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صوم', fields: def.fields, def: def, docId: 's1',
      data: repo.collections['seasons']!.single.data, linkedServices: repo.collections['liturgies']!,
      repo: repo, features: FeatureSettings.fromMap(repo.docs['settings/features']),
      now: () => _before, popOnSave: false, onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await _selectSeasonKey(tester, 'Kiahk');
  await _addAndNameSeasonPrayer(tester, 'تسبحة كيهك');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  final created = batch.keys.where((k) => k.startsWith('liturgies/sp_s1_')).single;
  expect((batch['seasons/s1']?['key'], batch.containsKey('liturgies/l1')), ('kiahk', false));
  expect((batch[created]?['seasonKey'], batch[created]?['nameAr']), ('kiahk', 'تسبحة كيهك'));
  expect((find.byKey(const Key('sp-row-doc_l1')).evaluate().isEmpty, find.byKey(const Key('sp-rekey-keep-banner')).evaluate().isEmpty), (true, true));
}

Future<void> _testRekeyKeepHidesOldHiddenCount(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مخفية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': false}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(find.byKey(const Key('seasonZeroPrayersBlockedDialog')), findsOneWidget);
  expect(find.byKey(const Key('seasonZeroPrayersUnhide')), findsNothing);
  expect(repo.atomicBatches, isEmpty);
}

Future<void> _testRekeyKeepUnhidesDestOnly(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l_old1', {'nameAr': 'بصخة مخفية ١', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': false}),
        AdminDoc('l_old2', {'nameAr': 'بصخة مخفية ٢', 'seasonKey': 'holy_week', 'weekday': 2, 'start': '18:00', 'visible': false}),
        AdminDoc('l_dest', {'nameAr': 'قداس الرسل المخفي', 'seasonKey': 'apostles', 'weekday': 1, 'start': '08:00', 'visible': false}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  final unhideBtn = find.byKey(const Key('seasonZeroPrayersUnhide'));
  expect((unhideBtn.evaluate().length, find.descendant(of: unhideBtn, matching: find.textContaining('1')).evaluate().length), (1, 1));
  await _tapKey(tester, const Key('seasonZeroPrayersUnhide'));

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  expect((batch.containsKey('liturgies/l_old1'), batch.containsKey('liturgies/l_old2')), (false, false));
  expect((batch['liturgies/l_dest']?['seasonKey'], batch['liturgies/l_dest']?['visible']), ('apostles', true));
}

Future<void> _testRekeyKeepLiveEndAndPreview(WidgetTester tester) async {
  final duringDay = DateTime.utc(2027, 4, 26, 8); // Monday (weekday 1)
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast', 'nameAr': 'صوم',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'قداس الصوم', 'seasonKey': 'fast', 'weekday': 1, 'start': '07:00', 'end': '09:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'صوم', locale: const Locale('en'), now: duringDay);

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  await _tapKey(tester, const Key('seasonZeroPrayersJumpProgram'));

  expect(tester.widget<SeasonBehaviorPanel>(find.byType(SeasonBehaviorPanel)).config.linkedServiceCount, 0);
  await _addAndNameSeasonPrayer(tester, 'عشية الرسل');
  final endField = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-end-add_'),
  ).last;
  await tester.ensureVisible(endField);
  await tester.enterText(endField, '20:00');
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/apostles-rebind');
  await tester.pumpAndSettle();

  expect(tester.widget<SeasonBehaviorPanel>(find.byType(SeasonBehaviorPanel)).config.linkedServiceCount, 1);
  await _tapKey(tester, const Key('ws-visitor-preview'));
  expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
  expect((find.textContaining('عشية الرسل').evaluate().isNotEmpty, find.textContaining('قداس الصوم').evaluate().isEmpty), (true, true));
  Navigator.of(tester.element(find.byType(ScheduleDatePreviewSheet))).pop();
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  final batch = repo.atomicBatches.single;
  final preset = SeasonPreset.fromMap(batch['settings/features']!['seasonPreset'])!;
  final expectedLiveEnd = presetLiveEnd(
    season: Season.fromMap('s1', {...repo.collections['seasons']!.single.data, 'key': 'apostles'}),
    liturgies: [Liturgy.fromMap('new1', {'nameAr': 'عشية الرسل', 'seasonKey': 'apostles', 'date': CairoTime.at(2027, 4, 25), 'start': '18:00', 'end': '20:00', 'visible': true})],
    now: duringDay,
  );
  expect((batch.containsKey('liturgies/l1'), preset.stagedLiveEndsAt), (false, expectedLiveEnd));
}

Future<void> _testRekeyKeepRevertKeyRestoresOld(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('ar'));

  await _selectSeasonKey(tester, 'صوم الرسل');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  await _tapKey(tester, const Key('seasonZeroPrayersBlockedClose'));

  final banner = find.byKey(const Key('sp-rekey-keep-banner'));
  expect((banner.evaluate().length, find.byKey(const Key('sp-row-doc_l1')).evaluate().length), (1, 0));
  expect(find.descendant(of: banner, matching: find.textContaining('أسبوع الآلام')), findsOneWidget);
  await _selectSeasonKey(tester, 'أسبوع الآلام');

  expect((find.byKey(const Key('sp-rekey-keep-banner')).evaluate().length, find.byKey(const Key('sp-row-doc_l1')).evaluate().length), (0, 1));
  expect((tester.widget<SeasonBehaviorPanel>(find.byType(SeasonBehaviorPanel)).config.linkedServiceCount, repo.atomicBatches.isEmpty), (1, true));
}

class _MemDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> _m = {};
  @override
  String? getItem(String key) => _m[key];
  @override
  void setItem(String key, String value) => _m[key] = value;
  @override
  void removeItem(String key) => _m.remove(key);
  @override
  List<String> keys() => _m.keys.toList();
}

({_AtomicBackend repo, Widget Function(Key) buildEditor}) _rekeyKeepDraftFixture(WidgetTester tester) {
  tester.view.physicalSize = const Size(1366, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final store = AdminDraftStore(storage: _MemDraftStorage());
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l_old', {'nameAr': 'بصخة قديمة', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
        AdminDoc('l_dest', {'nameAr': 'قداس الرسل المخفي', 'seasonKey': 'apostles', 'weekday': 1, 'start': '08:00', 'visible': false}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  final def = collectionById('seasons')!;
  Widget buildEditor(Key key) => adminTestApp(
        DocEditor(
          key: key, title: 'أسبوع الآلام', fields: def.fields, def: def, docId: 's1',
          data: repo.collections['seasons']!.single.data, linkedServices: repo.collections['liturgies']!,
          repo: repo, features: FeatureSettings.fromMap(repo.docs['settings/features']),
          draftStore: store, draftUid: 'u1', now: () => _before, popOnSave: false, onSave: (_) async {},
        ),
        locale: const Locale('en'),
      );
  return (repo: repo, buildEditor: buildEditor);
}

Future<void> _testRekeyKeepDraftRestorePreservesBinding(WidgetTester tester) async {
  final fix = _rekeyKeepDraftFixture(tester);
  await tester.pumpWidget(fix.buildEditor(const ValueKey('e1')));
  await tester.pumpAndSettle();
  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  await _tapKey(tester, const Key('seasonZeroPrayersUnhide'));
  await tester.pump(const Duration(seconds: 2));

  await tester.pumpWidget(fix.buildEditor(const ValueKey('e2')));
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('draft-restore-btn'));
  expect(find.byKey(const Key('sp-rekey-keep-banner')), findsOneWidget);

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));

  final batch = fix.repo.atomicBatches.single;
  expect((batch['seasons/s1']?['key'], batch.containsKey('liturgies/l_old')), ('apostles', false));
  expect((batch['liturgies/l_dest']?['seasonKey'], batch['liturgies/l_dest']?['visible']), ('apostles', true));
}

Future<void> _testRekeyKeepUndoInvalidatedOnKeyChange(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l_old', {'nameAr': 'بصخة قديمة', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
        AdminDoc('l_b', {'nameAr': 'قداس الرسل', 'seasonKey': 'apostles', 'weekday': 1, 'start': '08:00', 'visible': false}),
        AdminDoc('l_c', {'nameAr': 'تسبحة كيهك', 'seasonKey': 'kiahk', 'weekday': 2, 'start': '20:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  await _tapKey(tester, const Key('seasonZeroPrayersBlockedClose'));

  await _tapKey(tester, const Key('sp-del-0'));
  expect(find.byType(SnackBarAction), findsOneWidget);

  await _selectSeasonKey(tester, 'Kiahk');
  expect((find.byType(SnackBarAction).evaluate().length, find.byKey(const Key('sp-row-doc_l_b')).evaluate().length), (0, 0));
  expect(find.byKey(const Key('sp-row-doc_l_c')), findsOneWidget);
}

Future<void> _testRekeyKeepPersistsDraftAfterTimerFlushBeforeKeep(WidgetTester tester) async {
  final fix = _rekeyKeepDraftFixture(tester);
  await tester.pumpWidget(fix.buildEditor(const ValueKey('e1')));
  await tester.pumpAndSettle();
  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await tester.pump(const Duration(seconds: 2));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  await _tapKey(tester, const Key('seasonZeroPrayersBlockedClose'));
  await tester.pump(const Duration(seconds: 2));

  await tester.pumpWidget(fix.buildEditor(const ValueKey('e2')));
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('draft-restore-btn'));
  expect((find.byKey(const Key('sp-rekey-keep-banner')).evaluate().length, find.byKey(const Key('sp-row-doc_l_dest')).evaluate().length), (1, 1));
  expect(find.byKey(const Key('sp-row-doc_l_old')), findsNothing);
}

Future<void> _testRekeyKeepRevertKeyPreservesStagedPrayers(WidgetTester tester) async {
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week', 'nameAr': 'أسبوع الآلام',
          'startsAt': _start, 'endsAt': _start.add(const Duration(days: 2)), 'active': true, 'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'بصخة مسائية', 'seasonKey': 'holy_week', 'weekday': 1, 'start': '18:00', 'visible': true}),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('en'));

  await _selectSeasonKey(tester, 'Apostles');
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  await _tapKey(tester, const Key('seasonKeyChange-keep'));
  await _tapKey(tester, const Key('seasonZeroPrayersJumpProgram'));
  await _addAndNameSeasonPrayer(tester, 'صلاة مضافة');

  await _selectSeasonKey(tester, 'Holy Week');
  expect((find.byKey(const Key('sp-rekey-keep-banner')).evaluate().length, find.byKey(const Key('sp-row-doc_l1')).evaluate().length), (0, 1));
  expect((find.text('صلاة مضافة').evaluate().length, tester.widget<SeasonBehaviorPanel>(find.byType(SeasonBehaviorPanel)).config.linkedServiceCount), (1, 2));
}

Future<void> _testSampleSuppressionInPreviewAndLiveEnd(WidgetTester tester) async {
  final satStart = CairoTime.at(2027, 4, 24);
  final tueEnd = CairoTime.at(2027, 4, 27);
  final duringDay = CairoTime.at(2027, 4, 24, 12 * 60);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': satStart,
          'endsAt': tueEnd,
          'active': true,
          'replacesRegular': true,
        }),
      ],
      'liturgies': [
        AdminDoc('s_sample', {
          'nameAr': 'بصخة تجريبية متأخرة',
          'seasonKey': 'holy_week',
          'weekday': 6,
          'start': '20:00',
          'end': '23:00',
          'visible': true,
          'sample': true,
        }),
        AdminDoc('l_real', {
          'nameAr': 'قداس حقيقي',
          'seasonKey': 'holy_week',
          'date': satStart,
          'start': '18:00',
          'end': '20:00',
          'visible': true,
        }),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('ar'), now: duringDay);
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtu.be/hw-live');
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('ws-visitor-preview'));
  final previewSheet = find.byType(ScheduleDatePreviewSheet);
  expect(
    (
      previewSheet.evaluate().length,
      find.descendant(of: previewSheet, matching: find.textContaining('قداس حقيقي')).evaluate().isNotEmpty,
      find.descendant(of: previewSheet, matching: find.textContaining('بصخة تجريبية متأخرة')).evaluate().isEmpty,
    ),
    (1, true, true),
  );
  Navigator.of(tester.element(previewSheet)).pop();
  await tester.pumpAndSettle();

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  final preset = SeasonPreset.fromMap(repo.atomicBatches.single['settings/features']!['seasonPreset'])!;
  final expectedLiveEnd = presetLiveEnd(
    season: Season.fromMap('s1', repo.collections['seasons']!.single.data),
    liturgies: [Liturgy.fromMap('l_real', repo.collections['liturgies']![1].data)],
    now: duringDay,
  );
  expect(preset.stagedLiveEndsAt, expectedLiveEnd);
}

Future<void> _testSampleOnlySeasonVisibleInPreview(WidgetTester tester) async {
  final satStart = CairoTime.at(2027, 4, 24);
  final tueEnd = CairoTime.at(2027, 4, 27);
  final duringDay = CairoTime.at(2027, 4, 24, 12 * 60);
  final repo = _AtomicBackend(
    initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'holy_week',
          'nameAr': 'أسبوع الآلام',
          'startsAt': satStart,
          'endsAt': tueEnd,
          'active': false,
          'replacesRegular': false,
        }),
      ],
      'liturgies': [
        AdminDoc('s_sample', {
          'nameAr': 'بصخة تجريبية فقط',
          'seasonKey': 'holy_week',
          'weekday': 6,
          'start': '18:00',
          'end': '20:00',
          'visible': true,
          'sample': true,
        }),
      ],
    },
    initialDocs: const {'settings/features': {'theme': 'goldenHour'}},
  );
  await _openExistingSeasonWorkspace(tester, repo, 'أسبوع الآلام', locale: const Locale('ar'), now: duringDay);
  await _tapKey(tester, const Key('ws-visitor-preview'));
  final previewSheet = find.byType(ScheduleDatePreviewSheet);
  expect(
    (
      previewSheet.evaluate().length,
      find.descendant(of: previewSheet, matching: find.textContaining('بصخة تجريبية فقط')).evaluate().isNotEmpty,
    ),
    (1, true),
  );
}
