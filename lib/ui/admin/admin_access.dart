import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../data/admin_repository.dart';
import '../../data/content_repository.dart';
import '../../data/error_reporting.dart';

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
  final expiresAt = parseAdminExpiresAt(data['expiresAt']);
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
  Future<bool> _guardAdminWrite(
    String uid, {
    required Iterable<String>? knownOwnerUids,
    Map<String, dynamic>? patch,
    bool delete = false,
  }) async {
    if (knownOwnerUids == null || knownOwnerUids.isEmpty) return false;
    final targetPath = 'admins/$uid';
    final paths = {targetPath, for (final id in knownOwnerUids) 'admins/$id'}.toList();
    void check(Map<String, Map<String, dynamic>?> current) {
      if (!delete && this is AdminRepository && current[targetPath] == null) {
        throw StaleDocumentException(targetPath);
      }
      if (wouldLeaveZeroActiveOwners(current, targetPath: targetPath, patch: patch, delete: delete, nowUtc: DateTime.now().toUtc())) {
        throw const LastOwnerException();
      }
    }
    if (this is AdminRepository) {
      if (delete) {
        await (this as AdminRepository).removeAdminGuarded(uid, knownOwnerUids: knownOwnerUids);
      } else {
        await saveDocsFresh(paths, (current) {
          check(current);
          return {targetPath: patch!};
        });
      }
      return true;
    }
    if (knownOwnerUids.contains(uid)) {
      final docs = await Future.wait([for (final p in paths) watchDoc(p).first]);
      check({for (var i = 0; i < paths.length; i++) paths[i]: docs[i]?.data});
    }
    return false;
  }

  /// Creates `admins/{uid}` without overwriting an existing doc on [AdminRepository].
  Future<void> addAdminGuarded(String uid, {required String email, required String role}) async {
    final trimmedEmail = email.trim();
    if (this is AdminRepository) {
      final targetPath = 'admins/$uid';
      await saveDocsFresh([targetPath], (current) {
        if (current[targetPath] != null) throw const AdminUidExistsException();
        return {targetPath: {'email': trimmedEmail, 'role': role}};
      });
      return;
    }
    await setAdmin(uid, email: trimmedEmail, role: role);
  }

  /// Removes `admins/{uid}` only if at least one active owner remains.
  Future<void> removeAdminGuarded(String uid, {Iterable<String>? knownOwnerUids}) async {
    if (await _guardAdminWrite(uid, knownOwnerUids: knownOwnerUids, delete: true)) return;
    await removeAdmin(uid);
  }

  Future<void> setAdminStatus(
    String uid, {
    bool? active,
    DateTime? expiresAt,
    bool clearExpiresAt = false,
    Iterable<String>? knownOwnerUids,
  }) async {
    final patch = <String, dynamic>{
      'active': ?active,
      if (clearExpiresAt) 'expiresAt': null else 'expiresAt': ?expiresAt,
    };
    if (patch.isEmpty) return;
    final mayDisable = active == false || (expiresAt != null && !clearExpiresAt);
    if (mayDisable && await _guardAdminWrite(uid, knownOwnerUids: knownOwnerUids, patch: patch)) return;
    if (this is AdminRepository) return saveDoc('admins/$uid', patch);
    await update('admins', uid, patch);
  }

  Future<void> setAdminRole(AdminDoc a, String role, {Iterable<String>? knownOwnerUids}) async {
    final email = '${a.data['email'] ?? ''}'.trim();
    if (role != AdminRoles.owner &&
        await _guardAdminWrite(a.id, knownOwnerUids: knownOwnerUids, patch: {'email': email, 'role': role})) {
      return;
    }
    if (role == AdminRoles.owner && a.expiresAt != null && this is AdminRepository) {
      return saveDoc('admins/${a.id}', {'email': email, 'role': role, 'expiresAt': null});
    }
    await setAdmin(a.id, email: email, role: role);
    if (role == AdminRoles.owner && a.expiresAt != null) await setAdminStatus(a.id, clearExpiresAt: true);
  }
}

