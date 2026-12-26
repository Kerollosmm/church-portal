# Phase 18 — Core Features: Inbox, Push/PWA, Assistant, Custom Content, Readings, Search/Directory, News & Donations

> **Baseline:** After Phase 17 (`main.dart.js` headroom `~+62 KB` gzip)
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 16 Bundles (`P18-1`..`P18-10`: 3 Lane B, 13 Lane A). Includes owner-approved **News Archive (`/news`)** (`P18-9`) and **Protected Donations («التبرعات»)** (`P18-10`).

---

## Hard Constraints

- **Merge & CI Policy:** Squash merge only, exact head SHA, green CI (`flutter analyze`, `flutter test`, `tool/rules_test`, `gen_seed.py`, `check_web_bundle.mjs`), no bot approvals. Owner OK required for `firestore.rules`, Cloudflare Worker, backfills, major UI, and protected content («قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد»).
- **Owner-Only Commands:** `firebase deploy`, `npx wrangler deploy`, `seed_firestore.js --force`. Never run by agents or CI.
- **Bundle & Quality Budgets:** `main.dart.js` gzip -9 `<= 1,162,000 B` (baseline `b23059a0`: `1,129,288 B`, headroom `+32,712 B`); `0` deferred leaks; CodeScene `code_health_review` & `pre_commit_code_health_safeguard` green; SonarCloud duplication `<= 3%`.
- **PR Size:** `~400` non-test lines max per PR (owner allows exceeding for redesign screens in Phases 19–21; explicitly stated per bundle).
- **Platform Quotas:** Cloudflare Workers Free `50` subrequests/invocation; KV `1,000` writes/day; Firebase Spark `50,000` reads/day; `firestore.rules` `1,000`-expression budget (ADR-099). Every PR states its net per-day Firestore read-cost impact.
- **Privacy (ADR-034):** Never send assistant questions, form text, user IDs, emails, IPs, or query strings to Sentry; `settings/features.errorReporting` kill-switch must remain intact.
- **Redesign Gate (Phases 19–21):** Mobile-first (NOT 1280px desktop canvases), deferred-loaded, 1 screen per PR, screenshots at `320 / 400 / 1400 px` in both `RTL` (Arabic) and `LTR` (English), held for owner visual approval.
- **Lane Purity:** Lane A = safe for Stitch/agents (NEVER contains a Lane B file — split if mixed). Lane B = owner-gated (`firestore.rules`, Worker `tool/*.js` / `wrangler.toml`, backfills, protected content, signing/`applicationId`, secrets, `APK_HOST`, release/deploy workflows).

---

## Bundles

### `P18-1` — Contact Form, Offline Queue Verification & Admin Inbox Concurrency
- **Insight IDs:** `335d4a07`, `334ae13c`, `2728fdfc`, `16df4489`, `ad9cd933`
- **Topic / Goal:** Prevent hiding all contact categories in `/admin` (blocks legacy fallback form); verify offline contact queue writes actually exist on server instead of trusting `waitForPendingWrites()`; show confirmation banner on `ContactQueuePhase.sent` after navigation; resolve hall booking CTA route from `contactSettingsProvider`; add `updatedAt` freshness check to `MessagesScreen` updates.
- **Files Touched:** `lib/data/content_repository.dart`, `lib/state/providers.dart`, `lib/ui/pages/contact_page.dart`, `lib/ui/pages/public_services_page.dart`, `lib/ui/pages/item_detail_page.dart`, `lib/ui/admin/contact_admin.dart`, `lib/ui/admin/admin_screens.dart`, plus tests
- **Estimated Non-Test Lines:** ~335L
- **Lane:** A
- **Dependencies:** `P15-6`
- **Test Plan:** Widget & repository tests for offline queue server verification, post-navigation `ContactQueuePhase.sent` confirmation, `ContactCategoriesScreen` last-visible-category guard, and `MessagesScreen` stale-edit guard.
- **Firestore Read-Cost Impact:** `+1` doc check per offline queue verification (`< 50 reads/day`).
- **Bundle-Size Impact:** `~+0.5 KB` gzip (mostly deferred `/contact` & `/admin`).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-2` — Booking Subtype Retirement Rules & Custom Internal Link Validation
- **Insight IDs:** `07ed1670`, `b7916515`
- **Topic / Goal:** Add retired-key tracking for contact booking subtypes (`settings/contact`) so deleting/re-adding never recycles `typeN` keys; canonicalize and validate internal links across `HomePage` banner, `PageBlock`, and `firestore.rules` so disabled routes/pages never leak dead links.
- **Files Touched:** `firestore.rules`, `tool/rules_test/rules.test.mjs`, `lib/domain/contact_categories.dart`, `lib/ui/admin/contact_admin.dart`, `lib/domain/custom_content.dart`, `lib/ui/pages/home_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~270L
- **Lane:** B (Owner-gated: `firestore.rules`)
- **Dependencies:** `P18-1`
- **Test Plan:** **Rules budget check:** `settings/contact` worst-case 12-category emulator test + `retiredSubtypes` validation in `tool/rules_test/rules.test.mjs`; unit tests for `canonicalRoute` & `isPageBlockVisible`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.4 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `firebase deploy --only firestore:rules`.

