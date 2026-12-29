import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;

import '../domain/error_privacy.dart';
import '../domain/media.dart' show kDefaultMediaSiteOrigin;

/// App-wide configuration constants.
///
/// Values can be overridden at build time, e.g.
///   flutter build web --release \
///     --dart-define=RECAPTCHA_SITE_KEY=6Lc...your-key
class AppConfig {
  AppConfig._();

  /// Default model of the "Ask the church" assistant (Firebase AI Logic,
  /// Gemini Developer API, free tier on the Spark plan). ADR-029: the
  /// cheapest stable Flash-Lite the Firebase AI Logic model list supports
  /// (Gemma is not offered by the cloud API; Gemini 2.x is shut down or
  /// closed to new projects). Admins can choose another one in /admin →
  /// Assistant (`settings/assistant.model`); this build-time default is the
  /// safe fallback (also used when the chosen model is rejected).
  static const String geminiModel = String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-3.1-flash-lite');

  /// Secondary Gemini model tried once on capacity overload (`429`/`503`/overloaded)
  /// before showing `askErrorOverloaded`, allowlisted on the Android Worker.
  static const String geminiFallbackModel = String.fromEnvironment(
    'GEMINI_FALLBACK_MODEL',
    defaultValue: 'gemini-3.5-flash-lite',
  );

  /// Android assistant endpoint (the Cloudflare Worker). Empty until the owner
  /// sets the repository variable `ASSISTANT_WORKER_URL`. Web does not use it.
  static const String assistantWorkerUrl = String.fromEnvironment('ASSISTANT_WORKER_URL');

  /// Web Push queue endpoint (the Cloudflare Worker `/push-queue`).
  /// Configured via `--dart-define=PUSH_QUEUE_WORKER_URL=...`. If omitted but
  /// `ASSISTANT_WORKER_URL` is set, derives `/push-queue` from the same Worker origin.
  static const String pushQueueWorkerUrl = String.fromEnvironment('PUSH_QUEUE_WORKER_URL');

  static String get resolvedPushQueueWorkerUrl {
    final explicit = pushQueueWorkerUrl.trim();
    if (explicit.isNotEmpty) return explicit;
    final assistant = assistantWorkerUrl.trim();
    if (assistant.isEmpty) return '';
    final uri = Uri.tryParse(assistant);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '';
    return uri.replace(path: '/push-queue', query: null, fragment: null).toString();
  }

  /// reCAPTCHA **Enterprise** SITE key of the web app (Firebase console →
  /// App Check → Apps → Web, provider "reCAPTCHA Enterprise"). CI passes the
  /// repository variable RECAPTCHA_SITE_KEY for live builds. PLACEHOLDER
  /// until set: App Check is enforced for Firebase AI Logic, so the web
  /// assistant only works with this key (or a registered debug token in
  /// debug builds).
  static const String recaptchaSiteKey =
      String.fromEnvironment('RECAPTCHA_SITE_KEY', defaultValue: 'PLACEHOLDER_RECAPTCHA_SITE_KEY');

  /// Optional App Check debug token (register it in Firebase console >
  /// App Check > Manage debug tokens). Used in debug builds, or in any build
  /// when APPCHECK_DEBUG=true. Empty = the SDK generates one and prints it to
  /// the browser console / logcat.
  static const String appCheckDebugToken = String.fromEnvironment('APPCHECK_DEBUG_TOKEN');
  static const bool forceAppCheckDebug = bool.fromEnvironment('APPCHECK_DEBUG');

  static bool get hasRecaptchaKey => isUsableSiteKey(recaptchaSiteKey);

  /// A real key (not empty, not the PLACEHOLDER default).
  static bool isUsableSiteKey(String key) {
    final k = key.trim();
    return k.isNotEmpty && !k.startsWith('PLACEHOLDER');
  }

  /// Centralized origin for resolving site-hosted static assets and data
  /// (`/media/...`, `/data/...`, `/app/android/version.json`) on non-web
  /// platforms (Android/iOS). Defaults to Cloudflare Pages; overridable with
  /// `--dart-define=SITE_ORIGIN=…`.
  static const String siteOrigin =
      String.fromEnvironment('SITE_ORIGIN', defaultValue: kDefaultMediaSiteOrigin);

  /// Alias of [siteOrigin] kept for callers expecting the build-time
  /// `SITE_ORIGIN` constant. Defaults to [kDefaultMediaSiteOrigin]
  /// (`https://maximos-domadios-church.pages.dev`).
  static const String siteOriginDefine = siteOrigin;

  /// Base for static data files: the page's own origin on web (dev channel,
  /// PR previews, production), [siteOrigin] on Android/non-web.
  static String get dataOrigin => kIsWeb ? Uri.base.origin : siteOrigin;

  /// Sentry error tracking (ADR-034). `--dart-define=SENTRY_DSN=…` overrides
  /// the DSN (an empty value switches reporting off); without it release
  /// builds use [sentryDefaultDsn] and debug / profile builds report nothing.
  /// Loopback web hosts (`localhost`, `*.localhost`, `127.0.0.0/8`, `::1`,
  /// `0.0.0.0`) are always suppressed at runtime. A DSN is public by design
  /// (it only lets clients send events).
  static const String sentryDefaultDsn =
      'https://36d587001696d31ad588ebd080dec610@o4512369647812608.ingest.de.sentry.io/4512369961205840';
  static const bool hasSentryDsnDefine = bool.hasEnvironment('SENTRY_DSN');
  static const String sentryDsnDefine = String.fromEnvironment('SENTRY_DSN');
  static String? get sentryDsn => resolveSentryDsn(
      hasDefine: hasSentryDsnDefine,
      define: sentryDsnDefine,
      release: kReleaseMode,
      fallback: sentryDefaultDsn,
      webHost: kIsWeb ? Uri.base.host : null);

  /// `production` (main deploy), `preview` (PR previews), `debug` locally.
  static const String sentryEnvironmentDefine = String.fromEnvironment('SENTRY_ENVIRONMENT');
  static String get sentryEnvironment => resolveSentryEnvironment(define: sentryEnvironmentDefine, release: kReleaseMode);

  /// `church-portal@<APP_VERSION>+<GIT_SHA short>` (CI passes both); null →
  /// the SDK's own `name@version+build`.
  static const String appVersion = String.fromEnvironment('APP_VERSION');
  static const String gitSha = String.fromEnvironment('GIT_SHA');
  static String? get sentryRelease => buildSentryRelease(appVersion, gitSha);

  /// Hidden admin route.
  static const String adminPath = '/admin';
}
