import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/custom_content.dart';
import '../../domain/models.dart';

/// Client-side persistence for custom-section Trash cascade manifests
/// (`localStorage` on web, `SharedPreferences` on mobile).
///
/// Stores the exact hidden entry IDs and detached section-page IDs per trashed
/// category ID so restoring a soft-deleted custom section from Trash recovers
/// its cascade-affected children even after a full browser reload — without
/// adding extra fields to Firestore `categories/{id}` documents.
class CategoryTrashManifestStore {
  static const storageKey = 'church_portal_cat_trash_manifests_v1';

  final Future<SharedPreferences> Function() _loadPrefs;
  final DateTime Function() _now;
  final Duration retention;

  Future<SharedPreferences>? _prefsFuture;
  Future<void> _queue = Future<void>.value();
  Map<String, Map<String, dynamic>>? _cache;

  CategoryTrashManifestStore({
    Future<SharedPreferences> Function()? loadPrefs,
    DateTime Function()? now,
    this.retention = softDeleteRetention,
  })  : _loadPrefs = loadPrefs ?? SharedPreferences.getInstance,
        _now = now ?? (() => DateTime.now().toUtc());

  Future<SharedPreferences> _prefs() async {
    final existing = _prefsFuture;
    if (existing != null) return existing;
    final future = _loadPrefs();
    _prefsFuture = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_prefsFuture, future)) _prefsFuture = null;
      rethrow;
    }
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final run = _queue.then((_) => action());
    _queue = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Map<String, Map<String, dynamic>> _decodeAndPrune(String? raw, DateTime nowUtc) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final cutoffMs = nowUtc.subtract(retention).millisecondsSinceEpoch;
      final out = <String, Map<String, dynamic>>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || key.isEmpty || value is! Map) continue;
        final map = Map<String, dynamic>.from(value);
        final savedAtMs = map[CategoryTrashManifestFields.savedAtMs];
        if (savedAtMs is num && savedAtMs.toInt() < cutoffMs) continue;
        out[key] = map;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  /// Eagerly loads persisted manifests into the in-memory cache so subsequent
  /// [readCached] calls during Trash restore complete synchronously.
  Future<void> preload() => _serialized(() async {
        try {
          final sp = await _prefs();
          _cache = _decodeAndPrune(sp.getString(storageKey), _now().toUtc());
        } catch (_) {}
      });

  /// Synchronously reads the manifest for [categoryId] from the preloaded
  /// cache, returning `null` sets if absent, expired, or not yet preloaded.
  CategoryTrashManifest readCached(String categoryId) {
    final entry = _cache?[categoryId];
    if (entry == null) return (hiddenEntryIds: null, unlinkedPageIds: null);
    final savedAtMs = entry[CategoryTrashManifestFields.savedAtMs];
    final cutoffMs = _now().toUtc().subtract(retention).millisecondsSinceEpoch;
    if (savedAtMs is num && savedAtMs.toInt() < cutoffMs) {
      _cache?.remove(categoryId);
      return (hiddenEntryIds: null, unlinkedPageIds: null);
    }
    return parseCategoryTrashManifest(entry);
  }

  /// Loads the persisted manifest for [categoryId], or a `null`-field manifest
  /// if absent, expired, or storage is unavailable.
  Future<CategoryTrashManifest> load(String categoryId) => _serialized(() async {
        try {
          final sp = await _prefs();
          final all = _decodeAndPrune(sp.getString(storageKey), _now().toUtc());
          _cache = all;
          final entry = all[categoryId];
          if (entry == null) return (hiddenEntryIds: null, unlinkedPageIds: null);
          return parseCategoryTrashManifest(entry);
        } catch (_) {
          return (hiddenEntryIds: null, unlinkedPageIds: null);
        }
      });

  /// Persists the cascade manifest for a single [categoryId].
  Future<void> save(
    String categoryId, {
    required Iterable<String> hiddenEntryIds,
    required Iterable<String> unlinkedPageIds,
  }) =>
      saveAll({
        categoryId: (hiddenEntryIds: hiddenEntryIds, unlinkedPageIds: unlinkedPageIds),
      });

  /// Persists cascade manifests for multiple categories in one atomic storage write.
  Future<void> saveAll(
    Map<String, ({Iterable<String> hiddenEntryIds, Iterable<String> unlinkedPageIds})> manifests,
  ) {
    if (manifests.isEmpty) return Future<void>.value();
    final nowUtc = _now().toUtc();
    final encodedEntries = <String, Map<String, dynamic>>{
      for (final entry in manifests.entries)
        if (entry.key.isNotEmpty)
          entry.key: categoryTrashManifestEntry(
            hiddenEntryIds: entry.value.hiddenEntryIds,
            unlinkedPageIds: entry.value.unlinkedPageIds,
            savedAt: nowUtc,
          ),
    };
    if (encodedEntries.isEmpty) return Future<void>.value();
    final cache = _cache;
    if (cache != null) cache.addAll(encodedEntries);
    return _serialized(() async {
      try {
        final sp = await _prefs();
        final all = _decodeAndPrune(sp.getString(storageKey), nowUtc);
        all.addAll(encodedEntries);
        _cache = all;
        await sp.setString(storageKey, jsonEncode(all));
      } catch (_) {}
    });
  }

  /// Removes the persisted manifest for [categoryId].
  Future<void> remove(String categoryId) => removeAll([categoryId]);

  /// Removes persisted manifests for all [categoryIds].
  Future<void> removeAll(Iterable<String> categoryIds) {
    final targets = {
      for (final id in categoryIds)
        if (id.isNotEmpty) id,
    };
    if (targets.isEmpty) return Future<void>.value();
    for (final id in targets) {
      _cache?.remove(id);
    }
    return _serialized(() async {
      try {
        final sp = await _prefs();
        final all = _decodeAndPrune(sp.getString(storageKey), _now().toUtc());
        var changed = false;
        for (final id in targets) {
          if (all.remove(id) != null) changed = true;
        }
        _cache = all;
        if (!changed) return;
        if (all.isEmpty) {
          await sp.remove(storageKey);
        } else {
          await sp.setString(storageKey, jsonEncode(all));
        }
      } catch (_) {}
    });
  }
}
