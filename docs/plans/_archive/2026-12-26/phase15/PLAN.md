# Phase 15 — Worker Security, Cron Reliability & Early P1 Fixes

> **Baseline:** `origin/main` @ `b23059a0` (`ADR-195`) | **Bundle Baseline:** `1,129,288 B` gzip-9 (`+32,712 B` headroom)
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 7 Bundles (`P15-1`..`P15-6`: 6 Lane B, 1 Lane A) | **Worker Deploy Batching:** Owner runs ONE `npx wrangler deploy` after `P15-1`..`P15-5` merge. All Worker JS changes across the entire roadmap are batched in Phase 15 so Phases 16–22 require ZERO Worker deploys.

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

### `P15-1` — Worker Security & Rate-Limit Hardening
- **Insight IDs:** `c83aa226`, `c9861f66`, `6688f6ac`, `f7264e9b`, `09e2fdf7`, `ce5f9a0c`
- **Topic / Goal:** Eliminate unauthenticated body buffering (`POST /push-queue` & `POST /assistant`), pre-auth KV reads on forged JWTs, anonymous Firebase user DoS on `POST /assistant/refresh`, concurrent rate-limit bypasses / lost KV quota updates, and `/assistant/refresh` cooldown TOCTOU race.
- **Files Touched:** `tool/push_queue_http.js`, `tool/assistant_worker.js`, `tool/cf_push_worker.js`, `tool/push_queue_http.test.mjs`, `tool/assistant_worker.test.mjs`, `tool/cf_push_worker.test.mjs`
- **Estimated Non-Test Lines:** ~340L
- **Lane:** B (Owner-gated: Cloudflare Worker)
- **Dependencies:** None (first PR in roadmap)
- **Test Plan:** **MANDATORY:** Write a failing test per security issue BEFORE applying the fix (`c83aa226`, `c9861f66`, `6688f6ac`, `f7264e9b`, `09e2fdf7`, `ce5f9a0c`). Run `node --test tool/*.test.mjs`. Verify streaming/Content-Length 16 KiB cap rejects oversized bodies before buffering, forged JWTs are rejected before KV reads, anonymous `sign_in_provider` is rejected on `/assistant/refresh`, and concurrent requests serialize/preserve quota counters.
- **Firestore Read-Cost Impact:** Net reduction — blocks anonymous `/assistant/refresh` DoS that could exhaust up to 50,000 reads/day.
- **Bundle-Size Impact:** `0 B` (Worker-only)
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `npx wrangler deploy`.

### `P15-2` — Worker Daily Cron 50-Subrequest Budget, Trash Purge & Push Reliability
- **Insight IDs:** `70af8d66`, `54aa5d0b`, `8bbe1333`, `baa28683`, `5bf03607`, `aa91636b`, `894b5a33`
- **Topic / Goal:** Enforce a shared 42-subrequest daily cron budget ledger across readings sync + trash purge + grounding refresh so the 50-subrequest Workers Free cap is never exceeded; add TTL purge for `readings` & `push_rate_tokens` to bound Spark storage; fix trash purge orphan revisions and swallowed gRPC errors; fail/retry properly on push queue commit errors; prevent duplicate push notifications on concurrent admin edits (`_persistNotificationState`); add HTTP-level Sentry error reporting & cron check-ins; parallelize push queue I/O and remove unused `meta/push_rate` reads/rollovers.
- **Files Touched:** `tool/cf_push_worker.js`, `tool/push_daily.js`, `tool/push_queue.js`, `tool/push_queue_http.js`, `tool/push_sender.js`, `tool/worker_sentry.js`, `tool/firestore_rest.js`, plus corresponding `tool/*.test.mjs`
- **Estimated Non-Test Lines:** ~395L
- **Lane:** B (Owner-gated: Cloudflare Worker)
- **Dependencies:** `P15-1`
- **Test Plan:** **BUDGET FLAG:** Unit tests for shared 42-subrequest ledger exhausting gracefully without hitting 50; unit tests for `readings` & `push_rate_tokens` TTL purge, non-conflict gRPC error propagation, queue drain commit failure throwing, concurrent `notifUpdateTime` receipt preservation, and Sentry Crons error check-in. Run `node --test tool/*.test.mjs`.
- **Firestore Read-Cost Impact:** `+10–40 reads/day` for `readings` / `push_rate_tokens` TTL purge, offset by removing unused `meta/push_rate` reads on every non-empty queue drain (`~96 reads/day` saved). Net: `-56 to -86 reads/day`.
- **Bundle-Size Impact:** `0 B` (Worker-only)
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `npx wrangler deploy`.