/// True when [error] indicates a Firestore/Auth permission or authentication
/// failure where cached credentials or access must not be trusted blindly.
bool isAdminAuthError(Object? error) {
  if (error is! FirebaseException) return false;
  return error.code == 'permission-denied' || error.code == 'unauthenticated';
}

/// Default per-candidate timeout when configuring Firebase Auth web persistence.
const Duration defaultAuthPersistenceTimeout = Duration(seconds: 5);

/// Sets Firebase Auth persistence with safe fallback order:
/// - shared PC (`rememberMe == false`): `SESSION` -> `NONE` (never `LOCAL`).
/// - personal device (`rememberMe == true`): `LOCAL` -> `SESSION`.
///
/// Each candidate attempt is bounded by [timeout] so a stalled browser storage
/// backend falls back promptly instead of holding the login action guard.
Future<Persistence> setSafeAuthPersistence(
  Future<void> Function(Persistence persistence) setter, {
  required bool rememberMe,
  Duration timeout = defaultAuthPersistenceTimeout,
  void Function(Object error, StackTrace stack, String source)? onError,
}) async {
  final candidates = rememberMe
      ? const [Persistence.LOCAL, Persistence.SESSION]
      : const [Persistence.SESSION, Persistence.NONE];
  Object? lastError;
  StackTrace? lastStack;
  for (final persistence in candidates) {
    try {
      await setter(persistence).timeout(timeout);
      return persistence;
    } catch (e, st) {
      lastError = e;
      lastStack = st;
      onError?.call(e, st, 'set_persistence_${persistence.name.toLowerCase()}');
    }
  }
  Error.throwWithStackTrace(lastError!, lastStack!);
}

extension AdminRepositoryAccessExt on AdminRepository {
  Future<void> signInWithPersistence(
    String email,
    String password, {
    bool rememberMe = false,
    Duration persistenceTimeout = defaultAuthPersistenceTimeout,
  }) async {
    if (kIsWeb) {
      await setSafeAuthPersistence(
        auth.setPersistence,
        rememberMe: rememberMe,
        timeout: persistenceTimeout,
        onError: (e, st, source) => ErrorReporting.capture(e, st, section: 'admin_auth', source: source),
      );
    }
    await signIn(email, password);
  }

  /// Authoritative server access check for `admins/{uid}` (`role`, `active`,
  /// `expiresAt`). Awaits the auth ID token first, then retries transient
  /// errors 2x with short backoff before propagating so the UI can offer retry.
  ///
  /// When [forceRefreshToken] is true (e.g. manual Retry) or an attempt fails
  /// with `permission-denied`/`unauthenticated`, the next attempt forces an ID
  /// token refresh (`getIdToken(true)`) so stale credentials recover cleanly.
  Future<AdminAccess> adminAccess(String uid, {bool forceRefreshToken = false}) async {
    const retryDelays = [Duration(milliseconds: 400), Duration(milliseconds: 800)];
    var tokenReady = false;
    var refreshToken = forceRefreshToken;
    for (var attempt = 0; ; attempt++) {
      try {
        if (!tokenReady) {
          await auth.currentUser?.getIdToken(refreshToken).timeout(const Duration(seconds: 15));
          tokenReady = true;
        }
        final d = await db
            .doc('admins/$uid')
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 15));
        if (!d.exists) return const AdminAccess(status: AdminAccountStatus.none);
        return evaluateAdminAccess(normalizeDoc(d.data()), DateTime.now().toUtc());
      } catch (e) {
        if (attempt >= retryDelays.length) rethrow;
        if (isAdminAuthError(e)) {
          tokenReady = false;
          refreshToken = true;
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }

  /// Live authoritative access stream of [uid]. Awaits the auth ID token first,
  /// retries transient initial errors 2x with short backoff (force-refreshing
  /// the ID token after `permission-denied`/`unauthenticated` or when
  /// [forceRefreshToken] is true), and skips cached snapshots until the first
  /// server-confirmed snapshot arrives so a cold or stale cache never grants
  /// access or flashes "not admin".
  Stream<AdminAccess> accessChanges(String uid, {bool forceRefreshToken = false}) =>
      _AdminAccessWatcher(
        this,
        uid,
        forceRefreshToken: forceRefreshToken,
      ).stream;
}

/// Proactively refreshes the signed-in admin's Firebase Auth ID token on
/// tab focus / visibility resume and periodically before Firebase's 60-minute
/// expiry so idle or backgrounded `/admin` sessions do not hit stale-token
/// `permission-denied` / `unauthenticated` errors.
class AdminTokenRefresher {
  static const defaultRefreshInterval = Duration(minutes: 45);
  static const defaultMinResumeInterval = Duration(minutes: 5);
  static const defaultErrorCooldown = Duration(seconds: 60);
  static const defaultMaxErrorBackoff = Duration(minutes: 5);
  static const defaultTimeout = Duration(seconds: 15);

