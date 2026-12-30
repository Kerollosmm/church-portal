import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

FieldDef testField(FieldType t) => FieldDef('k', 'ك', 'k', t);

FieldDef testTextField({FieldType type = FieldType.text, bool required = false, int maxLength = 0}) =>
    FieldDef('k', 'ك', 'k', type, required: required, maxLength: maxLength);

FieldDef testNumField(FieldType type, {num? min, num? max}) => FieldDef('k', 'ك', 'k', type, min: min, max: max);

FieldDef testUrlField({bool allowPath = false}) => FieldDef('k', 'ك', 'k', FieldType.url, allowPath: allowPath);

/// WCAG 2.x contrast ratio between two opaque colours.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Widget adminTestApp(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    );

Future<void> confirmDeleteTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
}

/// Triggers save on a [DocEditor]: taps the sticky bottom [UnsavedBar] save
/// button when visible (dirty form or prefilled new template), or invokes
/// [DocEditorState.save] directly when testing validation / no-op save on a
/// clean form where [UnsavedBar] is intentionally hidden.
Future<void> triggerDocEditorSave(WidgetTester tester) async {
  final btn = find.byKey(const ValueKey('unsaved-bar-save'));
  if (btn.evaluate().isNotEmpty) {
    if (find.byType(SnackBar).evaluate().isNotEmpty) {
      ScaffoldMessenger.maybeOf(tester.element(btn))?.removeCurrentSnackBar();
      await tester.pump();
    }
    await tester.tap(btn);
  } else {
    final state = tester.state<DocEditorState>(find.byType(DocEditor));
    unawaited(state.save());
    await tester.pump();
  }
}

class MediaTestAdminBackend extends TestAdminBackend {
  final TestMediaRepo _media;
  MediaTestAdminBackend(this._media, {super.initialCollections});

  @override
  MediaRepository? get media => _media;
}

class SilentOverviewBackend extends TestAdminBackend {
  final Stream<List<AdminDoc>>? Function(String collection)? onWatchCollection;
  final Stream<AdminDoc?>? Function(String path)? onWatchDoc;

  SilentOverviewBackend({
    super.initialCollections,
    super.initialDocs,
    this.onWatchCollection,
    this.onWatchDoc,
  });

  @override
  Stream<List<AdminDoc>> watch(String collection) =>
      onWatchCollection?.call(collection) ?? super.watch(collection);

  @override
  Stream<AdminDoc?> watchDoc(String path) => onWatchDoc?.call(path) ?? super.watchDoc(path);
}

class TestAdminBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> collections = {};
  final Map<String, Map<String, dynamic>> docs = {};
  final List<String> deletedIds = [];
  final List<String> savedPaths = [];
  final List<(String, Map<String, dynamic>)> docSaves = [];
  final List<({String collection, String? id, Map<String, dynamic> data})> savedDocs = [];
  final List<({String collection, List<String> ids, int base})> reorderCalls = [];
  final List<({String collection, String id, Map<String, dynamic> data})> updates = [];
  final List<({Map<(String, String), Map<String, dynamic>> updates, List<(String, String)> deletes})> batchCalls = [];
  final List<({String uid, String email, String role})> setAdminCalls = [];
  bool failDelete = false;
  bool failUpdate = false;

  TestAdminBackend({
    Map<String, List<AdminDoc>>? initialCollections,
    Map<String, Map<String, dynamic>>? initialDocs,
  }) {
    if (initialCollections != null) collections.addAll(initialCollections);
    if (initialDocs != null) docs.addAll(initialDocs);
  }

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    return Stream.value(collections[collection] ?? const []);
  }

  AdminDoc? _findInCollections(String path) {
    final slash = path.indexOf('/');
    if (slash <= 0 || slash == path.length - 1 || path.indexOf('/', slash + 1) != -1) return null;
    final col = path.substring(0, slash);
    final id = path.substring(slash + 1);
    final list = collections[col];
    if (list == null) return null;
    for (final doc in list) {
      if (doc.id == id) return doc;
    }
    return null;
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final d = docs[path];
    if (d != null) return Stream.value(AdminDoc(path.split('/').last, d));
    if (docs.containsKey(path)) return Stream.value(null);
    return Stream.value(_findInCollections(path));
  }

  @override
  Future<void> delete(String collection, String id) async {
    if (failDelete) throw StateError('delete blocked');
    deletedIds.add('$collection/$id');
    collections[collection]?.removeWhere((doc) => doc.id == id);
  }

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    batchCalls.add((updates: updates, deletes: deletes));
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    savedDocs.add((collection: collection, id: id, data: Map<String, dynamic>.from(data)));
    return id ?? 'new';
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    if (failUpdate) throw StateError('update blocked');
    updates.add((collection: collection, id: id, data: Map<String, dynamic>.from(data)));
    final list = collections[collection];
    if (list != null) {
      for (final doc in list) {
        if (doc.id == id) {
          doc.data.addAll(data);
          if (data.containsKey('deletedAt') && data['deletedAt'] == null) {
            doc.data.remove('deletedAt');
          }
          if (data.containsKey('expiresAt') && data['expiresAt'] == null) {
            doc.data.remove('expiresAt');
          }
        }
      }
    }
  }

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {
    reorderCalls.add((collection: collection, ids: List<String>.from(ids), base: base));
  }

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {
    setAdminCalls.add((uid: uid, email: email, role: role));
    final list = collections['admins'];
    if (list != null) {
      for (final doc in list) {
        if (doc.id == uid) {
          doc.data['email'] = email;
          doc.data['role'] = role;
        }
      }
    }
  }

  @override
  Future<void> removeAdmin(String uid) async {}

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    savedPaths.add(path);
    docSaves.add((path, Map<String, dynamic>.from(data)));
    final existing = _findInCollections(path);
    if (existing != null) {
      existing.data.addAll(data);
    }
    if (existing == null || docs.containsKey(path)) {
      docs[path] = data;
    }
  }
}

