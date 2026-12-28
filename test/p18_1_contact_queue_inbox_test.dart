import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/connectivity_env.dart';
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin/admin_test_helpers.dart';

class _FixedLocale extends LocaleNotifier {
  final Locale _loc;
  _FixedLocale(this._loc);
  @override
  Locale build() => _loc;
}

class _FakeConnectivity extends ConnectivityEnv {
  bool online;
  final _ctl = StreamController<bool>.broadcast();
  _FakeConnectivity({this.online = false});

  @override
  bool get isOnline => online;
  @override
  Future<bool> checkOnline() async => online;
  @override
  Stream<bool> get onOnlineChanged => _ctl.stream;
  void dispose() => _ctl.close();
}

class _QueueTestRepo extends SeedRepository with ContactSubmitService {
  Completer<void>? nextCommit;
  bool sendImmediately = false;
  bool verifyResult = false;
  String? lastVerifiedMsgId;
  int verifyCalls = 0;
  Map<String, dynamic>? lastSubmittedPayload;
  ContactSettings? customContactSettings;

  _QueueTestRepo(super.seed, {this.customContactSettings});

  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) =>
      key == 'contact'
          ? Stream.value((customContactSettings ?? ContactSettings.defaults) as T)
          : super.watchGuardedDoc(key, docPath, fromMap, fallback: fallback);

  @override
  Future<ContactSubmitResult> submitContact(
    Map<String, dynamic> payload, {
    required String lang,
  }) async {
    lastSubmittedPayload = Map<String, dynamic>.from(payload);
    if (sendImmediately) return ContactSubmitResult.sent;
    final c = nextCommit ?? Completer<void>();
    nextCommit = c;
    return ContactSubmitResult.queuedOffline(
      msgId: 'msg-p18-1-0001',
      pendingCommit: c.future,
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

class _StaleTrackingAdminBackend extends TestAdminBackend {
  final List<({String collection, String id, DateTime? expectedUpdatedAt, Map<String, dynamic> data})> freshUpdates =
      [];
  bool throwStaleOnUpdateFresh = false;

  _StaleTrackingAdminBackend({super.initialCollections});

  @override
  Future<void> updateFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) async {
    freshUpdates.add((
      collection: collection,
      id: id,
      expectedUpdatedAt: expectedUpdatedAt,
      data: Map<String, dynamic>.from(data),
    ));
    if (throwStaleOnUpdateFresh) {
      throw StaleDocumentException('$collection/$id');
    }
    await super.updateFresh(collection, id, data, expectedUpdatedAt: expectedUpdatedAt);
  }
}

// --- Lightweight Firestore transaction fakes for AdminRepository.updateFresh ---

// ignore: subtype_of_sealed_class
class _FakeSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final bool exists;
  final Map<String, dynamic>? _data;

  _FakeSnap(this._data) : exists = _data != null;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeRef implements DocumentReference<Map<String, dynamic>> {
  @override
  final String path;
  _FakeRef(this.path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTransaction implements Transaction {
  final Map<String, Map<String, dynamic>> store;
  final List<({String path, Map<String, dynamic> data})> sets = [];

  _FakeTransaction(this.store);

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(DocumentReference<T> documentReference) async {
    final data = store[documentReference.path];
    return _FakeSnap(data == null ? null : Map<String, dynamic>.from(data)) as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(DocumentReference<T> documentReference, T data, [SetOptions? options]) {
    final map = Map<String, dynamic>.from(data as Map);
    sets.add((path: documentReference.path, data: map));
    store[documentReference.path] = {...?store[documentReference.path], ...map};
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  final String? email;
  _FakeUser(this.email);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  @override
  final User? currentUser;
  _FakeAuth(String email) : currentUser = _FakeUser(email);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAdminFirestore implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store;
  _FakeTransaction? lastTx;

  _FakeAdminFirestore(this.store);

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) => _FakeRef(documentPath);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _FakeTransaction(store);
    lastTx = tx;
    return transactionHandler(tx);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SeedData _seedWithHalls() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  raw['facilities'] = <String, dynamic>{
    'halls': {
      'type': 'halls',
      'nameAr': 'قاعة العزاء والمناسبات',
      'nameEn': 'Condolence & Events Hall',
      'descAr': 'قاعة مجهزة لاستقبال العزاءات والمناسبات الكنسية',
      'descEn': 'Hall available for condolence and parish occasions',
      'visible': true,
      'order': 1,
      'details': {'enabled': true},
    },
  };
  return SeedData(raw);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetContactRateLimiterForTest();
  });

  group('P18-1.1 ContactCategoriesScreen last-visible-category guard', () {
    testWidgets('disables hiding or removing the last visible category (AR & EN)', (tester) async {
      final singleVisible = ContactSettings(const [
        ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General inquiry', on: true, order: 10),
        ContactCategory(slot: 'c2', labelAr: 'شكوى', labelEn: 'Complaint', on: false, order: 20),
      ]);
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        final repo = TestAdminBackend(initialDocs: {'settings/contact': singleVisible.toMap()});
        await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();

        final onSwitch = tester.widget<Switch>(
          find.descendant(
            of: find.byKey(const ValueKey('catOn-c1')),
            matching: find.byType(Switch),
          ),
        );
        expect(onSwitch.onChanged, isNull);

        final removeBtn = tester.widget<TextButton>(find.byKey(const ValueKey('removeCat-c1')));
        expect(removeBtn.onPressed, isNull);

        final expectedMsg = adminStrings['catAtLeastOneVisible']![locale.languageCode == 'ar' ? 0 : 1];
        expect(find.text(expectedMsg), findsOneWidget);

        // Hidden category can still be removed.
        final removeHiddenBtn = tester.widget<TextButton>(find.byKey(const ValueKey('removeCat-c2')));
        expect(removeHiddenBtn.onPressed, isNotNull);
      }
    });

    testWidgets('toggling off second-to-last visible category locks the remaining visible one', (tester) async {
      final twoVisible = ContactSettings(const [
        ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General', on: true, order: 10),
        ContactCategory(slot: 'c2', labelAr: 'شكوى', labelEn: 'Complaint', on: true, order: 20),
      ]);
      final repo = TestAdminBackend(initialDocs: {'settings/contact': twoVisible.toMap()});
      await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();

      // Both switches enabled initially.
      expect(
        tester.widget<Switch>(
          find.descendant(of: find.byKey(const ValueKey('catOn-c1')), matching: find.byType(Switch)),
        ).onChanged,
        isNotNull,
      );

      // Turn off c2 -> c1 becomes locked as last visible.
      final c2Switch = find.descendant(of: find.byKey(const ValueKey('catOn-c2')), matching: find.byType(Switch));
      await tester.ensureVisible(c2Switch);
      await tester.pumpAndSettle();
      await tester.tap(c2Switch);
      await tester.pumpAndSettle();

      final c1Switch = find.descendant(of: find.byKey(const ValueKey('catOn-c1')), matching: find.byType(Switch));
      await tester.ensureVisible(c1Switch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(c1Switch).onChanged, isNull);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('removeCat-c1'))).onPressed, isNull);
    });
  });

  group('P18-1.2 Offline contact queue marker & server verification', () {
    test('PendingContactMarkerStore.readMsgId returns stored msgId or null', () async {
      final store = PendingContactMarkerStore();
      expect(await store.readMsgId(), isNull);

      await store.save('msg-abc-999');
      expect(await store.readMsgId(), 'msg-abc-999');

      await store.clear();
      expect(await store.readMsgId(), isNull);
    });

    test('ContactQueueNotifier passes marker msgId and preserves notice when server verification returns false',
        () async {
      SharedPreferences.setMockInitialValues({
        contactPendingMarkerKey: jsonEncode({'msgId': 'dropped-msg-42', 'timestamp': 1700000000000}),
      });
      final repo = _QueueTestRepo(_seedWithHalls())..verifyResult = false;
      final env = _FakeConnectivity(online: true);
      addTearDown(env.dispose);

      final container = ProviderContainer(overrides: [
        firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
        repositoryProvider.overrideWithValue(repo),
        connectivityEnvProvider.overrideWithValue(env),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
      ]);
      addTearDown(container.dispose);

      container.read(contactQueueProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(repo.verifyCalls, 1);
      expect(repo.lastVerifiedMsgId, 'dropped-msg-42');
      expect(container.read(contactQueueProvider).hasUnverifiedPrevious, isTrue);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(contactPendingMarkerKey), isNotNull);
    });
  });

  group('P18-1.3 ContactQueuePhase.sent confirmation after navigation', () {
    testWidgets('shows AppShell SnackBar off-page and confirmation banner when returning to /contact', (tester) async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);
      final seed = _seedWithHalls();
      final repo = _QueueTestRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivity(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWithStream((_) => Stream.value(seed.features)),
            settingsProvider.overrideWithStream((_) => Stream.value(seed.settings)),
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
      // Signal content ready so AppShell's deferred queue listener attaches.
      ContentReady.signal();
      await tester.pumpAndSettle();

      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      for (final (idx, val) in [
        (0, 'مينا عاطف'),
        (1, '01012345678'),
        (2, 'mina@example.com'),
        (3, 'رسالة سأنتقل بعدها للصفحة الرئيسية'),
      ]) {
        await tester.ensureVisible(fields.at(idx));
        await tester.enterText(fields.at(idx), val);
      }
      final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(CheckboxListTile));
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: consent, matching: find.byType(Checkbox)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.pending);

      // Navigate away from /contact before the server acks.
      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();

      // Server acks while user is on '/'.
      commit.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.sent);
      expect(find.byKey(const Key('contactSentSnackBar')), findsOneWidget);

      // Navigate back to /contact: fresh ContactForm shows confirmation banner from queue phase.
      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ContactForm),
          matching: find.text('تم إرسال رسالتك. شكرًا لك، سنتواصل معك قريبًا.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('anonymous queued submission completing off /contact shows sentAnonymous SnackBar', (tester) async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);
      final seed = _seedWithHalls();
      final repo = _QueueTestRepo(seed);
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final env = _FakeConnectivity(online: false);
      addTearDown(env.dispose);

      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWithStream((_) => Stream.value(seed.features)),
            settingsProvider.overrideWithStream((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: Consumer(builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            final router = ref.watch(routerProvider);
            return MaterialApp.router(
              locale: const Locale('en'),
              theme: buildTheme(const Locale('en')),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              routerConfig: router,
            );
          }),
        ),
      );
      await tester.pumpAndSettle();
      ContentReady.signal();
      await tester.pumpAndSettle();

      // Open /contact on c3 (Complaint, anonymous-capable).
      container.read(routerProvider).go('/contact?category=c3');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('anonSwitch')));
      await tester.tap(find.byKey(const Key('anonSwitch')));
      await tester.pumpAndSettle();

      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await tester.ensureVisible(fields.first);
      await tester.enterText(fields.first, 'Anonymous feedback message');

      final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(CheckboxListTile));
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: consent, matching: find.byType(Checkbox)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.pending);

      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();

      commit.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.sent);
      final snack = find.byKey(const Key('contactSentSnackBar'));
      expect(snack, findsOneWidget);
      expect(
        find.descendant(
          of: snack,
          matching: find.text('Your anonymous message has been sent. Thank you — no contact details were stored, so we cannot reply.'),
        ),
        findsOneWidget,
      );
    });

    Future<ProviderContainer> pumpOffPageRouter(
      WidgetTester tester,
      Locale locale,
      _QueueTestRepo repo,
    ) async {
      final seed = _seedWithHalls();
      final env = _FakeConnectivity(online: false);
      addTearDown(env.dispose);
      await tester.binding.setSurfaceSize(const Size(1200, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            repositoryProvider.overrideWithValue(repo),
            featuresStreamProvider.overrideWithStream((_) => Stream.value(seed.features)),
            settingsProvider.overrideWithStream((_) => Stream.value(seed.settings)),
            dailyVersesProvider.overrideWith((_) async => const []),
            connectivityEnvProvider.overrideWithValue(env),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: Consumer(builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            return MaterialApp.router(
              locale: locale,
              theme: buildTheme(locale),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              routerConfig: ref.watch(routerProvider),
            );
          }),
        ),
      );
      await tester.pumpAndSettle();
      ContentReady.signal();
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> submitContactAndLeave(
      WidgetTester tester,
      ProviderContainer container,
      String draftMsg,
    ) async {
      container.read(routerProvider).go('/contact');
      await tester.pumpAndSettle();

      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      for (final (idx, val) in [(0, 'مينا عاطف'), (1, '01012345678'), (2, 'mina@example.com'), (3, draftMsg)]) {
        await tester.ensureVisible(fields.at(idx));
        await tester.enterText(fields.at(idx), val);
      }
      final consent = find.descendant(of: find.byType(ContactForm), matching: find.byType(CheckboxListTile));
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: consent, matching: find.byType(Checkbox)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.pending);

      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();
    }

    Future<void> verifyOffPageFailureSnackBar(WidgetTester tester, Locale locale) async {
      ContentReady.resetForTest();
      addTearDown(ContentReady.resetForTest);
      final isAr = locale.languageCode == 'ar';
      final expectedBanner = isAr
          ? 'تعذّر إرسال رسالتك المحفوظة عند عودة الاتصال — يُرجى مراجعتها والمحاولة مرة أخرى.'
          : 'Could not send your queued message when internet returned. You can review and resend it.';
      final expectedRetry = isAr ? 'إعادة المحاولة' : 'Retry';
      final draftMsg = isAr ? 'رسالة فاشلة خارج صفحة التواصل' : 'Off-page failed queued message';

      final repo = _QueueTestRepo(_seedWithHalls());
      final commit = Completer<void>();
      repo.nextCommit = commit;
      final container = await pumpOffPageRouter(tester, locale, repo);
      await submitContactAndLeave(tester, container, draftMsg);

      commit.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'throttle'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.failed);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(contactPendingMarkerKey), isNotNull);

      final snack = find.byKey(const Key('contactFailedSnackBar'));
      expect(snack, findsOneWidget);
      expect(find.descendant(of: snack, matching: find.text(expectedBanner)), findsOneWidget);
      final retryAction = find.descendant(of: snack, matching: find.widgetWithText(SnackBarAction, expectedRetry));
      expect(retryAction, findsOneWidget);

      await tester.tap(retryAction);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contactQueuedError')), findsOneWidget);
      expect(find.descendant(of: find.byType(ContactForm), matching: find.text(expectedBanner)), findsOneWidget);
      expect(find.descendant(of: find.byType(ContactForm), matching: find.text(draftMsg)), findsOneWidget);
      expect(sp.getString(contactPendingMarkerKey), isNull);
    }

    testWidgets('shows actionable Arabic RTL SnackBar on off-page failure and clears marker on return', (tester) async {
      await verifyOffPageFailureSnackBar(tester, const Locale('ar'));
    });

    testWidgets('shows actionable English LTR SnackBar on off-page failure and clears marker on return', (tester) async {
      await verifyOffPageFailureSnackBar(tester, const Locale('en'));
    });
  });

  group('P18-1.4 Hall booking CTA route derived from contactSettingsProvider', () {
    test('resolveHallBookingRoute handles defaults, custom slots, subtypes, hidden, and weddingBookingOff', () {
      expect(resolveHallBookingRoute(ContactSettings.defaults), '/contact?category=c2&subtype=condolence');

      const customCondolence = ContactSettings([
        ContactCategory(slot: 'c1', labelAr: 'عام', order: 10),
        ContactCategory(
          slot: 'c9',
          labelAr: 'حجز',
          kind: ContactKinds.booking,
          order: 20,
          subtypes: [ContactSubtype('condolence', 'عزاء', 'Condolence')],
        ),
      ]);
      expect(resolveHallBookingRoute(customCondolence), '/contact?category=c9&subtype=condolence');

      const singleOtherSubtype = ContactSettings([
        ContactCategory(
          slot: 'cb1',
          labelAr: 'حجز مناسبات',
          kind: ContactKinds.booking,
          subtypes: [ContactSubtype('events', 'مناسبات', 'Events')],
        ),
      ]);
      expect(resolveHallBookingRoute(singleOtherSubtype), '/contact?category=cb1&subtype=events');

      const multiOtherSubtypes = ContactSettings([
        ContactCategory(
          slot: 'cb2',
          labelAr: 'حجز قاعة',
          kind: ContactKinds.booking,
          subtypes: [
            ContactSubtype('engagement', 'خطوبة', 'Engagement'),
            ContactSubtype('retreat', 'مؤتمر', 'Retreat'),
          ],
        ),
      ]);
      expect(resolveHallBookingRoute(multiOtherSubtypes), '/contact?category=cb2');

      const hiddenBooking = ContactSettings([
        ContactCategory(slot: 'c1', labelAr: 'عام', order: 10),
        ContactCategory(slot: 'c2', labelAr: 'حجز', kind: ContactKinds.booking, on: false, order: 20),
      ]);
      expect(resolveHallBookingRoute(hiddenBooking), isNull);

      const weddingOnly = ContactSettings([
        ContactCategory(
          slot: 'c2',
          labelAr: 'حجز',
          kind: ContactKinds.booking,
          subtypes: [ContactSubtype('wedding', 'فرح', 'Wedding')],
        ),
      ]);
      expect(resolveHallBookingRoute(weddingOnly, weddingBookingOff: true), isNull);
      expect(resolveHallBookingRoute(ContactSettings.defaults, weddingBookingOff: true),
          '/contact?category=c2&subtype=condolence');
    });

    testWidgets('PublicServicesPage & ItemDetailPage use dynamic booking route and hide CTA when booking removed',
        (tester) async {
      final cairoNoon = CairoTime.at(2026, 11, 1, 14 * 60 + 30).toUtc();
      const customSettings = ContactSettings([
        ContactCategory(slot: 'c1', labelAr: 'عام', labelEn: 'General', order: 10),
        ContactCategory(
          slot: 'c9',
          labelAr: 'حجز القاعة',
          labelEn: 'Book Hall',
          kind: ContactKinds.booking,
          order: 20,
          subtypes: [ContactSubtype('events', 'مناسبات', 'Events')],
        ),
      ]);

      Future<({ProviderContainer container, _QueueTestRepo repo})> pumpRoute(String path, ContactSettings cs) async {
        tester.view.physicalSize = const Size(420, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        MediaCache.instance.clear();
        final repo = _QueueTestRepo(_seedWithHalls(), customContactSettings: cs)..sendImmediately = true;
        final container = ProviderContainer(overrides: [
          firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
          repositoryProvider.overrideWithValue(repo),
          mediaRepositoryProvider.overrideWithValue(null),
          nowProvider.overrideWith((_) => Stream.value(cairoNoon)),
          localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
        ]);
        addTearDown(container.dispose);
        final router = container.read(routerProvider);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: appLocalizationsDelegates,
              theme: buildTheme(const Locale('en')),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();
        router.go(path);
        await tester.pumpAndSettle();
        return (container: container, repo: repo);
      }

      // PublicServicesPage with custom booking slot c9 -> navigates to /contact?category=c9&subtype=events
      // and ContactForm validates + submits the custom booking payload cleanly.
      final r1 = await pumpRoute('/public-services', customSettings);
      final cta = find.byKey(const ValueKey('bookHall-halls'));
      expect(cta, findsOneWidget);
      await tester.ensureVisible(cta);
      await tester.pumpAndSettle();
      await tester.tap(cta);
      await tester.pumpAndSettle();
      final navigated = r1.container.read(routerProvider).state.uri;
      expect(navigated.path, '/contact');
      expect(navigated.queryParameters['category'], 'c9');
      expect(navigated.queryParameters['subtype'], 'events');

      // Verify ContactForm pre-selected c9 + events and can validate & submit.
      final eventsChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('subtype-events')));
      expect(eventsChip.selected, isTrue);
      expect(find.byKey(const Key('deceasedName')), findsNothing);

      // Verify settings encode/decode round-trip and validateContactForm payload for c9 + events.
      final roundTripped = ContactSettings.fromMap(customSettings.toMap());
      final c9Cat = roundTripped.bySlot('c9');
      expect(c9Cat, isNotNull);
      expect(c9Cat!.isBooking, isTrue);
      expect(c9Cat.subtype('events'), isNotNull);
      final validation = validateContactForm(ContactFormInput(
        name: 'Mina Atef',
        phone: '01012345678',
        message: 'Hall booking for church event',
        consented: true,
        category: c9Cat,
        bookingType: 'events',
        preferredDate: '2026-11-05',
        preferredTime: '18:00',
        now: cairoNoon,
      ));
      expect(validation.isValid, isTrue);
      expect(validation.payload, {
        'category': 'c9',
        'kind': 'booking',
        'name': 'Mina Atef',
        'phone': '01012345678',
        'email': '',
        'message': 'Hall booking for church event',
        'bookingType': 'events',
        'preferredDate': '2026-11-05',
        'preferredTime': '18:00',
      });

      // ItemDetailPage with customSettings shows detailBookHall CTA and navigates to custom route.
      final r2 = await pumpRoute('/public-services/halls', customSettings);
      final detailCta = find.byKey(const Key('detailBookHall'));
      expect(detailCta, findsOneWidget);
      await tester.ensureVisible(detailCta);
      await tester.pumpAndSettle();
      await tester.tap(detailCta);
      await tester.pumpAndSettle();
      final detailNav = r2.container.read(routerProvider).state.uri;
      expect(detailNav.path, '/contact');
      expect(detailNav.queryParameters['category'], 'c9');
      expect(detailNav.queryParameters['subtype'], 'events');

      // ItemDetailPage hides detailBookHall CTA when no booking category is visible.
      const noBooking = ContactSettings([
        ContactCategory(slot: 'c1', labelAr: 'عام', labelEn: 'General', order: 10),
      ]);
      await pumpRoute('/public-services/halls', noBooking);
      expect(find.byKey(const Key('detailBookHall')), findsNothing);
      expect(find.byKey(const ValueKey('bookHall-halls')), findsNothing);
    });
  });

  group('P18-1.5 AdminRepository.updateFresh & MessagesScreen concurrency guard', () {
    test('AdminRepository.updateFresh succeeds on matching updatedAt and throws StaleDocumentException on mismatch',
        () async {
      final t1 = DateTime.utc(2026, 11, 1, 10, 0);
      final t2 = DateTime.utc(2026, 11, 1, 11, 0);
      final store = <String, Map<String, dynamic>>{
        'contact_messages/m1': {'status': 'new', 'updatedAt': Timestamp.fromDate(t1)},
      };
      final db = _FakeAdminFirestore(store);
      final repo = AdminRepository(db, _FakeAuth('admin@church.org'));

      // Matching timestamp -> writes update.
      await repo.updateFresh('contact_messages', 'm1', {'status': 'handled'}, expectedUpdatedAt: t1);
      expect(db.lastTx?.sets.length, 1);
      expect(db.lastTx?.sets.single.data['status'], 'handled');
      expect(db.lastTx?.sets.single.data['updatedBy'], 'admin@church.org');

      // Simulate another admin modifying updatedAt to t2.
      store['contact_messages/m1'] = {'status': 'contacted', 'updatedAt': Timestamp.fromDate(t2)};

      await expectLater(
        repo.updateFresh('contact_messages', 'm1', {'status': 'confirmed'}, expectedUpdatedAt: t1),
        throwsA(isA<StaleDocumentException>().having((e) => e.path, 'path', 'contact_messages/m1')),
      );
      expect(db.lastTx?.sets, isEmpty);

      // Missing doc -> throws StaleDocumentException.
      store.remove('contact_messages/m1');
      await expectLater(
        repo.updateFresh('contact_messages', 'm1', {'status': 'handled'}, expectedUpdatedAt: t2),
        throwsA(isA<StaleDocumentException>().having((e) => e.path, 'path', 'contact_messages/m1')),
      );
      expect(db.lastTx?.sets, isEmpty);
    });

    testWidgets('MessagesScreen calls updateFresh with updatedAt and shows staleDocError SnackBar on conflict',
        (tester) async {
      final t1 = DateTime.utc(2026, 11, 1, 10, 0);
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        final repo = _StaleTrackingAdminBackend(
          initialCollections: {
            'contact_messages': [
              AdminDoc('m1', {
                'name': 'Mina',
                'phone': '01012345678',
                'message': 'Hello church',
                'category': 'c1',
                'status': 'new',
                'updatedAt': t1,
              }),
            ],
          },
        )..throwStaleOnUpdateFresh = true;

        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey('msg-stale-${locale.languageCode}'),
            child: adminTestApp(MessagesScreen(repo: repo), locale: locale),
          ),
        );
        await tester.pumpAndSettle();

        final idx = locale.languageCode == 'ar' ? 0 : 1;
        final markBtn = find.text(adminStrings['markHandled']![idx]);
        expect(markBtn, findsOneWidget);
        await tester.tap(markBtn);
        await tester.pumpAndSettle();

        expect(repo.freshUpdates.length, 1);
        expect(repo.freshUpdates.single.collection, 'contact_messages');
        expect(repo.freshUpdates.single.id, 'm1');
        expect(repo.freshUpdates.single.expectedUpdatedAt, t1);
        expect(repo.freshUpdates.single.data['status'], MessageStatus.handled);

        final expectedErr = adminStrings['staleDocError']![idx];
        expect(find.textContaining(expectedErr), findsOneWidget);
      }
    });

    testWidgets('MessagesScreen notes dialog stays open and preserves entered notes on stale conflict',
        (tester) async {
      final t1 = DateTime.utc(2026, 11, 1, 10, 0);
      final repo = _StaleTrackingAdminBackend(
        initialCollections: {
          'contact_messages': [
            AdminDoc('m1', {
              'name': 'Mina',
              'phone': '01012345678',
              'message': 'Hello church',
              'category': 'c1',
              'status': 'new',
              'adminNotes': 'Initial note',
              'updatedAt': t1,
            }),
          ],
        },
      )..throwStaleOnUpdateFresh = true;

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('notes-m1')));
      await tester.pumpAndSettle();

      final notesField = find.byKey(const Key('adminNotesField'));
      expect(notesField, findsOneWidget);
      await tester.enterText(notesField, 'Important callback details');
      await tester.tap(find.text(adminStrings['save']![1]));
      await tester.pumpAndSettle();

      // Dialog stays open, entered notes are preserved, stale error is shown inline,
      // and updateFresh was called once with the original expectedUpdatedAt (no auto-retry).
      expect(notesField, findsOneWidget);
      expect(tester.widget<TextField>(notesField).controller?.text, 'Important callback details');
      expect(find.byKey(const Key('adminNotesError')), findsOneWidget);
      expect(find.textContaining(adminStrings['staleDocError']![1]), findsOneWidget);
      expect(repo.freshUpdates.length, 1);
      expect(repo.freshUpdates.single.expectedUpdatedAt, t1);
      expect(repo.freshUpdates.single.data, {'adminNotes': 'Important callback details'});
    });
  });
}
