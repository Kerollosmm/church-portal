import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/connectivity_env.dart';
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QueuedContactRepo extends SeedRepository {
  Completer<void>? nextCommit;
  bool queueNext = true;
  bool verifyResult = false;
  int submitCount = 0;
  int verifyCalls = 0;
  String? lastVerifiedMsgId;
  final List<Object> scriptedFailures = [];

  _QueuedContactRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    submitCount++;
    if (scriptedFailures.isNotEmpty) {
      throw scriptedFailures.removeAt(0);
    }
    if (!queueNext) return ContactSubmitResult.sent;
    final completer = nextCommit ?? Completer<void>();
    nextCommit = completer;
    return ContactSubmitResult.queuedOffline(
      msgId: 'msg-${submitCount}000000000',
      pendingCommit: completer.future,
    );
  }

  @override
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    verifyCalls++;
    lastVerifiedMsgId = msgId;
    return verifyResult;
  }
}

class _FakeConnectivityEnv extends ConnectivityEnv {
  bool online;
  int checkOnlineCalls = 0;
  final _ctl = StreamController<bool>.broadcast();

  _FakeConnectivityEnv({this.online = false});

  @override
  bool get isOnline => online;

  @override
  Future<bool> checkOnline() async {
    checkOnlineCalls++;
    return online;
  }

  @override
  Stream<bool> get onOnlineChanged => _ctl.stream;

  void emit(bool next) {
    online = next;
    _ctl.add(next);
  }

  void dispose() => _ctl.close();
}

// --- Lightweight Firestore fakes for FirestoreRepository.submitContact unit tests ---

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  final bool hasPendingWrites;
  @override
  final bool isFromCache;

  const _FakeSnapshotMetadata({required this.hasPendingWrites, this.isFromCache = true});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final bool exists;
  @override
  final SnapshotMetadata metadata;
  final Map<String, dynamic>? _data;

  // ignore: prefer_initializing_formals
  _FakeDocSnapshot({required this.exists, required this.metadata, Map<String, dynamic>? data}) : _data = data;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDocCacheState {
  bool existsInCache = false;
  bool pendingInCache = false;
  bool existsOnServer = false;
  bool pendingOnServer = false;
  Object? serverError;
}

