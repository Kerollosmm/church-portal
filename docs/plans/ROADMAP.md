# Church Portal — 2026-12-14 Master Roadmap (Phases 15–22)

> **Baseline:** `origin/main` @ `b23059a0` (`ADR-195`, PR `#374`)
> **Bundle Baseline:** `main.c1870aced5e1.dart.js` = `3,837,192 B` raw / **`1,129,288 B` gzip-9** (ceiling `1,162,000 B`, headroom **`+32,712 B`** `[PASS]`; `119` deferred chunks, `0` leaks)
> **Sources:** `docs/stitch-roadmap/LOOP-INVENTORY-2026-12-14.md` & `LOOP-ANALYSIS-2026-12-14.md` (19 loops, **365 total insights**: **190 included** across **8 phases / 55 bundles** + **175 dropped** in Appendix A)
> **Archive:** Previous Phase 15–18 plans archived under `docs/plans/_archive/2026-12-14/`

---

## 1. Hard Constraints (Apply to All Phases)

- **Merge & CI Policy:** Squash merge only, exact head SHA, green CI (`flutter analyze`, `flutter test`, `tool/rules_test`, `gen_seed.py`, `check_web_bundle.mjs`), no bot approvals. Owner OK required for `firestore.rules`, Cloudflare Worker, backfills, major UI, and protected content («قداس الخميس», «التبرعات», «مبنى الكنيسة الجديد»).
- **Owner-Only Commands:** `firebase deploy`, `npx wrangler deploy`, `seed_firestore.js --force`. Never run by agents or CI.
- **Bundle & Quality Budgets:** `main.dart.js` gzip -9 `<= 1,162,000 B`; `0` deferred leaks; CodeScene `code_health_review` & `pre_commit_code_health_safeguard` green; SonarCloud duplication `<= 3%`.
- **PR Size:** `~400` non-test lines max per PR (owner allows exceeding for redesign screens in Phases 19–21).
- **Platform Quotas:** Workers Free `50` subrequests/invocation; KV `1,000` writes/day; Firebase Spark `50,000` reads/day; `firestore.rules` `1,000`-expression budget (ADR-099). Every PR states its net per-day Firestore read-cost impact.
- **Privacy (ADR-034):** Never send assistant questions, form text, user IDs, emails, IPs, or query strings to Sentry.
- **Redesigns (Phases 19–21):** Mobile-first (NOT 1280px desktop canvases), deferred-loaded, 1 screen per PR, screenshots at `320 / 400 / 1400 px` in both `RTL` and `LTR`, held for owner approval.

---

## 2. Phase Overview

| Phase | Focus | Bundles | Lane A | Lane B | Key Gate | Plan |
|---|---|---:|---:|---:|---|---|
| **Phase 15** | Worker Security, Cron Reliability & Early P1 Fixes | 7 | 1 | 6 | Failing security tests + single `npx wrangler deploy` | [phase15/PLAN.md](phase15/PLAN.md) |
| **Phase 16** | Performance, Bundle Headroom (`-35 KB`) & Cache Reliability | 4 | 4 | 0 | CI + `check_web_bundle.mjs` | [phase16/PLAN.md](phase16/PLAN.md) |
| **Phase 17** | UX Foundations: WCAG 2.2, Arabic/RTL & Visual Tokens | 5 | 5 | 0 | CI + 320/400/1400 px RTL/LTR tests | [phase17/PLAN.md](phase17/PLAN.md) |
| **Phase 18** | Core Features: Inbox, Push/PWA, Assistant, Custom, Readings, Search, News & Donations | 16 | 13 | 3 | CI + `firestore.rules` emulator tests + Owner OK | [phase18/PLAN.md](phase18/PLAN.md) |
| **Phase 19** | Mobile-First Redesigns Wave 1: Home, Mass, Readings, Assistant | 4 | 4 | 0 | 6 screenshots/PR + Owner Visual Approval | [phase19/PLAN.md](phase19/PLAN.md) |
| **Phase 20** | Mobile-First Redesigns Wave 2: Education, Activities, Services, About | 4 | 4 | 0 | 6 screenshots/PR + Owner Visual Approval | [phase20/PLAN.md](phase20/PLAN.md) |
| **Phase 21** | Mobile-First Redesigns Wave 3: Search, Contact, Notifications, Admin Preview | 4 | 4 | 0 | 6 screenshots/PR + Owner Visual Approval | [phase21/PLAN.md](phase21/PLAN.md) |
| **Phase 22** | Admin UX Polish, Code Health & CI/CD Hardening | 11 | 10 | 1 | CI + SonarCloud `<= 3%` + Owner OK on `P22-6b` | [phase22/PLAN.md](phase22/PLAN.md) |
| **TOTAL** | **8 Phases** | **55** | **45** | **10** | — | — |

