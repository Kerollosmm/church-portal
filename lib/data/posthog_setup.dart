// PostHog product analytics: configured once at start-up (called from
// lib/main.dart), then reached anywhere with `Posthog()` from
// `package:posthog_flutter/posthog_flutter.dart`.
//
// - Android / iOS: set up here. Native auto-init is switched off
//   (`com.posthog.posthog.AUTO_INIT=false` in AndroidManifest.xml / Info.plist).
// - Web: `Posthog().setup()` is a no-op there; web/posthog_init.js initialises
//   posthog-js instead.
// - Never breaks the app: a missing token or a failing SDK only logs.

import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:posthog_flutter/posthog_flutter.dart';

import '../config/app_config.dart';

/// Sets up the PostHog Flutter SDK when a project token is configured.
/// [projectToken] and [host] let tests pass values directly.
Future<void> setupPostHog({
  String projectToken = AppConfig.posthogProjectToken,
  String host = AppConfig.posthogHost,
}) async {
  final token = projectToken.trim();
  if (token.isEmpty) {
    if (kDebugMode) {
      developer.log(
        'POSTHOG_PROJECT_TOKEN variable required by PostHog is missing or un-configured, this causes events to be silently missed. This error stops appearing once POSTHOG_PROJECT_TOKEN is configured',
        name: 'PostHog',
        level: 1000,
      );
    }
    return;
  }
  if (kIsWeb) return; // initialised by web/posthog_init.js

  try {
    final config = PostHogConfig(token);
    final trimmedHost = host.trim();
    if (trimmedHost.isNotEmpty) config.host = trimmedHost;
    config.debug = kDebugMode;
    // Error tracking: uncaught errors reach PostHog from this one setup call
    // (FlutterError.onError, PlatformDispatcher.onError, the setup isolate and
    // native Android / Apple exceptions). Silent Flutter errors stay excluded.
    config.errorTrackingConfig.captureFlutterErrors = true;
    config.errorTrackingConfig.capturePlatformDispatcherErrors = true;
    config.errorTrackingConfig.captureIsolateErrors = true;
    config.errorTrackingConfig.captureNativeExceptions = true;
    config.errorTrackingConfig.captureSilentFlutterErrors = false;
    config.errorTrackingConfig.inAppIncludes.add('package:church_portal');
    // Logs: only lines emitted through [logToPostHog] below are exported. The
    // SDK never autocaptures print / debugPrint / dart:developer output.
    config.logsConfig.serviceName = 'church-portal';
    config.logsConfig.environment = kDebugMode ? 'development' : 'production';
    await Posthog().setup(config);
    logInfoToPostHog('app started', {'platform': defaultTargetPlatform.name});
  } catch (e) {
    debugPrint('PostHog setup failed, running without analytics: $e');
  }
}

/// Ties everything PostHog reports (events and errors) to the signed-in admin.
/// [uid] is the Firebase Auth uid (stable); the email is a person property only.
/// Never throws.
Future<void> identifyPostHogUser(String uid, {String? email}) async {
  if (uid.isEmpty) return;
  try {
    await Posthog().identify(
      userId: uid,
      userProperties: {
        if (email != null && email.isNotEmpty) 'email': email,
        'is_admin_user': true,
      },
    );
  } catch (e) {
    debugPrint('PostHog identify failed: $e');
  }
}

/// Emits one structured log line to PostHog Logs. This is the app's dedicated
/// PostHog logger: the app's other logging (print, debugPrint, Sentry) is not
/// exported. Fire-and-forget, never throws, never awaits the network. Keep
/// [attributes] free of personal data, visitor-typed text and secrets.
/// On web, service name / environment come from `logs:` in web/posthog_init.js.
void logToPostHog(
  PostHogLogSeverity level,
  String message, [
  Map<String, Object>? attributes,
]) {
  try {
    Posthog().captureLog(body: message, level: level, attributes: attributes);
  } catch (e) {
    debugPrint('PostHog log failed: $e');
  }
}

/// [logToPostHog] at info level.
void logInfoToPostHog(String message, [Map<String, Object>? attributes]) =>
    logToPostHog(PostHogLogSeverity.info, message, attributes);

/// Records one product event. Never throws and never awaits the network, so
/// analytics cannot slow or break the action that triggered it. Properties must
/// stay free of personal data and visitor-typed text (the app is privacy-first).
void capturePostHogEvent(String event, [Map<String, Object>? properties]) {
  try {
    Posthog().capture(eventName: event, properties: properties).catchError((Object e) {
      debugPrint('PostHog capture failed: $e');
    });
  } catch (e) {
    debugPrint('PostHog capture failed: $e');
  }
}

/// AI Observability privacy mode for the assistant. `false` (default) sends the
/// visitor's question and the model's reply as `$ai_input` / `$ai_output_choices`.
/// Set to `true` to leave both out (model, provider, tokens, latency, status and
/// trace/session ids are still sent).
/// https://posthog.com/docs/ai-observability/privacy-mode
const bool kPostHogAiPrivacyMode = false;

/// Records one LLM call as an `$ai_generation` event. Never throws and never
/// awaits the network, so a PostHog outage cannot stall or fail the model call.
/// On web the plain capture path is used because `captureAi` sends nothing there.
void capturePostHogAiGeneration({
  required String traceId,
  required String sessionId,
  required String model,
  required String provider,
  required List<Map<String, String>> input,
  String? output,
  int? inputTokens,
  int? outputTokens,
  required double latencySeconds,
  double? temperature,
  int? maxTokens,
  Object? error,
}) {
  try {
    final properties = <String, Object>{
      r'$ai_trace_id': traceId,
      r'$ai_session_id': sessionId,
      r'$ai_span_name': 'assistant_generate',
      r'$ai_model': model,
      r'$ai_provider': provider,
      r'$ai_latency': latencySeconds,
      if (inputTokens != null) r'$ai_input_tokens': inputTokens,
      if (outputTokens != null) r'$ai_output_tokens': outputTokens,
      if (temperature != null) r'$ai_temperature': temperature,
      if (maxTokens != null) r'$ai_max_tokens': maxTokens,
      if (!kPostHogAiPrivacyMode) r'$ai_input': input,
      if (!kPostHogAiPrivacyMode && output != null)
        r'$ai_output_choices': [
          {'role': 'assistant', 'content': output},
        ],
      if (error != null) ...{
        r'$ai_is_error': true,
        r'$ai_error': error.runtimeType.toString(),
      },
    };
    if (kIsWeb) {
      Posthog().capture(eventName: r'$ai_generation', properties: properties).catchError((Object e) {
        debugPrint('PostHog AI capture failed: $e');
      });
    } else {
      Posthog().captureAi(eventName: r'$ai_generation', properties: properties).catchError((Object e) {
        debugPrint('PostHog AI capture failed: $e');
        return null;
      });
    }
  } catch (e) {
    debugPrint('PostHog AI capture failed: $e');
  }
}

/// Clears the identified user on sign-out so the next visitor starts clean.
/// Never throws.
Future<void> resetPostHogUser() async {
  try {
    await Posthog().reset();
  } catch (e) {
    debugPrint('PostHog reset failed: $e');
  }
}
