# المرحلة السابعة — جاهزية الإطلاق ومتبقيات ما بعد الإطلاق (Phase 7 — Launch Readiness & Post-Launch Backlog)

> **Baseline:** `origin/main` @ `4d2b350` (`pubspec.yaml` `1.0.7+8`).
> **Status:** **Proposed (Docs-Only PR — Awaiting Owner Approval; no code branches or edits yet)**.
> **Phase 6 Prerequisite:** Already closed on `main` (`PR 6A`–`6H`).

---

## 0. قرارات المالك النهائية (Owner Decisions — Final, Do NOT Re-Add / Override)

Carry forward all Phase 6 drops (`confession / priest appointment booking`, `admin audit log`, `usage analytics counters`, `?src=wa`, `English toggle` expansion, `unified events calendar`) plus Phase 7 hard constraints:

| Item | Decision | Why |
|---|---|---|
| `sentry_flutter` initialization | **Keep eager from line 1 of `main()`** | Never defer Sentry; boot crashes must remain visible |
| Web main-bundle ceiling | **`<= 1,399,000 B` gzip `-9` fixed** | Never raise `DEFAULT_MAX_GZIP_BYTES`; never add new deferred public routes |
| `firebase-firestore-pipelines.js` preload | **Keep `modulepreload` in `web/index.html`** | Loaded by `firebase_core_web` 4.1.0 on boot; remove only `firebase-auth.js` and `firebase-app-check.js` |
| `#108` Per-route OG previews | **Static per-route `.html` shells at deploy time on Firebase Hosting** | $0, 0 B main bundle, `cleanUrls: true`, `**/*.html` `no-cache`, same Flutter bootstrap; **no Cloudflare Worker** |
| `#111` Contact form 10 s throttle | **Zero-rules 11 s client once-retry with fresh message ID** | No sharded rate docs; no `firestore.rules` change |
| `#116` Headless-only seal logo | **Keep open on GitHub (`needs-device-repro`), out of Phase 7 plan** | Unverified on real devices |
| Infrastructure & signing | **Spark/free plan only; Linux CI only; `APK_HOST` unset** | Never touch `applicationId`, Android signing, or App Check enforcement; squash-merge only when owner says so |

---

## 1. إجراءات المالك بالتوازي (Owner Actions — Non-Code, Strictly Ordered)

