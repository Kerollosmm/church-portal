# حالة التنفيذ (Phase 7 Status Tracker)

> **Status:** Part A closed on `main` (`#214` Plan `7910b10`, `PR 7.1` `#215` `a0b9515` + Checklist A live, `PR 7.2` `#216` `b5505d3` + Checklist B `403`/`200` live, `PR 7.3` `#217` `7739e3d` + `#218` `0f37f33`, `PR 7.4` `#219` `f9afaa8`, `PR 7.5` `#220` `acb2a56` live verified). Part B `PR 7A` (`#221` `24416e1` + follow-up `#222` `7f1ac7f`, `ADR-106`), `PR 7B` (`#223` `1a21249`, `ADR-107`), and combined `PR 7C + PR 7D-1` (`#224` `67957b4`, `ADR-108`) are merged and live verified. **`PR 7D-2` (`fix/p7d2-assistant-resilience`, `ADR-109`)** is in flight while `Owner Checklist C` progresses on the owner's side.

---

## 1. المتطلبات المسبقة وإجراءات المالك والقرارات

- [x] **Prereq:** Phase 6 closed on `main`; `origin/main` @ `4d2b350` (`1.0.7+8` prepared, PRs `#210`–`#213` merged)
- [x] **Prereq (Keystore):** Release keystore already backed up off-box (`church-portal-release.jks`, per Phase 6 `STATUS.md`)
- [x] **Q1 (`#108`):** Static per-route `.html` shells at deploy time on Firebase Hosting ($0, 0 B main, `**/*.html` `no-cache`, no Cloudflare Worker)
- [x] **Q2 (Stale Issues & `#116`):** Close `#109` (after offline/CORS check), `#114`, `#119`, and 17 fixed `#158` items only after live verify + PR link; keep `#116` open (`needs-device-repro`), out of plan
- [x] **Q3 (`PR 7.5` Mass Schedule):** `ScheduleTab.all` («الكل») default every day; `vespersAndPraiseForTab` filters by tab (deriving weekday from `date` for dated one-offs) and hides section when 0 vespers
- [x] **Q4 (`PR 7B` `#112`):** Post-rollover «اقرأ القراءات» on «تذكار اليوم» opens next liturgical day with «قراءات الغد» header label; `/readings` stays civil today
- [x] **Q5 (`PR 7D-1` `#111`):** Zero-rules 11 s client once-retry with fresh message ID (no sharded rate docs)
- [x] **Q6 (`PR 7.1` Gate):** `APK_MIN_SUPPORTED_BUILD=8` + `version.json` `minSupportedBuild=8` + `settings/features` `installApkBuild=8`, `installPrompt=true`, real Release URLs (`APK_HOST` unset)
- [x] **Q7 (`PR 7.3` Perf & `#122`):** Keep Sentry eager + `firebase-firestore-pipelines.js` preload; cut `firebase-auth`/`app-check` preloads; `fetchpriority="high"` on `flutter_bootstrap.js`; `guardTimeSensitive` on `_col`; `#122` bounded wait + bundle-scoped flag + reload-on-stale-retry; `1,399,000 B` ceiling fixed
- [x] **Q8 (`PR 7.4` & `PR 7.5`):** `facilityHasDetailContent` auto-disable + admin hint; `/clinics` → `NotFoundPage`; `#160` revert dialog copy
- [x] **Q9 (Naming & Scope):** Part A `PR-7.1`–`PR-7.5` → Launch Exit Gate → Part B `PR-7A`–`PR-7E`
- [x] **Owner Checklist A (`HANDOFF.md §0`):** `APK_MIN_SUPPORTED_BUILD=8`, `/app/android/version.json` `minSupportedBuild=8`, `/admin → متقدم` `installApkBuild=8` + Release URLs verified live (`installPrompt` omitted → default `true`)
- [x] **Owner Checklist B (`HANDOFF.md §0`):** Live REST `403` verification immediately after `PR 7.2` deploys (**BLOCKS Part B**) — verified 2 Dec 2026 (`GET` & unfiltered `runQuery` `403`; filtered `runQuery` `200`)
- [ ] **Owner Checklist C (`HANDOFF.md §0`):** Pre-launch admin cleanup (test priests, PR-83, 14 Nov announcements, choir note, test editor, soft-deleted season decision) + Worker post-`#202` cron check

---

## 2. الجزء أ — عوائق الإطلاق (Part A — Launch Blockers, Serial)

| Packet | PR | Merge SHA | ADR | Notes |
|---|---|---|---|---|
| `PR 7.1` `minSupportedBuild=8` gate & helper | `#215` (`chore/p7-1-min-supported-build`) | `a0b9515` | — | Tests + `patch_manifest_min_build.mjs` merged & verified live; Owner Checklist A verified live |
| `PR 7.2` `#143` Firestore rules PR 1b | `#216` (`fix/p7-2-firestore-rules-143`) | `b5505d3` | `ADR-102` | Public reads gated on `visible`/`active` + `deletedAt == null`; Owner Checklist B verified live (`403`/`200`) |
| `PR 7.3` Web perf, `_col` watchdog & `#122` | `#217` (`perf/p7-3-web-perf-and-122`) | `7739e3d` | `ADR-103` | Linux CI `main.93ccb021cde4.dart.js` `gzip -9 = 1,370,128 B` (`+28,872 B` headroom); deployed & verified live (`#218` / `0f37f33` added `userinfo` scrubbing) |
| `PR 7.4` Empty service detail fallback & hint | `#219` (`fix/p7-4-empty-service-fallback`) | `f9afaa8` | `ADR-104` | No new Firestore fields; auto-disables empty `facilities` detail pages + admin inline hint; deployed & verified live |
| `PR 7.5` Public UX & `#160` revert copy | `#220` (`fix/p7-5-public-ux-revert-copy`) | `acb2a56` | `ADR-105` | Bidi scripture ref chips, `320/390 px` drawer header, `ScheduleTab.all` + `vespersAndPraiseForTab`, `/clinics` → 404, `#160` copy; `main.50b995e793e3.dart.js` `gzip -9 = 1,370,401 B`; deployed & verified live |

