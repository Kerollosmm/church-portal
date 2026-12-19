/// Default bounded timeout for one-shot Firestore reads, collection scans,
/// writes, transactions, and batch commits in `/admin` and media repositories
/// (matching the existing `_getServerDoc` contract).
const Duration defaultFirestoreOperationTimeout = Duration(seconds: 15);

/// Bounds a Firestore write, transaction, or batch commit [operation] with
/// [timeout] (defaulting to [defaultFirestoreOperationTimeout]).
Future<T> withFirestoreWriteTimeout<T>(
  Future<T> operation, {
  Duration timeout = defaultFirestoreOperationTimeout,
}) =>
    operation.timeout(timeout);

/// Bounds a one-shot Firestore read or collection scan [operation] with
/// [timeout] (defaulting to [defaultFirestoreOperationTimeout]).
Future<T> withFirestoreReadTimeout<T>(
  Future<T> operation, {
  Duration timeout = defaultFirestoreOperationTimeout,
}) =>
    operation.timeout(timeout);
