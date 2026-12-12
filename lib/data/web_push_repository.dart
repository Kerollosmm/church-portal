import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../core/push_env.dart';
import '../domain/push.dart';
import '../domain/reminders.dart';
import '../firebase_options.dart';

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

  /// Returns a shared repository coordinated for [env] so [AppShell] and
  /// [NotificationsPage] serialize flushes and localStorage writes safely.
  static WebPushRepository sharedFor(PushEnv env) {
    final existing = _sharedInstance;
    if (existing != null && !existing._disposed && identical(_sharedEnv, env)) {
      return existing;
    }
    final created = WebPushRepository(pushEnv: env);
    _sharedInstance = created;
    _sharedEnv = env;
    return created;
  }

  /// Optional debug batch writer hook for tests.
  @visibleForTesting
  static BatchWriterFn? debugBatchWriter;

  static const String _legacyTestPushTopicStorageKey = 'church_portal_test_push_topic';

  final PushEnv pushEnv;
  final BatchWriterFn? _batchWriter;
  final Future<DateTime> Function()? _fetchServerDate;
  final http.Client? _httpClient;
  final String _workerUrl;
  final bool enableRetryTimer;
  final Duration retryBaseDelay;
  final Duration httpRetryDelay;

  Timer? _debounceTimer;
  Timer? _retryTimer;
  Future<bool>? _currentFlush;
  int _retryAttempts = 0;
  bool _disposed = false;

  String? _syncedToken;
  List<String> _syncedWant = const [];
  List<String> _syncedRem = const [];
  bool _pendingSync = false;
  String? _lastSyncedAt;
  String? _lastTokenRefreshCheck;

  // Stored preferences for sync calculation
  PushPrefs? _lastPrefs;
  List<Reminder> _lastReminders = const [];

  WebPushRepository({
    PushEnv? pushEnv,
    FirebaseFirestore? firestore,
    BatchWriterFn? batchWriter,
    this._fetchServerDate,
    this._httpClient,
    String? workerUrl,
    this.enableRetryTimer = kIsWeb,
    this.retryBaseDelay = const Duration(seconds: 15),
    this.httpRetryDelay = const Duration(milliseconds: 500),
  })  : pushEnv = pushEnv ?? const PlatformPushEnv(),
        _batchWriter = batchWriter ?? debugBatchWriter,
        _workerUrl = (workerUrl ?? AppConfig.resolvedPushQueueWorkerUrl).trim() {
    _loadState();
  }

  @visibleForTesting
  int get pendingRetryAttempts => _retryAttempts;

  /// Whether this repository has a configured Worker endpoint or test batch writer.
  bool get canWriteInEnvironment => kIsWeb || _batchWriter != null || _workerUrl.isNotEmpty;

  bool get isSupported => pushEnv.isSupported;
  String get permission => pushEnv.permission;
  String? get syncedToken => _syncedToken;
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
    final token = await pushEnv.enableAndGetToken(
      vapidKey: vapidKey,
      firebaseConfig: cfg,
    );
    if (token != null && token.isNotEmpty) {
      _syncedToken = token;
      _pendingSync = true;
      _saveState();
      return token;
    }
    return null;
  }

  /// Update preferences and schedule debounced sync.
  Future<bool> syncPreferences({
    required PushPrefs prefs,
    required List<Reminder> reminders,
    bool immediate = false,
  }) async {
    _lastPrefs = prefs;
    _lastReminders = List.from(reminders);

    if (_syncedToken == null) {
      return prefs.types.isEmpty;
    }

    final plan = computeWebTopicSync(
      prefs: prefs,
      currentReminders: reminders,
      previousRemTopics: _syncedRem.toSet(),
      now: DateTime.now().toUtc(),
      previousSyncedToken: null,
      currentToken: _syncedToken!,
    );

    final remList = plan.rem.split(',').where((s) => s.isNotEmpty).toList();
    // If already in sync and not pending, skip
    final wantEqual = plan.want.length == _syncedWant.length &&
        plan.want.toSet().containsAll(_syncedWant);
    final remEqual = remList.length == _syncedRem.length &&
        remList.toSet().containsAll(_syncedRem);
    if (wantEqual && remEqual && !_pendingSync) {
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

  Future<bool> _executeFlush() async {
    if (_syncedToken == null || _lastPrefs == null) {
      return false;
    }

    final plan = computeWebTopicSync(
      prefs: _lastPrefs!,
      currentReminders: _lastReminders,
      previousRemTopics: _syncedRem.toSet(),
      now: DateTime.now().toUtc(),
      previousSyncedToken: null,
      currentToken: _syncedToken!,
    );

    final remList = plan.rem.split(',').where((s) => s.isNotEmpty).toList();
    final wantEqual = plan.want.length == _syncedWant.length &&
        plan.want.toSet().containsAll(_syncedWant);
    final remEqual = remList.length == _syncedRem.length &&
        remList.toSet().containsAll(_syncedRem);
    if (wantEqual && remEqual && !_pendingSync) {
      return true;
    }

    final success = await _executeRetryWrite(
      token: _syncedToken!,
      prevToken: null,
      want: plan.want,
      rem: plan.rem,
      drop: plan.drop,
    );

    if (success) {
      _syncedWant = plan.want;
      _syncedRem = plan.rem.split(',').where((s) => s.isNotEmpty).toList();
      _pendingSync = false;
      _lastSyncedAt = DateTime.now().toUtc().toIso8601String();
      _saveState();
      return true;
    } else {
      _pendingSync = true;
      _saveState();
      return false;
    }
  }

  /// Checks token refresh on push surface (at most once every 7 days).
  Future<void> maybeRefreshTokenOnPushSurface({
    required String vapidKey,
    Map<String, dynamic>? firebaseConfig,
  }) async {
    if (_syncedToken == null || permission != 'granted') return;

    final now = DateTime.now().toUtc();
    if (_lastTokenRefreshCheck != null) {
      final last = DateTime.tryParse(_lastTokenRefreshCheck!);
      if (last != null && now.difference(last) < const Duration(days: 7)) {
        return;
      }
    }

    _lastTokenRefreshCheck = now.toIso8601String();
    _saveState();

    final cfg = firebaseConfig ?? defaultWebFirebaseConfig();
    final freshToken = await pushEnv.getWebToken(
      vapidKey: vapidKey,
      firebaseConfig: cfg,
    );

    if (freshToken != null && freshToken.isNotEmpty && freshToken != _syncedToken) {
      final oldToken = _syncedToken;
      _syncedToken = freshToken;
      _pendingSync = true;
      _saveState();

      if (_lastPrefs != null) {
        final plan = computeWebTopicSync(
          prefs: _lastPrefs!,
          currentReminders: _lastReminders,
          previousRemTopics: _syncedRem.toSet(),
          now: DateTime.now().toUtc(),
          previousSyncedToken: oldToken,
          currentToken: freshToken,
        );

        final success = await _executeRetryWrite(
          token: freshToken,
          prevToken: oldToken,
          want: plan.want,
          rem: plan.rem,
          drop: plan.drop,
        );

        if (success) {
          _syncedWant = plan.want;
          _syncedRem = plan.rem.split(',').where((s) => s.isNotEmpty).toList();
          _pendingSync = false;
          _lastSyncedAt = DateTime.now().toUtc().toIso8601String();
          _saveState();
        }
      }
    }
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
      await _executeRetryWrite(
        token: oldToken,
        prevToken: null,
        want: const [],
        rem: '',
        drop: heldRem.join(','),
      );

      final cfg = firebaseConfig ?? defaultWebFirebaseConfig();
      await pushEnv.deleteWebToken(firebaseConfig: cfg);
    }

    _syncedToken = null;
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
    return DateTime.now().toUtc();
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

    final qid = 'q${DateTime.now().millisecondsSinceEpoch}${math.Random().nextInt(999999).toString().padLeft(6, '0')}';

    final queueData = <String, dynamic>{
      ...payload,
      'createdAt': FieldValue.serverTimestamp(),
    };

    // Attempt 1: Normal path with local UTC day and increment(1)
    final localUtc = DateTime.now().toUtc();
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
    if (_batchWriter != null) {
      await _batchWriter(qid, queueData, rateData, isSetCount1: isSetCount1);
      return;
    }

    final payload = <String, dynamic>{
      'token': queueData['token'],
      if (queueData['prevToken'] is String && (queueData['prevToken'] as String).isNotEmpty)
        'prevToken': queueData['prevToken'],
      'want': queueData['want'],
      if (queueData['rem'] is String) 'rem': queueData['rem'],
      if (queueData['drop'] is String) 'drop': queueData['drop'],
    };
    await _postToWorker(payload);
  }

  Future<void> _postToWorker(Map<String, dynamic> payload) async {
    if (_workerUrl.isEmpty) {
      throw UnsupportedError('PUSH_QUEUE_WORKER_URL is not configured');
    }
    final uri = Uri.tryParse(_workerUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw UnsupportedError('Invalid PUSH_QUEUE_WORKER_URL');
    }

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
      if (res.statusCode == 400 || res.statusCode == 403 || res.statusCode == 405 || res.statusCode == 413) {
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
      pushEnv.showSwTestNotification(title: title, body: body, link: link);

  Future<List<WebInboxItem>> getInbox() => pushEnv.readInbox();

  Future<bool> clearInbox() => pushEnv.clearInbox();

  Future<bool> setQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) =>
      pushEnv.syncQuietHours(
        enabled: enabled,
        start: start,
        end: end,
        remindersRespectQuietHours: remindersRespectQuietHours,
      );

  /// Cancels any active debounce or retry timers owned by this repository.
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _retryTimer?.cancel();
  }
}