// ignore: subtype_of_sealed_class
class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  @override
  final String id;
  @override
  final String path;
  final _FakeDocCacheState cacheState = _FakeDocCacheState();

  _FakeDocRef(this.id, this.path);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (options?.source == Source.server) {
      if (cacheState.serverError != null) throw cacheState.serverError!;
      return _FakeDocSnapshot(
        exists: cacheState.existsOnServer,
        metadata: _FakeSnapshotMetadata(
          hasPendingWrites: cacheState.pendingOnServer,
          isFromCache: false,
        ),
        data: cacheState.existsOnServer ? {'message': 'hi'} : null,
      );
    }
    return _FakeDocSnapshot(
      exists: cacheState.existsInCache,
      metadata: _FakeSnapshotMetadata(hasPendingWrites: cacheState.pendingInCache),
      data: cacheState.existsInCache ? {'message': 'hi'} : null,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeCollectionRef implements CollectionReference<Map<String, dynamic>> {
  final _FakeDocRef nextDoc;
  _FakeCollectionRef(this.nextDoc);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => nextDoc;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWriteBatch implements WriteBatch {
  final Completer<void> commitCompleter;
  final List<({String path, Map<String, dynamic> data})> writes = [];
  final void Function()? onCommit;

  _FakeWriteBatch(this.commitCompleter, {this.onCommit});

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    writes.add((path: document.path, data: Map<String, dynamic>.from(data as Map)));
  }

  @override
  Future<void> commit() {
    onCommit?.call();
    return commitCompleter.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeContactFirestore implements FirebaseFirestore {
  final _FakeDocRef msgDoc;
  final _FakeDocRef receiptDoc;
  final _FakeDocRef rateDoc;
  final _FakeWriteBatch activeBatch;
  Completer<void> waitForPendingCompleter = Completer<void>()..complete();

  _FakeContactFirestore({
    required this.msgDoc,
    _FakeDocRef? receiptDoc,
    required this.rateDoc,
    required this.activeBatch,
  }) : receiptDoc = receiptDoc ?? _FakeDocRef(msgDoc.id, 'contact_receipts/${msgDoc.id}');

  @override
  WriteBatch batch() => activeBatch;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    if (collectionPath == 'contact_messages') return _FakeCollectionRef(msgDoc);
    if (collectionPath == 'contact_receipts') return _FakeCollectionRef(receiptDoc);
    throw StateError('Unexpected collection: $collectionPath');
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) {
    assert(documentPath == 'meta/contact_rate');
    return rateDoc;
  }

  @override
  Future<void> waitForPendingWrites() => waitForPendingCompleter.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<void> _fillValidContactForm(WidgetTester tester, {required String message}) async {
  final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
  for (final (idx, val) in [(0, 'مينا عاطف'), (1, '01012345678'), (2, 'mina@example.com'), (3, message)]) {
    await tester.ensureVisible(fields.at(idx));
    await tester.enterText(fields.at(idx), val);
  }
  await tester.pumpAndSettle();

  final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(CheckboxListTile));
  await tester.ensureVisible(consent);
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: consent, matching: find.byType(Checkbox)));
  await tester.pumpAndSettle();
  expect(tester.widget<CheckboxListTile>(consent).value, isTrue);
  await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetContactRateLimiterForTest();
  });

  group('FirestoreRepository.submitContact & verifyPendingContactWrites', () {
    test('offline branch polls Source.cache hasPendingWrites and returns queuedOffline without 15s wait', () async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('msgOffline123456', 'contact_messages/msgOffline123456');
      final rateDoc = _FakeDocRef('contact_rate', 'meta/contact_rate');
      final commit = Completer<void>();
      final batch = _FakeWriteBatch(
        commit,
        onCommit: () {
          // Simulate Firestore persisting the batch into local cache before server ack.
          msgDoc.cacheState.existsInCache = true;
          msgDoc.cacheState.pendingInCache = true;
        },
      );
      final db = _FakeContactFirestore(msgDoc: msgDoc, rateDoc: rateDoc, activeBatch: batch);
      final repo = FirestoreRepository(db, seed, isOffline: () => true);

      final result = await repo.submitContact(
        {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello church'},
        lang: 'ar',
      );

      expect(result.isQueuedOffline, isTrue);
      expect(result.msgId, 'msgOffline123456');
      expect(result.pendingCommit, isNotNull);
      expect(batch.writes.map((w) => w.path), [
        'contact_messages/msgOffline123456',
        'meta/contact_rate',
        'contact_receipts/msgOffline123456',
      ]);
      expect(batch.writes.first.data.containsKey('deletedAt'), isTrue);
      expect(batch.writes.first.data['deletedAt'], isNull);
      expect(batch.writes[1].data['lastMsgId'], 'msgOffline123456');
      expect(batch.writes.last.data.keys.toSet(), {'createdAt'});

      var settled = false;
      unawaited(result.pendingCommit!.then((_) => settled = true));
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse);

      commit.complete();
      await result.pendingCommit;
      expect(settled, isTrue);
    });

    test('offline branch returns sent immediately if commit wins before cache poll', () async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('msgFast123456', 'contact_messages/msgFast123456');
      final rateDoc = _FakeDocRef('contact_rate', 'meta/contact_rate');
      final commit = Completer<void>();
      final batch = _FakeWriteBatch(commit, onCommit: () => commit.complete());
      final db = _FakeContactFirestore(msgDoc: msgDoc, rateDoc: rateDoc, activeBatch: batch);
      final repo = FirestoreRepository(db, seed, isOffline: () => true);

      final result = await repo.submitContact(
        {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello church'},
        lang: 'en',
      );

      expect(result.isSent, isTrue);
      expect(result.isQueuedOffline, isFalse);
    });

    test('offline branch keeps waiting on commitFuture when cache polls never observe hasPendingWrites', () async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('msgUnobs123456', 'contact_messages/msgUnobs123456');
      final rateDoc = _FakeDocRef('contact_rate', 'meta/contact_rate');
      final commit = Completer<void>();
      // onCommit leaves cacheState.existsInCache = false, pendingInCache = false.
      final batch = _FakeWriteBatch(commit);
      final db = _FakeContactFirestore(msgDoc: msgDoc, rateDoc: rateDoc, activeBatch: batch);
      final repo = FirestoreRepository(db, seed, isOffline: () => true);

      ContactSubmitResult? result;
      final submitFuture = repo.submitContact(
        {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello church'},
        lang: 'en',
      ).then((r) => result = r);

      // Exhaust the 40 * 25 ms = 1000 ms cache poll window: must NOT resolve as queuedOffline.
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(result, isNull);

      commit.complete();
      await submitFuture;
      expect(result, isNotNull);
      expect(result!.isSent, isTrue);
      expect(result!.isQueuedOffline, isFalse);
    });

    test('verifyPendingContactWrites verifies privacy-preserving contact_receipts doc on server (never reads contact_messages)',
        () async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('m1', 'contact_messages/m1')
        ..cacheState.serverError = FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
          message: 'contact_messages is admin-only',
        );
      final receiptDoc = _FakeDocRef('m1', 'contact_receipts/m1');
      final rateDoc = _FakeDocRef('contact_rate', 'meta/contact_rate');
      final db = _FakeContactFirestore(
        msgDoc: msgDoc,
        receiptDoc: receiptDoc,
        rateDoc: rateDoc,
        activeBatch: _FakeWriteBatch(Completer<void>()),
      );

      var offline = true;
      final repo = FirestoreRepository(db, seed, isOffline: () => offline);

      expect(await repo.verifyPendingContactWrites(msgId: 'm1', timeout: const Duration(milliseconds: 20)), isFalse);

      offline = false;
      // Missing or empty msgId cannot be verified on server.
      expect(await repo.verifyPendingContactWrites(timeout: const Duration(milliseconds: 20)), isFalse);
      expect(await repo.verifyPendingContactWrites(msgId: '   ', timeout: const Duration(milliseconds: 20)), isFalse);

      db.waitForPendingCompleter = Completer<void>(); // hangs
      expect(await repo.verifyPendingContactWrites(msgId: 'm1', timeout: const Duration(milliseconds: 20)), isFalse);

      db.waitForPendingCompleter = Completer<void>()..complete();
      // Server does not have the receipt doc (e.g. rules silently dropped queued write).
      receiptDoc.cacheState.existsOnServer = false;
      expect(await repo.verifyPendingContactWrites(msgId: 'm1', timeout: const Duration(milliseconds: 50)), isFalse);

      // Server read rejected with permission-denied -> cannot prove delivery, returns false.
      receiptDoc.cacheState.serverError = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Missing or insufficient permissions',
      );
      expect(await repo.verifyPendingContactWrites(msgId: 'm1', timeout: const Duration(milliseconds: 50)), isFalse);

      // Server confirms receipt doc exists with no pending writes -> true (even though contact_messages is admin-only).
      receiptDoc.cacheState.serverError = null;
      receiptDoc.cacheState.existsOnServer = true;
      expect(await repo.verifyPendingContactWrites(msgId: 'm1', timeout: const Duration(milliseconds: 50)), isTrue);
    });
  });

  group('ContactQueue UX & restart marker', () {
    testWidgets('offline queued submission writes minimal marker (no PII/text), disables resend, and clears on ack',
        (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: Consumer(builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            final router = ref.watch(routerProvider);
            return MaterialApp.router(
              locale: const Locale('ar'),
              theme: buildTheme(const Locale('ar')),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              routerConfig: router,
            );
          }),
        ),
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      const msgText = 'رسالة اختبار أثناء انقطاع الاتصال';
      await _fillValidContactForm(tester, message: msgText);
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedStatus')), findsOneWidget);
      expect(find.text('تم حفظ رسالتك وستُرسَل تلقائيًا عند عودة الاتصال بالإنترنت — يُرجى إبقاء التطبيق مفتوحًا.'), findsOneWidget);

      // Marker is saved with msgId + timestamp ONLY — never message text, name, phone, or email (ADR-034).
      final sp = await SharedPreferences.getInstance();
      final rawMarker = sp.getString(contactPendingMarkerKey);
      expect(rawMarker, isNotNull);
      final decoded = jsonDecode(rawMarker!) as Map<String, dynamic>;
      expect(decoded.keys.toSet(), {'msgId', 'timestamp'});
      expect(decoded['msgId'], 'msg-1000000000');
      expect(decoded['timestamp'], isA<int>());
      expect(rawMarker, isNot(contains(msgText)));
      expect(rawMarker, isNot(contains('مينا عاطف')));
      expect(rawMarker, isNot(contains('01012345678')));
      expect(rawMarker, isNot(contains('mina@example.com')));

      // Resend must stay disabled while hasPendingWrites is true.
      final btnDuringPending = tester.widget<FilledButton>(find.byKey(const Key('contactSendButton')));
      expect(btnDuringPending.onPressed, isNull);
      expect(container.read(contactQueueProvider).hasPendingWrites, isTrue);

      // Server ack completes pending write -> clears marker, fields, and shows success notice.
      commit.complete();
      await tester.pumpAndSettle();

      expect(sp.getString(contactPendingMarkerKey), isNull);
      expect(container.read(contactQueueProvider).hasPendingWrites, isFalse);
      expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
      expect(find.text(msgText), findsNothing);
    });

    testWidgets('rejected queued send clears marker, preserves draft, and applies local rate limiter', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: Consumer(builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            final router = ref.watch(routerProvider);
            return MaterialApp.router(
              locale: const Locale('ar'),
              theme: buildTheme(const Locale('ar')),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              routerConfig: router,
            );
          }),
        ),
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      const msgText = 'رسالة هامة لا يجب أن تضيع عند رفض الخادم';
      await _fillValidContactForm(tester, message: msgText);
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedStatus')), findsOneWidget);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(contactPendingMarkerKey), isNotNull);

      // Simulate navigating away before server rejects on reconnect.
      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();

      // Server rejects the queued batch (e.g. meta/contact_rate throttle / rules).
      commit.completeError(
        FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
          message: 'Caller throttled by meta/contact_rate',
        ),
      );
      await tester.pumpAndSettle();

      // Marker is cleared on handled rejection.
      expect(sp.getString(contactPendingMarkerKey), isNull);

      // Return to /contact: failure notice is shown and draft text is preserved!
      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedError')), findsOneWidget);
      expect(find.text('تعذّر إرسال رسالتك المحفوظة عند عودة الاتصال — يُرجى مراجعتها والمحاولة مرة أخرى.'), findsOneWidget);
      expect(find.text('مينا عاطف'), findsOneWidget);
      expect(find.text('01012345678'), findsOneWidget);
      expect(find.text('mina@example.com'), findsOneWidget);
      expect(find.text(msgText), findsOneWidget);

      // Resend button is re-enabled, and immediate resend hits the local rate limiter rather than the server.
      final btnAfterReject = tester.widget<FilledButton>(find.byKey(const Key('contactSendButton')));
      expect(btnAfterReject.onPressed, isNotNull);

      repo.queueNext = false;
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(repo.submitCount, 1);
      expect(find.textContaining('الانتظار'), findsOneWidget);

      // Once cooldown passes, resend succeeds.
      resetContactRateLimiterForTest();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(repo.submitCount, 2);
      expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
    });

    testWidgets('_restoreDraft does not overwrite user edits made while queued', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: Consumer(builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            final router = ref.watch(routerProvider);
            return MaterialApp.router(
              locale: const Locale('ar'),
              theme: buildTheme(const Locale('ar')),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              routerConfig: router,
            );
          }),
        ),
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      await _fillValidContactForm(tester, message: 'الرسالة الأصلية المعلقة');
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      // User edits the message field while still on /contact before rejection arrives.
      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      const editedText = 'تعديل المستخدم أثناء الانتظار';
      await tester.enterText(fields.at(3), editedText);
      await tester.pump();

      commit.completeError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'throttled'),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedError')), findsOneWidget);
      expect(find.text(editedText), findsOneWidget);
      expect(find.text('الرسالة الأصلية المعلقة'), findsNothing);
    });

    testWidgets('queued success does not clear edits made to the form after submit', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _fillValidContactForm(tester, message: 'الرسالة الأولى المعلقة');
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      // User starts composing a follow-up message while the first is still queued.
      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      const nextDraft = 'مسودة رسالة جديدة بعد الإرسال';
      await tester.enterText(fields.at(3), nextDraft);
      await tester.pump();

      // Queued message succeeds -> shows sent banner, keeps the user's new edits intact.
      commit.complete();
      await tester.pumpAndSettle();

      expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
      expect(find.text(nextDraft), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('contactSendButton'))).onPressed, isNotNull);
    });

    testWidgets('immediate online success records submission once in rate limiter (3 allowed, 4th throttled)',
        (tester) async {
      resetContactRateLimiterForTest(minInterval: Duration.zero, maxPerWindow: 3);
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)..queueNext = false;
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var i = 1; i <= 3; i++) {
        await _fillValidContactForm(tester, message: 'رسالة سريعة رقم $i للتحقق من الحد');
        await tester.tap(find.byKey(const Key('contactSendButton')));
        await tester.pumpAndSettle();
        expect(repo.submitCount, i);
        expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
      }

      await _fillValidContactForm(tester, message: 'رسالة رابعة يجب إيقافها بالحد المحلي');
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(repo.submitCount, 3);
      expect(find.textContaining('الانتظار'), findsOneWidget);
    });

    testWidgets('shows unverified previous notice on restart when marker exists, and dismiss clears marker',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        contactPendingMarkerKey: jsonEncode({'msgId': 'prev-msg-1', 'timestamp': 1700000000000}),
      });
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)..verifyResult = false;
      final env = _FakeConnectivityEnv(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => env.onOnlineChanged),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactUnverifiedNotice')), findsOneWidget);
      expect(find.text('قد لا تكون رسالتك السابقة قد أُرسلت — يُرجى الاتصال بالكنيسة للتأكد.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('dismissUnverifiedContactButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactUnverifiedNotice')), findsNothing);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(contactPendingMarkerKey), isNull);
    });

    testWidgets('auto-clears unverified marker on restart when online and pending writes verify cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        contactPendingMarkerKey: jsonEncode({'msgId': 'prev-msg-2', 'timestamp': 1700000000000}),
      });
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)..verifyResult = true;
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: buildTheme(const Locale('en')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.verifyCalls, 1);
      expect(repo.lastVerifiedMsgId, 'prev-msg-2');
      expect(find.byKey(const Key('contactUnverifiedNotice')), findsNothing);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(contactPendingMarkerKey), isNull);
    });
  });

  group('#111 Contact form online permission-denied 11s once-retry', () {
    test('FirestoreRepository.submitContact mints a fresh doc ID and lastMsgId on each retry attempt', () async {
      final seed = _loadSeed();
      final docIds = ['freshIdFirst001', 'freshIdRetry002'];
      var docIndex = 0;
      final recordedLastMsgIds = <String>[];

      final rateDoc = _FakeDocRef('contact_rate', 'meta/contact_rate');
      final firstCommit = Completer<void>()
        ..completeError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'denied'));
      final secondCommit = Completer<void>()..complete();
      final batches = [
        _FakeWriteBatch(firstCommit),
        _FakeWriteBatch(secondCommit),
      ];
      var batchIndex = 0;

      final db = _SeqContactFirestore(
        nextMsgDoc: () {
          final id = docIds[docIndex++];
          return _FakeDocRef(id, 'contact_messages/$id');
        },
        rateDoc: rateDoc,
        nextBatch: () => batches[batchIndex++],
      );
      final repo = FirestoreRepository(db, seed, isOffline: () => false);

      await expectLater(
        () => repo.submitContact({'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello church'},
            lang: 'ar'),
        throwsA(isA<FirebaseException>().having((e) => e.code, 'code', 'permission-denied')),
      );
      recordedLastMsgIds.add(batches[0].writes[1].data['lastMsgId'] as String);

      final second = await repo.submitContact(
        {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello church'},
        lang: 'ar',
      );
      recordedLastMsgIds.add(batches[1].writes[1].data['lastMsgId'] as String);

      expect(second.isSent, isTrue);
      expect(recordedLastMsgIds, ['freshIdFirst001', 'freshIdRetry002']);
      expect(batches[0].writes.first.path, 'contact_messages/freshIdFirst001');
      expect(batches[0].writes.last.path, 'contact_receipts/freshIdFirst001');
      expect(batches[1].writes.first.path, 'contact_messages/freshIdRetry002');
      expect(batches[1].writes.last.path, 'contact_receipts/freshIdRetry002');
    });

    testWidgets('waits 11s keeping Sending… & draft, then retries once and clears form on success', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = false
        ..scriptedFailures.add(
          FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions'),
        );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const msgText = 'رسالة أثناء زحمة إرسال متزامنة';
      await _fillValidContactForm(tester, message: msgText);
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pump();

      // Attempt 1 failed with permission-denied -> waiting 11 s with draft preserved,
      // «جارٍ الإرسال…» on the button, and immediate live countdown notice (no "busy" wording).
      expect(repo.submitCount, 1);
      expect(find.text('جارٍ الإرسال…'), findsOneWidget);
      expect(find.text(msgText), findsOneWidget);
      final retryBanner = find.byKey(const Key('contactStatusBanner'));
      expect(retryBanner, findsOneWidget);
      expect(find.descendant(of: retryBanner, matching: find.textContaining('١١')), findsOneWidget);
      final retryBannerText =
          tester.widget<Text>(find.descendant(of: retryBanner, matching: find.byType(Text))).data!;
      expect(retryBannerText.toLowerCase(), isNot(contains('busy')));
      expect(retryBannerText, isNot(contains('مشغول')));
      expect(tester.widget<FilledButton>(find.byKey(const Key('contactSendButton'))).onPressed, isNull);

      // At 10 s it must still be waiting (no second attempt yet), countdown at ١.
      await tester.pump(const Duration(seconds: 10));
      expect(repo.submitCount, 1);
      expect(find.text('جارٍ الإرسال…'), findsOneWidget);
      expect(find.text(msgText), findsOneWidget);
      expect(find.descendant(of: retryBanner, matching: find.textContaining('١')), findsOneWidget);

      // At 11 s the single retry fires and succeeds.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(repo.submitCount, 2);
      expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
      expect(find.text(msgText), findsNothing);
    });

    testWidgets('when the single retry also throws permission-denied, shows clear non-busy error and keeps draft (AR & EN, 320px)',
        (tester) async {
      for (final (locale, width) in [(const Locale('ar'), 320.0), (const Locale('en'), 1400.0)]) {
        resetContactRateLimiterForTest();
        final seed = _loadSeed();
        final repo = _QueuedContactRepo(seed)
          ..queueNext = false
          ..scriptedFailures.addAll([
            FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions'),
            FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions'),
          ]);
        final env = _FakeConnectivityEnv(online: true);
        addTearDown(env.dispose);

        await tester.binding.setSurfaceSize(Size(width, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('${locale.languageCode}-$width'),
            overrides: [
              firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
              repositoryProvider.overrideWithValue(repo),
              featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
              settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
              dailyVersesProvider.overrideWith((_) async => const []),
              connectivityEnvProvider.overrideWithValue(env),
              connectivityProvider.overrideWith((_) => Stream.value(true)),
            ],
            child: MaterialApp(
              locale: locale,
              theme: buildTheme(locale),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
            ),
          ),
        );
        await tester.pumpAndSettle();

        const msgText = 'رسالة قد تفشل في التحقق أو بعد المحاولة الثانية';
        await _fillValidContactForm(tester, message: msgText);
        await tester.tap(find.byKey(const Key('contactSendButton')));
        await tester.pump();
        expect(repo.submitCount, 1);
        final waitBanner = find.byKey(const Key('contactStatusBanner'));
        expect(waitBanner, findsOneWidget);
        expect(
          find.descendant(of: waitBanner, matching: find.textContaining(locale.languageCode == 'ar' ? '١١' : '11')),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();

        // Strictly 1 retry (2 total calls), clear error banner, NO "busy" wording, draft intact, button re-enabled.
        expect(repo.submitCount, 2);
        expect(tester.takeException(), isNull);
        final bannerFinder = find.byKey(const Key('contactStatusBanner'));
        expect(bannerFinder, findsOneWidget);
        final bannerText = tester.widget<Text>(find.descendant(of: bannerFinder, matching: find.byType(Text))).data!;
        expect(bannerText.toLowerCase(), isNot(contains('busy')));
        expect(bannerText, isNot(contains('مشغول')));
        expect(find.text('مينا عاطف'), findsOneWidget);
        expect(find.text('01012345678'), findsOneWidget);
        expect(find.text('mina@example.com'), findsOneWidget);
        expect(find.text(msgText), findsOneWidget);
        expect(tester.widget<FilledButton>(find.byKey(const Key('contactSendButton'))).onPressed, isNotNull);
      }
    });

    testWidgets('non-permission-denied error fails immediately without 11s retry', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = false
        ..scriptedFailures.add(StateError('unexpected network failure'));
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const msgText = 'رسالة تفشل بخطأ غير متعلق بالصلاحيات';
      await _fillValidContactForm(tester, message: msgText);
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(repo.submitCount, 1);
      expect(find.byKey(const Key('contactStatusBanner')), findsOneWidget);
      expect(find.text(msgText), findsOneWidget);
    });

    testWidgets('disposing ContactForm mid-11s retry wait cancels timer and skips second submit', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = false
        ..scriptedFailures.add(
          FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions'),
        );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _fillValidContactForm(tester, message: 'رسالة قبل الخروج من الصفحة');
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pump();
      expect(repo.submitCount, 1);

      // Navigate away / unmount ContactForm before 11 s completes.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 12));
      expect(repo.submitCount, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('editing form mid-11s retry wait preserves new edits when retry succeeds', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = false
        ..scriptedFailures.add(
          FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions'),
        );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _fillValidContactForm(tester, message: 'الرسالة الأولى قبل التعديل');
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pump();
      expect(repo.submitCount, 1);

      // User edits the message during the 11 s retry wait.
      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      const newDraft = 'مسودة رسالة ثانية أثناء الانتظار';
      await tester.enterText(fields.at(3), newDraft);
      await tester.pump();

      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();

      expect(repo.submitCount, 2);
      expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
      expect(find.text(newDraft), findsOneWidget);
    });
  });

  group('ContactQueue call-count & listener parity', () {
    test('immediate online submit notifies listener once (sent) with 0 verify/checkOnline calls', () async {
      SharedPreferences.setMockInitialValues({});
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)..queueNext = false;
      final env = _FakeConnectivityEnv(online: true);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(env),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
        ],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      final phases = <ContactQueuePhase>[];
      container.listen<ContactQueueState>(
        contactQueueProvider,
        (_, next) => phases.add(next.phase),
      );
      await Future<void>.delayed(Duration.zero);

      final result = await container.read(contactQueueProvider.notifier).submit(
            const ContactSubmissionRequest(
              payload: {'name': 'Mina', 'message': 'Hi'},
              lang: 'ar',
              draft: ContactDraft(name: 'Mina', message: 'Hi'),
            ),
          );
      await Future<void>.delayed(Duration.zero);

      expect(result.isSent, isTrue);
      expect(phases, [ContactQueuePhase.sent]);
      expect(env.checkOnlineCalls, 0);
      expect(repo.verifyCalls, 0);
    });

    test('offline queued submit -> ack notifies listeners (pending, sent) with 0 verify/checkOnline calls', () async {
      SharedPreferences.setMockInitialValues({});
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(env),
          connectivityProvider.overrideWith((_) => Stream.value(false)),
        ],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      final phases = <ContactQueuePhase>[];
      container.listen<ContactQueueState>(
        contactQueueProvider,
        (_, next) => phases.add(next.phase),
      );
      await Future<void>.delayed(Duration.zero);

      final result = await container.read(contactQueueProvider.notifier).submit(
            const ContactSubmissionRequest(
              payload: {'name': 'Mina', 'message': 'Offline'},
              lang: 'ar',
              draft: ContactDraft(name: 'Mina', message: 'Offline'),
            ),
          );
      expect(result.isQueuedOffline, isTrue);

      commit.complete();
      await Future<void>.delayed(Duration.zero);

      expect(phases, [ContactQueuePhase.pending, ContactQueuePhase.sent]);
      expect(env.checkOnlineCalls, 0);
      expect(repo.verifyCalls, 0);
    });

    test('reconnect-verify flow checks online, verifies once, and toggles hasUnverifiedPrevious true -> false',
        () async {
      SharedPreferences.setMockInitialValues({
        contactPendingMarkerKey: jsonEncode({'msgId': 'prev-msg-3', 'timestamp': 1700000000000}),
      });
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)..verifyResult = true;
      final env = _FakeConnectivityEnv(online: false);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(env),
          connectivityProvider.overrideWith((_) => env.onOnlineChanged),
        ],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      final unverifiedFlags = <bool>[];
      container.listen<ContactQueueState>(
        contactQueueProvider,
        (_, next) => unverifiedFlags.add(next.hasUnverifiedPrevious),
      );

      env.emit(false);
      await _flushAsyncSteps();
      expect(unverifiedFlags, [true]);
      expect(env.checkOnlineCalls, 1);
      expect(repo.verifyCalls, 0);

      env.emit(true);
      await _flushAsyncSteps();

      expect(unverifiedFlags, [true, false]);
      expect(env.checkOnlineCalls, 3);
      expect(repo.verifyCalls, 1);
    });

    test('offline queued submit -> rejection notifies listeners (pending, failed) with 0 verify/checkOnline calls',
        () async {
      SharedPreferences.setMockInitialValues({});
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(env),
          connectivityProvider.overrideWith((_) => Stream.value(false)),
        ],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      final phases = <ContactQueuePhase>[];
      container.listen<ContactQueueState>(
        contactQueueProvider,
        (_, next) => phases.add(next.phase),
      );
      await _flushAsyncSteps();

      var rejectedCalls = 0;
      final result = await container.read(contactQueueProvider.notifier).submit(
            ContactSubmissionRequest(
              payload: const {'name': 'Mina', 'message': 'Offline reject'},
              lang: 'ar',
              draft: const ContactDraft(name: 'Mina', message: 'Offline reject'),
              onRejected: () => rejectedCalls++,
            ),
          );
      expect(result.isQueuedOffline, isTrue);

      commit.completeError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'throttled'),
      );
      await _flushAsyncSteps();

      expect(phases, [ContactQueuePhase.pending, ContactQueuePhase.failed]);
      expect(rejectedCalls, 1);
      expect(env.checkOnlineCalls, 0);
      expect(repo.verifyCalls, 0);
    });

    test('PendingContactMarkerStore caches SharedPreferences loader across has/save/clear (3 -> 1)', () async {
      SharedPreferences.setMockInitialValues({});
      var loadCalls = 0;
      final store = PendingContactMarkerStore(() {
        loadCalls++;
        return SharedPreferences.getInstance();
      });

      expect(await store.has(), isFalse);
      await store.save('msg-cache-1');
      expect(await store.has(), isTrue);
      await store.clear();
      expect(await store.has(), isFalse);
      expect(loadCalls, 1);
    });

    test('PendingContactMarkerStore resets cached future on failure so subsequent calls retry', () async {
      SharedPreferences.setMockInitialValues({});
      var loadCalls = 0;
      final store = PendingContactMarkerStore(() async {
        loadCalls++;
        if (loadCalls == 1) throw StateError('transient storage failure');
        return SharedPreferences.getInstance();
      });

      expect(await store.has(), isFalse);
      await store.save('msg-retry-1');
      expect(await store.has(), isTrue);
      expect(loadCalls, 2);
    });

    test('PendingContactMarkerStore.has() skips SharedPreferences on web when localStorage key is absent or empty',
        () async {
      SharedPreferences.setMockInitialValues({});
      var loadCalls = 0;
      String? rawValue;
      final store = PendingContactMarkerStore.forTest(
        isWeb: true,
        loadPrefs: () {
          loadCalls++;
          return SharedPreferences.getInstance();
        },
        readWebRaw: (key) {
          expect(key, contactPendingMarkerKey);
          return rawValue;
        },
      );

      rawValue = null;
      expect(await store.has(), isFalse);
      expect(loadCalls, 0);

      rawValue = '';
      expect(await store.has(), isFalse);
      expect(loadCalls, 0);
    });

    test('PendingContactMarkerStore.has() catches web localStorage errors without calling SharedPreferences',
        () async {
      var loadCalls = 0;
      final store = PendingContactMarkerStore.forTest(
        isWeb: true,
        loadPrefs: () {
          loadCalls++;
          return SharedPreferences.getInstance();
        },
        readWebRaw: (_) => throw StateError('SecurityError'),
      );

      expect(await store.has(), isFalse);
      expect(loadCalls, 0);
    });

    test('PendingContactMarkerStore.has() reads SharedPreferences on web when localStorage key is present', () async {
      SharedPreferences.setMockInitialValues({
        contactPendingMarkerKey: jsonEncode({'msgId': 'web-1', 'timestamp': 1700000000000}),
      });
      var loadCalls = 0;
      final store = PendingContactMarkerStore.forTest(
        isWeb: true,
        loadPrefs: () {
          loadCalls++;
          return SharedPreferences.getInstance();
        },
        readWebRaw: (_) => '"{\\"msgId\\":\\"web-1\\"}"',
      );

      expect(await store.has(), isTrue);
      expect(loadCalls, 1);

      await store.clear();
      expect(await SharedPreferences.getInstance().then((sp) => sp.getString(contactPendingMarkerKey)), isNull);
    });

    testWidgets('AppShell defers contactQueueProvider initialization until ContentReady.whenIdle completes',
        (tester) async {
      CairoTime.ensureInitialized();
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      void Function()? pendingIdle;
      ContentReady.debugAfterIdleOverride = (cb) => pendingIdle = cb;

      var queueBuilds = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
            contactQueueProvider.overrideWith(() => _TrackingContactQueueNotifier(() => queueBuilds++)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const AppShell(
              location: '/',
              isWeb: false,
              child: Text('Home'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(queueBuilds, 0);

      ContentReady.signal();
      await tester.pump();
      expect(pendingIdle, isNotNull);
      expect(queueBuilds, 0);

      pendingIdle!();
      await tester.pump();
      expect(queueBuilds, 1);
    });

    testWidgets('AppShell skips contactQueueProvider read if unmounted before ContentReady.whenIdle', (tester) async {
      CairoTime.ensureInitialized();
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);

      void Function()? pendingIdle;
      ContentReady.debugAfterIdleOverride = (cb) => pendingIdle = cb;

      var queueBuilds = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
            contactQueueProvider.overrideWith(() => _TrackingContactQueueNotifier(() => queueBuilds++)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const AppShell(
              location: '/',
              isWeb: false,
              child: Text('Home'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      ContentReady.signal();
      pendingIdle?.call();
      await tester.pump();

      expect(queueBuilds, 0);
    });
  });

  group('PR-13.4b Contextual post-submit confirmation, retry notice, and banner scroll', () {
    Future<void> pumpContextualForm(
      WidgetTester tester, {
      required SeedData seed,
      required _QueuedContactRepo repo,
      required _FakeConnectivityEnv env,
      Locale locale = const Locale('ar'),
      Size surfaceSize = const Size(400, 960),
      Stream<ContactSettings>? contactSettingsStream,
      ScrollController? scrollController,
      bool disableAnimations = false,
    }) async {
      await tester.binding.setSurfaceSize(surfaceSize);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey('ctx-${locale.languageCode}-${surfaceSize.height}-$disableAnimations'),
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            if (contactSettingsStream != null)
              contactSettingsProvider.overrideWith((_) => contactSettingsStream),
            dailyVersesProvider.overrideWith((_) async => const []),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 12, 10, 12 * 60).toUtc())),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(env.online)),
          ],
          child: MaterialApp(
            locale: locale,
            theme: buildTheme(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                controller: scrollController,
                child: const ContactForm(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    test('ContactQueueNotifier preserves non-PII ContactSubmissionSummary across immediate and offline-synced transitions',
        () async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)..queueNext = false;
      final env = _FakeConnectivityEnv(online: true);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(env),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
        ],
      );
      addTearDown(() {
        env.dispose();
        container.dispose();
      });

      const bookingDraft = ContactDraft(
        name: 'مينا',
        phone: '01012345678',
        message: 'طلب حجز قاعة',
        slot: 'c2',
        bookingType: 'wedding',
        preferredDate: '2026-12-20',
        consented: true,
      );

      // Immediate online send preserves summary and drops draft (no PII).
      await container.read(contactQueueProvider.notifier).submit(
            const ContactSubmissionRequest(
              payload: {'category': 'c2', 'kind': 'booking', 'message': 'طلب حجز قاعة'},
              lang: 'ar',
              draft: bookingDraft,
            ),
          );
      final onlineState = container.read(contactQueueProvider);
      expect(onlineState.phase, ContactQueuePhase.sent);
      expect(onlineState.draft, isNull);
      expect(
        onlineState.summary,
        const ContactSubmissionSummary(
          anonymous: false,
          slot: 'c2',
          bookingType: 'wedding',
          preferredDate: '2026-12-20',
        ),
      );

      // Offline queued -> synced preserves anonymous summary and drops draft.
      final commit = Completer<void>();
      repo
        ..queueNext = true
        ..nextCommit = commit;
      const anonDraft = ContactDraft(
        message: 'شكوى مجهولة',
        slot: 'c3',
        anonymous: true,
        consented: true,
      );
      await container.read(contactQueueProvider.notifier).submit(
            const ContactSubmissionRequest(
              payload: {'category': 'c3', 'kind': 'complaint', 'anonymous': true, 'message': 'شكوى مجهولة'},
              lang: 'ar',
              draft: anonDraft,
            ),
          );
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.pending);
      expect(
        container.read(contactQueueProvider).summary,
        const ContactSubmissionSummary(anonymous: true, slot: 'c3'),
      );

      commit.complete();
      await _flushAsyncSteps();
      final syncedState = container.read(contactQueueProvider);
      expect(syncedState.phase, ContactQueuePhase.sent);
      expect(syncedState.draft, isNull);
      expect(syncedState.summary, const ContactSubmissionSummary(anonymous: true, slot: 'c3'));
    });

    testWidgets('online anonymous submission shows non-reply confirmation in AR and EN', (tester) async {
      for (final (locale, complaintLabel, expectedCopy) in [
        (
          const Locale('ar'),
          'شكوى',
          'تم إرسال رسالتك دون ذكر الاسم. شكرًا لك؛ لن نتمكن من الرد عليك لعدم حفظ بيانات تواصل.',
        ),
        (
          const Locale('en'),
          'Complaint',
          'Your anonymous message has been sent. Thank you — no contact details were stored, so we cannot reply.',
        ),
      ]) {
        resetContactRateLimiterForTest();
        final seed = _loadSeed();
        final repo = _QueuedContactRepo(seed)..queueNext = false;
        final env = _FakeConnectivityEnv(online: true);
        addTearDown(env.dispose);

        await pumpContextualForm(tester, seed: seed, repo: repo, env: env, locale: locale);

        // Select complaint category and enable anonymous switch.
        await tester.tap(find.byKey(const Key('contactCategory')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(complaintLabel).last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('anonSwitch')));
        await tester.pumpAndSettle();

        final visibleFields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
        expect(visibleFields, findsOneWidget);
        await tester.enterText(visibleFields.first, 'رسالة مجهولة للمتابعة فقط');
        await tester.pumpAndSettle();

        final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(Checkbox));
        await tester.ensureVisible(consent);
        await tester.tap(consent);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
        await tester.tap(find.byKey(const Key('contactSendButton')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('contactStatusBanner')), findsOneWidget);
        expect(find.text(expectedCopy), findsOneWidget);
        expect(find.textContaining('سنتواصل معك'), findsNothing);
        expect(find.textContaining('get back to you'), findsNothing);
      }
    });

    testWidgets('offline-synced anonymous submission shows anonymous confirmation after commit', (tester) async {
      final seed = _loadSeed();
      final commit = Completer<void>();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = true
        ..nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      addTearDown(env.dispose);

      await pumpContextualForm(tester, seed: seed, repo: repo, env: env, locale: const Locale('ar'));

      await tester.tap(find.byKey(const Key('contactCategory')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('اقتراح').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('anonSwitch')));
      await tester.pumpAndSettle();

      final visibleFields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await tester.enterText(visibleFields.first, 'اقتراح مجهول أثناء انقطاع الإنترنت');
      await tester.pumpAndSettle();

      final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(Checkbox));
      await tester.ensureVisible(consent);
      await tester.tap(consent);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedStatus')), findsOneWidget);

      commit.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactStatusBanner')), findsOneWidget);
      expect(
        find.text('تم إرسال رسالتك دون ذكر الاسم. شكرًا لك؛ لن نتمكن من الرد عليك لعدم حفظ بيانات تواصل.'),
        findsOneWidget,
      );
    });

    testWidgets('online and offline-synced hall booking confirmations summarize occasion and date (AR & EN)',
        (tester) async {
      for (final (locale, categoryLabel, expectedText, offline) in [
        (
          const Locale('ar'),
          'حجز قاعة',
          'تم إرسال طلب حجز (فرح) بتاريخ ٢٠ ديسمبر ٢٠٢٦. سيتواصل معك مكتب الكنيسة لتأكيد الموعد.',
          false,
        ),
        (
          const Locale('en'),
          'Hall booking',
          'Booking request (Wedding) for 20 Dec 2026 sent. The church office will contact you to confirm.',
          true,
        ),
      ]) {
        resetContactRateLimiterForTest();
        final seed = _loadSeed();
        final commit = Completer<void>();
        final repo = _QueuedContactRepo(seed)
          ..queueNext = offline
          ..nextCommit = offline ? commit : null;
        final env = _FakeConnectivityEnv(online: !offline);
        addTearDown(env.dispose);

        await pumpContextualForm(
          tester,
          seed: seed,
          repo: repo,
          env: env,
          locale: locale,
          surfaceSize: const Size(600, 960),
        );

        // Choose hall booking category.
        await tester.tap(find.byKey(const Key('contactCategory')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(categoryLabel).last);
        await tester.pumpAndSettle();

        // Pick wedding subtype.
        await tester.tap(find.byKey(const ValueKey('subtype-wedding')));
        await tester.pumpAndSettle();

        // Pick preferred date 2026-12-20 via date picker.
        await tester.tap(find.byKey(const Key('preferredDate')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('20'));
        await tester.pumpAndSettle();
        final okLabel = locale.languageCode == 'ar' ? 'حسنًا' : 'OK';
        await tester.tap(find.text(okLabel));
        await tester.pumpAndSettle();

        // Pick preferred time via time picker (required by ADR-178).
        await tester.tap(find.byKey(const Key('preferredTime')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(okLabel));
        await tester.pumpAndSettle();

        // Visible text fields: preferredDate(0), preferredTime(1), name(2), phone(3), email(4), message(5).
        final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
        await tester.ensureVisible(fields.at(2));
        await tester.enterText(fields.at(2), 'مينا عاطف');
        await tester.ensureVisible(fields.at(3));
        await tester.enterText(fields.at(3), '01012345678');
        await tester.ensureVisible(fields.at(5));
        await tester.enterText(fields.at(5), 'طلب حجز قاعة للمناسبة');
        await tester.pumpAndSettle();

        final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(Checkbox));
        await tester.ensureVisible(consent);
        await tester.tap(consent);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
        await tester.tap(find.byKey(const Key('contactSendButton')));
        await tester.pumpAndSettle();

        if (offline) {
          expect(find.byKey(const Key('contactQueuedStatus')), findsOneWidget);
          commit.complete();
          await tester.pumpAndSettle();
        }

        expect(find.byKey(const Key('contactStatusBanner')), findsOneWidget);
        expect(find.text(expectedText), findsOneWidget);
      }
    });

    testWidgets('mid-queue category/subtype removal falls back gracefully and preserves user edits', (tester) async {
      final seed = _loadSeed();
      final commit = Completer<void>();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = true
        ..nextCommit = commit;
      final env = _FakeConnectivityEnv(online: false);
      final settingsCtl = StreamController<ContactSettings>.broadcast();
      addTearDown(() {
        env.dispose();
        settingsCtl.close();
      });

      const initialSettings = ContactSettings([
        ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General inquiry', order: 10),
        ContactCategory(
          slot: 'c2',
          labelAr: 'حجز قاعة',
          labelEn: 'Hall booking',
          kind: ContactKinds.booking,
          order: 20,
          subtypes: [ContactSubtype('gala', 'حفل خاص', 'Special gala')],
        ),
      ]);

      await pumpContextualForm(
        tester,
        seed: seed,
        repo: repo,
        env: env,
        locale: const Locale('en'),
        surfaceSize: const Size(600, 960),
        contactSettingsStream: settingsCtl.stream,
      );
      settingsCtl.add(initialSettings);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('contactCategory')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hall booking').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('subtype-gala')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredTime')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await tester.enterText(fields.at(2), 'Mina Atef');
      await tester.enterText(fields.at(3), '01012345678');
      await tester.enterText(fields.at(5), 'Initial booking notes');
      await tester.pumpAndSettle();

      final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(Checkbox));
      await tester.ensureVisible(consent);
      await tester.tap(consent);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('contactQueuedStatus')), findsOneWidget);

      // Visitor edits message while queued, and admin removes the booking category mid-queue.
      await tester.enterText(fields.at(5), 'Draft for a follow-up message');
      await tester.pumpAndSettle();
      settingsCtl.add(const ContactSettings([
        ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General inquiry', order: 10),
      ]));
      await tester.pumpAndSettle();

      commit.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('contactStatusBanner')), findsOneWidget);
      expect(
        find.text('Booking request (gala) for 20 Dec 2026 sent. The church office will contact you to confirm.'),
        findsOneWidget,
      );
      expect(find.text('Draft for a follow-up message'), findsOneWidget);
    });

    testWidgets('English 11s permission-denied retry shows live countdown banner without busy wording', (tester) async {
      final seed = _loadSeed();
      final repo = _QueuedContactRepo(seed)
        ..queueNext = false
        ..scriptedFailures.add(
          FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing permissions'),
        );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await pumpContextualForm(tester, seed: seed, repo: repo, env: env, locale: const Locale('en'));

      await _fillValidContactForm(tester, message: 'Message hitting throttle window');
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pump();

      expect(repo.submitCount, 1);
      final retryBanner = find.byKey(const Key('contactStatusBanner'));
      expect(retryBanner, findsOneWidget);
      final retryText = tester.widget<Text>(find.descendant(of: retryBanner, matching: find.byType(Text))).data!;
      expect(retryText, contains('Retrying send in 11s'));
      expect(retryText.toLowerCase(), isNot(contains('busy')));
      expect(find.text('Sending…'), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();

      expect(repo.submitCount, 2);
      expect(find.text('Message sent. Thank you — we will get back to you soon.'), findsOneWidget);
    });

    testWidgets('status banner scrolls into view when it appears in a short viewport (respecting disableAnimations)',
        (tester) async {
      for (final disableAnimations in [false, true]) {
        resetContactRateLimiterForTest();
        final seed = _loadSeed();
        final repo = _QueuedContactRepo(seed)..queueNext = false;
        final env = _FakeConnectivityEnv(online: true);
        final scrollController = ScrollController();
        addTearDown(() {
          env.dispose();
          scrollController.dispose();
        });

        await pumpContextualForm(
          tester,
          seed: seed,
          repo: repo,
          env: env,
          locale: const Locale('ar'),
          surfaceSize: const Size(390, 460),
          scrollController: scrollController,
          disableAnimations: disableAnimations,
        );

        await _fillValidContactForm(tester, message: 'رسالة لاختبار التمرير التلقائي');

        // Scroll back to the top so the bottom status banner will render off-screen when created.
        scrollController.jumpTo(0);
        await tester.pumpAndSettle();
        expect(scrollController.offset, 0);

        // Trigger submit directly via the button's onPressed to simulate tapping while scrolled near top
        // or when the newly inserted status banner expands below the viewport fold.
        final btn = tester.widget<FilledButton>(find.byKey(const Key('contactSendButton')));
        btn.onPressed!.call();
        await tester.pumpAndSettle();

        final bannerFinder = find.byKey(const Key('contactStatusBanner'));
        expect(bannerFinder, findsOneWidget);
        expect(scrollController.offset, greaterThan(0));
        final bannerRect = tester.getRect(bannerFinder);
        expect(bannerRect.top, greaterThanOrEqualTo(0));
        expect(bannerRect.bottom, lessThanOrEqualTo(460));
      }
    });
  });

  group('ADR-181 Lie-fi 15-second contact timeout queued-offline handoff', () {
    FirestoreRepository makeLieFiRepo({
      required SeedData seed,
      required _FakeDocRef msgDoc,
      required Completer<void> commit,
      required bool queueInCache,
      Duration timeout = FirestoreRepository.defaultContactSubmitTimeout,
    }) {
      final rateDoc = _FakeDocRef('contact_rate', 'meta/contact_rate');
      final batch = _FakeWriteBatch(
        commit,
        onCommit: () {
          if (queueInCache) {
            msgDoc.cacheState.existsInCache = true;
            msgDoc.cacheState.pendingInCache = true;
          }
        },
      );
      final db = _FakeContactFirestore(msgDoc: msgDoc, rateDoc: rateDoc, activeBatch: batch);
      return FirestoreRepository(db, seed, isOffline: () => false, contactSubmitTimeout: timeout);
    }

    test('online 15s timeout with locally queued pending write returns queuedOffline instead of throwing', () {
      final seed = _loadSeed();
      fakeAsync((async) {
        final msgDoc = _FakeDocRef('msgLieFi123456', 'contact_messages/msgLieFi123456');
        final commit = Completer<void>();
        final repo = makeLieFiRepo(seed: seed, msgDoc: msgDoc, commit: commit, queueInCache: true);

        ContactSubmitResult? result;
        Object? error;
        unawaited(
          repo
              .submitContact(
                {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Slow network test'},
                lang: 'ar',
              )
              .then((r) => result = r, onError: (Object e) => error = e),
        );

        // Must not fire before the 15-second online timeout elapses.
        async.elapse(const Duration(seconds: 14));
        expect(result, isNull);
        expect(error, isNull);

        // At 15s, TimeoutException triggers _waitForPendingWrite (Source.cache) -> queuedOffline.
        async.elapse(const Duration(seconds: 1));
        expect(error, isNull);
        expect(result, isNotNull);
        expect(result!.isQueuedOffline, isTrue);
        expect(result!.msgId, 'msgLieFi123456');
        expect(result!.pendingCommit, isNotNull);

        var settled = false;
        unawaited(result!.pendingCommit!.then((_) => settled = true));
        async.flushMicrotasks();
        expect(settled, isFalse);

        commit.complete();
        async.flushMicrotasks();
        expect(settled, isTrue);
      });
    });

    test('online timeout without local pending write throws TimeoutException and absorbs late commit rejection',
        () async {
      final seed = _loadSeed();
      final unhandledErrors = <Object>[];

      await runZonedGuarded(() async {
        final msgDoc = _FakeDocRef('msgUnqueued123', 'contact_messages/msgUnqueued123');
        final commit = Completer<void>();
        final repo = makeLieFiRepo(
          seed: seed,
          msgDoc: msgDoc,
          commit: commit,
          queueInCache: false,
          timeout: const Duration(milliseconds: 20),
        );

        await expectLater(
          repo.submitContact(
            {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Unqueued timeout'},
            lang: 'ar',
          ),
          throwsA(isA<TimeoutException>()),
        );

        // Late rejection on the orphaned commitFuture must never leak as an unhandled zone error.
        commit.completeError(
          FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'offline'),
        );
        await _flushAsyncSteps();
      }, (error, _) => unhandledErrors.add(error));

      expect(unhandledErrors, isEmpty);
    });

    test('ContactQueueNotifier persists marker, enters pending, and resolves to sent on late lie-fi commit success',
        () async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('msgLieFiSent01', 'contact_messages/msgLieFiSent01');
      final commit = Completer<void>();
      final repo = makeLieFiRepo(
        seed: seed,
        msgDoc: msgDoc,
        commit: commit,
        queueInCache: true,
        timeout: const Duration(milliseconds: 20),
      );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(env),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
        ],
      );
      addTearDown(container.dispose);

      var syncedCalls = 0;
      const draft = ContactDraft(name: 'Mina', phone: '01012345678', message: 'Lie-fi message', consented: true);
      final result = await container.read(contactQueueProvider.notifier).submit(
            ContactSubmissionRequest(
              payload: const {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Lie-fi message'},
              lang: 'ar',
              draft: draft,
              onSynced: () => syncedCalls++,
            ),
          );

      expect(result.isQueuedOffline, isTrue);
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.pending);
      expect(container.read(contactQueueProvider).hasPendingWrites, isTrue);

      final sp = await SharedPreferences.getInstance();
      final rawMarker = sp.getString(contactPendingMarkerKey);
      expect(rawMarker, isNotNull);
      final decoded = jsonDecode(rawMarker!) as Map<String, dynamic>;
      expect(decoded.keys.toSet(), {'msgId', 'timestamp'});
      expect(decoded['msgId'], 'msgLieFiSent01');
      expect(rawMarker, isNot(contains('Lie-fi message')));

      commit.complete();
      await _flushAsyncSteps();

      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.sent);
      expect(container.read(contactQueueProvider).hasPendingWrites, isFalse);
      expect(sp.getString(contactPendingMarkerKey), isNull);
      expect(syncedCalls, 1);
    });

    test('ContactQueueNotifier transitions to failed cleanly with zero unhandled zone errors on late lie-fi rejection',
        () async {
      final seed = _loadSeed();
      final unhandledErrors = <Object>[];

      await runZonedGuarded(() async {
        final msgDoc = _FakeDocRef('msgLieFiFail01', 'contact_messages/msgLieFiFail01');
        final commit = Completer<void>();
        final repo = makeLieFiRepo(
          seed: seed,
          msgDoc: msgDoc,
          commit: commit,
          queueInCache: true,
          timeout: const Duration(milliseconds: 20),
        );
        final env = _FakeConnectivityEnv(online: true);
        addTearDown(env.dispose);

        final container = ProviderContainer(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
        );
        addTearDown(container.dispose);

        var rejectedCalls = 0;
        const draft = ContactDraft(name: 'Mina', phone: '01012345678', message: 'Lie-fi reject', consented: true);
        final result = await container.read(contactQueueProvider.notifier).submit(
              ContactSubmissionRequest(
                payload: const {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Lie-fi reject'},
                lang: 'ar',
                draft: draft,
                onRejected: () => rejectedCalls++,
              ),
            );

        expect(result.isQueuedOffline, isTrue);
        expect(container.read(contactQueueProvider).phase, ContactQueuePhase.pending);

        commit.completeError(
          FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'throttle'),
        );
        await _flushAsyncSteps();

        final state = container.read(contactQueueProvider);
        expect(state.phase, ContactQueuePhase.failed);
        expect(state.hasPendingWrites, isFalse);
        expect(state.draft?.message, 'Lie-fi reject');
        expect(rejectedCalls, 1);

        final sp = await SharedPreferences.getInstance();
        expect(sp.getString(contactPendingMarkerKey), isNull);
      }, (error, _) => unhandledErrors.add(error));

      expect(unhandledErrors, isEmpty);
    });

    Future<void> pumpLieFiContactForm(
      WidgetTester tester, {
      required SeedData seed,
      required FirestoreRepository repo,
      required _FakeConnectivityEnv env,
    }) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWith((_) => Stream.value(seed.features)),
            settingsProvider.overrideWith((_) => Stream.value(seed.settings)),
            contactSettingsProvider.overrideWith((_) => Stream.value(ContactSettings.defaults)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: SingleChildScrollView(child: ContactForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('ContactPage shows everyday-Arabic queued pending feedback instead of red timeoutRetry on lie-fi',
        (tester) async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('msgLieFiPage01', 'contact_messages/msgLieFiPage01');
      final commit = Completer<void>();
      final repo = makeLieFiRepo(
        seed: seed,
        msgDoc: msgDoc,
        commit: commit,
        queueInCache: true,
        timeout: const Duration(milliseconds: 40),
      );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await pumpLieFiContactForm(tester, seed: seed, repo: repo, env: env);

      const msgText = 'رسالة على شبكة بطيئة جدا';
      await _fillValidContactForm(tester, message: msgText);
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      // Must show MSA pending-delivery feedback, NOT red timeoutRetry error.
      expect(find.byKey(const Key('contactQueuedStatus')), findsOneWidget);
      expect(find.text('تم حفظ رسالتك وستُرسَل تلقائيًا عند عودة الاتصال بالإنترنت — يُرجى إبقاء التطبيق مفتوحًا.'), findsOneWidget);
      expect(find.textContaining('لم نتمكن من تأكيد وصول رسالتك'), findsNothing);
      expect(tester.widget<FilledButton>(find.byKey(const Key('contactSendButton'))).onPressed, isNull);

      // Late flush completes -> transitions to sent and clears form.
      commit.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedStatus')), findsNothing);
      expect(find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'), findsOneWidget);
      expect(find.text(msgText), findsNothing);
    });

    testWidgets('ContactPage preserves red timeoutRetry, draft, and 60s cooldown on genuine unqueued timeout',
        (tester) async {
      final seed = _loadSeed();
      final msgDoc = _FakeDocRef('msgUnqPage01', 'contact_messages/msgUnqPage01');
      final commit = Completer<void>();
      final repo = makeLieFiRepo(
        seed: seed,
        msgDoc: msgDoc,
        commit: commit,
        queueInCache: false,
        timeout: const Duration(milliseconds: 20),
      );
      final env = _FakeConnectivityEnv(online: true);
      addTearDown(env.dispose);

      await pumpLieFiContactForm(tester, seed: seed, repo: repo, env: env);

      const msgText = 'رسالة لم تدخل الطابور المحلي';
      await _fillValidContactForm(tester, message: msgText);
      await tester.tap(find.byKey(const Key('contactSendButton')));
      // Advance past the 20 ms timeout + 40 * 25 ms cache poll window.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1200)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedStatus')), findsNothing);
      expect(find.byKey(const Key('contactStatusBanner')), findsOneWidget);
      expect(find.textContaining('لم نتمكن من تأكيد وصول رسالتك'), findsOneWidget);
      // Draft must stay in the form.
      expect(find.text(msgText), findsOneWidget);

      // Immediate resend hits the 60-second client cooldown.
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('برجاء الانتظار'), findsOneWidget);
    });
  });
}

