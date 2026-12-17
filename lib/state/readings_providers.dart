import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/readings_store.dart';
import '../domain/readings.dart' show ReadingSpacing;
import 'providers.dart' show connectivityEnvProvider, connectivityProvider, installEnvProvider;

/// Device storage keys for `/readings` preferences (ADR-226).
const readingDarkModeStorageKey = 'church_portal_reading_dark_mode';
const readingSpacingStorageKey = 'church_portal_reading_spacing';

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

/// Local dark reading mode & verse spacing state for `/readings` (ADR-220, ADR-226).
class ReadingDarkModeNotifier extends Notifier<bool> {
  @override
  bool build() {
    final raw = ref.watch(installEnvProvider).readJson(readingDarkModeStorageKey)?['dark'];
    return raw is bool ? raw : false;
  }

  void toggle() => setDark(!state);

  void setDark(bool value) {
    if (state == value) return;
    state = value;
    try {
      ref.read(installEnvProvider).writeJson(readingDarkModeStorageKey, {'dark': value});
    } catch (_) {}
  }
}

final readingDarkModeProvider = NotifierProvider<ReadingDarkModeNotifier, bool>(ReadingDarkModeNotifier.new);

class ReadingSpacingNotifier extends Notifier<ReadingSpacing> {
  @override
  ReadingSpacing build() {
    final raw = ref.watch(installEnvProvider).readJson(readingSpacingStorageKey)?['spacing'];
    return raw == ReadingSpacing.line.name ? ReadingSpacing.line : ReadingSpacing.paragraph;
  }

  void toggle() => setSpacing(state == ReadingSpacing.paragraph ? ReadingSpacing.line : ReadingSpacing.paragraph);

  void setSpacing(ReadingSpacing value) {
    if (state == value) return;
    state = value;
    try {
      ref.read(installEnvProvider).writeJson(readingSpacingStorageKey, {'spacing': value.name});
    } catch (_) {}
  }
}

final readingSpacingProvider = NotifierProvider<ReadingSpacingNotifier, ReadingSpacing>(ReadingSpacingNotifier.new);
