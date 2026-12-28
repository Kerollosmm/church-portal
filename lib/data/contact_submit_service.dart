import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart' show repositoryProvider;
import 'content_repository.dart';

class ContactUnavailableException implements Exception {
  @override
  String toString() => 'Contact form is unavailable (Firebase not configured).';
}

/// Outcome of a public contact form submission ([ContactSubmitService.submitContact]).
enum ContactSubmitStatus { sent, queuedOffline }

class ContactSubmitResult {
  final ContactSubmitStatus status;

  /// Generated document ID in `contact_messages/{msgId}` for this submission.
  final String? msgId;

  /// When [status] is [ContactSubmitStatus.queuedOffline], completes when
  /// Firestore syncs the queued batch or errors if security rules reject it.
  final Future<void>? pendingCommit;

  const ContactSubmitResult._(this.status, {this.msgId, this.pendingCommit});

  static const sent = ContactSubmitResult._(ContactSubmitStatus.sent);

  const ContactSubmitResult.queuedOffline({String? msgId, Future<void>? pendingCommit})
      : this._(ContactSubmitStatus.queuedOffline, msgId: msgId, pendingCommit: pendingCommit);

  bool get isSent => status == ContactSubmitStatus.sent;
  bool get isQueuedOffline => status == ContactSubmitStatus.queuedOffline;
}

Future<bool> _waitForPendingWrite(
  DocumentReference<Map<String, dynamic>> ref, {
  bool Function()? isDone,
}) async {
  for (var i = 0; i < 40; i++) {
    if (isDone?.call() ?? false) return false;
    try {
      final snap = await ref.get(const GetOptions(source: Source.cache));
      if (snap.exists && snap.metadata.hasPendingWrites) return true;
    } catch (_) {
      // Not yet in local persistence cache; poll briefly until queued.
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  return false;
}

Future<ContactSubmitResult?> _checkQueuedOrSent(
  Future<void> commitFuture,
  DocumentReference<Map<String, dynamic>> msgRef,
) async {
  var done = false;
  String outcome;
  try {
    outcome = await Future.any<String>([
      commitFuture.then((_) => 'sent'),
      _waitForPendingWrite(msgRef, isDone: () => done).then((observed) => observed ? 'queued' : 'unobserved'),
    ]);
  } finally {
    done = true;
  }
  if (outcome == 'sent') return ContactSubmitResult.sent;
  if (outcome == 'queued') {
    return ContactSubmitResult.queuedOffline(msgId: msgRef.id, pendingCommit: commitFuture);
  }
  return null;
}

Future<ContactSubmitResult> _firestoreSubmitContact(
  FirestoreRepository repo,
  Map<String, dynamic> payload, {
  required String lang,
}) async {
  // Batched with a global throttle doc so the rules can rate-limit public
  // submissions on the server (see firestore.rules: meta/contact_rate).
  // meta/contact_rate.lastMsgId names the message created in the same
  // batch, so the rules can reject a standalone write to the throttle doc.
  final batch = repo.db.batch();
  final msgRef = repo.db.collection('contact_messages').doc();
  // The payload's own keys only: an anonymous message (ADR-028) has no
  // name / phone / email key at all.
  batch.set(msgRef, {
    ...payload,
    'lang': lang,
    'status': 'new',
    'deletedAt': null,
    'createdAt': FieldValue.serverTimestamp(),
  });
  batch.set(repo.db.doc('meta/contact_rate'), {
    'lastAt': FieldValue.serverTimestamp(),
    'lastMsgId': msgRef.id,
  });
  final commitFuture = batch.commit();
  if (repo.isOffline?.call() ?? false) {
    final result = await _checkQueuedOrSent(commitFuture, msgRef);
    if (result != null) return result;
  }
  try {
    await commitFuture.timeout(repo.contactSubmitTimeout);
    return ContactSubmitResult.sent;
  } on TimeoutException {
    // On slow / lie-fi networks where navigator.onLine stays true, Firestore
    // may still have queued the batch in local persistence before the 15 s
    // timeout fired. Hand off to the pending-write queue so the marker is
    // persisted and commitFuture is observed; otherwise absorb late errors
    // on the orphaned future before propagating TimeoutException (ADR-181).
    final result = await _checkQueuedOrSent(commitFuture, msgRef);
    if (result != null) return result;
    commitFuture.ignore();
    rethrow;
  }
}

Future<bool> _firestoreVerifyPendingContactWrites(
  FirestoreRepository repo, {
  String? msgId,
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (repo.isOffline?.call() ?? false) return false;
  final id = msgId?.trim() ?? '';
  if (id.isEmpty) return false;
  try {
    await repo.db.waitForPendingWrites().timeout(timeout);
    if (repo.isOffline?.call() ?? false) return false;
    final snap = await repo.db
        .collection('contact_messages')
        .doc(id)
        .get(const GetOptions(source: Source.server))
        .timeout(timeout);
    if (repo.isOffline?.call() ?? false) return false;
    return snap.exists && !snap.metadata.isFromCache && !snap.metadata.hasPendingWrites;
  } catch (_) {
    return false;
  }
}

/// Deferred public contact-form write and offline-flush verification service.
abstract mixin class ContactSubmitService {
  /// Writes a validated contact message (payload from validateContactForm).
  Future<ContactSubmitResult> submitContact(
    Map<String, dynamic> payload, {
    required String lang,
  });

  /// Best-effort check after restart whether previously queued offline writes
  /// have been flushed to Firestore and exist on the server (returns true only
  /// when the server confirms the document exists).
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  }) async =>
      false;
}

class RepositoryContactSubmitService implements ContactSubmitService {
  final ContentRepository repository;
  const RepositoryContactSubmitService(this.repository);

  @override
  Future<ContactSubmitResult> submitContact(
    Map<String, dynamic> payload, {
    required String lang,
  }) async {
    final repo = repository;
    if (repo is ContactSubmitService) {
      return (repo as ContactSubmitService).submitContact(payload, lang: lang);
    }
    if (repo is FirestoreRepository) {
      return _firestoreSubmitContact(repo, payload, lang: lang);
    }
    throw ContactUnavailableException();
  }

  @override
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final repo = repository;
    if (repo is ContactSubmitService) {
      return (repo as ContactSubmitService).verifyPendingContactWrites(msgId: msgId, timeout: timeout);
    }
    if (repo is FirestoreRepository) {
      return _firestoreVerifyPendingContactWrites(repo, msgId: msgId, timeout: timeout);
    }
    return false;
  }
}

/// Provider for contact form writes backed by [repositoryProvider].
final contactSubmitServiceProvider = Provider<ContactSubmitService>(
  (ref) => RepositoryContactSubmitService(ref.watch(repositoryProvider)),
);
