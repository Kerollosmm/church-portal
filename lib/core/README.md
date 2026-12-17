# Core Component Package

## Overview
The `lib/core` package delivers foundational platform abstractions, cross-platform hardware/browser environment bridges, localization routines, theme construction, and document lifecycle primitives. It isolates platform-specific implementations (Web JavaScript interop via `package:web` vs. native IO via `dart:io` and `shared_preferences`) behind unified synchronous interfaces to support seamless web and Android execution.

## Interface
- **Application Readiness & Idle Timing (`content_ready.dart`)**:
  - [`ContentReady`](content_ready.dart#L13): Coordinates removal of the web static loading screen and defers heavy decorations until the browser thread is idle.
  - [`ContentReady.signalled`](content_ready.dart#L20): Boolean indicator whether content readiness has been dispatched.
  - [`ContentReady.whenIdle`](content_ready.dart#L24): `Future<void>` completing after `signal()` when browser scheduling reports idle.
  - [`ContentReady.maxWait`](content_ready.dart#L64): Upper time limit duration (9 seconds, aligned with `web/index.html` splash cap) for readiness/idle fallback.
  - [`ContentReady.signal()`](content_ready.dart#L40): Idempotent trigger notifying `web/index.html` to fade out its loading overlay.

- **Document Metadata & Language Sync (`document_lang.dart`)**:
  - [`setDocumentLanguage(String languageCode)`](document_lang.dart#L7): Updates `<html lang="...">` on web DOM.
  - [`kCanonicalOrigin`](document_lang.dart#L10): Production canonical origin (`'https://maximos-domadios-church.web.app'`).
  - [`canonicalUrlForPath(String path)`](document_lang.dart#L15): Canonicalizes application route paths by removing query strings, fragments, and trailing slashes.
  - [`DocumentHeadSpec`](document_lang.dart): Immutable model encapsulating canonical link URL, robots `noindex` flag, and route `title`, `description`, `ogUrl`, and `ogImage` metadata.
  - [`formatDocumentTitle({String? topic, required String siteName})`](document_lang.dart): Formats `<topic> - <siteName>` page titles (WCAG 2.2 SC 2.4.2).
  - [`routeTitleKeyForPath(String path)`](document_lang.dart): Maps static routes and dynamic prefixes to `l10n.dart` keys.
  - [`sanitizeOgImageUrl(String? rawUrl)`](document_lang.dart): Enforces HTTPS allowlist for preview images, falling back to `kDefaultOgImageUrl`.
  - [`routeHeadSpec(...)`](document_lang.dart): Constructs a `DocumentHeadSpec` enforcing indexability rules and resolving route metadata.
  - [`setDocumentRouteMeta(...)`](document_lang.dart): Syncs `<title>`, `<link rel="canonical">`, `<meta name="robots">`, `description`, `og:*`, and `twitter:*` on web.
  - [`debugOnRouteMeta`](document_lang.dart): Test hook for inspecting document head changes in non-web unit tests.
  - [`DocumentTitleX`](document_title.dart): `BuildContext` extension (`documentTitle`, `routeDocumentTitle`) pairing localized route topics with `appShort`.

- **Client Environment & Storage (`install_env.dart`)**:
  - [`initInstallStore()`](install_env.dart#L7): Preloads native SharedPreferences prior to initial widget build.
  - [`installStorageKey`](install_env.dart#L10): Storage key constant (`'church_portal_install'`).
  - [`InstallEnv`](install_env.dart#L13): Abstract environment facade defining user agent, display mode, installation prompts, and synchronous JSON storage.
  - [`PlatformInstallEnv`](install_env.dart#L38): Concrete default implementation linking to web JS interop or native IO storage.

- **Localization & String Translation (`l10n.dart`)**:
  - [`registerStrings(Map<String, List<String>> table)`](l10n.dart#L370): Dynamically registers localization tables for deferred chunk loading.
  - [`L10nX`](l10n.dart#L374): `BuildContext` extension providing:
    - `isAr`: Locale check for Arabic (`'ar'`).
    - `tr(String key, [Map<String, String> args])`: Parameterized translation lookup with placeholder replacement.
    - `inDays(int n)`: Arabic grammar-aware day count formatting.
    - `dayCount(int n)`: Arabic plural-aware duration string formatter.
    - `trOrNull(String key)`: Safe lookup returning null if missing.
    - `pick(String ar, String en)`: Bilingual selector returning the active language variant.

- **External Launchers, Sharing & Mapping (`launch.dart`)**:
  - [`openUrl(String url)`](launch.dart): Cross-platform external URL launcher (normalizes schemeless URLs).
  - [`callPhone(String number)`](launch.dart): Dispatches `tel:` telephony URIs.
  - [`openWhatsApp(String number, {String? text})`](launch.dart): Opens WhatsApp conversation with pre-filled message text.
  - [`shareOrCopy(...)`](launch.dart): Invokes native OS share sheet (`navigator.share` via `share_web.dart` on web, Android `ACTION_SEND` `shareText` via `church_portal/device` on Android), honoring dismissal and falling back cleanly to [`copyTextWithFeedback(...)`](launch.dart).
  - [`mapsSearchUrl(ChurchSettings s)`](launch.dart): Generates Google Maps search URL.
  - [`mapsDirectionsUrl(ChurchSettings s)`](launch.dart): Generates turn-by-turn navigation URL.
  - [`mapsEmbedUrl(ChurchSettings s, {String lang = 'ar'})`](launch.dart): Generates iframe embed URL for maps with locale parameter.

- **Locale Storage Persistence (`locale_storage.dart`)**:
  - [`initLanguageStore()`](locale_storage.dart#L6): Preloads native SharedPreferences language preference.
  - [`languageStorageKey`](locale_storage.dart#L9): Constant key (`'church_portal_lang'`).
  - [`LanguageStore`](locale_storage.dart#L14): Abstract persistent storage for chosen language.
  - [`PlatformLanguageStore`](locale_storage.dart#L25): Platform-bound language storage (`localStorage` on web, SharedPreferences cache on Android).

- **Motion & Data Saver Environment (`motion_env.dart`)**:
  - [`MotionEnv`](motion_env.dart#L4): System inspection utility.
  - [`MotionEnv.isTest`](motion_env.dart#L9): Returns true under `flutter test` via `FLUTTER_TEST` environment variable.
  - [`MotionEnv.saveData`](motion_env.dart#L13): Checks `navigator.connection.saveData` to inhibit bandwidth-heavy video loops.

- **Push Capabilities Environment (`push_env.dart`)**:
  - [`pushStorageKey`](push_env.dart#L5): Constant key (`'church_portal_push'`).
  - [`PushEnv`](push_env.dart#L8): Abstraction over browser push notifications.
  - [`PlatformPushEnv`](push_env.dart#L17): Concrete environment checking `Notification`, `serviceWorker`, and `PushManager` support.

- **Web Semantics Scroll Guard (`semantics_scroll_guard.dart`, `semantics_scroll_guard_stub.dart`, `semantics_scroll_guard_web.dart`)**:
  - [`SemanticsScrollTracker`](semantics_scroll_guard.dart#L8): Tracks per-element `flt-semantics` scroll offsets (`top`, `left`) and detects DOM re-insertion resets to `0` (`flutter/flutter#197428`) without overriding genuine user scrolls back to `0`.
  - [`installWebSemanticsScrollGuard()`](semantics_scroll_guard.dart#L48) / [`disposeWebSemanticsScrollGuard()`](semantics_scroll_guard.dart#L52): Idempotent web `MutationObserver` + capture-phase scroll listener on `flt-semantics-host` (no-op on non-web).

- **Design System & Theme Engine (`theme.dart`)**:
  - [`AppColors`](theme.dart#L16): "Golden Hour" design tokens (`burgundy`, `cream`, `gold`, `goldLight`, `parchment`, `ink`, `muted`, `night`, etc.).
  - [`AppFonts`](theme.dart#L79): Font families (`IBM Plex Sans Arabic`, `Lalezar`, `Aref Ruqaa`).
  - [`Space`](theme.dart#L112): 8-point geometric spacing tokens (`xs: 4` to `xxl: 32`, `grid: 16`, `card: 16`).
  - [`kPanelRadius`](theme.dart#L108): Standard card corner radius (20 px).
  - [`OccasionColors`](theme.dart#L137): `ThemeExtension<OccasionColors>` managing dynamic liturgical color tokens, accessible switch tracks, and seasonal art filters.
  - [`OccasionColorsContext`](theme.dart#L281): Extension exposing `context.pal`.
  - [`readableOn(Color fg, List<Color> grounds)`](theme.dart#L288): Contrast normalization helper ensuring WCAG 4.5:1 text readability.
  - [`sceneArt(BuildContext context, Widget child)`](theme.dart#L292): Applies greyscale/dimming matrix during solemn liturgical seasons (Holy Week).
  - [`buildTheme(...)`](theme.dart#L309): Generates full Material 3 `ThemeData` enforcing typography and contrast guarantees.

## Invariants
- [`content_ready.dart:ContentReady.signal`](content_ready.dart#L40): Signal dispatch is strictly idempotent; subsequent invocations return immediately without re-dispatching DOM events.
- [`document_lang.dart:routeHeadSpec`](document_lang.dart#L42): A canonical URL and `<meta name="robots" content="noindex">` are mutually exclusive; indexable routes receive canonical links without `noindex`, whereas non-indexable routes receive `noindex` and null canonical link.
- [`motion_env.dart:MotionEnv.isTest`](motion_env.dart#L9): Under test execution (`FLUTTER_TEST`), ambient animation loops and video controllers must halt to guarantee `WidgetTester.pumpAndSettle()` convergence.
- [`install_env.dart:initInstallStore`](install_env.dart#L7): Native disk stores must be initialized asynchronously prior to `runApp` so downstream synchronous `readJson` operations never block UI frames.
- [`theme.dart:OccasionColors`](theme.dart#L137): Switch thumb, track, and text elements must enforce WCAG contrast minimums (≥3:1 non-text, ≥4.5:1 body text) regardless of dynamic admin palette selections.

## Side Effects
- **DOM Manipulations**: Mutates `<html lang>`, `<link rel="canonical">`, and `<meta name="robots">` in `web.document` ([`document_lang_web.dart`](document_lang_web.dart)). Dispatches custom `app-content-ready` window events ([`content_ready_web.dart`](content_ready_web.dart)).
- **Web Storage Access**: Synchronously reads and writes browser `localStorage` and `sessionStorage` ([`install_env_web.dart`](install_env_web.dart), [`locale_storage_web.dart`](locale_storage_web.dart)).
- **Native Disk I/O**: Reads and asynchronously flushes preferences to disk via `SharedPreferences` ([`install_env_io.dart`](install_env_io.dart), [`locale_storage_io.dart`](locale_storage_io.dart)).
- **External Application Launches**: Invokes `url_launcher` launching system browsers, phone dialer intents, and WhatsApp messaging protocols ([`launch.dart`](launch.dart)).

- **In-app Back navigation (`back_navigation.dart`)**:
  - `decideBackAction`: web Back pops browser history (`browserHistoryBack`, `browser_history_web.dart`) when the visitor came from the target page, else replaces the current entry; native apps `go`. Used by `goBackTo` in `ui/widgets/app_shell.dart`.

## Verification
- Run: `flutter test`
