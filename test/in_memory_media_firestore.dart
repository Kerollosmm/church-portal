import 'package:cloud_firestore/cloud_firestore.dart';

// ignore: subtype_of_sealed_class
class InMemoryMediaQueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  InMemoryMediaQueryDocSnap(this.id, this._data);
  @override
  bool get exists => true;
  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class InMemoryMediaQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  InMemoryMediaQuerySnap(this.docs);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class InMemoryMediaDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  InMemoryMediaDocSnap(this.id, this._data);
  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class InMemoryMediaDocRef implements DocumentReference<Map<String, dynamic>> {
  final InMemoryMediaFirestore db;
  @override
  final String path;
  @override
  String get id => path.split('/').last;
  InMemoryMediaDocRef(this.db, this.path);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      InMemoryMediaDocSnap(id, db.store[path]);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    db.store[path] = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    final cur = Map<String, dynamic>.from(db.store[path] ?? const {});
    for (final e in data.entries) {
      cur['${e.key}'] = e.value;
    }
    db.store[path] = cur;
  }

  @override
  Future<void> delete() async {
    db.store.remove(path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class InMemoryMediaQuery implements Query<Map<String, dynamic>> {
  final InMemoryMediaFirestore db;
  final String path;
  final String? orderByField;
  final bool descending;
  final int? limitCount;
  final String? startAfterId;

  InMemoryMediaQuery(
    this.db,
    this.path, {
    this.orderByField,
    this.descending = false,
    this.limitCount,
    this.startAfterId,
  });

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) => InMemoryMediaQuery(
        db,
        path,
        orderByField: field.toString(),
        descending: descending,
        limitCount: limitCount,
        startAfterId: startAfterId,
      );

  @override
  Query<Map<String, dynamic>> limit(int limit) => InMemoryMediaQuery(
        db,
        path,
        orderByField: orderByField,
        descending: descending,
        limitCount: limit,
        startAfterId: startAfterId,
      );

  @override
  Query<Map<String, dynamic>> startAfterDocument(DocumentSnapshot<Object?> documentSnapshot) => InMemoryMediaQuery(
        db,
        path,
        orderByField: orderByField,
        descending: descending,
        limitCount: limitCount,
        startAfterId: documentSnapshot.id,
      );

  List<InMemoryMediaQueryDocSnap> _matchingDocs() {
    final prefix = '$path/';
    return [
      for (final e in db.store.entries)
        if (e.key.startsWith(prefix) && !e.key.substring(prefix.length).contains('/'))
          InMemoryMediaQueryDocSnap(e.key.substring(prefix.length), e.value),
    ];
  }

  Comparable<Object>? _toComparable(Object? v) =>
      v is Timestamp ? v.toDate() : (v is Comparable<Object> ? v : null);

  int _compareDocs(InMemoryMediaQueryDocSnap a, InMemoryMediaQueryDocSnap b) {
    final av = _toComparable(a.data()[orderByField]);
    final bv = _toComparable(b.data()[orderByField]);
    if (av == null && bv == null) return a.id.compareTo(b.id);
    if (av == null) return -1;
    if (bv == null) return 1;
    return av.compareTo(bv);
  }

  List<InMemoryMediaQueryDocSnap> _sortAndSlice(List<InMemoryMediaQueryDocSnap> docs) {
    if (orderByField != null) {
      docs.sort((a, b) => descending ? -_compareDocs(a, b) : _compareDocs(a, b));
    }
    var sliced = docs;
    if (startAfterId != null) {
      final idx = sliced.indexWhere((d) => d.id == startAfterId);
      sliced = idx < 0 ? const [] : sliced.sublist(idx + 1);
    }
    if (limitCount != null && sliced.length > limitCount!) {
      sliced = sliced.sublist(0, limitCount!);
    }
    return sliced;
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.collectionGetCount++;
    db.scannedCollections.add(path);
    if (db.deniedCollections.contains(path)) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    }
    return InMemoryMediaQuerySnap(_sortAndSlice(_matchingDocs()));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class InMemoryMediaColRef extends InMemoryMediaQuery implements CollectionReference<Map<String, dynamic>> {
  InMemoryMediaColRef(super.db, super.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docId]) {
    final id = docId ?? 'auto-${++db.seq}';
    return InMemoryMediaDocRef(db, '$path/$id');
  }
}

class InMemoryMediaTx implements Transaction {
  final InMemoryMediaFirestore db;
  InMemoryMediaTx(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> documentReference) async {
    db.txGetCount++;
    final path = documentReference.path;
    final id = path.split('/').last;
    return InMemoryMediaDocSnap(id, db.store[path]) as DocumentSnapshot<T>;
  }

  @override
  Transaction update(DocumentReference<Object?> documentReference, Map<Object, Object?> data) {
    final cur = Map<String, dynamic>.from(db.store[documentReference.path] ?? const {});
    for (final e in data.entries) {
      cur['${e.key}'] = e.value;
    }
    db.store[documentReference.path] = cur;
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    db.store.remove(documentReference.path);
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class InMemoryMediaFirestore implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store = {};
  int seq = 0;
  int collectionGetCount = 0;
  int transactionCount = 0;
  int txGetCount = 0;
  final List<String> scannedCollections = [];
  final Set<String> deniedCollections = {};
  Future<void> Function()? onBeforeScanOrRelease;

  void resetCounts() {
    collectionGetCount = 0;
    transactionCount = 0;
    txGetCount = 0;
    scannedCollections.clear();
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => InMemoryMediaDocRef(this, path);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => InMemoryMediaColRef(this, path);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    transactionCount++;
    await onBeforeScanOrRelease?.call();
    return transactionHandler(InMemoryMediaTx(this));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
