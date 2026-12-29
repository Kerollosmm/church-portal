import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin/admin_test_helpers.dart';

// ---------------------------------------------------------------------------
// Test doubles
// ---------------------------------------------------------------------------

class _RecordingLocalNotifier implements LocalNotifier {
  final List<List<PlannedNotification>> fullSchedules = [];
  final List<NotificationPlanDiff> appliedDiffs = [];
  final List<int> cancelled = [];

  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {}

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<bool> areNotificationsEnabled() async => true;

  @override
  Future<String?> getLaunchPayload() async => null;

  @override
  Future<bool> canScheduleExactAlarms() async => true;

  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {
    fullSchedules.add(List<PlannedNotification>.from(plan));
  }

  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {
    appliedDiffs.add(diff);
    cancelled.addAll(diff.toCancel);
  }

  @override
  Future<void> cancel(int id) async => cancelled.add(id);

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}

  @override
  Future<int> pendingCount() async => 0;
}

class _InMemoryFirestore implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> docs = {};
  int transactionCount = 0;
  int collectionGetCount = 0;
  DateTime _clock = DateTime.utc(2026, 12, 15, 10, 0);
  Completer<void>? scanGate;

  DateTime nextServerTime() {
    _clock = _clock.add(const Duration(seconds: 1));
    return _clock;
  }

  Map<String, dynamic> _resolveSentinels(Map<String, dynamic> input) {
    final out = <String, dynamic>{};
    for (final e in input.entries) {
      if (e.value == FieldValue.serverTimestamp()) {
        out[e.key] = Timestamp.fromDate(nextServerTime());
      } else if (e.value == FieldValue.delete()) {
        // handled by caller
      } else {
        out[e.key] = e.value;
      }
    }
    return out;
  }

  void writeDoc(String path, Map<String, dynamic> data, {bool merge = false}) {
    final resolved = _resolveSentinels(data);
    if (!merge || !docs.containsKey(path)) {
      docs[path] = resolved;
      return;
    }
    docs[path] = {...docs[path]!, ...resolved};
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) =>
      _MemDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _MemColRef(this, collectionPath);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    transactionCount++;
    return transactionHandler(_MemTransaction(this));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemColRef implements CollectionReference<Map<String, dynamic>> {
  final _InMemoryFirestore db;
  @override
  final String path;
  _MemColRef(this.db, this.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? id]) =>
      _MemDocRef(db, '$path/${id ?? 'auto'}');

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.collectionGetCount++;
    final gate = db.scanGate;
    if (gate != null) await gate.future;
    final prefix = '$path/';
    final matching = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    for (final e in db.docs.entries) {
      if (e.key.startsWith(prefix) && !e.key.substring(prefix.length).contains('/')) {
        matching.add(_MemQueryDocSnap(e.key.substring(prefix.length), e.value));
      }
    }
    return _MemQuerySnap(matching);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemDocRef implements DocumentReference<Map<String, dynamic>> {
  final _InMemoryFirestore db;
  @override
  final String path;
  _MemDocRef(this.db, this.path);

  @override
  String get id => path.split('/').last;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      _MemDocSnap(id, db.docs[path]);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    db.writeDoc(path, data, merge: options != null);
  }

  @override
  Future<void> delete() async => db.docs.remove(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemTransaction implements Transaction {
  final _InMemoryFirestore db;
  _MemTransaction(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> ref) async {
    final raw = db.docs[ref.path];
    return _MemDocSnap(ref.id, raw) as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(DocumentReference<T> ref, T data, [SetOptions? options]) {
    db.writeDoc(ref.path, data as Map<String, dynamic>, merge: options != null);
    return this;
  }

  @override
  Transaction update(DocumentReference<Object?> ref, Map<Object, Object?> data) {
    db.writeDoc(ref.path, {for (final e in data.entries) '${e.key}': e.value}, merge: true);
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> ref) {
    db.docs.remove(ref.path);
    return this;
  }
}

// ignore: subtype_of_sealed_class
class _MemDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  _MemDocSnap(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemQueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  _MemQueryDocSnap(this.id, this._data);

  @override
  bool get exists => true;

  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  _MemQuerySnap(this.docs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  String? get email => 'owner@church.test';
  @override
  String get uid => 'uid-owner';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  @override
  User? get currentUser => _FakeUser();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingAdminBackend extends TestAdminBackend {
  final MediaRepository? _customMedia;
  final Map<String, int> watchCounts = {};
  final Map<String, int> onceCounts = {};

  _CountingAdminBackend({
    super.initialCollections,
    super.initialDocs,
    MediaRepository? media,
  }) : _customMedia = media;

  @override
  MediaRepository? get media => _customMedia ?? super.media;

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    watchCounts[collection] = (watchCounts[collection] ?? 0) + 1;
    return super.watch(collection);
  }

  @override
  Future<List<AdminDoc>> getCollectionOnce(String collection) {
    onceCounts[collection] = (onceCounts[collection] ?? 0) + 1;
    return super.getCollectionOnce(collection);
  }

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) {
    onceCounts[collection] = (onceCounts[collection] ?? 0) + 1;
    return super.getActiveOnce(collection);
  }
}

class _RealHttpOverrides extends HttpOverrides {}

PlannedNotification _sampleNotif(int id, {String titleAr = 'عنوان', int hour = 9}) =>
    PlannedNotification(
      id: id,
      key: 'k-$id',
      type: NotifyType.reminders,
      scheduledAt: CairoTime.at(2026, 12, 20, hour * 60),
      titleAr: titleAr,
      titleEn: 'Title $id',
      bodyAr: 'نص $id',
      bodyEn: 'Body $id',
      channelId: NotificationChannels.reminders,
      exact: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CairoTime.ensureInitialized();

  // -------------------------------------------------------------------------
  // 1. NotifyPlanner diffing
  // -------------------------------------------------------------------------
  group('P16-4 NotifyPlanner diffing', () {
    test('diffNotificationPlans detects empty, partial, and language changes', () {
      final n1 = _sampleNotif(1);
      final n2 = _sampleNotif(2);
      final n2Updated = _sampleNotif(2, titleAr: 'عنوان محدث');
      final n3 = _sampleNotif(3);

      final unchanged = diffNotificationPlans([n1, n2], [n1, n2], previousLang: 'ar', nextLang: 'ar');
      expect(unchanged.isEmpty, isTrue);

      final partial = diffNotificationPlans([n1, n2], [n2Updated, n3], previousLang: 'ar', nextLang: 'ar');
      expect(partial.toCancel, [1]);
      expect(partial.toSchedule.map((n) => n.id).toList(), [2, 3]);

      final langChange = diffNotificationPlans([n1, n2], [n1, n2], previousLang: 'ar', nextLang: 'en');
      expect(langChange.toCancel, isEmpty);
      expect(langChange.toSchedule.map((n) => n.id).toList(), [1, 2]);
    });

    test('NotifyPlanner.replan skips rescheduling when unchanged and diffs partial changes', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final notifier = _RecordingLocalNotifier();

      final container = ProviderContainer(
        overrides: [
          localNotifierProvider.overrideWithValue(notifier),
          topicSyncProvider.overrideWithValue((_, _) async => true),
          featuresProvider.overrideWithValue(
            const FeatureSettings(
              pushSettings: PushSettings(enabled: true, offered: [NotifyType.verse_daily, NotifyType.reminders]),
            ),
          ),
          liturgiesProvider.overrideWith((_) => Stream.value(const <Liturgy>[])),
          meetingsProvider.overrideWith((_) => Stream.value(const <Meeting>[])),
          seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
          dailyVersesProvider.overrideWith(
            (_) async => const <Verse>[
              Verse(textAr: 'الرب راعي', refAr: 'مز ٢٣: ١', textEn: 'The Lord is my shepherd', refEn: 'Ps 23:1'),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(dailyVersesProvider.future);
      container.read(pushPrefsProvider.notifier).toggleType(NotifyType.verse_daily);
      final planner = container.read(notifyPlannerProvider);
      final fixedNow = CairoTime.at(2026, 12, 15, 8 * 60);

      // 1st replan: initial full schedule
      await planner.replan(now: fixedNow, prefs: sp);
      expect(notifier.fullSchedules.length, 1);
      expect(notifier.appliedDiffs, isEmpty);

      // 2nd replan with identical inputs: 0 full schedules, 0 diffs
      await planner.replan(now: fixedNow, prefs: sp);
      expect(notifier.fullSchedules.length, 1);
      expect(notifier.appliedDiffs, isEmpty);

      // 3rd replan after language change: incremental diff, never full cancelAll+reschedule
      container.read(pushPrefsProvider.notifier).setLang('en');
      await planner.replan(now: fixedNow, prefs: sp);
      expect(notifier.fullSchedules.length, 1);
      expect(notifier.appliedDiffs.length, 1);
      expect(notifier.appliedDiffs.single.toCancel, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // 2. Media scan deduplication (MediaRepository + PendingDelete)
  // -------------------------------------------------------------------------
  group('P16-4 Media scan deduplication', () {
    test('concurrent _scanCommittedMediaRefs callers share one media-collection scan', () async {
      final db = _InMemoryFirestore();
      db.docs['media/m1'] = {'refs': ['saints/s1']};
      db.docs['media/m2'] = {'refs': ['saints/s2']};
      db.scanGate = Completer<void>();

      final media = FirestoreMediaRepository(db, () => 'owner@church.test');
      final f1 = media.releaseDocMediaRefs(['m1'], 'saints/s1');
      final f2 = media.releaseDocMediaRefs(['m2'], 'saints/s2');

      // Wait for both calls to reach the shared scan gate, then release it.
      await Future<void>.delayed(Duration.zero);
      db.scanGate!.complete();
      final results = await Future.wait([f1, f2]);

      expect(results[0], {'m1'});
      expect(results[1], {'m2'});
      expect(db.collectionGetCount, mediaContentCollections.length + ownerMediaContentCollections.length + 1);
    });

    test('purgeExpiredSoftDeletes shares a single media-collection scan across multiple purged docs', () async {
      final db = _InMemoryFirestore();
      final now = DateTime.utc(2026, 12, 15, 12, 0);
      final expiredAt = now.subtract(const Duration(days: 40));

      db.docs['media/m-a'] = {'refs': ['saints/s1']};
      db.docs['media/m-b'] = {'refs': ['saints/s2']};
      db.docs['media/m-keep'] = {'refs': ['saints/s3']};
      db.docs['pages/live-page'] = {
        'image': {'source': 'inline', 'mediaId': 'm-keep'},
      };

      final media = FirestoreMediaRepository(db, () => 'owner@church.test');
      final repo = _CountingAdminBackend(media: media);
      final saintsDef = collectionById('saints')!;
      final docs = [
        AdminDoc('s1', {'deletedAt': expiredAt, 'image': {'source': 'inline', 'mediaId': 'm-a'}}),
        AdminDoc('s2', {'deletedAt': expiredAt, 'image': {'source': 'inline', 'mediaId': 'm-b'}}),
        AdminDoc('s3', {'deletedAt': expiredAt, 'image': {'source': 'inline', 'mediaId': 'm-keep'}}),
      ];

      await purgeExpiredSoftDeletes(repo, saintsDef, docs, clock: () => now);

      expect(db.collectionGetCount, mediaContentCollections.length + ownerMediaContentCollections.length + 1);
      expect(db.docs.containsKey('media/m-a'), isFalse);
      expect(db.docs.containsKey('media/m-b'), isFalse);
      expect(db.docs.containsKey('media/m-keep'), isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // 3. Admin read/write performance
  // -------------------------------------------------------------------------
  group('P16-4 Admin read/write performance', () {
    test('AdminRepository.saveFreshWithRevision batches doc + revision into 2 transactions', () async {
      final db = _InMemoryFirestore();
      final initialAt = DateTime.utc(2026, 12, 15, 9, 0);
      db.docs['saints/s1'] = {
        'nameAr': 'مارمينا',
        'updatedAt': Timestamp.fromDate(initialAt),
        'updatedBy': 'owner@church.test',
      };
      final repo = AdminRepository(db, _FakeAuth());
      final rev = buildRevisionPayload(
        'saints',
        's1',
        const {'nameAr': 'مارمينا'},
        const {'nameAr': 'القديس مارمينا'},
        savedBy: repo.actor,
      )!;

      final res = await repo.saveFreshWithRevision(
        'saints/s1',
        const [{'nameAr': 'القديس مارمينا'}],
        expectedUpdatedAt: initialAt,
        revision: rev,
      );

      expect(db.transactionCount, 2, reason: '1 write tx (doc + rev) + 1 readback tx');
      expect(res.updatedAt, isNotNull);
      expect(res.savedRevision?.previous['nameAr'], 'مارمينا');
      expect(db.docs['saints/s1']!['nameAr'], 'القديس مارمينا');
    });

    test('AdminRepository.saveFreshWithRevision rejects stale doc without writing revision', () async {
      final db = _InMemoryFirestore();
      db.docs['saints/s1'] = {
        'nameAr': 'مارمينا',
        'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 15, 9, 5)),
      };
      final repo = AdminRepository(db, _FakeAuth());
      final rev = buildRevisionPayload(
        'saints',
        's1',
        const {'nameAr': 'مارمينا'},
        const {'nameAr': 'تعديل'},
        savedBy: repo.actor,
      )!;

      await expectLater(
        repo.saveFreshWithRevision(
          'saints/s1',
          const [{'nameAr': 'تعديل'}],
          expectedUpdatedAt: DateTime.utc(2026, 12, 15, 9, 0),
          revision: rev,
        ),
        throwsA(isA<StaleDocumentException>()),
      );
      expect(db.docs.containsKey('$adminRevisionsCollection/${rev.id}'), isFalse);
    });

    testWidgets('AdminDashboard keeps OverviewScreen listeners alive across tab switches', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _CountingAdminBackend();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            locale: const Locale('ar'),
            home: AdminDashboard(
              repo: repo,
              role: AdminRoles.owner,
              uid: 'u1',
              email: 'owner@church.test',
              onSignOut: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final initialSaintsWatches = repo.watchCounts['saints'] ?? 0;
      expect(initialSaintsWatches, 1);

      // Switch to banner tab and back to overview
      await tester.tap(find.byKey(const ValueKey('nav-banner')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-overview')));
      await tester.pumpAndSettle();

      expect(repo.watchCounts['saints'], initialSaintsWatches);
    });

    testWidgets('NotificationsAdminSection caches link-picker collections across opens', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _CountingAdminBackend(
        initialDocs: {
          'settings/features': {'push': true},
          'settings/notifications': {'schedule': <Object?>[]},
        },
        initialCollections: {
          'pages': [AdminDoc('p1', {'slug': 'about-us', 'titleAr': 'عن الكنيسة'})],
          'categories': const [],
          'liturgies': const [],
          'meetings': const [],
          'seasons': const [],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            locale: const Locale('ar'),
            home: Scaffold(
              body: NotificationsAdminSection(repo: repo, role: AdminRoles.owner),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('addScheduledPush')));
      await tester.pumpAndSettle();

      // Open link picker first time
      await tester.ensureVisible(find.byKey(const ValueKey('pick-link')));
      await tester.tap(find.byKey(const ValueKey('pick-link')));
      await tester.pumpAndSettle();
      expect(repo.onceCounts['pages'], 1);

      // Close dialog and re-open link picker -> cached (still 1 read!)
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('pick-link')));
      await tester.tap(find.byKey(const ValueKey('pick-link')));
      await tester.pumpAndSettle();
      expect(repo.onceCounts['pages'], 1);
      expect(repo.onceCounts['liturgies'], 1);
    });
  });

  // -------------------------------------------------------------------------
  // 4. AppUpdater APK cleanup & signature error reporting
  // -------------------------------------------------------------------------
  group('P16-4 AppUpdater APK cleanup & signature error reporting', () {
    late Directory tempDir;
    late HttpServer server;

    setUp(() async {
      HttpOverrides.global = _RealHttpOverrides();
      tempDir = await Directory.systemTemp.createTemp('p16_4_updater_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });

    tearDown(() async {
      ErrorReporting.debugSink = null;
      await server.close(force: true);
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('downloadUpdate cleans stale APK/part files while keeping target build and non-APK files', () async {
      final payload = utf8.encode('p16-4-apk-bytes-1234567890');
      final hash = sha256.convert(payload).toString();
      final updatesDir = Directory('${tempDir.path}/updates')..createSync(recursive: true);
      final oldApk = File('${updatesDir.path}/church-portal-10.apk')..writeAsStringSync('old');
      final oldPart = File('${updatesDir.path}/church-portal-11.apk.part')..writeAsStringSync('part');
      final keepNote = File('${updatesDir.path}/notes.txt')..writeAsStringSync('keep');

      server.listen((req) {
        req.response
          ..statusCode = HttpStatus.ok
          ..add(payload)
          ..close();
      });

      final updater = AppUpdater(cacheDirectory: tempDir);
      final asset = ApkAsset(
        url: 'http://${server.address.host}:${server.port}/release.apk',
        sha256: hash,
        size: payload.length,
      );
      final events = await updater.downloadUpdate(asset, build: 12).toList();

      expect(events.last.isDone, isTrue);
      expect(oldApk.existsSync(), isFalse);
      expect(oldPart.existsSync(), isFalse);
      expect(keepNote.existsSync(), isTrue);
      expect(File('${updatesDir.path}/church-portal-12.apk').existsSync(), isTrue);
    });

    test('installDownloadedUpdate reports UpdateSignatureException via ErrorReporting.capture', () async {
      const channel = MethodChannel('church_portal/installer_p16_4_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'verifyApkSignature') return false;
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));

      final updater = AppUpdater(channel: channel, cacheDirectory: tempDir);
      await expectLater(
        updater.installDownloadedUpdate('/tmp/fake.apk'),
        throwsA(isA<UpdateSignatureException>()),
      );

      expect(captured.length, 1);
      expect(captured.single.$1, isA<UpdateSignatureException>());
      expect(captured.single.$2['section'], 'app_update');
      expect(captured.single.$2['source'], 'signature_verification');
    });
  });
}
