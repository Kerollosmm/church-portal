# 03 — Architecture

## Stack

| Concern | Choice (file) |
|---|---|
| UI | Flutter, Material 3. Widgets are imported from **`package:material_ui/material_ui.dart`** (pub package `material_ui ^1.9.0`), not `package:flutter/material.dart` — follow that convention. |
| Platforms | Web (primary, Firebase Hosting) + Android (`com.asafrachurch.church_portal`, split APKs arm64/arm32, ADR-058). iOS project exists, Firebase iOS app **not registered** (placeholders). |
| SDK | Dart `^3.13.7` (`pubspec.yaml`); README: built with Flutter 3.47 / Dart 3.13, stable channel |
| State | `flutter_riverpod ^3.4.3` (`lib/state/providers.dart`) |
| Routing | `go_router ^18.1.2` (`lib/router.dart`), **path URL strategy** (`usePathUrlStrategy()` in `main.dart`) |
| Backend | Firebase: `cloud_firestore`, `firebase_auth` (admins only), `firebase_app_check`, `firebase_ai` (Gemini), `firebase_core` |
| Time | `timezone ^0.11.2` (IANA `Africa/Cairo`, `lib/domain/cairo_time.dart`) |
| Fonts | Bundled (SIL OFL 1.1, `assets/fonts/`, licences registered in `main.dart`): **IBM Plex Sans Arabic** (body/UI, `AppFonts.body = 'Roboto'` — registered once under `family: Roboto` in `pubspec.yaml` pointing to `IBMPlexSansArabic` Regular/Bold so Material defaults and CanvasKit's `FontManifest` share a single font fetch with zero `fonts.gstatic.com` fallback or duplicate `.ttf` downloads, `ADR-126`/`ADR-128`), **Lalezar** (poster display titles, `Lalezar`), **Aref Ruqaa** (calligraphic accent word, `Ruqaa`). In `web/index.html`, `Lalezar-Regular.ttf` is fetched once via `FontFace` for `#splash h1` and handed off once to CanvasKit's `window.fetch`. When `localeNeedsZeroLetterSpacing(locale.languageCode)` (`lib/domain/occasion_theme.dart`) is true (Arabic), `buildTheme` (`lib/core/theme.dart`) zeroes `letterSpacing` (`0.0`) on all 15 `TextTheme` (and `primaryTextTheme`) styles so cursive Arabic letters remain connected while English keeps Material 3 tracking and LTR phone numbers keep their explicit overrides (`ADR-155`). No `google_fonts`, no runtime fetch (ADR-022 revised, branch `design/coptic-identity`) |
| Links | `url_launcher` (`lib/core/launch.dart`) |
| Web interop | `web` package (`<html lang>` sync, map iframe) |

## Layers

```
lib/
  main.dart                 bootstrap: ensureWebSemantics (kIsWeb -> SemanticsBinding.ensureSemantics, ADR-084) + seed + Firebase in parallel (never crashes) -> ProviderScope overrides
  app.dart                  ChurchPortalApp: MaterialApp.router, locale, theme preset, <html lang>
  router.dart               routerProvider (GoRouter), FeatureGate wrapper, ?lang=en sync, 404; /admin and /ask
                            are deferred imports (`deferred as`) loaded by DeferredLoader
  firebase_options.dart     DefaultFirebaseOptions (web + android real, iOS PLACEHOLDER)
  config/app_config.dart    AppConfig: geminiModel (default model), recaptchaSiteKey (reCAPTCHA Enterprise), App Check debug flags, adminPath
  domain/                   PURE DART (no Flutter/Firebase imports) — unit-tested business logic
    models.dart             ChurchSettings, PhoneEntry, Altar, Alert, Season, Liturgy, Meeting, Activity,
                            Facility, Priest, Milestone, Saint (+ tolerant fromMap, parseHm, parseDate)
    features.dart           Sections, HomeBlocks, ThemePresets, FeatureSettings, routeSections,
                            normalizeHomeOrder, Hideable, publicItems
    schedule.dart           public entrypoint re-exporting recurrence_schedule.dart & season_schedule.dart;
                            computeNextMass (runningNow / alsoRunning, ADR-049), occurrencesForDay,
                            occurrencesAround, effectiveLiturgiesForDay, parallelServices, liturgiesHiddenBy
    schedule_snapshot.dart  ScheduleSource parameter object, NextMassPresentation, resolveNextMassPresentation,
                            DayScheduleSnapshot, resolveDayScheduleSnapshot, occurrenceSnapshotKey
                            (the pure visitor view shared by NextMassCard and the admin date preview, ADR-142)
    recurrence_schedule.dart ValidityWindow, isWithinValidityDates, nextValidWeeklyStart, matchesLiturgyDay,
                            buildLiturgyOccurrence, ScheduleTab, regularLiturgiesForTab, vespersAndPraise,
                            vespersAndPraiseForTab, isDatedLiturgyCurrent, upcomingSpecialLiturgies
    season_schedule.dart    isSeasonActiveAt/OnDay, isSeasonAnnounced, visibleSeasonsFor, nextUpcomingSeason,
                            seasonHasRealServices, undatedSuppressedOn, liturgyInSeason, seasonalSchedule,
                            seasonListExceptions
    rules.dart              alerts, digits/phones (Egypt), wa.me/tel links, contact validation,
                            ContactRateLimiter
    cairo_time.dart         CairoTime (fromInstant, at, startOfDay, calendarDate)
    time_format.dart        formatTimeLatin/Arabic, ranges, weekday names, formatDate, formatLooseDate
    assistant_context.dart  AssistantPromptData + buildAssistantInstruction (Gemini grounding prompt: persona + fixed scope/grounding + data)
    assistant_settings.dart AssistantSettings (settings/assistant, defaults, limits, model-name check) — PR #19
    assistant_conversation.dart AssistantConversation / AssistantModel / rate limiter / [[OUT_OF_SCOPE]] swap — PR #19
    media.dart              MediaImage (optional `image` map), MediaLimits, isValidImageUrl, fitWithin,
                            orphanedMediaIds
    custom_content.dart     CustomCategory, CategoryEntry, CustomPage, PageBlock (encode/fromStored), BlockTypes,
                            isValidSlug, publicCategories/publicPages, entriesOf, entryIdsToHide, linkTargets,
                            isCategoryNonEmpty, publicNonEmptyCategories, featuredPages
                            (PR #18, ADR-027, ADR-073)
    contact_categories.dart ContactSettings (defaults), ContactCategory (encode/fromStored), ContactKinds,
                            MessageStatus, inboxBoxOf, messageIsOpen (PR #18, ADR-028); stable random ids
                            newContactCategoryId / ContactSettings.newId (PR #19)
    coptic_calendar.dart    CopticDate (Gregorian <-> Coptic via JDN, month names, format), LiturgicalDay,
                            liturgicalDayAt (fixed 18:00 default / sunset), DayStartModes — PR #31, ADR-039
    sun.dart                sunsetUtc / sunsetLocalMinutes (NOAA) at the church coordinates — ADR-039
    coptic_feasts.dart      copticFeastsOn (computed fixed + movable feasts, offline fallback) — ADR-040
    today.dart              TodaySettings (settings/features today keys), DayEvent (encoded dayEvents), SynaxariumData
                            (/data/today.json), resolveTopEvent, live banner rule — ADR-040
    program.dart            ProgramInfo (speaker/topic/choir/venue/audience/PDF link on liturgies, meetings, seasons),
                            ProgramOption / ProgramOptions (settings/features.venues / .audiences) — PR #32, ADR-041
    item_detail.dart        DetailKind (basePath/parentPath/collection), detailPathFor, parseDetailPath,
                            detailStateFor (detail-page gating), itemSocialsShown (PR #13, ADR-020),
                            absoluteDetailUrl, pickRelated (PR #14, ADR-021)
    notify_plan.dart        PlannedNotification, notificationIdFor, buildNotificationPlan (rolling 9-day
                            window, verse/katameros/feasts, quiet hours, <= 80 alarms), needsReplenishment — ADR-058
    push.dart               NotifyTypeSpec, NotifyConfig, ScheduledNotification, TopicSendState, RowSendStatus,
                            SentEntry, SenderHealth, NotifySchedule, safeNotificationLink, topicKey, isValidWebReminderTopic,
                            WebTopicPlan, computeWebTopicSync, WebInboxItem — ADR-059, ADR-060
    calendar_ics.dart       buildReminderIcs (pure-Dart RFC 5545 .ics generator, Cairo TZID weekly RRULE, VALARM, 75-octet line folding), singleCalendarUrl (with optional recurringWeekly RRULE) — ADR-060
    oem_guide.dart          OemBrand, detectOemBrand (Xiaomi/Oppo/Vivo/Huawei/Samsung), OemActionInfo,
                            oemIntentTryList, getOemSteps — ADR-058
    app_update.dart         ApkManifest, UpdateDecision, checkForUpdate, shouldForceUpdate — ADR-058
    readings.dart           DayReadings, ReadingSection, ReadingPassage, parseKatamerosDay, formatCopticDay — ADR-058
  data/
    firebase_bootstrap.dart firestoreSettings(isWeb:) (40 MB cache on web with WebPersistentMultipleTabManager, ADR-078; 100 MB cache on native, PR 6F-1 / ADR-091), bootstrapFirebase() -> FirebaseStatus{available, appCheckActive (= configured)}; guards intentional web `firebase-auth.js` deferral via Auth-interop-specific `isDeferredAuthInitFailure` + `firebase_bootstrap_auth_*.dart` (ADR-125)
    auth_loader*.dart       single-flight `ensureFirebaseAuthLoaded()` with 10 s timeout (`kAuthScriptLoadTimeout`), failure cache reset, and `?retry=N` module cache-busting (web `auth_loader_web.dart` imports `firebase-auth.js` via `dart:js_interop` `importModule` only when `/admin` mounts; `auth_loader_stub.dart` no-op off web — ADR-125)
    app_check_providers.dart selectAppCheckPlan (reCAPTCHA Enterprise web / Play Integrity / App Attest / debug); ensureAppCheckActivated() (lazy, ADR-037, deferred with /ask)
    assistant_model.dart    FirebaseAssistantModel (AssistantModel on Firebase AI Logic, imported only by /ask) — PR #19
    content_repository.dart ContentRepository (interface), SeedRepository, FirestoreRepository,
                            normalizeFirestoreValue/normalizeDoc
    stream_watchdog.dart    watchWithFallback<T> bounded stream watchdog with optional refreshServer (PR 6D / ADR-089, PR 6F-1 / ADR-091)
    seed_data.dart          SeedData: typed view over assets/seed/seed.json
    admin_repository.dart   AdminBackend (interface; `media`), AdminRepository (Firestore+Auth), AdminDoc, AdminRoles
    media_repository.dart   MediaRepository, FirestoreMediaRepository & ReadOnlyMediaRepository (Source.cache first, ADR-091),
                            MediaCache (in-memory LRU), EncodedImage
    url_image_cache*.dart   UrlImageCache (conditional import: IO = async 50 MB LRU sha256 disk cache + 30-entry in-memory LRU in cacheDir/url_images with 25 s timeout, 5 MB max single file, captive-portal/magic-byte check, amortized eviction; stub/web = 0 B no-op — ADR-091)
    image_processing.dart   prepareUpload/compressDecoded; codecs image_codec/image_codec_web.dart (canvas, WebP)
                            and image_codec_io.dart (`image` package, JPEG) via conditional import
    local_notifications*.dart LocalNotifier, PlatformLocalNotifier (flutter_local_notifications wrapper, channels, exact alarms) — ADR-058
    push_messaging*.dart    PushMessaging (conditional imports: io = FirebaseMessaging background handler + 100-nid ring buffer + event:X slot sharing; stub/web = no-op) — ADR-059
    web_push_repository.dart WebPushRepository (deferred chunk, push_queue batch writes with meta/push_rate throttle, 4-step retry with HTTP Date sync) — ADR-060
    readings_store.dart     ReadingsStore (shared via `readingsStoreProvider`, connectivity fail-fast, combined 8s Tier 1/Tier 2/Tier 3 timeout, lightweight `hasFreshCachedReadings` presence check, bounded parallel Cairo 11-day WorkManager `prefetchUpcomingDays` capped at 4 concurrent requests, bounded 3-day Cairo idle foreground prefetch on web/iOS via `readingsIdlePrefetchProvider`, automatic pruning) — ADR-058, ADR-091, ADR-167, ADR-168
    app_updater*.dart       AppUpdater, PlatformAppUpdater (resumable streaming download, Range resume, SHA-256 validation, FileProvider install) — ADR-058
  state/providers.dart      all Riverpod providers (see below)
  state/readings_providers.dart shared application-scoped connectivity-aware readingsStoreProvider with ref.onDispose(store.close) — ADR-167, ADR-168
  state/notify_providers.dart localNotifierProvider, notifyPlannerProvider (debounced planner, WorkManager replenishment & unmetered 11-day readings prefetch with try/finally ReadingsStore.close()) — ADR-058, ADR-091, ADR-167
  core/                     theme.dart (AppColors, buildTheme), l10n.dart (_strings, tr/pick/isAr),
                            launch.dart (openUrl, callPhone, openWhatsApp, maps URLs), document_lang*.dart,
                            locale_storage*.dart (LanguageStore: localStorage on web, SharedPreferences on IO, ADR-058)
  ui/pages/                 one file per public route; item_detail_page.dart (ItemDetailPage) serves the 7 detail
                            routes; readings_page.dart (/readings/<date>); notification_health_page.dart (/notifications/battery)
  ui/widgets/               item_image (ItemImage, MediaImageView, showImageViewer), app_shell, app_shell_nav, alert_banner (AlertBanner, watchCustomLinkSlugs), cards (LiturgyCard, NextMassCard, DirectoryCard,
                            ActionChipButton, cardDetailPath, DetailTapArea, DetailsLink, CardImageLead), common
                            (PageBody, PageHeader, CustomizablePageHeader, PageIntro, SectionTitle, ResponsiveGrid,
                            Skeleton*, EmptyState, ErrorState, AsyncSection, PendingConfirmationNote,
                            SampleBadge, Pill, IconLine, TimeRangeText, Footer), feature_gate, map_embed*,
                            deferred_loader (DeferredLoader: spinner → page, bundle-scoped auto-reload with 4 s bound on stale chunk mismatch + reload-on-stale Retry, then ErrorState), assistant_gate,
                            coptic_cross, update_banner (UpdateBanner, UpdateSheet)
  ui/admin/                 admin_page (sign-in, role check, dashboard shell), admin_schema (FieldDef,
                            CollectionDef, adminCollections, churchInfoDoc), doc_editor (generic form),
                            collection_list, features_doc_shell, features_editor, features_editor_shared,
                            banner_editor, appearance_editor, admin_section_card, screen_header
                            (AdminScreenHeader, AdminSelectionController, BulkSelectionShell,
                            AdminSearchField), notifications_admin (NotificationsAdminSection, schedule
                            CRUD, template preview, health card, sent log — ADR-059), admin_screens
                            (overview, church info, messages, admins), admin_validators
                            (export-only barrel re-exporting validators/{admin_input_parsers,
                            admin_editor_helpers, admin_duplicate_and_slug, admin_notify_validators,
                            admin_field_validators, admin_block_validators, admin_doc_validator})
tool/
  cf_push_worker.js         Cloudflare Worker cron-only sender & readings syncer (4 crons, pure Web-API, RS256 JWT, <= 25 subrequests) + `POST /assistant` — ADR-059, ADR-060, ADR-063
  assistant_worker.js       `POST /assistant` handler for Android (Firebase RS256 JWKS with strict `kid` validation, `If-None-Match` + fingerprint unchanged-key KV-write skip, cross-isolate `fetchedAtMs` cooldown, and graceful `PUSH_KV` quota fallback with PII-free Sentry warning) — ADR-154
  worker_sentry.js          Shared PII-scrubbed Sentry `/api/<projectId>/store/` helper for Worker modules (ADR-034)
  readings_syncer.js        Daily Katameros & Synaxarium ingestion module (pure Web-API, 18:00 Cairo rollover, Firestore REST + PUSH_KV) — ADR-063
  push_sender.js            Node 22 CLI & GitHub Actions fallback sender (tool/push_sender.js --dry-run) — ADR-059
  firestore_rest.js         Lightweight Firestore REST client for batchGet and commit transactions — ADR-059
```

Rule of thumb: **business logic goes in `lib/domain/` as pure Dart with tests**; widgets only render and call it.

```mermaid
flowchart TD
  subgraph UI[ui/ pages, widgets, admin]
    P[Public pages] --> W[widgets]
    A[Admin dashboard]
  end
  UI --> S[state/providers.dart<br/>Riverpod]
  S --> D[domain/ pure Dart<br/>models, schedule, rules, features]
  S --> R[data/ ContentRepository]
  A --> AR[data/AdminRepository<br/>AdminBackend]
  R -->|isLive| FS[(Cloud Firestore<br/>offline persistence)]
  R -->|fallback| SEED[[assets/seed/seed.json]]
  AR --> FS
  AR --> AUTH[Firebase Auth]
  P -->|/ask| AI[Firebase AI Logic<br/>Gemini 3.1 Flash-Lite<br/>(admin-editable model)]
  AI -.App Check.-> AC[reCAPTCHA Enterprise / Play Integrity]
```

## Startup (`lib/main.dart`)

0. `main()` = `ErrorReporting.run(_start)` (PR #24, ADR-034; deferred in P1, ADR-122): with a Sentry DSN (release builds, or
   `--dart-define=SENTRY_DSN=…`), installs temporary `FlutterError.onError` / `PlatformDispatcher.onError` handlers
   (plus `runZonedGuarded` on web and `appRunner` error capture) so early uncaught errors buffer into the pre-init
   queue while `appRunner()` (`_start()`) runs immediately without blocking boot; Sentry initializes after the first
   Flutter frame (+500 ms) via `SentryFlutter.init` (restoring the true original handlers right before handoff), syncs
   `ErrorReporting.route`, flushes up to 16 buffered pre-init captures, activates the Sentry JS gate on web, and
   skips/closes if `ErrorReporting.gate` turns off beforehand. Without a DSN `_start()` simply runs. Never throws
   because of Sentry.
1. `WidgetsFlutterBinding.ensureInitialized()`, `ensureWebSemantics()` (calls `installWebSemanticsScrollGuard()` from `lib/core/semantics_scroll_guard*.dart` to preserve `flt-semantics` scroll offsets across DOM re-insertions — ADR-227 — and `SemanticsBinding.instance.ensureSemantics()` when `kIsWeb`, retaining `_webSemanticsHandle` — ADR-084; decorative visuals are excluded via `ExcludeSemantics` and only 0–1 action cards / static text sub-blocks use `MergeSemantics` while multi-action cards keep each action separately focusable — ADR-127), `usePathUrlStrategy()`, `CairoTime.ensureInitialized()`.
2. `Future.wait([SeedData.load(), bootstrapFirebase(), initLanguageStore(), initInstallStore(), initPushStore()])` — never throw;
   `bootstrapFirebase()` configures Firestore offline persistence via `firestoreSettings(isWeb: kIsWeb)` (40 MB cache + `WebPersistentMultipleTabManager` on web so concurrent tabs share the IndexedDB lease without `failed-precondition`/`b815` assertions — ADR-078; 100 MB cache on native platforms — ADR-091). On web, `web/index.html` sets `window.flutterfire_ignore_scripts = ['messaging', 'auth']` so `Firebase.initializeApp()` skips `firebase-auth.js` during public boot; `isDeferredAuthInitFailure(...)` (`firebase_bootstrap.dart` + `firebase_bootstrap_auth_web.dart`) keeps `FirebaseStatus.available = true` when `[DEFAULT]` exists and only deferred `FirebaseAuthWeb` initialization fails (ADR-125);
   on native IO platforms `initPushStore()` preloads `SharedPreferences` and queries the OS notification permission state.
3. On native non-web platforms (`Android`, `iOS`, `macOS`, `Linux`), `LocalNotifier().initialize()` runs before
   `runApp`, checks `getLaunchPayload()` to queue cold-start notification routes via `navigateToNotification`, and
   refreshes permission (`Android`, `iOS`, and `macOS` support scheduled notifications, while `Linux` skips `zonedSchedule` due to plugin limitations); on `Android`/`iOS` `PushMessaging.initialize(...)` registers foreground/background FCM handlers with foreground APNS alert banners disabled on iOS so `fln.show` never duplicates them;
   `Workmanager` initializes on Android only, keeping `church_portal_replenish_task` on `NetworkType.notRequired` and adding `church_portal_readings_prefetch` (`NetworkType.unmetered`, `ExistingPeriodicWorkPolicy.keep`) for 7-day readings prefetch (iOS replenishes its 64-entry pending cap on app resume).
4. Repository choice: `status.available ? FirestoreRepository(db, seed) : SeedRepository(seed)`; `adminAuthLoadedProvider` (`autoDispose`, `retry: null`, `ErrorState` retry in `AdminPage`) and `adminRepositoryProvider` (`autoDispose`) live in deferred `lib/ui/admin/admin_page.dart` (`AdminRepository` initializes only after `ensureFirebaseAuthLoaded()` when Firebase is available; otherwise `/admin` shows `adminUnavailable`).
5. `ProviderScope(overrides: [firebaseStatusProvider, repositoryProvider, mediaRepositoryProvider])`.
6. `ChurchPortalApp` watches `contentReadyProvider` (`firstContentArrived`: `settings/church` and `featuresReadyProvider` —
   ungated on `dailyVersesProvider` since PR 6G / ADR-088) and, two frames after it turns true, calls
   `ContentReady.signal()` → `app-content-ready` on `window`, which hides the `web/index.html` loading screen (ADR-038;
   cap 9 s after `flutter-first-frame`). `ContentReady.whenSignalled` (completes immediately when `signal()` fires, or
   off-web / if already signalled, bounded by `ContentReady.maxWait` = 9 s, aligned with `web/index.html`'s splash cap) and `ContentReady.whenIdle` (after
   `signal()` + `600 ms` fade + `requestIdleCallback` up to `2 s` / `2.5 s` safety timer, so up to ~`11.6 s`–`12.1 s` worst case from first access or `9.6 s` without `requestIdleCallback`) gate repeating boot tickers on web so zero
   continuous animation frames run invisibly behind `#splash` (`ADR-129`): `SkeletonBox` and `BootSafeSpinner`
   (`FeatureGate` / `DeferredLoader`) wait on `whenSignalled`, while `HeroStage`, `_PulseDot`, the hero video source,
   the CSS/canvas ambient layer, and `dailyVersesProvider` (`dailyVersesIdleGateProvider` — `ADR-126`) wait on
   `whenIdle` (with `ContentReadyWaiter` guarding one-shot registration and `resetForTest()`/`debugIsWebOverride` for tests).

## Error reporting — Sentry (`lib/data/error_reporting.dart`, PR #24, ADR-034)

- **DSN** (`AppConfig.sentryDsn` → `resolveSentryDsn` in `lib/domain/error_privacy.dart`): `--dart-define=SENTRY_DSN`
  wins (empty value = off); otherwise **release** builds use the public project DSN `AppConfig.sentryDefaultDsn`
  (org `kerollos-0e`, project `church-portal`, EU region `ingest.de.sentry.io`); debug / profile builds and tests
  without the define report nothing. **environment** `SENTRY_ENVIRONMENT` define → `production` (main deploy),
  `preview` (PR previews), `ci` (CI build), else `production` (release) / `debug`. **release**
  `church-portal@<APP_VERSION>+<GIT_SHA[0:7]>` (CI passes both; otherwise the SDK's `church_portal@1.0.3+4`).
- **Admin switch** `settings/features.errorReporting` (default on) → `errorReportingSwitchProvider` → watched in
  `ChurchPortalApp.build` → `ErrorReporting.gate.update(...)`. On Firestore the bundled seed's copy of
  `settings/features` (seeding check unanswered, or no doc) does not set it (`errorReportingSwitch`), so early events
  wait for the stored value or the gate's patience. `beforeSend` **awaits** the switch (≤ 10 s, then the
  default) and returns null while it is off; turning it off also calls `Sentry.close()` (stops the JS / native
  handlers); turning it back on applies from the next visit / app start.
- **Privacy** (`scrubEvent` / `scrubBreadcrumb`): `sendDefaultPii: false`; user, server name, cookies, request body,
  headers (except User-Agent), `extra` and custom contexts removed; URLs and the `route` tag lose their query string
  and fragment and strip any URL `userinfo` credentials (`scheme://user:pass@host` → `scheme://host`, `#218`);
  exception values / messages / log breadcrumbs pass `scrubText` (URL credentials stripped globally, e-mails → `[email]`, 7+ digit runs incl.
  Arabic-Indic → `[number]`); `ui.*` (tap) breadcrumbs and user-interaction breadcrumbs off; only the tags `route`,
  `section`, `source`, `test` are kept. No Session Replay, screenshots, view hierarchy, release-health sessions,
  client reports, tracing or profiling. On web the Sentry **JS** SDK (loaded by `sentry_flutter` from
  `browser.sentry-cdn.com`) also reports window errors: `installSentryJsGate` (`sentry_js_gate_web.dart`) sets its
  `beforeSend` to a Promise that **awaits the same switch** (`gate.allowed`) and rebuilds the event from its JSON
  with `scrubEventJson` (same rules as `scrubEvent`); any failure drops the event (fail closed).
- **What is captured**: uncaught Flutter / platform / zone errors (SDK), Firestore stream failures in `guardSeeded`
  (`section: content:<stream>`), assistant failures (`AssistantConversation.onError` and the page's catch → an
  `AssistantFailure` with the visitor's question `redact`ed; quota / rate-limit / billing / safety rejections are not
  reported — `isUserFacingAssistantError`), contact-form submit failures as a `ContactSubmitFailure` (type + scrubbed message, never the form;
  `permission-denied` — usually the server throttle, but also any rules rejection — is tagged
  `source: permission-denied` so it can be filtered). Every capture goes through
  `ErrorReporting.capture(error, stack, section: …)`, which adds the current `route` (set in the router's redirect).
- Owners get **"Send test error"** in `/admin` → Sections & home page → Error reports (`ErrorReporting.sendTestEvent`,
  tag `test: true`).

## Offline / seed fallback (`lib/data/content_repository.dart`)

```mermaid
flowchart LR
  start([stream subscribed]) --> q{settings/church exists?<br/>get, 8 s timeout}
  q -- no / error --> seed[yield seed value<br/>_markFallback true]
  q -- yes --> live[Firestore snapshots]
  seed --> live
  live -- value, seeding confirmed --> ok[yield live value<br/>_markFallback false]
  live -- value, not confirmed --> skip[keep the seed]
  live -- error --> seed2[yield seed value<br/>_markFallback true]
```

- `SeedRepository`: every stream emits the bundled value once; `servingSeed` is always true; `submitContact` throws
  `ContactUnavailableException`.
- `SeedGate` (`FirestoreRepository._gate`): `settings/church` existence check; probes `Source.cache` first and resolves `true` immediately when cached without firing a redundant `Source.server` `.get()`, relying on `settings()`'s live `snapshots()` listener to refresh `settings/church` and confirm seeding (cold-start cache misses still fall through to `Source.server` for unseeded DB detection). Only a positive answer is cached (a missing doc or failed/timed-out read is re-checked by the next subscription or live value). If the DB is not seeded, **every** stream serves the seed.
- `_guard(key, live, fallback, confirms:)` → `guardSeeded` (a `StreamController`, so a cancel takes effect at once;
  unit-tested in `test/content_guard_test.dart`): per-stream fallback on errors; `servingSeed` (a `ValueNotifier`) is true
  while any stream is on the seed → the `Footer` shows «تعرض البيانات المحفوظة مع التطبيق / Showing bundled content».
- **Recovery (PR 1, BUG-05):** when the seeding check fails or times out (cold start, weak signal), the stream yields
  the seed **and stays subscribed** to the live query. Each live value re-checks seeding; when that check succeeds,
  or still cannot answer but the value itself proves its own data exists (`confirms`: a non-empty collection, or an
  existing `settings/church`; it never vouches for other streams), live values replace the seed and
  `_markFallback(key, false)`. A known-unseeded database
  (`settings/church` absent) keeps serving the seed until a later check finds the marker. A stream cancelled while on the seed clears its fallback mark
  (`finally`), so the banner is never stranded.
- **Seeding proof shared by every stream (PR #30, ADR-038):** the `settings/church` listener calls
  `SeedGate.markSeeded()` whenever its snapshot shows the document (and a successful check does the same);
  `SeedGate.whenSeeded` then releases every stream still unconfirmed — it emits the live value it was holding back
  (or lets the next one through) and cancels a pending delayed custom fallback. Without it, a stream whose only
  snapshot cannot vouch for itself (a missing optional doc such as `settings/contact` → code defaults, or an empty
  collection — Firestore does not re-emit an unchanged result) stayed on the seed for good after a timed-out /
  "client is offline" check, keeping the footer note on. `check()` returns the latest state, so a late negative /
  failed read never undoes the proof.
- **Live query first, then the gate (PR #30 follow-up, ADR-038):** `guardSeeded` subscribes to the live query
  immediately; values that arrive before the seeding answer wait in `onData` for it (`SeedGate.check()` also returns
  as soon as `whenSeeded` fires). The custom-content fallback delay (`customFallbackDelay`, 13 s) counts from that
  subscription and fires only after the gate has said "not seeded / could not tell"; on a seeded database custom
  content never falls back to the empty list. A missing `/section/<x>` / `/page/<x>` now settles in ≤ ~13 s on a
  stalled connection (was 15–24 s), a missing item in a built-in collection in ≤ 8 s.
- **Settings docs prove themselves (PR #23):** `settings/features`, `settings/contact` and `settings/assistant`
  have `confirms: !identical(v, <code default>)` like `settings/church`: a stored doc replaces the default even while
  the seeding check cannot answer (before, `/contact` kept the four default types in that case).
- **Custom content waits for loaded data (PR #23, ADR-033, PR 6F-1 / ADR-091, PR 6F-2 / ADR-092):** `categories`, `entries` and `pages` have no bundled
  copy, so `FirestoreRepository._custom` (a) listens with `includeMetadataChanges: true` through `settleFirst`
  (`LiveReading {value, provisional: isFromCache, changed: docChanges.isNotEmpty}`): empty cache readings wait up to `customPatience` (8 s), while non-empty cache readings settle in `nonEmptyCachePatience` (1.5 s) before emitting the held reading or `Source.cache` fallback (and PR 6F-2 wired `FirestoreRepository(..., isOffline: () => !connectivity.isOnline)` in `lib/main.dart` via `ConnectivityEnv` so offline + non-empty cache settles at `0 ms`), after which only readings that changed something pass;
  and (b) calls `guardSeeded(..., fallbackDelay: customFallbackDelay)` (13 s: longer than the 8 s patience + the 4 s
  `customCacheRead`, so the held / cached list always reaches the guard first), so an unanswered seeding check no
  longer emits the empty fallback at once; the delayed fallback is also deferred while a live value's seeding
  re-check is in flight, and goes out only if that re-check rejects the value. Result: `/section/<slug>` and `/page/<slug>` stay on their loading skeleton until the data
  has loaded (never a premature «هذه الصفحة غير متاحة حاليًا» even offline on an empty cache), and non-empty cached custom lists render quickly without an 8 s skeleton. Unit tests: `test/live_loading_test.dart`.
- Timestamps are normalised to UTC `DateTime` (`normalizeFirestoreValue`) before `fromMap`.
- **Bounded stream watchdog (`lib/data/stream_watchdog.dart`, PR 6D / ADR-089, PR 6F-1 / ADR-091, PR 7.3 / ADR-103):** `FirestoreRepository` wraps all seeded collections (`_col`: `alerts`, `meetings`, `activities`, `facilities`, `priests`, `milestones`, `saints`, plus `seasons` and `liturgies` via `_watchTimeSensitiveCol`) and `settings()`/`features()` with `watchWithFallback` (`streamWatchdogTimeout = 8 s`), keeping `_custom` on `settleFirst`:
  - `settings()` / `features()`: after 8 s without live emission, reads `Source.cache` (4 s timeout), else falls back to `seed.settings` / `seed.features` (`_markFallback`) and keeps the live stream subscribed so late updates recover automatically; `features()` also triggers an immediate `refreshServer` (`Source.server` behind cache hits) so kill-switches and app-update build settings never stay on stale cache alone once connectivity returns.
  - All 9 seeded collections (`liturgies()`, `seasons()`, and `_col()` via `_watchTimeSensitiveCol`): emit warm non-empty cache immediately (`0 ms`), initiate `gate.check()` on listen and verify `settings/church` before accepting non-empty server snapshots on an unconfirmed gate (so partial mid-seed uploads stay behind `seed`), hold back empty `isFromCache` snapshots via `snapshots(includeMetadataChanges: true)` so a cold offline empty cache triggers the watchdog; on stall, read `Source.cache` (4 s timeout, preserving optional `sort`, and guarding against setting the seed mark after cancellation), and on cache miss emit `TimeoutException` (`onMissError` -> `'—'` / `ErrorState` + Retry, never seed values as if live; `AlertBanner` still ignores errors silently via `.value`; an explicitly unseeded database with `_gate.markerAbsent == true` still serves the seed), keeping the live listener active for automatic recovery.
- `settings/features` missing → `seed.features` (all sections on).
- `seed_firestore.js` writes `settings` **last** so an interrupted seed never marks the DB as seeded.

## Riverpod providers (`lib/state/providers.dart`)

| Provider | Type | Notes |
|---|---|---|
| `firebaseStatusProvider` | `Provider<FirebaseStatus>` | overridden in `main` |
| `repositoryProvider` | `Provider<ContentRepository>` | overridden in `main` (throws if not) |
| `adminAuthLoadedProvider` | `FutureProvider<bool>` (in deferred `admin_page.dart`) | awaits `ensureFirebaseAuthLoaded()` when `firebaseStatusProvider.available` is true (`false` otherwise) — ADR-125 |
| `adminRepositoryProvider` | `Provider<AdminRepository?>` (in deferred `admin_page.dart`) | constructs `AdminRepository` once `adminAuthLoadedProvider` resolves `true`; null when loading or Firebase unavailable |
| `mediaRepositoryProvider` | `Provider<MediaRepository?>` | overridden in `main` with `admin.media`; null → inline images show placeholders |
| `settingsProvider` | `StreamProvider<ChurchSettings>` | `settings/church` |
| `featuresStreamProvider` | `StreamProvider<FeatureSettings>` | `settings/features` |
| `featuresProvider` | `Provider<FeatureSettings>` | value or `FeatureSettings.defaults` (all on) |
| `featuresReadyProvider` | `Provider<bool>` | true once the features stream has a value or error; `FeatureGate` waits on it |
| `alertsProvider`, `liturgiesProvider`, `meetingsProvider`, `activitiesProvider`, `facilitiesProvider`, `priestsProvider`, `milestonesProvider`, `saintsProvider` | `StreamProvider<List<T>>` | wrapped by `_public` → `publicItems` (drops `visible == false`, stable sort by `order`) |
| `rawCategoriesProvider`, `rawPagesProvider` | `StreamProvider<List<…>>` | `categories` / `pages` streams used by `CategoryPage` / `CustomPageView` (missing, hidden, or unscheduled slugs render `ContentUnavailable`; `NotFoundPage` is reserved for unknown routes) |
| `categoriesProvider`, `customPagesProvider` | `StreamProvider<List<…>>` | PR #18: `categories` / `pages` through `publicCategories` / `publicPages` (visible, valid slug, unique, by `order`); empty when the collections do not exist |
| `entriesProvider` | `StreamProvider<List<CategoryEntry>>` | every entry; pages filter with `entriesOf` |
| `donationsProvider` | `StreamProvider<List<DonationCategory>>` | ADR-228: `donations` through `publicDonationCategories` (visible, non-blank `titleAr`, by `order`); empty in seed mode |
| `contactSettingsProvider` | `StreamProvider<ContactSettings>` | `settings/contact`, code defaults when missing (and in seed mode) |
| `assistantSettingsProvider` | `StreamProvider<AssistantSettings>` | `settings/assistant`, code defaults when missing (and in seed mode) — PR #19 |
| `assistantModelProvider` | `Provider<AssistantModel>` (in `ui/pages/assistant_page.dart`, deferred chunk) | `FirebaseAssistantModel`; overridden with a fake in tests — PR #19 |
| `seasonsProvider` | `StreamProvider<List<Season>>` | **not** filtered (seasons have no `visible`/`order`) |
| `nowProvider` | `StreamProvider<DateTime>` | ticks every 30 s (single underlying clock stream; consumers use scoped providers or `nowProvider.select`) |
| `cairoDateProvider` | `Provider<DateTime>` | Cairo midnight instant via `nowProvider.select`; date-only widgets rebuild only at Cairo midnight |
| `seasonsScheduleNowProvider` | `Provider<DateTime>` | boundary-scoped clock over `seasonsScheduleStateKey` (Cairo date + active season `startsAt`/`endsAt`/`announceFrom`) |
| `visibleAlertsProvider` | `Provider<List<Alert>>` | visible public alerts scoped by `alertsScheduleStateKey` (`AlertBanner` rebuilds only on alert visibility transitions) |
| `nextMassProvider` | `Provider<NextMassResult>` | shared `computeNextMass` result (`MassSchedulePage` selects `r.next == null`) |
| `siteSearchIndexProvider` | `Provider<SiteSearchIndex>` | memoized pre-normalized search index (`lib/domain/site_search.dart`), rebuilt only on collection, feature, date, or schedule boundary changes |
| `todaySettingsProvider` | `Provider<TodaySettings>` | `featuresProvider.today` (ADR-039/040; no extra listener) |
| `liturgicalDayProvider` | `Provider<LiturgicalDay>` | now + day start (fixed 18:00 / sunset at `settings/church` lat/lng) |
| `dailyVersesIdleGateProvider` / `dailyVersesProvider` | `Provider<Future<void> Function()>` / `FutureProvider<List<Verse>>` | Loads `assets/verses/daily_verses.json` (`162.6 KB`) after `ContentReady.whenIdle` on web (`kIsWeb`, immediate off-web; overridable in tests; capped by `ContentReady.maxWait` = 9 s) so it never competes with `app-content-ready` under normal load (`ADR-126`, aligned `ADR-129`) |
| `homeDeferredIdleGateProvider` | `Provider<Future<void> Function()>` | Idle gate for below-the-fold `HomePage` Firestore listeners (`milestones`, `saints`, featured pages, custom directory categories): waits for `ContentReady.whenIdle` on web and post-first-frame off-web (or immediate activation via `ViewportVisibility` when scrolled near); overridable in tests |
| `synaxariumSourceProvider` / `synaxariumProvider` | `Provider` / `FutureProvider<SynaxariumData>` | `/data/today.json` after `ContentReady.whenIdle`, device-cached; empty in seed mode (ADR-040) |
| `topEventProvider` | `Provider<TopEvent?>` | `resolveTopEvent` (church event > Katameros > computed feasts) |
| `assistantVisibleProvider` | `Provider<bool>` | `features.enabled(assistant) && fb.available && fb.appCheckActive && settings.assistantEnabled` |
| `languageStoreProvider` | `Provider<LanguageStore>` | `PlatformLanguageStore` (`lib/core/locale_storage.dart`): `window.localStorage['church_portal_lang']` on web via `package:web` (conditional import, errors swallowed), no-op on Android/iOS; overridden in tests |
| `localeProvider` | `NotifierProvider<LocaleNotifier, Locale>` | initial = `LocaleNotifier.initialLocale(Uri.base, saved)`: explicit `?lang=en`/`?lang=ar` → saved choice → `ar`; `toggle()`/`set()` = visitor's choice (URL follows, choice saved in the `LanguageStore`), `syncFromUrl()` = the URL asked (no rewrite, not saved), `consumeUserChange()` read once by the router. A saved English choice on a parameter-free URL makes the first redirect add `?lang=en` |
| `connectivityEnvProvider` | `Provider<ConnectivityEnv>` | overridden in `main` (`connectivity_env_web.dart` via `window.navigator.onLine` + `online`/`offline` events; `connectivity_env_io.dart` via `connectivity_plus`; `connectivity_env_stub.dart` fallback) — PR 6F-2 / ADR-092 |
| `connectivityProvider` | `StreamProvider<bool>` | emits `connectivityEnv.isOnline` then live `onOnlineChanged` transitions (`OfflineBanner`, admin write guard hint, FCM retry trigger) |
| `contactQueueProvider` | `NotifierProvider<ContactQueueNotifier, ContactQueueState>` | tracks queued/failed offline contact submissions via `ContactSubmissionRequest` and explicit `ContactQueueState` transitions (`asSent`, `asPending`, `asFailed`, `withUnverifiedPrevious`), caches `SharedPreferences.getInstance()` in `PendingContactMarkerStore` to persist a minimal `msgId` + `timestamp` restart marker (`contactPendingMarkerKey`, never PII/message text), verifies pending writes via `verifyPendingContactWrites()` (`hasUnverifiedPrevious`), preserves `ContactDraft`, surfaces late security-rule rejections (`pendingCommit`), and blocks duplicate Send while `hasPendingWrites` |
| `routerProvider` | `Provider<GoRouter>` (in `router.dart`) | |

## Routing (`lib/router.dart`)

- `GoRouter(initialLocation: '/')`, **path URL strategy** (`/mass-schedule`, not `/#/mass-schedule`). Firebase
  Hosting rewrites every extension-less path (`^/[^.]*$`, ADR-037) → `/index.html` (`firebase.json`), so deep links
  and reloads work; a second rewrite covers `/section|page/<slug>` and the item detail prefixes, so a slug or id
  with a dot still loads.
- **Two-way `?lang=` sync** (PR 2 of the review plan, BUG-07) — pure rules in `resolveLangSync(uri, english:,
  userToggled:, fromPlatform:)`:
  - EN/ع toggle (`LocaleNotifier.consumeUserChange()`), or a refresh of the same URL (`lastSyncedUri`): the URL
    follows the language (`_syncLangQuery`: `lang=en` in English, no parameter in Arabic).
  - explicit `?lang=en` / `?lang=ar` (deep link, shared or in-app link, Back/Forward): the **language follows the
    URL** (`syncFromUrl`, scheduled in a microtask because the redirect may run during build); `lang=ar` is dropped
    (Arabic is the canonical, parameter-free URL).
  - no `lang` while English: a URL reported by the platform (browser Back/Forward, address bar, Android deep link —
    detected by `_PlatformRouteObserver`, a `WidgetsBindingObserver` registered before go_router's that flags
    `didPushRouteInformation`) means Arabic; in-app `context.go('/x')` keeps English and adds `lang=en`.
  `refreshListenable` is a `ValueNotifier` bumped by `ref.listen(localeProvider)` so redirects re-run on a language
  change without rebuilding the router.
- A `ShellRoute` wraps all public pages in `AppShell(location, child)`; each page is built by `_page(state, child)` =
  `NoTransitionPage(child: FeatureGate(key: ValueKey(s.uri.path), path: s.uri.path, child: child))`.

| Route | Widget | Gate (`routeSections` in `features.dart`) |
|---|---|---|
| `/` | `HomePage` | none (always on) |
| `/about` | `pages.aboutPage()` (`AboutPage`, deferred on web) | any of history, saints, priests, departedPriests, or `showAboutMilestones` |
| `/mass-schedule` | `pages.massSchedulePage()` (`MassSchedulePage`, deferred on web) | schedule |
| `/church-education` | `pages.educationPage()` (`EducationPage`, deferred on web) | meetings |
| `/church-activities` | `pages.activitiesPage()` (`ActivitiesPage`, deferred on web) | activities |
| `/public-services` | `pages.publicServicesPage()` (`PublicServicesPage`, deferred on web) | services |
| `/contact` | `pages.contactPage()` (`ContactPage`, deferred on web) | any of contactInfo, socials, contactForm |
| `/search` | `pages.searchPage()` (`SearchPage`, deferred on web) | none (excludes switched-off sections) |
| `/notifications` | `pages.notificationsPage()` (`NotificationsPage`, deferred on web) | `pushSettings.enabled` |
| `/ask` | `AssistantGate` → `pages.assistantPage()` (`AssistantPage`, deferred on web) | assistant (+ both check `settings.hasError && !settings.hasValue` before `isLoading` and expose `ErrorState` retry) |
| `/notifications/battery` | `pages.notificationHealthPage()` (`NotificationHealthPage`, deferred on web, Android-only) | redirects to `/notifications` on web/iOS (query preserved) |
| `/readings/:date` | `pages.readingsPage()` (`ReadingsPage`, deferred on web) | always enabled |
| `/church-education/:id` | `pages.itemDetailPage(DetailKind.meeting)` (deferred on web) | meetings (prefix-aware `sectionsForPath`) |
| `/church-activities/:id` | `pages.itemDetailPage(activity)` (deferred on web) | activities |
| `/public-services/:id` | `pages.itemDetailPage(facility)` (deferred on web) | services |
| `/about/priests/:id` | `pages.itemDetailPage(priest)` (deferred on web) | any of priests, departedPriests (+ the page checks the section matching the father's status) |
| `/about/saints/:id` | `pages.itemDetailPage(saint)` (deferred on web) | saints |
| `/about/milestones/:id` | `pages.itemDetailPage(milestone)` (deferred on web) | milestones |
| `/section/:slug` | `pages.categoryPage()` (`CategoryPage`, PR #18; class deferred on web while shared helpers stay in main) | customSections (+ the category's own `visible`) |
| `/page/:slug` | `pages.customPage()` (`CustomPageView`, PR #18, deferred on web) | customPages (+ the page's own `visible`) |
| `/admin` (`AppConfig.adminPath`) | `pages.adminPage()` (`AdminPage`, deferred on web, `fullScreen` placeholder) | outside the shell, not gated, not linked anywhere public |
| `/activities` | redirect → `/church-activities` (query preserved) | — |
| `/priests` | redirect → `/about` (query preserved) | — |
| `/notices` | redirect → `/notifications` (query preserved) | — |
| `/donations` | redirect → `/page/donations` (query preserved) | — |
| anything else | `errorBuilder` → `AppShell` + `NotFoundPage` ("Page not found" + Back home) | — |

`FeatureGate` shows a spinner (`Key('featuresLoading')`) until `featuresReadyProvider`, then the page or
`SectionUnavailable` («هذا القسم غير متاح حاليًا» + Back to home).

**Public Redirects (PR #83):** Canonical shortcuts redirect cleanly with query strings preserved: `/activities` → `/church-activities`, `/priests` → `/about`, `/notices` → `/notifications`, and `/donations` → `/page/donations`.

**Header Responsive Adaptivity & Gated Custom Navigation (`AppShell`, `app_shell.dart`):** On mid-desktop viewports (~905 px–1150 px), `AppShell` computes a dynamic maximum navigation width (`maxNavWidth = (width - titleSpacingVal - minTitleSlot - otherActionsWidth).clamp(200.0, width * 0.6)`) and scales title size down to 19 px below 1150 px, guaranteeing the start tab seal and church name maintain at least 200 px of readable breathing room without starvation or overflow. On narrow/mobile viewports (`!wide`), `AppShell` gates `customNavItems` (`categoriesProvider`, `customPagesProvider`, `entriesProvider`) via `shouldSubscribeCustomNav` so built-in routes (`/readings`, `/contact`, etc.) with a closed drawer open zero custom-content Firestore listeners; opening the drawer (or visiting `/section/*` or `/page/*`) attaches the listeners and shows an Arabic loading fallback (`loadingPage`) while loading. `customScheduleNowProvider` also respects `Sections.customPages` and `Sections.customSections` toggles so disabled sections never open Firestore listeners.

**Deferred Off-Screen Home Listeners (`HomePage`, `home_page.dart`):** Above-the-fold Home content (`settings`, `features`, `alerts`, `seasons`, `liturgies`) subscribes immediately on mount, while below-the-fold sections (`_MilestonesBlock` / `milestonesProvider`, `_PatronsTeaser` / `saintsProvider`, `_FeaturedPages` / `customPagesProvider`, and `_DirectoryBlock`'s custom categories) are wrapped in `_DeferredHomeSection`, activating only when `homeDeferredIdleGateProvider` resolves (`ContentReady.whenIdle` on web, post-first-frame off-web) or when the visitor scrolls within 400 px (`ViewportVisibility`), showing lightweight skeletons while deferred/loading.

**Map Interaction Guard (`MapInteractionGuard`, `map_embed.dart`, `map_embed_web.dart`):** On web, the keyless Google Maps iframe is initially set to `pointer-events: none` and `tabIndex = -1` covered by an interact shield (`Key('mapInteractShield')`, «اضغط للتفاعل مع الخريطة» / `mapTapToInteract`). Page wheel, touch, and Home/End/PageUp keyboard scrolling pass freely over the map until clicked. Clicking unlocks map interaction and displays a floating lock button (`Key('mapLockScrollBtn')`, «قفل الخريطة للتمرير» / `mapLockScroll`), with automatic re-locking when the mouse leaves the map bounds.

**Item detail pages** (PR #13, ADR-020): the 6 routes above are generated from `DetailKind.values`
(`'${kind.basePath}/:id'`, flat routes inside the `ShellRoute`, so the list page is not built underneath).
`ItemDetailPage` watches the collection's existing stream provider (`meetingsProvider` … `milestonesProvider`) and
finds the item by id — **no extra Firestore read**; only inline gallery / cover bytes (`media/{id}`) are fetched,
through `MediaCache`, when the page mounts. `detailStateFor` (pure, `domain/item_detail.dart`): missing, hidden
or `detailsEnabled` explicitly `false` (missing = on since PR #14, ADR-021) → «هذه الصفحة غير متاحة حاليًا» (`Key('itemUnavailable')`) with a
Back-to-section button, `noindex`; a priest whose status section is off (departed father while `departedPriests`
is off, serving while `priests` is off) → `SectionUnavailable`, `noindex`; otherwise the page, indexable with its
canonical URL (`setDocumentRouteMeta(path: detailPathFor(kind, id), …)`, called after `FeatureGate`'s so it wins).
Detail URLs are in the deployed `sitemap.xml` since PR #30 (ADR-038): generated at deploy from Firestore with the same rule (`detailItemOpens` + `routeEnabled`, `lib/domain/sitemap.dart`).
"More in this section" (PR #14) is picked from the same already-loaded list (`pickRelated`), so it costs no read either.

**Per-route `<head>` sync** (PR #10, amends ADR-019; extended in ADR-188 and ADR-189): `lib/core/document_lang.dart` holds the pure
`kCanonicalOrigin`, `canonicalUrlForPath(path)` (`''`/`/` → origin + `/`, else origin + path without trailing `/`,
query or fragment), `formatDocumentTitle(topic:, siteName:)` (`<topic> - <siteName>`, WCAG 2.2 SC 2.4.2 / G88 / G127), `routeTitleKeyForPath(path)`, `sanitizeOgImageUrl(rawUrl)`, `DocumentHeadSpec {canonicalUrl, noIndex, title, description, ogUrl, ogImage}`, `routeHeadSpec(path:, indexable:, title:, description:, imageUrl:)` (indexable →
canonical, no `noindex`; otherwise `noindex` and no canonical, never both) and `setDocumentRouteMeta(...)`, which applies the spec through the conditional import (`document_lang_web.dart` updates `document.title` when changed and creates/updates/removes
`<link rel="canonical">`, `<meta name="robots" content="noindex">`, `meta[name="description"]`, `og:*`, and `twitter:*`; the stub is a no-op) and reports it to the
`@visibleForTesting debugOnRouteMeta` hook. `ChurchPortalApp` (`lib/app.dart`) keeps `onGenerateTitle` synced with `activeDocumentTitleForLanguage` and schedules `reapplyActiveDocumentHead` post-frame so theme or `contentReadyProvider` rebuilds never revert `document.title` to `appName`. Callers: `FeatureGate` (indexable while features load, then
`indexable: enabled`), `ItemDetailPage` (`indexable` only when the item's page is available, passing item title/description/cover), `CategoryPage`, `CustomPageView`, `ReadingsPage`, `SearchPage`, `NotificationsPage`, `AssistantGate` (`/ask`, `indexable: visible` once settings resolve), the `/admin` builder and
`errorBuilder` (`indexable: false`). `?lang=` sync (`_syncLangQuery`, `resolveLangSync`'s `lang=ar` branch) keeps
the URL `#fragment`.

**Deferred modules & isolation** (PR 3, ADR-058, ADR-060, ADR-061, ADR-077, ADR-092, ADR-123):
To protect the web initial load budget (`main.dart.js` gzip -9 ceiling `<= 1,162,000 B`), secondary routes and modules are deferred (`deferred as`) via conditional import in `lib/router.dart` (`router_pages_stub.dart` on native/tests using `DeferredLoader(..., immediate: true)` vs `router_pages_web.dart` on web via `dart.library.js_interop`), keeping `main.dart.js` focused on `HomePage`. Non-public dependencies are excluded from the main entrypoint. Note: `category_page.dart` is imported deferred in `router_pages_web.dart` but stays untracked in `DEFAULT_DEFERRED_MODULES` because `home_page.dart`, `app_shell.dart`, and `common.dart` synchronously use its shared helpers (`CustomPageCard`, `categoryIcon`, `BuiltInSectionPages`). The CI sourcemap guard (`tool/check_web_bundle.mjs`) tracks **20** deferred modules plus **13** forbidden main-bundle sources:
1. `ui/admin/admin_page.dart` (`admin_page`): full admin dashboard (declares `adminAuthLoadedProvider` and `adminRepositoryProvider` inside `/admin`, awaiting `ensureFirebaseAuthLoaded()` before `FirebaseAuth.instance` and keeping both the Dart `firebase_auth` chunk and web `firebase-auth.js` out of initial public boot, ADR-125).
2. `data/admin_repository.dart`: authenticated Firestore admin repository & `firebase_auth` wrapper (chunk `/admin`).
3. `ui/admin/admin_strings.dart`: admin-only UI string table (`registerAdminStrings()`, chunk `/admin`).
4. `ui/pages/about_page.dart` (`about_page`): parish history, altars, priests, milestones, and patron saints (`/about`).
5. `ui/pages/activities_page.dart` (`activities_page`): scouts, deacon schools, choirs, and sports activities (`/church-activities`).
6. `ui/pages/assistant_page.dart` (`assistant_page`): AI assistant interface & `firebase_ai` SDK (gated behind `AssistantGate`).
7. `data/app_check_providers.dart`: `firebase_app_check` provider selection & lazy `ensureAppCheckActivated()` (chunk `/ask`; `firebase_bootstrap.dart` uses pure `isAppCheckConfigured`).
8. `ui/pages/contact_page.dart` (`contact_page`): church contact info, map, and form + date picker (`/contact`).
9. `ui/pages/custom_page.dart` (`custom_page`): admin-defined custom pages and donation blocks (`/page/:slug`).
10. `ui/pages/education_page.dart` (`education_page`): meetings and Sunday schools (`/church-education`).
11. `ui/pages/item_detail_page.dart` (`item_detail_page`): shareable item detail pages (`DetailKind.values`).
12. `ui/pages/mass_schedule_page.dart` (`mass_schedule_page`): regular liturgies and active season timetables (`/mass-schedule`).
13. `ui/pages/notifications_page.dart` (`notifications_page`): streamlined notification channel & reminder preferences (OEM battery card removed; native permissions requested reactively on switch toggle).
14. `ui/pages/public_services_page.dart` (`public_services_page`): public parish facilities (`/public-services`).
15. `ui/pages/readings_page.dart` (`readings_page`): liturgical Katameros day reader (`/readings/:date`).
16. `ui/pages/search_page.dart` (`search_page`): client-side site search (`/search`).
17. `ui/pages/notification_health_page.dart` (`health_page`): standalone OEM battery optimization diagnostics (`/notifications/battery`).
18. `ui/widgets/apk_install_guide.dart` (`apk_guide`): 5-step Android APK sideloading walkthrough bottom sheet.
19. `data/web_push_repository.dart` (`web_push`): web push token sync & Firestore queue batch writer.
20. `ui/widgets/reminder_sheet.dart` (`reminder_sheet`): reminder picker modal bottom sheet with `.ics` & calendar export.

The desktop hero also defers `ui/widgets/hero_video.dart` and `ui/widgets/hero_ambient.dart` (ADR-068). `hero_motion_flag.dart` stays in the main bundle (`heroAmbientInDom`). `HeroStage` loads those two libraries only when the desktop web hero will play; the poster stays up until the chunks arrive. Phones never load them, so mobile web does not download the mp4 or the CSS ambient layer. Also `CairoTime` loads only the generated `Africa/Cairo` tzdb chunk (`cairo_tzdata.dart`), `UpdateBanner` conditionally exports `update_banner_stub.dart` on web, and public startup uses read-only `ReadOnlyMediaRepository` (`createPublicMediaRepository`).

The routes build `DeferredLoader(loadLibrary: x.loadLibrary, builder: (_) => x.Page())` on web (`immediate: true` on non-web/tests). Sibling path transitions (e.g. between `/readings/date1` and `/readings/date2`) recreate the routed page subtree via `key: ValueKey(s.uri.path)` on `FeatureGate` in `_page` (`lib/router.dart`), with `DeferredLoader.didUpdateWidget` serving as an in-place fallback if a parent preserves the loader state. `DeferredLoader` shows a live-region accessible spinner («جارٍ تحميل الصفحة…») and an `ErrorState` with Retry on failure. On web stale-chunk mismatches (`'not loaded'`, #122 / ADR-103), `reloadStaleDeferredChunk` checks `window.navigator.onLine` and scopes the `sessionStorage` reload flag to the active `main(.<hash>)?.dart.js` script URL (`activeBundleIdFromUrls`), `DeferredLoader` bounds the reload wait to **4 s** before falling through to `ErrorState`, and tapping Retry in both `DeferredLoader` and `deferred_action.dart` checks `shouldForceReloadOnDeferredRetry(error, isOnline: ...)` (`deferred_chunk_policy.dart`, ADR-157) before invoking `forceReloadStaleDeferredChunk()` (which also checks `window.navigator.onLine`): a full page reload runs whenever online and the error is a `DeferredLoadException` (recovering both `'not loaded'` hash mismatches and `bfcache`-restored pages requesting deleted `.part.js` chunks), while offline failures retry `loadLibrary()` / `runDeferredAction()` in place so the loaded app stays active. All chunk loading failures report telemetry via `ErrorReporting.capture(e, st, section: 'deferred_chunk')`.
Deferred isolation is mechanically enforced in CI via `python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`, which fingerprints `main.dart.js` → `main.<hash>.dart.js` (+ `.map`), optional `main.dart.wasm` → `main.<hash>.dart.wasm` (`mainWasmPath`), and optional `main.dart.mjs` → `main.<hash>.dart.mjs` (`jsSupportRuntimePath`) while updating `flutter_bootstrap.js` and writing `<meta name="app-boot-assets" content='{"js":"...","wasm":"...","mjs":"..."}'>` into built HTML shells (leaving `main.dart.js_<N>.part.js` untouched — ADR-088 / ADR-237), then parses `main.<hash>.dart.js.map` (or unhashed `main.dart.js.map`) to assert `main(.<hash>)?.dart.js` `gzip -9 <= 1,162,000 B` (latest Wasm build: `1,126,402 B`, `+35,598 B` headroom; reports optional `.wasm` / `.mjs` sizes), 0 sourcemap leaks from any of the 26 tracked deferred modules or 24 forbidden main sources (`data/latest_10y.dart`, `ui/widgets/update_banner_io.dart`, `data/url_image_cache_io.dart`, `core/connectivity_env_io.dart`, `core/share_io.dart`, `connectivity_plus` — ignoring only Flutter's generated `web_plugin_registrant.dart` web stubs, `firebase_auth-`, `firebase_app_check-`, `generated_widgets_localizations.dart`, `generated_date_localizations.dart`, `generated_cupertino_localizations.dart`, `firebase_ai`, `domain/assistant_context.dart`, `bottom_sheet.dart`, `page_view.dart`, `interactive_viewer.dart`), verifies at least 6 `.part.js` chunks (observed: 150), and checks OpenType font integrity. The hero chunks are extra part files; the guard tracks the 26 modules above.

**WebAssembly / Skwasm cold-boot, idle-tier & rendering overhaul (ADR-237):**
- **Engine-aware preloading & single-fetch font handoff:** `web/boot_preload.js` (loaded in `<head>` right after `web/boot_font.js`, strict-CSP safe) reads `<meta name="app-boot-assets">` and matches `flutter_bootstrap.js` engine selection (`isBlink && supportsWasmGC && hasWebGL` → preloads `main.*.dart.wasm`, `main.*.dart.mjs`, and `canvaskit/skwasm*.{wasm,js}` without preloading `main.*.dart.js`; Safari/Firefox/fallback → preloads `main.*.dart.js` and `canvaskit/{chromium/,}canvaskit.wasm`). `web/boot_font.js` performs parallel single-fetch handoffs for both `Lalezar-Regular.ttf` (with `FontFace` registration for `#splash`) and `IBMPlexSansArabic-Regular.ttf`, restoring the original `window.fetch` reference once both are consumed (or after 30 s). Both `boot_splash.js` and `flutter_bootstrap.js` use `defer` in `web/index.html`; `web/pwa_update.js` waits for `app-content-ready` (with a 12 s post-`flutter-first-frame` fallback timer).
- **Deferred `firebase-app-check.js`:** `web/boot_splash.js` sets `window.flutterfire_ignore_scripts = ['messaging', 'auth', 'app_check']` (matching `firebase_app_check_web`'s `productNameOverride: 'app_check'` checked by `firebase_core_web` via `service.override ?? service.name`). `lib/data/app_check_loader{,_stub,_web}.dart` mirrors `auth_loader*.dart` (single-flight `importModule`, 10 s timeout, `?retry=N`), and `lib/data/app_check_providers.dart` calls `ensureFirebaseAppCheckLoaded()` inside `_activateAppCheck()` on web (`kIsWeb && plan.activate`), remaining strictly inside the deferred `/ask` chunk (`main.dart.js_192.part.js.map`).
- **Bootstrap stream prewarming & single-read doc decoding (`lib/data/content_repository.dart`, `lib/main.dart`):** `FirestoreRepository.prewarmBootstrap()` opens single `PrewarmedStream<T>` (replay-1 latest value or error) subscriptions for `settings/church` and `settings/features` before `runApp(...)` (yielding one event-loop turn on web so the browser dispatches network requests immediately); downstream `settings()` / `features()` consume them with zero duplicate listeners and cancel cleanly. `FirestoreRepository._docs` calls `d.data()` once per document and `_col` drops its redundant `.where()` pass calling `d.data()` on every document.
- **Arabic RTL App Shell & rasterized splash gate (`web/index.html`, `web/boot_splash.js`, `lib/app.dart`):** `#splash` renders a lightweight theme-neutral liturgical Arabic RTL loading screen (`#FBF3E4` canvas, seal, title, progress track — no hardcoded maroon bar or skeleton cards that clash with seasonal themes or ghost over the Hero during fade-out) with a `200ms` opacity fade (`220ms` removal timer). On web (`kIsWeb`), `_signalContentPainted()` gates `ContentReady.signal()` on `firstFrameRasterized` / `waitUntilFirstFrameRasterized` before `addPostFrameCallback` (guarded by `ContentReady.generation`), and `boot_splash.js` removes `#splash` only once both `app-content-ready` and `flutter-first-frame` have fired (cancelling the 9 s cap).
- **Priority-tiered `ContentReady` idle queue (`lib/core/content_ready{,_web,_stub}.dart`):** Adds `IdlePriority { interactive, ambient, background }` and `whenIdlePriority(...)` (with `whenIdle` aliasing `background`). Queued tasks drain one-by-one ordered by `(priority.index, enqueueSeq)` with `yieldIdle` (`requestIdleCallback` `timeout: 250` / 16 ms fallback on web; immediate off-web). Tiers: `interactive` (`scheduleWebSemantics`, `customNavIdleGateProvider`, `dailyVersesIdleGateProvider`), `ambient` (`HeroStage`, `HeroVideo`, `HeroAmbientLayer`, `_PulseDot`), `background` (`synaxariumProvider`, `readingsIdlePrefetchProvider`, `ErrorReporting._defaultWaitBeforeInit`, `AppShell` `_contactQueueWaiter` and `_webPushWaiter`). `ReadingsStore._runForegroundWindow` also yields between sequential day fetches on web (`yieldBetweenDays`, default 50 ms).
- **`ShaderMask` / `AnimatedOpacity` `saveLayer` elimination & Skwasm scroll safety:** `foldBottomFeatherIntoGradient` (`lib/ui/widgets/hero_feather.dart`) folds `BottomFeather`'s smoothstep alpha ramp directly into `heroSeasonTint`'s `LinearGradient` (`DecoratedBox`, zero `ShaderMask`). `HeroStage` (`lib/ui/widgets/golden.dart`) uses `Image.asset(..., opacity: _stillFadeAnim)` and leaves `BottomFeather` outside any local `RepaintBoundary` (avoiding Flutter 3.50.0 Skwasm `RepaintBoundary` + `ShaderMask` scroll offset drift); `_PaintedPatron` (`home_page.dart`) likewise omits `RepaintBoundary` around its `ShaderMask`. `Footer` (`common.dart`) replaces its `ShaderMask` with a `DecoratedBox` top gradient matching `context.pal.background` (`Key('footerTopFade')`). `Content-Security-Policy` `connect-src` (`firebase.json`) includes `https://maximos-domadios-church.pages.dev` and `https://maximos-domadios-church.web.app` so cross-origin first-party `/art/*.webp` saint icons decode via `XMLHttpRequest` directly inside Skwasm instead of falling back to `RawWebImage` DOM `<img>` platform views (which desync from `ClipOval` halos during mobile scroll). `_MediaImageViewState` (`item_image.dart`) uses `Image(..., opacity: _fadeAnim)` (guarding sync snap with `_inSyncSnap`), and `_AppShellState` (`app_shell.dart`) replaces `AnimatedSlide`/`AnimatedOpacity` around `SealTabHomeLink` with `SlideTransition` + `FadeTransition` around an inner `RepaintBoundary`.

**Web Push Permission Architecture & Guidance (ADR-065):**
- **User-Gesture Requirement:** Strict enforcement of zero automatic `Notification.requestPermission()` calls on initial page load. Browser notification permission is requested exclusively via user interactions: either by clicking the primary action card («السماح بإشعارات المتصفح» / "Allow browser notifications") when `permission == 'default'`, or reactively when the visitor toggles any notification channel switch.
- **Topic Queuing & Synchronization (`WebPushRepository`):**
  When permission is granted, `WebPushRepository` (deferred as `web_push`) retrieves the FCM web registration token and immediately flushes active channel topic subscriptions (`want`, `rem`, `drop`) into a Firestore `push_queue` batch document validated against `meta/push_rate`. Switch toggles or «إيقاف كل الإشعارات» (unsubscribe all) trigger `_syncWebPush` to keep topic state aligned.
- **In-App Browser & WebView Mitigation:**
  Embedded WebViews (Telegram, WhatsApp, Facebook, Instagram, TikTok, Android `; wv`) detect environments where Service Workers and PushManager APIs are blocked or volatile. `NotificationsPage` presents a high-visibility warning banner with a one-tap «نسخ الرابط للمتصفح» (Copy link) button and instructions to open the portal in standard Chrome or Safari.
- **iOS 16.4+ Standalone PWA Transition:**
  In standard Safari browser tabs on iOS, Web Push is unavailable prior to Home Screen installation; the page displays a 3-step visual "Add to Home Screen" guide. Once launched from the Home Screen (`isStandalone == true`), the page seamlessly switches to display the Web Push permission card and interactive switches.
- **Denied Permission Recovery:**
  When `permission == 'denied'`, the page displays browser site settings steps (clicking the padlock / tune icon in Chrome or site settings in Safari) along with an «إعادة فحص الإذن» / "Re-check permission" button to re-evaluate permission state without requiring a full browser refresh.

## App shell & navigation (`lib/ui/widgets/app_shell.dart`, `app_shell_nav.dart`)

- `navItems`: home, massSchedule, readings (`/readings`), education, activities, publicServices, about, contact; `askNavItem` added
  when `assistantVisibleProvider`. `visibleNavItems(f, showAsk:)` filters by `f.routeEnabled(path)`.
- Wide layout evaluated via `shellIsWide(BuildContext context)` (`width / textScale.clamp(1.0, 3.0) >= 1024`; large system text forces the compact bar): text links
  (home/about/readings/custom pages/ask/notifications when `features.routeEnabled('/notifications')`/contact), a **Services** popup (`serviceNavPaths` + custom categories), gold **Mass times**
  highlight button, language toggle (`EN` / `ع`).
- Narrow: compact 48×48 dp **Mass times** `IconButton` (`_HighlightButton`), ☰ opens an **end
  drawer** (`AppShellDrawer`). On mobile viewports (`width < 600`, ADR-064, `INV-APPBAR-01`), the language toggle (`appBarLanguageToggle`)
  is omitted from `AppBar.actions`, freeing ~54 dp of horizontal space so the church title has ample room without collision with
  the seal tab, with the language toggle accessible in `_AppDrawer` as `drawerLanguageToggle`. Desktop viewports (`width >= 600`)
  retain the `AppBar` language toggle. Both `appBarLanguageToggle` (`showBarLang`) and `drawerLanguageToggle` (`_AppDrawer.showLang`)
  gate on `featuresReadyProvider` (`ready && features.englishEnabled`) so the «EN» toggle never flashes on cold load when `settings/features.englishEnabled` is `false`; when `false` (PR 3G, `P2-27b`), both toggles remain hidden. Below **360 px**, at **≥ 150 % text**, or on a subpage below **400 px** (the Back arrow
  takes another 48 dp) the Mass button is dropped from the bar (it is in the drawer) so the title keeps a readable width.
  On viewports `< 360 px` (ADR-061), `SealTab` scales down to `54×70 dp` (from `64×80 dp`), the title typography
  uses 15 pt 2-line `appShort` (`height: 1.15`), guaranteeing a `>= 130 dp` readable title slot and `>= 6 dp` seal clearance.
  In short landscape orientations (`height < 420`, `kLandscapeShortHeight`, ADR-061), both `TopUtilityBar` and `InstallBanner` are hidden to preserve vertical reading space. `InstallBanner` is also suppressed on interactive input routes (`/ask`, `/contact`, `/search`, and nested subpaths), while `connectivityProvider` reports offline, and whenever a soft keyboard is open (`MediaQuery.viewInsetsOf(context).bottom > 0`), while remaining mounted inside `AppShell` to preserve its delay timer and session dismissal state (ADR-135).
  On `HomePage`, `AppLatestReleaseSection` (`lib/ui/widgets/app_latest_release_section.dart`, loaded via conditional `app_release_section_slot*.dart`) and the underlying HTTP client `AppReleaseSource` (`lib/data/app_release_source.dart`, loaded via conditional `app_release_fetch*.dart`) are deferred-loaded on web (`appReleaseLoaderProvider` / `appReleaseManifestProvider`, `retry: (_, _) => null`) while calling synchronously on non-web/VM tests to avoid `FakeAsync` `loadLibrary()` stalls, keeping `package:http` and the release-section strings (`appLatestReleaseStrings` and local `_appReleaseSectionStrings`) out of `main.dart.js`. The shared poster-system card `AppLatestReleaseCard` (`lib/ui/widgets/app_latest_release_card.dart`) has zero admin/state/HTTP imports so both `HomePage` and `/admin` (`AdvancedOwnerScreen`) reuse it cleanly. `launchInstallEntry` and `preloadInstallGuideForTest` live in `lib/ui/widgets/install_entry.dart` (re-exported by `common.dart`) to keep `common.dart` below CodeScene's declaration limit (ADR-243).
  Phone subpages (`location != '/'`) get a leading
  **Back-to-Home** arrow (`Key('backHome')`, `Icons.arrow_back_rounded`, mirrored in RTL) — every in-app link is a
  sibling `context.go`, so there is nothing to pop, and installed PWAs have no browser back button. On an item
  detail page or section-placed custom page (`/page/<slug>` with `placement == 'section'`) the arrow is parent-aware (PR #13): `parentRouteOf(location, features, pages, categories)` (pure, `app_shell.dart`) returns
  `DetailKind.parentPath`, the built-in/custom section path (`/section/<slug>` or `BuiltInSections.pathFor`),
  `/notifications` (for `/notifications/battery`, ADR-062) or `/` (milestones: their cards live on Home) — shown as `Key('backParent')` with the tooltip
  «العودة إلى …» (`backToLabel`); every other route keeps `Key('backHome')` → `/`.
- **Navigation & Layout Invariants (ADR-062, ADR-064):**
  - **`INV-APPBAR-01`**: On mobile viewports (`width < 600`), `appBarLanguageToggle` is omitted from `AppBar.actions`, ensuring church short title (`appShort`) has >= 130 dp unobstructed width and >= 6 dp clearance from the seal tab. `_AppDrawer` provides `drawerLanguageToggle`. Desktop viewports (`width >= 600`) retain `appBarLanguageToggle`.
  - **`INV-NAV-01`**: Only `AppShell` manages `Scaffold` chrome for routed public pages. `NotificationHealthPage` renders `PageBody` + `PageHeader` without an inner `Scaffold`.
  - **`INV-NAV-02`**: Exactly one back arrow on mobile viewports (`AppShell.leading`). In-body `_BackLink` on `ItemDetailPage` is shown only when `shellIsWide(context)` is true (desktop).
- **Mobile Performance & Native Splash Invariants (ADR-062, ADR-064):**
  - **`INV-PERF-01` (ADR-068)**: Zero continuous ambient tickers in `HeroStage` on mobile platforms (Android, iOS) and viewports (`width < 600`) (`heroAmbientLoopAllowed() == false`). Ken Burns, haze, and `HeroAmbientLayer` stay off there. The hero video is desktop web only (`heroVideoPlatformAllowed`): the widget is not built, so mobile web does not request the mp4. Below 600 px the 14 blurred rays are omitted and the home hero is the existing poster (`hero_poster_tall.webp` / `hero_poster.webp`) in a `RepaintBoundary`. Wider Android/iOS surfaces keep one static ray paint and no decoder. Continuous tickers in `_PulseDot` and `SkeletonBox` stay off on mobile. `Reveal` skips its opacity layer on mobile. Desktop web at width >= 600 keeps the clip and the CSS ambient layer. The clock also stops when the app is paused.
  - **`INV-SPLASH-01`**: Native Android launch window background locked to cream `#FBF3E4` (`@color/splash_cream`) across drawables and styles (including `values-v31` Android 12+ Splash API).
- **Today & connectivity layer (PR #31, ADR-039/040, PR 6F-2 / ADR-092, ADR-157):** the shell body is `Column[OfflineBanner(), CopticDateStrip(location), LiveStreamBanner,
  Expanded(page)]` over the `WarmBackdrop` (`lib/ui/widgets/today_widgets.dart`, `lib/ui/widgets/offline_banner.dart`): `OfflineBanner` (direct `ConsumerWidget`) renders a warm hairline notice strip when `connectivityProvider` hints offline with `Semantics(liveRegion: true, container: true, excludeSemantics: true, label: text)` so screen readers announce the offline notice once, and web-only `/admin` `AdminDashboard` renders an admin-specific `adminOfflineBanner` hint (no connectivity write lock; server-ack timeouts remain the guard). Below it sit the Coptic date strip
  (`copticStrip` all / home / off), and, while live, the red «بث مباشر الآن من الكنيسة» bar, on every page.
- `PageBody` (common.dart) = width-capped (`kMaxContentWidth = 1100`) scroll view + `Footer`.

## i18n — Arabic-first RTL + English (`lib/core/l10n.dart`)

- Locales `ar` (default) and `en`; `MaterialApp.router(locale:, supportedLocales:, localizationsDelegates: appLocalizationsDelegates)` (`lib/core/date_localizations.dart`, `lib/core/app_date_symbols.dart`) gives RTL/LTR automatically while restricting Material/Widgets/Cupertino/`intl` tables strictly to `ar` and `en` (tree-shaking ~78 unused Flutter SDK locales out of `main.dart.js`, ADR-123). `web/index.html` deliberately has **no `dir="rtl"`** (breaks platform-view/iframe positioning); `<html lang>` is synced by `setDocumentLanguage` (web only).
- UI strings: `const Map<String, List<String>> _strings` — `key: [ar, en]`. Use `context.tr('key', {'n': '3'})`
  (`{name}` placeholders). Unknown keys render the key itself.
- Content fields come in pairs (`nameAr`/`nameEn`…); render with `context.pick(ar, en)` — falls back to the other
  language when one is empty. `context.isAr` for conditional logic.
- Digits: `toArabicDigits` / `normalizeDigits` (`rules.dart`); `localDigits(context, s)` (common.dart).
  Since PR 6E (ADR-090), `formatTimeArabic` returns a single Western-digit string with `ص`/`م` (`08:00 ص`), `formatRangeArabic` and `formatRangeLatin` return plain text (`08:00 ص – 09:30 ص` / `08:00 AM – 09:30 AM`) with no invisible isolate characters so non-UI callers (`assistant_context.dart`, admin lists) stay clean, and `TimeRangeText` wraps non-empty ranges in Unicode bidi isolates (`\u206708:00 ص – 09:30 ص\u2069` / `\u206608:00 AM – 09:30 AM\u2069`) on one line.
- Choice labels for stored keys (`opt_<key>`, e.g. `opt_holy_week`) via `choiceLabel` in `doc_editor.dart`.
- Admin labels live inline in `admin_schema.dart` (`labelAr`, `labelEn`); 418 admin-only UI keys reside in deferred `admin_strings.dart` (`registerAdminStrings()`, ADR-077), and APK update UI strings reside in `update_banner_io.dart`. Public `tr()` / `trOrNull()` coverage is verified by `test/bundle_isolation_test.dart`.

## Theming (`lib/core/theme.dart`) — "Golden hour" identity (branch `design/coptic-identity`, ADR-022 revised)

- Palette from the parish posters (`docs/design/direction.md`): `AppColors.burgundy` = poster maroon `#6E1C1C`
  (default preset), `script` `#9A2A1E` (accent word), `gold` `#C9963F` (**decorative only**), `goldText` `#7A5410`
  (gold text on light), `goldLight` `#E7C27A` (gold text on maroon), `amber` (sun/rays), `cream` `#FBF3E4` (page
  wash), `parchment` `#F4E6CC`, `vellum` `#FFF9EE`, translucent `panel` (checked against `panelOverDark`), `ink`
  `#3A2416`, `muted` `#6A4A2E`. Contrast is asserted in `test/golden_hour_test.dart`.
- **Occasion themes (PR #17, ADR-025):** every public colour comes from the active theme's palette, the
  `OccasionColors` `ThemeExtension` built by `buildTheme(locale, palette:, key:)` and read with **`context.pal`**
  (`.primary, .onPrimary, .onPrimaryAccent, .background, .surface, .surfaceAlt, .ink, .muted, .goldText, .script,
  .panel, .card, .hairline, .dark, .artFilter, .artCssFilter, .textureOpacity`). Public widgets never use the fixed
  `AppColors.ink/muted/goldText/cream/parchment/vellum/panel/goldLight` tokens any more; `AppColors` stays for the
  admin dashboard (which `router.dart` wraps in a Golden hour `Theme`) and for the few fixed light boxes (sample
  badge, "times pending" note, alert box) that keep dark text. `primaryDarkOf` = `palette.primaryDeep` (darker for a
  dark primary, lighter for Holy Week's silver). Dark scenes pass the art through `sceneArt()` (greyscale, 42 %
  brightness; CSS `filter` on the web video). `readableOn(color, grounds)` lifts status colours
  (success green) on dark panels (`Pill`).
- Palettes, contrast maths and auto-correction are pure Dart in `lib/domain/occasion_theme.dart`
  (`ThemePalette.checks/failures/normalized`, `ensureContrast`); the theme in force is `activeThemeProvider`
  (`state/providers.dart`: `settings/features` + `nowProvider` → Cairo day → `ActiveTheme(key, source, palette,
  video)`; `ChurchPortalApp` watches it with `select`, so the 30 s clock does not rebuild the theme).
- **Public widgets never use `AppColors.burgundy*` directly**: they read `Theme.of(context).colorScheme.primary`
  (`test/accessibility_test.dart`); `primaryDarkOf` for tab gradients.
- `buildTheme(locale, primary:)`: body `AppFonts.body` (`'Roboto'`, aliased in `pubspec.yaml` to `IBMPlexSansArabic`); headings `AppFonts.heading` (Lalezar); `displayStyle(context, …)` for
  poster titles; `kPanelRadius` 20, `kPanelShadow` soft warm shadow; cards are translucent cream with a hairline gold
  border.
- **Layout tokens:** `Space` (`xs 4 · s 8 · m 12 · l 16 · xl 24 · xxl 32`, `grid 16`, `card 16`);
  `kMaxContentWidth` 1200 (`common.dart`); `ResponsiveGrid` + `gridColumns(width)` = 1/2/3 columns at < 560 / < 900 /
  ≥ 900 px of grid width (`maxColumns` cap, `minItemWidth` only lowers the count); the grid takes the full width so
  rows start at the reading edge in RTL; cards keep their own height.
- Art & motion (`lib/ui/widgets/golden.dart`): `ArtAssets` (hero wide/tall, Nile, clouds, painted patrons, hero
  video wide/tall + posters), `HaloPortrait` (gold halo ring), `HaloCrossFill`, `LightRaysPainter` (blurred rays),
  `HeroStage` (full-bleed layers: still/poster with Ken Burns, `HeroVideo`, mirrored haze strip, rays — on **web** the
  haze drift renders onto a single `<canvas class="hk-haze">` animated with CSS `transform` and ray shimmer runs across
  phase canvases in one DOM platform view, `HeroAmbientLayer` in `hero_ambient_web.dart`, with
  the geometry shared in `HeroAmbientSpec` (ADR-037 / ADR-128), so Flutter does not repaint per frame and no CSS
  `background-image` div registers as a late LCP candidate; each feathered
  by `BottomFeather` in `hero_feather.dart` so the hero dissolves into the page — no box edges), `TextScrim`
  (elliptical radial glow bleeding past the text). `HeroVideo` (`hero_video.dart`, conditional export): web =
  `<canvas class="hk-video">` via `HtmlElementView.fromTagName` painted from an off-DOM `<video>` (`_minFrameIntervalMs = 32`,
  ~30 fps) with a CSS mask + fade-in on `playing` (`hero_video_web.dart`, preventing post-splash Desktop LCP hijacking, ADR-128);
  Android/iOS = `video_player` (`hero_video_io.dart`), but phones do not build it
  (ADR-068). `HeroStage` plays **only the bundled
  clip** on desktop web (`assets/video/hero_clouds.mp4`; 9 s seamless loop since PR #33, ADR-042)
  over its poster. Phones show the poster still (`hero_poster.webp` / `hero_poster_tall.webp`): the PR #17
  YouTube hero video library (`HeroStage(youtubeId:)`, `hero_youtube*.dart`, `youtube_player_iframe`) was **removed
  in PR #25 (ADR-036)**. Gated by `settings/features.heroMotion`
  and the visitor's reduced-motion / save-data (`lib/core/motion_env*.dart`); phones get the portrait crop.
- **Image display styles (ADR-023):** `lib/ui/widgets/styled_image.dart` — `CardCover` (top of a card for
  `card`/`banner`), `CardLead` (title-row lead: halo avatar for `avatar`, the section icon when there is no image),
  `HaloAvatar`, `FittedCover` (whole picture, `contain` over a blurred sepia copy, clipped), `DetailCover`;
  resolution via `FeatureSettings.imageStyleFor(collection, item.imageStyle)`.
- The admin picks the **theme** from `ThemePresets` (`settings/features.theme`, `lib/domain/occasion_theme.dart`):
  `goldenHour` (default, maroon `#6E1C1C`), `holyWeek`, `resurrection`, `nativity`, `epiphany`, `fasting`, `marian`,
  and the accent-only `navy`, `green`, `brown`, `purple`. The stored legacy key `burgundy` (and anything unknown)
  reads as `goldenHour` (`ThemePresets.normalize`). Before PR #17 the app mapped `burgundy` to the old oxblood
  `#7B2216`; it now renders the documented `#6E1C1C`.
- Brand colours for social buttons in `cards.dart`: `whatsappGreen` `#157338`, `facebookBlue` `#145DBF` (darkened
  so white button text is ≥ 4.5:1), `youtubeRed`, `instagramPink`.
- Accessibility helpers: `TitleWithBadge` (title + `SampleBadge` in a `Wrap`), `Pill` text wraps (2 lines + ellipsis
  by default; `maxLines: null` for the next-mass season list, which must stay complete),
  `ActionChipButton.semanticLabel` / `actionSemanticLabel(action, target)` ("Call — Church office"),
  `SkeletonBox` is static under `MediaQuery.disableAnimationsOf` and stays static on web until `ContentReady.whenSignalled` resolves (`ADR-129`), alongside `BootSafeSpinner` (`FeatureGate` / `DeferredLoader`).
- `CopticCross` widget is the logo (custom painter).

## Platform-specific bits

- Conditional imports `*_stub.dart` / `*_web.dart` / `*_io.dart` (`if (dart.library.js_interop)` / `if (dart.library.io)`): `document_lang`, `map_embed`
  (iframe `HtmlElementView` on web, tappable static card elsewhere), `connectivity_env` (`window.navigator.onLine` + `online`/`offline` listeners on web, `connectivity_plus` isolated inside `connectivity_env_io.dart` off web).
- `ChurchMap` uses keyless Google Maps embed `maps.google.com/maps?q=<mapsQuery>&output=embed&hl=<ar|en>`
  (`mapsEmbedUrl(settings, lang:)` follows the UI language);
  "Open in Google Maps" (`mapsSearchUrl`) and GPS "Directions" (`mapsDirectionsUrl`, `travelmode=driving`).
- `openUrl` treats scheme-less links as https, opens http(s) in a new tab/external app.

## Responsive breakpoints

| Where | Breakpoint |
|---|---|
| App bar full links | `width / textScale ≥ 1024` |
| App bar highlight buttons moved to the drawer | `width < 360`, text scale ≥ 1.5, or subpage and `width < 400` |
| Alert "Learn more" under the text instead of beside it | `width < 600` or text scale ≥ 1.5 |
| Home: Next-mass + phones side by side, Contact: info + form side by side | `width ≥ 900` |
| Hero compact | `width < 600` |
| Admin sidebar vs drawer | `width ≥ 1000` |
| `ResponsiveGrid` | columns = `floor(width / minItemWidth)` clamped 1–4 |
