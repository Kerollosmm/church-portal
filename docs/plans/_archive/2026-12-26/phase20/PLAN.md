# Phase 20 — Mobile-First Redesigns Wave 2: Parish Directories & Discovery

> **Baseline:** After Phase 19
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 4 Bundles (`P20-1`..`P20-4`, 1 screen per PR, Lane A + Owner Visual Gate).
> **Redesign Policy:** Mobile-first (NOT 1280px desktop canvases), deferred-loaded, 1 screen per PR, 6 screenshots (`320 / 400 / 1400 px` × `RTL / LTR`) held for owner approval. Owner explicitly allows exceeding the ~400 non-test line cap for redesign screens.

---

## Hard Constraints

- **Merge & CI Policy:** Squash merge only, exact head SHA, green CI (`flutter analyze`, `flutter test`, `tool/rules_test`, `gen_seed.py`, `check_web_bundle.mjs`), no bot approvals. Owner OK required for `firestore.rules`, Cloudflare Worker, backfills, major UI, and protected content («قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد»).
- **Owner-Only Commands:** `firebase deploy`, `npx wrangler deploy`, `seed_firestore.js --force`. Never run by agents or CI.
- **Bundle & Quality Budgets:** `main.dart.js` gzip -9 `<= 1,162,000 B` (baseline `b23059a0`: `1,129,288 B`, headroom `+32,712 B`); `0` deferred leaks; CodeScene `code_health_review` & `pre_commit_code_health_safeguard` green; SonarCloud duplication `<= 3%`.
- **PR Size:** `~400` non-test lines max per PR (**owner exception granted** for Phases 19–21 redesign screens; explicitly noted per bundle).
- **Platform Quotas:** Cloudflare Workers Free `50` subrequests/invocation; KV `1,000` writes/day; Firebase Spark `50,000` reads/day; `firestore.rules` `1,000`-expression budget (ADR-099). Every PR states its net per-day Firestore read-cost impact.
- **Privacy (ADR-034):** Never send assistant questions, form text, user IDs, emails, IPs, or query strings to Sentry; `settings/features.errorReporting` kill-switch must remain intact.
- **Redesign Gate (Phases 19–21):** Mobile-first (NOT 1280px desktop canvases), deferred-loaded, 1 screen per PR, screenshots at `320 / 400 / 1400 px` in both `RTL` (Arabic) and `LTR` (English), held for owner visual approval.
- **Lane Purity:** Lane A = safe for Stitch/agents (NEVER contains a Lane B file — split if mixed). Lane B = owner-gated (`firestore.rules`, Worker `tool/*.js` / `wrangler.toml`, backfills, protected content, signing/`applicationId`, secrets, `APK_HOST`, release/deploy workflows).

---

## Bundles

### `P20-1` — Education Schedule Mobile-First Multi-Stage & Weekday Explorer
- **Insight IDs:** `f43c207c`
- **Topic / Goal:** Redesign `/church-education` mobile-first with multi-stage & weekday alignment while keeping stage-group/today chips and `AddToCalendarButton`.
- **Files Touched:** `lib/ui/pages/education_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~450L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-8b`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `Sections.meetings` off check, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `education_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P20-2` — Activities Directory Mobile-First Ministry Time/Age Explorer
- **Insight IDs:** `d9439103`
- **Topic / Goal:** Redesign `/church-activities` mobile-first with ministry time & age-group exploration alongside category chips and URL sync.
- **Files Touched:** `lib/ui/pages/activities_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~450L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-8b`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `Sections.activities` off check, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `activities_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P20-3` — Public Services Mobile-First Facility Cards & Hours Comparison
- **Insight IDs:** `61d80743`
- **Topic / Goal:** Redesign `/public-services` mobile-first with structured facility cards, hours comparison, and dynamic hall-booking CTA (`contactSettingsProvider`).
- **Files Touched:** `lib/ui/pages/public_services_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~450L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-1`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `Sections.services` off check, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `public_services_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P20-4` — Parish Chronicle `/about` Mobile-First Interactive Timeline
- **Insight IDs:** `febf28a6`
- **Topic / Goal:** Redesign `/about` mobile-first as an interactive parish chronicle linking milestones, saints, and priests with `/priests` anchor support.
- **Files Touched:** `lib/ui/pages/about_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~460L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-8c`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `Sections.history`/`milestones`/`saints`/`priests` off checks, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `about_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.
