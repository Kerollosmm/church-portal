import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/readings_store.dart';
import 'providers.dart' show connectivityEnvProvider, connectivityProvider;

/// Shared application-scoped [ReadingsStore] (ADR-167, ADR-168).
///
/// Preserves the in-memory readings cache across `/readings/:date` route visits,
/// fails fast when offline via live [connectivityProvider] updates without
/// recreating the store, and closes the owned `http.Client` when the root
/// [ProviderContainer] is disposed.
final readingsStoreProvider = Provider<ReadingsStore>((ref) {
  ref.listen<AsyncValue<bool>>(connectivityProvider, (_, _) {});
  final store = ReadingsStore(
    isOffline: () {
      final online = ref.read(connectivityProvider).value ?? ref.read(connectivityEnvProvider).isOnline;
      return !online;
    },
  );
  ref.onDispose(store.close);
  return store;
});
