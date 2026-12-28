import 'dart:async';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/bootstrap_cache.dart';
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/feature_gate.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// ignore_for_file: subtype_of_sealed_class, must_be_immutable

void main() {
  _registerPrewarmedGetterTests();
  _registerWarmAndColdBootProviderTests();
  _registerFeatureGateFrame1Tests();
  _registerDirectSignalTests();
}

class _MemoryBootstrapStore extends BootstrapCacheStore {
  final Map<String, String> _data = {};

  @override
  String? readRaw(String key) => _data[key];

  @override
  void writeRaw(String key, String value) => _data[key] = value;

  @override
  void removeRaw(String key) => _data.remove(key);
}

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  final bool isFromCache;

  const _FakeSnapshotMetadata({this.isFromCache = false});

  @override
  bool get hasPendingWrites => false;
}

class _FakeDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  @override
  final SnapshotMetadata metadata;

  _FakeDocSnapshot(this.id, this._data, {bool isFromCache = false})
      : metadata = _FakeSnapshotMetadata(isFromCache: isFromCache);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  int listenCount = 0;
  int cancelCount = 0;
  late StreamController<DocumentSnapshot<Map<String, dynamic>>> controller = _newController();

  StreamController<DocumentSnapshot<Map<String, dynamic>>> _newController() =>
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        onListen: () => listenCount++,
        onCancel: () => cancelCount++,
      );

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      controller.stream;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) =>
      Completer<DocumentSnapshot<Map<String, dynamic>>>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirestore implements FirebaseFirestore {
  final Map<String, _FakeDocRef> docs = {};

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => docs.putIfAbsent(path, _FakeDocRef.new);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

({FirestoreRepository repo, _FakeFirestore db, WebBootstrapCache cache}) _createRepo({bool populateCache = false}) {
  final db = _FakeFirestore();
  final store = _MemoryBootstrapStore();
  final cache = WebBootstrapCache(store: store);
  if (populateCache) {
    cache.write(BootstrapDoc.church, const {'nameAr': 'كنيسة مخبأة', 'nameEn': 'Cached Church'});
    cache.write(BootstrapDoc.features, const {'errorReporting': false});
  }
  final repo = FirestoreRepository(
    db,
    SeedData(const {}),
    bootstrapCache: cache,
    bootstrapRestFetch: (_, {abort}) => Completer<Map<String, dynamic>?>().future,
  );
  return (repo: repo, db: db, cache: cache);
}

void _registerPrewarmedGetterTests() {
  group('PrewarmedStream.latestValue & ContentRepository initial getters', () {
    test('PrewarmedStream.latestValue is null before data and holds latest value', () async {
      final ctrl = StreamController<int>();
      addTearDown(ctrl.close);
      final pre = PrewarmedStream<int>(ctrl.stream);
      expect(pre.latestValue, isNull);

      ctrl.add(10);
      ctrl.add(20);
      await Future<void>.delayed(Duration.zero);
      expect(pre.latestValue, 20);
    });

    test('SeedRepository returns seed settings and features synchronously', () {
      final seed = SeedData(const {
        'settings': {
          'church': {'nameAr': 'كنيسة البذرة', 'nameEn': 'Seed Church'},
          'features': {'errorReporting': false},
        },
      });
      final repo = SeedRepository(seed);
      expect(repo.initialSettings, same(seed.settings));
      expect(repo.initialFeatures, same(seed.features));
    });

    test('FirestoreRepository exposes cached bootstrap values before and after take()', () async {
      final h = _createRepo(populateCache: true);
      h.repo.prewarmBootstrap();
      await Future<void>.delayed(Duration.zero);

      expect(h.repo.initialSettings?.nameEn, 'Cached Church');
      expect(h.repo.initialFeatures?.errorReporting, isFalse);

      final sSub = h.repo.settings().listen((_) {});
      final fSub = h.repo.features().listen((_) {});
      addTearDown(() async {
        await sSub.cancel();
        await fSub.cancel();
      });

      expect(h.repo.initialSettings?.nameEn, 'Cached Church');
      expect(h.repo.initialFeatures?.errorReporting, isFalse);
      expect(h.db.docs['settings/church']!.listenCount, 1);
      expect(h.db.docs['settings/features']!.listenCount, 1);
    });
  });
}

void _registerWarmAndColdBootProviderTests() {
  group('Synchronous bootstrap provider hydration', () {
    test('warm boot hydrates settingsProvider, featuresStreamProvider, and readiness flags synchronously on Frame 1', () async {
      final h = _createRepo(populateCache: true);
      h.repo.prewarmBootstrap();
      await Future<void>.delayed(Duration.zero);

      final container = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(h.repo)]);
      addTearDown(container.dispose);

      // Synchronous read on Frame 1 before any microtasks flush.
      final settings = container.read(settingsProvider);
      final features = container.read(featuresStreamProvider);
      expect(settings, isA<AsyncData<ChurchSettings>>());
      expect(settings.value?.nameEn, 'Cached Church');
      expect(features, isA<AsyncData<FeatureSettings>>());
      expect(features.value?.errorReporting, isFalse);
      expect(container.read(featuresReadyProvider), isTrue);
      expect(container.read(contentReadyProvider), isTrue);
      expect(container.read(featuresLiveProvider), isTrue);
      expect(container.read(errorReportingSwitchProvider), isFalse);

      // Single Firestore listener per doc; live update propagates after Frame 1.
      expect(h.db.docs['settings/church']!.listenCount, 1);
      expect(h.db.docs['settings/features']!.listenCount, 1);

      h.db.docs['settings/church']!.controller
          .add(_FakeDocSnapshot('church', const {'nameAr': 'محدث', 'nameEn': 'Live Church'}));
      h.db.docs['settings/features']!.controller.add(_FakeDocSnapshot('features', const {'errorReporting': true}));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(settingsProvider).value?.nameEn, 'Live Church');
      expect(container.read(featuresStreamProvider).value?.errorReporting, isTrue);
      expect(h.db.docs['settings/church']!.listenCount, 1);
      expect(h.db.docs['settings/features']!.listenCount, 1);
    });

    test('cold boot with empty cache starts in AsyncLoading and gates readiness until stream emits', () async {
      final h = _createRepo(populateCache: false);
      h.repo.prewarmBootstrap();
      await Future<void>.delayed(Duration.zero);

      expect(h.repo.initialSettings, isNull);
      expect(h.repo.initialFeatures, isNull);

      final container = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(h.repo)]);
      addTearDown(container.dispose);

      expect(container.read(settingsProvider).isLoading, isTrue);
      expect(container.read(featuresStreamProvider).isLoading, isTrue);
      expect(container.read(featuresReadyProvider), isFalse);
      expect(container.read(contentReadyProvider), isFalse);

      h.db.docs['settings/church']!.controller
          .add(_FakeDocSnapshot('church', const {'nameAr': 'حي', 'nameEn': 'Cold Live'}));
      h.db.docs['settings/features']!.controller.add(_FakeDocSnapshot('features', const {'errorReporting': true}));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(settingsProvider).value?.nameEn, 'Cold Live');
      expect(container.read(featuresReadyProvider), isTrue);
      expect(container.read(contentReadyProvider), isTrue);
    });

    test('stream error transitions to AsyncError and ref.invalidate(settingsProvider) retries cleanly', () async {
      var fail = true;
      final container = ProviderContainer(overrides: [
        settingsProvider.overrideWithStream(
          (_) => fail ? Stream<ChurchSettings>.error(StateError('offline')) : Stream.value(const ChurchSettings(nameAr: 'تم', nameEn: 'Recovered', addressAr: '', addressEn: '')),
        ),
      ]);
      addTearDown(container.dispose);

      container.listen(settingsProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      expect(container.read(settingsProvider).hasError, isTrue);

      fail = false;
      container.invalidate(settingsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(settingsProvider).value?.nameEn, 'Recovered');
    });
  });
}

