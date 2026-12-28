import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import '../state/providers.dart' show repositoryProvider;
import 'content_repository.dart';

/// Default page size for the `/news` archive cursor pagination (ADR-224).
const int newsArchivePageSize = 20;

/// One page of `/news` archive announcements sorted newest-first.
class NewsArchivePage {
  final List<Alert> items;
  final Object? lastDoc;
  final bool hasMore;
  const NewsArchivePage({required this.items, this.lastDoc, this.hasMore = false});
}

int compareNewsAlerts(Alert a, Alert b) {
  final da = a.updatedAt ?? a.startsAt ?? a.endsAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final db = b.updatedAt ?? b.startsAt ?? b.endsAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final byDate = db.compareTo(da);
  if (byDate != 0) return byDate;
  final byOrder = a.order.compareTo(b.order);
  return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
}

class _NewsArchiveCursor {
  final List<Alert> items;
  final int offset;
  const _NewsArchiveCursor(this.items, this.offset);
}

NewsArchivePage _sliceNewsArchive(List<Alert> sorted, {required int limit, int offset = 0}) {
  final pageSize = limit < 1 ? 1 : limit;
  final start = offset > 0 ? offset : 0;
  if (start >= sorted.length) return const NewsArchivePage(items: []);
  final end = start + pageSize < sorted.length ? start + pageSize : sorted.length;
  final hasMore = end < sorted.length;
  return NewsArchivePage(
    items: sorted.sublist(start, end),
    lastDoc: hasMore ? _NewsArchiveCursor(sorted, end) : null,
    hasMore: hasMore,
  );
}

NewsArchivePage _paginateSeedAlerts(Iterable<Alert> alerts, {required int limit, Object? startAfter}) {
  if (startAfter is _NewsArchiveCursor) {
    return _sliceNewsArchive(startAfter.items, limit: limit, offset: startAfter.offset);
  }
  final sorted = alerts.where((a) => a.visible && !isTestOrDraftAlert(a)).toList()..sort(compareNewsAlerts);
  return _sliceNewsArchive(sorted, limit: limit, offset: startAfter is int ? startAfter : 0);
}

Future<bool> _isSeededForArchive(FirestoreRepository repo) async {
  if (!repo.seedGate.isSeeded && repo.servingSeed.value) return false;
  try {
    return await repo.seedGate.check().timeout(FirestoreRepository.streamWatchdogTimeout);
  } catch (_) {
    return false;
  }
}

Future<NewsArchivePage> _firestoreNewsArchivePage(
  FirestoreRepository repo, {
  required int limit,
  Object? startAfter,
}) async {
  final pageSize = limit < 1 ? 1 : limit;
  if (startAfter is _NewsArchiveCursor) {
    return _sliceNewsArchive(startAfter.items, limit: pageSize, offset: startAfter.offset);
  }
  if (startAfter is int) {
    return _paginateSeedAlerts((await repo.ensureSeed()).alerts, limit: pageSize, startAfter: startAfter);
  }
  if (!await _isSeededForArchive(repo)) {
    return _paginateSeedAlerts((await repo.ensureSeed()).alerts, limit: pageSize);
  }
  // Equality-only public query (no orderBy('updatedAt')): requires zero
  // composite indexes, includes seeded alerts that omit updatedAt
  // (preserving tool/seed_firestore.js admin-edit provenance), and sorts
  // the full public archive newest-first before slicing so pagination never
  // drops newer items or silently truncates on error.
  final snap = await publicContentQuery(repo.db.collection('alerts'), 'alerts', limit: 0)
      .get()
      .timeout(FirestoreRepository.streamWatchdogTimeout);
  final items = <Alert>[];
  for (final d in snap.docs) {
    final raw = d.data();
    if (isSoftDeleted(raw)) continue;
    final alert = Alert.fromMap(d.id, normalizeDoc(raw));
    if (!isTestOrDraftAlert(alert)) items.add(alert);
  }
  items.sort(compareNewsAlerts);
  return _sliceNewsArchive(items, limit: pageSize);
}

/// Deferred `/news` archive pagination service (ADR-224).
abstract class NewsArchiveService {
  Future<NewsArchivePage> newsArchivePage({
    int limit = newsArchivePageSize,
    Object? startAfter,
  });
}

class RepositoryNewsArchiveService implements NewsArchiveService {
  final ContentRepository repository;
  const RepositoryNewsArchiveService(this.repository);

  @override
  Future<NewsArchivePage> newsArchivePage({
    int limit = newsArchivePageSize,
    Object? startAfter,
  }) async {
    final repo = repository;
    if (repo is NewsArchiveService) {
      return (repo as NewsArchiveService).newsArchivePage(limit: limit, startAfter: startAfter);
    }
    if (repo is FirestoreRepository) {
      return _firestoreNewsArchivePage(repo, limit: limit, startAfter: startAfter);
    }
    if (repo is SeedRepository) {
      return _paginateSeedAlerts(repo.seed.alerts, limit: limit, startAfter: startAfter);
    }
    final alerts = await repo.alerts().first;
    return _paginateSeedAlerts(alerts, limit: limit, startAfter: startAfter);
  }
}

/// Provider for `/news` archive pagination backed by [repositoryProvider].
final newsArchiveServiceProvider = Provider<NewsArchiveService>(
  (ref) => RepositoryNewsArchiveService(ref.watch(repositoryProvider)),
);
