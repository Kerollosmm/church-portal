import 'dart:convert';

import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/data/push_messaging_io.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/push.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockLocalNotificationsPlugin implements FlutterLocalNotificationsPlugin {
  final List<({int id, String? title, String? body, String? payload, NotificationDetails? details})> shown = [];

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async {
    shown.add((id: id, title: title, body: body, payload: payload, details: notificationDetails));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReloadTrackingPrefs implements SharedPreferences {
  _ReloadTrackingPrefs(this._inner, {this.throwOnReload = false, this.throwOnPushStorageGet = false});

  final SharedPreferences _inner;
  final bool throwOnReload;
  final bool throwOnPushStorageGet;
  int reloadCalls = 0;

  @override
  Future<void> reload() async {
    reloadCalls++;
    if (throwOnReload) {
      throw StateError('Simulated reload failure');
    }
    return _inner.reload();
  }

  @override
  String? getString(String key) {
    if (throwOnPushStorageGet && key == pushStorageKey) {
      throw StateError('Simulated corrupt prefs read');
    }
    return _inner.getString(key);
  }

  @override
  List<String>? getStringList(String key) => _inner.getStringList(key);

  @override
  Future<bool> setStringList(String key, List<String> value) => _inner.setStringList(key, value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FCM Client Guard & Dedup (ADR-059 / PR C)', () {
    late MockLocalNotificationsPlugin mockPlugin;

    setUp(() {
      mockPlugin = MockLocalNotificationsPlugin();
      SharedPreferences.setMockInitialValues({});
    });

    RemoteMessage createMessage({
      required String type,
      String? nid,
      String? eventKey,
      String title = 'تنبيه',
      String body = 'نص التنبيه',
      String link = '/about',
    }) {
      return RemoteMessage(
        messageId: nid ?? 'msg_1',
        data: {
          'type': type,
          'nid': ?nid,
          'eventKey': ?eventKey,
          'title': title,
          'body': body,
          'link': link,
        },
      );
    }

    test('Client guard drops local-owned and unknown types on Android', () async {
      final prefs = await SharedPreferences.getInstance();

      // Local-owned types must be dropped to prevent duplicate alerts
      for (final localType in ['verse_daily', 'katameros_daily', 'feasts', 'reminders']) {
        final msg = createMessage(type: localType, nid: 'n_$localType');
        final accepted = await PushMessaging.handleIncomingMessage(
          msg,
          plugin: mockPlugin,
          prefs: prefs,
        );
        expect(accepted, isFalse, reason: '$localType must be dropped by client guard');
        expect(mockPlugin.shown, isEmpty);
      }

      // Unknown types must also be dropped
      final badMsg = createMessage(type: 'urgent_broadcast', nid: 'n_urgent');
      final acceptedBad = await PushMessaging.handleIncomingMessage(
        badMsg,
        plugin: mockPlugin,
        prefs: prefs,
      );
      expect(acceptedBad, isFalse);
      expect(mockPlugin.shown, isEmpty);
    });

    test('Client guard accepts remote types (announcements & seasons)', () async {
      final prefs = await SharedPreferences.getInstance();

      final annMsg = createMessage(
        type: 'announcements',
        nid: 'nid_ann_1',
        title: 'تنويه هام',
        body: 'اجتماع عام',
        link: '/announcements',
      );
      final acceptedAnn = await PushMessaging.handleIncomingMessage(
        annMsg,
        plugin: mockPlugin,
        prefs: prefs,
      );
      expect(acceptedAnn, isTrue);
      expect(mockPlugin.shown.length, 1);
      expect(mockPlugin.shown.first.title, 'تنويه هام');
      expect(mockPlugin.shown.first.payload, '/announcements');

      final seasonMsg = createMessage(
        type: 'seasons',
        nid: 'nid_season_1',
        title: 'صوم الرسل',
        body: 'كل عام وأنتم بخير',
        link: '/seasons',
      );
      final acceptedSeason = await PushMessaging.handleIncomingMessage(
        seasonMsg,
        plugin: mockPlugin,
        prefs: prefs,
      );
      expect(acceptedSeason, isTrue);
      expect(mockPlugin.shown.length, 2);
      expect(mockPlugin.shown.last.title, 'صوم الرسل');
    });

    test('Seen NID deduplication drops repeated notifications within 100-item ring buffer', () async {
      final prefs = await SharedPreferences.getInstance();

      final msg1 = createMessage(type: 'announcements', nid: 'nid_repeat_42');
      final firstAttempt = await PushMessaging.handleIncomingMessage(
        msg1,
        plugin: mockPlugin,
        prefs: prefs,
      );
      expect(firstAttempt, isTrue);
      expect(mockPlugin.shown.length, 1);

      // Repeat of same nid must be dropped
      final secondAttempt = await PushMessaging.handleIncomingMessage(
        msg1,
        plugin: mockPlugin,
        prefs: prefs,
      );
      expect(secondAttempt, isFalse);
      expect(mockPlugin.shown.length, 1); // Not shown again
    });

    test('Seen NID ring buffer caps at 100 items and preserves most recent', () async {
      final prefs = await SharedPreferences.getInstance();

      // Populate 105 NIDs
      for (int i = 1; i <= 105; i++) {
        final msg = createMessage(type: 'announcements', nid: 'nid_$i');
        await PushMessaging.handleIncomingMessage(
          msg,
          plugin: mockPlugin,
          prefs: prefs,
        );
      }

      final stored = prefs.getStringList(seenNidsKey);
      expect(stored, isNotNull);
      expect(stored!.length, 100);

      // Oldest (nid_1 .. nid_5) should have been pruned out
      expect(stored.contains('nid_1'), isFalse);
      expect(stored.contains('nid_5'), isFalse);
      // Newest should be preserved
      expect(stored.contains('nid_6'), isTrue);
      expect(stored.contains('nid_105'), isTrue);
    });

    test('Slot sharing shares event:X slot so admin push and reminder replace instead of stack', () async {
      final prefs = await SharedPreferences.getInstance();

      const eventKey = 'lit-holy-mass-fri';
      final expectedSlotId = notificationIdFor('event:$eventKey');

      final msgWithEvent = createMessage(
        type: 'announcements',
        nid: 'nid_evt_1',
        eventKey: eventKey,
        title: 'تعديل موعد القداس',
        body: 'يبدأ الساعة ٧ ص',
      );

      final accepted = await PushMessaging.handleIncomingMessage(
        msgWithEvent,
        plugin: mockPlugin,
        prefs: prefs,
      );

      expect(accepted, isTrue);
      expect(mockPlugin.shown.length, 1);
      expect(mockPlugin.shown.first.id, equals(expectedSlotId));
    });

    test('handleIncomingMessage uses dedicated silent Android channel during quiet hours', () async {
      CairoTime.ensureInitialized();
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
        pushStorageKey,
        jsonEncode(
          PushPrefs(
            types: {NotifyType.announcements},
            quiet: const QuietHours(from: '22:00', to: '07:00'),
            quietHoursEnabled: true,
            updatedAt: DateTime.utc(2026),
          ).toJson(),
        ),
      );

      final duringQuiet = CairoTime.at(2026, 11, 8, 23 * 60 + 30);
      final acceptedQuiet = await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_quiet_1', title: 'تنويه ليلي'),
        plugin: mockPlugin,
        prefs: sp,
        now: duringQuiet,
      );
      expect(acceptedQuiet, isTrue);
      final quietAndroid = mockPlugin.shown.last.details!.android!;
      expect(quietAndroid.channelId, NotificationChannels.announcementsSilent);
      expect(quietAndroid.importance, Importance.low);
      expect(quietAndroid.playSound, isFalse);
      expect(quietAndroid.enableVibration, isFalse);
      expect(quietAndroid.silent, isTrue);
      expect(mockPlugin.shown.last.details!.iOS!.presentSound, isFalse);

      final outsideQuiet = CairoTime.at(2026, 11, 8, 12 * 60);
      final acceptedDay = await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_day_1', title: 'تنويه نهاري'),
        plugin: mockPlugin,
        prefs: sp,
        now: outsideQuiet,
      );
      expect(acceptedDay, isTrue);
      final dayAndroid = mockPlugin.shown.last.details!.android!;
      expect(dayAndroid.channelId, NotificationChannels.announcements);
      expect(dayAndroid.importance, Importance.high);
      expect(dayAndroid.playSound, isTrue);
      expect(dayAndroid.enableVibration, isTrue);
      expect(dayAndroid.silent, isFalse);
      expect(mockPlugin.shown.last.details!.iOS!.presentSound, isTrue);
    });

    test('handleIncomingMessage reloads SharedPreferences before reading quiet hours', () async {
      CairoTime.ensureInitialized();
      final sp = await SharedPreferences.getInstance();
      final tracked = _ReloadTrackingPrefs(sp);

      await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_reload_1', title: 'تنويه'),
        plugin: mockPlugin,
        prefs: tracked,
        now: CairoTime.at(2026, 11, 8, 12 * 60),
      );

      expect(tracked.reloadCalls, 1);
      expect(mockPlugin.shown.length, 1);
    });

    test('handleIncomingMessage ignores reload failure and presents notification', () async {
      CairoTime.ensureInitialized();
      final sp = await SharedPreferences.getInstance();
      final failingReload = _ReloadTrackingPrefs(sp, throwOnReload: true);

      final accepted = await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_reload_err', title: 'تنويه'),
        plugin: mockPlugin,
        prefs: failingReload,
        now: CairoTime.at(2026, 11, 8, 12 * 60),
      );

      expect(accepted, isTrue);
      expect(failingReload.reloadCalls, 1);
      expect(mockPlugin.shown.length, 1);
    });

    test('handleIncomingMessage falls back to non-silent when stored prefs throw or contain invalid JSON', () async {
      CairoTime.ensureInitialized();
      final reported = <Map<String, String>>[];
      ErrorReporting.debugSink = (_, _, tags) => reported.add(tags);
      addTearDown(() => ErrorReporting.debugSink = null);

      final duringQuiet = CairoTime.at(2026, 11, 8, 23 * 60 + 30);

      // 1. Throwing SharedPreferences read during quiet hours -> must not drop, must present non-silent
      final sp = await SharedPreferences.getInstance();
      final throwingPrefs = _ReloadTrackingPrefs(sp, throwOnPushStorageGet: true);
      final acceptedOnThrow = await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_corrupt_throw', title: 'تنويه عاجل'),
        plugin: mockPlugin,
        prefs: throwingPrefs,
        now: duringQuiet,
      );

      expect(acceptedOnThrow, isTrue);
      expect(mockPlugin.shown.length, 1);
      expect(mockPlugin.shown.last.details!.android!.channelId, NotificationChannels.announcements);
      expect(mockPlugin.shown.last.details!.android!.silent, isFalse);
      expect(mockPlugin.shown.last.details!.iOS!.presentSound, isTrue);
      expect(reported, isNotEmpty);

      // 2. Non-string type stored under pushStorageKey -> sp.getString throws TypeError -> still presents non-silent
      SharedPreferences.setMockInitialValues({pushStorageKey: 12345});
      final spBadType = await SharedPreferences.getInstance();
      final acceptedBadType = await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_bad_type', title: 'تنويه'),
        plugin: mockPlugin,
        prefs: spBadType,
        now: duringQuiet,
      );
      expect(acceptedBadType, isTrue);
      expect(mockPlugin.shown.last.details!.android!.channelId, NotificationChannels.announcements);
      expect(mockPlugin.shown.last.details!.android!.silent, isFalse);
      expect(mockPlugin.shown.last.details!.iOS!.presentSound, isTrue);

      // 3. Invalid JSON under pushStorageKey -> still presents notification cleanly without throwing
      SharedPreferences.setMockInitialValues({pushStorageKey: '{not valid json'});
      final spBadJson = await SharedPreferences.getInstance();
      final acceptedBadJson = await PushMessaging.handleIncomingMessage(
        createMessage(type: 'announcements', nid: 'nid_bad_json', title: 'تنويه'),
        plugin: mockPlugin,
        prefs: spBadJson,
        now: CairoTime.at(2026, 11, 8, 12 * 60),
      );
      expect(acceptedBadJson, isTrue);
      expect(mockPlugin.shown.last.details!.android!.channelId, NotificationChannels.announcements);
      expect(mockPlugin.shown.last.details!.android!.silent, isFalse);
      expect(mockPlugin.shown.last.details!.iOS!.presentSound, isTrue);
    });
  });
}
