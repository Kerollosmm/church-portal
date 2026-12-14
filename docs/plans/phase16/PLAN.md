# Phase 16 — Performance, Bundle Headroom & Offline/Cache Reliability

> **Baseline:** After Phase 15 (`b23059a0` + Phase 15)
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 4 Bundles (`P16-1`..`P16-4`, ALL Lane A). Runs BEFORE Phase 17/18 UI work to reclaim `~35 KB` gzip headroom on `main.dart.js` and cut thousands of daily Firestore reads.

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

### `P16-1` — Web Bundle Split, Lazy Web Push Boot & Unused Font Removal
- **Insight IDs:** `db0bccbd`, `3b3f315f`, `08fd8a55`
- **Topic / Goal:** Remove eager imports of `synaxarium_source`, `readings_providers`, and `site_search` from `lib/state/providers.dart` / `lib/app.dart` and add them to `DEFAULT_FORBIDDEN_MAIN_SOURCES` in `tool/check_web_bundle.mjs`; defer `AppShell._initWebPush()` until `ContentReady.whenIdle`; remove unused `cupertino_icons` dependency & font asset.
- **Files Touched:** `lib/state/providers.dart`, `lib/app.dart`, `lib/ui/widgets/app_shell.dart`, `pubspec.yaml`, `tool/check_web_bundle.mjs`, `tool/fingerprint_icon_fonts.py`, plus tests
- **Estimated Non-Test Lines:** ~220L
- **Lane:** A
- **Dependencies:** None
- **Test Plan:** `flutter analyze`, `flutter test`, `flutter build web --release --source-maps && node tool/check_web_bundle.mjs build/web` confirming `~-35 KB` gzip reduction and `0` deferred leaks.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** **`~-35 KB` gzip on `main.dart.js`** (increases headroom from `+32.7 KB` to `~+67.7 KB`).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P16-2` — Public Firestore Read Reduction & Schedule Memoization
- **Insight IDs:** `1b76a1fb`, `8ffdebff`, `1c648fa5`, `08105aef`
- **Topic / Goal:** Stop `customScheduleNowProvider` from opening live `entries` / `rawPages` listeners across non-custom routes; skip `_watchGrounding` 11–16 Firestore streams on Android `/ask` where Worker builds grounding server-side; share memoized `ScheduleIndex` across `LiturgyCard`, `NextMassCard`, and `topEventProvider`; lazy-mount `Footer` and pass `cacheWidth` when precaching `HeroStage` still artwork.
- **Files Touched:** `lib/state/providers.dart`, `lib/ui/pages/custom_page.dart`, `lib/ui/pages/assistant_page.dart`, `lib/data/assistant_model_io.dart`, `lib/domain/schedule_snapshot.dart`, `lib/ui/widgets/cards.dart`, `lib/ui/widgets/common.dart`, `lib/ui/widgets/golden.dart`, plus tests
- **Estimated Non-Test Lines:** ~280L
- **Lane:** A
- **Dependencies:** `P16-1`
- **Test Plan:** Unit & widget tests verifying Android `/ask` opens `0` grounding streams, non-custom routes do not subscribe to `entries`, `ScheduleIndex` is reused across 30s ticks, and `HeroStage` precaches with `cacheWidth`.
- **Firestore Read-Cost Impact:** **Major net reduction** (`-11 to -16` collection listeners per Android `/ask` open + eliminates redundant `entries` listeners across pages; saves `~3,000–10,000 reads/day`).
- **Bundle-Size Impact:** `~-1 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P16-3` — Media Cache Timeouts, Synaxarium Offline Pruning, Sentry Type Hygiene & Reveal Persistence
- **Insight IDs:** `fa57f51b`, `d87b44f9`, `0d05b430`, `7096fd05`, `2ca5e4cd`
- **Topic / Goal:** Add timeouts to `_loadMediaCacheFirst` and evict null cache entries; add offline check, `ErrorReporting.capture`, and expired-day pruning to `SynaxariumSource`; replace `runtimeType.toString()` with stable non-minified error type tags for Sentry; persist `Reveal` / section state across lazy `PageBody` scroll unmounts.
- **Files Touched:** `lib/data/media_repository.dart`, `lib/data/synaxarium_source.dart`, `lib/data/readings_store.dart`, `lib/state/providers.dart`, `lib/domain/assistant_conversation.dart`, `lib/ui/pages/contact_page.dart`, `lib/data/error_reporting_sentry.dart`, `lib/ui/pages/home_page.dart`, `lib/ui/widgets/common.dart`, `lib/ui/widgets/golden.dart`, plus tests
- **Estimated Non-Test Lines:** ~340L
- **Lane:** A
- **Dependencies:** `P16-1`
- **Test Plan:** Unit tests for media timeout & null eviction, Synaxarium offline short-circuit & pruning, stable error tag strings in `ErrorReporting`, and `Reveal` state preservation on scroll.
- **Firestore Read-Cost Impact:** Net reduction (prevents repeated stalled media/Synaxarium fetches).
- **Bundle-Size Impact:** `~+1.0 KB` gzip on `main.dart.js`.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P16-4` — Admin Read/Write Performance, Media Scan Dedup, Alarm Diffing & APK Cache Cleanup
- **Insight IDs:** `6477748d`, `318a5ec1`, `fbc0f552`, `41c576c3`
- **Topic / Goal:** Keep `OverviewScreen` listeners alive across tab switches, cache link-picker collections, and batch `DocEditor` save transactions; deduplicate `_scanCommittedMediaRefs` in `MediaSweepCard` / `PendingDelete`; diff `NotifyPlanner.replan` against `_currentPlan` instead of cancelling/rescheduling all 80 OS alarms; clean up stale APK files and report signature errors in `app_updater_io.dart`.
- **Files Touched:** `lib/data/admin_repository.dart`, `lib/ui/admin/admin_screens.dart`, `lib/ui/admin/doc_editor.dart`, `lib/data/media_repository.dart`, `lib/ui/admin/media_sweep_card.dart`, `lib/ui/admin/pending_delete.dart`, `lib/data/local_notifications_io.dart`, `lib/state/notify_providers.dart`, `lib/data/app_updater_io.dart`, `lib/ui/widgets/update_banner_io.dart`, plus tests
- **Estimated Non-Test Lines:** ~395L
- **Lane:** A
- **Dependencies:** `P15-6`
- **Test Plan:** Unit & widget tests for `NotifyPlanner` diffing, `MediaSweepCard` single-pass ref scan, `AdminRepository` batched save, and `app_updater_io` APK cleanup.
- **Firestore Read-Cost Impact:** **Net reduction** (stops 12-listener re-open on admin tab switch & repeated 11-collection media scans; saves `~2,000–5,000 reads/day`).
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` & Android-only IO).
- **Rollback Plan:** `git revert <merge-sha>`.
