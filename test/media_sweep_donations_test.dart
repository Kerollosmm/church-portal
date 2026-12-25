import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/media.dart';
import 'package:flutter_test/flutter_test.dart';

import 'in_memory_media_firestore.dart';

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
  });
}
