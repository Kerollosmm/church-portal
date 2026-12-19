import 'dart:async';

/// Default bounded timeout for one-shot Firestore reads, collection scans,
/// writes, transactions, and batch commits in `/admin` and media repositories
/// (matching the existing `_getServerDoc` contract).
const Duration defaultFirestoreOperationTimeout = Duration(seconds: 15);

/// [TimeoutException] raised when a Firestore write, transaction, or batch
/// commit exceeds its bounded timeout.
///
/// Because Dart's [Future.timeout] cannot cancel an already-dispatched
/// Firestore SDK write, the underlying request may still complete in the
/// background (`continuesInBackground == true`). This exception retains
/// [pendingOperation] (with late errors observed so they never become unhandled
/// zone errors) and any pre-allocated [operationId] so callers can reconcile
/// or retry idempotently instead of creating duplicate documents.
class FirestoreWriteTimeoutException extends TimeoutException {
  /// The still-running Firestore write, batch commit, or transaction future.
  ///
  /// Callers may await this future to reconcile late completion; if ignored,
  /// any late error is already observed so it will not surface as an unhandled
  /// async exception.
  final Future<Object?> pendingOperation;

  /// Stable document or operation identifier associated with this write (for
  /// example, a newly generated document ID in `AdminRepository.save` or
  /// `FirestoreMediaRepository.upload`, or a target document path), enabling
  /// idempotent retries or reconciliation.
  final String? operationId;

  /// Optional label identifying the timed-out write operation.
  final String? operationLabel;

  /// Whether the underlying Firestore request may continue running in the
  /// background after the outer timeout fired.
  final bool continuesInBackground;

  FirestoreWriteTimeoutException(
    String super.message,
    super.duration, {
    required this.pendingOperation,
    this.operationId,
    this.operationLabel,
    this.continuesInBackground = true,
  });
}

/// Bounds a Firestore write, transaction, or batch commit [operation] with
/// [timeout] (defaulting to [defaultFirestoreOperationTimeout]).
///
/// Because `Future.timeout` does not cancel the underlying Firestore SDK
/// request, a timeout throws [FirestoreWriteTimeoutException] carrying
/// [operation] as [FirestoreWriteTimeoutException.pendingOperation] and any
/// pre-allocated [operationId] for reconciliation or idempotent retry.
Future<T> withFirestoreWriteTimeout<T>(
  Future<T> operation, {
  Duration timeout = defaultFirestoreOperationTimeout,
  String? operationId,
  String? operationLabel,
}) {
  return operation.timeout(
    timeout,
    onTimeout: () {
      final Future<Object?> pending = operation.then<Object?>((value) => value);
      // Observe late errors so an unawaited background write never leaks an
      // unhandled async exception, while still letting callers await
      // `pendingOperation` if they want to reconcile its outcome.
      pending.ignore();
      final label = operationLabel ?? 'Firestore write';
      final idSuffix = operationId != null && operationId.isNotEmpty ? ' ($operationId)' : '';
      throw FirestoreWriteTimeoutException(
        '$label$idSuffix timed out after ${timeout.inMilliseconds}ms; '
        'underlying request may continue in the background',
        timeout,
        pendingOperation: pending,
        operationId: operationId,
        operationLabel: operationLabel,
        continuesInBackground: true,
      );
    },
  );
}

/// Bounds a one-shot, side-effect-free Firestore read or collection scan
/// [operation] with [timeout] (defaulting to [defaultFirestoreOperationTimeout]).
Future<T> withFirestoreReadTimeout<T>(
  Future<T> operation, {
  Duration timeout = defaultFirestoreOperationTimeout,
}) =>
    operation.timeout(timeout);