  final Future<void> Function() refreshToken;
  final DateTime Function() _now;
  final Duration refreshInterval;
  final Duration minResumeInterval;
  final Duration errorCooldown;
  final Duration maxErrorBackoff;

  DateTime _lastRefreshAt;
  DateTime? _lastErrorAt;
  int _consecutiveFailures = 0;
  Timer? _timer;
  bool _started = false;
  bool _inFlight = false;
  bool _disposed = false;

  AdminTokenRefresher({
    required this.refreshToken,
    DateTime Function()? now,
    this.refreshInterval = defaultRefreshInterval,
    this.minResumeInterval = defaultMinResumeInterval,
    this.errorCooldown = defaultErrorCooldown,
    this.maxErrorBackoff = defaultMaxErrorBackoff,
  })  : _now = now ?? DateTime.now,
        _lastRefreshAt = (now ?? DateTime.now)();

  void start() {
    if (_disposed || _started) return;
    _started = true;
    _lastRefreshAt = _now();
    _consecutiveFailures = 0;
    _scheduleNext(refreshInterval);
  }

  /// Triggers a silent refresh when returning to the tab/app if enough time
  /// has passed since the last successful refresh (and outside error backoff).
  void onResume() {
    if (_disposed || !_started || _inFlight) return;
    final now = _now();
    final sinceRefresh = now.difference(_lastRefreshAt);
    if (!sinceRefresh.isNegative && sinceRefresh < minResumeInterval) return;
    final lastErr = _lastErrorAt;
    if (lastErr != null) {
      final sinceErr = now.difference(lastErr);
      if (!sinceErr.isNegative && sinceErr < errorCooldown) return;
    }
    unawaited(_refresh());
  }

  Duration _retryDelayForFailure(int failures) {
    if (errorCooldown <= Duration.zero) return Duration.zero;
    final cap = maxErrorBackoff < errorCooldown ? errorCooldown : maxErrorBackoff;
    var delay = errorCooldown;
    for (var i = 1; i < failures && delay < cap; i++) {
      final doubled = delay * 2;
      delay = doubled > cap ? cap : doubled;
    }
    return delay;
  }

  void _scheduleNext(Duration delay) {
    _timer?.cancel();
    if (_disposed || !_started) return;
    _timer = Timer(delay, () {
      if (!_disposed && _started) unawaited(_refresh());
    });
  }

  Future<void> _refresh() async {
    if (_disposed || _inFlight) return;
    _inFlight = true;
    try {
      await refreshToken();
      if (!_disposed) {
        _lastRefreshAt = _now();
        _lastErrorAt = null;
        _consecutiveFailures = 0;
        _scheduleNext(refreshInterval);
      }
    } catch (_) {
      if (!_disposed) {
        _lastErrorAt = _now();
        _consecutiveFailures++;
        _scheduleNext(_retryDelayForFailure(_consecutiveFailures));
      }
    } finally {
      _inFlight = false;
    }
  }

  void dispose() {
    _disposed = true;
    _started = false;
    _timer?.cancel();
    _timer = null;
  }
}

class _AdminAccessWatcher {
  static const _retryDelays = [Duration(milliseconds: 400), Duration(milliseconds: 800)];
  static const _timeout = Duration(seconds: 15);
  static const _postSnapshotMaxAuthRetries = 1;

