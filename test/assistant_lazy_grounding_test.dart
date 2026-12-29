import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _allGroundingKeys = [
  'liturgies',
  'seasons',
  'meetings',
  'activities',
  'facilities',
  'alerts',
  'priests',
  'saints',
  'milestones',
  'contact',
  'categories',
  'entries',
  'pages',
];

class _TrackedStream<T> {
  final T initial;
  final void Function() _onListen;
  final void Function() _onCancel;
  late final StreamController<T> _ctrl = StreamController<T>.broadcast(
    onListen: () {
      _onListen();
      scheduleMicrotask(() {
        if (!_ctrl.isClosed) _ctrl.add(current);
      });
    },
    onCancel: _onCancel,
  );
  T current;

  _TrackedStream(this.initial, this._onListen, this._onCancel) : current = initial;

  Stream<T> get stream => _ctrl.stream;

  void emit(T value) {
    current = value;
    if (!_ctrl.isClosed) _ctrl.add(value);
  }

  void close() => _ctrl.close();
}

class _TrackingRepo extends SeedRepository {
  _TrackingRepo(super.seed);

  final Map<String, int> opens = {};
  final Map<String, int> active = {};
  final List<void Function()> _closers = [];
  late final _TrackedStream<List<Alert>> alertsStream = _track('alerts', seed.alerts);
  late final _TrackedStream<List<Liturgy>> liturgiesStream = _track('liturgies', seed.liturgies);
  late final _TrackedStream<List<Season>> seasonsStream = _track('seasons', seed.seasons);
  late final _TrackedStream<List<Meeting>> meetingsStream =
      _track('meetings', seed.list('meetings', Meeting.fromMap));
  late final _TrackedStream<List<Activity>> activitiesStream =
      _track('activities', seed.list('activities', Activity.fromMap));
  late final _TrackedStream<List<Facility>> facilitiesStream =
      _track('facilities', seed.list('facilities', Facility.fromMap));
  late final _TrackedStream<List<Priest>> priestsStream =
      _track('priests', seed.list('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order)));
  late final _TrackedStream<List<Saint>> saintsStream = _track('saints', seed.saints);
  late final _TrackedStream<List<Milestone>> milestonesStream = _track('milestones', seed.milestones);
  late final _TrackedStream<List<CustomCategory>> categoriesStream = _track('categories', const []);
  late final _TrackedStream<List<CategoryEntry>> entriesStream = _track('entries', const []);
  late final _TrackedStream<List<CustomPage>> pagesStream = _track('pages', const []);

  _TrackedStream<T> _track<T>(String key, T initial) {
    final t = _TrackedStream<T>(
      initial,
      () {
        opens[key] = (opens[key] ?? 0) + 1;
        active[key] = (active[key] ?? 0) + 1;
      },
      () => active[key] = (active[key] ?? 1) - 1,
    );
    _closers.add(t.close);
    return t;
  }

  int totalOpens() => _allGroundingKeys.fold(0, (sum, k) => sum + (opens[k] ?? 0));
  int totalActive() => _allGroundingKeys.fold(0, (sum, k) => sum + (active[k] ?? 0));

  @override
  Stream<List<Alert>> alerts() => alertsStream.stream;
  @override
  Stream<List<Liturgy>> liturgies() => liturgiesStream.stream;
  @override
  Stream<List<Season>> seasons() => seasonsStream.stream;
  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'meetings' => meetingsStream.stream as Stream<List<T>>,
        'activities' => activitiesStream.stream as Stream<List<T>>,
        'facilities' => facilitiesStream.stream as Stream<List<T>>,
        'priests' => priestsStream.stream as Stream<List<T>>,
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };
  @override
  Stream<List<Saint>> saints() => saintsStream.stream;
  @override
  Stream<List<Milestone>> milestones() => milestonesStream.stream;
  @override
  Stream<List<CustomCategory>> categories() => categoriesStream.stream;
  @override
  Stream<List<CategoryEntry>> entries() => entriesStream.stream;
  @override
  Stream<List<CustomPage>> pages() => pagesStream.stream;

  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) {
    if (key != 'contact') return super.watchGuardedDoc(key, docPath, fromMap, fallback: fallback);
    final tracked = _track<T>('contact', fallback);
    return tracked.stream;
  }

