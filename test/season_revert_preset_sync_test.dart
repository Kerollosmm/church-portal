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

class _SeasonRevertBackend extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs = {};
  final Map<String, AdminRevision> revisions = {};
  final Map<String, StreamController<AdminDoc?>> _docStreams = {};
  bool suppressFeaturesStreamAfterWrite = false;
  int _seq = 0;

  _SeasonRevertBackend({
    required Map<String, Map<String, dynamic>> initialDocs,
    required Map<String, AdminRevision> initialRevisions,
  }) {
    for (final e in initialDocs.entries) {
      docs[e.key] = Map<String, dynamic>.from(e.value);
    }
    revisions.addAll(initialRevisions);
  }

  @override
  String get actor => 'secretary@church.org';

  DateTime _nextStamp() => DateTime.utc(2026, 12, 1, 10, 0, ++_seq);

  void _emitDoc(String path) {
    final c = _docStreams[path];
    if (c == null || c.isClosed) return;
    final d = docs[path];
    c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
  }

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _docStreams.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() => _emitDoc(path));
    return c.stream;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    final docId = (id == null || id.isEmpty) ? 'new-${++_seq}' : id;
    final path = '$collection/$docId';
    docs[path] = applyRevisionWriteChunk(docs[path] ?? const {}, data)
      ..['updatedAt'] = _nextStamp()
      ..['updatedBy'] = actor;
    _emitDoc(path);
    return docId;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    docs[path] = applyRevisionWriteChunk(docs[path] ?? const {}, data)
      ..['updatedAt'] = _nextStamp()
      ..['updatedBy'] = actor;
    if (!(suppressFeaturesStreamAfterWrite && path == 'settings/features')) {
      _emitDoc(path);
    }
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}

  @override
  Future<void> delete(String collection, String id) async {}

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}

  @override
  Future<void> removeAdmin(String uid) async {}

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions[revisionDocId(collection, docId)];

  @override
  Future<AdminRevision?> saveRevision(AdminRevision revision, {DateTime? expectedDocUpdatedAt}) async {
    final saved = AdminRevision(
      collection: revision.collection,
      docId: revision.docId,
      docPath: revision.docPath,
      previous: revision.previous,
      removedKeys: revision.removedKeys,
      savedAt: _nextStamp(),
      savedBy: actor,
    );
    revisions[revision.id] = saved;
    return saved;
  }

  @override
  Future<void> deleteRevision(String collection, String docId) async {
    revisions.remove(revisionDocId(collection, docId));
  }

  @override
  Future<RevertResult> revertWithRevision({
    required AdminRevision revision,
    required List<Map<String, dynamic>> docWriteChunks,
    required Map<String, dynamic> currentDocData,
    required DateTime? expectedDocUpdatedAt,
    required DateTime? expectedRevSavedAt,
    required AdminRevision? Function(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) buildSwappedRevision,
    RevertExtraPlan? extraPlan,
  }) async {
    final curDoc = docs[revision.docPath];
    if (isStaleDoc(curDoc, expectedExists: true, expectedUpdatedAt: expectedDocUpdatedAt)) {
      throw StaleDocumentException(revision.docPath);
    }
    final curRev = revisions[revision.id];
    if (curRev == null || !sameTimestamp(curRev.savedAt, expectedRevSavedAt)) {
      throw StaleDocumentException('$adminRevisionsCollection/${revision.id}');
    }
    final preRevertDoc = Map<String, dynamic>.from(curDoc!);
    var projectedDoc = Map<String, dynamic>.from(preRevertDoc);
    for (final chunk in docWriteChunks) {
      projectedDoc = applyRevisionWriteChunk(projectedDoc, chunk);
    }
    Map<String, Map<String, dynamic>> extraWrites = const {};
    if (extraPlan != null) {
      final extraDocs = <String, Map<String, dynamic>?>{
        for (final path in extraPlan.readPaths)
          path: docs[path] == null ? null : Map<String, dynamic>.from(docs[path]!),
      };
      extraWrites = extraPlan.buildWrites(Map<String, dynamic>.from(projectedDoc), extraDocs);
    }
    for (final chunk in docWriteChunks) {
      await save(revision.collection, revision.docId, chunk);
    }
    for (final e in extraWrites.entries) {
      if (e.value.isNotEmpty) await saveDoc(e.key, e.value);
    }
    final swapped = buildSwappedRevision(preRevertDoc, curRev);
    final savedRev = swapped != null ? await saveRevision(swapped) : null;
    if (swapped == null) await deleteRevision(revision.collection, revision.docId);
    final latestDoc = docs[revision.docPath]!;
    return (
      docData: Map<String, dynamic>.from(latestDoc),
      updatedAt: latestDoc['updatedAt'] as DateTime?,
      swappedRevision: savedRev,
    );
  }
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

