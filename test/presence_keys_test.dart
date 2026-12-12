import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/admin_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: subtype_of_sealed_class

class _FakeUser implements User {
  @override
  String get uid => 'u-admin';
  @override
  String? get email => 'admin@church.org';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  @override
  User? get currentUser => _FakeUser();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Minimal in-memory [FirebaseFirestore] supporting `doc`, `collection`, `get`,
/// `set`, `batch`, and `runTransaction` for presence-key tests.
class _FakeFirestore implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store = {};
  int _tick = 0;
  int getCount = 0;
  int batchUpdateCount = 0;

  DateTime nextServerTime() => DateTime.utc(2026, 11, 20, 10, 0, ++_tick);

  Map<String, dynamic> applyWrite(
    Map<String, dynamic>? existing,
    Map<String, dynamic> incoming,
    SetOptions? options,
    DateTime serverTime,
  ) {
    final result = options == null ? <String, dynamic>{} : <String, dynamic>{...?existing};
    final keysToWrite = options?.mergeFields != null
        ? options!.mergeFields!.map((fp) => fp.components.single).toSet()
        : incoming.keys.toSet();
    for (final k in keysToWrite) {
      if (!incoming.containsKey(k)) continue;
      final v = incoming[k];
      if (v == FieldValue.delete()) {
        result.remove(k);
      } else {
        result[k] = v == FieldValue.serverTimestamp() ? Timestamp.fromDate(serverTime) : v;
      }
    }
    return result;
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) => _FakeDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _FakeCollectionRef(this, collectionPath);