---

## 3. Master Bundle Table (All 55 Bundles)

| Phase | Bundle | Topic | Insight IDs | Lane | Est. Lines | Gate |
|---|---|---|---|---|---:|---|
| 15 | `P15-1` | Worker Security & Rate-Limit Hardening | `c83aa226`, `c9861f66`, `6688f6ac`, `f7264e9b`, `09e2fdf7`, `ce5f9a0c` | B | ~340L | Owner OK + Failing Tests First |
| 15 | `P15-2` | Worker Daily Cron 42-Subrequest Budget, TTL Purge & Push Reliability | `70af8d66`, `54aa5d0b`, `8bbe1333`, `baa28683`, `5bf03607`, `aa91636b`, `894b5a33` | B | ~395L | Owner OK (50-subrequest cap) |
| 15 | `P15-3` | Worker Readings Lookahead, Katameros Parser & Verse Ingestion | `ee15d021`, `626176d8`, `70e7d394` *(W)* | B | ~320L | Owner OK (KV/subreq budget) |
| 15 | `P15-4a` | Worker Grounding Accuracy, Pagination & Cache Freshness | `cbbfdbd2`, `737e2b80`, `0e29a13d`, `5f764c84`, `137e3906` *(W)*, `a5cba28a` *(W)*, `794254dc` *(W)* | B | ~380L | Owner OK |
| 15 | `P15-4b` | Worker Season Reminders, Assistant Error Mapping & Quota Timing | `9d3fc068`, `df89814a` *(W)*, `6a1929c5` *(W)*, `94e294be` *(W)* | B | ~340L | Owner OK |
| 15 | `P15-5` | Early P1: Contact Admin Push Alerts (`admin_inbox_{ar,en}`) | `0c6bbc15` *(P1)* | B | ~180L | Owner OK + `npx wrangler deploy` |
| 15 | `P15-6` | Early P1: Stuck Banner, Missing-`deletedAt` Inbox & Write Safety | `e0fb6a16` *(P1)*, `5106610a` *(P1)*, `bd9a68f8` *(P1)*, `b4515d72` | A | ~365L | CI + CodeScene |
| 16 | `P16-1` | Web Bundle Split, Lazy Web Push Boot & Unused Font Removal | `db0bccbd`, `3b3f315f`, `08fd8a55` | A | ~220L | CI + `check_web_bundle.mjs` |
| 16 | `P16-2` | Public Firestore Read Reduction & Schedule Memoization | `1b76a1fb`, `8ffdebff`, `1c648fa5`, `08105aef` | A | ~280L | CI + CodeScene |
| 16 | `P16-3` | Media Cache Timeouts, Synaxarium Pruning, Sentry Tags & Reveal | `fa57f51b`, `d87b44f9`, `0d05b430`, `7096fd05`, `2ca5e4cd` | A | ~340L | CI + CodeScene |
| 16 | `P16-4` | Admin Read/Write Perf, Media Scan Dedup, Alarm Diff & APK Cleanup | `6477748d`, `318a5ec1`, `fbc0f552`, `41c576c3` | A | ~395L | CI + CodeScene |
| 17 | `P17-1` | WCAG Contrast, Non-Text Borders, Focus Semantics & Landmarks | `edf704da` *(P1)*, `988185a3` *(P1)*, `1fa5ac19` *(P1)*, `0900b2c9`, `50b13eff`, `b948f163` | A | ~395L | CI + A11y Tests |
| 17 | `P17-2` | Live Announcements, Motion Pause, Map Focus & Pointer Zoom | `e1e8b84c` *(P1)*, `61b578ed`, `fd78823a`, `d86b30c0`, `c15ba995` | A | ~395L | CI + A11y Tests |
| 17 | `P17-3` | 48dp Touch Targets, 200% Text Scaling & Theme Parity | `6b27bf0b` *(P1)*, `0ae502ac`, `e6337ff6`, `1c52bcbc`, `1415a27e`, `02e49742` | A | ~395L | CI + 320px/200% Tests |
| 17 | `P17-4` | Arabic Copy, BiDi Isolation, Web Splash Locale & RTL Mirroring | `552073e2` *(P1)*, `5bd373e7`, `a37396f5`, `e4819b67`, `b4b7e7b4`, `32542bf9`, `74e50117`, `97298abb` | A | ~385L | CI + RTL Tests |
| 17 | `P17-5` | Visual Polish: Mobile Cramming, Portrait Crop & Broken Images | `02949d24`, `c14ea1e6`, `8c3f53db`, `b1090da4`, `eddf2a3e`, `84fb1813` | A | ~395L | CI + Responsive Tests |
| 18 | `P18-1` | Contact Form, Offline Queue Verification & Admin Inbox Concurrency | `335d4a07`, `334ae13c`, `2728fdfc`, `16df4489`, `ad9cd933` | A | ~335L | CI + CodeScene |
| 18 | `P18-2` | Booking Subtype Retirement Rules & Custom Internal Link Validation | `07ed1670`, `b7916515` | B | ~270L | Owner OK + Rules Deploy |
| 18 | `P18-3a` | Web Push Sync, Reminder Opt-In & Clickable Push Inbox | `09d2d561`, `7e6ed826`, `a610f4e4`, `279ae8d3`, `b86903ae`, `81cf9ff8`, `41bb7072`, `1bb085ce` | A | ~325L | CI + CodeScene |
| 18 | `P18-3b` | PWA Update Toast Coordination, Offline Analytics & Install Steps | `c3c65f80`, `33f28b1b`, `392ffb0a`, `b0a2a42f` | A | ~310L | CI + JS/Dart Tests |
| 18 | `P18-4a` | Assistant Session Persistence, Quota Telemetry & Android Parity | `26e7ea45`, `6a1929c5` *(C)*, `94e294be` *(C)* | A | ~290L | CI + ADR-034 Check |
| 18 | `P18-4b` | Assistant Client Grounding Parity | `5041573c`, `d19d81ef`, `794254dc` *(C)*, `a5cba28a` *(C)*, `137e3906` *(C)* | A | ~310L | CI + CodeScene |
| 18 | `P18-5a` | Assistant Admin `firestore.rules` (Editor Access & Validation) | `4f3d931e` *(R)*, `ad168503` *(R)* | B | ~120L | Owner OK + Rules Deploy |
| 18 | `P18-5b` | Assistant Admin Progressive Disclosure, FAQ Manager & UI | `4f3d931e` *(U)*, `ad168503` *(U)* | A | ~240L | CI + CodeScene |
| 18 | `P18-6a` | Custom Pages Admin: Preview Parity, Block Undo & Reorder | `168a03dd`, `1d348a32`, `26b1e15c`, `8942ec3b`, `f980746e`, `65fc7233`, `098aa856` | A | ~380L | CI + CodeScene |
| 18 | `P18-6b` | Custom Pages Public RTL, Images Toggle, Switch Dedup & Home R2 | `2b0ef45b`, `e10ff6c8`, `b74df386`, `90657417` | A | ~360L | CI + CodeScene |
| 18 | `P18-7` | Readings: Coptic Picker, Dark Mode, Collapsible Sections & Verses | `0c83892a`, `67a65162`, `8a5cd1a3`, `70e7d394` *(C)*, `61fb307f` | A | ~390L | CI + CodeScene |
| 18 | `P18-8a` | Site Search Filters, Arabic Labels, URL Sync & 404 Recovery | `043bc3b6`, `07dec472`, `1aad692e`, `d4fefa89`, `aba2de8d`, `017f87d5` | A | ~380L | CI + CodeScene |
| 18 | `P18-8b` | Schedule/Directory URL Sync, Bounded ICS & Rich Sharing | `68141a0e`, `1e29cfb7`, `8a2fcf60`, `a9b13716`, `0ecc4e9f` | A | ~340L | CI + CodeScene |
| 18 | `P18-8c` | Desktop Nav, About Anchors, Gallery Swipe, Map & OG Metadata | `3458906d`, `0916bec1`, `e4ddfcd9`, `bfc573fb`, `88d7fcd3` | A | ~360L | CI + CodeScene |
| 18 | `P18-9` | Parish News Archive (`/news`, Owner-Approved) | `6d50d375` | A* | ~220L | CI + Read-Cost Flag |
| 18 | `P18-10` | Protected Donations «التبرعات» Structured Card (Owner-Approved) | `c698783f` | B | ~280L | Owner OK + Rules Deploy |
| 19 | `P19-1` | Home Page Mobile-First Liturgical Rhythm & Deferred Scrubber | `277cf2ac` *(P1)* | A | ~480L* | Owner Visual Gate (6 shots) |
| 19 | `P19-2` | Mass Schedule Mobile-First Interactive Timeline & Hall View | `c1a1a9ec` *(P1)* | A | ~500L* | Owner Visual Gate (6 shots) |
| 19 | `P19-3` | Daily Readings Mobile-First Coptic Date Ribbon & Ergonomics | `06643266` *(P1)* | A | ~480L* | Owner Visual Gate (6 shots) |
| 19 | `P19-4` | AI Assistant Mobile-First Grounded Topic Explorer & Chat | `d1de5925` | A | ~450L* | Owner Visual Gate (6 shots) |
| 20 | `P20-1` | Education Schedule Mobile-First Multi-Stage Explorer | `f43c207c` | A | ~450L* | Owner Visual Gate (6 shots) |
| 20 | `P20-2` | Activities Directory Mobile-First Ministry Explorer | `d9439103` | A | ~450L* | Owner Visual Gate (6 shots) |
| 20 | `P20-3` | Public Services Mobile-First Facility Cards & Hours | `61d80743` | A | ~450L* | Owner Visual Gate (6 shots) |
| 20 | `P20-4` | Parish Chronicle `/about` Mobile-First Timeline | `febf28a6` | A | ~460L* | Owner Visual Gate (6 shots) |
| 21 | `P21-1` | Site Search Mobile-First Faceted Explorer | `1e2120ec` | A | ~460L* | Owner Visual Gate (6 shots) |
| 21 | `P21-2` | Contact & Hall Booking Mobile-First Liturgical Date Picker | `fc1c9dfc` | A | ~480L* | Owner Visual Gate (6 shots) |
| 21 | `P21-3` | Notifications Mobile-First Circadian Quiet-Hours & Hub | `13760056` | A | ~460L* | Owner Visual Gate (6 shots) |
| 21 | `P21-4` | Admin Season Preview Mobile-First Multi-Day Scrubber | `76eb75da` | A | ~450L* | Owner Visual Gate (6 shots) |
| 22 | `P22-1` | Admin Validation, Destructive Safety, Arabic Inputs & Diffs | `71666689`, `7c7edd7a`, `7163948d`, `a3721b4c`, `0ee99cf0`, `43d96bca` | A | ~380L | CI + CodeScene |
| 22 | `P22-2` | Admin Mobile Dialogs, l10n, Visibility & Missing-English | `f39be9d4`, `1001964e`, `165d93b0`, `ce38fc94`, `7a8ce7da`, `b312f34d`, `df89814a` *(U)* | A | ~395L | CI + CodeScene |
| 22 | `P22-3` | Admin Staged Season Presets, Preview Parity & Undo Safety | `5c3a8ae2`, `d1448f26`, `a55ff23d`, `9e0f85c9`, `a16e395a`, `5e1ca1cd`, `5cdeea5b` | A | ~395L | CI + CodeScene |
| 22 | `P22-4a` | Unified Admin Season Setup Workflow | `7a994cff` | A | ~320L | CI + CodeScene |
| 22 | `P22-4b` | Admin Notifications Workflow Split & Single Save | `18d32635` | A | ~280L | CI + CodeScene |
| 22 | `P22-4c` | Mobile Navigation State & Draft Persistence | `432497c4` | A | ~260L | CI + CodeScene |
| 22 | `P22-5a` | Code Health: Admin Sync Shell, Chrome & Bulk Selection | `71bc1d3b`, `d011e566`, `92028615` | A | ~360L | CI + SonarCloud `<= 3%` |
| 22 | `P22-5b` | Code Health: `DocEditor` & `PendingDelete` Deduplication | `909bab26`, `3d746f5c` | A | ~265L | CI + SonarCloud `<= 3%` |
| 22 | `P22-5c` | Code Health: Readings Dedup, Dead Push APIs & Web Auth | `157cc533`, `f1b7f867`, `5f8c2ea2`, `54bf856d` | A | ~245L | CI + CodeScene |
| 22 | `P22-6a` | CI Python Milestone Recompression Tests | `218d64d5` | A | ~15L | CI |
| 22 | `P22-6b` | Release, Deploy, Rules & Android CI/CD Security Hardening | `3337836d`, `1a5695bc`, `b5b36f63`, `4cff806e`, `9d05d318`, `8a3bc0f9`, `9b4eef4d`, `71c3894e`, `40c34b79`, `2291a209` | B | ~205L | Owner OK + CI Review |

