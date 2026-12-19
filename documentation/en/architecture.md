# System Architecture & Technical Design

This document details the architectural foundation of the Church Portal: Flutter code layers, routing and code-splitting, Firebase and Firestore data architecture, security rules, offline seed fallback, dynamic theming, and performance engineering.

For deep-dive memory bank references, see:
- [`docs/memory-bank/03-architecture.md`](../../docs/memory-bank/03-architecture.md) — Architectural patterns, providers, and state flows.
- [`docs/memory-bank/04-data-model.md`](../../docs/memory-bank/04-data-model.md) — Comprehensive Firestore collection and document schemas.
- [`docs/memory-bank/05-firebase.md`](../../docs/memory-bank/05-firebase.md) — Security rules, indexes, App Check, and Hosting.

---

## 1. High-Level System Architecture

```
User Device (Web Browser / Android App)
        │
        ▼
 Firebase Hosting (Site: maximos-domadios-church) ──► Static Flutter Web Bundle (build/web)
 Cloudflare Pages (`maximos-domadios-church.pages.dev`, Phase 1 parallel host — ADR-234)
        │
        ├── Cloud Firestore (europe-west1)  ← Public content, settings, and contact messages
        ├── Firebase Authentication         ← Admin sign-in only (Email/Password)
        ├── App Check                       ← reCAPTCHA Enterprise (Web) / Play Integrity (Android)
        ├── Firebase AI Logic (Gemini)      ← "Ask the Church" Assistant
        ├── Sentry Error Monitoring         ← Privacy-scrubbed technical error telemetry
        └── Cloudflare Web Analytics        ← Optional cookieless public traffic metrics on production (ADR-130)
```

### Free-Tier (Spark Plan) Constraints & Solutions
1. **No Cloud Functions:** All business rules (next mass calculation, alert filtering, season replacement) run as pure Dart in the client domain layer (`lib/domain/`).
2. **No Cloud Storage Bucket:** Spark plans cannot provision Cloud Storage buckets without billing. Images uploaded via `/admin` are resized (≤ 800px) and compressed to WebP (~250 KB) in the client browser, then stored as base64 strings in Firestore `media/{id}` documents. The public UI loads these lazily with in-memory caching.
3. **App Check Protection:** Firebase AI Logic API calls are strictly gated behind App Check tokens to prevent quota exhaustion and unauthorized external scraping.

---

## 2. Codebase Organization (`lib/`)

```
lib/
├── main.dart                  # Application entry point: Sentry bootstrap, seed loader, and Firebase init
├── app.dart                   # MaterialApp.router configuration, theme bindings, and localization setup
├── router.dart                # go_router declarative route definitions and navigation guards
├── firebase_options.dart      # Platform Firebase configuration (Web, Android, iOS placeholder)
├── config/
│   └── app_config.dart        # Build-time constants (Gemini model, reCAPTCHA keys, Sentry DSN)
├── core/
│   ├── l10n.dart              # Arabic/English translation dictionary and string helpers
│   ├── theme.dart             # Occasion palette definitions, typography, and contrast enforcement
│   └── url_launcher.dart      # Safe external URL and protocol launchers (tel:, wa.me, maps)
├── domain/                    # PURE DART business logic (Zero Flutter/Firebase dependencies)
│   ├── models.dart            # Immutable entity models with tolerant JSON deserialization
│   ├── cairo_time.dart        # Africa/Cairo timezone calculations and IANA DST rules
│   ├── schedule.dart          # Next-mass computation, liturgical window overrides, and schedule tabs
│   ├── rules.dart             # Alert filtering, phone helpers, and rate limiting
│   ├── features.dart          # Section toggles, route guards, home block ordering, and settings
│   ├── time_format.dart       # Bilingual time formatting (Latin and Arabic-Indic numerals)
│   └── assistant_context.dart # Grounding prompt builder for the AI assistant
├── data/                      # Data sources and repositories
│   ├── content_repository.dart# Public Firestore streams and seed fallback handlers
│   ├── stream_watchdog.dart   # Bounded stream watchdog for core schedule/settings streams (ADR-089)
│   ├── admin_repository.dart  # Authenticated Firestore write operations and audit logging
│   ├── media_repository.dart  # Inline Firestore media storage and compression handlers
│   ├── app_check_providers.dart# Platform-specific App Check provider selection
│   ├── error_reporting.dart   # Lightweight telemetry facade & early-boot error buffer
│   └── error_reporting_sentry.dart # Deferred Sentry SDK backend & client-side PII scrubbing
├── state/
│   └── providers.dart         # Riverpod 3 providers binding repositories to UI components
└── ui/
    ├── pages/                 # Public feature views (Home, Mass Schedule, About, Contact, etc.)
    ├── admin/                 # Hidden dashboard (/admin): schemas, CRUD editors, inbox, toggles, validators/
    └── widgets/               # Reusable UI widgets: AppShell, FeatureGate, ItemDetailPage, etc.
```