void _registerFeatureGateFrame1Tests() {
  group('FeatureGate Frame 1 rendering', () {
    testWidgets('warm boot mounts child on Frame 1 without ever mounting featuresLoading spinner', (tester) async {
      final h = _createRepo(populateCache: true);
      await tester.runAsync(() async {
        h.repo.prewarmBootstrap();
        await Future<void>.delayed(Duration.zero);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(h.repo)],
          child: const MaterialApp(
            locale: Locale('en'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: FeatureGate(path: '/', child: Text('FRAME_1_HOME', key: Key('frame1Home'))),
            ),
          ),
        ),
      );

      // Assert immediately after the very first build/frame — before any extra pump().
      expect(find.byKey(const Key('featuresLoading')), findsNothing);
      expect(find.byKey(const Key('frame1Home')), findsOneWidget);

      // Settle SeedGate timer cleanly before teardown.
      h.db.docs['settings/church']!.controller.add(_FakeDocSnapshot('church', const {'nameEn': 'Cached Church'}));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('cold boot with empty cache shows featuresLoading spinner on Frame 1 until stream emits', (tester) async {
      final h = _createRepo(populateCache: false);
      await tester.runAsync(() async {
        h.repo.prewarmBootstrap();
        await Future<void>.delayed(Duration.zero);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(h.repo)],
          child: const MaterialApp(
            locale: Locale('en'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: FeatureGate(path: '/', child: Text('FRAME_1_HOME', key: Key('frame1Home'))),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('featuresLoading')), findsOneWidget);
      expect(find.byKey(const Key('frame1Home')), findsNothing);

      await tester.runAsync(() async {
        h.db.docs['settings/church']!.controller.add(_FakeDocSnapshot('church', const {'nameEn': 'Live Church'}));
        h.db.docs['settings/features']!.controller.add(_FakeDocSnapshot('features', const {}));
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('featuresLoading')), findsNothing);
      expect(find.byKey(const Key('frame1Home')), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
  });
}

void _registerDirectSignalTests() {
  group('signalContentPainted direct post-rasterization signaling', () {
    test('fires ContentReady.signal directly on waitUntilFirstFrameRasterized without post-frame callback', () async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      final rasterized = Completer<void>();
      var postFrameCalls = 0;

      signalContentPainted(
        isWeb: true,
        firstFrameRasterized: false,
        waitUntilFirstFrameRasterized: rasterized.future,
        addPostFrameCallback: (_) => postFrameCalls++,
      );

      expect(ContentReady.signalled, isFalse);
      expect(postFrameCalls, 0);

      rasterized.complete();
      await Future<void>.delayed(Duration.zero);

      expect(ContentReady.signalled, isTrue);
      expect(postFrameCalls, 0);
    });

    test('retains addPostFrameCallback when firstFrameRasterized is already true', () {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      void Function(Duration)? scheduled;
      var postFrameCalls = 0;

      signalContentPainted(
        isWeb: true,
        firstFrameRasterized: true,
        addPostFrameCallback: (cb) {
          postFrameCalls++;
          scheduled = cb;
        },
      );

      expect(postFrameCalls, 1);
      expect(ContentReady.signalled, isFalse);

      scheduled!(Duration.zero);
      expect(ContentReady.signalled, isTrue);
    });

    test('ignores stale generation after resetForTest', () async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      final rasterized = Completer<void>();
      signalContentPainted(
        isWeb: true,
        firstFrameRasterized: false,
        waitUntilFirstFrameRasterized: rasterized.future,
      );

      ContentReady.resetForTest();
      rasterized.complete();
      await Future<void>.delayed(Duration.zero);

      expect(ContentReady.signalled, isFalse);
    });
  });
}