**Owner-approved redesign >400L exception. `P18-9` is Lane A under `Sections.alerts` (Lane B only if separate `Sections.news` key requested).*

---

## 4. Flagged Budget Risks (With Exact Numbers)

| Risk Area | Affected Bundles | Budget / Limit | Exact Numbers & Mitigation |
|---|---|---|---|
| **`main.dart.js` Gzip Ceiling** | `P16-1`, `P17-*`, `P18-*`, `P19-1` | `<= 1,162,000 B` gzip-9 | Baseline `1,129,288 B` (`+32,712 B` headroom). `P16-1` reclaims `~-35 KB` (`~+67 KB` headroom) BEFORE Phases 17–18 (`~+9 KB` total). `P19-1` touches eager `HomePage`, so it MUST defer `home_scrubber.dart` (`<= +3 KB` main delta). |
| **Workers Free Subrequest Cap** | `P15-2`, `P15-3` | `50` subrequests/invocation | Daily cron currently chains readings sync + trash purge + grounding refresh without a shared cap. `P15-2` enforces a shared **42-subrequest ledger**; `P15-3` lookahead adds `+2–4` subrequests inside that 42 cap. |
| **Workers KV Write Cap** | `P15-1`, `P15-3`, `P15-4a` | `1,000` writes/day | Peak usage (400 assistant + 400 push-queue + 16–40 grounding/readings) can reach **~840–900 writes/day**. `P15-1` blocks pre-auth & failed-upstream KV writes; `P15-3` adds only `+1–2` writes/day. |
| **Firebase Spark Read Cap** | `P16-2`, `P16-4`, `P18-9` | `50,000` reads/day | `P18-9` (`/news`) adds `+20` reads/visit (**`+2,000 to +6,000 reads/day`** at 100–300 visits). Offset by `P16-2` (`-3k to -10k/day`) + `P16-4` (`-2k to -5k/day`) + `P15-1` (blocks 50k/day DoS). |
| **`firestore.rules` Expression Cap** | `P18-2`, `P18-5a`, `P18-10` | `1,000` expressions/request | `P18-10` packs `bank`, `iban`, `warningAr`, `warningEn` via `U+001E` inside existing single-regex `validPageBlock` (**0 extra expressions**). All 3 rules PRs require worst-case emulator tests. |
| **PR Size (>400L)** | Phases 19–21 (12 bundles) | `~400` non-test lines | All 12 redesign PRs are `~450–500L` under explicit owner exception for 1-screen-per-PR redesigns. |

