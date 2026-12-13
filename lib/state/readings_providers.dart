import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/readings_store.dart';

/// Shared application-scoped [ReadingsStore] (ADR-167).
///
/// Preserves the in-memory readings cache across `/readings/:date` route visits
/// and closes the owned `http.Client` when the root [ProviderContainer] is
/// disposed. Kept outside `providers.dart` so `readings_store.dart` remains in
/// the deferred `readings_page` web chunk.
final readingsStoreProvider = Provider<ReadingsStore>((ref) {
  final store = ReadingsStore();
  ref.onDispose(store.close);
  return store;
});
