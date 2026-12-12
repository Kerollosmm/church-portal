// Tests for lazy SeedData fallback, SeedGate cold-start deduplication,
// conditional platform stubs, and single-frame ContentReady signalling.
import 'dart:async';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/app_build_info.dart';
import 'package:church_portal/core/app_build_info_stub.dart' as app_build_stub;
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/stream_watchdog.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/notify_bootstrap_stub.dart' as notify_stub;
import 'package:church_portal/state/providers.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _SeedGateCase = ({
  String name,
  bool serverResult,
  bool? cacheResult,
  void Function(FakeAsync async, SeedGate gate, int Function() serverCalls) drive,
  bool expectedResult,
  int expectedServerCalls,
  bool Function(SeedGate gate) gateCheck,
});

final List<_SeedGateCase> _seedGateCases = [
  (
    name: 'markSeeded during listenerGrace avoids one-shot server read',
    serverResult: true,
    cacheResult: null,
    drive: (async, gate, serverCalls) {
      async.elapse(const Duration(milliseconds: 250));
      expect(serverCalls(), 0);
      gate.markSeeded();
    },
    expectedResult: true,
    expectedServerCalls: 0,
    gateCheck: (gate) => gate.isSeeded,
  ),
  (
    name: 'markAbsent during listenerGrace resolves unseeded without one-shot server read',
    serverResult: false,
    cacheResult: null,
    drive: (async, gate, _) {
      async.elapse(const Duration(milliseconds: 250));
      gate.markAbsent();
    },
    expectedResult: false,
    expectedServerCalls: 0,
    gateCheck: (gate) => gate.markerAbsent,
  ),
  (
    name: 'issues one-shot server read if no settings listener resolves before listenerGrace',
    serverResult: true,
    cacheResult: null,
    drive: (async, _, serverCalls) {
      async.elapse(const Duration(seconds: 2));
      expect(serverCalls(), 0);
      async.elapse(const Duration(seconds: 1));
    },
    expectedResult: true,
    expectedServerCalls: 1,
    gateCheck: (_) => true,
  ),
  (
    name: 'warm cache with listenerGrace skips redundant background server refresh',
    serverResult: true,
    cacheResult: true,
    drive: (_, _, _) {},
    expectedResult: true,
    expectedServerCalls: 0,
    gateCheck: (_) => true,
  ),
];

({bool? result, int serverCalls, SeedGate gate}) _runSeedGateScenario(_SeedGateCase scenario) {
  late ({bool? result, int serverCalls, SeedGate gate}) outcome;
  fakeAsync((async) {
    var serverCalls = 0;
    final gate = SeedGate(
      () async {
        serverCalls++;
        return scenario.serverResult;
      },
      readCache: () async => scenario.cacheResult,
      listenerGrace: const Duration(seconds: 3),
    );
    bool? result;
    gate.check().then((v) => result = v);
    scenario.drive(async, gate, () => serverCalls);
    async.flushMicrotasks();
    outcome = (result: result, serverCalls: serverCalls, gate: gate);
  });
  return outcome;
}

void _registerSeedGateDeduplicationTests() {
  group('SeedGate cold-start deduplication', () {
    for (final scenario in _seedGateCases) {
      test(scenario.name, () {
        final res = _runSeedGateScenario(scenario);
        expect(res.result, scenario.expectedResult);
        expect(scenario.gateCheck(res.gate), isTrue);
        expect(res.serverCalls, scenario.expectedServerCalls);
      });
    }
  });
}

void _registerLazyFallbackTests() {
  group('Lazy SeedData fallback loading', () {
    test('guardSeeded skips loadFallback on online live path and loads on offline failure', () async {
      var loadCalls = 0;
      final online = await guardSeeded<String>(
        gate: SeedGate(() async => true),
        live: () => Stream.value('live-doc'),
        loadFallback: () async {
          loadCalls++;
          return 'seed-doc';
        },
        onSeed: (_) {},
      ).first;
      expect(online, 'live-doc');
      expect(loadCalls, 0);

      final offlineCtrl = StreamController<String>();
      addTearDown(offlineCtrl.close);
      final offline = await guardSeeded<String>(
        gate: SeedGate(() async => false),
        live: () => offlineCtrl.stream,
        loadFallback: () async {
          loadCalls++;
          return 'seed-doc';
        },
        onSeed: (_) {},
      ).first;
      expect(offline, 'seed-doc');
      expect(loadCalls, 1);
    });

    test('watchWithFallback invokes loadFallback only on timeout + cache miss', () {
      fakeAsync((async) {
        var loadCalls = 0;
        final values = <String>[];
        final ctrl = StreamController<String>();
        final sub = watchWithFallback<String>(
          live: ctrl.stream,
          timeout: const Duration(seconds: 2),
          readCache: () async => null,
          loadFallback: () async {
            loadCalls++;
            return 'lazy-seed';
          },
        ).listen(values.add);

        async.elapse(const Duration(seconds: 1));
        expect(loadCalls, 0);

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();

        expect(loadCalls, 1);
        expect(values, ['lazy-seed']);
        sub.cancel();
        ctrl.close();
      });
    });
  });
}

void _registerPlatformAndContentReadyTests() {
  group('Conditional platform helpers & single-frame ContentReady', () {
    test('app_build_info returns valid build on IO and 1 on web stub', () async {
      expect(await readCurrentAppBuild(), greaterThanOrEqualTo(1));
      expect(await app_build_stub.readCurrentAppBuild(), 1);
      notify_stub.registerAndroidBackgroundWork();
    });

    testWidgets('ContentReady.signal fires on the first painted frame after contentReadyProvider is true',
        (tester) async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      addTearDown(ContentReady.resetForTest);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            contentReadyProvider.overrideWithValue(true),
          ],
          child: const ChurchPortalApp(),
        ),
      );
      expect(ContentReady.signalled, isTrue);
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerSeedGateDeduplicationTests();
  _registerLazyFallbackTests();
  _registerPlatformAndContentReadyTests();
}
