import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_season_strings.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

class _SeasonRevertBackend extends TestAdminBackend {
  final Map<String, AdminRevision> revisions;
  final StreamController<AdminDoc?> _featuresCtrl = StreamController<AdminDoc?>.broadcast();
  bool staleDoc = false;
  Map<String, dynamic>? concurrentFeaturesAfterPlan;

  _SeasonRevertBackend({super.initialDocs, required this.revisions});

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    if (path != 'settings/features') return super.watchDoc(path);
    scheduleMicrotask(() {
      if (!_featuresCtrl.isClosed) {
        final cur = docs[path];
        _featuresCtrl.add(cur == null ? null : AdminDoc('features', Map<String, dynamic>.from(cur)));
      }
    });
    return _featuresCtrl.stream;
  }

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions[revisionDocId(collection, docId)];

  @override
  Future<AdminRevision?> saveRevision(AdminRevision revision, {DateTime? expectedDocUpdatedAt}) async {
    revisions[revision.id] = revision;
    return revision;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    final docId = id ?? 'new';
    final path = '$collection/$docId';
    if (staleDoc) throw StaleDocumentException(path);
    docs[path] = applyRevisionWriteChunk(docs[path] ?? const {}, data);
    return docId;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    docs[path] = applyRevisionWriteChunk(docs[path] ?? const {}, data);
    if (path == 'settings/features' && concurrentFeaturesAfterPlan != null) {
      final newer = Map<String, dynamic>.from(concurrentFeaturesAfterPlan!);
      concurrentFeaturesAfterPlan = null;
      docs[path] = newer;
      _featuresCtrl.add(AdminDoc('features', newer));
      await Future<void>.microtask(() {});
    }
  }

  void dispose() => _featuresCtrl.close();
}

class _RevertFixture {
  final _SeasonRevertBackend repo;
  final FeatureSettings features;
  const _RevertFixture({required this.repo, required this.features});
}

final _seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
final _t0 = DateTime.utc(2026, 12, 1, 8, 0);
final _s0 = DateTime.utc(2026, 12, 1, 8, 5);
final _now = DateTime.utc(2027, 4, 26, 12, 0);
final _start = DateTime.utc(2027, 4, 25, 4, 0);
final _end = DateTime.utc(2027, 5, 1, 22, 0);

_RevertFixture _buildFixture({
  required SeasonPreset preset,
  Map<String, dynamic> extraFeatures = const {},
  Map<String, dynamic> previous = const {'active': false},
}) {
  final featuresMap = <String, dynamic>{...extraFeatures, 'seasonPreset': preset.toMap()};
  final repo = _SeasonRevertBackend(
    initialDocs: {
      'seasons/hw': {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'startsAt': _start,
        'endsAt': _end,
        'active': true,
        'replacesRegular': true,
        'updatedAt': _t0,
      },
      'settings/features': Map<String, dynamic>.from(featuresMap),
    },
    revisions: {
      'seasons__hw': AdminRevision(
        collection: 'seasons',
        docId: 'hw',
        docPath: 'seasons/hw',
        previous: previous,
        savedAt: _s0,
        savedBy: 'secretary@church.org',
      ),
    },
  );
  return _RevertFixture(repo: repo, features: FeatureSettings.fromMap(featuresMap));
}

Widget _rtlAdminApp(Widget child) {
  registerAdminStrings();
  return MaterialApp(
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Directionality(textDirection: TextDirection.rtl, child: child),
  );
}

