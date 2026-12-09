import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../domain/assistant_conversation.dart';

/// Typed exception carrying HTTP status and sanitized Worker error code so
/// non-200 classification never loses status on large error bodies (#123).
class AssistantWorkerException implements Exception {
  final int statusCode;
  final String code;
  const AssistantWorkerException(this.statusCode, [this.code = '']);

  @override
  String toString() => 'assistant worker $statusCode${code.isEmpty ? '' : ' $code'}';
}

typedef AssistantTokenProvider = Future<String?> Function({bool forceRefresh});

Future<String?> _defaultFirebaseIdTokenProvider({bool forceRefresh = false}) async {
  final auth = FirebaseAuth.instance;
  final user = auth.currentUser ?? (await auth.signInAnonymously()).user;
  return user?.getIdToken(forceRefresh);
}

/// Android (and other non-web) assistant. The sideloaded release APK cannot
/// get a Play Integrity token, so the question goes to the Cloudflare Worker
/// (`POST /assistant`) authenticated with a Firebase Auth ID token
/// (anonymous sign-in when no user is signed in). The Worker enforces the
/// Gemini model allowlist, server-side church system prompt, and per-uid
/// rate limits. The page still runs [AssistantConversation], so the
/// per-device Cairo-day limit and per-minute limit are checked first.
class WorkerAssistantModel implements AssistantModel {
  final AssistantTokenProvider _tokenProvider;
  final String? endpointUrl;

  const WorkerAssistantModel({
    AssistantTokenProvider? tokenProvider,
    this.endpointUrl,
  }) : _tokenProvider = tokenProvider ?? _defaultFirebaseIdTokenProvider;

  @override
  Future<void> warmUp() async {
    try {
      await _tokenProvider(forceRefresh: false).timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('Assistant: Worker auth warm-up failed: $e');
    }
  }

  @override
  Future<void> refreshToken() async {
    try {
      await _tokenProvider(forceRefresh: true).timeout(const Duration(seconds: 15));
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
    final url = (endpointUrl ?? AppConfig.assistantWorkerUrl).trim();
    if (url.isEmpty) throw StateError('ASSISTANT_WORKER_URL is not set');
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      return left.isNegative ? Duration.zero : left;
    }

    final payloadBytes = utf8.encode(jsonEncode({
      'history': [
        for (final t in history) {'user': t.user, 'text': t.text},
      ],
      'prompt': prompt,
    }));

    for (var attempt = 0; attempt < 2; attempt++) {
      final idToken = (await _tokenProvider(forceRefresh: attempt > 0).timeout(remaining()))?.trim() ?? '';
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
        if (res.statusCode == 401 && attempt == 0) {
          await readWorkerErrorSnippet(res, timeout: remaining());
          continue;
        }
        if (res.statusCode != 200) {
          final snippet = await readWorkerErrorSnippet(res, timeout: remaining());
          final code = _workerErrorCode(snippet);
          debugPrint('Assistant worker HTTP ${res.statusCode}${code.isEmpty ? '' : ' $code'}');
          throw AssistantWorkerException(res.statusCode, code);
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

AssistantModel createAssistantModel() => const WorkerAssistantModel();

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
