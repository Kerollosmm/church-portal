import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:church_portal/data/image_processing.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

/// A real 1×1 PNG so Image.memory can decode it in widget tests.
final _tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

// ignore: subtype_of_sealed_class
class _InMemoryMediaQueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  _InMemoryMediaQueryDocSnap(this.id, this._data);
  @override
  bool get exists => true;
  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _InMemoryMediaQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  _InMemoryMediaQuerySnap(this.docs);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _InMemoryMediaDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  _InMemoryMediaDocSnap(this.id, this._data);
  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _InMemoryMediaDocRef implements DocumentReference<Map<String, dynamic>> {
  final _InMemoryMediaFirestore db;
  @override
  final String path;
  @override
  String get id => path.split('/').last;
  _InMemoryMediaDocRef(this.db, this.path);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      _InMemoryMediaDocSnap(id, db.store[path]);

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
class _InMemoryMediaQuery implements Query<Map<String, dynamic>> {
  final _InMemoryMediaFirestore db;
  final String path;
  final String? orderByField;
  final bool descending;
  final int? limitCount;
  final String? startAfterId;

  _InMemoryMediaQuery(
    this.db,
    this.path, {
    this.orderByField,
    this.descending = false,
    this.limitCount,
    this.startAfterId,
  });

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) => _InMemoryMediaQuery(
        db,
        path,
        orderByField: field.toString(),
        descending: descending,
        limitCount: limitCount,
        startAfterId: startAfterId,
      );

  @override
  Query<Map<String, dynamic>> limit(int limit) => _InMemoryMediaQuery(
        db,
        path,
        orderByField: orderByField,
        descending: descending,
        limitCount: limit,
        startAfterId: startAfterId,
      );

  @override
  Query<Map<String, dynamic>> startAfterDocument(DocumentSnapshot<Object?> documentSnapshot) => _InMemoryMediaQuery(
        db,
        path,
        orderByField: orderByField,
        descending: descending,
        limitCount: limitCount,
        startAfterId: documentSnapshot.id,
      );

  List<_InMemoryMediaQueryDocSnap> _matchingDocs() {
    final prefix = '$path/';
    return [
      for (final e in db.store.entries)
        if (e.key.startsWith(prefix) && !e.key.substring(prefix.length).contains('/'))
          _InMemoryMediaQueryDocSnap(e.key.substring(prefix.length), e.value),
    ];
  }

  List<_InMemoryMediaQueryDocSnap> _sortAndSlice(List<_InMemoryMediaQueryDocSnap> docs) {
    if (orderByField != null) {
      Comparable<Object>? toComparable(Object? v) =>
          v is Timestamp ? v.toDate() : (v is Comparable<Object> ? v : null);
      docs.sort((a, b) {
        final av = toComparable(a.data()[orderByField]);
        final bv = toComparable(b.data()[orderByField]);
        final int cmp;
        if (av == null && bv == null) {
          cmp = a.id.compareTo(b.id);
        } else if (av == null) {
          cmp = -1;
        } else if (bv == null) {
          cmp = 1;
        } else {
          cmp = av.compareTo(bv);
        }
        return descending ? -cmp : cmp;
      });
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
    return _InMemoryMediaQuerySnap(_sortAndSlice(_matchingDocs()));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _InMemoryMediaColRef extends _InMemoryMediaQuery implements CollectionReference<Map<String, dynamic>> {
  _InMemoryMediaColRef(super.db, super.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docId]) {
    final id = docId ?? 'auto-${++db.seq}';
    return _InMemoryMediaDocRef(db, '$path/$id');
  }
}

class _InMemoryMediaTx implements Transaction {
  final _InMemoryMediaFirestore db;
  _InMemoryMediaTx(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> documentReference) async {
    db.txGetCount++;
    final path = documentReference.path;
    final id = path.split('/').last;
    return _InMemoryMediaDocSnap(id, db.store[path]) as DocumentSnapshot<T>;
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

class _InMemoryMediaFirestore implements FirebaseFirestore {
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
  DocumentReference<Map<String, dynamic>> doc(String path) => _InMemoryMediaDocRef(this, path);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _InMemoryMediaColRef(this, path);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    transactionCount++;
    await onBeforeScanOrRelease?.call();
    return transactionHandler(_InMemoryMediaTx(this));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMedia implements MediaRepository {
  final Map<String, Uint8List> docs = {};
  final Map<String, List<String>> refs = {};
  final List<String> deleted = [];
  final List<({String mediaId, String docPath})> addedRefs = [];
  final List<({String mediaId, String docPath})> releasedRefs = [];
  int loads = 0;
  int _next = 0;

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async {
    loads++;
    return docs[mediaId];
  }

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    final id = 'm${_next++}';
    docs[id] = img.bytes;
    refs[id] = [if (initialRef != null && initialRef.isNotEmpty) initialRef];
    return MediaImage(source: MediaSource.inline, mediaId: id, alt: alt, w: img.w, h: img.h);
  }

  @override
  Future<void> delete(String mediaId) async {
    if (refs[mediaId]?.isNotEmpty == true) {
      throw MediaReferencedException(mediaId);
    }
    deleted.add(mediaId);
    docs.remove(mediaId);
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
    addedRefs.add((mediaId: mediaId, docPath: docPath));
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
    releasedRefs.add((mediaId: mediaId, docPath: docPath));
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
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async {
    final ids = docs.keys.toList();
    final startIdx = startAfterId == null ? 0 : (ids.indexOf(startAfterId) + 1);
    final slice = startIdx >= ids.length ? const <String>[] : ids.skip(startIdx).take(limit).toList();
    final hasMore = startIdx + slice.length < ids.length;
    return (
      items: [
        for (final id in slice)
          MediaListItem(
            id: id,
            w: 800,
            h: 600,
            bytes: docs[id]!.length,
            createdAt: DateTime.utc(2026, 11, 1),
            refs: refs[id],
            previewBytes: decodePreviews ? docs[id] : null,
          ),
      ],
      nextCursor: hasMore && slice.isNotEmpty ? slice.last : null,
      hasMore: hasMore,
    );
  }
}

// ignore: subtype_of_sealed_class
class _FakeMediaSnap implements DocumentSnapshot<Map<String, dynamic>> {
  final Map<String, dynamic>? _data;
  _FakeMediaSnap(this._data);
  @override
  Map<String, dynamic>? data() => _data;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeMediaDocRef implements DocumentReference<Map<String, dynamic>> {
  final List<Source?> calls;
  final Map<String, dynamic>? Function(GetOptions?) onGet;
  _FakeMediaDocRef(this.calls, this.onGet);
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    calls.add(options?.source);
    return _FakeMediaSnap(onGet(options));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirestoreMediaDb implements FirebaseFirestore {
  final List<Source?> calls;
  final Map<String, dynamic>? Function(GetOptions?) onGet;
  _FakeFirestoreMediaDb({required this.calls, required this.onGet});
  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeMediaDocRef(calls, onGet);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Fake decoded image whose encoded size depends on edge and quality.
class _FakeDecoded implements DecodedImage {
  final int Function(int edge, double q) sizeFor;
  final calls = <String>[];
  _FakeDecoded(this.sizeFor);
  @override
  int get width => 4000;
  @override
  int get height => 3000;
  @override
  Future<EncodedImage> encode(int maxEdge, double quality) async {
    calls.add('$maxEdge@$quality');
    final t = fitWithin(width, height, maxEdge);
    return EncodedImage(Uint8List(sizeFor(maxEdge, quality)), 'image/jpeg', t.w, t.h);
  }

  @override
  void close() {}
}

Widget _app(Widget child, {List overrides = const [], FeatureSettings features = FeatureSettings.defaults}) =>
    ProviderScope(
      overrides: [
        featuresProvider.overrideWithValue(features),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: child),
      ),
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('MediaImage parsing', () {
    test('absent, malformed or unusable maps are "no image"', () {
      expect(MediaImage.fromMap(null), isNull);
      expect(MediaImage.fromMap('https://x.org/a.jpg'), isNull);
      expect(MediaImage.fromMap({'source': 'ftp', 'url': 'https://x.org/a.jpg'}), isNull);
      expect(MediaImage.fromMap({'source': 'url', 'url': 'http://x.org/a.jpg'}), isNull); // https only
      expect(MediaImage.fromMap({'source': 'inline'}), isNull); // needs a media id
      expect(MediaImage.fromMap({'source': 'inline', 'mediaId': 'a/b'}), isNull);
      expect(MediaImage.fromMap({'source': 'storage', 'mediaId': 'x.jpg'}), isNull); // storage renders from url
    });

    test('url and inline images round-trip', () {
      final u = MediaImage.fromMap({'source': 'url', 'url': 'https://x.org/a.jpg', 'alt': 'Fr. Bemwa', 'w': 800})!;
      expect(u.isRemote, isTrue);
      expect(u.ownedMediaId, isNull);
      expect(u.alt, 'Fr. Bemwa');
      expect(MediaImage.fromMap(u.toMap()), u);
      final i = MediaImage.fromMap({'source': 'inline', 'mediaId': 'Abc_12-x', 'w': 800, 'h': 600.0})!;
      expect(i.isRemote, isFalse);
      expect(i.ownedMediaId, 'Abc_12-x');
      expect(i.h, 600);
      expect(i.aspectRatio, closeTo(800 / 600, 1e-9));
      expect(i.toMap(), {'source': 'inline', 'mediaId': 'Abc_12-x', 'w': 800, 'h': 600});
    });

    test('content models read the optional image (absent = null)', () {
      final img = {'source': 'inline', 'mediaId': 'm1'};
      expect(Priest.fromMap('p', {'name': 'أبونا'}).image, isNull);
      expect(Priest.fromMap('p', {'name': 'أبونا', 'image': img}).image?.mediaId, 'm1');
      expect(Saint.fromMap('s', {'nameAr': 'x', 'image': img}).image, isNotNull);
      expect(Milestone.fromMap('m', {'titleAr': 'x', 'image': img}).image, isNotNull);
      expect(Activity.fromMap('a', {'titleAr': 'x', 'image': img}).image, isNotNull);
      expect(Alert.fromMap('a', {'titleAr': 'x', 'image': img}).image, isNotNull);
      expect(Season.fromMap('s', {'key': 'pascha', 'image': img}).image, isNotNull);
      expect(Activity.fromMap('a', {'titleAr': 'x', 'image': 'broken'}).image, isNull);
    });

    test('priests fall back to a legacy https photoUrl', () {
      expect(Priest.fromMap('p', {'name': 'x', 'photoUrl': ''}).displayImage, isNull);
      expect(Priest.fromMap('p', {'name': 'x', 'photoUrl': 'http://x.org/a.jpg'}).displayImage, isNull);
      expect(Priest.fromMap('p', {'name': 'x', 'photoUrl': 'https://x.org/a.jpg'}).displayImage?.url,
          'https://x.org/a.jpg');
      final both = Priest.fromMap('p', {
        'name': 'x',
        'photoUrl': 'https://x.org/old.jpg',
        'image': {'source': 'inline', 'mediaId': 'm9'}
      });
      expect(both.displayImage?.mediaId, 'm9');
    });

    test('every seeded document has no image', () {
      final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
      expect([...seed.priests.map((p) => p.displayImage), ...seed.saints.map((s) => s.image)], everyElement(isNull));
    });
  });

  group('validators', () {
    test('image URLs: https with a host, no spaces, ≤ 500 chars', () {
      expect(isValidImageUrl('https://example.org/a.jpg'), isTrue);
      expect(isValidImageUrl('https://cdn.example.org/p/a.webp?w=800#x'), isTrue);
      expect(isValidImageUrl('http://example.org/a.jpg'), isFalse);
      expect(isValidImageUrl('https://localhost/a.jpg'), isFalse);
      expect(isValidImageUrl('https://example.org/a b.jpg'), isFalse);
      expect(isValidImageUrl('javascript:alert(1)'), isFalse);
      expect(isValidImageUrl('/images/a.jpg'), isFalse);
      expect(isValidImageUrl('https://example.org/${'a' * 500}'), isFalse);
    });

    test('compressed size limits fit the rules cap', () {
      expect(validateMediaBytes(0), 'imageEmpty');
      expect(validateMediaBytes(MediaLimits.targetBytes), isNull);
      expect(validateMediaBytes(MediaLimits.maxBytes), isNull);
      expect(validateMediaBytes(MediaLimits.maxBytes + 1), 'imageTooLarge');
      expect(base64Length(MediaLimits.maxBytes), lessThanOrEqualTo(MediaLimits.maxBase64Chars));
      expect(base64Length(3), 4);
    });

    test('resize keeps the aspect ratio and never upscales', () {
      expect(fitWithin(4000, 3000), (w: 800, h: 600));
      expect(fitWithin(1000, 4000), (w: 200, h: 800));
      expect(fitWithin(640, 480), (w: 640, h: 480));
      expect(fitWithin(4000, 3000, 640), (w: 640, h: 480));
    });

    test('orphaned media ids after an edit or delete', () {
      final a = {'source': 'inline', 'mediaId': 'a'};
      final b = {'source': 'inline', 'mediaId': 'b'};
      final u = {'source': 'url', 'url': 'https://x.org/a.jpg'};
      expect(orphanedMediaIds(a, b), ['a']);
      expect(orphanedMediaIds(a, null), ['a']);
      expect(orphanedMediaIds(a, u), ['a']);
      expect(orphanedMediaIds(a, {...a, 'alt': 'new alt'}), isEmpty);
      expect(orphanedMediaIds(u, null), isEmpty);
      expect(orphanedMediaIds(null, b), isEmpty);
    });

    test('gallery limits are exposed for the client and the rules', () {
      expect(MediaLimits.maxGalleryItems, 8);
      expect(MediaLimits.maxExtraFields, 15);
    });

    test('orphanedMediaIds also accepts a gallery list on either side', () {
      final a = {'source': 'inline', 'mediaId': 'a'};
      final b = {'source': 'inline', 'mediaId': 'b'};
      final c = {'source': 'inline', 'mediaId': 'c'};
      final u = {'source': 'url', 'url': 'https://x.org/a.jpg'};
      expect(orphanedMediaIds([a, b, u], [b]), ['a']);
      expect(orphanedMediaIds([a, b], [b, a]), isEmpty); // reorder only
      expect(orphanedMediaIds([a, b], null)..sort(), ['a', 'b']);
      expect(orphanedMediaIds([a, 'junk', 3], const []), ['a']);
      expect(orphanedMediaIds(a, [a, c]), isEmpty); // single map vs list
      expect(orphanedMediaIds([a, c], a), ['c']);
      expect(orphanedMediaIds(null, [a]), isEmpty);
    });

    test('document-level media ids cover the cover image and the gallery', () {
      final a = {'source': 'inline', 'mediaId': 'a'};
      final b = {'source': 'inline', 'mediaId': 'b'};
      final c = {'source': 'inline', 'mediaId': 'c'};
      final u = {'source': 'url', 'url': 'https://x.org/a.jpg'};
      expect(extractDocMediaIds(null), isEmpty);
      expect(extractDocMediaIds({'titleAr': 'x'}), isEmpty);
      expect(extractDocMediaIds({'image': a, 'gallery': [b, u, c, 'junk']}), {'a', 'b', 'c'});
      // Moving an inline image from the cover into the gallery keeps it.
      expect(orphanedDocMediaIds({'image': a, 'gallery': [b]}, {'image': null, 'gallery': [a, b]}), isEmpty);
      // ...and from the gallery to the cover.
      expect(orphanedDocMediaIds({'image': u, 'gallery': [a, b]}, {'image': a, 'gallery': [b]}), isEmpty);
      // Replaced / removed ones are orphaned.
      expect(orphanedDocMediaIds({'image': a, 'gallery': [b, c]}, {'image': u, 'gallery': [c]})..sort(), ['a', 'b']);
      // Deleting the document cleans up both.
      expect(orphanedDocMediaIds({'image': a, 'gallery': [b]}, null)..sort(), ['a', 'b']);
    });
  });

  group('compression', () {
    test('stops at the first quality under the target', () async {
      final d = _FakeDecoded((edge, q) => q >= 0.7 ? 400000 : 200000);
      final out = await compressDecoded(d);
      expect(out.length, 200000);
      expect(d.calls, ['800@0.8', '800@0.7', '800@0.6']);
      expect([out.w, out.h], [800, 600]);
    });

    test('falls back to a smaller edge, then keeps the smallest result under 700 KB', () async {
      final d = _FakeDecoded((edge, q) => edge == 800 ? 600000 : 300000);
      final out = await compressDecoded(d);
      expect(out.length, 300000);
      expect([out.w, out.h], [640, 480]);
    });

    test('rejects when nothing fits 700 KB', () async {
      final d = _FakeDecoded((edge, q) => 800000);
      expect(() => compressDecoded(d), throwsA(isA<ImageTooLargeException>()));
    });

    test('real pipeline: a large PNG becomes a ≤ 800 px JPEG under the target', () async {
      final src = img.Image(width: 1600, height: 1200, numChannels: 4);
      for (final p in src) {
        p
          ..r = (p.x * 7) % 256
          ..g = (p.y * 3) % 256
          ..b = (p.x + p.y) % 256
          ..a = p.x < 50 ? 0 : 255;
      }
      final out = await prepareUpload(img.encodePng(src));
      expect(out.contentType, 'image/jpeg');
      expect([out.w, out.h], [800, 600]);
      expect(out.length, lessThanOrEqualTo(MediaLimits.targetBytes));
      expect(img.decodeJpg(out.bytes), isNotNull);
    });

    test('garbage bytes are refused', () async {
      expect(() => prepareUpload(Uint8List.fromList([1, 2, 3, 4])), throwsA(isA<ImageDecodeException>()));
      expect(() => prepareUpload(Uint8List(0)), throwsA(isA<ImageDecodeException>()));
    });

    test('oversized raw input is refused before decoding', () async {
      expect(() => prepareUpload(Uint8List(maxInputBytes + 1)), throwsA(isA<ImageTooLargeException>()));
    });

    test('prepareUpload runs off the main isolate so timers keep firing', () async {
      final src = img.Image(width: 2000, height: 1500);
      for (final p in src) {
        p
          ..r = (p.x * 13 + p.y * 5) % 256
          ..g = (p.y * 11 + p.x * 3) % 256
          ..b = (p.x * 7 + p.y * 17) % 256;
      }
      final input = Uint8List.fromList(img.encodeJpg(src, quality: 92));

      var ticks = 0;
      final timer = Timer.periodic(const Duration(milliseconds: 5), (_) => ticks++);
      try {
        final out = await prepareUpload(input);
        expect(ticks, greaterThan(0), reason: 'Main isolate event loop should stay responsive during prepareUpload');
        expect(out.contentType, 'image/jpeg');
        expect([out.w, out.h], anyOf(equals([800, 600]), equals([640, 480])));
        expect(out.length, lessThanOrEqualTo(MediaLimits.maxBytes));
        expect(img.decodeJpg(out.bytes), isNotNull);
      } finally {
        timer.cancel();
      }
    });
  });

  group('media cache', () {
    test('loads each id once, evicts least recently used, retries failures', () async {
      final cache = MediaCache(capacity: 2);
      var calls = 0;
      Future<Uint8List?> loader(String id) async {
        calls++;
        if (id == 'bad') throw StateError('offline');
        return Uint8List.fromList([1]);
      }

      await cache.get('a', loader);
      await cache.get('a', loader);
      expect(calls, 1);
      await cache.get('b', loader);
      await cache.get('a', loader); // a is now most recent
      await cache.get('c', loader); // evicts b
      expect(cache.contains('b'), isFalse);
      expect(cache.contains('a'), isTrue);
      expect(await cache.get('bad', loader), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(cache.contains('bad'), isFalse); // next request retries
    });

    test('decodes media documents defensively', () {
      expect(decodeMediaDoc(null), isNull);
      expect(decodeMediaDoc({'dataBase64': 'AQID', 'contentType': 'image/gif'}), isNull);
      expect(decodeMediaDoc({'dataBase64': '!!', 'contentType': 'image/jpeg'}), isNull);
      expect(decodeMediaDoc({'dataBase64': 'AQID', 'contentType': 'image/jpeg'}), [1, 2, 3]);
    });

    test('ReadOnlyMediaRepository & FirestoreMediaRepository try Source.cache before default source', () async {
      final calls = <Source?>[];
      final hitDb = _FakeFirestoreMediaDb(
        calls: calls,
        onGet: (opts) => opts?.source == Source.cache
            ? {'dataBase64': base64Encode([1, 2, 3]), 'contentType': 'image/jpeg'}
            : throw StateError('should not query server on cache hit'),
      );

      final ro = ReadOnlyMediaRepository(hitDb);
      expect(await ro.load('m1'), [1, 2, 3]);
      expect(calls, [Source.cache]);

      calls.clear();
      final missDb = _FakeFirestoreMediaDb(
        calls: calls,
        onGet: (opts) {
          if (opts?.source == Source.cache) return null;
          return {'dataBase64': base64Encode([4, 5]), 'contentType': 'image/jpeg'};
        },
      );
      final rw = FirestoreMediaRepository(missDb, () => 'admin@test');
      expect(await rw.load('m2'), [4, 5]);
      expect(calls, [Source.cache, null]);
    });
  });

  group('feature toggle', () {
    test('images are on by default and can be switched off', () {
      expect(FeatureSettings.defaults.showImages, isTrue);
      expect(Sections.all, contains(Sections.media));
      expect(FeatureSettings.fromMap({'sections': {'media': false}}).showImages, isFalse);
      expect(FeatureSettings.fromMap({'sections': {'media': false}}).toMap()['sections']['media'], isFalse);
    });

    test('the assistant prompt never carries image data', () {
      final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
      final act = Activity.fromMap('x', {
        'titleAr': 'كورال',
        'titleEn': 'Choir',
        'image': {'source': 'url', 'url': 'https://img.example.org/secret-photo.jpg', 'alt': 'ALT-TEXT-123'},
      });
      final text = buildAssistantInstruction(AssistantPromptData(
        settings: seed.settings,
        liturgies: const [],
        seasons: [
          Season.fromMap('s', {
            'key': 'pascha',
            'nameAr': 'القيامة',
            'image': {'source': 'inline', 'mediaId': 'MEDIA-ID-777'}
          })
        ],
        meetings: const [],
        activities: [act],
        facilities: const [],
        now: CairoTime.at(2026, 11, 1, 600),
      ));
      expect(text, contains('Choir'));
      expect(text, isNot(contains('secret-photo')));
      expect(text, isNot(contains('ALT-TEXT-123')));
      expect(text, isNot(contains('MEDIA-ID-777')));
    });

    test('gallery URLs, media ids and alt text never reach the assistant prompt', () {
      final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
      const gallery = [
        {'source': 'url', 'url': 'https://img.example.org/gallery-secret.jpg', 'alt': 'GALLERY-ALT-1'},
        {'source': 'inline', 'mediaId': 'GALLERY-MEDIA-2', 'alt': 'GALLERY-ALT-2'},
      ];
      const page = {'detailsEnabled': true, 'detailsEn': 'Visible details', 'gallery': gallery};
      final text = buildAssistantInstruction(AssistantPromptData(
        settings: seed.settings,
        liturgies: const [],
        seasons: const [],
        meetings: [Meeting.fromMap('m', {'stage': 's', 'nameAr': 'اجتماع', ...page})],
        activities: [Activity.fromMap('a', {'titleAr': 'كورال', ...page})],
        facilities: [Facility.fromMap('f', {'nameAr': 'حضانة', ...page})],
        priests: [Priest.fromMap('p', {'name': 'أبونا', ...page})],
        saints: [Saint.fromMap('s', {'nameAr': 'قديس', ...page})],
        milestones: [Milestone.fromMap('ms', {'titleAr': 'محطة', ...page})],
        now: CairoTime.at(2026, 11, 1, 600),
      ));
      expect(text, contains('Visible details'));
      for (final s in ['gallery-secret', 'img.example.org', 'GALLERY-MEDIA-2', 'GALLERY-ALT-1', 'GALLERY-ALT-2']) {
        expect(text, isNot(contains(s)), reason: s);
      }
    });
  });

  group('public cards', () {
    const placeholderKey = Key('ph');
    const inline = MediaImage(source: MediaSource.inline, mediaId: 'm1', alt: 'Photo of the choir');

    testWidgets('no image: exactly the placeholder', (tester) async {
      await tester.pumpWidget(_app(const ItemImage(image: null, size: 48, placeholder: SizedBox(key: placeholderKey))));
      expect(find.byKey(placeholderKey), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.byKey(const Key('itemImageTap')), findsNothing);
    });

    testWidgets('inline image is loaded lazily, cached, shown and enlargeable', (tester) async {
      final sem = tester.ensureSemantics();
      try {
        final media = _FakeMedia()..docs['m1'] = _tinyPng;
        MediaCache.instance.clear();
        await tester.pumpWidget(_app(
          const ItemImage(image: inline, size: 48, placeholder: SizedBox(key: placeholderKey)),
          overrides: [mediaRepositoryProvider.overrideWithValue(media)],
        ));
        await tester.pump();
        await tester.pump();
        final imgSemFinder = find.descendant(
          of: find.byKey(const Key('itemImage')),
          matching: find.byType(Semantics),
        );
        for (var i = 0; i < 40 && imgSemFinder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('itemImage')), findsOneWidget);
        final semNode = tester.getSemantics(imgSemFinder);
        expect(semNode.flagsCollection.isImage, isTrue);
        expect(semNode.label, 'Photo of the choir');
        await tester.tap(find.byKey(const Key('itemImageTap')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('itemImage')), findsNWidgets(2)); // card + viewer
        expect(media.loads, 1); // cached
      } finally {
        sem.dispose();
      }
    });

    testWidgets('missing media doc falls back to the placeholder', (tester) async {
      MediaCache.instance.clear();
      await tester.pumpWidget(_app(
        const ItemImage(image: inline, size: 48, placeholder: SizedBox(key: placeholderKey)),
        overrides: [mediaRepositoryProvider.overrideWithValue(_FakeMedia())],
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(placeholderKey), findsOneWidget);
      expect(find.byKey(const Key('itemImage')), findsNothing);
    });

    testWidgets('images switched off in settings/features: placeholder only', (tester) async {
      final media = _FakeMedia()..docs['m1'] = _tinyPng;
      MediaCache.instance.clear();
      await tester.pumpWidget(_app(
        const ItemImage(image: inline, size: 48, placeholder: SizedBox(key: placeholderKey)),
        overrides: [mediaRepositoryProvider.overrideWithValue(media)],
        features: const FeatureSettings(sections: {'media': false}),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(placeholderKey), findsOneWidget);
      expect(find.byKey(const Key('itemImage')), findsNothing);
      expect(media.loads, 0);
    });

    testWidgets('priest card: person icon without a photo, the photo with one', (tester) async {
      final sem = tester.ensureSemantics();
      try {
        final media = _FakeMedia()..docs['m1'] = _tinyPng;
        MediaCache.instance.clear();
        await tester.pumpWidget(_app(
          Column(children: [
            PriestCard(Priest.fromMap('a', {'name': 'القمص بموا'})),
            PriestCard(Priest.fromMap('b', {
              'name': 'القس بيجول',
              'image': {'source': 'inline', 'mediaId': 'm1'}
            })),
          ]),
          overrides: [mediaRepositoryProvider.overrideWithValue(media)],
        ));
        await tester.pump();
        await tester.pump();
        final imgSemFinder = find.descendant(
          of: find.byKey(const Key('itemImage')),
          matching: find.byType(Semantics),
        );
        for (var i = 0; i < 40 && imgSemFinder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.person), findsOneWidget);
        expect(find.byKey(const Key('itemImage')), findsOneWidget);
        // alt falls back to the name
        final semNode = tester.getSemantics(imgSemFinder);
        expect(semNode.flagsCollection.isImage, isTrue);
        expect(semNode.label, 'القس بيجول');
      } finally {
        sem.dispose();
      }
    });
  });

  group('admin image field', () {
    final def = collectionById('saints')!;
    final enc = EncodedImage(_tinyPng, 'image/webp', 800, 600);

    Widget editor({required _FakeMedia media, Map<String, dynamic>? data, required void Function(Map<String, dynamic>) onSaved}) =>
        _app(DocEditor(
          title: 'Saint',
          fields: def.fields,
          def: def,
          data: data,
          docId: data == null ? null : 's1',
          popOnSave: false,
          media: media,
          pickImage: () async => _tinyPng,
          prepareImage: (_) async => enc,
          onSave: (d) async => onSaved(d),
        ));

    testWidgets('is optional, uploads a picked image on save', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      expect(def.fields.any((f) => f.type == FieldType.image), isTrue);
      final media = _FakeMedia();
      Map<String, dynamic>? saved;
      await tester.pumpWidget(editor(media: media, onSaved: (d) => saved = d));
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(saved!['image'], isNull); // no image is fine
      expect(media.docs, isEmpty);

      saved = null;
      await tester.pumpWidget(editor(media: media, onSaved: (d) => saved = d));
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس');
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget);
      expect(media.docs, isEmpty); // nothing stored before save
      await tester.enterText(find.byKey(const Key('imageAltInput')), 'Icon of the saint');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(saved!['image'], {'source': 'inline', 'mediaId': 'm0', 'alt': 'Icon of the saint', 'w': 800, 'h': 600});
      expect(media.docs.keys, ['m0']);
    });

    testWidgets('replacing an inline image with a URL deletes the old media doc', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final media = _FakeMedia()
        ..docs['old'] = _tinyPng
        ..refs['old'] = ['saints/s1'];
      Map<String, dynamic>? saved;
      await tester.pumpWidget(editor(
        media: media,
        data: {
          'nameAr': 'القديس',
          'image': {'source': 'inline', 'mediaId': 'old'}
        },
        onSaved: (d) => saved = d,
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('imageUrlBtn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('imageUrlInput')), 'http://insecure.example.org/a.jpg');
      await tester.tap(find.byKey(const Key('imageUrlOk')));
      await tester.pumpAndSettle();
      expect(find.text('Invalid link (must start with https://)'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://img.example.org/a.jpg');
      await tester.tap(find.byKey(const Key('imageUrlOk')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(saved, {
        'image': {'source': 'url', 'url': 'https://img.example.org/a.jpg'}
      }); // only the changed field
      expect(media.deleted, ['old']);
    });

    testWidgets('remove image writes null; a failed save rolls the upload back', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final media = _FakeMedia()
        ..docs['old'] = _tinyPng
        ..refs['old'] = ['saints/s1'];
      Map<String, dynamic>? saved;
      await tester.pumpWidget(editor(
        media: media,
        data: {
          'nameAr': 'القديس',
          'image': {'source': 'inline', 'mediaId': 'old'}
        },
        onSaved: (d) => saved = d,
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('imageRemoveBtn')));
      await tester.pumpAndSettle();
      expect(find.text('No image (optional)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(saved, {'image': null});
      expect(media.deleted, ['old']);

      // Failing save: the uploaded media doc is removed again.
      final media2 = _FakeMedia();
      await tester.pumpWidget(_app(DocEditor(
        key: const Key('failing'),
        title: 'Saint',
        fields: def.fields,
        def: def,
        popOnSave: false,
        media: media2,
        pickImage: () async => _tinyPng,
        prepareImage: (_) async => enc,
        onSave: (d) async => throw StateError('permission-denied'),
      )));
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس');
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(media2.deleted, ['m0']);
      expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget); // can retry
    });

    testWidgets('too-large images are refused with a message', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(DocEditor(
        title: 'Saint',
        fields: def.fields,
        def: def,
        popOnSave: false,
        media: _FakeMedia(),
        pickImage: () async => _tinyPng,
        prepareImage: (_) async => throw const ImageTooLargeException(),
        onSave: (d) async {},
      )));
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Image too large'), findsOneWidget);
      expect(find.byKey(const Key('imagePreviewPending')), findsNothing);
    });

    testWidgets('replacing a legacy ref-less image preserves the media doc and seeds initialRef on new upload',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Legacy 'legacy-1' intentionally has NO entry in media.refs.
      final media = _FakeMedia()..docs['legacy-1'] = _tinyPng;
      await tester.pumpWidget(editor(
        media: media,
        data: {
          'nameAr': 'القديس',
          'image': {'source': 'inline', 'mediaId': 'legacy-1'},
        },
        onSaved: (_) {},
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(media.deleted, isEmpty);
      expect(media.docs.containsKey('legacy-1'), isTrue);
      expect(media.refs['m0'], ['saints/s1']);
    });
  });

  group('PR #12: admin customization studio (DocEditor)', () {
    final saints = collectionById('saints')!;
    final enc = EncodedImage(_tinyPng, 'image/webp', 800, 600);

    Future<void> big(WidgetTester tester, {Size size = const Size(1200, 6000)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Widget editor({
      required _FakeMedia media,
      CollectionDef? def,
      Map<String, dynamic>? data,
      Future<void> Function(Map<String, dynamic>)? onSave,
      List<Map<String, dynamic>>? calls,
    }) =>
        _app(DocEditor(
          key: UniqueKey(), // every pump is a fresh editor
          title: 'Edit',
          fields: (def ?? saints).fields,
          def: def ?? saints,
          data: data,
          docId: data == null ? null : 'd1',
          popOnSave: false,
          media: media,
          pickImage: () async => _tinyPng,
          prepareImage: (_) async => enc,
          onSave: onSave ?? (d) async => calls?.add(d),
        ));

    Future<void> expand(WidgetTester tester, String group) async {
      await tester.tap(find.byKey(ValueKey('group-$group')));
      await tester.pumpAndSettle();
    }

    testWidgets('basic fields open; details, media and contacts are collapsible cards with live pills', (tester) async {
      await big(tester);
      await tester.pumpWidget(editor(media: _FakeMedia(), data: {
        'nameAr': 'القديس',
        'detailsEnabled': true,
        'extraFields': [
          for (var i = 0; i < 3; i++) {'titleAr': 'عنوان $i', 'titleEn': '', 'valueAr': 'قيمة', 'valueEn': ''},
        ],
        'gallery': [
          for (var i = 0; i < 4; i++) {'source': 'url', 'url': 'https://img.example.org/$i.jpg'},
        ],
        'whatsapp': '01012345678',
      }));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-nameAr')), findsOneWidget);
      for (final g in ['details', 'media', 'contacts']) {
        expect(find.byKey(ValueKey('group-$g')), findsOneWidget, reason: g);
      }
      // Collapsed groups keep their fields mounted (maintainState) but hidden.
      expect(find.byKey(const ValueKey('field-detailsAr')), findsNothing);
      expect(find.byKey(const ValueKey('field-detailsAr'), skipOffstage: false), findsOneWidget);
      expect(find.text('Enabled'), findsOneWidget);
      expect(find.text('3 fields'), findsOneWidget);
      expect(find.text('4 photos'), findsOneWidget);
      expect(find.text('1 filled'), findsOneWidget);
      await tester.pumpWidget(editor(media: _FakeMedia(), data: {
        'nameAr': 'القديس',
        'image': {'source': 'url', 'url': 'https://img.example.org/cover.jpg'},
      }));
      await tester.pumpAndSettle();
      expect(find.text('Cover image'), findsOneWidget);
      expect(find.text('No photos'), findsNothing);
      await tester.pumpWidget(editor(media: _FakeMedia(), data: {
        'nameAr': 'القديس',
        'detailsEnabled': true,
        'extraFields': [
          for (var i = 0; i < 3; i++) {'titleAr': 'عنوان $i', 'titleEn': '', 'valueAr': 'قيمة', 'valueEn': ''},
        ],
        'gallery': [
          for (var i = 0; i < 4; i++) {'source': 'url', 'url': 'https://img.example.org/$i.jpg'},
        ],
        'whatsapp': '01012345678',
      }));
      await tester.pumpAndSettle();
      await expand(tester, 'details');
      expect(find.byKey(const ValueKey('field-detailsAr')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('field-detailsEnabled')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('field-detailsEnabled')),
          matching: find.text('Off'),
        ),
        findsOneWidget,
      );
      expect(find.text('Off'), findsNWidgets(2));
      await expand(tester, 'contacts');
      await tester.enterText(find.byKey(const ValueKey('field-youtubeUrl')), 'https://youtube.com/@church');
      await tester.pumpAndSettle();
      expect(find.text('2 filled'), findsOneWidget);
      // Liturgies have no detail page: a flat form, as before.
      await tester.pumpWidget(editor(media: _FakeMedia(), def: collectionById('liturgies')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-details')), findsNothing);
    });

    testWidgets('an invalid field inside a collapsed group blocks save and opens that group', (tester) async {
      await big(tester);
      final calls = <Map<String, dynamic>>[];
      await tester.pumpWidget(editor(
        media: _FakeMedia(),
        data: {'nameAr': 'القديس', 'youtubeUrl': 'not a link'},
        calls: calls,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-youtubeUrl')), findsNothing);
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('error-summary-youtubeUrl')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-youtubeUrl')), findsOneWidget);
      expect(find.text('Invalid link (must start with https://)'), findsOneWidget);
      expect(find.byKey(const ValueKey('field-detailsAr')), findsNothing, reason: 'valid groups stay closed');
    });

    testWidgets('gallery: upload, link, alt text, reorder, remove, capped at 8', (tester) async {
      await big(tester);
      final media = _FakeMedia();
      final calls = <Map<String, dynamic>>[];
      await tester.pumpWidget(editor(media: media, data: {'nameAr': 'القديس'}, calls: calls));
      await tester.pumpAndSettle();
      await expand(tester, 'media');
      expect(find.text('No gallery photos (optional)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('galleryUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('galleryUrlBtn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://img.example.org/b.jpg');
      await tester.tap(find.byKey(const Key('imageUrlOk')));
      await tester.pumpAndSettle();
      expect(media.docs, isEmpty, reason: 'nothing stored before save');
      expect(find.text('2 of 8'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('galleryAlt-0')), 'The altar');
      await tester.tap(find.byKey(const ValueKey('galleryDown-0')));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('galleryUp-0'))).onPressed, isNull);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('galleryDown-1'))).onPressed, isNull);
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, [
        {
          'gallery': [
            {'source': 'url', 'url': 'https://img.example.org/b.jpg'},
            {'source': 'inline', 'mediaId': 'm0', 'alt': 'The altar', 'w': 800, 'h': 600},
          ],
        }
      ]);
      expect(media.docs.keys, ['m0']);

      // Remove the URL photo, then fill up to the cap.
      calls.clear();
      await tester.tap(find.byKey(const ValueKey('galleryRemove-0')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.byKey(const Key('galleryUploadBtn')));
        await tester.pumpAndSettle();
      }
      expect(find.text('8 of 8'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('galleryUploadBtn'))).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('galleryUrlBtn'))).onPressed, isNull);
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect((calls.single['gallery'] as List).length, 8);
      expect(media.deleted, isEmpty);
    });

    testWidgets('saves the gallery and the extra fields in separate writes, after the other fields', (tester) async {
      await big(tester);
      final media = _FakeMedia();
      final calls = <Map<String, dynamic>>[];
      // New document: the first write creates it, the lists follow.
      await tester.pumpWidget(editor(media: media, calls: calls));
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس');
      await expand(tester, 'details');
      await tester.tap(find.text('Add row'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'العيد');
      await tester.enterText(find.byKey(const ValueKey('field-valueAr')), '٢٦ بؤونة');
      await expand(tester, 'media');
      await tester.tap(find.byKey(const Key('galleryUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, hasLength(3));
      expect(calls[0]['nameAr'], 'القديس');
      expect(calls[0].keys, isNot(contains('gallery')));
      expect(calls[0].keys, isNot(contains('extraFields')));
      expect(calls[0].keys, containsAll(['detailsEnabled', 'showDetailImages', 'showContacts', 'showSocials']));
      expect(calls[0]['detailsEnabled'], isTrue); // new items get a detail page (PR #14)
      expect(calls[0]['showDetailImages'], isTrue);
      expect(calls[1], {
        'gallery': [
          {'source': 'inline', 'mediaId': 'm0', 'w': 800, 'h': 600}
        ]
      });
      expect(calls[2], {
        'extraFields': [
          {'titleAr': 'العيد', 'titleEn': '', 'valueAr': '٢٦ بؤونة', 'valueEn': ''}
        ]
      });

      // Existing document: only what changed, still one list per write.
      calls.clear();
      await tester.pumpWidget(editor(media: media, calls: calls, data: {
        'nameAr': 'القديس',
        'detailsAr': 'قديم',
        'gallery': [
          {'source': 'inline', 'mediaId': 'g1'}
        ],
        'extraFields': [
          {'titleAr': 'أ', 'titleEn': '', 'valueAr': '', 'valueEn': ''}
        ],
      }));
      await tester.pumpAndSettle();
      await expand(tester, 'advanced');
      await tester.enterText(find.byKey(const ValueKey('field-nameEn')), 'St Moses');
      await expand(tester, 'details');
      await tester.enterText(find.byKey(const ValueKey('field-detailsAr')), 'جديد');
      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'ب');
      await expand(tester, 'media');
      await tester.enterText(find.byKey(const ValueKey('galleryAlt-0')), 'Icon');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, [
        {'nameEn': 'St Moses', 'detailsAr': 'جديد'},
        {
          'gallery': [
            {'source': 'inline', 'mediaId': 'g1', 'alt': 'Icon'}
          ]
        },
        {
          'extraFields': [
            {'titleAr': 'ب', 'titleEn': '', 'valueAr': '', 'valueEn': ''}
          ]
        },
      ]);
    });

    testWidgets('removed or replaced gallery photos delete their media docs; a cover moved into the gallery is kept',
        (tester) async {
      await big(tester);
      final media = _FakeMedia()
        ..docs.addAll({'g1': _tinyPng, 'g2': _tinyPng, 'c1': _tinyPng})
        ..refs.addAll({
          'g1': ['saints/d1'],
          'g2': ['saints/d1'],
          'c1': ['saints/d1'],
        });
      final calls = <Map<String, dynamic>>[];
      await tester.pumpWidget(editor(media: media, calls: calls, data: {
        'nameAr': 'القديس',
        'image': {'source': 'inline', 'mediaId': 'c1'},
        'gallery': [
          {'source': 'inline', 'mediaId': 'g1'},
          {'source': 'inline', 'mediaId': 'g2'},
        ],
      }));
      await tester.pumpAndSettle();
      await expand(tester, 'media');
      await tester.tap(find.byKey(const ValueKey('galleryRemove-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls.single, {
        'gallery': [
          {'source': 'inline', 'mediaId': 'g2'}
        ]
      });
      expect(media.deleted, ['g1']);
    });

    testWidgets('a failed gallery write keeps the saved fields, rolls back its uploads and retries only the rest',
        (tester) async {
      await big(tester);
      final media = _FakeMedia();
      final calls = <Map<String, dynamic>>[];
      var failGallery = true;
      await tester.pumpWidget(editor(
        media: media,
        data: {'nameAr': 'القديس'},
        onSave: (d) async {
          if (d.containsKey('gallery') && failGallery) throw StateError('permission-denied');
          calls.add(d);
        },
      ));
      await tester.pumpAndSettle();
      await expand(tester, 'advanced');
      await tester.enterText(find.byKey(const ValueKey('field-nameEn')), 'St Moses');
      await expand(tester, 'media');
      await tester.tap(find.byKey(const Key('galleryUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, [
        {'nameEn': 'St Moses'}
      ]);
      expect(media.deleted, ['m0']);
      expect(find.byKey(const Key('galleryPreviewPending')), findsOneWidget, reason: 'can retry');
      failGallery = false;
      calls.clear();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, [
        {
          'gallery': [
            {'source': 'inline', 'mediaId': 'm1', 'w': 800, 'h': 600}
          ]
        }
      ]);
    });

    testWidgets('a cover replaced by a partly failed save is deleted once the retry completes', (tester) async {
      await big(tester);
      final media = _FakeMedia()
        ..docs['c1'] = _tinyPng
        ..refs['c1'] = ['saints/d1'];
      final calls = <Map<String, dynamic>>[];
      var failGallery = true;
      await tester.pumpWidget(editor(
        media: media,
        data: {
          'nameAr': 'القديس',
          'image': {'source': 'inline', 'mediaId': 'c1'},
        },
        onSave: (d) async {
          if (d.containsKey('gallery') && failGallery) throw StateError('permission-denied');
          calls.add(d);
        },
      ));
      await tester.pumpAndSettle();
      await expand(tester, 'media');
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('galleryUploadBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      // The new cover (m0) is stored by the first write; the gallery write failed.
      expect(calls.single['image'], containsPair('mediaId', 'm0'));
      expect(media.deleted, ['m1'], reason: 'only the unsaved gallery upload is rolled back');
      failGallery = false;
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls.last.keys, ['gallery']);
      expect(media.deleted, ['m1', 'c1'], reason: 'the replaced cover is cleaned up after the retry');
    });

    testWidgets('an extra-field row with only an English title saves; a row with no title is blocked', (tester) async {
      await big(tester);
      final calls = <Map<String, dynamic>>[];
      await tester.pumpWidget(editor(media: _FakeMedia(), calls: calls, data: {
        'nameAr': 'القديس',
        'extraFields': [
          {'titleAr': '', 'titleEn': 'Feast', 'valueAr': '', 'valueEn': 'June 26'}
        ],
      }));
      await tester.pumpAndSettle();
      await expand(tester, 'details');
      await tester.enterText(find.byKey(const ValueKey('field-valueEn')), 'July 3');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, [
        {
          'extraFields': [
            {'titleAr': '', 'titleEn': 'Feast', 'valueAr': '', 'valueEn': 'July 3'}
          ]
        }
      ]);
      expect(find.text('Enter a title in Arabic or English'), findsNothing);
      calls.clear();
      await tester.enterText(find.byKey(const ValueKey('field-titleEn')), ' ');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Enter a title in Arabic or English'), findsOneWidget);
    });

    testWidgets("BR-11: meetings' image and gallery show the children's-privacy warning", (tester) async {
      await big(tester);
      await tester.pumpWidget(editor(media: _FakeMedia(), def: collectionById('meetings')));
      await tester.pumpAndSettle();
      await expand(tester, 'media');
      expect(find.byKey(const ValueKey('fieldHint-image')), findsOneWidget);
      expect(find.byKey(const ValueKey('fieldHint-gallery')), findsOneWidget);
      expect(find.textContaining("Children's privacy"), findsNWidgets(2));
      await tester.pumpWidget(editor(media: _FakeMedia()));
      await tester.pumpAndSettle();
      await expand(tester, 'media');
      expect(find.textContaining("Children's privacy"), findsNothing);
    });

    testWidgets('320 px x 200% text: every group, the gallery and extra-field rows reflow without overflow',
        (tester) async {
      await big(tester, size: const Size(320, 12000));
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(editor(media: _FakeMedia(), def: collectionById('meetings'), data: {
        'stage': 'youth',
        'nameAr': 'اجتماع الشباب',
        'gallery': [
          {'source': 'url', 'url': 'https://img.example.org/a.jpg'},
          {'source': 'url', 'url': 'https://img.example.org/b.jpg'},
        ],
        'extraFields': [
          {'titleAr': 'الخادم', 'titleEn': 'Servant', 'valueAr': 'أ', 'valueEn': 'A'},
        ],
      }));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final g in ['details', 'media', 'contacts']) {
        await tester.scrollUntilVisible(find.byKey(ValueKey('group-$g')), 300,
            scrollable: find.byType(Scrollable).first);
        await expand(tester, g);
        expect(tester.takeException(), isNull, reason: g);
      }
      expect(find.byKey(const ValueKey('galleryRemove-1')), findsOneWidget);
    });
  });

  group('FirestoreMediaRepository ref-safety & capacity (#165 review)', () {
    test('addRef is idempotent on existing ref even at 20, rejects 21st ref, and no-ops on legacy', () async {
      final db = _InMemoryMediaFirestore();
      db.store['media/m-full'] = {
        'refs': [for (var i = 0; i < 20; i++) 'meetings/m-$i'],
      };
      db.store['media/m-legacy'] = {'contentType': 'image/webp'};
      final repo = FirestoreMediaRepository(db, () => 'admin@test');

      // Duplicate ref at capacity 20 succeeds idempotently.
      await repo.addRef('m-full', 'meetings/m-0');
      expect((db.store['media/m-full']!['refs'] as List).length, 20);
      expect(await repo.canAddRef('m-full', 'meetings/m-0'), isTrue);

      // 21st distinct ref is rejected instead of silently dropped.
      expect(await repo.canAddRef('m-full', 'saints/s21'), isFalse);
      await expectLater(repo.addRef('m-full', 'saints/s21'), throwsA(isA<MediaRefLimitException>()));

      // Legacy ref-less doc remains untracked.
      expect(await repo.canAddRef('m-legacy', 'saints/s1'), isTrue);
      await repo.addRef('m-legacy', 'saints/s1');
      expect(db.store['media/m-legacy']!.containsKey('refs'), isFalse);
    });

    test('setRefs deduplicates and throws MediaRefLimitException when > 20 unique refs', () async {
      final db = _InMemoryMediaFirestore();
      db.store['media/m1'] = {'contentType': 'image/webp'};
      final repo = FirestoreMediaRepository(db, () => 'admin@test');

      await repo.setRefs('m1', ['saints/s1', 'saints/s1', 'meetings/m1']);
      expect(db.store['media/m1']!['refs'], ['saints/s1', 'meetings/m1']);

      await expectLater(
        repo.setRefs('m1', [for (var i = 0; i < 21; i++) 'meetings/m-$i']),
        throwsA(isA<MediaRefLimitException>()),
      );
      expect(db.store['media/m1']!['refs'], ['saints/s1', 'meetings/m1']);
    });

    test('delete re-checks refs and live/trash/revision usage before deleting', () async {
      final db = _InMemoryMediaFirestore();
      db.store['media/m-nonempty'] = {'refs': ['saints/s1']};
      db.store['media/m-legacy-used'] = {'contentType': 'image/webp'};
      db.store['media/m-legacy-rev'] = {'contentType': 'image/webp'};
      db.store['media/m-legacy-orphan'] = {'contentType': 'image/webp'};
      db.store['media/m-empty-raced'] = {'refs': <String>[]};
      db.store['saints/s1'] = {
        'image': {'source': 'inline', 'mediaId': 'm-legacy-used'},
      };
      db.store['pages/p-new'] = {
        'image': {'source': 'inline', 'mediaId': 'm-empty-raced'},
      };
      db.store['admin_revisions/alerts__a1'] = {
        'collection': 'alerts',
        'docId': 'a1',
        'previous': {
          'image': {'source': 'inline', 'mediaId': 'm-legacy-rev'},
        },
      };
      final repo = FirestoreMediaRepository(db, () => 'admin@test');

      await expectLater(repo.delete('m-nonempty'), throwsA(isA<MediaReferencedException>()));
      await expectLater(repo.delete('m-legacy-used'), throwsA(isA<MediaReferencedException>()));
      await expectLater(repo.delete('m-legacy-rev'), throwsA(isA<MediaReferencedException>()));
      await expectLater(repo.delete('m-empty-raced'), throwsA(isA<MediaReferencedException>()));

      expect(db.store.containsKey('media/m-nonempty'), isTrue);
      expect(db.store.containsKey('media/m-legacy-used'), isTrue);
      expect(db.store.containsKey('media/m-legacy-rev'), isTrue);
      expect(db.store.containsKey('media/m-empty-raced'), isTrue);

      await repo.delete('m-legacy-orphan');
      expect(db.store.containsKey('media/m-legacy-orphan'), isFalse);
    });

    test('releaseDocMediaRef re-checks committed docs before deleting when refs becomes empty', () async {
      final db = _InMemoryMediaFirestore();
      db.store['media/m-race'] = {'refs': ['saints/old-doc']};
      db.store['saints/new-doc'] = {
        'image': {'source': 'inline', 'mediaId': 'm-race'},
      };
      db.store['media/m-truly-unused'] = {'refs': ['saints/old-doc']};
      final repo = FirestoreMediaRepository(db, () => 'admin@test');

      final deletedRaced = await repo.releaseDocMediaRef('m-race', 'saints/old-doc');
      expect(deletedRaced, isFalse);
      expect(db.store.containsKey('media/m-race'), isTrue);
      expect(db.store['media/m-race']!['refs'], ['saints/new-doc']);

      final deletedUnused = await repo.releaseDocMediaRef('m-truly-unused', 'saints/old-doc');
      expect(deletedUnused, isTrue);
      expect(db.store.containsKey('media/m-truly-unused'), isFalse);
    });

    test('deleteUnreferencedBatch of 20 orphans runs 1 scan of 11 collections and 1 transaction per orphan', () async {
      final db = _InMemoryMediaFirestore();
      final orphanIds = [for (var i = 0; i < 20; i++) 'm-orphan-$i'];
      for (final id in orphanIds) {
        db.store['media/$id'] = {'refs': <String>[], 'contentType': 'image/webp'};
      }
      db.store['media/m-used-in-doc'] = {'refs': <String>[], 'contentType': 'image/webp'};
      db.store['saints/s1'] = {
        'image': {'source': 'inline', 'mediaId': 'm-used-in-doc'},
      };
      final repo = FirestoreMediaRepository(db, () => 'admin@test');
      db.resetCounts();

      final result = await repo.deleteUnreferencedBatch([...orphanIds, 'm-used-in-doc']);

      expect(result.deleted, orphanIds.toSet());
      expect(result.skippedReferenced, {'m-used-in-doc'});
      // 1 scan of 10 mediaContentCollections + 1 ownerMediaContentCollections + admin_revisions = 12 collection scans (never 220).
      expect(db.collectionGetCount, 12);
      // 1 atomic transaction (1 tx.get) per unreferenced orphan = 20 (never 40).
      expect(db.transactionCount, 20);
      expect(db.txGetCount, 20);
      for (final id in orphanIds) {
        expect(db.store.containsKey('media/$id'), isFalse);
      }
      expect(db.store.containsKey('media/m-used-in-doc'), isTrue);

      // When caller supplies a fresh committedRefsSnapshot, zero extra collection scans run,
      // while the atomic transaction still protects an item that gained a ref concurrently.
      db.store['media/m-snap-orphan'] = {'refs': <String>[]};
      db.store['media/m-snap-raced'] = {'refs': ['meetings/m1']};
      db.resetCounts();
      final snapRes = await repo.deleteUnreferencedBatch(
        ['m-snap-orphan', 'm-snap-raced'],
        committedRefsSnapshot: const {},
      );
      expect(db.collectionGetCount, 0);
      expect(db.transactionCount, 2);
      expect(snapRes.deleted, {'m-snap-orphan'});
      expect(snapRes.skippedReferenced, {'m-snap-raced'});
      expect(db.store.containsKey('media/m-snap-orphan'), isFalse);
      expect(db.store.containsKey('media/m-snap-raced'), isTrue);
    });

    test('releaseDocMediaRefs shares 1 scan of 11 collections across 5 empty-ref candidates, heals stale refs, and preserves legacy docs',
        () async {
      final db = _InMemoryMediaFirestore();
      db.store['media/g1'] = {'refs': ['saints/s1']};
      db.store['media/g2'] = {'refs': ['saints/s1']};
      db.store['media/g3'] = {'refs': ['saints/s1']};
      db.store['media/g-healed-doc'] = {'refs': ['saints/s1']};
      db.store['media/g-healed-rev'] = {'refs': ['saints/s1']};
      db.store['media/g-legacy'] = {'contentType': 'image/webp'}; // no explicit refs list
      db.store['meetings/m-live'] = {
        'gallery': [
          {'source': 'inline', 'mediaId': 'g-healed-doc'},
        ],
      };
      db.store['admin_revisions/alerts__a1'] = {
        'collection': 'alerts',
        'docId': 'a1',
        'previous': {
          'image': {'source': 'inline', 'mediaId': 'g-healed-rev'},
        },
      };
      final repo = FirestoreMediaRepository(db, () => 'admin@test');
      db.resetCounts();

      final deleted = await repo.releaseDocMediaRefs(
        ['g1', 'g2', 'g3', 'g-healed-doc', 'g-healed-rev', 'g-legacy'],
        'saints/s1',
      );

      // At most 1 scan of the 12 collections for all 5 empty-ref candidates.
      expect(db.collectionGetCount, 12);
      expect(deleted, {'g1', 'g2', 'g3'});
      expect(db.store.containsKey('media/g1'), isFalse);
      expect(db.store.containsKey('media/g2'), isFalse);
      expect(db.store.containsKey('media/g3'), isFalse);
      // Stale empty refs healed from committed references.
      expect(db.store.containsKey('media/g-healed-doc'), isTrue);
      expect(db.store['media/g-healed-doc']!['refs'], ['meetings/m-live']);
      expect(db.store.containsKey('media/g-healed-rev'), isTrue);
      expect(db.store['media/g-healed-rev']!['refs'], ['alerts/a1']);
      // Legacy ref-less doc is never auto-deleted.
      expect(db.store.containsKey('media/g-legacy'), isTrue);
      expect(db.store['media/g-legacy']!.containsKey('refs'), isFalse);
    });

    test('listPage(decodePreviews: false) returns full metadata with previewBytes == null and zero base64Decode calls',
        () async {
      MediaCache.instance.clear();
      final db = _InMemoryMediaFirestore();
      final t1 = DateTime.utc(2026, 11, 20, 10, 0);
      final t2 = DateTime.utc(2026, 11, 19, 10, 0);
      final b64 = base64Encode(_tinyPng);
      db.store['media/m-new'] = {
        'dataBase64': b64,
        'contentType': 'image/png',
        'w': 800,
        'h': 600,
        'bytes': 12345,
        'createdAt': Timestamp.fromDate(t1),
        'createdBy': 'admin@church.org',
        'refs': ['saints/s1'],
      };
      db.store['media/m-legacy'] = {
        'dataBase64': b64,
        'contentType': 'image/png',
        'w': 640,
        'h': 480,
        'bytes': 6789,
        'createdAt': Timestamp.fromDate(t2),
        'createdBy': 'owner@church.org',
      };

      var decodeCalls = 0;
      final repo = FirestoreMediaRepository(
        db,
        () => 'admin@church.org',
        decodeDoc: (data) {
          decodeCalls++;
          return decodeMediaDoc(data);
        },
      );

      final lazyPage = await repo.listPage(limit: 10, decodePreviews: false);
      expect(decodeCalls, 0);
      expect(MediaCache.instance.length, 0);
      expect(lazyPage.hasMore, isFalse);
      expect(lazyPage.items.length, 2);

      final first = lazyPage.items[0];
      expect(first.id, 'm-new');
      expect(first.w, 800);
      expect(first.h, 600);
      expect(first.bytes, 12345);
      expect(first.createdAt?.toUtc(), t1);
      expect(first.createdBy, 'admin@church.org');
      expect(first.refs, ['saints/s1']);
      expect(first.previewBytes, isNull);

      final second = lazyPage.items[1];
      expect(second.id, 'm-legacy');
      expect(second.w, 640);
      expect(second.h, 480);
      expect(second.bytes, 6789);
      expect(second.createdAt?.toUtc(), t2);
      expect(second.createdBy, 'owner@church.org');
      expect(second.refs, isNull);
      expect(second.previewBytes, isNull);

      // Default decodePreviews: true decodes previews and hydrates MediaCache.
      final eagerPage = await repo.listPage(limit: 10);
      expect(decodeCalls, 2);
      expect(eagerPage.items.first.previewBytes, _tinyPng);
      expect(MediaCache.instance.contains('m-new'), isTrue);
      expect(MediaCache.instance.contains('m-legacy'), isTrue);
    });

    test('delete and deleteUnreferencedBatch refuse deleting legacy ref-less media on incomplete owner scan',
        () async {
      MediaCache.instance.clear();
      final db = _InMemoryMediaFirestore();
      db.deniedCollections.add('donations');
      db.store['media/m-legacy-don'] = {'data': 'x', 'mime': 'image/png', 'w': 10, 'h': 10, 'bytes': 1};
      db.store['media/m-empty-refs'] = {
        'data': 'x',
        'mime': 'image/png',
        'w': 10,
        'h': 10,
        'bytes': 1,
        'refs': <String>[],
      };

      final repo = FirestoreMediaRepository(db, () => 'editor@test');
      await expectLater(repo.delete('m-legacy-don'), throwsA(isA<MediaReferencedException>()));
      expect(db.store.containsKey('media/m-legacy-don'), isTrue);

      final batch = await repo.deleteUnreferencedBatch(['m-legacy-don', 'm-empty-refs']);
      expect(
        {
          'deleted': batch.deleted,
          'skipped': batch.skippedReferenced,
          'legacyKept': db.store.containsKey('media/m-legacy-don'),
          'emptyDeleted': !db.store.containsKey('media/m-empty-refs'),
        },
        {
          'deleted': {'m-empty-refs'},
          'skipped': {'m-legacy-don'},
          'legacyKept': true,
          'emptyDeleted': true,
        },
      );
    });
  });
}
