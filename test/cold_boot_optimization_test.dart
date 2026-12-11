// Tests for deferred web Sentry loading, lazy SeedData fallback, SeedGate
// cold-start deduplication, conditional platform stubs, and single-frame
// ContentReady signalling.
import 'dart:async';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/app_build_info.dart';
import 'package:church_portal/core/app_build_info_stub.dart' as app_build_stub;
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/stream_watchdog.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/notify_bootstrap_stub.dart' as notify_stub;
import 'package:church_portal/state/providers.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackend implements ErrorReportingBackend {
  final List<PendingErrorCapture> captured = [];
  final List<String> routes = [];
  int initCalls = 0;
  int closeCalls = 0;
  int testEventCalls = 0;
  bool discarded = false;

  @override
  Future<void> init(DeferredSentryConfig config, SentryInitHooks hooks) async {
    initCalls++;
    hooks.restoreEarlyHandlers();
  }

  @override
  void setRoute(String route) => routes.add(route);

  @override
  Future<void> capture(PendingErrorCapture item) async => captured.add(item);

  @override
  Future<void>? flushBufferedEnvelopes() => null;

  @override
  void discardBufferedEnvelopes() => discarded = true;

  @override
  Future<void> close() async => closeCalls++;

  @override
  Future<bool> sendTestEvent() async {
    testEventCalls++;
    return true;
  }
}

void _registerDeferredSentryTests() {
  group('Deferred Sentry backend loader', () {
    setUp(() {
      ErrorReporting.resetForTesting();
      ErrorReporting.gate.reset();
    });

    tearDown(() {
      ErrorReporting.debugWaitBeforeInit = null;
      ErrorReporting.resetForTesting();
      ErrorReporting.gate.reset();
    });

    test('defers backend load until after boot wait, flushes captures, and closes on gate off', () async {
      final waitGate = Completer<void>();
      final backend = _FakeBackend();
      var loadCalls = 0;

      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      ErrorReporting.debugLoadBackend = () async {
        loadCalls++;
        return backend;
      };
      ErrorReporting.route = '/contact?lang=en';

      await ErrorReporting.run(
        () => ErrorReporting.capture(StateError('early err'), StackTrace.current, section: 'startup'),
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      expect(loadCalls, 0);
      expect(ErrorReporting.active, isFalse);

      ErrorReporting.gate.update(true);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;

      expect(loadCalls, 1);
      expect(backend.initCalls, 1);
      expect(backend.routes, ['/contact']);
      expect(backend.captured, hasLength(1));

      expect(await ErrorReporting.sendTestEvent(), isTrue);
      expect(backend.testEventCalls, 1);

      ErrorReporting.gate.update(false);
      expect(ErrorReporting.active, isFalse);
      expect(backend.closeCalls, 1);
    });

    test('skips loading deferred backend when admin gate is turned off before wait ends', () async {
      final waitGate = Completer<void>();
      var loadCalls = 0;

      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      ErrorReporting.debugLoadBackend = () async {
        loadCalls++;
        return _FakeBackend();
      };

      await ErrorReporting.run(() {}, dsn: 'https://public@o1.ingest.de.sentry.io/1');
      ErrorReporting.gate.update(false);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;

      expect(loadCalls, 0);
      expect(ErrorReporting.active, isFalse);
    });

    test('recovers cleanly when deferred backend chunk fails to load', () async {
      ErrorReporting.debugWaitBeforeInit = () async {};
      ErrorReporting.debugLoadBackend = () async => throw StateError('chunk load failed');
      ErrorReporting.gate.update(true);

      await ErrorReporting.run(
        () => ErrorReporting.capture(StateError('boot err'), StackTrace.current, section: 'startup'),
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      await ErrorReporting.debugInitFuture;

      expect(ErrorReporting.active, isFalse);
      expect(await ErrorReporting.sendTestEvent(), isFalse);
    });
  });
}

void _registerSeedGateDeduplicationTests() {
  group('SeedGate cold-start deduplication', () {
    test('markSeeded during listenerGrace avoids one-shot server read', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return true;
          },
          readCache: () async => null,
          listenerGrace: const Duration(seconds: 3),
        );

        bool? result;
        gate.check().then((v) => result = v);
        async.elapse(const Duration(milliseconds: 250));
        expect(serverCalls, 0);

        gate.markSeeded();
        async.flushMicrotasks();

        expect(result, isTrue);
        expect(gate.isSeeded, isTrue);
        expect(serverCalls, 0);
      });
    });

    test('markAbsent during listenerGrace resolves unseeded without one-shot server read', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return false;
          },
          readCache: () async => null,
          listenerGrace: const Duration(seconds: 3),
        );

        bool? result;
        gate.check().then((v) => result = v);
        async.elapse(const Duration(milliseconds: 250));
        gate.markAbsent();
        async.flushMicrotasks();

        expect(result, isFalse);
        expect(gate.markerAbsent, isTrue);
        expect(serverCalls, 0);
      });
    });

    test('issues one-shot server read if no settings listener resolves before listenerGrace', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return true;
          },
          readCache: () async => null,
          listenerGrace: const Duration(seconds: 3),
        );

        bool? result;
        gate.check().then((v) => result = v);
        async.elapse(const Duration(seconds: 2));
        expect(serverCalls, 0);

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();

        expect(serverCalls, 1);
        expect(result, isTrue);
      });
    });

    test('warm cache with listenerGrace skips redundant background server refresh', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return true;
          },
          readCache: () async => true,
          listenerGrace: const Duration(seconds: 3),
        );

        bool? result;
        gate.check().then((v) => result = v);
        async.flushMicrotasks();

        expect(result, isTrue);
        expect(serverCalls, 0);
      });
    });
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
  _registerDeferredSentryTests();
  _registerSeedGateDeduplicationTests();
  _registerLazyFallbackTests();
  _registerPlatformAndContentReadyTests();
}