---

## 5. Owner Decisions Needed Before Execution

1. **`P18-9` (`/news` Toggle):** Confirm gating `/news` under existing `Sections.alerts` (stays Lane A, 0 rules changes) vs adding a separate `Sections.news` key (requires Lane B `firestore.rules` PR).
2. **`P18-10` (Protected «التبرعات»):** Confirm `U+001E` packing inside `PageBlock` (0 extra rules expressions) and confirm owner will enter all bank/IBAN/InstaPay/Vodafone Cash numbers manually via `/admin` (zero seeded data).
3. **Phase 15 Remnants (`dd5467f3`, `1d516194`):** Both are `DISMISSED` in Stitch but have minor unfixed remnants on `main`. Confirm whether to fold them into `P18-4a` or leave dropped.
4. **Minor Discrepancies (`34bafc0a`, `2d83be02`):** `34bafc0a` is `ALREADY-DONE` in Analysis (template fallback edge case remains); `2d83be02` is `DUPLICATE-OF dfb18eb2`. Confirm leaving both dropped.
5. **Phase 15 Worker Deploy:** Confirm single `npx wrangler deploy` cadence after `P15-5` merges.
6. **Phases 19–21 Visual Gate:** Confirm 6-screenshot approval cadence (`320 / 400 / 1400 px` × `RTL / LTR`) per screen PR.