### `P18-3a` — Web Push Sync, Reminder Opt-In & Clickable Push Inbox
- **Insight IDs:** `09d2d561`, `7e6ed826`, `a610f4e4`, `279ae8d3`, `b86903ae`, `81cf9ff8`, `41bb7072`, `1bb085ce`
- **Topic / Goal:** Preserve `notifyTypes` & `seasonPreset` in `snapshotFeaturesMap` for background replenishment & `hideMeetings` presets; sync `PushPrefs.lang`, quiet hours, and `immediate: true` in reminder opt-in; gate `canWriteInEnvironment` on non-empty `_workerUrl`; sync rotated web push tokens with `prevToken`; surface web push chunk load errors & clean failed script tags; make `_WebPushInboxSection` cards clickable with `item.link` & formatted `item.receivedAt`.
- **Files Touched:** `lib/domain/features.dart`, `lib/domain/notify_plan.dart`, `lib/state/notify_providers.dart`, `lib/data/web_push_repository.dart`, `lib/core/push_env_web.dart`, `lib/ui/widgets/reminder_sheet.dart`, `lib/ui/pages/notifications_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~325L
- **Lane:** A
- **Dependencies:** `P15-5`
- **Test Plan:** Unit & widget tests for `snapshotFeaturesMap`, token rotation sync, empty `_workerUrl` guard, failed script tag cleanup, and clickable inbox cards.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.5 KB` gzip (mostly deferred `/notifications` & `reminder_sheet`).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-3b` — PWA Update Toast Coordination, Offline Analytics & Platform Install Steps
- **Insight IDs:** `c3c65f80`, `33f28b1b`, `392ffb0a`, `b0a2a42f`
- **Topic / Goal:** Fix dismissed PWA update toast reappearing (separate commit SHA vs `worker.scriptURL` keys); coordinate `#pwa-update-toast` with `InstallBanner` so they never overlap; add timeout & `navigator.onLine` guards to `pwa_update.js` and `data-optional="1"` to `cf_analytics.js`; show accurate desktop/in-app-browser/Android/iOS install steps in `InstallBanner` & `ApkInstallGuide`.
- **Files Touched:** `web/pwa_update.js`, `web/index.html`, `lib/ui/widgets/app_shell.dart`, `lib/domain/app_install.dart`, `lib/ui/widgets/install_banner.dart`, `lib/ui/widgets/apk_install_guide.dart`, plus JS/Dart tests
- **Estimated Non-Test Lines:** ~310L
- **Lane:** A
- **Dependencies:** None
- **Test Plan:** `node --test web/pwa_update.test.mjs`, `flutter test` for `app_install` platform detection & `InstallBanner` offset coordination.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.3 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-4a` — Assistant Session Persistence, Quota Telemetry & Android Payload Parity
- **Insight IDs:** `26e7ea45`, `6a1929c5` *(client)*, `94e294be` *(client)*
- **Topic / Goal:** Persist `/ask` chat transcript & 1-minute rate-limiter state in a Riverpod provider across route navigation; sync `askQuotaCaption` with server quota headers & report unexpected 429/billing/safety errors to Sentry (ADR-034 compliant: zero prompt/question text); include `model` in Android `WorkerAssistantModel.generate` POST body and exclude unsent `instruction` from `trimAssistantPayload` budget. *(Owner decision note: optionally fold remaining `dd5467f3`/`1d516194` remnants here if approved.)*
- **Files Touched:** `lib/data/assistant_usage_store.dart`, `lib/domain/assistant_conversation.dart`, `lib/domain/error_privacy.dart`, `lib/data/assistant_model_io.dart`, `lib/state/providers.dart`, `lib/ui/pages/assistant_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~290L
- **Lane:** A
- **Dependencies:** `P15-4b`
- **Test Plan:** Unit & widget tests verifying chat persists across route push/pop, Android POST includes `model`, `trimAssistantPayload` excludes `instruction`, and ADR-034 Sentry scrubbing drops zero-PII-violating fields.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/ask` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-4b` — Assistant Client Grounding Parity (Fasts, Readings, Season Presets & Hidden Routes)
- **Insight IDs:** `5041573c`, `d19d81ef`, `794254dc` *(client)*, `a5cba28a` *(client)*, `137e3906` *(client)*
- **Topic / Goal:** Align client `assistant_context.dart` with Worker grounding (`P15-4a`): report ongoing fasts across full date range, watch `synaxariumProvider` on direct `/ask` visits, include `/readings` link, include `seasons`/`alerts`/`liturgies`/`contacts`/`liturgicalDate` in `_historyKey`, omit disabled sections from refusal replies, apply `seasonPreset` + `bannerEnabled` + `classifySeason`, and enforce `routeEnabled` & `isPageBlockVisible`.
- **Files Touched:** `lib/domain/assistant_context.dart`, `lib/domain/assistant_schedule_context.dart`, `lib/domain/assistant_conversation.dart`, `lib/ui/pages/assistant_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~310L
- **Lane:** A
- **Dependencies:** `P15-4a`, `P18-4a`
- **Test Plan:** Unit tests in `test/assistant_context_test.dart` & `test/assistant_season_schedule_test.dart` for ongoing fasts, `seasonPreset`, `_historyKey` invalidation, and hidden route suppression.
- **Firestore Read-Cost Impact:** `0 net reads/day` (reuses cached `synaxariumProvider`).
- **Bundle-Size Impact:** `0 B` main (deferred `/ask` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-5a` — Assistant Admin `firestore.rules` (Editor Access & Strict Settings Validation)
- **Insight IDs:** `4f3d931e` *(rules)*, `ad168503` *(rules)*
- **Topic / Goal:** Allow editor admins to manage safe `settings/assistant` fields (FAQs, welcome/refusal copy) while keeping model/quota owner-gated; reject retired models, dotless `sourceDomains`, and `perDaySeason <= perDay` in `firestore.rules`.
- **Files Touched:** `firestore.rules`, `tool/rules_test/rules.test.mjs`
- **Estimated Non-Test Lines:** ~120L
- **Lane:** B (Owner-gated: `firestore.rules`)
- **Dependencies:** None
- **Test Plan:** **Rules budget check:** worst-case `settings/assistant` emulator test in `tool/rules_test/rules.test.mjs` testing editor vs owner permissions and invalid model/domain/quota rejections.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B`.
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `firebase deploy --only firestore:rules`.

### `P18-5b` — Assistant Admin Progressive Disclosure, FAQ Manager & Validation UI
- **Insight IDs:** `4f3d931e` *(UI)*, `ad168503` *(UI)*
- **Topic / Goal:** Reorder `assistantSettingsDoc` with progressive disclosure (plain-language controls first, Gemini internals under Advanced), add inline FAQ manager, validate model/domain/quota in UI, and show `faithReplyEn`/`refusalEn` even when `englishEnabled` is off.
- **Files Touched:** `lib/domain/assistant_settings.dart`, `lib/ui/admin/admin_schema.dart`, `lib/ui/admin/assistant_admin.dart`, `lib/ui/admin/doc_editor.dart`, plus tests
- **Estimated Non-Test Lines:** ~240L
- **Lane:** A
- **Dependencies:** `P18-5a`
- **Test Plan:** Widget tests for `AssistantAdminScreen` progressive disclosure, FAQ editing, and validation messages.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-6a` — Custom Pages Admin: Preview Parity, Block Undo, Inline Reorder & Trash Filtering
- **Insight IDs:** `168a03dd`, `1d348a32`, `26b1e15c`, `8942ec3b`, `f980746e`, `65fc7233`, `098aa856`
- **Topic / Goal:** Filter soft-deleted categories from section dropdown; set `TextDirection.ltr` on English/slug/payment fields in block editor; add inline reorder controls for section items; add `SoftDeleteUndo` cascade when deleting/restoring custom sections & page blocks; align `PagePreview` with live `isPageBlockVisible` & `FittedCover`; validate `button`/`link`/`paragraph`/`donation` blocks before save.
- **Files Touched:** `lib/ui/admin/collection_list.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/admin/page_preview.dart`, `lib/ui/admin/pending_delete.dart`, `lib/ui/admin/validators/admin_block_validators.dart`, plus tests
- **Estimated Non-Test Lines:** ~380L
- **Lane:** A
- **Dependencies:** `P18-2`
- **Test Plan:** Admin widget & validator tests for block validation, block undo, category delete/restore cascade, inline reorder, and preview parity.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-6b` — Custom Pages Public RTL, Global Images Toggle, Switch Dedup & Home Layout R2
- **Insight IDs:** `2b0ef45b`, `e10ff6c8` *(layout/RTL only — NEVER seed `/donations`)*, `b74df386`, `90657417` *(R2 read-only anchors, ZERO `firestore.rules` edits)*
- **Topic / Goal:** Respect `features.showImages` on custom pages & previews; fix blank custom page body, `<48dp` link blocks, and RTL alignment in `custom_page.dart` (do NOT touch `tool/gen_seed.py` or seed `/donations`); deduplicate conflicting `dailyVerse` & banner switches in `FeaturesEditor`; surface read-only featured custom page anchors in `FeaturesEditor` (`90657417` R2).
- **Files Touched:** `lib/ui/pages/custom_page.dart`, `lib/ui/admin/page_preview.dart`, `lib/ui/widgets/styled_image.dart`, `lib/ui/admin/features_editor.dart`, `lib/ui/admin/banner_editor.dart`, plus tests
- **Estimated Non-Test Lines:** ~360L
- **Lane:** A
- **Dependencies:** `P18-6a`
- **Test Plan:** Widget tests for `CustomPageView` empty-blocks state, 48dp link targets, `showImages: false`, and `FeaturesEditor` read-only custom page anchors.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.6 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-7` — Katameros Readings Upgrades: Coptic Date Picker, Dark Mode, Collapsible Sections & Verse Numbers
- **Insight IDs:** `0c83892a`, `67a65162`, `8a5cd1a3`, `70e7d394` *(client parsing/rendering & spacing toggle)*, `61fb307f`
- **Topic / Goal:** Build offline Coptic date picker (`readings_date_picker.dart`, deferred) using `CopticDate`; add dark reading mode toggle on `/readings`; add collapsible Vespers/Matins/Liturgy reading sections + Collapse All; parse & render verse numbers with line/paragraph spacing toggle (graceful fallback when legacy Firestore `readings/{date}` docs lack verse numbers); fix 12-step `_jumpToEntry` scroll stall & focus-mode exit.
- **Files Touched:** `lib/domain/readings.dart`, `lib/domain/coptic_calendar.dart`, `lib/state/readings_providers.dart`, `lib/ui/pages/readings_date_picker.dart` *(new, deferred)*, `lib/ui/pages/readings_page.dart`, `lib/ui/pages/readings_widgets.dart`, plus tests
- **Estimated Non-Test Lines:** ~390L
- **Lane:** A
- **Dependencies:** `P15-3` (for newly synced verse-numbered docs; renders legacy docs gracefully)
- **Test Plan:** Unit tests for Coptic date picker conversion, verse-number parsing with legacy fallback; widget tests for dark reading mode, collapsible sections, and jump bar scroll.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.3 KB` main (`~+4 KB` deferred `readings_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-8a` — Site Search Filters, Arabic Labels, URL Sync & 404 Recovery
- **Insight IDs:** `043bc3b6`, `07dec472`, `1aad692e`, `d4fefa89`, `aba2de8d`, `017f87d5`
- **Topic / Goal:** Add `ChoiceChip` category group filters & Arabic labels to `SearchPage` + `site_search.dart`; disable unconditional `autofocus` when `initialQuery` is non-empty and add `keyboardDismissBehavior`; stop trimming trailing spaces mid-typing on URL sync; filter `sample: true` & out-of-window seasonal liturgies and include `season=0` for dated regular liturgies; preserve back-navigation recovery on `NotFoundPage`.
- **Files Touched:** `lib/domain/site_search.dart`, `lib/ui/pages/search_page.dart`, `lib/ui/pages/mass_schedule_page.dart`, `lib/router.dart`, `lib/ui/widgets/common.dart`, `lib/ui/widgets/app_shell.dart`, plus tests
- **Estimated Non-Test Lines:** ~380L
- **Lane:** A
- **Dependencies:** `P17-2`
- **Test Plan:** Unit & widget tests for `SearchPage` group filter chips, space-preserving typing, `sample: true` exclusion, and `NotFoundPage` back navigation.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.7 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-8b` — Schedule/Directory URL Sync, Calendar Season Bounds & Rich Sharing
- **Insight IDs:** `68141a0e`, `1e29cfb7`, `8a2fcf60`, `a9b13716`, `0ecc4e9f`
- **Topic / Goal:** Sync filter state to URL via `Router.neglect` on `/mass-schedule` and `/church-activities`; add `AddToCalendarButton` to `NextMassCard` & `TopEventCard`; bound seasonal `.ics` calendar exports to `[startsAt, endsAt)`; add rich schedule/event share formatters; link `TopUtilityBar` Coptic strip & `HeroVerse` to `/readings` (gated by `routeEnabled('/readings')`).
- **Files Touched:** `lib/domain/calendar_ics.dart`, `lib/domain/share.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/widgets/today_widgets.dart`, `lib/ui/widgets/reminder_sheet.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/pages/mass_schedule_page.dart`, `lib/ui/pages/education_page.dart`, `lib/ui/pages/activities_page.dart`, plus tests
- **Estimated Non-Test Lines:** ~340L
- **Lane:** A
- **Dependencies:** None
- **Test Plan:** Unit tests for bounded seasonal `.ics` (`DTSTART <= UNTIL`), rich share formatting; widget tests for URL filter sync and `/readings` links gated by `Sections`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.6 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-8c` — Desktop Nav Clipping, About Anchors, Gallery Swipe, Map Fallbacks & OG Metadata
- **Insight IDs:** `3458906d`, `0916bec1`, `e4ddfcd9`, `bfc573fb`, `88d7fcd3`
- **Topic / Goal:** Fix desktop nav clipping & active route state for Services/Search; add `/about` section jump chips and `/priests` anchor redirect; add `PageView` gallery swipe in `showImageViewer`; fix `HomeBlocks.map` skeleton stall on error & custom route offline empty-vs-error state; emit `noindex` on `/search` & `/notifications` OG shells + complete `og:image` dimensions.
- **Files Touched:** `lib/ui/widgets/app_shell.dart`, `lib/router.dart`, `lib/ui/pages/about_page.dart`, `lib/ui/widgets/item_image.dart`, `lib/data/content_repository.dart`, `lib/ui/pages/home_page.dart`, `lib/core/document_lang_web.dart`, `tool/gen_og_shells.mjs`, plus tests
- **Estimated Non-Test Lines:** ~360L
- **Lane:** A
- **Dependencies:** `P17-1`
- **Test Plan:** Widget tests for desktop nav active state, `/about` section jumps, `showImageViewer` swipe, and `HomeBlocks.map` error state; Node test for `gen_og_shells.mjs`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.7 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-9` — Parish News Archive (`/news`) *(Owner-Approved)*
- **Insight IDs:** `6d50d375`
- **Topic / Goal:** Add deferred `/news` archive page showing parish announcements newest-first (`limit(20)` + "Load more" cursor pagination via `startAfterDocument(lastDoc)`). Queries existing `alerts` collection ordered by `updatedAt` descending — **ZERO new composite indexes required!** Default gate: `Sections.alerts` (keeps Lane A; only split into a Lane B PR if owner chooses a separate `Sections.news` key in `firestore.rules`).
- **Files Touched:** `lib/ui/pages/news_page.dart` *(new, deferred)*, `lib/router.dart`, `lib/router_pages_web.dart`, `lib/router_pages_stub.dart`, `lib/data/content_repository.dart`, `lib/core/l10n.dart`, `tool/check_web_bundle.mjs`, plus tests
- **Estimated Non-Test Lines:** ~220L
- **Lane:** A *(or Lane B split ONLY if owner requests separate `Sections.news` toggle)*
- **Dependencies:** None
- **Test Plan:** Unit & widget tests for `limit(20)` + `startAfterDocument` pagination, empty/error states, RTL/LTR at 320/400/1400 px, and `Sections.alerts` toggle hiding `/news`; `check_web_bundle.mjs` verifying `news_page.dart` is in `DEFAULT_DEFERRED_MODULES`.
- **Firestore Read-Cost Impact:** **BUDGET FLAG:** `+20` reads per `/news` visit (`+20` per "Load more" tap). At `100–300` visits/day = **`+2,000 to +6,000 reads/day`** (`4–12%` of Spark 50k/day cap, offset by `P16-2`/`P16-4` net savings of `-5,000 to -15,000 reads/day`).
- **Bundle-Size Impact:** `~+0.3 KB` main (`~+3 KB` deferred `news_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P18-10` — Protected Donations Page «التبرعات» Structured Card *(Owner-Approved)*
- **Insight IDs:** `c698783f`
- **Topic / Goal:** Upgrade `BlockTypes.donation` & `DonationInfoCard` to support structured bank name, account/IBAN, InstaPay, Vodafone Cash, bilingual warning banner, and per-field copy buttons. **STRICT RULES:** NEVER seed or hardcode ANY bank/account/IBAN/InstaPay/Vodafone Cash numbers (`tool/gen_seed.py` remains untouched); owner enters all values manually via `/admin`. Pack extra structured fields (`bank`, `iban`, `warningAr`, `warningEn`) using `U+001E` inside existing `PageBlock` fields so `firestore.rules` `validPageBlock` stays a single regex (**0 extra rules expressions**, within ADR-099 1,000-expression cap).
- **Files Touched:** `firestore.rules`, `tool/rules_test/rules.test.mjs`, `lib/domain/custom_content.dart`, `lib/ui/admin/admin_schema.dart`, `lib/ui/admin/doc_editor.dart`, `lib/ui/pages/custom_page.dart`, `lib/core/l10n.dart`, plus tests
- **Estimated Non-Test Lines:** ~280L
- **Lane:** B (Owner-gated: Protected content «التبرعات» + `firestore.rules`)
- **Dependencies:** `P18-6b`
- **Test Plan:** **Rules budget check:** worst-case 20-block `pages/{id}` emulator test in `tool/rules_test/rules.test.mjs` verifying single-regex budget; unit/widget tests for `DonationInfoCard` copy buttons, warning banner, legacy fallback, and `gen_seed.py` having zero donation numbers.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `~+0.4 KB` main (`~+2 KB` deferred `custom_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `firebase deploy --only firestore:rules`.
