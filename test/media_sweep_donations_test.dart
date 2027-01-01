import 'dart:convert';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/media_sweep_card.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'in_memory_media_firestore.dart';

final _tinyPngBase64 = base64Encode([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FirestoreSweepBackend implements AdminBackend {
  final InMemoryMediaFirestore db;
  @override
  final MediaRepository media;

  _FirestoreSweepBackend(this.db, this.media);

  @override
  Future<List<AdminDoc>> getCollectionOnce(String collection) async {
    final prefix = '$collection/';
    return [
      for (final e in db.store.entries)
        if (e.key.startsWith(prefix))
          AdminDoc(e.key.substring(prefix.length), Map<String, dynamic>.from(e.value)),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('PR-23.1 media sweep & donations safety', () {
    test('allMediaContentCollections has 11 entries while mediaContentCollections stays 10', () {
      expect(mediaContentCollections.length, 10);
      expect(mediaContentCollections, isNot(contains('donations')));
      expect(allMediaContentCollections.length, 11);
      expect(allMediaContentCollections, contains('donations'));
    });

    test('releaseMultiDocMediaRefs aborts deletion and partial refs rewrite when scan is incomplete', () async {
      MediaCache.instance.clear();
      final db = InMemoryMediaFirestore();
      db.deniedCollections.add('donations');
      db.store['media/m-rel-orphan'] = {'refs': ['saints/s1']};
      db.store['media/m-rel-shared'] = {'refs': ['saints/s1']};
      db.store['saints/s2'] = {
        'image': {'source': 'inline', 'mediaId': 'm-rel-shared'},
      };
      final repo = FirestoreMediaRepository(db, () => 'editor@test');

      final deleted = await repo.releaseMultiDocMediaRefs({
        'saints/s1': ['m-rel-orphan', 'm-rel-shared'],
      });
      expect(deleted, isEmpty);
      expect(db.store.containsKey('media/m-rel-orphan'), isTrue);
      expect(db.store['media/m-rel-shared']!['refs'], isEmpty);
    });

    test('unattributable revision protects media from deletion without emitting admin_revisions/ ref', () async {
      MediaCache.instance.clear();
      final db = InMemoryMediaFirestore();
      db.store['media/m-unattrib-rev'] = {'refs': <String>[]};
      db.store['media/m-legacy-unattrib'] = {'contentType': 'image/webp'};
      db.store['admin_revisions/orphan_rev'] = {
        'previous': {
          'image': {'source': 'inline', 'mediaId': 'm-unattrib-rev'},
          'gallery': [
            {'source': 'inline', 'mediaId': 'm-legacy-unattrib'},
          ],
        },
      };
      final repo = FirestoreMediaRepository(db, () => 'owner@test');

      await expectLater(repo.delete('m-unattrib-rev'), throwsA(isA<MediaReferencedException>()));
      final batch = await repo.deleteUnreferencedBatch(['m-unattrib-rev', 'm-legacy-unattrib']);
      expect(batch.deleted, isEmpty);
      expect(batch.skippedReferenced, {'m-unattrib-rev', 'm-legacy-unattrib'});

      db.store['media/m-unattrib-rel'] = {'refs': ['alerts/a1']};
      db.store['admin_revisions/orphan_rev2'] = {
        'previous': {
          'image': {'source': 'inline', 'mediaId': 'm-unattrib-rel'},
        },
      };
      final relDeleted = await repo.releaseMultiDocMediaRefs({
        'alerts/a1': ['m-unattrib-rel'],
      });
      expect(relDeleted, isEmpty);
      expect(db.store.containsKey('media/m-unattrib-rel'), isTrue);
      final refs = db.store['media/m-unattrib-rel']!['refs'] as List;
      expect(refs.where((r) => '$r'.startsWith('admin_revisions/')), isEmpty);
    });

    test('deleteUnreferencedBatch treats caller snapshot as incomplete unless committedRefsComplete is true', () async {
      MediaCache.instance.clear();
      final db = InMemoryMediaFirestore();
      db.store['media/m-legacy-snap'] = {'contentType': 'image/webp'};
      db.store['media/m-empty-snap'] = {'refs': <String>[]};
      final repo = FirestoreMediaRepository(db, () => 'owner@test');

      final conservative = await repo.deleteUnreferencedBatch(
        ['m-legacy-snap', 'm-empty-snap'],
        committedRefsSnapshot: const {},
      );
      expect(conservative.deleted, {'m-empty-snap'});
      expect(conservative.skippedReferenced, {'m-legacy-snap'});
      expect(db.store.containsKey('media/m-legacy-snap'), isTrue);

      final complete = await repo.deleteUnreferencedBatch(
        ['m-legacy-snap'],
        committedRefsSnapshot: const {},
        committedRefsComplete: true,
      );
      expect(complete.deleted, {'m-legacy-snap'});
      expect(db.store.containsKey('media/m-legacy-snap'), isFalse);
    });

    testWidgets(
        'MediaSweepCard with FirestoreMediaRepository deletes only selected orphans with committedRefsComplete: true and skips newly referenced donations media',
        (tester) async {
      MediaCache.instance.clear();
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final oldTs = Timestamp.fromDate(now.subtract(const Duration(days: 5)));
      final db = InMemoryMediaFirestore();
      // Legacy orphan (no refs field): only deleted if committedRefsComplete: true is passed.
      db.store['media/m-legacy-selected'] = {
        'contentType': 'image/png',
        'dataBase64': _tinyPngBase64,
        'bytes': 12000,
        'w': 640,
        'h': 480,
        'createdAt': oldTs,
      };
      // Unselected orphan: must remain untouched.
      db.store['media/m-unselected-keep'] = {
        'contentType': 'image/png',
        'dataBase64': _tinyPngBase64,
        'bytes': 8000,
        'w': 800,
        'h': 600,
        'createdAt': oldTs,
        'refs': <String>[],
      };
      // Selected orphan that becomes referenced in donations before confirmation.
      db.store['media/m-raced-donation'] = {
        'contentType': 'image/png',
        'dataBase64': _tinyPngBase64,
        'bytes': 10000,
        'w': 640,
        'h': 480,
        'createdAt': oldTs,
        'refs': <String>[],
      };

      final mediaRepo = FirestoreMediaRepository(db, () => 'owner@test');
      final backend = _FirestoreSweepBackend(db, mediaRepo);

      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: MediaSweepCard(repo: backend, clock: () => now),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();

      // Fail-closed: delete button starts disabled with zero items selected.
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);

      // Select m-legacy-selected and m-raced-donation, leaving m-unselected-keep unselected.
      await tester.tap(find.byKey(const ValueKey('adv-orphan-check-m-legacy-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-orphan-check-m-raced-donation')));
      await tester.pumpAndSettle();

      // Concurrent reference added to donations before delete confirmation!
      db.store['donations/d1'] = {
        'titleAr': 'تبرع',
        'image': {'source': 'inline', 'mediaId': 'm-raced-donation'},
      };

      await tester.tap(find.byKey(const ValueKey('adv-media-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Legacy selected orphan deleted (proving committedRefsComplete: true);
      // unselected orphan and newly referenced donation photo preserved!
      expect(db.store.containsKey('media/m-legacy-selected'), isFalse);
      expect(db.store.containsKey('media/m-unselected-keep'), isTrue);
      expect(db.store.containsKey('media/m-raced-donation'), isTrue);

      // Grid keeps m-unselected-keep, removes deleted & newly referenced items, and prunes selection.
      expect(find.byKey(const ValueKey('adv-orphan-m-unselected-keep')), findsOneWidget);
      expect(find.byKey(const ValueKey('adv-orphan-m-legacy-selected')), findsNothing);
      expect(find.byKey(const ValueKey('adv-orphan-m-raced-donation')), findsNothing);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);
    });
  });
}