class _TrackingContactQueueNotifier extends ContactQueueNotifier {
  final VoidCallback onBuild;
  _TrackingContactQueueNotifier(this.onBuild);

  @override
  ContactQueueState build() {
    onBuild();
    return const ContactQueueState();
  }
}

Future<void> _flushAsyncSteps() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

// ignore: subtype_of_sealed_class
class _SeqCollectionRef implements CollectionReference<Map<String, dynamic>> {
  final _FakeDocRef Function(String? path) nextDoc;
  _SeqCollectionRef(this.nextDoc);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => nextDoc(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SeqContactFirestore implements FirebaseFirestore {
  final _FakeDocRef Function() nextMsgDoc;
  final _FakeDocRef rateDoc;
  final _FakeWriteBatch Function() nextBatch;

  _SeqContactFirestore({
    required this.nextMsgDoc,
    required this.rateDoc,
    required this.nextBatch,
  });

  @override
  WriteBatch batch() => nextBatch();

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    if (collectionPath == 'contact_messages') return _SeqCollectionRef((_) => nextMsgDoc());
    if (collectionPath == 'contact_receipts') {
      return _SeqCollectionRef((id) => _FakeDocRef(id ?? 'r', 'contact_receipts/${id ?? 'r'}'));
    }
    throw StateError('Unexpected collection: $collectionPath');
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) {
    assert(documentPath == 'meta/contact_rate');
    return rateDoc;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
