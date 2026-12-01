# PR 7B — Readings Polish (`#112`, `#113`, Verify & Close `#109` / `#114`)

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Align «اقرأ القراءات» on «تذكار اليوم» after the evening rollover (18:00, or sunset if admin-configured) with the next liturgical day and label it clearly (e.g. «قراءات الغد») (`#112`), replace the raw ISO date header on `/readings/:date` with localized weekday + `formatDate` + Coptic date (`#113`), and verify/close `#109` and `#114`.

**Architecture:** `synaxariumProvider` already follows `liturgicalDayProvider.date` (which rolls at 18:00 or sunset). Routing «اقرأ القراءات» on `today_widgets.dart` to `/readings/<liturgicalIso>` while keeping bare `/readings` on Cairo civil today ensures commemoration and its button always match without shifting direct `/readings` visits.

**Tech Stack:** Dart (`CairoTime`, `readings_store.dart`), Flutter (`today_widgets.dart`, `readings_page.dart`, `l10n.dart`).

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7B`, `#112`, `#113`, `#109`, `#114`, `Q2`, `Q4`), `origin/main` @ `4d2b350`.

## Global Constraints
- **HARD GATE:** Do **NOT** start until [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) is completely ticked and approved by the owner.
- **Branch:** `fix/p7b-readings-polish`.
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.

## Review Focus
1. **Evening rollover (`#112`):** After 18:00 (or sunset), «اقرأ القراءات» on «تذكار اليوم» opens `/readings/<nextLiturgicalIso>`, and `readings_page.dart` displays a clear «قراءات الغد» / `"Tomorrow's readings"` badge when `currentDate == tomorrowCivilCairo`. Bare `/readings` stays on Cairo civil today.
2. **Localized header (`#113`):** No raw `YYYY-MM-DD` in `/readings/:date` header; shows localized weekday + `formatDate` + Coptic date.
3. **Offline/CORS 404 edge (`#109`):** Offline outside-window date never misreports 404 or hangs.

---

### Task 1: Post-Rollover Readings Link & «قراءات الغد» Label (`#112`)

**Files:**
- Modify: `lib/ui/widgets/today_widgets.dart` («اقرأ القراءات» button route)
- Modify: `lib/ui/pages/readings_page.dart` (header label when viewing tomorrow's Cairo civil date)
- Modify: `lib/core/l10n.dart` (add «قراءات الغد» / `"Tomorrow's readings"` if not already present)
- Modify: `test/today_widgets_test.dart`, `test/readings_page_test.dart`

- [ ] **Step 1: Write failing tests**

Assert: (a) after 18:00 Cairo (or sunset mode), «اقرأ القراءات» on «تذكار اليوم» navigates to `/readings/<nextDayIso>` matching `liturgicalDayProvider.date`; (b) bare `/readings` opens Cairo civil today; (c) `/readings/<tomorrowIso>` shows the «قراءات الغد» label.

- [ ] **Step 2: Run tests to verify they fail**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/today_widgets_test.dart test/readings_page_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `#112` link & header label, then re-run**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/today_widgets_test.dart test/readings_page_test.dart`
Expected: PASS.

---

### Task 2: Localized Readings Date Header (`#113`) & `#109`/`#114` Edge Verification

**Files:**
- Modify: `lib/ui/pages/readings_page.dart` (replace raw `$_currentIso • $coptic` header)
- Modify: `lib/data/readings_store.dart` (verify offline + outside-window 404 handling for `#109`)
- Modify: `test/readings_page_test.dart`, `test/readings_store_test.dart`

- [ ] **Step 1: Write failing test for localized date header (`#113`) & offline 404 (`#109`)**

Assert date header uses localized weekday + `formatDate` + Coptic date (no raw `2026-11-20`), and offline outside-window `fetchReadings` returns `ReadingsNetworkError` cleanly without hitting `api.katameros.app`.

- [ ] **Step 2: Implement localized header & verify `#109`/`#114` tests**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/readings_page_test.dart test/readings_store_test.dart`
Expected: PASS.

---

### Task 3: Full Verification, Docs Sync & Closeout Checklist

- [ ] **Step 1: Run full local gate & bundle check**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/06-features.md`, `10-decisions-and-history.md` (`next available ADR`), `documentation/`, and [STATUS.md](STATUS.md). *(After deploy, live-verify `#109` & `#114` before closing them on GitHub with fixing PR links.)*