### `P15-3` — Worker Readings Lookahead, Katameros Parser Unification & Verse-Number Ingestion
- **Insight IDs:** `ee15d021`, `626176d8`, `70e7d394` *(Worker ingestion part)*
- **Topic / Goal:** Add multi-day readings lookahead & retention in `readings_syncer.js`; unify duplicated `BIBLE_BOOKS_EN` / `parseKatamerosDay` / Coptic date logic from `fetch_readings.js` and `readings_syncer.js` into a shared `tool/katameros_parser.js`; preserve verse numbers during Katameros ingestion (`70e7d394` Worker part; client parsing/UI ships in `P18-7` with graceful fallback for legacy docs).
- **Files Touched:** `tool/readings_syncer.js`, `tool/fetch_readings.js`, `tool/katameros_parser.js` *(new)*, `tool/cf_push_worker.js`, plus `tool/*.test.mjs`
- **Estimated Non-Test Lines:** ~320L
- **Lane:** B (Owner-gated: Cloudflare Worker)
- **Dependencies:** `P15-2`
- **Test Plan:** **BUDGET FLAG:** Verify lookahead adds `+1–2 KV writes/day` and `+2–4 subrequests` strictly inside `P15-2`'s 42-subrequest cap. Unit tests for shared `katameros_parser.js` parity, lookahead date calculation across EET/EEST, and verse-number preservation in `readings_syncer.js`.
- **Firestore Read-Cost Impact:** `+2–4 reads/day` (checking lookahead doc existence).
- **Bundle-Size Impact:** `0 B` (Worker/Tool-only)
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `npx wrangler deploy`.

### `P15-4a` — Worker Grounding Accuracy, Pagination & Cache Freshness
- **Insight IDs:** `cbbfdbd2`, `737e2b80`, `0e29a13d`, `5f764c84`, `137e3906` *(Worker)*, `a5cba28a` *(Worker)*, `794254dc` *(Worker)*
- **Topic / Goal:** Paginate `listCollection` in `tool/firestore_rest.js` (`nextPageToken` support); fix Worker grounding staleness (`_groundingCache` version/KV check, fail-closed instead of bare prompt); use `startsAt`/`endsAt`, include item details, remove 30k truncation; apply `seasonPreset`, `sample`, season bounds, `routeEnabled`, `isPageBlockVisible`, and `classifySeason` parity in `assistant_grounding.js`.
- **Files Touched:** `tool/firestore_rest.js`, `tool/assistant_grounding.js`, `tool/assistant_worker.js`, plus `tool/*.test.mjs`
- **Estimated Non-Test Lines:** ~380L
- **Lane:** B (Owner-gated: Cloudflare Worker)
- **Dependencies:** `P15-1`, `P15-2`
- **Test Plan:** Node unit tests for `nextPageToken` pagination, `startsAt`/`endsAt` schedule filtering, `seasonPreset` / `bannerEnabled` grounding, hidden route & `isPageBlockVisible` filtering, and `_groundingCache` invalidation.
- **Firestore Read-Cost Impact:** `+15–40 reads/day` for paginated collection reads on 6h grounding refresh.
- **Bundle-Size Impact:** `0 B` (Worker-only)
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `npx wrangler deploy`.

### `P15-4b` — Worker Season Reminders, Assistant Error Mapping & Quota Timing
- **Insight IDs:** `9d3fc068`, `df89814a` *(Worker)*, `6a1929c5` *(Worker: charge KV quota after Gemini response)*, `94e294be` *(Worker: non-429 Gemini status mapping)*
- **Topic / Goal:** Fix reminder planner dropping unannounced season starts & overnight vigils; fix daily season push timing gate after 09:00 Cairo and hidden evening season alerts; charge assistant KV quota only after successful upstream Gemini response; preserve non-429 Gemini error codes instead of mapping all errors to 502.
- **Files Touched:** `tool/push_reminders.js`, `tool/push_daily.js`, `tool/push_season_state.js`, `tool/assistant_worker.js`, plus `tool/*.test.mjs`
- **Estimated Non-Test Lines:** ~340L
- **Lane:** B (Owner-gated: Cloudflare Worker)
- **Dependencies:** `P15-4a`
- **Test Plan:** Node unit tests for `collectOvernightCarryover` with unannounced seasons, `_checkSeasonTimingGate`, post-upstream KV quota debit, and 4xx/5xx upstream status passthrough.
- **Firestore Read-Cost Impact:** `0 net reads/day` (reduces wasted KV quota writes).
- **Bundle-Size Impact:** `0 B` (Worker-only)
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `npx wrangler deploy`.

