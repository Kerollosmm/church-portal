import 'dart:async';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/core/web_push_bridge.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingPushEnv extends PlatformPushEnv implements WebPushBridge {
  int deepLinksReads = 0;
  final List<({bool enabled, String start, String end})> syncQuietCalls = [];

  @override
  bool get isSupported => true;
  @override
  String get permission => 'granted';
  @override
  Future<String> requestPermission() async => permission;
  @override
  Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async => true;
  @override
  Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async => null;
  @override
  Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async => null;
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async => false;
  @override
  Future<bool> showSwTestNotification({String? title, String? body, String? link}) async => false;
  @override
  Future<List<WebInboxItem>> readInbox() async => const [];
  @override
  Future<bool> clearInbox() async => false;
  @override
  Stream<WebInboxItem> get inboxEvents => const Stream.empty();
  @override
  Future<bool> syncQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) async {
    syncQuietCalls.add((enabled: enabled, start: start, end: end));
    return true;
  }

  @override
  Stream<String> get deepLinks {
    deepLinksReads++;
    return const Stream.empty();
  }
}

class _EmptyRemindersNotifier extends UserRemindersNotifier {
  @override
  List<Reminder> build() => const [];
}

Widget _buildWebShell(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('ar'),
      theme: buildTheme(const Locale('ar')),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const AppShell(
        location: '/',
        isWeb: true,
        child: Text('Home'),
      ),
    ),
  );
}

ProviderContainer _makeContainer(_TrackingPushEnv pushEnv) {
  return ProviderContainer(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
      pushEnvProvider.overrideWithValue(pushEnv),
      webPushBridgeProvider.overrideWithValue(pushEnv),
      userRemindersProvider.overrideWith(_EmptyRemindersNotifier.new),
    ],
  );
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await AppShell.preloadWebPushForTest();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AppShell lazy Web Push boot (ADR-201)', () {
    testWidgets('defers _initWebPush until ContentReady.whenIdle resolves', (tester) async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      void Function()? pendingIdle;
      ContentReady.debugAfterIdleOverride = (cb) => pendingIdle = cb;

      final pushEnv = _TrackingPushEnv();
      final container = _makeContainer(pushEnv);
      addTearDown(container.dispose);

      await tester.pumpWidget(_buildWebShell(container));
      await tester.pumpAndSettle();

      // Before ContentReady.signal(), web push boot must not have started.
      expect(pushEnv.deepLinksReads, 0);
      expect(pushEnv.syncQuietCalls, isEmpty);

      // After signal() but before idle callback, still deferred.
      ContentReady.signal();
      await tester.pump();
      expect(pendingIdle, isNotNull);
      expect(pushEnv.deepLinksReads, 0);

      // Once idle callback fires, _initWebPush attaches deepLinks + listeners.
      pendingIdle!();
      await tester.pump();
      expect(pushEnv.deepLinksReads, 1);

      // Updating quiet hours now propagates through the attached pushPrefs listener.
      container.read(pushPrefsProvider.notifier).setQuietHours(const QuietHours(from: '23:00', to: '06:00'));
      await tester.pumpAndSettle();
      expect(pushEnv.syncQuietCalls, isNotEmpty);
      expect(pushEnv.syncQuietCalls.last.start, '23:00');
      expect(pushEnv.syncQuietCalls.last.end, '06:00');
    });

    testWidgets('skips _initWebPush if unmounted before ContentReady.whenIdle', (tester) async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      void Function()? pendingIdle;
      ContentReady.debugAfterIdleOverride = (cb) => pendingIdle = cb;

      final pushEnv = _TrackingPushEnv();
      final container = _makeContainer(pushEnv);
      addTearDown(container.dispose);

      await tester.pumpWidget(_buildWebShell(container));
      await tester.pumpAndSettle();
      expect(pushEnv.deepLinksReads, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      ContentReady.signal();
      pendingIdle?.call();
      await tester.pump();

      expect(pushEnv.deepLinksReads, 0);
      expect(pushEnv.syncQuietCalls, isEmpty);
    });
  });
}