  void dispose() {
    for (final c in _closers) {
      c();
    }
  }
}

class _RecordingModel implements AssistantModel {
  final calls = <({String instruction, int history, String prompt})>[];

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    calls.add((instruction: instruction, history: history.length, prompt: prompt));
    return 'Answer.';
  }
}

class _ServerGroundedModel extends _RecordingModel implements AssistantServerGrounded {}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

List<Override> _baseOverrides(
  _TrackingRepo repo,
  AssistantModel model, {
  required void Function() onSynaxariumRead,
  SynaxariumData synaxarium = const SynaxariumData(
    days: {'2027-03-15': SynaxariumDay(coptic: '6/7/1743', feastAr: 'تذكار', feastEn: 'Lazy Grounding Feast')},
  ),
  Stream<FeatureSettings>? featuresStream,
  Stream<bool>? connectivityStream,
}) =>
    [
      repositoryProvider.overrideWithValue(repo),
      assistantVisibleProvider.overrideWithValue(true),
      firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
      assistantModelProvider.overrideWithValue(model),
      assistantUsageStoreProvider.overrideWith((_) async => MemoryUsageStore()),
      nowProvider.overrideWith((_) => Stream.value(DateTime.utc(2027, 3, 15, 10, 0))),
      synaxariumProvider.overrideWith((_) async {
        onSynaxariumRead();
        return synaxarium;
      }),
      if (featuresStream != null) featuresStreamProvider.overrideWithStream((_) => featuresStream),
      if (connectivityStream != null) connectivityProvider.overrideWith((_) => connectivityStream),
    ];

