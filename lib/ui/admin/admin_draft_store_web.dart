import 'package:web/web.dart' as web;

import 'admin_draft_store.dart' show DraftKeyValueStorage;

class _SessionDraftStorage implements DraftKeyValueStorage {
  const _SessionDraftStorage();

  @override
  String? getItem(String key) {
    try {
      return web.window.sessionStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  @override
  void setItem(String key, String value) {
    try {
      web.window.sessionStorage.setItem(key, value);
    } catch (_) {}
  }

  @override
  void removeItem(String key) {
    try {
      web.window.sessionStorage.removeItem(key);
    } catch (_) {}
  }

  @override
  List<String> keys() {
    try {
      final storage = web.window.sessionStorage;
      final out = <String>[];
      for (var i = 0; i < storage.length; i++) {
        final k = storage.key(i);
        if (k != null) out.add(k);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}

DraftKeyValueStorage createDraftStorage() => const _SessionDraftStorage();