  final AdminRepository _repo;
  final String _uid;
  late final StreamController<AdminAccess> _controller;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  Timer? _retryTimer;
  Timer? _initialTimeout;
  bool _cancelled = false;
  bool _tokenReady = false;
  bool _refreshToken;
  bool _hasServerSnapshot = false;
  int _attempt = 0;
  int _postSnapshotAuthRetries = 0;
  Object? _postSnapshotAuthError;
  StackTrace? _postSnapshotAuthStackTrace;

  _AdminAccessWatcher(this._repo, this._uid, {required bool forceRefreshToken})
      : _refreshToken = forceRefreshToken {
    _controller = StreamController<AdminAccess>(
      onListen: _start,
      onCancel: () {
        _cancelled = true;
        _cleanup();
      },
    );
  }

  Stream<AdminAccess> get stream => _controller.stream;

  bool get _closed => _cancelled || _controller.isClosed;

  void _cleanup() {
    _sub?.cancel();
    _sub = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _initialTimeout?.cancel();
    _initialTimeout = null;
  }

  void _handleInitialError(Object err, StackTrace st) {
    if (_closed) return;
    _cleanup();
    if (isAdminAuthError(err)) {
      _tokenReady = false;
      _refreshToken = true;
    }
    if (_attempt < _retryDelays.length) {
      final delay = _retryDelays[_attempt++];
      _retryTimer = Timer(delay, () {
        if (!_closed) _start();
      });
    } else {
      _controller.addError(err, st);
    }
  }

  void _handleStartTokenError(Object err, StackTrace st) {
    if (_closed) return;
    if (!_hasServerSnapshot) {
      _handleInitialError(err, st);
      return;
    }
    final authErr = _postSnapshotAuthError;
    final authSt = _postSnapshotAuthStackTrace;
    _postSnapshotAuthError = null;
    _postSnapshotAuthStackTrace = null;
    _controller.addError(authErr ?? err, authSt ?? st);
  }

  Future<void> _start() async {
    if (_closed) return;
    try {
      if (!_tokenReady) {
        await _repo.auth.currentUser?.getIdToken(_refreshToken).timeout(_timeout);
        if (_closed) return;
        _tokenReady = true;
        _postSnapshotAuthError = null;
        _postSnapshotAuthStackTrace = null;
      }
    } catch (err, st) {
      _handleStartTokenError(err, st);
      return;
    }

    if (!_hasServerSnapshot) {
      _initialTimeout = Timer(_timeout, () {
        if (!_hasServerSnapshot && !_closed) {
          _handleInitialError(
            TimeoutException('Timed out waiting for server access snapshot'),
            StackTrace.current,
          );
        }
      });
    }

    _sub = _repo.db.doc('admins/$_uid').snapshots(includeMetadataChanges: true).listen(
      _onSnapshot,
      onError: _onError,
    );
  }

  void _onSnapshot(DocumentSnapshot<Map<String, dynamic>> d) {
    if (_closed) return;
    if (!_hasServerSnapshot) {
      if (d.metadata.isFromCache) return;
      _hasServerSnapshot = true;
      _initialTimeout?.cancel();
      _initialTimeout = null;
    } else if (!d.exists && d.metadata.isFromCache) {
      return;
    }
    if (!d.metadata.isFromCache) {
      _postSnapshotAuthRetries = 0;
    }
    _controller.add(
      d.exists
          ? evaluateAdminAccess(normalizeDoc(d.data()), DateTime.now().toUtc())
          : const AdminAccess(status: AdminAccountStatus.none),
    );
  }

  void _onError(Object err, StackTrace st) {
    if (_closed) return;
    if (!_hasServerSnapshot) {
      _handleInitialError(err, st);
      return;
    }
    if (isAdminAuthError(err) && _postSnapshotAuthRetries < _postSnapshotMaxAuthRetries) {
      _postSnapshotAuthRetries++;
      _cleanup();
      _postSnapshotAuthError = err;
      _postSnapshotAuthStackTrace = st;
      _tokenReady = false;
      _refreshToken = true;
      unawaited(_start());
      return;
    }
    _controller.addError(err, st);
  }
}
