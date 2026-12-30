// PR-11.5 Task 1: payload-aware staged-live clearing for Today saves.
// Clearing routes through DocEditor (`transformSaveData`) before the diff,
// confirmation and revision capture, so consecutive saves never resurrect a
// cleared staged live copy and Revert restores `seasonPreset` too.
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _beforeStart = _start.subtract(const Duration(days: 1));

Map<String, dynamic> _storedDoc() => {
  'liveUrl': 'https://youtube.com/old',
  'liveEndsAt': _end,
  'seasonPreset': {
    'seasonId': 'hw',
    'seasonKey': 'holy_week',
    'appliedAt': _start.subtract(const Duration(days: 3)),
    'startsAt': _start,
    'endsAt': _end,
    'options': ['live', 'hideMeetings'],
    'previous': {'seasonActive': false},
    'staged': {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': _end},
  },
};

/// In-memory Today backend: merges like Firestore, records every payload
/// chunk DocEditor sends, and keeps the last-save revision in memory.
class _TodayBackend extends TestAdminBackend {
  _TodayBackend(Map<String, dynamic> doc) : super(initialDocs: {'settings/features': doc});

  AdminRevision? storedRevision;
  int _seq = 0;

  DateTime _stamp() => DateTime.utc(2027, 1, 1, 0, 0, ++_seq);

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    docSaves.add((path, Map<String, dynamic>.from(data)));
    docs[path] = {...?docs[path], ...data, 'updatedAt': _stamp(), 'updatedBy': actor};
  }

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    await saveDoc(path, data);
    return docs[path]!['updatedAt'] as DateTime?;
  }

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async => storedRevision;

  @override
  Future<AdminRevision?> saveRevision(AdminRevision revision, {DateTime? expectedDocUpdatedAt}) async {
    final saved = AdminRevision(
      collection: revision.collection,
      docId: revision.docId,
      docPath: revision.docPath,
      previous: deepCopyRevisionValue(revision.previous) as Map<String, dynamic>,
      removedKeys: List<String>.from(revision.removedKeys),
      ownerOnly: revision.ownerOnly,
      savedAt: _stamp(),
      savedBy: actor,
    );
    storedRevision = saved;
    return saved;
  }
}

