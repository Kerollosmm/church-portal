import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/readings_store.dart';
import '../domain/readings.dart' show ReadingSpacing;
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

/// Local dark reading mode state for `/readings` (ADR-220; does not rewrite global theme).
class ReadingDarkModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
  void setDark(bool value) => state = value;
}

final readingDarkModeProvider = NotifierProvider<ReadingDarkModeNotifier, bool>(ReadingDarkModeNotifier.new);

/// Local verse/line spacing preference for Katameros passages (ADR-220).
class ReadingSpacingNotifier extends Notifier<ReadingSpacing> {
  @override
  ReadingSpacing build() => ReadingSpacing.paragraph;
  void toggle() => state = state == ReadingSpacing.paragraph ? ReadingSpacing.line : ReadingSpacing.paragraph;
  void setSpacing(ReadingSpacing value) => state = value;
}

final readingSpacingProvider = NotifierProvider<ReadingSpacingNotifier, ReadingSpacing>(ReadingSpacingNotifier.new);
