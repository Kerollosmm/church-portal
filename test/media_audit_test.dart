import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/media_audit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MediaImage.inline & canonicalMediaRef', () {
    test('constructs inline MediaImage and canonical ref path', () {
      const img = MediaImage.inline('m1', alt: 'Cover', w: 800, h: 600);
      expect(img.source, MediaSource.inline);
      expect(img.mediaId, 'm1');
      expect(img.url, '');
      expect(img.w, 800);
      expect(img.h, 600);
      expect(img.toMap(), {
        'source': 'inline',
        'mediaId': 'm1',
        'alt': 'Cover',
        'w': 800,
        'h': 600,
      });
      expect(canonicalMediaRef('meetings', 'youth-1'), 'meetings/youth-1');
    });
  });

  group('findOrphanedMediaIds', () {
    test('keeps media referenced by cover, gallery, soft-deleted trash, and admin_revisions; finds orphans', () {
      final allMediaIds = {
        'm-cover',
        'm-gallery-1',
        'm-gallery-2',
        'm-trash',
        'm-rev-prev',
        'm-rev-pending',
        'm-orphan-1',
        'm-orphan-2',
      };
      final allDocs = <Map<String, dynamic>>[
        {
          'image': {'source': 'inline', 'mediaId': 'm-cover'},
          'gallery': [
            {'source': 'url', 'url': 'https://example.org/pic.webp'},
            {'source': 'inline', 'mediaId': 'm-gallery-1'},
            {'source': 'inline', 'mediaId': 'm-gallery-2'},
          ],
        },
        // Soft-deleted document in 30-day trash (#146)
        {
          'deletedAt': DateTime.utc(2026, 11, 20),
          'image': {'source': 'inline', 'mediaId': 'm-trash'},
        },
      ];
      final allRevisions = <Map<String, dynamic>>[
        {
          'collection': 'saints',
          'docId': 's1',
          'docPath': 'saints/s1',
          'previous': {
            'image': {'source': 'inline', 'mediaId': 'm-rev-prev'},
          },
          'pendingPreRevert': {
            'gallery': [
              {'source': 'inline', 'mediaId': 'm-rev-pending'},
            ],
          },
        },
      ];

      final orphans = findOrphanedMediaIds(
        allMediaIds: allMediaIds,
        allDocs: allDocs,
        allRevisions: allRevisions,
      );

      expect(orphans, {'m-orphan-1', 'm-orphan-2'});
    });
  });

  group('computeMediaRefsMap', () {
    test('deduplicates per-doc references across cover and gallery and caps at 20', () {
      final docs = <({String collection, String docId, Map<String, dynamic> data})>[
        // Same doc references m-shared in cover AND twice in gallery -> only 1 entry
        (
          collection: 'saints',
          docId: 's1',
          data: {
            'image': {'source': 'inline', 'mediaId': 'm-shared'},
            'gallery': [
              {'source': 'inline', 'mediaId': 'm-shared'},
              {'source': 'inline', 'mediaId': 'm-shared'},
            ],
          },
        ),
        for (var i = 0; i < 25; i++)
          (
            collection: 'meetings',
            docId: 'm-$i',
            data: {
              'image': {'source': 'inline', 'mediaId': 'm-popular'},
            },
          ),
      ];

      final refsMap = computeMediaRefsMap(docs);
      expect(refsMap['m-shared'], ['saints/s1']);
      expect(refsMap['m-popular']!.length, 20);
      expect(refsMap['m-popular']!.toSet().length, 20);
      expect(refsMap['m-popular']!.first, 'meetings/m-0');
    });
  });

  group('auditMediaLibrary', () {
    test('protects uploads < 15 min old and identifies legacy backfill targets', () {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final mediaItems = [
        MediaListItem(
          id: 'm-used-legacy',
          bytes: 10000,
          createdAt: now.subtract(const Duration(days: 5)),
          refs: null, // legacy doc with no refs
        ),
        MediaListItem(
          id: 'm-used-synced',
          bytes: 12000,
          createdAt: now.subtract(const Duration(days: 2)),
          refs: const ['priests/p1'],
        ),
        MediaListItem(
          id: 'm-orphan-old',
          bytes: 50000,
          createdAt: now.subtract(const Duration(minutes: 16)),
          refs: const [],
        ),
        MediaListItem(
          id: 'm-orphan-recent',
          bytes: 40000,
          createdAt: now.subtract(const Duration(minutes: 14)),
          refs: const [],
        ),
        MediaListItem(
          id: 'm-orphan-skew',
          bytes: 30000,
          createdAt: now.add(const Duration(minutes: 2)),
          refs: const [],
        ),
      ];
      final docs = <({String collection, String docId, Map<String, dynamic> data})>[
        (
          collection: 'saints',
          docId: 's1',
          data: {
            'image': {'source': 'inline', 'mediaId': 'm-used-legacy'},
          },
        ),
        (
          collection: 'priests',
          docId: 'p1',
          data: {
            'image': {'source': 'inline', 'mediaId': 'm-used-synced'},
          },
        ),
      ];

      final result = auditMediaLibrary(
        mediaItems: mediaItems,
        allDocs: docs,
        allRevisions: const [],
        now: now,
      );

      expect(result.totalCount, 5);
      expect(result.referencedCount, 2);
      expect(result.orphanItems.map((e) => e.id).toList(), ['m-orphan-old']);
      expect(result.recentSkippedCount, 2);
      expect(result.reclaimableBytes, 50000);
      expect(result.backfillTargets, {'m-used-legacy': ['saints/s1']});
    });
  });
}
