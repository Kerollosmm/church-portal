# web

## Overview
The `web` component package provides the web application host shell, Progressive Web App (PWA) manifest and runtime environment, SEO and OpenGraph metadata configurations, first-frame liturgical splash screen lifecycles, and JavaScript platform bridges for the Flutter web deployment. It manages instant language determination before the Flutter framework initializes, keeps App Check reCAPTCHA loading strictly lazy (ADR-037), captures early PWA installation lifecycle prompts, polyfills non-standard line-breaking engines with standard `Intl.Segmenter` shims for Arabic and Latin typography, and provides background web push / service worker scaffolds (`push_client.js`, `firebase-messaging-sw.js`).

## Interface
- **HTML Shell & Bootstrap Scripts:**
  - `[web/boot_font.js]`: External head script performing parallel single-fetch handoffs for `Lalezar-Regular.ttf` (with `FontFace` registration for `#splash`) and `IBMPlexSansArabic-Regular.ttf`.
  - `[web/boot_preload.js]`: External head script reading `<meta name="app-boot-assets">` to preload only the active Flutter web engine assets (Skwasm/Wasm or CanvasKit/JS).
  - `[web/boot_prefs.js]` (`#boot-prefs`): External startup script running synchronously after `<title>`, determining initial language from `?lang=` or `localStorage.church_portal_lang`, clearing cached `FlutterFire-*-recaptcha` tokens to maintain lazy App Check activation (ADR-037), and capturing `beforeinstallprompt` / `appinstalled` events (ADR-057).
  - `[web/boot_splash.js]` (`splashDone`, `splashFailed`, `Intl.v8BreakIterator` shim): Deferred external boot script running strictly before `flutter_bootstrap.js`, managing splash screen fade-out (`app-content-ready` / 9s cap after `flutter-first-frame`), 30s failure fallback with CSP-safe click listeners, custom UAX #14 line-break shim, `window.flutterfire_ignore_scripts` (`messaging`, `auth`, `app_check`), and a deferred App Check `Storage.prototype.getItem` guard until `window.firebase_app_check` is loaded.
  - `[web/cf_analytics.js]` (`#cf-web-analytics`): External Cloudflare Web Analytics loader reading the build-injected token from `<meta name="cf-web-analytics-token">`.
  - `[web/pwa_update.js]` (`#pwa-update-toast`): Deferred external update detector gated on `app-content-ready` (with a 12s fallback timer after `flutter-first-frame` and `window.__appCommit` baseline seeding) polling `/version.json` on visibility resume (60s throttle) and 15-minute intervals plus listening to Flutter's root service worker `updatefound`/`controllerchange` events to render a bottom-docked RTL/LTR reload toast.
  - `[web/index.html:JSON-LD Schema]`: Structured schema.org `Church` metadata specifying verified coordinates, parish contact phone, social channels, and address.
- **Push Notification & Service Worker Bridges:**
  - `[web/push_client.js:window.__churchPortalPush]`: Push notification bridge object exposed on `window`:
    - `[web/push_client.js:isSupported]`: Evaluates browser compatibility (`Notification`, `serviceWorker`, `PushManager`).
    - `[web/push_client.js:permission]`: Reads current browser `Notification.permission` status.
    - `[web/push_client.js:requestPermission]`: Prompts user for browser notification permission via `Notification.requestPermission()`.
  - `[web/firebase-messaging-sw.js]`: Background Firebase Cloud Messaging service worker handling `install` (`skipWaiting`) and `activate` (`clients.claim`).
- **Configuration & Discovery:**
  - `[web/manifest.json]`: Web App Manifest configuring standalone PWA mode, background color (`#FBF3E4`), theme color (`#470812`), icons, and Arabic RTL orientation.
  - `[web/robots.txt]`: Crawler policy directing search indexing and declaring sitemap location.
  - `[web/sitemap.xml]`: Static fallback XML sitemap indexing all canonical parish portal routes.
  - `[web/llms.txt]`: Machine-readable architectural and functional documentation guide for LLM crawlers.
- **Subdirectories & Boundaries:**
  - `./art`: Visual saint iconography and artwork.
  - `./icons`: App icons, favicons, Apple touch icons, and maskable PWA icons.
  - `./install-guide`: [Android Sideload Guide](./install-guide/README.md) - Specifications and assets for sideload APK installation screenshots.
  - `./media`: Milestone historical photo galleries.

## Invariants
- `[web/index.html]`: Never set `dir="rtl"` on `<html>` or `<body>` in `index.html`. Flutter Web handles RTL rendering internally; placing `dir="rtl"` on DOM parents corrupts platform-view iframe coordinate calculations (e.g., Google Maps).
- `[web/index.html:#boot-prefs]`: App Check reCAPTCHA must remain strictly lazy (ADR-037). Persisted reCAPTCHA tokens in `localStorage` and `sessionStorage` are stripped on every boot to prevent eager initialization of the ~700 KiB reCAPTCHA Enterprise bundle on pages other than `/ask`.
- `[web/index.html:splashDone]`: The `#splash` loading element must remain visible over the application canvas until the real home / settings content is painted (`app-content-ready`), or at most 9 seconds after `flutter-first-frame`, preventing unpopulated default state flicker.
- `[web/firebase-messaging-sw.js]`: The service worker must never intercept page navigations or resource fetch events (`fetch` event listener is intentionally omitted).

## Side Effects
- Mutates DOM nodes: toggles visibility/removal of `#splash`, updates `document.title`, and updates `document.documentElement.lang`.
- Accesses web storage: reads and removes keys in `localStorage` and `sessionStorage`.
- Listens to global window events: `app-content-ready`, `flutter-first-frame`, `error`, `beforeinstallprompt`, `appinstalled`.
- Registers service worker and invokes browser `Notification` permissions.

## Verification
- Run: `flutter build web --release`
