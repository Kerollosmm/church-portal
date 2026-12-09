import 'dart:math';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';

import '../domain/assistant_conversation.dart';
import 'app_check_providers.dart';
import 'posthog_setup.dart';

/// [AssistantModel] on Firebase AI Logic (Gemini Developer API backend,
/// App Check token attached automatically by the SDK — ADR-029). Stateless:
/// every call sends the system instruction, the kept history and the new
/// question, which is what a chat session sends anyway.
class FirebaseAssistantModel implements AssistantModel {
  const FirebaseAssistantModel();

  /// Mints the App Check token now (reCAPTCHA Enterprise on web can take a
  /// few seconds the first time), so the first question does not race it.
  /// App Check itself is activated here, on the assistant's first use, not at
  /// start-up (ADR-037).
  @override
  Future<void> warmUp() async => _mintToken(forceRefresh: false, label: 'warm-up');

  @override
  Future<void> refreshToken() async => _mintToken(forceRefresh: true, label: 'refresh');

  Future<void> _mintToken({required bool forceRefresh, required String label}) async {
    try {
      if (!await ensureAppCheckActivated()) return;
      await FirebaseAppCheck.instance.getToken(forceRefresh).timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('Assistant: App Check $label failed: $e');
    }
  }

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    // Normally done by warmUp already; a no-op then (shared Future).
    await ensureAppCheckActivated();
    final m = FirebaseAI.googleAI().generativeModel(
      model: model,
      systemInstruction: Content.system(instruction),
      generationConfig: GenerationConfig(
        temperature: 0.2,
        // Room for the (short) answer plus any default thinking tokens.
        maxOutputTokens: 1024,
      ),
    );
    // AI Observability: one `$ai_generation` per call, one trace per question,
    // one session per page load. Capture is fire-and-forget (never awaited).
    final traceId = _aiId('trace');
    final timer = Stopwatch()..start();
    List<Map<String, String>> aiInput() => [
          {'role': 'user', 'content': prompt},
        ];
    try {
      final r = await m
          .generateContent([
            for (final t in history) t.user ? Content.text(t.text) : Content.model([TextPart(t.text)]),
            Content.text(prompt),
          ])
          .timeout(const Duration(seconds: 45));
      final text = r.text;
      capturePostHogAiGeneration(
        traceId: traceId,
        sessionId: _aiSessionId,
        model: model,
        provider: 'gemini',
        input: [
          for (final t in history) {'role': t.user ? 'user' : 'assistant', 'content': t.text},
          ...aiInput(),
        ],
        output: text,
        inputTokens: r.usageMetadata?.promptTokenCount,
        outputTokens: r.usageMetadata?.candidatesTokenCount,
        latencySeconds: timer.elapsedMilliseconds / 1000,
        temperature: 0.2,
        maxTokens: 1024,
      );
      return text;
    } catch (e) {
      capturePostHogAiGeneration(
        traceId: traceId,
        sessionId: _aiSessionId,
        model: model,
        provider: 'gemini',
        input: [
          for (final t in history) {'role': t.user ? 'user' : 'assistant', 'content': t.text},
          ...aiInput(),
        ],
        latencySeconds: timer.elapsedMilliseconds / 1000,
        temperature: 0.2,
        maxTokens: 1024,
        error: e,
      );
      rethrow;
    }
  }
}

final _aiRandom = Random();

String _aiId(String kind) => '$kind-${DateTime.now().millisecondsSinceEpoch}-${_aiRandom.nextInt(1 << 30)}';

/// One id per page load: every question of one visit lands in one AI session.
final String _aiSessionId = _aiId('assistant-session');

/// Web assistant. Android uses [WorkerAssistantModel] via the conditional
/// export in `assistant_backend.dart`.
AssistantModel createAssistantModel() => const FirebaseAssistantModel();