  @override
  WriteBatch batch() => _FakeBatch(this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _FakeTx(this);
    final result = await transactionHandler(tx);
    tx.commit();
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCollectionRef implements CollectionReference<Map<String, dynamic>> {
  final _FakeFirestore db;
  @override
  final String path;
  _FakeCollectionRef(this.db, this.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    final id = path ?? 'auto-${++db._tick}';
    return _FakeDocRef(db, '${this.path}/$id', id: id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final _FakeFirestore db;
  @override
  final String path;
  @override
  final String id;
  _FakeDocRef(this.db, this.path, {String? id}) : id = id ?? path.split('/').last;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.getCount++;
    final raw = db.store[path];
    return _FakeSnap(id, raw == null ? null : Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    db.store[path] = db.applyWrite(db.store[path], data, options, db.nextServerTime());
  }

  @override
  Future<void> delete() async => db.store.remove(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  _FakeSnap(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBatch implements WriteBatch {
  final _FakeFirestore db;
  final List<({String path, Map<String, dynamic>? data, SetOptions? options, bool isDelete, bool isUpdate})> _ops = [];
  _FakeBatch(this.db);

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    _ops.add((
      path: document.path,
      data: Map<String, dynamic>.from(data as Map),
      options: options,
      isDelete: false,
      isUpdate: false,
    ));
  }

  @override
  void update<T>(DocumentReference<T> document, T data) {
    final mapped = (data as Map).map((k, v) => MapEntry(k.toString(), v));
    _ops.add((
      path: document.path,
      data: mapped,
      options: SetOptions(mergeFields: mapped.keys.toList()),
      isDelete: false,
      isUpdate: true,
    ));
  }

  @override
  void delete(DocumentReference<Object?> document) {
    _ops.add((path: document.path, data: null, options: null, isDelete: true, isUpdate: false));
  }

  @override
  Future<void> commit() async {
    final t = db.nextServerTime();
    for (final op in _ops) {
      if (op.isDelete) {
        db.store.remove(op.path);
      } else if (op.isUpdate) {
        if (!db.store.containsKey(op.path)) {
          throw FirebaseException(plugin: 'cloud_firestore', code: 'not-found');
        }
        db.batchUpdateCount++;
        db.store[op.path] = db.applyWrite(db.store[op.path], op.data!, op.options, t);
      } else {
        db.store[op.path] = db.applyWrite(db.store[op.path], op.data!, op.options, t);
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTx implements Transaction {
  final _FakeFirestore db;
  final List<({String path, Map<String, dynamic>? data, SetOptions? options, bool isDelete})> _ops = [];
  _FakeTx(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> documentReference) async {
    final raw = db.store[documentReference.path];
    return _FakeSnap(
      documentReference.id,
      raw == null ? null : Map<String, dynamic>.from(raw),
    ) as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(DocumentReference<T> documentReference, T data, [SetOptions? options]) {
    _ops.add((
      path: documentReference.path,
      data: Map<String, dynamic>.from(data as Map),
      options: options,
      isDelete: false,
    ));
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    _ops.add((path: documentReference.path, data: null, options: null, isDelete: true));
    return this;
  }

  void commit() {
    final t = db.nextServerTime();
    for (final op in _ops) {
      if (op.isDelete) {
        db.store.remove(op.path);
      } else {
        db.store[op.path] = db.applyWrite(db.store[op.path], op.data!, op.options, t);
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// #143 (ADR-094): the public filtered queries need `visible` / `active` and
/// `deletedAt` present on every content document.
void main() {
  group('withPresenceKeys', () {
    test('adds deletedAt: null and visible: true to a new content doc', () {
      for (final col in publicVisibleCollections) {
        final out = withPresenceKeys(col, {'nameAr': 'x'});
        expect(out['deletedAt'], isNull, reason: col);
        expect(out.containsKey('deletedAt'), isTrue, reason: col);
        expect(out['visible'], isTrue, reason: col);
        expect(out.containsKey('active'), isFalse, reason: col);
      }
    });

    test('seasons get active instead of visible', () {
      final out = withPresenceKeys('seasons', {'key': 'fast'});
      expect(out, {'key': 'fast', 'deletedAt': null, 'active': true});
    });

    test('never overrides an explicit value', () {
      expect(withPresenceKeys('pages', {'visible': false})['visible'], isFalse);
      expect(withPresenceKeys('seasons', {'active': false})['active'], isFalse);
      final ts = DateTime.utc(2026);
      expect(withPresenceKeys('liturgies', {'deletedAt': ts})['deletedAt'], ts);
    });

    test('leaves other collections untouched', () {
      final data = {'status': 'new'};
      expect(identical(withPresenceKeys('contact_messages', data), data), isTrue);
      expect(withPresenceKeys('admins', {'role': 'editor'}).containsKey('deletedAt'), isFalse);
    });
  });

  test('every seeded content doc carries the keys the public queries filter on', () {
    final seed = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
    for (final entry in seed.entries) {
      if (entry.key == 'settings') continue;
      for (final doc in (entry.value as Map<String, dynamic>).entries) {
        final data = doc.value as Map<String, dynamic>;
        final where = '${entry.key}/${doc.key}';
        expect(data.containsKey('deletedAt') && data['deletedAt'] == null, isTrue, reason: where);
        if (entry.key == 'seasons') {
          expect(data['active'], isA<bool>(), reason: where);
        } else {
          expect(data['visible'], isA<bool>(), reason: where);
        }
      }
    }
  });

  group('AdminRepository presence keys on create vs update', () {
    test('save(auto-id) still stamps keys', () async {
      final db = _FakeFirestore();
      final repo = AdminRepository(db, _FakeAuth());

      final litId = await repo.save('liturgies', null, {'nameAr': 'قداس الأحد'});
      final lit = db.store['liturgies/$litId']!;
      expect(lit['visible'], isTrue);
      expect(lit.containsKey('deletedAt'), isTrue);
      expect(lit['deletedAt'], isNull);

      final seasonId = await repo.save('seasons', null, {'key': 'lent'});
      final season = db.store['seasons/$seasonId']!;
      expect(season['active'], isTrue);
      expect(season.containsKey('deletedAt'), isTrue);
      expect(season['deletedAt'], isNull);

      final msgId = await repo.save('contact_messages', null, {'status': 'new'});
      final msg = db.store['contact_messages/$msgId']!;
      expect(msg.containsKey('visible'), isFalse);
      expect(msg.containsKey('deletedAt'), isFalse);
    });

    test('save(explicit new id) stamps keys on create', () async {
      final db = _FakeFirestore();
      final repo = AdminRepository(db, _FakeAuth());

      await repo.save('liturgies', 'custom-lit', {'nameAr': 'قداس خاص'});
      final lit = db.store['liturgies/custom-lit']!;
      expect(lit['nameAr'], 'قداس خاص');
      expect(lit['visible'], isTrue);
      expect(lit.containsKey('deletedAt'), isTrue);
      expect(lit['deletedAt'], isNull);

      await repo.save('seasons', 'custom-season', {'key': 'advent'});
      final season = db.store['seasons/custom-season']!;
      expect(season['active'], isTrue);
      expect(season.containsKey('deletedAt'), isTrue);
      expect(season['deletedAt'], isNull);
    });

    test('save(explicit existing id) with partial map does not add or overwrite visible/active/deletedAt', () async {
      final db = _FakeFirestore();
      final deletedTs = Timestamp.fromDate(DateTime.utc(2026, 11, 1));
      db.store['liturgies/l1'] = {
        'nameAr': 'قداس قديم',
        'visible': false,
        'deletedAt': deletedTs,
      };
      db.store['seasons/s1'] = {
        'key': 'fast',
        'active': false,
        'deletedAt': deletedTs,
      };
      final repo = AdminRepository(db, _FakeAuth());

      await repo.save('liturgies', 'l1', {'seasonKey': 'fast'});
      expect(db.store['liturgies/l1']!['seasonKey'], 'fast');
      expect(db.store['liturgies/l1']!['visible'], isFalse);
      expect(db.store['liturgies/l1']!['deletedAt'], deletedTs);

      await repo.save('seasons', 's1', {'nameAr': 'صوم'});
      expect(db.store['seasons/s1']!['nameAr'], 'صوم');
      expect(db.store['seasons/s1']!['active'], isFalse);
      expect(db.store['seasons/s1']!['deletedAt'], deletedTs);
    });

    test('saveDocFresh allowCreate on content collection stamps keys; update path does not', () async {
      final db = _FakeFirestore();
      final repo = AdminRepository(db, _FakeAuth());

      final createdAt = await repo.saveDocFresh(
        'pages/p-new',
        {'slug': 'new-page', 'titleAr': 'صفحة جديدة'},
        expectedUpdatedAt: null,
        allowCreate: true,
      );
      expect(createdAt, isNotNull);
      final createdPage = db.store['pages/p-new']!;
      expect(createdPage['visible'], isTrue);
      expect(createdPage.containsKey('deletedAt'), isTrue);
      expect(createdPage['deletedAt'], isNull);

      await repo.saveDocFresh(
        'seasons/s-new',
        {'key': 'nativity'},
        expectedUpdatedAt: null,
        allowCreate: true,
      );
      final createdSeason = db.store['seasons/s-new']!;
      expect(createdSeason['active'], isTrue);
      expect(createdSeason.containsKey('deletedAt'), isTrue);
      expect(createdSeason['deletedAt'], isNull);

      // Existing hidden + soft-deleted doc updated via saveDocFresh keeps its flags intact.
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      final deletedTs = Timestamp.fromDate(DateTime.utc(2026, 11, 2));
      db.store['pages/p-existing'] = {
        'slug': 'existing',
        'titleAr': 'قديم',
        'visible': false,
        'deletedAt': deletedTs,
        'updatedAt': Timestamp.fromDate(t0),
      };
      final updatedAt = await repo.saveDocFresh(
        'pages/p-existing',
        {'titleAr': 'محدث'},
        expectedUpdatedAt: t0,
        allowCreate: true,
      );
      expect(updatedAt, isNotNull);
      expect(db.store['pages/p-existing']!['titleAr'], 'محدث');
      expect(db.store['pages/p-existing']!['visible'], isFalse);
      expect(db.store['pages/p-existing']!['deletedAt'], deletedTs);

      // Non-content allowCreate remains untouched.
      await repo.saveDocFresh(
        'settings/features',
        {'theme': 'navy'},
        expectedUpdatedAt: null,
        allowCreate: true,
      );
      expect(db.store['settings/features']!.containsKey('visible'), isFalse);
      expect(db.store['settings/features']!.containsKey('deletedAt'), isFalse);
    });

    test('batchWrite creates missing content docs with keys and leaves existing partial updates unchanged', () async {
      final db = _FakeFirestore();
      final deletedTs = Timestamp.fromDate(DateTime.utc(2026, 11, 3));
      db.store['liturgies/l-existing'] = {
        'nameAr': 'قداس',
        'visible': false,
        'deletedAt': deletedTs,
      };
      db.store['pages/p-existing'] = {
        'slug': 'p1',
        'visible': true,
        'deletedAt': deletedTs,
      };
      db.store['entries/e-restore'] = {
        'titleAr': 'عنصر',
        'visible': false,
        'deletedAt': deletedTs,
      };
      final repo = AdminRepository(db, _FakeAuth());

      await repo.batchWrite(
        updates: {
          ('liturgies', 'l-new'): {'nameAr': 'قداس جديد'},
          ('seasons', 's-new'): {'key': 'pentecost'},
          ('liturgies', 'l-existing'): {'seasonKey': 'x'},
          ('pages', 'p-existing'): {'visible': false},
          ('entries', 'e-restore'): {'deletedAt': null},
          ('admins', 'u1'): {'role': 'editor'},
        },
      );

      // Created content docs get presence keys.
      expect(db.store['liturgies/l-new']!['visible'], isTrue);
      expect(db.store['liturgies/l-new']!.containsKey('deletedAt'), isTrue);
      expect(db.store['liturgies/l-new']!['deletedAt'], isNull);

      expect(db.store['seasons/s-new']!['active'], isTrue);
      expect(db.store['seasons/s-new']!.containsKey('deletedAt'), isTrue);
      expect(db.store['seasons/s-new']!['deletedAt'], isNull);

      // Existing partial updates never gain or overwrite presence keys.
      expect(db.store['liturgies/l-existing']!['seasonKey'], 'x');
      expect(db.store['liturgies/l-existing']!['visible'], isFalse);
      expect(db.store['liturgies/l-existing']!['deletedAt'], deletedTs);

      expect(db.store['pages/p-existing']!['visible'], isFalse);
      expect(db.store['pages/p-existing']!['deletedAt'], deletedTs);

      expect(db.store['entries/e-restore']!['deletedAt'], isNull);
      expect(db.store['entries/e-restore']!['visible'], isFalse);

      // Non-content missing doc stays untouched.
      expect(db.store['admins/u1']!.containsKey('visible'), isFalse);
      expect(db.store['admins/u1']!.containsKey('deletedAt'), isFalse);
    });

    test('batchWrite with existingOnly: true issues 0 .get() reads and uses batch.update without altering presence keys',
        () async {
      final db = _FakeFirestore();
      final deletedTs = Timestamp.fromDate(DateTime.utc(2026, 11, 3));
      db.store['liturgies/l1'] = {'nameAr': 'قداس', 'visible': false, 'deletedAt': deletedTs};
      db.store['seasons/s1'] = {'key': 'lent', 'active': false, 'deletedAt': null};
      db.store['pages/p1'] = {'slug': 'about', 'visible': true, 'deletedAt': null};
      db.store['entries/e1'] = {'titleAr': 'خبر', 'visible': true, 'deletedAt': deletedTs};
      db.store['categories/c1'] = {'nameAr': 'قسم', 'visible': false, 'deletedAt': null};
      final repo = AdminRepository(db, _FakeAuth());

      // Baseline: default batchWrite performs N .get() reads for partial updates on public-visible collections.
      await repo.batchWrite(
        updates: {
          ('liturgies', 'l1'): {'sample': false},
          ('seasons', 's1'): {'nameAr': 'الصوم'},
          ('pages', 'p1'): {'categoryId': ''},
        },
      );
      expect(db.getCount, 3);
      expect(db.batchUpdateCount, 0);

      // With existingOnly: true, 0 .get() reads are issued and batch.update writes stamped fields.
      db.getCount = 0;
      db.batchUpdateCount = 0;
      await repo.batchWrite(
        updates: {
          ('liturgies', 'l1'): {'seasonKey': 'lent'},
          ('seasons', 's1'): {'nameEn': 'Great Lent'},
          ('pages', 'p1'): {'placement': 'link', 'categoryId': ''},
          ('entries', 'e1'): {'sample': false},
          ('categories', 'c1'): {'order': 20},
        },
        existingOnly: true,
      );

      expect(db.getCount, 0);
      expect(db.batchUpdateCount, 5);

      expect(db.store['liturgies/l1']!['seasonKey'], 'lent');
      expect(db.store['liturgies/l1']!['visible'], isFalse);
      expect(db.store['liturgies/l1']!['deletedAt'], deletedTs);
      expect(db.store['liturgies/l1']!['updatedBy'], 'admin@church.org');
      expect(db.store['liturgies/l1']!['updatedAt'], isA<Timestamp>());

      expect(db.store['seasons/s1']!['nameEn'], 'Great Lent');
      expect(db.store['seasons/s1']!['active'], isFalse);
      expect(db.store['seasons/s1']!['deletedAt'], isNull);

      expect(db.store['pages/p1']!['placement'], 'link');
      expect(db.store['pages/p1']!['visible'], isTrue);
      expect(db.store['pages/p1']!['deletedAt'], isNull);

      expect(db.store['entries/e1']!['sample'], isFalse);
      expect(db.store['entries/e1']!['visible'], isTrue);
      expect(db.store['entries/e1']!['deletedAt'], deletedTs);

      expect(db.store['categories/c1']!['order'], 20);
      expect(db.store['categories/c1']!['visible'], isFalse);
      expect(db.store['categories/c1']!['deletedAt'], isNull);
    });

    test('batchWrite with existingOnly: true rejects missing document instead of creating it', () async {
      final db = _FakeFirestore();
      final repo = AdminRepository(db, _FakeAuth());

      await expectLater(
        repo.batchWrite(
          updates: {
            ('liturgies', 'missing-doc'): {'visible': false},
          },
          existingOnly: true,
        ),
        throwsA(isA<FirebaseException>().having((e) => e.code, 'code', 'not-found')),
      );
      expect(db.getCount, 0);
      expect(db.store.containsKey('liturgies/missing-doc'), isFalse);
    });
  });
}