Future<void> _pumpSeasonEditor(WidgetTester tester, _RevertFixture fx) async {
  addTearDown(fx.repo.dispose);
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _rtlAdminApp(
      DocEditor(
        title: 'تعديل موسم',
        def: _seasonsDef,
        fields: _seasonsDef.fields,
        docId: 'hw',
        data: fx.repo.docs['seasons/hw'],
        repo: fx.repo,
        features: fx.features,
        now: () => _now,
        popOnSave: false,
        onSave: (data) async => fx.repo.save('seasons', 'hw', data),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openRevertDialog(WidgetTester tester) async {
  final btn = find.byKey(const Key('editor-revert-last-save'));
  await tester.ensureVisible(btn);
  await tester.tap(btn);
  await tester.pumpAndSettle();
}

Future<void> _confirmRevert(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();
}

Future<void> _testStagedRevertToInactive(WidgetTester tester) async {
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.live],
      isStaged: true,
      stagedLiveUrl: 'https://youtube.com/live/hw',
      stagedLiveEndsAt: _end,
    ),
  );
  await _pumpSeasonEditor(tester, fx);
  expect(find.text(adminSeasonStrings['presetActiveTag']![0]), findsOneWidget);

  await _openRevertDialog(tester);
  expect(find.textContaining(adminSeasonStrings['revertSeasonPresetClearNote']![0]), findsOneWidget);

  await _confirmRevert(tester);
  expect(
    (
      fx.repo.docs['seasons/hw']!['active'],
      fx.repo.docs['settings/features']!['seasonPreset'],
      find.text(adminSeasonStrings['presetActiveTag']![0]).evaluate().length,
      find.text(adminSeasonStrings['wsDraftOnlyNotice']![0]).evaluate().length,
    ),
    (false, null, 0, 1),
  );
}

Future<void> _testLegacyRevertToInactive(WidgetTester tester) async {
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.theme],
      previous: const {
        PresetPrev.meetings: true,
        PresetPrev.weddingBookingOff: false,
        PresetPrev.theme: 'goldenHour',
      },
      isStaged: false,
    ),
    extraFeatures: {
      'sections': {Sections.meetings: false},
      'weddingBookingOff': true,
      'theme': 'holyWeek',
    },
  );
  await _pumpSeasonEditor(tester, fx);
  await _openRevertDialog(tester);
  await _confirmRevert(tester);

  final saved = fx.repo.docs['settings/features']!;
  expect(
    (
      saved['seasonPreset'],
      (saved['sections'] as Map)[Sections.meetings],
      saved['weddingBookingOff'],
      saved['theme'],
    ),
    (null, true, false, 'goldenHour'),
  );
}

Future<void> _testActiveDatesResync(WidgetTester tester) async {
  final futureStart = DateTime.utc(2027, 4, 28, 4, 0);
  final shorterEnd = DateTime.utc(2027, 4, 30, 22, 0);
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.live],
      isStaged: true,
      stagedLiveUrl: 'https://youtube.com/live/hw',
      stagedLiveEndsAt: _end,
    ),
    previous: {'startsAt': futureStart, 'endsAt': shorterEnd},
  );
  await _pumpSeasonEditor(tester, fx);
  expect(find.text(adminSeasonStrings['presetActiveTag']![0]), findsOneWidget);

  await _openRevertDialog(tester);
  expect(find.textContaining(adminSeasonStrings['revertSeasonPresetSyncNote']![0]), findsOneWidget);

  await _confirmRevert(tester);
  final synced = SeasonPreset.fromMap(fx.repo.docs['settings/features']!['seasonPreset'])!;
  expect(
    (
      synced.startsAt,
      synced.endsAt,
      synced.stagedLiveEndsAt,
      find.text(adminSeasonStrings['presetStagedTag']![0]).evaluate().length,
    ),
    (futureStart, shorterEnd, shorterEnd, 1),
  );
}

Future<void> _testOtherSeasonPresetUntouched(WidgetTester tester) async {
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'other-season',
      seasonKey: 'pascha',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings],
      isStaged: true,
    ),
  );
  await _pumpSeasonEditor(tester, fx);
  await _openRevertDialog(tester);
  expect(
    (
      find.textContaining(adminSeasonStrings['revertSeasonPresetClearNote']![0]).evaluate().length,
      find.textContaining(adminSeasonStrings['revertSeasonPresetSyncNote']![0]).evaluate().length,
    ),
    (0, 0),
  );

  await _confirmRevert(tester);
  final preserved = SeasonPreset.fromMap(fx.repo.docs['settings/features']!['seasonPreset'])!;
  expect(
    (fx.repo.docs['seasons/hw']!['active'], preserved.seasonId, preserved.options.single),
    (false, 'other-season', PresetOption.hideMeetings),
  );
}