class ReactiveAdminBackend extends TestAdminBackend {
  final StreamController<List<AdminDoc>> controller;

  ReactiveAdminBackend({
    required this.controller,
    super.initialCollections,
  });

  @override
  Stream<List<AdminDoc>> watch(String collection) async* {
    yield [for (final d in collections[collection] ?? const <AdminDoc>[]) AdminDoc(d.id, Map<String, dynamic>.from(d.data))];
    yield* controller.stream;
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await super.update(collection, id, data);
    if (!controller.isClosed) {
      controller.add([
        for (final d in collections[collection] ?? const <AdminDoc>[]) AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
      ]);
    }
  }

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {
    await super.setAdmin(uid, email: email, role: role);
    if (!controller.isClosed) {
      controller.add([
        for (final d in collections['admins'] ?? const <AdminDoc>[]) AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
      ]);
    }
  }
}

class StreamingDocBackend extends TestAdminBackend {
  final Map<String, StreamController<AdminDoc?>> _controllers = {};

  StreamingDocBackend({super.initialDocs});

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _controllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final d = docs[path];
        c.add(d == null ? null : AdminDoc(path.split('/').last, d));
      }
    });
    return c.stream;
  }

  void emitDoc(String path, Map<String, dynamic>? data) {
    if (data == null) {
      docs.remove(path);
      _controllers[path]?.add(null);
      return;
    }
    docs[path] = data;
    _controllers[path]?.add(AdminDoc(path.split('/').last, data));
  }

  void dispose() {
    for (final c in _controllers.values) {
      c.close();
    }
  }
}

class TestMediaRepo implements MediaRepository {
  final List<String> deleted = [];
  final Map<String, List<String>> refs = {};

  @override
  String get source => 'firestore';

  @override
  Future<Uint8List?> load(String mediaId) async => null;

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    refs['m1'] = [if (initialRef != null && initialRef.isNotEmpty) initialRef];
    return MediaImage(source: MediaSource.inline, mediaId: 'm1');
  }

  @override
  Future<void> delete(String mediaId) async {
    if (refs[mediaId]?.isNotEmpty == true) {
      throw MediaReferencedException(mediaId);
    }
    deleted.add(mediaId);
    refs.remove(mediaId);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    final removed = <String>{};
    final skipped = <String>{};
    for (final mediaId in mediaIds) {
      if (committedRefsSnapshot?[mediaId]?.isNotEmpty == true || refs[mediaId]?.isNotEmpty == true) {
        skipped.add(mediaId);
        continue;
      }
      await delete(mediaId);
      removed.add(mediaId);
    }
    return (deleted: removed, skippedReferenced: skipped);
  }

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) async {
    final list = refs[mediaId];
    if (list == null) return true;
    if (docPath != null && docPath.isNotEmpty && list.contains(docPath)) return true;
    return list.length < MediaLimits.maxRefs;
  }

  @override
  Future<void> addRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null || list.contains(docPath)) return;
    if (list.length >= MediaLimits.maxRefs) throw MediaRefLimitException(mediaId);
    list.add(docPath);
  }

  @override
  Future<int?> removeRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null) return null;
    list.remove(docPath);
    return list.length;
  }

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null) return false;
    list.remove(docPath);
    if (list.isEmpty) {
      await delete(mediaId);
      return true;
    }
    return false;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async {
    final removed = <String>{};
    for (final mediaId in mediaIds) {
      if (await releaseDocMediaRef(mediaId, docPath)) removed.add(mediaId);
    }
    return removed;
  }

  @override
  Future<void> setRefs(String mediaId, List<String> newRefs) async {
    refs[mediaId] = List<String>.from(newRefs);
  }

  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async =>
      const (items: <MediaListItem>[], nextCursor: null, hasMore: false);
}

