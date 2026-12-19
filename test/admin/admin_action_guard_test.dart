import 'dart:async';

import 'package:church_portal/ui/admin/admin_action_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AdminActionGuard', () {
    test('runExclusive acquires lock synchronously before first await and blocks re-entry', () async {
      final guard = AdminActionGuard();
      final completer = Completer<String>();
      var calls = 0;

      final first = guard.runExclusive(() async {
        calls++;
        return completer.future;
      });

      // Lock is acquired synchronously before the first await.
      expect(guard.isBusy, isTrue);
      expect(guard.isAnyBusy, isTrue);
      expect(calls, 1);

      // Re-entrant call is dropped immediately without invoking its body.
      final second = await guard.runExclusive(() async {
        calls++;
        return 'second';
      });
      expect(second, isNull);
      expect(calls, 1);

      completer.complete('first');
      expect(await first, 'first');
      expect(guard.isBusy, isFalse);
      expect(guard.isAnyBusy, isFalse);

      // Subsequent call succeeds after release.
      final third = await guard.runExclusive(() async {
        calls++;
        return 'third';
      });
      expect(third, 'third');
      expect(calls, 2);

      guard.dispose();
    });

    test('runExclusive releases lock on thrown exception and rethrows', () async {
      final guard = AdminActionGuard();

      await expectLater(
        guard.runExclusive<void>(() async {
          expect(guard.isBusy, isTrue);
          throw StateError('boom');
        }),
        throwsStateError,
      );

      expect(guard.isBusy, isFalse);
      expect(guard.isAnyBusy, isFalse);

      // Retry after error works.
      final recovered = await guard.runExclusive(() async => 'ok');
      expect(recovered, 'ok');

      guard.dispose();
    });

    test('runForKey blocks same key while allowing distinct keys concurrently', () async {
      final guard = AdminActionGuard();
      final c1 = Completer<String>();
      final c2 = Completer<String>();
      var calls1 = 0;
      var calls2 = 0;

      final f1 = guard.runForKey('row-1', () async {
        calls1++;
        return c1.future;
      });
      expect(guard.isKeyBusy('row-1'), isTrue);
      expect(guard.isKeyBusy('row-2'), isFalse);
      expect(guard.isAnyBusy, isTrue);

      // Same key is rejected.
      final dup1 = await guard.runForKey('row-1', () async {
        calls1++;
        return 'dup';
      });
      expect(dup1, isNull);
      expect(calls1, 1);

      // Distinct key runs concurrently.
      final f2 = guard.runForKey('row-2', () async {
        calls2++;
        return c2.future;
      });
      expect(guard.isKeyBusy('row-1'), isTrue);
      expect(guard.isKeyBusy('row-2'), isTrue);
      expect(calls2, 1);

      c1.complete('r1');
      expect(await f1, 'r1');
      expect(guard.isKeyBusy('row-1'), isFalse);
      expect(guard.isKeyBusy('row-2'), isTrue);
      expect(guard.isAnyBusy, isTrue);

      c2.complete('r2');
      expect(await f2, 'r2');
      expect(guard.isKeyBusy('row-2'), isFalse);
      expect(guard.isAnyBusy, isFalse);

      guard.dispose();
    });

    test('runForKey releases key lock on thrown exception', () async {
      final guard = AdminActionGuard();

      await expectLater(
        guard.runForKey<void>('row-1', () async {
          expect(guard.isKeyBusy('row-1'), isTrue);
          throw StateError('fail');
        }),
        throwsStateError,
      );

      expect(guard.isKeyBusy('row-1'), isFalse);
      expect(guard.isAnyBusy, isFalse);

      guard.dispose();
    });

    test('runDialog blocks stacked dialogs across keys and nests cleanly inside runForKey', () async {
      final guard = AdminActionGuard();
      final dialogCompleter = Completer<bool>();
      final writeCompleter = Completer<void>();
      var secondDialogCalled = false;

      final rowAction = guard.runForKey('row-1', () async {
        final confirmed = await guard.runDialog(() => dialogCompleter.future);
        if (confirmed != true) return;
        await writeCompleter.future;
      });

      expect(guard.isKeyBusy('row-1'), isTrue);
      expect(guard.isDialogOpen, isTrue);
      expect(guard.isAnyBusy, isTrue);

      // Another row trying to open a dialog is blocked while the first dialog is open.
      final secondRow = await guard.runForKey('row-2', () async {
        await guard.runDialog(() async {
          secondDialogCalled = true;
          return true;
        });
      });
      expect(secondRow, isNull);
      expect(secondDialogCalled, isFalse);
      expect(guard.isKeyBusy('row-2'), isFalse);

      // Confirm dialog: dialog lock releases while row-1 write lock remains held.
      dialogCompleter.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(guard.isDialogOpen, isFalse);
      expect(guard.isKeyBusy('row-1'), isTrue);

      // Now row-2 can open a dialog while row-1 finishes its write.
      final secondDialogResult = await guard.runForKey('row-2', () async {
        return guard.runDialog(() async {
          secondDialogCalled = true;
          return true;
        });
      });
      expect(secondDialogCalled, isTrue);
      expect(secondDialogResult, isTrue);

      writeCompleter.complete();
      await rowAction;
      expect(guard.isKeyBusy('row-1'), isFalse);
      expect(guard.isDialogOpen, isFalse);
      expect(guard.isAnyBusy, isFalse);

      guard.dispose();
    });

    test('runExclusive is blocked while runDialog is active and vice versa', () async {
      final guard = AdminActionGuard();
      final exclusiveCompleter = Completer<void>();

      final exclusiveFuture = guard.runExclusive(() => exclusiveCompleter.future);
      expect(guard.isBusy, isTrue);

      var dialogCalled = false;
      final blockedDialog = await guard.runDialog(() async {
        dialogCalled = true;
        return true;
      });
      expect(blockedDialog, isNull);
      expect(dialogCalled, isFalse);

      exclusiveCompleter.complete();
      await exclusiveFuture;

      final dialogCompleter = Completer<bool>();
      final dialogFuture = guard.runDialog(() => dialogCompleter.future);
      expect(guard.isDialogOpen, isTrue);

      var exclusiveCalled = false;
      final blockedExclusive = await guard.runExclusive(() async {
        exclusiveCalled = true;
        return 1;
      });
      expect(blockedExclusive, isNull);
      expect(exclusiveCalled, isFalse);

      dialogCompleter.complete(false);
      expect(await dialogFuture, isFalse);
      expect(guard.isDialogOpen, isFalse);

      guard.dispose();
    });

    test('notifies listeners on state transitions and is safe when disposed mid-flight', () async {
      final guard = AdminActionGuard();
      var notifications = 0;
      guard.addListener(() => notifications++);

      final completer = Completer<void>();
      final future = guard.runExclusive(() => completer.future);
      expect(notifications, 1);

      // Disposing while an action is still in flight must not throw on completion.
      guard.dispose();
      completer.complete();
      await future;
      expect(notifications, 1);

      // Calling after dispose is a safe no-op returning null.
      var bodyRan = false;
      expect(await guard.runExclusive(() async { bodyRan = true; return 1; }), isNull);
      expect(await guard.runForKey('k', () async { bodyRan = true; return 1; }), isNull);
      expect(await guard.runDialog(() async { bodyRan = true; return 1; }), isNull);
      expect(bodyRan, isFalse);
    });
  });
}