### Core Coding Rules
- **Four-Point Modification Rule:** Whenever a domain field is added, altered, or removed, four places must be updated simultaneously:
  1. The domain model (`lib/domain/models.dart` or `features.dart`).
  2. The admin schema (`lib/ui/admin/admin_schema.dart`).
  3. Security rules (`firestore.rules`).
  4. Seed generator (`tool/gen_seed.py` + tests).
- **Timezone Sanctity:** Direct usage of `DateTime.now()` is forbidden for business logic; all time computations must execute through `CairoTime.now()` or `CairoTime.toCairo()`.
- **Pure Domain:** The `lib/domain/` directory must never import Flutter UI packages or Firebase SDKs, ensuring 100% deterministic unit testing.

---

## 3. Declarative Routing & Navigation

Routing is implemented with `go_router` using Flutter's `PathUrlStrategy` for clean web URLs (e.g. `/mass-schedule` instead of `/#/mass-schedule`).

| Route | View Component | Section Gate / Access Condition |
|---|---|---|
| `/` | `HomePage` | Always accessible. Content blocks adapt dynamically. |
| `/about` | `AboutPage` (**Deferred on web**) | Accessible if any of `history`, `saints`, `priests`, or `departedPriests` is enabled. |
| `/mass-schedule` | `MassSchedulePage` (**Deferred on web**) | Controlled by `Sections.schedule`. |
| `/church-education` | `EducationPage` (**Deferred on web**) | Controlled by `Sections.meetings`. |
| `/church-activities` | `ActivitiesPage` (**Deferred on web**) | Controlled by `Sections.activities`. |
| `/public-services` | `PublicServicesPage` (**Deferred on web**) | Controlled by `Sections.services`. |
| `/contact` | `ContactPage` (**Deferred on web**) | Accessible if `contactInfo`, `socials`, or `contactForm` is enabled. |
| `/search` | `SearchPage` (**Deferred on web**) | Accessible if any searchable section (`schedule`, `meetings`, `activities`, `services`, `priests`, `departedPriests`, `saints`, `milestones`, `alerts`, `customSections`, `customPages`) is enabled; watches only enabled collection providers. |
| `/section/:slug` | `CategoryPage` (**Class deferred on web**) | Controlled by `customSections` toggle and section visibility. |
| `/page/:slug` | `CustomPageView` (**Deferred on web**) | Controlled by `customPages` toggle and page visibility. |
| `/church-education/:id`, `/about/saints/:id`, etc. | `ItemDetailPage` (**Deferred on web**) | Follows the parent section's feature gate. |
| `/ask` | `AssistantPage` (**Deferred chunk.**) | Gated by `Sections.assistant` and `settings/church.assistantEnabled`. |
| `/admin` | `AdminPage` (**Deferred chunk.**) | Hidden from search engines (`noindex`). Requires authentication. |
| `/notifications` | `NotificationsPage` (**Deferred chunk.**) | Push preferences and quiet hours management. |
| `/notifications/battery` | `NotificationHealthPage` (**Deferred chunk.**) | OEM battery optimization diagnostics. |
| `/readings/:date` | `ReadingsPage` (**Deferred chunk.**) | Katameros scripture reader with clamped scaling. |

