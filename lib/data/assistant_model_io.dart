import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../domain/assistant_conversation.dart';
import 'assistant_usage_store.dart';

/// Typed exception carrying HTTP status and sanitized Worker error code so
/// non-200 classification never loses status on large error bodies (#123).
class AssistantWorkerException implements Exception {
  final int statusCode;
  final String code;
  const AssistantWorkerException(this.statusCode, [this.code = '']);

  @override
  String toString() => 'assistant worker $statusCode${code.isEmpty ? '' : ' $code'}';
}

/// Android (and other non-web) assistant. The sideloaded release APK cannot
/// get a Play Integrity token, so the question goes to the Cloudflare Worker
/// (`POST /assistant`) which calls the Gemini Developer API. The page still
/// runs [AssistantConversation], so the per-device Cairo-day limit and the
/// per-minute limit are checked before this is called.
class WorkerAssistantModel implements AssistantModel {
  const WorkerAssistantModel();

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    final url = AppConfig.assistantWorkerUrl.trim();
    if (url.isEmpty) throw StateError('ASSISTANT_WORKER_URL is not set');
    final store = await PrefsUsageStore.load();
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      return left.isNegative ? Duration.zero : left;
    }

    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(url)).timeout(remaining());
      req.headers.set('content-type', 'application/json; charset=utf-8');
      req.headers.set('x-church-app', 'church-portal-android');
      req.headers.set('x-church-device', store.deviceId);
      req.add(utf8.encode(jsonEncode({
        'model': model,
        'instruction': instruction,
        'history': [
          for (final t in history) {'user': t.user, 'text': t.text},
        ],
        'prompt': prompt,
      })));
      final res = await req.close().timeout(remaining());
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
