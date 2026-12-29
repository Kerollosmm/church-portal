import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../core/push_env.dart';
import '../core/web_push_bridge.dart';
import '../domain/push.dart';
import '../domain/reminders.dart';
import '../firebase_options.dart';

export '../core/web_push_bridge.dart' show PlatformWebPushBridge, WebPushBridge, webPushBridgeProvider;

typedef BatchWriterFn = Future<void> Function(
  String qid,
  Map<String, dynamic> queueData,
  Map<String, dynamic> rateData, {
  bool isSetCount1,
});

/// Computes the per-token daily throttle document ID (`<YYYYMMDD>_<sha256(token)>`)
/// matching `pushTokenRateId` in `firestore.rules`.
String pushTokenRateDocId(int dayInt, String token) {
  final digest = sha256.convert(utf8.encode(token)).toString();
  return '${dayInt}_$digest';
}

/// Default web Firebase configuration extracted from DefaultFirebaseOptions.web.
Map<String, dynamic> defaultWebFirebaseConfig() {
  const o = DefaultFirebaseOptions.web;
  return {
    'apiKey': o.apiKey,
    'appId': o.appId,
    'messagingSenderId': o.messagingSenderId,
    'projectId': o.projectId,
    'authDomain': o.authDomain,
    'storageBucket': o.storageBucket,
  };
}

/// Parses an RFC 1123 HTTP Date header into a UTC DateTime.
DateTime? parseHttpDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    const months = {
      'Jan': 1,
      'Feb': 2,
      'Mar': 3,
      'Apr': 4,
      'May': 5,
      'Jun': 6,
      'Jul': 7,
      'Aug': 8,
      'Sep': 9,
      'Oct': 10,
      'Nov': 11,
      'Dec': 12,
    };
    final match = RegExp(
      r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})',
    ).firstMatch(raw);
    if (match != null) {
      final day = int.parse(match.group(1)!);
      final month = months[match.group(2)!] ?? 1;
      final year = int.parse(match.group(3)!);
      final hour = int.parse(match.group(4)!);
      final min = int.parse(match.group(5)!);
      final sec = int.parse(match.group(6)!);
      return DateTime.utc(year, month, day, hour, min, sec);
    }
  } catch (_) {}
  return null;
}

/// Repository responsible for Web Push subscriptions, synchronization with Firestore
/// push_queue & meta/push_rate, local state persistence, and deterministic retry.
class WebPushRepository {
  static const String storageKey = webPushStorageKey;
  static const int maxRetryAttempts = 3;

  static WebPushRepository? _sharedInstance;
  static PushEnv? _sharedEnv;
  static WebPushBridge? _sharedBridge;

  /// Returns a shared repository coordinated for [env] so [AppShell] and
  /// [NotificationsPage] serialize flushes and localStorage writes safely.
  static WebPushRepository sharedFor(
    PushEnv env, {
    WebPushBridge? bridge,
    DateTime Function()? now,
  }) {
    final resolvedBridge = bridge ?? const PlatformWebPushBridge();
    final existing = _sharedInstance;
    if (existing != null &&
        !existing._disposed &&
        identical(_sharedEnv, env) &&
        identical(_sharedBridge, resolvedBridge)) {
      if (now != null) existing._now = now;
      return existing;
    }
    final created = WebPushRepository(pushEnv: env, bridge: resolvedBridge, now: now);
    _sharedInstance = created;
    _sharedEnv = env;
    _sharedBridge = resolvedBridge;
    return created;
  }

  /// Optional debug batch writer hook for tests.
  @visibleForTesting
  static BatchWriterFn? debugBatchWriter;

  static const String _legacyTestPushTopicStorageKey = 'church_portal_test_push_topic';

  final PushEnv pushEnv;
  final WebPushBridge bridge;
  final BatchWriterFn? _batchWriter;
  final Future<DateTime> Function()? _fetchServerDate;
  final http.Client? _httpClient;
  final String _workerUrl;
  final bool enableRetryTimer;
  final Duration retryBaseDelay;
  final Duration httpRetryDelay;
  DateTime Function() _now;

