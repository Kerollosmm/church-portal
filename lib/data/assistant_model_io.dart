import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../domain/assistant_conversation.dart';

/// Typed exception carrying HTTP status, sanitized Worker error code, and
/// optional non-PII quota snapshot so non-200 classification never loses
/// status or server quota state on large error bodies (#123, ADR-196).
class AssistantWorkerException implements AssistantStructuredError {
  @override
  final int statusCode;
  @override
  final String code;
  @override
  final ServerQuotaSnapshot? quota;
  final int? retryAfterSeconds;

  const AssistantWorkerException(
    this.statusCode, [
    this.code = '',
    this.quota,
    this.retryAfterSeconds,
  ]);

  @override
  String toString() => 'assistant worker $statusCode${code.isEmpty ? '' : ' $code'}';
}

typedef AssistantTokenProvider = Future<String?> Function({bool forceRefresh});

Future<String?> _defaultFirebaseIdTokenProvider({bool forceRefresh = false}) async {
  final auth = FirebaseAuth.instance;
  final user = auth.currentUser ?? (await auth.signInAnonymously()).user;
  return user?.getIdToken(forceRefresh);
}

/// Parses lightweight non-PII quota headers from a Worker HTTP response.
ServerQuotaSnapshot? parseWorkerQuotaHeaders(HttpHeaders headers) => ServerQuotaSnapshot.tryParseHeaders(
      remaining: headers.value('x-assistant-quota-remaining'),
      limit: headers.value('x-assistant-quota-limit'),
      scope: headers.value('x-assistant-quota-scope'),
      retryAfter: headers.value('retry-after'),
    );

/// Android (and other non-web) assistant. The sideloaded release APK cannot
/// get a Play Integrity token, so the question goes to the Cloudflare Worker
/// (`POST /assistant`) authenticated with a Firebase Auth ID token
/// (anonymous sign-in when no user is signed in). The Worker enforces the
/// Gemini model allowlist, server-side church system prompt, and per-uid
/// rate limits. The page still runs [AssistantConversation], so the
/// per-device Cairo-day limit and per-minute limit are checked first.
class WorkerAssistantModel
    implements AssistantModel, AssistantQuotaAware, AssistantServerGrounded, AssistantAuthHealthAware {
  final AssistantTokenProvider _tokenProvider;
  final String? endpointUrl;
  ServerQuotaSnapshot? _lastServerQuota;
  (Object, StackTrace)? _latchedAuthError;

  WorkerAssistantModel({
    AssistantTokenProvider? tokenProvider,
    this.endpointUrl,
  }) : _tokenProvider = tokenProvider ?? _defaultFirebaseIdTokenProvider;

  @override
  ServerQuotaSnapshot? get lastServerQuota => _lastServerQuota;

  @override
  (Object, StackTrace)? get latchedAuthError => _latchedAuthError;

  void _latchIfAuthDisabled(Object e, StackTrace st) {
    if (_latchedAuthError == null && isAnonymousAuthDisabledError(e)) {
      _latchedAuthError = (e, st);
    }
  }

  Future<String?> _fetchIdToken({required bool forceRefresh, required Duration timeout}) async {
    final latched = _latchedAuthError;
    if (latched != null) Error.throwWithStackTrace(latched.$1, latched.$2);
    try {
      return await _tokenProvider(forceRefresh: forceRefresh).timeout(timeout);
    } catch (e, st) {
      _latchIfAuthDisabled(e, st);
      rethrow;
    }
  }

  @override
  Future<void> warmUp() async {
    if (_latchedAuthError != null) return;
    try {
      await _fetchIdToken(forceRefresh: false, timeout: const Duration(seconds: 15));
    } catch (e) {
      debugPrint('Assistant: Worker auth warm-up failed: $e');
    }
  }

  @override
  Future<void> refreshToken() async {
    if (_latchedAuthError != null) return;
    try {
      await _fetchIdToken(forceRefresh: true, timeout: const Duration(seconds: 15));
    } catch (e) {
      debugPrint('Assistant: Worker auth refresh failed: $e');
    }
  }

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    final latched = _latchedAuthError;
    if (latched != null) Error.throwWithStackTrace(latched.$1, latched.$2);
    final url = (endpointUrl ?? AppConfig.assistantWorkerUrl).trim();
    if (url.isEmpty) throw StateError('ASSISTANT_WORKER_URL is not set');
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      return left.isNegative ? Duration.zero : left;
    }

    final trimmedModel = model.trim();
    final payloadBytes = utf8.encode(jsonEncode({
      if (trimmedModel.isNotEmpty) 'model': trimmedModel,
      'history': [
        for (final t in history) {'user': t.user, 'text': t.text},
      ],
      'prompt': prompt,
    }));

    for (var attempt = 0; attempt < 2; attempt++) {
      final idToken = (await _fetchIdToken(forceRefresh: attempt > 0, timeout: remaining()))?.trim() ?? '';
      if (idToken.isEmpty) {
        throw const AssistantWorkerException(401, 'unauthorized');
      }

      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse(url)).timeout(remaining());
        req.headers.set('content-type', 'application/json; charset=utf-8');
        req.headers.set('authorization', 'Bearer $idToken');
        req.add(payloadBytes);
        final res = await req.close().timeout(remaining());
        final quota = parseWorkerQuotaHeaders(res.headers);
        if (quota != null) _lastServerQuota = quota;
        if (res.statusCode == 401 && attempt == 0) {
          await readWorkerErrorSnippet(res, timeout: remaining());
          continue;
        }
        if (res.statusCode != 200) {
          final snippet = await readWorkerErrorSnippet(res, timeout: remaining());
          final code = _workerErrorCode(snippet);
          final retryAfter = int.tryParse((res.headers.value('retry-after') ?? '').trim());
          debugPrint('Assistant worker HTTP ${res.statusCode}${code.isEmpty ? '' : ' $code'}');
          throw AssistantWorkerException(res.statusCode, code, quota, retryAfter);
        }
        final body = await readBoundedWorkerResponse(res, timeout: remaining());
        final decoded = jsonDecode(body);
        if (decoded is! Map || decoded['text'] is! String) return null;
        return decoded['text'] as String;
      } finally {
        client.close(force: true);
      }
    }
    throw const AssistantWorkerException(401, 'unauthorized');
  }
}