### Architectural Guardrails
- **`FeatureGate` Wrapper:** Every public view is wrapped by `FeatureGate`. If an admin toggles a section off, the view immediately renders a friendly "Section Currently Unavailable" message with a button returning to Home.
- **Code Splitting & Deferred Module Isolation (ADR-061, ADR-068, ADR-077, ADR-091, ADR-092, ADR-123):** Conditional route imports in `lib/router.dart` (`router_pages_web.dart` on web via `dart.library.js_interop`, `router_pages_stub.dart` with `DeferredLoader(..., immediate: true)` on native/tests) defer secondary public pages alongside admin/assistant/readings/notifications, keeping `main.dart.js` focused on `HomePage` (`category_page.dart` helpers `CustomPageCard`, `categoryIcon`, and `BuiltInSectionPages` stay in main for `HomePage`/`AppShell`/`common.dart`). `appLocalizationsDelegates` (`lib/core/date_localizations.dart`, `lib/core/app_date_symbols.dart`) restricts Material/Widgets/Cupertino/`intl` tables strictly to `ar` and `en` rather than bundling ~80 Flutter SDK locales. The CI guard tracks **20** deferred modules (`admin_page`, `admin_repository`, `admin_strings`, `about_page`, `activities_page`, `assistant_page`, `app_check_providers`, `contact_page`, `custom_page`, `education_page`, `item_detail_page`, `mass_schedule_page`, `notifications_page`, `public_services_page`, `readings_page`, `search_page`, `notification_health_page`, `apk_install_guide`, `web_push_repository`, `reminder_sheet`) plus **13** forbidden main-bundle sources (`data/latest_10y.dart`, `ui/widgets/update_banner_io.dart`, `data/url_image_cache_io.dart`, `core/connectivity_env_io.dart`, `core/share_io.dart`, `connectivity_plus` — allowing only Flutter's generated `web_plugin_registrant` stubs, `firebase_auth-`, `firebase_app_check-`, `generated_widgets_localizations.dart`, `generated_date_localizations.dart`, `generated_cupertino_localizations.dart`, `firebase_ai`, `domain/assistant_context.dart`). Public startup loads only `Africa/Cairo` tzdata (`cairo_tzdata.dart`), uses read-only `ReadOnlyMediaRepository` and `ConnectivityEnv` (`navigator.onLine` on web, isolating `connectivity_plus` to `connectivity_env_io.dart`), and stubs `UpdateBanner` and `UrlImageCache` (`url_image_cache_stub.dart`) on web. The desktop hero also defers `hero_video.dart` and `hero_ambient.dart`; the poster shows until those chunks load, and phones never request them. Sibling route transitions refresh via `ValueKey(state.uri.path)`. All chunk loading failures are reported via `ErrorReporting.capture(..., section: 'deferred_chunk')`; web Retry reloads (`forceReloadStaleDeferredChunk`) are gated by `shouldForceReloadOnDeferredRetry` (`deferred_chunk_policy.dart`, ADR-157) and `navigator.onLine` so online `DeferredLoadException` failures reload the page (recovering stale deploys and `bfcache` missing `.part.js` chunks) while offline failures retry `loadLibrary()` in place.
- **Bundle Size & Sourcemap CI Guard:** `tool/fingerprint_web_bundle.py` fingerprints ONLY `main.dart.js` (+ `.map`) to `main.<hash>.dart.js` while leaving `.part.js` chunks untouched (`ADR-088`), and `tool/check_web_bundle.mjs` runs in CI (`ci.yml` on pinned Flutter `3.50.0`), enforcing `main(.<hash>)?.dart.js` `gzip -9 <= 1,162,000 B` (Linux CI baseline `1,151,013 B` with `+10,987 B` headroom), verifying zero sourcemap leaks from the 20 deferred modules or 13 forbidden sources, ensuring full OpenType font retention (`IBMPlexSansArabic`, `Lalezar`, `ArefRuqaa` > 20 KB each) to preserve Arabic ligatures and diacritics, and requiring a populated `"Roboto"` entry in `assets/FontManifest.json` (`AppFonts.body = 'Roboto'` in `lib/core/theme.dart`, aliased once to `IBMPlexSansArabic` Regular/Bold in `pubspec.yaml` with zero `duplicateAssets` across manifest families — `ADR-126` / `ADR-128`) so CanvasKit never falls back to `fonts.gstatic.com` or double-fetches `.ttf` files.
- **Responsive Layout & Text Scaling Invariants:** `AppShell` space recovery on `< 360 px` viewports (54 dp seal tab, 2-line title, drawer language toggle on subpages with Back), landscape `< 420 px` height suppression of install and top utility banners, and scripture body text scale clamping `(osScale * readerScale).clamp(0.85, 2.5)` eliminating runaway 4.0x magnification.
- **Bilingual URL Sync:** The active language state is reflected in the URL via `?lang=en` (English) or root path (Arabic default). Switching languages maintains current scroll positions and URL fragments.

---

## 4. Cloud Firestore Architecture

All application data resides in Cloud Firestore (`europe-west1`). Read operations are open to the public, while write operations are restricted exclusively to authenticated administrators. Offline persistence uses a 40 MB cache on web (`firestoreSettings(isWeb: true)` in `lib/data/firebase_bootstrap.dart`) with `WebPersistentMultipleTabManager` enabled (ADR-078) so multiple tabs on the same origin share IndexedDB without exclusive-lease collisions, and a 100 MB cache on native Android/IO platforms (`kNativeFirestoreCacheSizeBytes`, ADR-091), paired with cache-first `SeedGate` / `MediaRepository` reads, `settleFirst` 1.5 s non-empty cache settling when online and `0 ms` when `ConnectivityEnv` reports offline (`isOffline` wired in `lib/main.dart`, ADR-092), `OfflineBanner` hints in `AppShell` and `AdminDashboard`, a 50 MB native LRU URL disk cache (`UrlImageCache`), and unmetered 7-day `ReadingsStore` background prefetch (`church_portal_readings_prefetch`).

### Core Collections Overview

| Collection / Doc | Contents & Purpose | Public Access | Admin Operations |
|---|---|---|---|
| `liturgies` | Regular weekly Divine Liturgies, Vespers, and Praise times. | Read | Full CRUD |
| `seasons` | Holy Seasons (Pascha, Nativity, revivals) with special replacement liturgies. | Read | Full CRUD |
| `meetings` | Sunday schools and youth/adult fellowships by age group. | Read | Full CRUD |
| `facilities` | Public parish facilities (nursery, library, mourning halls). | Read | Full CRUD |
| `activities` | Scouts, deacon schools, hymns institutes, sports teams. | Read | Full CRUD |
| `priests` | Serving and departed priests (`status: "serving"` or `"departed"`). | Read | Full CRUD |
| `saints` | Patron saints, biographies, and annual feast dates. | Read | Full CRUD |
| `milestones` | "Our Story" historical parish timeline cards. | Read | Full CRUD |
| `alerts` | Urgent banners and announcements with start/end windows. | Read | Full CRUD |
| `categories`, `entries`, `pages` | Admin-defined custom sections, items, and custom page builder docs. | Read | Full CRUD |
| `settings/church` | Core church identity: address, coordinates, landlines, history, altars. | Read | Update |
| `settings/features` | Master feature toggles, home layout ordering, theme settings, daily verse. | Read | Update |
| `settings/contact` | Configurable contact message categories and hall booking types. | Read | Update |
| `settings/assistant` | AI assistant configuration: prompt, limits, allowed topics, welcome text. | Read | Update |
| `media/{id}` | Inlined base64 image data for uploaded photos. | Get single doc | Upload / Delete |
| `contact_messages` | Inbound inquiries, hall bookings, and anonymous suggestions/complaints. | Create only | View, status, delete |
| `meta/contact_rate` | Global anti-spam rate limiter for the contact form. | None | Server batch write |
| `push_queue/{id}` | Batch-written Web Push subscription requests (ADR-060). | Create only (in batch) | None (drained by Worker) |
| `meta/push_rate` | Global anti-spam rate limiter for push_queue batch writes (ADR-060). | None | None |
| `meta/push_topics` | Web push active subscriber stats written by Worker Cron 2 (ADR-060). | None | Admin Read |
| `meta/push_plan` | Compiled upcoming liturgy & meeting reminder topics (ADR-060). | None | Admin Read |
| `admins/{uid}` | Administrator directory mapping Firebase Auth UIDs to roles (`owner`/`editor`). | None (Auth check) | Managed by Owners |
| `admin_revisions/{revId}` | One previous changed-fields snapshot per edited doc (`{col}__{docId}`, ADR-096). | Admin only | Admin (protected paths, protected `settings/features` keys, and `ownerOnly: true` require Owner) |

---

## 5. Security Rules Design (`firestore.rules`)

Security rules enforce multi-layered protection while strictly respecting Firestore's **1,000-expression evaluation limit**:
1. **Per-Collection Key Allow-Lists:** Every collection enforces an explicit allow-list of keys. Documents containing unexpected fields are immediately rejected.
2. **Changed-Field Delta Auditing:** Updates use `diff().affectedKeys()` to validate only the attributes being modified, preventing unnecessary expression tree evaluations.
3. **Contact Form Abuse Protection:** 
   - Public creation requires valid string lengths (Name: 2–80, Message: 5–1,000, valid Egyptian phone or email).
   - Rate limiting is enforced through an atomic batch write to `meta/contact_rate`, requiring at least 10 seconds between global submissions.
   - The honeypot field (`website`) must be absent or strictly empty.
4. **Role-Based Access Control:**
   - `owner`: Can edit all content, settings, and manage administrator access in `admins/{uid}`.
   - `editor`: Can edit all content, settings, and process inbound contact messages, but cannot alter `admins/{uid}`.

---

## 6. Dynamic Liturgical Theming Engine

The Church Portal features an adaptive theming engine that alters color palettes, backgrounds, typography, and contrast based on the Coptic liturgical calendar:

| Occasion Theme | Visual Identity & Dominant Accents | Liturgical Association |
|---|---|---|
| **Golden Hour (Default)** | Parchment ground, rich burgundy (`#6E1C1C`), and gold leaf accents. | Standard year-round identity. |
| **Holy Week (Dark)** | Charcoal black cloth, ashen silver, deep crimson accents (zero gold/violet). | Pascha Week (Holy Monday to Good Friday). |
| **Resurrection (Festive)** | Luminous ivory ground, royal Easter red, and brilliant gold radiance. | 50 Days of Pentecost and Feast of the Resurrection. |
| **Nativity & Epiphany** | Deep midnight navy, starlight white, and celebration gold. | Nativity and Theophany seasons. |
| **Fasts & Apostles** | Warm stone, muted ash, and deep oxblood accents. | Apostles Fast, Jonah's Fast, St. Mary Fast. |
| **Marian Feasts** | Soft heavenly blue, silver trim, and radiant white. | Feasts of the Theotokos. |

### WCAG 2.2 AA Contrast Walk
Every theme palette is programmatically checked against WCAG 2.2 AA contrast standards (minimum 4.5:1 for body text, 3.0:1 for large display headers). If an admin customizes accent colors in `/admin`, the contrast engine automatically adjusts lightness to maintain readability.

---

## 7. Performance Engineering

1. **PageSpeed 90+ Optimization:**
   - **Canvas-Backed Ambient & Video Layers (`ADR-037`, `ADR-128`):** Ray shimmering and the 3-tile `clouds.webp` haze drift run inside `HeroAmbientLayer` (`lib/ui/widgets/hero_ambient_web.dart`) using a single `<canvas class="hk-haze">` + phase canvases animated by CSS transforms/opacity (zero `.hk-tile` CSS `background-image` divs), while `HeroVideo` (`lib/ui/widgets/hero_video_web.dart`) renders `hero_clouds.mp4` frames from an off-DOM `HTMLVideoElement` onto `<canvas class="hk-video">` (~30 fps), preventing post-splash Desktop LCP hijacking while eliminating per-frame Flutter canvas repaints.
   - **Deferred App Check:** App Check tokens are fetched lazily only when a visitor actually navigates to or opens the AI Assistant `/ask`, saving ~700 KB of initial JavaScript payload.
   - **Static HTML Loading Shell & Deduplicated Fonts (`ADR-044`, `ADR-126`, `ADR-128`, `ADR-129`):** The initial page load displays a warm cream (`#FBF3E4`) liturgical screen with the parish seal (`assets/branding/seal.png`, `384x384`, `27,287 B`) and a gold progress track in pure CSS, fetching `Lalezar-Regular.ttf` once via `FontFace` + one-shot `window.fetch` cache handoff to CanvasKit (replacing `<link rel="preload" as="font">` and `@font-face`), while `AppFonts.body = 'Roboto'` maps uniquely to `IBMPlexSansArabic` in `pubspec.yaml` for zero duplicate `.ttf` downloads and zero `fonts.gstatic.com` requests. On web (`ContentReady` in `lib/core/content_ready.dart`), continuous animations (`HeroStage` Ken Burns, `_PulseDot`) stay static behind `#splash` until `ContentReady.whenIdle`, while `SkeletonBox` and `BootSafeSpinner` (`FeatureGate` / `DeferredLoader`) stay static until `ContentReady.whenSignalled`, eliminating hidden boot frames and `Listen/channel` starvation while keeping native/off-web behavior unchanged.
2. **Automated Sitemap Generation:** The CI/CD deploy pipeline executes `tool/build_sitemap.sh` on every release to generate an up-to-date `sitemap.xml` directly from Firestore content, optimizing search engine discoverability.