### `P15-5` — Early P1: Contact Admin Push Alerts (`admin_inbox_{ar,en}`)
- **Insight IDs:** `0c6bbc15` *(P1)*
- **Topic / Goal:** Wire end-to-end subscription & delivery for `admin_inbox_ar` and `admin_inbox_en` so admins receive push alerts for new contact messages. **Security invariant:** `POST /push-queue` MUST verify Firebase Admin JWT + `admins/{uid}` before allowing subscription to `admin_inbox_*` topics.
- **Files Touched:** `tool/push_queue_http.js`, `tool/push_queue.js`, `lib/domain/push.dart`, `lib/data/web_push_repository.dart`, `lib/data/push_messaging_io.dart`, `lib/ui/admin/notifications_admin.dart`, `lib/ui/admin/admin_screens.dart`, plus tests
- **Estimated Non-Test Lines:** ~180L
- **Lane:** B (Owner-gated: Cloudflare Worker + admin topic auth)
- **Dependencies:** `P15-1`, `P15-2` *(last Worker PR in Phase 15 — owner runs ONE `npx wrangler deploy` after `P15-5` merges)*
- **Test Plan:** Worker tests rejecting non-admin / anonymous `admin_inbox_*` subscription requests and accepting valid `admins/{uid}` JWT; Dart tests for admin topic opt-in & deep-link routing to `/admin` messages.
- **Firestore Read-Cost Impact:** `+1 read` per admin subscription (`< 20 reads/day`).
- **Bundle-Size Impact:** `0 B` main (`< 1 KB` deferred `/admin` & web-push chunks)
- **Rollback Plan:** `git revert <merge-sha>` + owner runs `npx wrangler deploy`.

### `P15-6` — Early P1 Reliability: Stuck "Updated Elsewhere" Banner, Missing-`deletedAt` Inbox Query & Admin Write Safety
- **Insight IDs:** `e0fb6a16` *(P1)*, `5106610a` *(P1)*, `bd9a68f8` *(P1)*, `b4515d72`
- **Topic / Goal:** Fix false `updatedElsewhere` banner on split writes / child cancel resets (`FeaturesDocShell`); fix `watchLatest` / `watchOpenMessages` missing docs that omit `deletedAt` (client-side filter or normalized field); add in-flight guards before confirmation dialogs to prevent double-submits & stacked dialogs; add 15s timeouts to all admin Firestore & media writes.
- **Files Touched:** `lib/ui/admin/features_doc_shell.dart`, `lib/ui/admin/appearance_editor.dart`, `lib/ui/admin/banner_editor.dart`, `lib/data/admin_repository.dart`, `lib/ui/admin/admin_screens.dart`, `lib/ui/admin/admin_page.dart`, `lib/data/media_repository.dart`, plus unit/widget tests
- **Estimated Non-Test Lines:** ~365L
- **Lane:** A (Pure Dart/Flutter `/admin` — zero Lane B files)
- **Dependencies:** None (can run in parallel with `P15-1`..`P15-5`)
- **Test Plan:** Widget tests for `FeaturesDocShell` split-save echo & child cancel, `MessagesScreen` displaying docs without `deletedAt`, double-tap guard on save/revert/reset dialogs, and `AdminRepository` write timeout handling; `flutter analyze`, `flutter test`, `check_web_bundle.mjs`.
- **Firestore Read-Cost Impact:** `0 net reads/day` (replaces `.where('deletedAt', isNull: true)` bounded query with bounded recent query + client filter).
- **Bundle-Size Impact:** `0 B` main (`~+0.4 KB` deferred `/admin` chunk)
- **Rollback Plan:** `git revert <merge-sha>`.