Future<void> _pumpAsk(WidgetTester tester, List<Override> overrides) async {
  await tester.pumpWidget(ProviderScope(
    overrides: overrides,
    child: const MaterialApp(
      locale: Locale('en'),
      supportedLocales: [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: AssistantPage()),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _sendQuestion(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('askInput')), text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
}

Future<void> _testColdMountAndFirstSend(WidgetTester tester) async {
  final repo = _TrackingRepo(_loadSeed());
  addTearDown(repo.dispose);
  final model = _RecordingModel();
  var synaxReads = 0;
  final connCtrl = StreamController<bool>.broadcast();
  addTearDown(connCtrl.close);

  await _pumpAsk(
    tester,
    _baseOverrides(repo, model, onSynaxariumRead: () => synaxReads++, connectivityStream: connCtrl.stream),
  );

  expect(repo.totalOpens(), 0);
  expect(synaxReads, 0);
  expect(connCtrl.hasListener, isTrue);

  await _sendQuestion(tester, 'What is today feast?');

  expect(synaxReads, 1);
  for (final key in _allGroundingKeys) {
    expect(repo.active[key], greaterThan(0), reason: 'Expected $key to be subscribed after first send');
  }
  expect(model.calls, hasLength(1));
  expect(model.calls.single.instruction, contains('Lazy Grounding Feast'));
}

Future<void> _testLiveUpdateWithoutPageRebuild(WidgetTester tester) async {
  final repo = _TrackingRepo(_loadSeed());
  addTearDown(repo.dispose);
  final model = _RecordingModel();
  var synaxReads = 0;

  await _pumpAsk(tester, _baseOverrides(repo, model, onSynaxariumRead: () => synaxReads++));
  await _sendQuestion(tester, 'First question');
  await _sendQuestion(tester, 'Follow up');
  expect(model.calls[1].history, 2);

  var assistantBuilds = 0;
  final prevHook = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    if (element.widget is AssistantPage) assistantBuilds++;
    prevHook?.call(element, builtOnce);
  };
  addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

  repo.alertsStream.emit([
    const Alert(
      id: 'live-alert',
      active: true,
      titleAr: 'تنبيه',
      titleEn: 'Live Schedule Change',
      bodyAr: 'تعديل',
      bodyEn: 'Updated time',
    ),
  ]);
  repo.liturgiesStream.emit(repo.seed.liturgies);
  repo.meetingsStream.emit(repo.seed.list('meetings', Meeting.fromMap));
  repo.activitiesStream.emit(repo.seed.list('activities', Activity.fromMap));
  repo.facilitiesStream.emit(repo.seed.list('facilities', Facility.fromMap));
  repo.priestsStream.emit(repo.seed.list('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order)));
  repo.saintsStream.emit(repo.seed.saints);
  repo.milestonesStream.emit(repo.seed.milestones);
  repo.categoriesStream.emit(const []);
  repo.entriesStream.emit(const []);
  repo.pagesStream.emit(const []);
  await tester.pumpAndSettle();

  expect(assistantBuilds, 0);

  await _sendQuestion(tester, 'Any alerts?');
  expect(model.calls, hasLength(3));
  expect(model.calls[2].instruction, contains('Live Schedule Change'));
  expect(model.calls[2].history, 0);
}

Future<void> _testFeatureTogglesAndDispose() async {
  final repo = _TrackingRepo(_loadSeed());
  addTearDown(repo.dispose);
  final model = _RecordingModel();
  var synaxReads = 0;
  final featuresCtrl = StreamController<FeatureSettings>.broadcast();
  addTearDown(featuresCtrl.close);

  final container = ProviderContainer(
    overrides: _baseOverrides(
      repo,
      model,
      onSynaxariumRead: () => synaxReads++,
      featuresStream: featuresCtrl.stream,
    ),
  );
  container.listen(featuresProvider, (_, _) {});
  container.listen(assistantSettingsProvider, (_, _) {});
  container.listen(assistantSessionProvider, (_, _) {});
  final notifier = container.read(assistantSessionProvider.notifier);
  featuresCtrl.add(const FeatureSettings(sections: {Sections.alerts: false, Sections.meetings: true}));
  await Future<void>.delayed(Duration.zero);

  expect(repo.totalOpens(), 0);
  await notifier.send('Hello');

  expect(repo.active['meetings'], 1);
  expect(repo.opens['alerts'] ?? 0, 0);

  featuresCtrl.add(const FeatureSettings(sections: {Sections.alerts: true, Sections.meetings: false}));
  await Future<void>.delayed(Duration.zero);

  expect(repo.active['alerts'], 1);
  final beforeDisabledEmit = container.read(meetingsProvider).value?.length ?? 0;
  repo.meetingsStream.emit(const []);
  await Future<void>.delayed(Duration.zero);
  expect(container.read(meetingsProvider).value?.length ?? 0, beforeDisabledEmit);

  container.dispose();
  expect(repo.totalActive(), 0);
}

Future<void> _testServerGroundedSkipsStreams() async {
  final repo = _TrackingRepo(_loadSeed());
  addTearDown(repo.dispose);
  final model = _ServerGroundedModel();
  var synaxReads = 0;

  final container = ProviderContainer(
    overrides: _baseOverrides(repo, model, onSynaxariumRead: () => synaxReads++),
  );
  addTearDown(container.dispose);

  await container.read(assistantSessionProvider.notifier).send('When is mass?');

  expect(repo.totalOpens(), 0);
  expect(synaxReads, 0);
  expect(model.calls, hasLength(1));
  expect(model.calls.single.instruction, isEmpty);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  testWidgets('cold mount opens zero grounding streams; first send activates and awaits them', _testColdMountAndFirstSend);
  testWidgets('live grounding snapshots invalidate history without rebuilding AssistantPage', _testLiveUpdateWithoutPageRebuild);
  test('feature toggles sync subscriptions dynamically and container dispose closes all', _testFeatureTogglesAndDispose);
  test('server-grounded mode never opens client grounding subscriptions', _testServerGroundedSkipsStreams);
}
