import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/contact_categories.dart';
import 'providers.dart'
    show ContactQueuePhase, ContactQueueState, contactQueueProvider, repositoryProvider;

export 'providers.dart' show ContactQueuePhase, ContactQueueState, contactQueueProvider;

typedef ContactQueueEventCallback = void Function({
  required bool isSent,
  required bool isFailed,
  required bool anonymous,
});

/// Subscribes to [contactQueueProvider] transitions out of `pending` so
/// `AppShell` can load this library deferred without referencing queue types.
ProviderSubscription<Object?> listenContactQueue(
  WidgetRef ref,
  ContactQueueEventCallback onTransition,
) =>
    ref.listenManual<ContactQueueState>(
      contactQueueProvider,
      (prev, next) {
        final isSent = next.phase == ContactQueuePhase.sent;
        final isFailed = next.phase == ContactQueuePhase.failed;
        if (!isSent && !isFailed) return;
        final transitionedFromPending = prev?.phase == ContactQueuePhase.pending;
        final initialUnseenOutcome = prev == null && !next.presentedOnContactPage;
        if (!transitionedFromPending && !initialUnseenOutcome) return;
        onTransition(
          isSent: isSent,
          isFailed: isFailed,
          anonymous: next.summary?.anonymous == true,
        );
      },
      fireImmediately: true,
    );

/// Contact-form categories (ADR-028); code defaults until / unless stored.
final contactSettingsProvider = StreamProvider<ContactSettings>(
  (ref) => ref.watch(repositoryProvider).watchGuardedDoc(
        'contact',
        'settings/contact',
        ContactSettings.fromMap,
        fallback: ContactSettings.defaults,
      ),
);
