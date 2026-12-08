# حالة التنفيذ (Phase 9 Status Tracker)

> **Baseline:** `origin/main` @ `442cb59e` (after `#256`, `docs/perf-final`).
> **Status:** **`PR 0` Ready for Review (`feat/cloudflare-web-analytics`; not merged).**

---

## 1. المتطلبات المسبقة وإجراءات المالك والقرارات

- [x] **Prereq:** `#256` (`442cb59e`) merged on `main` and `concepts_brief.md` Revision 2 aligned
- [ ] **Owner Action 1 (§1.1):** Remove test priest card «A test 2026-11-30» via `/admin`
- [ ] **Owner Action 2 (§1.2):** Set GitHub repository variable `CF_WEB_ANALYTICS_TOKEN` and add `/admin*` path exclusion in Cloudflare Web Analytics dashboard
- [ ] **Owner Action 3 (§1.3 — BLOCKS `PR C`):** 10-minute real-phone check on `/contact` (scroll beside map) and `/readings` date picker (`حسناً`)
- [ ] **Owner Action 4 (§1.4):** Ask 2–3 church servants how many parishioners know the portal exists
- [x] **Q1–Q6:** All Phase 9 scope, ordering, and stop-at-ready decisions locked in `docs/plans/phase9/PLAN.md` §8 (local Phase 9 plan)

---

## 2. حزم التنفيذ (Execution Table — Serial, Stop at Ready for Review)

| Packet | Branch / PR | Status | ADR | CodeScene Before → After | Gzip (`check_web_bundle.mjs`) | Notes |
|---|---|---|---|---|---|---|
| `PR 0` Cloudflare Web Analytics | `feat/cloudflare-web-analytics` | Ready for review (not merged) | `ADR-130` | New JS `10.0` (`inject_cf_analytics.mjs`, `inject_cf_analytics.test.mjs`, `analytics_beacon.test.mjs`); `gen_cairo_tz.dart` `8.66 → 8.66`; `bundle_isolation_test.dart` `9.37 → 9.37`; `notification_health_page_test.dart` `10.0 → 10.0` | `0 B` Dart delta (`1,131,474 B` / `1,162,000 B` ceiling, `+30,526 B` headroom) | `24/24` analytics JS tests, `2/2` Python tests, `flutter analyze` + `flutter test` green (`fetchpriority="low"` added) |
| `PR A` Admin login remember-me + empty validation | `fix/admin-login-remember-me` | Planned | Pending | — | — | Starts after `PR 0` |
| `PR B` Admin notifications flash + E1 errors | `fix/admin-notifications-flash-e1` | Planned | Pending | — | — | Starts after `PR A` |
| `PR C` Confirmed public mobile fixes | `fix/public-mobile-qa-confirmed` | Blocked on Owner Action 3 | Pending | — | — | Confirmed bugs only; drawer stall issue-only unless proven |
| `PR D` WhatsApp copy (`?src=wa`) + 30-day stale stamp | `feat/admin-whatsapp-copy-and-stale-stamp` | Plan-only (Weeks 2–4) | Pending | — | — | Zero `firestore.rules` changes |

---

## 3. بوابة الهاتف الحقيقي (Owner 10-Min Phone Gate Before `PR C`)

- [ ] `/contact`: Verified on real phone whether scrolling beside the map reaches the contact form.
- [ ] `/readings`: Verified on real phone whether tapping `حسناً` in the date picker applies the chosen date.

---

## 4. متابعة Muse QA (Desktop + 360px Mobile)

- [ ] `PR 0` preview: beacon absent on preview/localhost/`/admin`, `0` console errors, Lighthouse perf matches `#256` baseline.
- [ ] `PR A` preview: `/admin` starts with remember-me unchecked; empty submit shows per-field Arabic errors with `0` Auth requests.
- [ ] `PR B` preview: `/admin` notifications never flash «خدمة الإرسال متوقفة» while loading; E1 failure shows visible Arabic error.
- [ ] `PR C` preview: all confirmed mobile items pass on desktop + `360 px` mobile with `0` console errors.
