import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../data/admin_repository.dart';
import '../../data/content_repository.dart';

/// Access state of an `admins/{uid}` record evaluated at a point in time.
enum AdminAccountStatus { active, stopped, expired, none }

class AdminAccess {
  final String? role;
  final AdminAccountStatus status;
  final DateTime? expiresAt;

  const AdminAccess({this.role, required this.status, this.expiresAt});

  bool get isAllowed => status == AdminAccountStatus.active && role != null;
}

/// Pure status evaluation for an `admins/{uid}` document at [now].
/// Mirrors `firestore.rules` (`active != false` and absent/future `expiresAt`).
AdminAccess evaluateAdminAccess(Map<String, dynamic>? data, DateTime now) {
  if (data == null) {
    return const AdminAccess(status: AdminAccountStatus.none);
  }
  final role = data['role'] == AdminRoles.owner ? AdminRoles.owner : AdminRoles.editor;
  final active = data['active'] is bool ? data['active'] as bool : true;
  final rawExpires = data['expiresAt'];
  DateTime? expiresAt;
  if (rawExpires is DateTime) {
    expiresAt = rawExpires;
  } else if (rawExpires is Timestamp) {
    expiresAt = rawExpires.toDate().toUtc();
  }
  if (!active) {
    return AdminAccess(role: role, status: AdminAccountStatus.stopped, expiresAt: expiresAt);
  }
  if (expiresAt != null && !now.toUtc().isBefore(expiresAt.toUtc())) {
    return AdminAccess(role: role, status: AdminAccountStatus.expired, expiresAt: expiresAt);
  }
  return AdminAccess(role: role, status: AdminAccountStatus.active, expiresAt: expiresAt);
}

extension AdminDocStatusExt on AdminDoc {
  bool get active => data['active'] is bool ? data['active'] as bool : true;
  DateTime? get expiresAt => data['expiresAt'] is DateTime ? data['expiresAt'] as DateTime : null;
}

extension AdminBackendStatusExt on AdminBackend {
  Future<void> setAdminStatus(
    String uid, {
    bool? active,
    DateTime? expiresAt,
    bool clearExpiresAt = false,
  }) {
    final patch = <String, dynamic>{
      'active': ?active,
      if (clearExpiresAt) 'expiresAt': null else 'expiresAt': ?expiresAt,
    };
    if (patch.isEmpty) return Future.value();
    if (this is AdminRepository) return saveDoc('admins/$uid', patch);
    return update('admins', uid, patch);
  }

  Future<void> setAdminRole(AdminDoc a, String role) async {
    final email = '${a.data['email'] ?? ''}'.trim();
    if (role == AdminRoles.owner && a.expiresAt != null && this is AdminRepository) {
      await saveDoc('admins/${a.id}', {'email': email, 'role': role, 'expiresAt': null});
      return;
    }
    await setAdmin(a.id, email: email, role: role);
    if (role == AdminRoles.owner && a.expiresAt != null) {
      await setAdminStatus(a.id, clearExpiresAt: true);
    }
  }
}

extension AdminRepositoryAccessExt on AdminRepository {
  Future<void> signInWithPersistence(String email, String password, {bool rememberMe = false}) async {
    if (kIsWeb) {
      try {
        await auth.setPersistence(rememberMe ? Persistence.LOCAL : Persistence.SESSION);
      } catch (_) {}
    }
    await signIn(email, password);
  }

  /// Authoritative server access check for `admins/{uid}` (`role`, `active`,
  /// `expiresAt`). Awaits the auth ID token first, then retries transient
  /// errors 2x with short backoff before propagating so the UI can offer retry.
  Future<AdminAccess> adminAccess(String uid) async {
    const retryDelays = [Duration(milliseconds: 400), Duration(milliseconds: 800)];
    var tokenReady = false;
    for (var attempt = 0; ; attempt++) {
      try {
        if (!tokenReady) {
          await auth.currentUser?.getIdToken().timeout(const Duration(seconds: 15));
          tokenReady = true;
        }
        final d = await db
            .doc('admins/$uid')
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 15));
        if (!d.exists) return const AdminAccess(status: AdminAccountStatus.none);
        return evaluateAdminAccess(normalizeDoc(d.data()), DateTime.now().toUtc());
      } catch (_) {
        if (attempt >= retryDelays.length) rethrow;
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }

  /// Live authoritative access stream of [uid]. Awaits the auth ID token first,
  /// retries transient initial errors 2x with short backoff, and skips cached
  /// snapshots until the first server-confirmed snapshot arrives so a cold or
  /// stale cache never grants access or flashes "not admin".
  Stream<AdminAccess> accessChanges(String uid) {
    const retryDelays = [Duration(milliseconds: 400), Duration(milliseconds: 800)];
    late final StreamController<AdminAccess> controller;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? sub;
    Timer? retryTimer;
    Timer? initialTimeout;
    var cancelled = false;
    var tokenReady = false;
    var hasServerSnapshot = false;
    var attempt = 0;

    void cleanup() {
      sub?.cancel();
      sub = null;
      retryTimer?.cancel();
      retryTimer = null;
      initialTimeout?.cancel();
      initialTimeout = null;
    }

    late void Function() start;

    void handleInitialError(Object err, StackTrace st) {
      if (cancelled || controller.isClosed) return;
      cleanup();
      if (attempt < retryDelays.length) {
        final delay = retryDelays[attempt++];
        retryTimer = Timer(delay, () {
          if (!cancelled && !controller.isClosed) start();
        });
      } else {
        controller.addError(err, st);
      }
    }

    start = () async {
      if (cancelled || controller.isClosed) return;
      try {
        if (!tokenReady) {
          await auth.currentUser?.getIdToken().timeout(const Duration(seconds: 15));
          if (cancelled || controller.isClosed) return;
          tokenReady = true;
        }
      } catch (err, st) {
        handleInitialError(err, st);
        return;
      }

      initialTimeout = Timer(const Duration(seconds: 15), () {
        if (!hasServerSnapshot && !cancelled && !controller.isClosed) {
          handleInitialError(
            TimeoutException('Timed out waiting for server access snapshot'),
            StackTrace.current,
          );
        }
      });

      sub = db.doc('admins/$uid').snapshots(includeMetadataChanges: true).listen(
        (d) {
          if (cancelled || controller.isClosed) return;
          if (!hasServerSnapshot) {
            if (d.metadata.isFromCache) return;
            hasServerSnapshot = true;
            initialTimeout?.cancel();
            initialTimeout = null;
          } else if (!d.exists && d.metadata.isFromCache) {
            return;
          }
          controller.add(
            d.exists
                ? evaluateAdminAccess(normalizeDoc(d.data()), DateTime.now().toUtc())
                : const AdminAccess(status: AdminAccountStatus.none),
          );
        },
        onError: (Object err, StackTrace st) {
          if (cancelled || controller.isClosed) return;
          if (!hasServerSnapshot) {
            handleInitialError(err, st);
          } else {
            controller.addError(err, st);
          }
        },
      );
    };

    controller = StreamController<AdminAccess>(
      onListen: start,
      onCancel: () {
        cancelled = true;
        cleanup();
      },
    );
    return controller.stream;
  }
}