Future<_TodayBackend> _pumpToday(
  WidgetTester tester, {
  Map<String, dynamic>? doc,
  Locale locale = const Locale('en'),
  Size size = const Size(1000, 2400),
  DateTime Function()? now,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _TodayBackend(doc ?? _storedDoc());
  await tester.pumpWidget(
    adminTestApp(
      ChurchInfoScreen(repo: repo, doc: todaySettingsDoc, now: now ?? () => _beforeStart),
      locale: locale,
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _saveLiveUrl(WidgetTester tester, String url) async {
  final field = find.byKey(const ValueKey('field-liveUrl'));
  await tester.ensureVisible(field);
  await tester.pump();
  await tester.enterText(field, url);
  await tester.pump();
  final save = find.byKey(const ValueKey('unsaved-bar-save'));
  await tester.ensureVisible(save);
  await tester.pump();
  await tester.tap(save);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('planClearStagedLive pruning', () {
    SeasonPreset preset({String url = 'https://youtu.be/staged', DateTime? end}) => SeasonPreset(
      seasonId: 'hw',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const ['live', 'hideMeetings'],
      isStaged: true,
      stagedLiveUrl: url,
      stagedLiveEndsAt: end ?? _end,
    );

    SeasonPreset cleared(SeasonPreset p, {required bool url, required bool end}) =>
        SeasonPreset.fromMap(planClearStagedLive(p, clearLiveUrl: url, clearLiveEndsAt: end)!.features['seasonPreset'])!;

    test('clearing both staged live fields prunes PresetOption.live only', () {
      final both = cleared(preset(), url: true, end: true);
      expect(both.stagedLiveUrl, '');
      expect(both.stagedLiveEndsAt, isNull);
      expect(both.options, ['hideMeetings']);
      expect(both.toMap()['staged'], <String, dynamic>{});
    });

    test('clearing only one staged field keeps PresetOption.live', () {
      final urlOnly = cleared(preset(), url: true, end: false);
      expect(urlOnly.options, contains('live'));
      expect(urlOnly.stagedLiveEndsAt, _end);
      final endOnly = cleared(preset(), url: false, end: true);
      expect(endOnly.options, contains('live'));
      expect(endOnly.stagedLiveUrl, 'https://youtu.be/staged');
    });

    test('clearing the last remaining staged field prunes PresetOption.live', () {
      final noEnd = cleared(
        SeasonPreset(seasonId: 'hw', options: const ['live'], isStaged: true, stagedLiveUrl: 'https://youtu.be/x'),
        url: true,
        end: false,
      );
      expect(noEnd.options, isEmpty, reason: 'no staged url and no staged end left');
      final noUrl = cleared(preset(url: ''), url: false, end: true);
      expect(noUrl.options, ['hideMeetings'], reason: 'the end was the last staged live value');
    });

    test('an untouched collected end (TZDateTime, same instant) is not an edit', () {
      final stored = _storedDoc();
      final saved = todaySaveWithStagedLiveCleared(
        {'liveUrl': 'https://youtube.com/new', 'liveEndsAt': CairoTime.at(2027, 5, 2, 60).toUtc()},
        stored,
        now: _start.subtract(const Duration(hours: 1)),
      );
      final savedPreset = SeasonPreset.fromMap(saved['seasonPreset'])!;
      expect(savedPreset.stagedLiveUrl, '');
      expect(savedPreset.stagedLiveEndsAt, _end, reason: 'same instant as the stored end: no clearing');
      expect(savedPreset.options, contains('live'));
    });

    test('phase-aware clearing: beforeStart and running clear, expired leaves seasonPreset untouched', () {
      final stored = _storedDoc();
      final beforeStart = _start.subtract(const Duration(hours: 2));
      final running = _start.add(const Duration(hours: 2));
      final expired = _end.add(const Duration(minutes: 1));

      final beforeSaved = todaySaveWithStagedLiveCleared({'liveUrl': 'https://youtube.com/b'}, stored, now: beforeStart);
      expect(SeasonPreset.fromMap(beforeSaved['seasonPreset'])!.stagedLiveUrl, '');

      final runningSaved = todaySaveWithStagedLiveCleared({'liveUrl': 'https://youtube.com/r'}, stored, now: running);
      expect(SeasonPreset.fromMap(runningSaved['seasonPreset'])!.stagedLiveUrl, '');

      final expiredSaved = todaySaveWithStagedLiveCleared({'liveUrl': 'https://youtube.com/e'}, stored, now: expired);
      expect(expiredSaved.containsKey('seasonPreset'), isFalse);
    });
  });

  group('revision payload', () {
    test('captures previous live fields and seasonPreset; the patch restores both', () {
      final stored = _storedDoc();
      final later = _end.add(const Duration(days: 1));
      final transformed = todaySaveWithStagedLiveCleared(
        {'liveUrl': 'https://youtube.com/new', 'liveEndsAt': later},
        stored,
        now: _beforeStart,
      );
      final after = {...stored, ...transformed};

      final afterPreset = SeasonPreset.fromMap(after['seasonPreset'])!;
      expect(afterPreset.stagedLiveUrl, '');
      expect(afterPreset.stagedLiveEndsAt, isNull);
      expect(afterPreset.options, ['hideMeetings'], reason: 'both staged live fields cleared: live option pruned');

      final rev = buildRevisionPayload('settings', 'features', stored, after)!;
      expect(rev.previous['liveUrl'], 'https://youtube.com/old');
      expect(rev.previous['liveEndsAt'], _end);
      expect((rev.previous['seasonPreset'] as Map)['staged'], {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': _end});

      final restored = applyRevisionPatch(after, rev);
      expect(restored['liveUrl'], 'https://youtube.com/old');
      expect(restored['liveEndsAt'], _end);
      final restoredPreset = SeasonPreset.fromMap(restored['seasonPreset'])!;
      expect(restoredPreset.stagedLiveUrl, 'https://youtu.be/staged');
      expect(restoredPreset.stagedLiveEndsAt, _end);
      expect(restoredPreset.options, contains('live'));
    });
  });

  group('ChurchInfoScreen / DocEditor Today saves', () {
    testWidgets('consecutive saves do not resurrect the cleared staged liveUrl', (tester) async {
      final repo = await _pumpToday(tester);
      expect(find.byKey(const Key('today-staged-live-banner')), findsOneWidget);

      await _saveLiveUrl(tester, 'https://youtube.com/new1');
      expect(repo.docSaves, hasLength(1));
      final first = repo.docSaves.single.$2;
      expect(first['liveUrl'], 'https://youtube.com/new1');
      final firstPreset = SeasonPreset.fromMap(first['seasonPreset'])!;
      expect(firstPreset.stagedLiveUrl, '', reason: 'the manual edit cleared the staged url in the same payload');
      expect(firstPreset.stagedLiveEndsAt, _end, reason: 'the untouched staged end stays');
      expect(firstPreset.options, contains('live'));

      await _saveLiveUrl(tester, 'https://youtube.com/new2');
      expect(repo.docSaves, hasLength(2));
      final second = repo.docSaves[1].$2;
      expect(second['liveUrl'], 'https://youtube.com/new2');
      expect(
        second.containsKey('seasonPreset'),
        isFalse,
        reason: '_shown advanced after the first save, so nothing staged is left to clear or resurrect',
      );

      final savedDoc = repo.docs['settings/features']!;
      expect(savedDoc['liveUrl'], 'https://youtube.com/new2');
      final savedPreset = SeasonPreset.fromMap(savedDoc['seasonPreset'])!;
      expect(savedPreset.stagedLiveUrl, '');
      expect(savedPreset.stagedLiveEndsAt, _end);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Revert after a Today save restores the live fields and seasonPreset', (tester) async {
      final repo = await _pumpToday(tester);
      await _saveLiveUrl(tester, 'https://youtube.com/new1');

      expect(repo.storedRevision?.previous['liveUrl'], 'https://youtube.com/old');
      expect(repo.storedRevision?.previous.containsKey('seasonPreset'), isTrue);

      final revert = find.byKey(const Key('editor-revert-last-save'));
      expect(revert, findsOneWidget);
      await tester.ensureVisible(revert);
      await tester.pump();
      await tester.tap(revert);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      final doc = repo.docs['settings/features']!;
      expect(doc['liveUrl'], 'https://youtube.com/old');
      expect(doc['liveEndsAt'], _end);
      final preset = SeasonPreset.fromMap(doc['seasonPreset'])!;
      expect(preset.stagedLiveUrl, 'https://youtu.be/staged', reason: 'Revert restores the staged copy too');
      expect(preset.stagedLiveEndsAt, _end);
      expect(preset.options, contains('live'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('compact staged-overlay banner renders at 320/400/1400px', (tester) async {
      for (final width in [320.0, 400.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final repo = _TodayBackend(_storedDoc());
        await tester.pumpWidget(
          adminTestApp(
            ChurchInfoScreen(
              key: ValueKey('today-$width'),
              repo: repo,
              doc: todaySettingsDoc,
              now: () => _beforeStart,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final banner = find.byKey(const Key('today-staged-live-banner'));
        expect(banner, findsOneWidget, reason: 'width $width');
        expect(
          find.descendant(of: banner, matching: find.textContaining('staged')),
          findsOneWidget,
          reason: 'width $width',
        );
        expect(tester.takeException(), isNull, reason: 'width $width');
      }
    });

    testWidgets('banner shows the Arabic staged copy at 320px RTL', (tester) async {
      await _pumpToday(tester, locale: const Locale('ar'), size: const Size(320, 2400));
      final banner = find.byKey(const Key('today-staged-live-banner'));
      expect(banner, findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('مُعلَّق')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no banner when the staged preset carries no live stream', (tester) async {
      final doc = _storedDoc();
      doc['seasonPreset'] = {
        ...doc['seasonPreset'] as Map<String, dynamic>,
        'staged': <String, dynamic>{},
      };
      await _pumpToday(tester, doc: doc);
      expect(find.byKey(const Key('today-staged-live-banner')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phase-aware banner: running with liveEnabled shows active URL, end time, and override warning in AR RTL 390x844', (tester) async {
      final runningNow = _start.add(const Duration(hours: 4));
      final doc = {..._storedDoc(), 'liveEnabled': true};
      await _pumpToday(
        tester,
        doc: doc,
        locale: const Locale('ar'),
        size: const Size(390, 844),
        now: () => runningNow,
      );
      final banner = find.byKey(const Key('today-staged-live-banner'));
      expect(banner, findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('البث الموسمي مُفعَّل الآن')), findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('https://youtu.be/staged')), findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('ينتهي تلقائيًا:')), findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('يُلغي البث الموسمي الجاري')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phase-aware banner: running with live off or stopped shows configuration notice instead of active broadcast', (tester) async {
      final runningNow = _start.add(const Duration(hours: 4));
      // liveEnabled omitted (off): preset is running, broadcast is off.
      await _pumpToday(tester, locale: const Locale('en'), size: const Size(390, 844), now: () => runningNow);
      final offBanner = find.byKey(const Key('today-staged-live-banner'));
      expect(offBanner, findsOneWidget);
      expect(
        find.descendant(of: offBanner, matching: find.textContaining('Seasonal stream settings applied (broadcast off)')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: offBanner, matching: find.textContaining('Seasonal live stream is active now')),
        findsNothing,
      );
      expect(find.descendant(of: offBanner, matching: find.textContaining('https://youtu.be/staged')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // liveEnabled true, but stagedLiveEndsAt already passed while preset is still running.
      final pastEndDoc = {..._storedDoc(), 'liveEnabled': true};
      pastEndDoc['seasonPreset'] = {
        ...pastEndDoc['seasonPreset'] as Map<String, dynamic>,
        'staged': {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': _start.add(const Duration(hours: 2))},
      };
      await _pumpToday(
        tester,
        doc: pastEndDoc,
        locale: const Locale('ar'),
        size: const Size(390, 844),
        now: () => runningNow,
      );
      final stoppedBanner = find.byKey(const Key('today-staged-live-banner'));
      expect(stoppedBanner, findsOneWidget);
      expect(
        find.descendant(of: stoppedBanner, matching: find.textContaining('إعدادات البث الموسمي مُطبَّقة (البث متوقف)')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: stoppedBanner, matching: find.textContaining('البث الموسمي مُفعَّل الآن')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('phase-aware banner: running renders cleanly in English LTR and expired omits banner', (tester) async {
      final runningNow = _start.add(const Duration(hours: 4));
      final doc = {..._storedDoc(), 'liveEnabled': true};
      await _pumpToday(tester, doc: doc, locale: const Locale('en'), size: const Size(390, 844), now: () => runningNow);
      final banner = find.byKey(const Key('today-staged-live-banner'));
      expect(banner, findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('Seasonal live stream is active now')), findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('https://youtu.be/staged')), findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('overrides the active seasonal broadcast')), findsOneWidget);
      expect(tester.takeException(), isNull);

      final expiredNow = _end.add(const Duration(minutes: 5));
      await _pumpToday(tester, doc: doc, locale: const Locale('ar'), size: const Size(390, 844), now: () => expiredNow);
      expect(find.byKey(const Key('today-staged-live-banner')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phase timer rebuilds banner automatically across startsAt, liveEndsAt, and endsAt', (tester) async {
      final start = DateTime.utc(2027, 4, 25, 4, 0, 10);
      final liveEnd = DateTime.utc(2027, 4, 25, 4, 0, 20);
      final end = DateTime.utc(2027, 4, 25, 4, 0, 30);
      var clock = DateTime.utc(2027, 4, 25, 4, 0, 0);
      final doc = {
        'liveEnabled': true,
        'liveUrl': 'https://youtube.com/old',
        'seasonPreset': {
          'seasonId': 'hw',
          'seasonKey': 'holy_week',
          'appliedAt': start.subtract(const Duration(days: 1)),
          'startsAt': start,
          'endsAt': end,
          'options': ['live'],
          'previous': {'seasonActive': false},
          'staged': {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': liveEnd},
        },
      };
      await _pumpToday(tester, doc: doc, locale: const Locale('en'), now: () => clock);
      expect(find.textContaining('staged'), findsOneWidget);

      clock = start.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 11));
      expect(find.textContaining('Seasonal live stream is active now'), findsOneWidget);

      clock = liveEnd.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 11));
      expect(find.textContaining('Seasonal stream settings applied (broadcast off)'), findsOneWidget);

      clock = end.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 11));
      expect(find.byKey(const Key('today-staged-live-banner')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
