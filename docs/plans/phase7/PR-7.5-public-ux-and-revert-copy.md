# PR 7.5 — Public UX Fixes (`#174`, Bidi, Drawer, `/clinics` 404) & `#160` Revert Copy

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the remaining 5 launch-blocker UX and copy fixes: (1) scripture reference bidi isolation in `readings_page.dart`, (2) `ScheduleTab.all` («الكل») default + `vespersAndPraiseForTab` filtering + `#174` chip wrap in `mass_schedule_page.dart`, (3) `390 px` mobile drawer church-name fix in `app_shell.dart`, (4) remove `/clinics` & `/clinics/:id` silent redirects so they hit `NotFoundPage`, and (5) fix `#160` «رجّع آخر حفظ» dialog copy.

**Architecture:** Keep schedule filtering pure in `lib/domain/schedule.dart` (`ScheduleTab.all` first in `ScheduleTab.values`, `vespersAndPraiseForTab` deriving weekday from `date` for dated one-off vespers with `order` tie-breaker). Hide «صلوات العشية والتسبحة» completely when empty for the chosen tab.

**Tech Stack:** Dart (`lib/domain/schedule.dart`), Flutter (`readings_page.dart`, `mass_schedule_page.dart`, `app_shell.dart`, `router.dart`, `admin_strings.dart`), `firebase.json`.

**Spec / Baseline:** [PLAN.md](PLAN.md) (`PR 7.5`, `#174`, `#160`, `Q3`, `Q8`), `origin/main` @ `4d2b350`.

## Global Constraints
- **Prerequisite:** `PR 7.4` merged.
- **Branch:** `fix/p7-5-public-ux-revert-copy`.
- **Bundle ceiling fixed:** `<= 1,399,000 B` gzip `-9`, `0` deferred leaks.
- **Keep `firestore.rules` `clinics` legacy keys untouched** (`settings/features` allow-list); only remove `/clinics` routes and Hosting rewrite.

## Review Focus
1. **Bidi chips:** `متى 10:24-33` and `1 كورنثوس 12: 1-11` keep book name RTL and verse range `10:24-33` LTR in `readings_page.dart`.
2. **Schedule & `#174`:** `ScheduleTab.all` («الكل») is default every day; `vespersAndPraiseForTab` includes dated one-offs by `CairoTime.calendarDate(l.date!).weekday`; empty vespers section is omitted; all 6 chips wrap cleanly at `320`/`390` px.
3. **Drawer `390 px`:** Full church name in `_AppDrawer` header is readable without clipping at `320`/`390` px.
4. **`#160` copy:** Dialog clearly states it restores the previous saved version from before `{u}`'s save at `{t}` (not framing it as «سيتم تجاهل التعديلات غير المحفوظة» first).

---

### Task 1: Scripture Reference Bidi (`readings_page.dart`) & Drawer `390 px` Header (`app_shell.dart`)

**Files:**
- Modify: `lib/ui/pages/readings_page.dart` (`_buildReadingCard` and verse ref chip)
- Modify: `lib/ui/widgets/app_shell.dart` (`_AppDrawer` header)
- Create/Modify: `test/accessibility_test.dart` or `test/readings_page_test.dart`

- [ ] **Step 1: Write failing widget tests**

Assert: (a) RTL scripture reference chip wraps numeric/range portion in LTR isolate (`\u2066...\u2069`) or equivalent helper; (b) `_AppDrawer` at `390 px` and `320 px` renders the full Arabic church name with zero overflow and without squeezing the title below readable multi-line width (move search/close action row above or compact beside seal).

- [ ] **Step 2: Run tests to verify they fail**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/accessibility_test.dart test/readings_page_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement bidi isolation & `_AppDrawer` header layout, then re-run**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/accessibility_test.dart test/readings_page_test.dart`
Expected: PASS.

---

### Task 2: Mass Schedule `ScheduleTab.all`, `vespersAndPraiseForTab` & `#174` (`schedule.dart`, `mass_schedule_page.dart`)

**Files:**
- Modify: `lib/domain/schedule.dart` (`ScheduleTab`, `regularLiturgiesForTab`, `vespersAndPraiseForTab`)
- Modify: `lib/ui/pages/mass_schedule_page.dart` (`_tab`, `_tabLabel`, `_weekly`)
- Modify: `test/schedule_test.dart`, `test/mass_schedule_page_test.dart` (or equivalent widget test)

- [ ] **Step 1: Write failing unit & widget tests**

Test:
1. `ScheduleTab.values` starts with `ScheduleTab.all` («الكل» / `"All"`), and `MassSchedulePage` defaults to `ScheduleTab.all` on every weekday (reading `nowProvider`).
2. `vespersAndPraiseForTab(all, ScheduleTab.sunday, now: now)` returns only Sunday weekly vespers and dated one-off vespers falling on Sunday (`CairoTime.calendarDate(l.date!).weekday == 7`), sorted with `order` tie-breaker.
3. When `vespers` is empty for the selected tab, `MassSchedulePage` hides `SectionTitle('vespersPraise')` completely.
4. All 6 day chips wrap cleanly at `320 px` and `390 px` with `0` overflows (`#174`).

- [ ] **Step 2: Run tests to verify they fail**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/schedule_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `ScheduleTab.all` & `vespersAndPraiseForTab` and update `MassSchedulePage`**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/schedule_test.dart`
Expected: PASS.

---

### Task 3: `/clinics` → `NotFoundPage` & `#160` Revert Dialog Copy

**Files:**
- Modify: `lib/router.dart` (remove `/clinics` and `/clinics/:id` `GoRoute`s), `firebase.json` (remove `clinics|` from rewrite regex), `lib/domain/custom_content.dart` (if `/clinics` fallback mapped)
- Modify: `lib/ui/admin/admin_strings.dart` (`revertConfirmSummary`, `revertConfirmSummaryDiscardUnsaved`, `revertSavedMeta`)
- Modify: `test/router_test.dart` (or `test/feature_gate_test.dart`), `test/admin_revert_test.dart`

- [ ] **Step 1: Write failing tests for `/clinics` 404 and `#160` copy**

Assert `/clinics` and `/clinics/x` render `NotFoundPage` (`noindex`), and `revertConfirmSummary` / `revertSavedMeta` state clearly that the previous saved version (before `{u}`'s save at `{t}`) is restored.

- [ ] **Step 2: Implement router/firebase.json cleanup and `#160` copy update**

Run: `NO_PROXY=127.0.0.1,localhost flutter test --no-pub`
Expected: PASS.

---

### Task 4: Full Verification & Docs Sync

- [ ] **Step 1: Run full local gate & bundle check**

Run:
`NO_PROXY=127.0.0.1,localhost flutter analyze && NO_PROXY=127.0.0.1,localhost flutter test --no-pub && dart run tool/gen_cairo_tz.dart --check && flutter build web --release --source-maps && python3 tool/fingerprint_icon_fonts.py build/web && python3 tool/fingerprint_web_bundle.py build/web && node tool/check_web_bundle.mjs build/web`
Update `docs/memory-bank/03-architecture.md`, `06-features.md`, `07-admin-dashboard.md`, `10-decisions-and-history.md` (`next available ADR`), `documentation/`, and [STATUS.md](STATUS.md).
Commit with explicit `git add` pathspecs. *(Next: complete [STATUS.md §3 Part A Launch Exit Gate](STATUS.md#3-بوابة-الخروج-للإطلاق-part-a-launch-readiness-exit-gate--hard-gate-before-part-b) before Part B.)*
