# Phase 21 — Mobile-First Redesigns Wave 3: Search, Booking, Notifications & Admin Preview

> **Baseline:** After Phase 20
> **Status:** Planned (2026-12-14 Replan)
> **Scope:** 4 Bundles (`P21-1`..`P21-4`, 1 screen per PR, Lane A + Owner Visual Gate).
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

### `P21-1` — Site Search Mobile-First Faceted Explorer
- **Insight IDs:** `1e2120ec`
- **Topic / Goal:** Redesign `/search` mobile-first with faceted category/weekday/time exploration on top of `P18-8a` filters and URL sync.
- **Files Touched:** `lib/ui/pages/search_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~460L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-8a`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), live-region announcements, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `search_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P21-2` — Contact & Hall Booking Mobile-First Liturgical-Aware Date Picker
- **Insight IDs:** `fc1c9dfc`
- **Topic / Goal:** Redesign `/contact` hall-booking date selection mobile-first to surface Coptic liturgical seasons & fasting periods inline using pure Dart `lib/domain/coptic_calendar.dart` & `coptic_feasts.dart`. **ZERO `firestore.rules` edits.**
- **Files Touched:** `lib/ui/pages/contact_page.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~480L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-1`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), `Sections.contactForm` off check, offline queue preserved, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `contact_page` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P21-3` — Notifications Mobile-First Circadian Quiet-Hours & Reminder Hub
- **Insight IDs:** `13760056`
- **Topic / Goal:** Redesign `/notifications` & `reminder_sheet.dart` mobile-first with a visual circadian quiet-hours & reminder hub while preserving all web push & local notification logic from `P18-3a`.
- **Files Touched:** `lib/ui/pages/notifications_page.dart`, `lib/ui/widgets/reminder_sheet.dart` *(deferred)*, plus widget tests
- **Estimated Non-Test Lines:** ~460L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P18-3a`
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), 48dp touch targets, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `notifications_page` & `reminder_sheet` chunks).
- **Rollback Plan:** `git revert <merge-sha>`.

### `P21-4` — Admin Season Schedule Preview Mobile-First Multi-Day Timeline Scrubber
- **Insight IDs:** `76eb75da`
- **Topic / Goal:** Redesign `ScheduleDatePreviewSheet` mobile-first with a multi-day timeline scrubber for previewing staged season presets, occasion themes, and programmes.
- **Files Touched:** `lib/ui/admin/schedule_date_preview.dart` *(deferred `/admin`)*, plus widget tests
- **Estimated Non-Test Lines:** ~450L *(owner-approved redesign >400L exception)*
- **Lane:** A + Owner Visual Gate
- **Dependencies:** `P22-3` *(or can run independently on `ScheduleDatePreviewSheet`)*
- **Test Plan:** Widget tests at `320 / 400 / 1400 px` (`RTL` & `LTR`), 200% text scaling check, + 6 screenshots attached to PR for owner approval.
- **Firestore Read-Cost Impact:** `0 net reads/day`.
- **Bundle-Size Impact:** `0 B` main (deferred `/admin` chunk).
- **Rollback Plan:** `git revert <merge-sha>`.