AssistantModel createAssistantModel() => WorkerAssistantModel();

/// Best-effort bounded read of an error response body; falls back to '' on
/// timeout or stream error so the HTTP status code is never masked.
Future<String> readWorkerErrorSnippet(
  Stream<List<int>> stream, {
  required Duration timeout,
  int maxBytes = 8 * 1024,
}) async {
  Future<String> collect() async {
    final bytes = <int>[];
    await for (final chunk in stream) {
      final room = maxBytes - bytes.length;
      if (room <= 0) break;
      bytes.addAll(chunk.length <= room ? chunk : chunk.sublist(0, room));
      if (bytes.length >= maxBytes) break;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  try {
    return await collect().timeout(timeout);
  } catch (_) {
    return '';
  }
}

/// Reads a UTF-8 Worker response stream within [timeout] and [maxBytes]
/// (#123) so stalled connections or unexpected huge bodies cannot hang/OOM.
Future<String> readBoundedWorkerResponse(
  Stream<List<int>> stream, {
  Duration timeout = const Duration(seconds: 45),
  int maxBytes = 256 * 1024,
}) async {
  Future<String> collect() async {
    final bytes = <int>[];
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('assistant worker response_too_large');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  return collect().timeout(timeout);
}

/// Short Worker error code only (`bad_request`, `device_cap`). Never the body.
String _workerErrorCode(String body) {
  try {
    final decoded = jsonDecode(body);
    final code = decoded is Map ? decoded['error'] : null;
    if (code is String && RegExp(r'^[a-z_]{1,40}$').hasMatch(code)) return code;
  } catch (_) {}
  return '';
}