---

## Appendix A — Dropped Insights (175 of 365)

Every insight NOT included in Phases 15–22 is listed below with its loop, Stitch/analysis state, and one-line reason. (`190 included + 175 dropped = 365`).

| # | Insight ID | Loop | Category / Stitch | Reason |
|---:|---|---|---|---|
| 1 | `81bab9d3` | `2XEOJeEhyw8` | NEW-REAL / ACTIVE | Duplicate of 70af8d66. |
| 2 | `000b14b5` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 3 | `1ee68829` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 4 | `543d86a1` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 5 | `83687dee` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 6 | `bb55c37d` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 7 | `22712d90` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 8 | `2b3b4fff` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 9 | `3097baae` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 10 | `3f7e973c` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 11 | `439065ca` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 12 | `45ce5b36` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 13 | `740a85b9` | `2XEOJeEhyw8` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 14 | `766ca013` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 15 | `b3e789f1` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 16 | `b64617e6` | `2XEOJeEhyw8` | DONE / ACTIVE | Already done on main (b23059a0 (ADR-195, #374): lib/data/error_reporting.dart:260 (await ContentReady.whenIdle) and lib/data/error_reporting_sentry.dart:252-254 (skips bundle.tracing.min.js a). |
| 17 | `cdc2d0dd` | `2XEOJeEhyw8` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 18 | `ed4760b3` | `2XEOJeEhyw8` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 19 | `02c5cba9` | `mViKaBUU1Uo` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Missing English Katameros text vs Coptic Reader). |
| 20 | `10227a1f` | `mViKaBUU1Uo` | NEW-REAL / ACTIVE | Duplicate of 043bc3b6. |
| 21 | `12972de2` | `mViKaBUU1Uo` | NEW-REAL / ACTIVE | Duplicate of 41bb7072. |
| 22 | `1337facf` | `mViKaBUU1Uo` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Missing parish media library vs St. Athanasius). |
| 23 | `49e4b082` | `mViKaBUU1Uo` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Missing custom registration forms vs St. Athanasius). |
| 24 | `4c60dc97` | `mViKaBUU1Uo` | NEW-REAL / ACTIVE | Duplicate of 1e29cfb7. |
| 25 | `517c29c9` | `mViKaBUU1Uo` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Missing admin audit log vs St. Athanasius). |
| 26 | `6cffc68b` | `mViKaBUU1Uo` | NEW-REAL / ACTIVE | Skipped (outside light public directory scope: embedded media blocks). |
| 27 | `9528159b` | `mViKaBUU1Uo` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Missing online Bible reader vs St. Athanasius). |
| 28 | `b17e487c` | `mViKaBUU1Uo` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Missing admin inbox export vs St. Athanasius). |
| 29 | `d3d5f7d9` | `mViKaBUU1Uo` | NEW-REAL / ACTIVE | Skipped (outside light public directory scope: live broadcast hub). |
| 30 | `2e7b0825` | `mViKaBUU1Uo` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 31 | `8c5b73b1` | `mViKaBUU1Uo` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 32 | `9847e651` | `mViKaBUU1Uo` | DONE / ACTIVE | Already done on main (commits 22c17954 (ADR-184, #361) and 8ef318a8 (ADR-182, #359): lib/ui/pages/contact_page.dart:110-156 (_buildAddressActions) now places Directions and Copy buttons on the). |
| 33 | `afcd5a4e` | `mViKaBUU1Uo` | DONE / ACTIVE | Already done on main (commit 2bc1ed45 (ADR-183, PR #360): lib/ui/pages/education_page.dart:48-70 now renders ChoiceChip filters for stage groups and EducationFilterKeys.today.). |
| 34 | `e3c1e24f` | `mViKaBUU1Uo` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 35 | `924444e9` | `HoDj1bYWuW0` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 36 | `0958e56b` | `HoDj1bYWuW0` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 37 | `2d83be02` | `MABut_cnVZE` | NEW-REAL / ACTIVE | Duplicate of dfb18eb2. |
| 38 | `838fad33` | `MABut_cnVZE` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 39 | `10c3cf25` | `MABut_cnVZE` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 40 | `488f8700` | `MABut_cnVZE` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 41 | `e1fae7a4` | `MABut_cnVZE` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 42 | `34bafc0a` | `kQPjUCLgHvY` | NEW-REAL / ACTIVE | Already done on main. |
| 43 | `f90d7a71` | `kQPjUCLgHvY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 44 | `1d516194` | `su8Orm7sTUY` | PHASE-15 / DISMISSED | Stitch DISMISSED (older Phase 15 remnant; see Owner Decision #3 to optionally fold into P18-4a). |
| 45 | `0cef05ef` | `su8Orm7sTUY` | NEW-REAL / ACTIVE | Duplicate of 6b27bf0b. |
| 46 | `b8c9b660` | `su8Orm7sTUY` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Deferred web routes stall or reload on retry). |
| 47 | `55439060` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 48 | `25cd53ca` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 49 | `3d723e00` | `su8Orm7sTUY` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 50 | `57c648c9` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 51 | `63e79402` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 52 | `75a0154e` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 53 | `833e98f5` | `su8Orm7sTUY` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 54 | `86a3ec16` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 55 | `a9b5a96c` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 56 | `ef61753a` | `su8Orm7sTUY` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 57 | `e85150ce` | `su8Orm7sTUY` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 58 | `596e2213` | `su8Orm7sTUY` | DUPLICATE / DISMISSED | Duplicate (Stitch DISMISSED). |
| 59 | `8abdbb0f` | `su8Orm7sTUY` | DUPLICATE / DISMISSED | Duplicate (Stitch DISMISSED). |
| 60 | `77c66e1e` | `_-CnJ_WYaqs` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Blocked analytics script triggers false boot failure). |
| 61 | `ce8832a9` | `_-CnJ_WYaqs` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Contact submissions never alert parish servants). |
| 62 | `519b09c1` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 63 | `91acb3c1` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 64 | `0ab35903` | `_-CnJ_WYaqs` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 65 | `14315e5f` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 66 | `1ab11904` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 67 | `38758c62` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 68 | `49c3fd17` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 69 | `673da120` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 70 | `6ade4c28` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 71 | `9e7b2b46` | `_-CnJ_WYaqs` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 72 | `aa7cfdf5` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 73 | `bef3cb5e` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 74 | `c1077aca` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 75 | `ca669a8a` | `_-CnJ_WYaqs` | DONE / ACTIVE | Already done on main (commit df2f18e7 (ADR-194, PR #372): lib/core/app_build_info_io.dart:7-11 now calls normalizeInstalledAppBuild(rawBuild) in readCurrentAppBuild().). |
| 76 | `dd0211db` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 77 | `ed34b9fb` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 78 | `f0460c2f` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 79 | `fc4643bb` | `_-CnJ_WYaqs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 80 | `50f511eb` | `_-CnJ_WYaqs` | DUPLICATE / DISMISSED | Duplicate (Stitch DISMISSED). |
| 81 | `24a90a82` | `nPSs9mgMSdM` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Public layouts clip and overflow large text). |
| 82 | `26e1e2dc` | `nPSs9mgMSdM` | NEW-REAL / ACTIVE | Duplicate of 5bd373e7. |
| 83 | `0d151274` | `nPSs9mgMSdM` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 84 | `52e78c4b` | `nPSs9mgMSdM` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 85 | `b910d987` | `nPSs9mgMSdM` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 86 | `f14f0ca3` | `nPSs9mgMSdM` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 87 | `099ac372` | `5Y60Zn8kT5c` | NEW-REAL / DISMISSED | Stitch DISMISSED (superseded by 1,162,000 B gzip-9 ceiling in check_web_bundle.mjs). |
| 88 | `75fe11e3` | `5Y60Zn8kT5c` | NEW-REAL / ACTIVE | Already done on main (ADR-190 (#368): lib/ui/pages/item_detail_page.dart:302,314 now sets whatsappFromPhone: true for Activity and Facility, and lib/ui/pages/activities_page.dart:209 (_Activity). |
| 89 | `bcf43e50` | `5Y60Zn8kT5c` | NEW-REAL / ACTIVE | Duplicate of 0916bec1. |
| 90 | `7146ca05` | `5Y60Zn8kT5c` | NEW-REAL / ACTIVE | Duplicate of f3274eb1. |
| 91 | `03146e10` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 92 | `22e435c1` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 93 | `2a75dde2` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 94 | `2b44cfcc` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 95 | `a3c5aa0b` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 96 | `dfb18eb2` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 97 | `eb839112` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 98 | `278bff9b` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 99 | `2e7feee6` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 100 | `99a3b682` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 101 | `9a813370` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 102 | `a7ba3469` | `5Y60Zn8kT5c` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 103 | `f9607bf2` | `5Y60Zn8kT5c` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 104 | `781b4426` | `5Y60Zn8kT5c` | DUPLICATE / DISMISSED | Duplicate (Stitch DISMISSED). |
| 105 | `41dfd7a9` | `5Y60Zn8kT5c` | DUPLICATE / DISMISSED | Duplicate (Stitch DISMISSED). |
| 106 | `68150e99` | `Pku-KbhE_B4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 107 | `eb63798a` | `atCnROsMlrc` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 108 | `c879a923` | `atCnROsMlrc` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 109 | `456e8a13` | `cPeAFnFrr74` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Failed admin saves trigger false conflict banners). |
| 110 | `6059fa19` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 111 | `719b0610` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 112 | `e1c73f2e` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 113 | `44f2b997` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 114 | `845167cc` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 115 | `c13e25dc` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 116 | `c261845e` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 117 | `e78e2375` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 118 | `f6191b7a` | `cPeAFnFrr74` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 119 | `38d83dcb` | `eLYGbGzGzNw` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Release workflows omit checksums and build provenance). |
| 120 | `3dddafb8` | `eLYGbGzGzNw` | NEW-REAL / DISMISSED | Stitch DISMISSED (manual wrangler deploy policy — never auto-deploy Worker in CI). |
| 121 | `41df5b64` | `eLYGbGzGzNw` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; CI omits Dart formatting checks). |
| 122 | `9c2297e6` | `eLYGbGzGzNw` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Repository has no automated pre-commit hooks). |
| 123 | `9d9c8205` | `eLYGbGzGzNw` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; JavaScript and Python files lack static linting). |
| 124 | `8daef881` | `eLYGbGzGzNw` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 125 | `dc1f63e2` | `eLYGbGzGzNw` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 126 | `fc01c221` | `eLYGbGzGzNw` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 127 | `61d21d3a` | `G8gbndgHyYU` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 128 | `afc2457a` | `G8gbndgHyYU` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 129 | `75475a82` | `G8gbndgHyYU` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 130 | `84950cae` | `jOZPZAuKvRs` | NEW-REAL / ACTIVE | Duplicate of 43d96bca. |
| 131 | `f7e1254c` | `jOZPZAuKvRs` | NEW-REAL / DISMISSED | Stitch DISMISSED (NEW-REAL; Today staged-live clear breaks ChurchInfoScreen echo detection). |
| 132 | `62415515` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 133 | `169ecef4` | `jOZPZAuKvRs` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 134 | `9586af91` | `jOZPZAuKvRs` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 135 | `b2e5278a` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 136 | `bfa1e306` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 137 | `c8ddf0fe` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 138 | `c93cddeb` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 139 | `d74415da` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 140 | `e762c74e` | `jOZPZAuKvRs` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 141 | `dd5467f3` | `lX5UrfGy1MI` | PHASE-15 / DISMISSED | Stitch DISMISSED (older Phase 15 remnant; see Owner Decision #3 to optionally fold into P18-4a). |
| 142 | `2af67618` | `lX5UrfGy1MI` | NEW-REAL / ACTIVE | Duplicate of c3c65f80. |
| 143 | `f0c6c240` | `lX5UrfGy1MI` | NEW-REAL / ACTIVE | Duplicate of 68141a0e. |
| 144 | `15fd7701` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 145 | `6beb8241` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 146 | `7935f75c` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 147 | `838e98f8` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 148 | `b63c9a2d` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 149 | `bdf87cda` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 150 | `cfe94c15` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 151 | `1bc9adf8` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 152 | `1df780a3` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 153 | `22c373b8` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 154 | `4e7a18b5` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 155 | `5b8caf63` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 156 | `661a785f` | `lX5UrfGy1MI` | DONE / DISMISSED | DONE on main (Stitch DISMISSED). |
| 157 | `666b5296` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 158 | `83823af2` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 159 | `b276ecbb` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 160 | `b39b93ea` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 161 | `b5977649` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 162 | `e1b2a1a6` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 163 | `f3274eb1` | `lX5UrfGy1MI` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 164 | `98fdc99c` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 165 | `374870de` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 166 | `6e3e6956` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 167 | `a2112301` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 168 | `a9c5f9a0` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 169 | `ed2f6144` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 170 | `f2e3263d` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 171 | `49dc9c94` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 172 | `814ceeff` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 173 | `b02a7c42` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 174 | `e323ca75` | `cjyu88kCeW4` | DONE / RESOLVED | DONE (Stitch RESOLVED; already shipped on main). |
| 175 | `8465bd98` | `_eSKWCDvnOg` | NEW-REAL / ACTIVE | Skipped (P3 low-value legacy symbol cleanup). |
