# حالة التنفيذ (Phase 9 Status Tracker)

> **Baseline:** `origin/main` @ `442cb59e` (after `#256`, `docs/perf-final`).
> **Snapshot (PR #257):** **`PR 0` submitted in `#257` (`feat/cloudflare-web-analytics`); update row to `Merged` after squash-merge.**

---

## 1. المتطلبات المسبقة وإجراءات المالك والقرارات

- [x] **Prereq:** `#256` (`442cb59e`) merged on `main`
- [ ] **Owner Action 1:** Remove test priest card «A test 2026-11-30» via `/admin`
- [ ] **Owner Action 2:** Set GitHub repository variable `CF_WEB_ANALYTICS_TOKEN` for `maximos-domadios-church.web.app`, merge any subsequent commit to `main` to trigger `deploy.yml` token injection, and apply a `/admin*` dashboard display filter when viewing Cloudflare Web Analytics reports (proxy-only collection Rules are unavailable on Firebase Hosting)
- [x] **Owner Action 3 (BLOCKS `PR C`):** 10-minute real-phone check on `/contact` (scroll beside map) and `/readings` date picker (`حسناً`) — *Done: `/contact` map traps scroll; `/readings` date picker works (excluded from `PR C`).*
- [ ] **Owner Action 4:** Ask 2–3 church servants how many parishioners know the portal exists
- [x] **Scope & Order Decisions (Q1–Q6):**
  - `Q1` (`PR 0`): Cookieless Cloudflare Web Analytics in `web/index.html` (`0 B` Dart delta, canonical `maximos-domadios-church.web.app` + initial `/admin` guards).
  - `Q2`–`Q3` (`PR C`): Fix confirmed mobile bugs after `PR B` and Owner Action 3 phone verification.
  - `Q4` (`PR D`, Weeks 2–4): WhatsApp copy (`?src=wa`) + `updatedAt`/`updatedBy` 30-day stale nudge (`null` → «غير مؤرخ», zero `firestore.rules` changes).
  - `Q5` (Phase 9.2): Defer admin-only design-system choice until after observing 2–3 servants editing schedules.
  - `Q6`: One PR open at a time, stop at "ready for review", never merge automatically.

---

## 2. حزم التنفيذ (Execution Table — Serial, Stop at Ready for Review)

| Packet | Branch / PR | Status | ADR | CodeScene Before → After | Gzip (`check_web_bundle.mjs`) | Notes |
|---|---|---|---|---|---|---|
| `PR 0` Cloudflare Web Analytics | `feat/cloudflare-web-analytics` (`#257`) | Merged (`53a54ff`) | `ADR-130` | New JS `10.0` (`inject_cf_analytics.mjs`, `inject_cf_analytics.test.mjs`, `analytics_beacon.test.mjs`); `gen_cairo_tz.dart` `8.66 → 8.66`; `bundle_isolation_test.dart` `9.37 → 9.37`; `notification_health_page_test.dart` `10.0 → 10.0` | `0 B` Dart delta (CI Linux: `1,154,615 B`, headroom `+7,385 B` vs `1,162,000 B`) | `232/232` JS tests (`26/26` analytics), `2/2` Python tests, `flutter analyze` + `flutter test` green (`fetchpriority="low"` added) |
| `PR A` Admin login remember-me + empty validation | `fix/admin-login-remember-me` (`#258`) | Merged (`1e6f8b3`) | `ADR-131` | `admin_strings.dart` `10.0 → 10.0`; `admin_login_test.dart` `10.0` (`pre_commit_code_health_safeguard` passed) | `1,131,505 B` local (`+30,495 B` vs `1,162,000 B`), `0` deferred leaks | Fresh login `rememberMe = false` + per-field empty validation (`0` Auth calls when empty) |
| `PR B` Admin notifications flash + E1 errors | `fix/admin-notifications-flash-e1` (`#259`) | Merged (`d87d8b0`) | `ADR-132` | `error_privacy.dart` `7.46`; `notifications_admin_test.dart` `10.0` (`pre_commit_code_health_safeguard` passed) | `1,131,808 B` local (`+30,192 B` vs `1,162,000 B`), `0` deferred leaks | Neutral loading state (`sender-health-loading`), visible E1 composer banner (`draft-error`), token/PII scrubbing |
| `PR C` Confirmed public mobile fixes | `fix/public-mobile-qa-confirmed` (`#260`) | Merged (`4fcf82f`) | `ADR-133` | `styled_image.dart` `10.0 → 10.0`; `simple_markdown.dart` `5.79 → 5.79`; `pr_c_mobile_qa_test.dart` `10.0` | `1,132,038 B` local (`+29,962 B` vs `1,162,000 B`), `0` deferred leaks | Confirmed bugs only (`/contact` map scroll, cold `/about/priests/<id>` back verified, `/readings/2026-02-29`, `/ask` `ص/م` & `/contact`, `FittedCover` placeholder); `/readings` picker excluded |
| `PR D` WhatsApp copy (`?src=wa`) + 30-day stale stamp | `feat/admin-whatsapp-copy-and-stale-stamp` | Ready for review | `ADR-134` | New `admin_freshness.dart` & `admin_whatsapp.dart` `10.0`; `collection_list.dart` `9.38 → 9.38`; `doc_editor.dart` `9.68 → 9.68`; `admin_screens.dart` `9.38 → 9.38` | `1,131,971 B` local (`+30,029 B` vs `1,162,000 B`), `0` deferred leaks | Zero `firestore.rules` changes; `?src=wa` attribution, `Sections` guard, `updatedAt == null` → «غير مؤرخ» |

---

## 3. بوابة الهاتف الحقيقي (Owner 10-Min Phone Gate Before `PR C`)

- [x] `/contact`: Verified on real phone whether scrolling beside the map reaches the contact form (confirmed map traps scroll -> fixed in `PR C`).
- [x] `/readings`: Verified on real phone whether tapping `حسناً` in the date picker applies the chosen date (confirmed working -> excluded from `PR C`).

---

## 4. متابعة Muse QA (Desktop + 360px Mobile)

- [ ] `PR 0` preview: beacon absent on preview/localhost/`/admin`, `0` console errors, Lighthouse perf matches `#256` baseline.
- [ ] `PR A` preview: `/admin` starts with remember-me unchecked; empty submit shows per-field Arabic errors with `0` Auth requests.
- [ ] `PR B` preview: `/admin` notifications never flash «خدمة الإرسال متوقفة» while loading; E1 failure shows visible Arabic error.
- [ ] `PR C` preview: all confirmed mobile items pass on desktop + `360 px` mobile with `0` console errors.
