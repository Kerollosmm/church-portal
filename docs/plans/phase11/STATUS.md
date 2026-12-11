# حالة التنفيذ (Phase 11 Status Tracker)

> **Baseline:** `origin/main` @ `6bccfaf` (Latest ADR: `ADR-142`).
> **Status:** **Proposed (Plan-Only — Awaiting Day-0 PR `#282` merge & Owner Go).**

---

## 1. المتطلبات المسبقة وبوابات المالك (Prerequisites & Owner Gates)

- [ ] **Gate 0 (Day-0):** Owner merges [`PR #282`](https://github.com/Kerollosmm/church-portal/pull/282) and runs cleanup in [`DISMISSED-AND-CLOSED.md`](../stitch-roadmap/DISMISSED-AND-CLOSED.md).
- [ ] **Gate 1 (`PR-11.2` Screenshots):** Owner reviews `320 px` / `400 px` / `1400 px` RTL/LTR screenshots across light & `holyWeek` dark themes before merge.
- [ ] **Gate 2 (`PR-11.3` Worker):** Owner runs `npx wrangler deploy` after `PR-11.3` merges to `main`.
- [ ] **Gate 3 (`PR-11.4` Screenshots):** Owner reviews `320 px` / `400 px` / `1400 px` RTL/LTR screenshots for reminder sheet & `/notifications` before merge.

---

## 2. حزم التنفيذ (Execution Table — Serial, One PR at a Time, Stop at Ready for Review)

| Packet | Lane | Branch / PR | Status | Reserved ADR | CodeScene Target | Gzip (CI Linux) | Notes |
|---|---|---|---|---|---|---|---|
| `PR-11.1` Drawer, Deferred Retry & Honeypot | Lane A | `fix/drawer-deferred-retry-honeypot` | Planned | `ADR-143` | `>= baseline` | `<= 1,162,000 B` | `6beb8241`, `22e435c1`, `673da120` |
| `PR-11.2` Admin AppBar & Holy Week Contrast | Lane A + UI | `fix/admin-appbar-and-holyweek-contrast` | Planned | `ADR-144` | `>= baseline` | `<= 1,162,000 B` | `7935f75c` R1, `0d151274` R1 |
| `PR-11.3` Worker Push Queue, Conflicts & Seasons | Lane B | `fix/worker-push-livelock-retries-seasons` | Planned | `ADR-145` | `push_reminders.js >= 6.77` | `0 B` Dart delta | Requires `npx wrangler deploy` |
| `PR-11.4` Honest Reminders & `/notifications` UX | Lane A + UI | `feat/honest-reminders-and-notifications-ux` | Planned | `ADR-146` | `>= baseline` | `<= 1,162,000 B` | `b63c9a2d` R1, `f3274eb1` R1 |
| `PR-11.5` Today Staged Live + `#289` + `#290` + `replaceDates` | Lane B | `fix/today-staged-live-and-phase10-qa` | Planned | `ADR-147` | `season_preset.dart >= 6.69` | `<= 1,162,000 B` | `d1448f26` R1, `c879a923`, `#289`, `#290` |

---

## 3. قائمة التحقق الحرجة (Critical Verification Tracker)

- [ ] `PR-11.1`: `_AppDrawer` navigation uses `hostContext`; `DeferredLoader` distinguishes offline vs stale chunk with bounded timeout; contact honeypot excluded from focus & autofill.
- [ ] `PR-11.2`: Admin AppBar Save/Preview/LanguageToggle and `holyWeek` destructive/badge/spinner controls pass `>= 4.5:1` WCAG AA contrast across all 7 themes.
- [ ] `PR-11.3`: Node worker tests pass for >20 topic changes (unsubscribe-first), HTTP 400 `FAILED_PRECONDITION` conflict handling, 503 retries, distinct season `nid`, and `announceUpcoming` gate.
- [ ] `PR-11.4`: Reminder sheet checks `pushPermissionProvider` & `pushPrefsProvider` before showing active gold badge; `/notifications` disables switches when blocked and confirms destructive clears.
- [ ] `PR-11.5`: Consecutive `TodaySettings` live saves never resurrect cleared `stagedLiveUrl`; `#289` shows future-day date in `_NextSection`; `#290` hides trashed seasons from preset dropdown; hidden `replaceDates` skipped in validation.
