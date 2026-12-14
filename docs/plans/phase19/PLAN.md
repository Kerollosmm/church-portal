# Phase 19 — Mobile-First Redesigns Wave 1: Core Worship & Home

> **Baseline:** After Phase 18 (`main.dart.js` headroom `~+57 KB` gzip)
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 4 Bundles (`P19-1`..`P19-4`, 1 screen per PR, Lane A + Owner Visual Gate).
> **Redesign Policy:** All 12 `h9EoFec5O9Q` insights are rewritten as **MOBILE-FIRST** (NOT 1280px desktop canvases), deferred-loaded, and held for owner approval with 6 screenshots (`320 / 400 / 1400 px` × `RTL / LTR`). Owner explicitly allows exceeding the ~400 non-test line cap for redesign screens.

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

### `P19-1` — Home Page Mobile-First Liturgical Rhythm & Deferred Eve Scrubber
- **Insight IDs:** `277cf2ac` *(P1)*
- **Topic / Goal:** Redesign `HomePage` mobile-first with an interactive liturgical hour & Eve preview scrubber, extracted into a deferred-loaded widget (`home_scrubber.dart`) so `HomePage` remains lean in `main.dart.js`. Preserves all `Sections` toggles and `homeOrder`/`homeHidden` admin controls.
- **Files Touched:** `lib/ui/pages/home_page.dart`, `lib/ui/pages/home_scrubber.dart` *(new, `deferred as`)*, `tool/check_web_bundle.mjs`, plus widget tests
- **Estimated Non-Test Lines:** ~480L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P17-5`, `P18-8b`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` Arabic & `LTR` English) + `Sections` toggles on/off + 6 screenshots attached to PR for owner approval; `check_web_bundle.mjs` verifying `home_scrubber.dart` is in `DEFAULT_DEFERRED_MODULES`.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** **BUDGET FLAG:** `HomePage` is eager in `main.dart.js`; MUST defer `home_scrubber.dart` so `main.dart.js` delta stays `<= +3 KB` gzip.
- **Rollback Plan:** `git revert <merge-sha>`.

### `P19-2` — Mass Schedule Mobile-First Interactive Timeline & Hall View
- **Insight IDs:** `c1a1a9ec` *(P1)*
- **Topic / Goal:** Redesign `/mass-schedule` mobile-first with an interactive liturgical timeline and hall comparison view while preserving regular/seasonal toggle, weekday chips, and URL sync. **Guardrail:** NEVER hardcode or edit schedule/seed data (protects «قداس الخميس»).
- **Files Touched:** `lib/ui/pages/mass_schedule_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~500L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-8b`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `Sections.schedule` off check, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `mass_schedule_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P19-3` — Daily Readings Mobile-First Coptic Date Ribbon & Reader Ergonomics
- **Insight IDs:** `06643266` *(P1)*
- **Topic / Goal:** Redesign `/readings/:date` mobile-first with a Coptic date ribbon, ergonomic reading controls (dark mode, font zoom, verse numbers, collapsible sections from `P18-7`), and focus-mode polish.
- **Files Touched:** `lib/ui/pages/readings_page.dart`, `lib/ui/pages/readings_widgets.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~480L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-7`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`) + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `readings_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P19-4` — AI Assistant Mobile-First Grounded Topic Explorer & Chat
- **Insight IDs:** `d1de5925`
- **Topic / Goal:** Redesign `/ask` mobile-first with grounded topic exploration chips/cards alongside the persistent chat stream. Respects admin `showSuggestions` toggle, `Sections.assistant` gate, and ADR-034 Sentry privacy.
- **Files Touched:** `lib/ui/pages/assistant_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~450L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-4a`, `P18-4b`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `showSuggestions` on/off, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `assistant_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.