Future<void> _testStaleRevertNoChange(WidgetTester tester) async {
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings],
      isStaged: true,
    ),
  );
  await _pumpSeasonEditor(tester, fx);
  fx.repo.staleDoc = true;

  await _openRevertDialog(tester);
  await _confirmRevert(tester);

  expect(
    (
      fx.repo.docs['seasons/hw']!['active'],
      SeasonPreset.fromMap(fx.repo.docs['settings/features']!['seasonPreset'])?.seasonId,
      find.text(adminSeasonStrings['presetActiveTag']![0]).evaluate().length,
    ),
    (true, 'hw', 1),
  );
}

Future<void> _testPostPlanFeaturesPreserved(WidgetTester tester) async {
  final shorterEnd = DateTime.utc(2027, 4, 30, 22, 0);
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.replaceRegular, PresetOption.live],
      isStaged: true,
      stagedLiveUrl: 'https://youtube.com/live/old',
      stagedLiveEndsAt: _end,
    ),
    previous: {'endsAt': shorterEnd},
  );
  fx.repo.concurrentFeaturesAfterPlan = {
    'seasonPreset': SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: shorterEnd,
      options: const [PresetOption.replaceRegular, PresetOption.live],
      isStaged: true,
      stagedLiveUrl: 'https://youtube.com/live/newer-admin',
      stagedLiveEndsAt: shorterEnd,
    ).toMap(),
  };
  await _pumpSeasonEditor(tester, fx);
  await _openRevertDialog(tester);
  await _confirmRevert(tester);

  final liveField = tester.widget<TextField>(find.byKey(const Key('ws-live-url')));
  expect(liveField.controller?.text, 'https://youtube.com/live/newer-admin');
}

Future<void> _testLegacyKeyChangeSyncsTheme(WidgetTester tester) async {
  final fx = _buildFixture(
    preset: SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings, PresetOption.theme],
      previous: const {PresetPrev.meetings: true, PresetPrev.theme: 'goldenHour'},
      isStaged: false,
    ),
    extraFeatures: {
      'sections': {Sections.meetings: false},
      'theme': 'holyWeek',
    },
    previous: {'key': 'pascha'},
  );
  await _pumpSeasonEditor(tester, fx);
  await _openRevertDialog(tester);
  await _confirmRevert(tester);

  final saved = fx.repo.docs['settings/features']!;
  final synced = SeasonPreset.fromMap(saved['seasonPreset'])!;
  expect((saved['theme'], synced.seasonKey, synced.has(PresetOption.theme)), ('resurrection', 'pascha', true));
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  testWidgets(
    'reverting active season with staged preset to inactive clears preset and reloads draft synchronously',
    _testStagedRevertToInactive,
  );
  testWidgets(
    'reverting active season with legacy preset to inactive restores legacy feature switches',
    _testLegacyRevertToInactive,
  );
  testWidgets(
    'reverting active season dates resyncs preset window, pulls in live end, and updates phase chip',
    _testActiveDatesResync,
  );
  testWidgets(
    'reverting season while another season owns seasonPreset leaves settings/features untouched',
    _testOtherSeasonPresetUntouched,
  );
  testWidgets(
    'stale revert leaves both seasons/{id} and settings/features unchanged',
    _testStaleRevertNoChange,
  );
  testWidgets(
    'feature snapshot arriving after revert transaction plan is preserved over committed snapshot',
    _testPostPlanFeaturesPreserved,
  );
  testWidgets(
    'reverting active legacy season key updates stored theme when not manually overridden',
    _testLegacyKeyChangeSyncsTheme,
  );
}