---

## 3. بوابة الخروج للإطلاق (Part A Launch Readiness Exit Gate — Hard Gate Before Part B)

Do **not** open any Part B branch until every box below is checked (unless an explicit owner sign-off exception is recorded below):

- [x] `PR 7.1`–`PR 7.5` merged to `main` and `Deploy to Firebase` green on `PR 7.5` merge SHA
- [x] Owner Checklist A verified live (`/app/android/version.json` serves `1.0.7+8` with `minSupportedBuild: 8`; `settings/features.installApkBuild == 8`)
- [x] Owner Checklist B verified live (unauthenticated REST `GET` & bare `runQuery` on hidden/soft-deleted docs return HTTP `403`; filtered `runQuery` returns `200`)
- [x] `node tool/check_web_bundle.mjs build/web` passes on Linux CI (`<= 1,399,000 B` gzip `-9`, `0` deferred leaks, `0` forbidden sources)
- [x] `390 px` mobile sweep passed on `/about`, `/church-activities`, `/church-education`, `/public-services`, `/mass-schedule`, and mobile drawer
- [ ] Owner Checklist C (admin cleanup + Worker cron check) completed
- [x] Explicit owner sign-off to start Part B *(authorized live go after `#220` + `#221`/`#222` `390 px` live sweep; `Owner Checklist C` progresses on owner side before final launch)*

---

## 4. الجزء ب — ما بعد الإطلاق (Part B — Post-Launch Backlog)

| Packet | PR | Merge SHA | ADR | Notes |
|---|---|---|---|---|
| `PR 7A` Share & static `.html` OG previews (`#108`, `#110`, `#118`, `#121`) | `#221` + `#222` (`feat/p7a-share-and-og-previews`, `fix/canonical-and-drawer-contrast`) | `24416e1`, `7f1ac7f` | `ADR-106` | `tool/gen_og_shells.mjs` + extensionless/`**/*.html` `no-cache`, `formatVerseShareText`/`formatPassageShareText`/`webSharePayload`, `shareOrCopy`, selectable readings + per-passage «نسخ»; `#222` fixed comment-aware canonical rewrite & drawer contrast; live `390 px` verified |
| `PR 7B` Readings polish (`#112`, `#113`, verify `#109`/`#114`) | `#223` (`fix/p7b-readings-polish`) | `1a21249` | `ADR-107` | Post-rollover `readKatamerosButton` (`liturgicalDayProvider`), «قراءات الغد» badge, localized `weekdayName + formatDate + CopticDate` header, `#109`/`#114` verified on live |
| `PR 7C + 7D-1` First phone screen (`#115`), Contact retry (`#111`) & `#119` closeout | `#224` (`fix/p7cd1-guillemets-and-contact-retry`) | `67957b4` | `ADR-108` | Flush `'«${shown.text}»'` hero verse (`#116` stays open `needs-device-repro`); cancellable 11 s once-retry on online `permission-denied` with fresh doc ID, clear draft-preserving error without "busy"; `/notices -> /notifications` verified live (`#119`) |
| `PR 7D-2` Assistant resilience (`#117`, `#123`–`#126`) | `#225` (`fix/p7d2-assistant-resilience`) | `b6db970` | `ADR-109` | `AssistantUnavailablePage` contact actions (`#117`), post-success `limiter.record`, `trimAssistantPayload` + `TextEncoder` byte limit + bounded IO read (`#123`), `500` backoff + Retry button (`#124`), backgrounded timeout suppression (`#125`), App Check `getToken(true)` refresh (`#126`); deployed & live verified |
| `PR 7E` Admin polish (Muse bugs) & `#158`/`#172` closeout | `fix/p7e-admin-polish-audit-closeout` | — | `ADR-110` | `FieldType.dateTime` time-cancel handling, elevated-Undo `_listBottomPadding` clearance, priest `order: null` sort & cross-group drag guard, `#158` survivors (`FeaturesEditor`/`ContactCategoriesScreen` single save bar, `errorReporting` unchanged guard, `churchInfoDoc` dead `verse*` removal, `alerts` `active`+`visible` hint) |

---

## 5. إغلاق القضايا القديمة على GitHub (Stale Issues Closeout — Live-Verify First)

- [x] `#109`: Verify offline/CORS 404 edge in `PR 7B` → live-verified on `#223` (`1a21249`) → ready to close linking `#210`, `#212`, and `#223`
- [x] `#114`: Live-verified `/readings/2026-13-45` (`indexable: false`) on `#223` (`1a21249`) → ready to close linking `#223`
- [x] `#119`: Live-verified `/notices` → `/notifications` with `push == true` (0 console errors) → close linking Phase 6H (`#198`, `#199`) and this PR
- [ ] `#158`: Verify 17 fixed items (`#181`, `#183`, `#186`, `#194`, `#202`, `#213`) + fix remaining ~6 survivors in `PR 7E` → close linking PRs
- [ ] `#172`: Close tracking issue in `PR 7E` once `#143` and `#158` are closed
- [ ] `#116`: Add `needs-device-repro` label and keep open (out of Phase 7)
