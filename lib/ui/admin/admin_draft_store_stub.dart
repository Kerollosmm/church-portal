import 'admin_draft_store.dart' show DraftKeyValueStorage;

class _NoopDraftStorage implements DraftKeyValueStorage {
  const _NoopDraftStorage();

  @override
  String? getItem(String key) => null;

  @override
  void setItem(String key, String value) {}

  @override
  void removeItem(String key) {}

  @override
  List<String> keys() => const [];
}

DraftKeyValueStorage createDraftStorage() => const _NoopDraftStorage();