final _seasonsDef = adminCollections.firstWhere((c) => c.name == 'seasons');
final _t0 = DateTime.utc(2026, 12, 1, 8, 0);
final _s0 = DateTime.utc(2026, 12, 1, 8, 5);
final _now = DateTime.utc(2027, 4, 26, 12, 0);
final _start = DateTime.utc(2027, 4, 25, 4, 0);
final _end = DateTime.utc(2027, 5, 1, 22, 0);

Future<void> _pumpSeasonEditor(
  WidgetTester tester, {
  required _SeasonRevertBackend repo,
  required FeatureSettings features,
  DateTime? now,
}) async {
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _rtlAdminApp(
      DocEditor(
        title: 'تعديل موسم',
        def: _seasonsDef,
        fields: _seasonsDef.fields,
        docId: 'hw',
        data: repo.docs['seasons/hw'],
        repo: repo,
        features: features,
        now: () => now ?? _now,
        popOnSave: false,
        onSave: (data) async => repo.save('seasons', 'hw', data),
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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  testWidgets('reverting active season with staged preset to inactive clears preset and reloads draft synchronously',
      (tester) async {
    final presetMap = SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.live],
      isStaged: true,
      stagedLiveUrl: 'https://youtube.com/live/hw',
      stagedLiveEndsAt: _end,
    ).toMap();
    final featuresMap = <String, dynamic>{'seasonPreset': presetMap};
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
        'settings/features': featuresMap,
      },
      initialRevisions: {
        'seasons__hw': AdminRevision(
          collection: 'seasons',
          docId: 'hw',
          docPath: 'seasons/hw',
          previous: const {'active': false},
          savedAt: _s0,
          savedBy: 'secretary@church.org',
        ),
      },
    )..suppressFeaturesStreamAfterWrite = true;

    await _pumpSeasonEditor(tester, repo: repo, features: FeatureSettings.fromMap(featuresMap));
    expect(find.text(adminSeasonStrings['presetActiveTag']![0]), findsOneWidget);

    await _openRevertDialog(tester);
    expect(find.textContaining(adminSeasonStrings['revertSeasonPresetClearNote']![0]), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(repo.docs['seasons/hw']!['active'], isFalse);
    expect(repo.docs['settings/features']!['seasonPreset'], isNull);
    expect(find.text(adminSeasonStrings['presetActiveTag']![0]), findsNothing);
    expect(find.text(adminSeasonStrings['wsDraftOnlyNotice']![0]), findsOneWidget);
  });

  testWidgets('reverting active season with legacy preset to inactive restores legacy feature switches', (tester) async {
    final legacyMap = SeasonPreset(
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
    ).toMap();
    final featuresMap = <String, dynamic>{
      'sections': {Sections.meetings: false},
      'weddingBookingOff': true,
      'theme': 'holyWeek',
      'seasonPreset': legacyMap,
    };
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
        'settings/features': featuresMap,
      },
      initialRevisions: {
        'seasons__hw': AdminRevision(
          collection: 'seasons',
          docId: 'hw',
          docPath: 'seasons/hw',
          previous: const {'active': false},
          savedAt: _s0,
          savedBy: 'secretary@church.org',
        ),
      },
    );

    await _pumpSeasonEditor(tester, repo: repo, features: FeatureSettings.fromMap(featuresMap));
    await _openRevertDialog(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    final savedFeatures = repo.docs['settings/features']!;
    expect(savedFeatures['seasonPreset'], isNull);
    expect((savedFeatures['sections'] as Map)[Sections.meetings], isTrue);
    expect(savedFeatures['weddingBookingOff'], isFalse);
    expect(savedFeatures['theme'], 'goldenHour');
  });

  testWidgets('reverting active season dates resyncs preset window, pulls in live end, and updates phase chip',
      (tester) async {
    final futureStart = DateTime.utc(2027, 4, 28, 4, 0);
    final shorterEnd = DateTime.utc(2027, 4, 30, 22, 0);
    final presetMap = SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.live],
      isStaged: true,
      stagedLiveUrl: 'https://youtube.com/live/hw',
      stagedLiveEndsAt: _end,
    ).toMap();
    final featuresMap = <String, dynamic>{'seasonPreset': presetMap};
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
        'settings/features': featuresMap,
      },
      initialRevisions: {
        'seasons__hw': AdminRevision(
          collection: 'seasons',
          docId: 'hw',
          docPath: 'seasons/hw',
          previous: {'startsAt': futureStart, 'endsAt': shorterEnd},
          savedAt: _s0,
          savedBy: 'secretary@church.org',
        ),
      },
    )..suppressFeaturesStreamAfterWrite = true;

    await _pumpSeasonEditor(tester, repo: repo, features: FeatureSettings.fromMap(featuresMap));
    expect(find.text(adminSeasonStrings['presetActiveTag']![0]), findsOneWidget);

    await _openRevertDialog(tester);
    expect(find.textContaining(adminSeasonStrings['revertSeasonPresetSyncNote']![0]), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    final synced = SeasonPreset.fromMap(repo.docs['settings/features']!['seasonPreset'])!;
    expect(synced.startsAt, futureStart);
    expect(synced.endsAt, shorterEnd);
    expect(synced.stagedLiveEndsAt, shorterEnd);
    expect(find.text(adminSeasonStrings['presetStagedTag']![0]), findsOneWidget);
  });

  testWidgets('reverting season while another season owns seasonPreset leaves settings/features untouched',
      (tester) async {
    final otherPreset = SeasonPreset(
      seasonId: 'other-season',
      seasonKey: 'pascha',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings],
      isStaged: true,
    ).toMap();
    final featuresMap = <String, dynamic>{'seasonPreset': otherPreset};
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
        'settings/features': featuresMap,
      },
      initialRevisions: {
        'seasons__hw': AdminRevision(
          collection: 'seasons',
          docId: 'hw',
          docPath: 'seasons/hw',
          previous: const {'active': false},
          savedAt: _s0,
          savedBy: 'secretary@church.org',
        ),
      },
    );

    await _pumpSeasonEditor(tester, repo: repo, features: FeatureSettings.fromMap(featuresMap));
    await _openRevertDialog(tester);
    expect(find.textContaining(adminSeasonStrings['revertSeasonPresetClearNote']![0]), findsNothing);
    expect(find.textContaining(adminSeasonStrings['revertSeasonPresetSyncNote']![0]), findsNothing);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(repo.docs['seasons/hw']!['active'], isFalse);
    final preserved = SeasonPreset.fromMap(repo.docs['settings/features']!['seasonPreset'])!;
    expect(preserved.seasonId, 'other-season');
    expect(preserved.options, const [PresetOption.hideMeetings]);
  });

  testWidgets('stale revert leaves both seasons/{id} and settings/features unchanged', (tester) async {
    final presetMap = SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings],
      isStaged: true,
    ).toMap();
    final featuresMap = <String, dynamic>{'seasonPreset': presetMap};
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
        'settings/features': featuresMap,
      },
      initialRevisions: {
        'seasons__hw': AdminRevision(
          collection: 'seasons',
          docId: 'hw',
          docPath: 'seasons/hw',
          previous: const {'active': false},
          savedAt: _s0,
          savedBy: 'secretary@church.org',
        ),
      },
    );

    await _pumpSeasonEditor(tester, repo: repo, features: FeatureSettings.fromMap(featuresMap));
    // Simulate concurrent edit by another admin before confirm.
    repo.docs['seasons/hw']!['updatedAt'] = _t0.add(const Duration(minutes: 2));

    await _openRevertDialog(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(repo.docs['seasons/hw']!['active'], isTrue);
    expect(SeasonPreset.fromMap(repo.docs['settings/features']!['seasonPreset'])?.seasonId, 'hw');
    expect(find.text(adminSeasonStrings['presetActiveTag']![0]), findsOneWidget);
  });
}
