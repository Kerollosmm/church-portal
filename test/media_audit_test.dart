import 'package:church_portal/domain/admin_serialization.dart';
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
    test('deduplicates per-doc and revision-owning references, and refuses silent truncation past maxRefs', () {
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
        for (var i = 0; i < 20; i++)
          (
            collection: 'meetings',
            docId: 'm-$i',
            data: {
              'image': {'source': 'inline', 'mediaId': 'm-exact-20'},
            },
          ),
        for (var i = 0; i < 25; i++)
          (
            collection: 'activities',
            docId: 'a-$i',
            data: {
              'image': {'source': 'inline', 'mediaId': 'm-overflow'},
            },
          ),
      ];
      final revisions = <Map<String, dynamic>>[
        // Same doc saints/s1 revision also references m-shared -> still 1 entry
        {
          'collection': 'saints',
          'docId': 's1',
          'docPath': 'saints/s1',
          'previous': {
            'image': {'source': 'inline', 'mediaId': 'm-shared'},
          },
        },
        // Different doc alerts/a1 revision solely holds m-rev-only (via previous & pendingPreRevert)
        {
          'collection': 'alerts',
          'docId': 'a1',
          'docPath': 'alerts/a1',
          'previous': {
            'image': {'source': 'inline', 'mediaId': 'm-rev-prev'},
          },
          'pendingPreRevert': {
            'gallery': [
              {'source': 'inline', 'mediaId': 'm-rev-pending'},
            ],
          },
        },
        // 20th live doc + 21st revision owner pushes m-rev-overflow over maxRefs
        {
          'collection': 'priests',
          'docId': 'p-extra',
          'docPath': 'priests/p-extra',
          'previous': {
            'image': {'source': 'inline', 'mediaId': 'm-exact-20'},
          },
        },
      ];

      final refsMap = computeMediaRefsMap(docs, allRevisions: revisions);
      expect(refsMap['m-shared'], ['saints/s1']);
      expect(refsMap['m-rev-prev'], ['alerts/a1']);
      expect(refsMap['m-rev-pending'], ['alerts/a1']);
      // Overflowed media (25 docs, or 20 docs + 1 revision owner) must NOT be silently truncated to 20.
      expect(refsMap.containsKey('m-overflow'), isFalse);
      expect(refsMap.containsKey('m-exact-20'), isFalse);
    });
  });

  group('auditMediaLibrary', () {
    test('protects uploads < 15 min old, includes revision owners in backfill, and skips overflowed media', () {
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
          id: 'm-rev-legacy',
          bytes: 14000,
          createdAt: now.subtract(const Duration(days: 4)),
          refs: null, // held only by an admin_revision
        ),
        MediaListItem(
          id: 'm-rev-stale',
          bytes: 15000,
          createdAt: now.subtract(const Duration(days: 4)),
          refs: const ['saints/s1'], // missing alerts/a1 revision ref
        ),
        MediaListItem(
          id: 'm-overflow-legacy',
          bytes: 16000,
          createdAt: now.subtract(const Duration(days: 4)),
          refs: null, // 21 docs -> must stay unbackfilled so it is never deletable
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
            'gallery': [
              {'source': 'inline', 'mediaId': 'm-rev-stale'},
            ],
          },
        ),
        (
          collection: 'priests',
          docId: 'p1',
          data: {
            'image': {'source': 'inline', 'mediaId': 'm-used-synced'},
          },
        ),
        for (var i = 0; i < 21; i++)
          (
            collection: 'meetings',
            docId: 'ov-$i',
            data: {
              'image': {'source': 'inline', 'mediaId': 'm-overflow-legacy'},
            },
          ),
      ];
      final revisions = <Map<String, dynamic>>[
        {
          'collection': 'alerts',
          'docId': 'a1',
          'docPath': 'alerts/a1',
          'previous': {
            'image': {'source': 'inline', 'mediaId': 'm-rev-legacy'},
          },
          'pendingPreRevert': {
            'image': {'source': 'inline', 'mediaId': 'm-rev-stale'},
          },
        },
      ];

      final result = auditMediaLibrary(
        mediaItems: mediaItems,
        allDocs: docs,
        allRevisions: revisions,
        now: now,
      );

      expect(result.totalCount, 8);
      expect(result.referencedCount, 5);
      expect(result.orphanItems.map((e) => e.id).toList(), ['m-orphan-old']);
      expect(result.recentSkippedCount, 2);
      expect(result.reclaimableBytes, 50000);
      expect(result.overflowedIds, {'m-overflow-legacy'});
      expect(result.backfillTargets, {
        'm-used-legacy': ['saints/s1'],
        'm-rev-legacy': ['alerts/a1'],
        'm-rev-stale': ['saints/s1', 'alerts/a1'],
      });
    });
  });

  group('isSelectableInMediaPicker', () {
    test('hides recent uploads (<15m) with empty or missing refs while showing settled and older uploads', () {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      expect(
        isSelectableInMediaPicker(
          MediaListItem(id: 'recent-unsettled', createdAt: now.subtract(const Duration(minutes: 5)), refs: const []),
          now,
        ),
        isFalse,
      );
      expect(
        isSelectableInMediaPicker(
          MediaListItem(id: 'recent-null', createdAt: now.subtract(const Duration(minutes: 5)), refs: null),
          now,
        ),
        isFalse,
      );
      expect(
        isSelectableInMediaPicker(
          MediaListItem(
            id: 'recent-settled',
            createdAt: now.subtract(const Duration(minutes: 1)),
            refs: const ['saints/s1'],
          ),
          now,
        ),
        isTrue,
      );
      expect(
        isSelectableInMediaPicker(
          MediaListItem(id: 'old-empty', createdAt: now.subtract(const Duration(minutes: 16)), refs: const []),
          now,
        ),
        isTrue,
      );
      expect(
        isSelectableInMediaPicker(
          const MediaListItem(id: 'legacy-nodate', createdAt: null, refs: null),
          now,
        ),
        isTrue,
      );
    });
  });
}