Detailed step-by-step commands live in [HANDOFF.md §0](HANDOFF.md#0-قوائم-التحقق-للمالك-owner-live-checklists--owner-only):

1. **Checklist A — `PR 7.1` Live Gate (MUST complete BEFORE merging `PR 7.2`):** Set GitHub variable `APK_MIN_SUPPORTED_BUILD=8`, republish `/app/android/version.json` with `minSupportedBuild: 8`, and update `/admin → متقدم` (`installPrompt = true`, `installApkVersion = "1.0.7"`, real GitHub Release URLs, and **last** `installApkBuild = 8`).
2. **Checklist B — `PR 7.2` Live REST 403 Check (immediately after `PR 7.2` deploys):** Run the unauthenticated `GET` and `runQuery` checks against `asafra-church-portal` and confirm HTTP `403 PERMISSION_DENIED` on hidden/unfiltered reads and `200` on filtered public queries.
3. **Checklist C — Pre-Launch Admin Cleanup & Worker Cron Check:** Remove test priests (`A test 2026-11-30`, `A test 20261130`, `كاهن اختبار PR-83`), delete the two 14 Nov offensive announcements, remove `(لم يُؤكَّد أنه تابع للكنيسة)` from «كورال نغمات داود», disable/delete the leftover test editor account, decide on the soft-deleted season «نهضة القديسين مكسيموس ودوماديوس», and confirm the Cloudflare Worker was deployed after PR `#202` (`#146` Cron 4 `0 16 * * *` `purgeExpiredTrash`). *(Keystore backup is already complete per Phase 6 `STATUS.md`.)*

---

## 2. فهرس الملفات (Directory Index)

| File | Purpose |
|---|---|
| [PLAN.md](PLAN.md) | Overview, §0 final decisions, §1 owner actions, PR stack, EGM 7-lens findings, global gates, stale closeout table, and `Q1`–`Q9` |
| [STATUS.md](STATUS.md) | Tickable checklist for owner gates, resolved decisions (`Q1`–`Q9`), Part A & Part B PR trackers, Launch Exit Gate, and stale issue closeouts |
| [HANDOFF.md](HANDOFF.md) | §0 Owner Live Checklists (`7.1`, `7.2`, pre-launch cleanup), worktrees, canonical verification commands, PR lifecycle, and loop breaker |
| [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) | Symbol-first navigation and 6 Phase 7 guardrails |
| [PR-7.1-min-supported-build.md](PR-7.1-min-supported-build.md) | **Part A — PR 7.1 (S):** `decideUpdate` `minSupportedBuild=8` tests + `patch_manifest_min_build.mjs` helper + `7.1` live gate handoff |
| [PR-7.2-firestore-rules-143.md](PR-7.2-firestore-rules-143.md) | **Part A — PR 7.2 (M):** `#143` PR 1b `firestore.rules` read tightening + emulator `get`/`list` tests |
| [PR-7.3-web-perf-and-122.md](PR-7.3-web-perf-and-122.md) | **Part A — PR 7.3 (M):** Drop `firebase-auth`/`app-check` preloads, fix `fetchpriority`, generalize `guardTimeSensitive` to `_col`, fix `#122` |
| [PR-7.4-empty-service-detail-fallback.md](PR-7.4-empty-service-detail-fallback.md) | **Part A — PR 7.4 (S):** Auto-disable empty `Facility` detail pages via `facilityHasDetailContent` + `/admin` hint (no new fields) |
| [PR-7.5-public-ux-and-revert-copy.md](PR-7.5-public-ux-and-revert-copy.md) | **Part A — PR 7.5 (S):** Scripture bidi, `ScheduleTab.all` + `vespersAndPraiseForTab` + `#174` wrap, 390 px drawer clip, `/clinics` → 404, `#160` copy |
| [PR-7A-share-and-og-previews.md](PR-7A-share-and-og-previews.md) | **Part B — PR 7A (M):** `#108` static per-route `.html` OG shells, `#110` verse share, `#118` native share, `#121` selectable passages + copy |
| [PR-7B-readings-polish.md](PR-7B-readings-polish.md) | **Part B — PR 7B (S):** `#112` post-rollover next liturgical day + «قراءات الغد» label, `#113` Arabic date header, `#109`/`#114` closeout |
| [PR-7C-first-phone-screen.md](PR-7C-first-phone-screen.md) | **Part B — PR 7C (S):** `#115` hero verse guillemets without inner spaces (`#116` out of plan) |
| [PR-7D1-contact-throttle-and-notices.md](PR-7D1-contact-throttle-and-notices.md) | **Part B — PR 7D-1 (S):** `#111` 11 s client once-retry with fresh doc ID; `#119` live verify & closeout |
| [PR-7D2-assistant-resilience.md](PR-7D2-assistant-resilience.md) | **Part B — PR 7D-2 (M):** `#117` `/ask` unavailable contact fallback + `#123`–`#126` payload cap, 500 retry, background timeout, App Check refresh |
| [PR-7E-admin-polish-and-audit-closeout.md](PR-7E-admin-polish-and-audit-closeout.md) | **Part B — PR 7E (M):** 3 Muse admin bugs (date-time cancel, FAB overlap, priest reorder) + `#158` survivors + `#172` closeout |

---

## 3. تسلسل الطلبات (PR Stack & Order)

One PR open at a time, strictly in order. **Part B must NOT start until Part A is merged and verified live (Launch Exit Gate in [STATUS.md](STATUS.md)).**

```mermaid
flowchart LR
  Base["origin/main (4d2b350)"] --> P71["PR 7.1 (S)\nminSupportedBuild=8"]
  P71 --> G71["Owner Live Gate 7.1"]
  G71 --> P72["PR 7.2 (M)\n#143 Rules PR 1b"]
  P72 --> G72["Owner Live 403 Check"]
  G72 --> P73["PR 7.3 (M)\nWeb Perf & #122"]
  P73 --> P74["PR 7.4 (S)\nEmpty Service Fallback"]
  P74 --> P75["PR 7.5 (S)\nPublic UX & Revert Copy"]
  P75 --> Exit["Part A Launch Exit Gate"]
  Exit --> P7A["PR 7A (M)\nOG Shells & Share"]
  P7A --> P7B["PR 7B (S)\nReadings Polish"]
  P7B --> P7C["PR 7C (S)\nHero Verse Quotes"]
  P7C --> P7D1["PR 7D-1 (S)\nContact Retry & #119"]
  P7D1 --> P7D2["PR 7D-2 (M)\nAssistant Resilience"]
  P7D2 --> P7E["PR 7E (M)\nAdmin Polish & #158/#172"]
```

### Part A — Launch Blockers (Must Ship & Verify Live First)

| PR | Effort | Branch | Issues | Primary Goal | Depends On |
|---|---|---|---|---|---|
| `PR 7.1` | S | `chore/p7-1-min-supported-build` | `#143` (prep) | `decideUpdate` build-8 tests + `patch_manifest_min_build.mjs` + live gate runbook | `origin/main` (`4d2b350`) |
| `PR 7.2` | M | `fix/p7-2-firestore-rules-143` | `#143` | Tighten `firestore.rules` reads (`visible == true` / `active == true`, `deletedAt == null`) + emulator tests | `PR 7.1` + **Owner Checklist A** |
| `PR 7.3` | M | `perf/p7-3-web-perf-and-122` | `#122` | Cut `firebase-auth`/`app-check` preloads, fix `fetchpriority`, `guardTimeSensitive` on `_col`, fix `#122` | `PR 7.2` + **Owner Checklist B** |
| `PR 7.4` | S | `fix/p7-4-empty-service-fallback` | — | Auto-disable empty `Facility` detail pages via `facilityHasDetailContent` + `/admin` hint | `PR 7.3` |
| `PR 7.5` | S | `fix/p7-5-public-ux-revert-copy` | `#174`, `#160` | Scripture bidi, `ScheduleTab.all` + `vespersAndPraiseForTab` + `#174`, 390 px drawer, `/clinics` → 404, `#160` copy | `PR 7.4` |

### Part B — Post-Launch Backlog (Gated on Part A Launch Exit Gate)

| PR | Effort | Branch | Issues | Primary Goal | Depends On |
|---|---|---|---|---|---|
| `PR 7A` | M | `feat/p7a-share-and-og-previews` | `#108`, `#110`, `#118`, `#121` | Deploy-time static `.html` OG shells (`deploy.yml`), verse/passage share + native share + selectable text | **Part A Exit Gate** |
| `PR 7B` | S | `fix/p7b-readings-polish` | `#112`, `#113`, `#109`, `#114` | Post-rollover next liturgical day + «قراءات الغد» label, Arabic date header, closeout `#109`/`#114` | `PR 7A` |
| `PR 7C` | S | `fix/p7c-first-phone-screen` | `#115` | Hero verse guillemets without inner spaces (`#116` out of plan) | `PR 7B` |
| `PR 7D-1` | S | `fix/p7d1-contact-throttle` | `#111`, `#119` | Zero-rules 11 s contact once-retry with fresh doc ID; live-verify & close `#119` | `PR 7C` |
| `PR 7D-2` | M | `fix/p7d2-assistant-resilience` | `#117`, `#123`–`#126` | `/ask` unavailable contact buttons + quota-safe 413/500/timeout/App Check handling | `PR 7D-1` |
| `PR 7E` | M | `fix/p7e-admin-polish-audit-closeout` | `#158`, `#172` | 3 Muse admin bugs (date-time cancel, FAB overlap, priest reorder) + `#158` survivors + close `#172` | `PR 7D-2` |

---

## 4. نتائج مراجعة EGM متعددة العدسات (EGM 7-Lens Stress-Test Findings)

1. **`minSupportedBuild = 8` silent no-op trap (`PR 7.1`):** Live `/app/android/version.json` already serves `1.0.7` (`build: 8`, `minSupportedBuild: 1`), while live `settings/features` has no `installApkBuild`, no `installPrompt`, and an expired Actions artifact URL in `installAndroidUrl`. `decideUpdate` (`lib/domain/app_update.dart`) returns `UpdateDecision.none` unless `installPrompt == true` and `installApkBuild == manifest.build`. `PR 7.1` enforces all three (`APK_MIN_SUPPORTED_BUILD=8`, `version.json`, and `settings/features.installApkBuild = 8`) before `PR 7.2` merges. Because `settings/church` and `settings/features` remain readable after `PR 7.2`, any straggler on `1.0.1`–`1.0.6` still sees the non-dismissible top `UpdateBanner` and can self-update in place.
2. **`firebase-firestore-pipelines.js` is required (`PR 7.3`):** `firebase_core_web` 4.1.0 injects `firebase-firestore-pipelines.js` on boot (`supportedFirebaseJsSdkVersion = '13.1.0'`). Only `firebase-auth.js` and `firebase-app-check.js` are unused on public pages. Removing `fetchpriority="high"` from the hidden `display:none` hero poster and adding it to `flutter_bootstrap.js` resolves preload priority contention.
3. **`_col` watchdog trap (`PR 7.3`):** `_col` in `lib/data/content_repository.dart` currently wraps streams in `_guard` (`guardSeeded`). Wrapping `watchWithFallback` *inside* `_guard` either swallows `TimeoutException` into `seed` or falsely confirms non-empty `seed` as live data (`ADR-038`). Generalizing `guardTimeSensitive` (`snapshots(includeMetadataChanges: true)`, `0 ms` emit on non-empty cache, hold empty cache `[]` for 8 s, `seed` only if `gate.markerAbsent == true`, else `TimeoutException` while staying subscribed) fixes slow-network retry cleanly. `AlertBanner` already ignores errors silently.
4. **`#122` infinite spinner & permanent reload lock (`PR 7.3`):** `DeferredLoader` (`lib/ui/widgets/deferred_loader.dart`) returns `Completer<void>().future` after `location.reload()`, hanging forever if reload is blocked, and `deferredReloadFlag` in `sessionStorage` stays `'1'` across future deploys. Bound the post-reload wait (4 s fallback to Retry), scope the flag to the active bundle hash, and trigger `location.reload()` when retrying a `'not loaded'` mismatch.
5. **`#143` PR 1b rules query-planner & `alerts` traps (`PR 7.2`):** `seasons` has `active` (no `visible`), while `alerts` **must** check `visible == true` (never `active == true`, or draft alerts break the public `alerts` `list` query). Use literal field accesses for Firestore's static `list` analyzer (splitting `match /seasons/{docId}` if needed), and keep `col in contentCollections()` before `isAdmin()`.
6. **Empty `facilities` predicate (`PR 7.4`):** Live `nursery`, `employment`, and `library` store `'… — التفاصيل في انتظار تأكيد الكنيسة.'` in `descAr` with empty `hoursAr`, `phone`, and `ItemDetails`. `stripPendingPlaceholders` turns `descAr` into `''`. Wire one pure `facilityHasDetailContent(Facility)` predicate in `lib/domain/item_detail.dart` (covering `desc`, stripped `hours`, `phone`, `image`, and all `ItemDetails` fields) into `detailItemOpens` and `cardDetailPath` so cards, direct route, related items, and `sitemap.xml` stay consistent.
7. **`#108` routing reality (`PR 7A`):** Google owns `web.app` DNS, so Cloudflare Workers cannot intercept `maximos-domadios-church.web.app`. Deploy-time static `.html` shells in `deploy.yml` (reusing `export_public_content.js` + `fetch_readings.js` + `cleanUrls: true` + `**/*.html` `no-cache`) solve `#108` at $0 and 0 B main bundle.

---

## 5. الثوابت والضوابط لكل طلبات المرحلة السابعة (Global Gates & Do-Not-Touch)

- **Code & Test Gates:** `NO_PROXY=127.0.0.1,localhost flutter analyze` = 0 issues; full `flutter test --no-pub` green; `dart run tool/gen_cairo_tz.dart --check` green; `node --test web/*.test.mjs tool/*.test.mjs` green; `(cd tool/rules_test && npm ci --no-audit --no-fund && npm test)` green when rules/seed change; `python3 tool/gen_seed.py` zero diff; `flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web` green.
- **Web Bundle Ceiling:** Linux CI `main.<hash>.dart.js` gzip `-9` **`<= 1,399,000 B`** with **`0` deferred leaks** and **`0` forbidden main sources**. Never raise `DEFAULT_MAX_GZIP_BYTES`.
- **Git & Merge Hygiene:** Work in clean `git worktree` branches off `origin/main`; one PR open at a time; draft PR → `@coderabbitai review` + `@sentry review` → resolve all threads → squash-merge only when owner says so; never push to `main`; never force-push or rebase pushed branches.
- **Docs & ADR Rule:** Update `docs/memory-bank/` + Arabic `documentation/` + `docs/plans/phase7/STATUS.md` in the same PR. **Never hardcode future ADR numbers** in PR specs — write `next available ADR` and record the assigned `ADR-XXX` in `STATUS.md` at merge time.
- **Protected Areas (Do NOT Touch):** «المشرفون», «التبرعات», «مبنى الكنيسة الجديد», App Check enforcement, `APK_HOST`, `applicationId`, Android signing, Sentry eager boot init.

---

## 6. القضايا المنتهية أو الخارجة عن الخطة (Stale Closeout Table & Out-of-Plan Items)

**Closeout Rule:** Close each issue on GitHub **only after a live verification**, with a comment linking the fixing PR.

| Issue | Status on `origin/main` (`4d2b350`) | Plan Action |
|---|---|---|
| `#109` | Mostly fixed by PRs `#210` (Tier 2 `api.katameros.app` + distinct `ReadingsNotAvailable`/`ReadingsNetworkError`) & `#212` (date picker + «اليوم»). Original "disable prev/next" suggestion conflicts with Tier 2 live browsing | Verify offline/CORS 404 edge in `PR 7B`, then close linking `#210`, `#212`, and `PR 7B` |
| `#114` | Fixed in `readings_page.dart` (`_tryParseIsoDate` rejects overflow dates, `indexable: false`) | Live-verify `/readings/2026-13-45` in `PR 7B`, then close linking fixing PR |
| `#119` | Live `settings/features.push == true`; `/notices -> /notifications` matches `FeatureGate` | Live-verify `/notices` in `PR 7D-1`, then close linking Phase 6H |
| `#158` | **17 of 23 items already fixed** across PRs `#181` (`AssistantGate` retry), `#183` (`LiturgyCard` `nowProvider`, `InstallBanner` label, assistant switches error state, `formatAdminError` in 5 screens), `#186` (sitemap `publicNonEmptyCategories`), `#194` (home hero error state, home directory custom sections, `/about` empty card + milestones gate, education `RemindMeButton`, activities headers/chips, public-services WhatsApp, `/readings` `?tab=` sync, alerts `endsAt` warning, venue/audience delete warning, Advanced APK tab keep-alive), `#202` (removed 12-collection Overview purge listeners), and `#213` (sticky `UnsavedBar` on revert) | Verify the remaining ~6 survivors in `PR 7E`, fix confirmed ones, then close `#158` |
| `#172` | Mega-tracker @ `5e2dbdb`: almost all `#135`–`#171`, `#174` items shipped in PRs `#177`–`#213` | Close in `PR 7E` after `#143` (`PR 7.2`) and `#158` closeout |
| `#116` | Headless-only seal logo (unverified on real devices) | **Out of Phase 7 plan** — keep open, labelled `needs-device-repro` |

---

## 7. تغطية QA المتبقية (Remaining Live QA)

- Mobile `390 px` sweep on routes not yet tested by QA bot (`/about`, `/church-activities`, `/church-education`, `/public-services`) during `PR 7.5`.
- Real-device Android `1.0.6+7` → `1.0.7+8` forced update check for `PR 7.1` (`HANDOFF.md` Checklist A).
- Live WhatsApp / Facebook link paste test after `PR 7A` (`#108`).

---

## 8. قرارات الأسئلة المفتوحة (Resolved Owner Decisions — `Q1`–`Q9`)

1. **Q1 (`#108` OG Previews):** Deploy-time static per-route `.html` shells on Firebase Hosting ($0, 0 B main, `cleanUrls: true`, `**/*.html` `no-cache`, same Flutter bootstrap); no Cloudflare Worker.
2. **Q2 (Stale Issues & `#116`):** List `#109` (minus offline/CORS 404 check), `#114`, `#119`, and 17 fixed `#158` items as closeout items in `PLAN.md`; close only after live verify with a comment linking the fixing PR. Keep `#116` open labelled `needs-device-repro`, out of plan.
3. **Q3 (`PR 7.5` Mass Schedule):** Add `ScheduleTab.all` («الكل») as default every day; filter `vespersAndPraise` by selected tab (deriving weekday from `date` for dated one-offs); hide «صلوات العشية والتسبحة» when the selected tab has 0 vespers.
4. **Q4 (`PR 7B` `#112`):** After rollover (18:00, or sunset if admin chose it), «اقرأ القراءات» on «تذكار اليوم» opens the **next liturgical day** matching the commemoration, with a clear header label (e.g. «قراءات الغد»); bare `/readings` stays on Cairo civil today.
5. **Q5 (`PR 7D-1` `#111`):** Zero-rules 11 s client once-retry with a fresh message ID; no sharded rate docs.
6. **Q6 (`PR 7.1` Gate):** Includes `APK_MIN_SUPPORTED_BUILD=8`, `/app/android/version.json` `minSupportedBuild=8`, and `settings/features` `installApkBuild=8`, `installPrompt=true`, real GitHub Release URLs (`APK_HOST` unset); live steps are owner-only in `HANDOFF.md`, and `PR 7.2` cannot merge until owner confirms `7.1` live steps are done.
7. **Q7 (`PR 7.3` Perf & `#122`):** Keep `sentry_flutter` eager from line 1 of `main()`; keep `firebase-firestore-pipelines.js` preload; remove only `firebase-auth.js` and `firebase-app-check.js`; drop `fetchpriority` from hidden poster and put `fetchpriority="high"` on `flutter_bootstrap.js`; use `guardTimeSensitive` for `_col` (never show seed as live per ADR-038); fix `#122` bounded wait + bundle-scoped flag + reload-on-stale-retry; no new deferred public routes; ceiling fixed at `1,399,000 B`.
8. **Q8 (`PR 7.4` & `PR 7.5`):** Empty `facilities` auto-disable detail page via `facilityHasDetailContent` (no new fields) + `/admin` hint; remove `/clinics` and `/clinics/:id` redirects → standard `NotFoundPage`; fix `#160` revert dialog copy to clarify restoring the previous saved version + timestamp.
9. **Q9 (Naming & Scope):** `PR-7.1`–`PR-7.5` (Part A) then `PR-7A`–`PR-7E` (Part B); Part B gated on Part A live verification.