  Timer? _debounceTimer;
  Timer? _retryTimer;
  Future<bool>? _currentFlush;
  int _retryAttempts = 0;
  bool _disposed = false;

  String? _syncedToken;
  String? _pendingPrevToken;
  List<String> _syncedWant = const [];
  List<String> _syncedRem = const [];
  bool _pendingSync = false;
  String? _lastSyncedAt;
  String? _lastTokenRefreshCheck;

  // Stored preferences for sync calculation
  PushPrefs? _lastPrefs;
  List<Reminder> _lastReminders = const [];
  int _prefsVersion = 0;

  WebPushRepository({
    PushEnv? pushEnv,
    WebPushBridge? bridge,
    FirebaseFirestore? firestore,
    BatchWriterFn? batchWriter,
    this._fetchServerDate,
    this._httpClient,
    String? workerUrl,
    DateTime Function()? now,
    this.enableRetryTimer = kIsWeb,
    this.retryBaseDelay = const Duration(seconds: 15),
    this.httpRetryDelay = const Duration(milliseconds: 500),
  })  : pushEnv = pushEnv ?? const PlatformPushEnv(),
        bridge = bridge ?? const PlatformWebPushBridge(),
        _batchWriter = batchWriter ?? debugBatchWriter,
        _workerUrl = (workerUrl ?? AppConfig.resolvedPushQueueWorkerUrl).trim(),
        _now = now ?? DateTime.now {
    _loadState();
  }

  @visibleForTesting
  int get pendingRetryAttempts => _retryAttempts;

  /// Whether this repository has a configured Worker endpoint or test batch writer.
  bool get canWriteInEnvironment => _batchWriter != null || _workerUrl.isNotEmpty;

  bool get isSupported => pushEnv.isSupported;
  String get permission => pushEnv.permission;
  String? get syncedToken => _syncedToken;
  @visibleForTesting
  String? get pendingPrevToken => _pendingPrevToken;
  List<String> get syncedWant => List.unmodifiable(_syncedWant);
  List<String> get syncedRem => List.unmodifiable(_syncedRem);
  bool get hasPendingSync => _pendingSync;
  String? get lastSyncedAt => _lastSyncedAt;
  String? get lastTokenRefreshCheck => _lastTokenRefreshCheck;