class SlowSaveBackend extends TestAdminBackend {
  Completer<void>? _pending;
  final Map<String, StreamController<AdminDoc?>> _docControllers = {};

  SlowSaveBackend({super.initialDocs});

  void holdNextSave() {
    _pending = Completer<void>();
  }

  void releaseNextSave() {
    _pending?.complete();
    _pending = null;
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _docControllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final d = docs[path];
        c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
      }
    });
    return c.stream;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    final pending = _pending;
    if (pending != null) {
      await pending.future;
    }
    savedPaths.add(path);
    docs[path] = {...?docs[path], ...data};
    final c = _docControllers[path];
    if (c != null && !c.isClosed) {
      c.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(docs[path]!)));
    }
  }
}

class ControllableOverviewBackend extends TestAdminBackend {
  final Stream<List<AdminDoc>> Function() alertsStream;
  bool useEmptyAlerts = false;

  ControllableOverviewBackend({
    required this.alertsStream,
    super.initialDocs,
  });

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    if (collection == 'alerts' && !useEmptyAlerts) {
      return alertsStream();
    }
    return super.watch(collection);
  }
}

class FailingRollbackSaveBackend extends TestAdminBackend {
  final Map<String, StreamController<AdminDoc?>> _docControllers = {};
  bool failSave = true;

  FailingRollbackSaveBackend({super.initialDocs});

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _docControllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final d = docs[path];
        c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
      }
    });
    return c.stream;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    savedPaths.add(path);
    final c = _docControllers[path];
    if (failSave) {
      final original = docs[path];
      if (c != null && !c.isClosed) {
        c.add(AdminDoc(path.split('/').last, {...?original, ...data, 'updatedAt': null}));
      }
      if (c != null && !c.isClosed) {
        c.add(original == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(original)));
      }
      throw StateError('Firestore save failed');
    }
  }
}


class DelayedSaveBackend extends TestAdminBackend {
  final Future<void> delay;
  final Map<String, StreamController<AdminDoc?>> _docControllers = {};

  DelayedSaveBackend(this.delay, {super.initialDocs});

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _docControllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final d = docs[path];
        c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
      }
    });
    return c.stream;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    await delay;
    savedPaths.add(path);
    docs[path] = {...?docs[path], ...data};
    final c = _docControllers[path];
    if (c != null && !c.isClosed) {
      c.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(docs[path]!)));
    }
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await delay;
    final path = '$collection/$id';
    savedPaths.add(path);
    docs[path] = {...?docs[path], ...data};
    final c = _docControllers[path];
    if (c != null && !c.isClosed) {
      c.add(AdminDoc(id, Map<String, dynamic>.from(docs[path]!)));
    }
  }
}

class PermissionDeniedBackend extends TestAdminBackend {

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
      message: 'Missing or insufficient permissions.',
    );
  }
}

class ControlledUpdateBackend extends TestAdminBackend {
  final Map<String, StreamController<List<AdminDoc>>> _controllers = {};
  final Map<String, Completer<void>> _holds = {};
  final Map<String, Completer<void>> _deleteHolds = {};
  bool emitOnUpdate = true;

  ControlledUpdateBackend({super.initialCollections});

  Completer<void> hold(String collection, String id) {
    final c = Completer<void>();
    _holds['$collection:$id'] = c;
    return c;
  }

  Completer<void> holdDelete(String collection, String id) {
    final c = Completer<void>();
    _deleteHolds['$collection:$id'] = c;
    return c;
  }

  @override
  Future<void> delete(String collection, String id) async {
    final hold = _deleteHolds.remove('$collection:$id');
    if (hold != null) {
      await hold.future;
    }
    await super.delete(collection, id);
  }

  void emitSnapshot(String collection) {
    final c = _controllers[collection];
    if (c != null && !c.isClosed) {
      c.add([
        for (final d in collections[collection] ?? const <AdminDoc>[])
          AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
      ]);
    }
  }

  @override
  Stream<List<AdminDoc>> watch(String collection) async* {
    yield [
      for (final d in collections[collection] ?? const <AdminDoc>[])
        AdminDoc(d.id, Map<String, dynamic>.from(d.data)),
    ];
    final c = _controllers.putIfAbsent(collection, () => StreamController<List<AdminDoc>>.broadcast());
    yield* c.stream;
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    final hold = _holds.remove('$collection:$id');
    updates.add((collection: collection, id: id, data: Map<String, dynamic>.from(data)));
    if (hold != null) {
      await hold.future;
    }
    final list = collections[collection];
    if (list != null) {
      for (final doc in list) {
        if (doc.id == id) {
          doc.data.addAll(data);
        }
      }
    }
    if (emitOnUpdate) {
      emitSnapshot(collection);
    }
  }

  void dispose() {
    for (final c in _controllers.values) {
      c.close();
    }
  }
}
