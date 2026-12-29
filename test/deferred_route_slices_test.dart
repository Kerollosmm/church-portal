import 'dart:async';

import 'package:church_portal/core/connectivity_env.dart';
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/state/contact_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OnlineEnv extends ConnectivityEnv {
  @override
  bool get isOnline => true;

  @override
  Future<bool> checkOnline() async => true;

  @override
  Stream<bool> get onOnlineChanged => Stream.value(true);
}

class _DeferredQueueRepo extends SeedRepository with ContactSubmitService {
  Completer<void>? pendingCommit;
  bool sendImmediately = false;

  _DeferredQueueRepo() : super(SeedData(const {}));

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    if (sendImmediately) return ContactSubmitResult.sent;
    final c = pendingCommit ?? Completer<void>();
    pendingCommit = c;
    return ContactSubmitResult.queuedOffline(msgId: 'msg-in-session-1', pendingCommit: c.future);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ContentReady.resetForTest();
    ContentReady.debugIsWebOverride = false;
    debugReadWebContactMarkerRaw = null;
    debugOnContactQueueAttach = null;
  });

  tearDown(() {
    debugReadWebContactMarkerRaw = null;
    debugOnContactQueueAttach = null;
    ContentReady.resetForTest();
  });

  group('AppShell web contact-queue gating', () {
    testWidgets('skips attaching contactQueueProvider on web when marker is empty', (tester) async {
      var attachCalls = 0;
      debugReadWebContactMarkerRaw = (_) => null;
      debugOnContactQueueAttach = () => attachCalls++;

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(_DeferredQueueRepo()),
            connectivityEnvProvider.overrideWithValue(_OnlineEnv()),
          ],
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            home: const AppShell(
              location: '/',
              isWeb: true,
              child: SizedBox(key: Key('homeBody')),
            ),
          ),
        ),
      );
      ContentReady.signal();
      await tester.pump();
      await tester.pump();

      expect(attachCalls, 0);
    });

    testWidgets('attaches contactQueueProvider on web when a persisted marker exists', (tester) async {
      var attachCalls = 0;
      debugReadWebContactMarkerRaw = (_) => '{"msgId":"m-1","timestamp":1}';
      debugOnContactQueueAttach = () => attachCalls++;

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(_DeferredQueueRepo()),
            connectivityEnvProvider.overrideWithValue(_OnlineEnv()),
          ],
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            home: const AppShell(
              location: '/',
              isWeb: true,
              child: SizedBox(key: Key('homeBody')),
            ),
          ),
        ),
      );
      ContentReady.signal();
      await tester.pump();
      await tester.pump();

      expect(attachCalls, 1);
    });

    testWidgets('attaches contactQueueProvider when leaving /contact and shows sent snackbar on flush', (tester) async {
      var attachCalls = 0;
      debugReadWebContactMarkerRaw = (_) => null;
      debugOnContactQueueAttach = () => attachCalls++;

      final repo = _DeferredQueueRepo();
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(_OnlineEnv()),
        ],
      );
      addTearDown(container.dispose);

      Widget buildShell(String loc) => UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(const Locale('ar')),
              home: AppShell(
                location: loc,
                isWeb: true,
                child: const SizedBox(key: Key('shellBody')),
              ),
            ),
          );

      // Cold boot on / with empty marker: queue is NOT attached.
      await tester.pumpWidget(buildShell('/'));
      ContentReady.signal();
      await tester.pump();
      await tester.pump();
      expect(attachCalls, 0);

      // Navigate to /contact and queue an offline submission in-session.
      await tester.pumpWidget(buildShell('/contact'));
      await tester.pump();
      await container.read(contactQueueProvider.notifier).submit(
            const ContactSubmissionRequest(
              payload: {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello'},
              lang: 'ar',
              draft: ContactDraft(name: 'Mina', phone: '01012345678', message: 'Hello'),
            ),
          );
      await tester.pump();
      expect(attachCalls, 0);

      // Leave /contact -> AppShell attaches the listener and shows snackbar once flushed.
      await tester.pumpWidget(buildShell('/'));
      await tester.pump();
      expect(attachCalls, 1);

      repo.pendingCommit!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('contactSentSnackBar')), findsOneWidget);
    });

    testWidgets('listenContactQueue emits callback when queued commit finished before bridge attached', (tester) async {
      for (final shouldFail in const [false, true]) {
        final repo = _DeferredQueueRepo();
        final container = ProviderContainer(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            connectivityEnvProvider.overrideWithValue(_OnlineEnv()),
          ],
        );
        addTearDown(container.dispose);

        await container.read(contactQueueProvider.notifier).submit(
              const ContactSubmissionRequest(
                payload: {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Hello'},
                lang: 'ar',
                draft: ContactDraft(name: 'Mina', phone: '01012345678', message: 'Hello'),
              ),
            );
        if (shouldFail) {
          repo.pendingCommit!.completeError(StateError('rejected'));
        } else {
          repo.pendingCommit!.complete();
        }
        await tester.pump();
        await tester.pump();

        var sentCalls = 0;
        var failedCalls = 0;
        ProviderSubscription<Object?>? sub;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: Consumer(
              builder: (context, ref, _) {
                sub ??= listenContactQueue(ref, ({required isSent, required isFailed, required anonymous}) {
                  if (isSent) sentCalls++;
                  if (isFailed) failedCalls++;
                });
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        addTearDown(() => sub?.close());
        await tester.pump();

        expect(sentCalls, shouldFail ? 0 : 1, reason: 'shouldFail=$shouldFail');
        expect(failedCalls, shouldFail ? 1 : 0, reason: 'shouldFail=$shouldFail');
      }
    });

    testWidgets('skips duplicate SnackBar when leaving /contact after an immediate online send', (tester) async {
      debugReadWebContactMarkerRaw = (_) => null;
      final repo = _DeferredQueueRepo()..sendImmediately = true;
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityEnvProvider.overrideWithValue(_OnlineEnv()),
        ],
      );
      addTearDown(container.dispose);

      Widget buildShell(String loc) => UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(const Locale('ar')),
              home: AppShell(
                location: loc,
                isWeb: true,
                child: const SizedBox(key: Key('shellBody')),
              ),
            ),
          );

      await tester.pumpWidget(buildShell('/contact'));
      ContentReady.signal();
      await tester.pump();
      await tester.pump();

      await container.read(contactQueueProvider.notifier).submit(
            const ContactSubmissionRequest(
              payload: {'name': 'Mina', 'phone': '01012345678', 'email': '', 'message': 'Online'},
              lang: 'ar',
              draft: ContactDraft(name: 'Mina', phone: '01012345678', message: 'Online'),
            ),
          );
      expect(container.read(contactQueueProvider).phase, ContactQueuePhase.sent);

      await tester.pumpWidget(buildShell('/'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('contactSentSnackBar')), findsNothing);
    });
  });

  group('CustomPage.fromMap deferred block parsing', () {
    test('stores rawBlocks without eagerly parsing and matches in-memory fixtures via parseCustomPageBlocks', () {
      const donationBlock = PageBlock(
        type: BlockTypes.donation,
        textAr: 'حساب الكنيسة',
        textEn: 'Church Account',
        account: '123456',
        instapay: 'church@instapay',
        wallet: '01000000000',
      );
      const paragraphBlock = PageBlock(
        type: BlockTypes.paragraph,
        textAr: 'فقرة',
        textEn: 'Paragraph',
      );

      final fromStored = CustomPage.fromMap('p-stored', {
        'slug': 'donate-info',
        'titleAr': 'التبرعات',
        'blocks': [
          paragraphBlock.toMap(),
          donationBlock.encode(),
          'invalid-entry',
        ],
      });
      const inMemory = CustomPage(
        id: 'p-mem',
        slug: 'donate-info',
        titleAr: 'التبرعات',
        blocks: [paragraphBlock, donationBlock],
      );

      expect(fromStored.blocks, isEmpty);
      expect(fromStored.rawBlocks, hasLength(3));

      final parsedStored = parseCustomPageBlocks(fromStored);
      final parsedMemory = parseCustomPageBlocks(inMemory);
      expect(parsedStored.map((b) => b.toMap()), parsedMemory.map((b) => b.toMap()));
    });
  });
}
