import 'dart:async' show TimeoutException;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import '../state/providers.dart' show repositoryProvider;
import 'content_repository.dart';

/// Default page size for the `/news` archive cursor pagination (ADR-224).
const int newsArchivePageSize = 20;

/// Upper bound for a single `/news` archive Firestore read so feast-day spikes
/// and large collections never trigger unbounded collection scans.
const int newsArchiveMaxReadLimit = 200;

const List<String> _connectivityErrorMarkers = [
  'socketexception',
  'failed host lookup',
  'network is unreachable',
  'connection refused',
  'connection reset',
  'failed to fetch',
  'xmlhttprequest',
  'unavailable',
  'deadline-exceeded',
  'offline',
];

/// Returns `true` when [error] represents a transient connectivity or timeout
/// failure (used for offline cache/seed fallback and Sentry noise filtering).
bool isNewsConnectivityError(Object error) {
  if (error is TimeoutException) return true;
  if (error is FirebaseException) {
    final code = error.code.toLowerCase();
    return code == 'unavailable' || code == 'deadline-exceeded';
  }
  if (error is FormatException) return false;
  final text = error.toString().toLowerCase();
  return _connectivityErrorMarkers.any(text.contains);
}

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

List<Alert> _parseAlertDocs(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
  final items = <Alert>[];
  final seen = <String>{};
  for (final d in docs) {
    if (!seen.add(d.id)) continue;
    final raw = d.data();
    if (isSoftDeleted(raw)) continue;
    final alert = Alert.fromMap(d.id, normalizeDoc(raw));
    if (alert.visible && !isTestOrDraftAlert(alert)) items.add(alert);
  }
  items.sort(compareNewsAlerts);
  return items;
}

Future<List<Alert>> _readBoundedAlertDocs(
  Query<Map<String, dynamic>> query, {
  required Duration timeout,
  GetOptions? options,
}) async {
  final docs = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  QueryDocumentSnapshot<Map<String, dynamic>>? cursor;
  while (true) {
    final batchQuery = cursor == null ? query : query.startAfterDocument(cursor);
    final future = options == null ? batchQuery.get() : batchQuery.get(options);
    final snap = await future.timeout(timeout);
    if (snap.docs.isEmpty) break;
    final last = snap.docs.last;
    if (cursor != null && last.id == cursor.id) break;
    docs.addAll(snap.docs);
    if (snap.docs.length < newsArchiveMaxReadLimit) break;
    cursor = last;
  }
  return _parseAlertDocs(docs);
}

Future<NewsArchivePage> _readArchiveCacheOrSeed(
  FirestoreRepository repo,
  Query<Map<String, dynamic>> query, {
  required int limit,
}) async {
  try {
    final items = await _readBoundedAlertDocs(
      query,
      timeout: FirestoreRepository.customCacheRead,
      options: const GetOptions(source: Source.cache),
    );
    if (items.isNotEmpty) {
      return _sliceNewsArchive(items, limit: limit);
    }
  } catch (_) {
    // Empty or unavailable cache (e.g. cold web MemoryLocalCache) -> seed fallback.
  }
  return _paginateSeedAlerts((await repo.ensureSeed()).alerts, limit: limit);
}

Query<Map<String, dynamic>> _newsArchiveQuery(FirestoreRepository repo) => publicContentQuery(
      repo.db.collection('alerts'),
      'alerts',
      limit: newsArchiveMaxReadLimit,
    );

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
  if (!repo.seedGate.isSeeded && repo.servingSeed.value) {
    return _paginateSeedAlerts((await repo.ensureSeed()).alerts, limit: pageSize);
  }
  if (repo.isOffline?.call() == true) {
    return _readArchiveCacheOrSeed(repo, _newsArchiveQuery(repo), limit: pageSize);
  }
  if (!await _isSeededForArchive(repo)) {
    return _paginateSeedAlerts((await repo.ensureSeed()).alerts, limit: pageSize);
  }
  // Equality-only bounded public query (no orderBy('updatedAt')): requires zero
  // composite indexes, caps each Firestore read to newsArchiveMaxReadLimit via
  // startAfterDocument batches, includes legacy alerts without updatedAt, and
  // sorts the complete eligible archive newest-first before slicing.
  final query = _newsArchiveQuery(repo);
  try {
    final items = await _readBoundedAlertDocs(query, timeout: FirestoreRepository.streamWatchdogTimeout);
    return _sliceNewsArchive(items, limit: pageSize);
  } catch (e) {
    if (!isNewsConnectivityError(e) && repo.isOffline?.call() != true) rethrow;
    return _readArchiveCacheOrSeed(repo, query, limit: pageSize);
  }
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