  void _loadState() {
    _clearLegacyTestTopicStorage();
    try {
      final raw = _readLocalStorage();
      if (raw != null && raw.isNotEmpty) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        _syncedToken = map['syncedToken'] as String?;
        _pendingPrevToken = map['pendingPrevToken'] as String?;
        _syncedWant = (map['syncedWant'] as List?)?.cast<String>() ?? const [];
        _syncedRem = (map['syncedRem'] as List?)?.cast<String>() ?? const [];
        _pendingSync = map['pendingSync'] as bool? ?? false;
        _lastSyncedAt = map['lastSyncedAt'] as String?;
        _lastTokenRefreshCheck = map['lastTokenRefreshCheck'] as String?;
      }
    } catch (_) {}
  }

  void _saveState() {
    try {
      final map = {
        'syncedToken': _syncedToken,
        'pendingPrevToken': _pendingPrevToken,
        'syncedWant': _syncedWant,
        'syncedRem': _syncedRem,
        'pendingSync': _pendingSync,
        'lastSyncedAt': _lastSyncedAt,
        'lastTokenRefreshCheck': _lastTokenRefreshCheck,
      };
      _writeLocalStorage(jsonEncode(map));
    } catch (_) {}
  }

  String? _readLocalStorage() {
    try {
      return pushEnv.readStorage(storageKey);
    } catch (_) {
      return null;
    }
  }

  void _writeLocalStorage(String value) {
    try {
      pushEnv.writeStorage(storageKey, value);
    } catch (_) {}
  }

  void _clearLegacyTestTopicStorage() {
    try {
      final existing = pushEnv.readStorage(_legacyTestPushTopicStorageKey);
      if (existing != null && existing.isNotEmpty) {
        pushEnv.writeStorage(_legacyTestPushTopicStorageKey, '');
      }
    } catch (_) {}
  }

  /// Request permission and initialize web token.
  Future<String?> enable({
    required String vapidKey,
    Map<String, dynamic>? firebaseConfig,
  }) async {
    final cfg = firebaseConfig ?? defaultWebFirebaseConfig();
    final token = await bridge.enableAndGetToken((
      vapidKey: vapidKey,
      firebaseConfig: cfg,
    ));
    if (token != null && token.isNotEmpty) {
      _syncedToken = token;
      _pendingSync = true;
      _saveState();
      return token;
    }
    return null;
  }

  bool _isAlreadySynced(WebTopicPlan plan) {
    if (_pendingSync || _pendingPrevToken != null) return false;
    final remList = plan.rem.split(',').where((s) => s.isNotEmpty).toList();
    final wantEqual = plan.want.length == _syncedWant.length &&
        plan.want.toSet().containsAll(_syncedWant);
    if (!wantEqual) return false;
    return remList.length == _syncedRem.length &&
        remList.toSet().containsAll(_syncedRem);
  }

  /// Update preferences and schedule debounced sync.
  Future<bool> syncPreferences({
    required PushPrefs prefs,
    required List<Reminder> reminders,
    bool immediate = false,
  }) async {
    _lastPrefs = prefs;
    _lastReminders = List.from(reminders);
    _prefsVersion++;

    if (_syncedToken == null) {
      return prefs.types.isEmpty;
    }

    final plan = computeWebTopicSync(
      prefs: prefs,
      currentReminders: reminders,
      previousRemTopics: _syncedRem.toSet(),
      now: _now().toUtc(),
      previousSyncedToken: _pendingPrevToken,
      currentToken: _syncedToken!,
    );

    if (_isAlreadySynced(plan)) {
      return true;
    }

    _pendingSync = true;
    _saveState();
    _retryAttempts = 0;

    _debounceTimer?.cancel();
    _retryTimer?.cancel();
    if (immediate) {
      return await flushPendingSync();
    } else {
      _debounceTimer = Timer(const Duration(seconds: 10), () {
        flushPendingSync();
      });
      return true;
    }
  }

  /// Resumes a persisted pending sync after reload or page re-entry without
  /// prompting for browser permission.
  Future<bool> resumePendingSync({
    required PushPrefs prefs,
    required List<Reminder> reminders,
  }) async {
    if (_currentFlush != null) {
      try {
        await _currentFlush;
      } catch (_) {}
    }
    if (!_pendingSync || _syncedToken == null) {
      return !_pendingSync || _syncedToken == null;
    }
    if (pushEnv.permission != 'granted' && prefs.types.isNotEmpty) {
      return false;
    }
    return syncPreferences(
      prefs: prefs,
      reminders: reminders,
      immediate: true,
    );
  }

  /// Flush pending sync immediately with serialization queue.
  Future<bool> flushPendingSync() async {
    _debounceTimer?.cancel();
    _retryTimer?.cancel();
    final prevFlush = _currentFlush;
    final completer = Completer<bool>();
    _currentFlush = completer.future;

    try {
      if (prevFlush != null) {
        try {
          await prevFlush;
        } catch (_) {}
      }
      final result = await _executeFlush();
      if (result) {
        _retryAttempts = 0;
      } else if (_pendingSync && _syncedToken != null && _lastPrefs != null) {
        _scheduleRetry();
      }
      completer.complete(result);
      return result;
    } catch (e) {
      if (_pendingSync && _syncedToken != null && _lastPrefs != null) {
        _scheduleRetry();
      }
      completer.complete(false);
      return false;
    } finally {
      if (_currentFlush == completer.future) {
        _currentFlush = null;
      }
    }
  }

  void _scheduleRetry() {
    if (!enableRetryTimer || _disposed || !_pendingSync) return;
    if (_retryAttempts >= maxRetryAttempts) return;
    _retryTimer?.cancel();
    final multiplier = 1 << _retryAttempts;
    final maxMs = const Duration(minutes: 4).inMilliseconds;
    final delayMs = math.min(maxMs, retryBaseDelay.inMilliseconds * multiplier);
    _retryAttempts++;
    _retryTimer = Timer(Duration(milliseconds: delayMs), () {
      if (_disposed || !_pendingSync) return;
      unawaited(flushPendingSync());
    });
  }

  void _recordFlushSuccess({
    required String token,
    required String? prevToken,
    required int prefsVersion,
    required WebTopicPlan plan,
  }) {
    if (_syncedToken != token) return;
    _syncedWant = plan.want;
    _syncedRem = plan.rem.split(',').where((s) => s.isNotEmpty).toList();
    if (_pendingPrevToken == prevToken) {
      _pendingPrevToken = null;
    }
    _pendingSync = _pendingPrevToken != null || _prefsVersion != prefsVersion;
    _lastSyncedAt = _now().toUtc().toIso8601String();
    _saveState();
  }

  Future<bool> _executeFlush() async {
    final token = _syncedToken;
    final prefs = _lastPrefs;
    if (token == null || prefs == null) {
      return false;
    }

    final prevToken = _pendingPrevToken;
    final prefsVersion = _prefsVersion;
    final plan = computeWebTopicSync(
      prefs: prefs,
      currentReminders: _lastReminders,
      previousRemTopics: _syncedRem.toSet(),
      now: _now().toUtc(),
      previousSyncedToken: prevToken,
      currentToken: token,
    );

    if (_isAlreadySynced(plan)) {
      return true;
    }

    final success = await _executeRetryWrite(
      token: token,
      prevToken: plan.prevToken,
      want: plan.want,
      rem: plan.rem,
      drop: plan.drop,
    );

    if (success) {
      _recordFlushSuccess(
        token: token,
        prevToken: prevToken,
        prefsVersion: prefsVersion,
        plan: plan,
      );
      return true;
    }
    _pendingSync = true;
    _saveState();
    return false;
  }

  void _applyRefreshFallbackPrefs(
    PushPrefs? prefs,
    List<Reminder>? reminders,
    int prefsVersionBefore,
  ) {
    if (_prefsVersion != prefsVersionBefore) return;
    if (prefs != null && _shouldAcceptFallbackPrefs(prefs)) {
      _lastPrefs = prefs;
    }
    if (reminders != null) {
      _lastReminders = List.from(reminders);
    }
  }

  bool _shouldAcceptFallbackPrefs(PushPrefs prefs) {
    final existing = _lastPrefs;
    if (existing == null) return true;
    return !prefs.updatedAt.isBefore(existing.updatedAt);
  }

  String? _rotatedPrevFor(String currentToken) {
    final prev = _pendingPrevToken;
    if (prev == null || prev.isEmpty) return null;
    return prev == currentToken ? null : prev;
  }

  bool _isTokenRefreshDue(DateTime now) {
    final raw = _lastTokenRefreshCheck;
    if (raw == null) return true;
    final last = DateTime.tryParse(raw);
    return last == null || now.difference(last) >= const Duration(days: 7);
  }

  /// Checks token refresh on push surface (at most once every 7 days).
  Future<void> maybeRefreshTokenOnPushSurface({
    required String vapidKey,
    Map<String, dynamic>? firebaseConfig,
    PushPrefs? prefs,
    List<Reminder>? reminders,
  }) async {
    if (_syncedToken == null || permission != 'granted') return;

    final now = _now().toUtc();
    if (!_isTokenRefreshDue(now)) return;

    _lastTokenRefreshCheck = now.toIso8601String();
    _saveState();

    final prefsVersionBefore = _prefsVersion;
    final cfg = firebaseConfig ?? defaultWebFirebaseConfig();
    final freshToken = await bridge.getWebToken((
      vapidKey: vapidKey,
      firebaseConfig: cfg,
    ));

    if (freshToken == null || freshToken.isEmpty) return;
    final oldToken = _syncedToken;
    if (oldToken == null || freshToken == oldToken) return;

    if (_pendingPrevToken == null && oldToken.isNotEmpty) {
      _pendingPrevToken = oldToken;
    }
    _syncedToken = freshToken;
    _pendingSync = true;
    _saveState();

    _applyRefreshFallbackPrefs(prefs, reminders, prefsVersionBefore);
    if (_lastPrefs == null) return;
    await flushPendingSync();
  }

  /// Unsubscribe all topics, delete web token and clear local state.
  Future<bool> unsubscribeAll({
    Map<String, dynamic>? firebaseConfig,
  }) async {
    _debounceTimer?.cancel();
    if (_currentFlush != null) {
      try {
        await _currentFlush;
      } catch (_) {}
    }
    final oldToken = _syncedToken;
    final heldRem = List<String>.from(_syncedRem);

    if (oldToken != null) {
      final ok = await _executeRetryWrite(
        token: oldToken,
        prevToken: _rotatedPrevFor(oldToken),
        want: const [],
        rem: '',
        drop: heldRem.join(','),
      );
      if (!ok) {
        _pendingSync = true;
        _saveState();
        return false;
      }

      final cfg = firebaseConfig ?? defaultWebFirebaseConfig();
      await bridge.deleteWebToken(firebaseConfig: cfg);
    }

    _syncedToken = null;
    _pendingPrevToken = null;
    _syncedWant = const [];
    _syncedRem = const [];
    _pendingSync = false;
    _lastSyncedAt = null;
    _clearLegacyTestTopicStorage();
    _saveState();
    return true;
  }

  Future<DateTime> _getServerDate() async {
    if (_fetchServerDate != null) {
      return _fetchServerDate();
    }
    try {
      final client = _httpClient ?? http.Client();
      final res = await client.head(
        Uri.parse('/data/today.json'),
        headers: {'cache-control': 'no-store'},
      );
      final dateHdr = res.headers['date'];
      final parsed = parseHttpDate(dateHdr);
      if (parsed != null) return parsed;
    } catch (_) {}
    return _now().toUtc();
  }

  /// Executes the subscription sync write.
  ///
  /// Production web clients POST to the Cloudflare Worker `/push-queue` endpoint
  /// (with one short retry on transient 429/5xx/network errors and fail-fast on
  /// permanent 400/403 rejections). Test harnesses injecting [batchWriter] or
  /// [debugBatchWriter] retain the deterministic 4-step retry sequence.
  Future<bool> _executeRetryWrite({
    required String token,
    required String? prevToken,
    required List<String> want,
    required String rem,
    required String drop,
  }) async {
    final payload = <String, dynamic>{
      'token': token,
      if (prevToken != null && prevToken.isNotEmpty) 'prevToken': prevToken,
      'want': want,
      'rem': rem,
      'drop': drop,
    };

    if (_batchWriter == null) {
      return _postToWorkerWithRetry(payload);
    }

    final qid = 'q${_now().millisecondsSinceEpoch}${math.Random().nextInt(999999).toString().padLeft(6, '0')}';

    final queueData = <String, dynamic>{
      ...payload,
      'createdAt': FieldValue.serverTimestamp(),
    };

    // Attempt 1: Normal path with local UTC day and increment(1)
    final localUtc = _now().toUtc();
    final localDayInt = localUtc.year * 10000 + localUtc.month * 100 + localUtc.day;

    try {
      await _writeBatch(qid, queueData, {
        'day': localDayInt,
        'count': FieldValue.increment(1),
        'lastAt': FieldValue.serverTimestamp(),
        'lastId': qid,
      }, isSetCount1: false);
      return true;
    } on UnsupportedError {
      return false;
    } catch (_) {}

    // First rejection: Sync authoritative server date from HTTP header
    final serverDate = await _getServerDate();
    final serverDayInt = serverDate.year * 10000 + serverDate.month * 100 + serverDate.day;

    // Wait 3.2s + jitter (0-300ms) to clear 3s rate throttle
    final jitter1 = math.Random().nextInt(300);
    await Future.delayed(Duration(milliseconds: 3200 + jitter1));

    // Attempt 2: Synced serverDay with increment(1)
    try {
      await _writeBatch(qid, queueData, {
        'day': serverDayInt,
        'count': FieldValue.increment(1),
        'lastAt': FieldValue.serverTimestamp(),
        'lastId': qid,
      }, isSetCount1: false);
      return true;
    } catch (_) {}

    // Attempt 3: UTC day rollover path (literal count: 1)
    try {
      await _writeBatch(qid, queueData, {
        'day': serverDayInt,
        'count': 1,
        'lastAt': FieldValue.serverTimestamp(),
        'lastId': qid,
      }, isSetCount1: true);
      return true;
    } catch (_) {}

    // Wait 3.5s + jitter
    final jitter2 = math.Random().nextInt(300);
    await Future.delayed(Duration(milliseconds: 3500 + jitter2));

    // Attempt 4: Synced serverDay with increment(1) once more
    try {
      await _writeBatch(qid, queueData, {
        'day': serverDayInt,
        'count': FieldValue.increment(1),
        'lastAt': FieldValue.serverTimestamp(),
        'lastId': qid,
      }, isSetCount1: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _writeBatch(
    String qid,
    Map<String, dynamic> queueData,
    Map<String, dynamic> rateData, {
    required bool isSetCount1,
  }) async {
    await _batchWriter!(qid, queueData, rateData, isSetCount1: isSetCount1);
  }

  Future<bool> _postToWorkerWithRetry(Map<String, dynamic> payload) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _postToWorker(payload);
        return true;
      } on UnsupportedError {
        return false;
      } catch (_) {
        if (attempt == 0 && httpRetryDelay > Duration.zero) {
          await Future.delayed(httpRetryDelay);
        }
      }
    }
    return false;
  }

  static const Set<int> _permanentRejectionStatuses = {400, 403, 405, 413};

  Uri _resolveWorkerUri() {
    if (_workerUrl.isEmpty) {
      throw UnsupportedError('PUSH_QUEUE_WORKER_URL is not configured');
    }
    final uri = Uri.tryParse(_workerUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw UnsupportedError('Invalid PUSH_QUEUE_WORKER_URL');
    }
    return uri;
  }

  Future<void> _postToWorker(Map<String, dynamic> payload) async {
    final uri = _resolveWorkerUri();
    final ownedClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    try {
      final res = await client
          .post(
            uri,
            headers: const {'content-type': 'application/json; charset=utf-8'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode >= 200 && res.statusCode < 300) {
        return;
      }
      if (_permanentRejectionStatuses.contains(res.statusCode)) {
        throw UnsupportedError('Push queue rejected permanently (HTTP ${res.statusCode})');
      }
      throw Exception('Push queue transient failure (HTTP ${res.statusCode})');
    } finally {
      if (ownedClient) {
        client.close();
      }
    }
  }

  Future<bool> showTestNotification({String? title, String? body, String? link}) =>
      bridge.showSwTestNotification((title: title, body: body, link: link));

  Future<List<WebInboxItem>> getInbox() => bridge.readInbox();

  Future<bool> clearInbox() => bridge.clearInbox();

  Future<bool> setQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) =>
      bridge.syncQuietHours(PushPrefs(
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        quietHoursEnabled: enabled,
        quiet: QuietHours(from: start, to: end),
        remindersRespectQuietHours: remindersRespectQuietHours,
      ));

  /// Cancels any active debounce or retry timers owned by this repository.
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _retryTimer?.cancel();
  }
}
